//
//  RecordingDeliveryExporter.swift
//  Lectern
//
//  The last step of an edited export: a copy of the finished video as an MP4,
//  without re-encoding, under a name made for sharing, with its caption and
//  transcript files. Nothing is ever replaced.
//

import AVFoundation
import Foundation

nonisolated struct RecordingDelivery: Sendable {
    /// Nil when no copy could be made.
    var videoURL: URL? = nil
    /// The video and the files that went with it.
    var files: [URL] = []
    /// Things the user should be told.
    var notes: [String] = []
}

nonisolated enum RecordingDeliveryExporter {
    static let sidecarExtensions = ["srt", "txt", "vtt", "jpg"]

    /// Saves the copy to `folder`, or to the take's folder when there is none
    /// or it cannot be written to.
    static func deliver(
        videoAt videoURL: URL,
        stem: String,
        folder: URL?,
        sessionDirectory: URL
    ) async -> RecordingDelivery {
        var notes: [String] = []
        if let folder {
            do {
                return try await copy(videoAt: videoURL, stem: stem, to: folder)
            } catch {
                notes.append("The named copy could not be saved to \(folder.path), so it is in the take's folder. \(error.localizedDescription)")
            }
        }

        do {
            var delivery = try await copy(videoAt: videoURL, stem: stem, to: sessionDirectory)
            delivery.notes = notes + delivery.notes
            return delivery
        } catch {
            return RecordingDelivery(notes: notes + ["The named copy could not be made. \(error.localizedDescription)"])
        }
    }

    /// The caption and transcript files of a video: same folder and name.
    static func sidecars(ofVideoAt videoURL: URL, fileManager: FileManager = .default) -> [URL] {
        let base = videoURL.deletingPathExtension()
        return sidecarExtensions
            .map { base.appendingPathExtension($0) }
            .filter { fileManager.fileExists(atPath: $0.path) }
    }

    /// The first of "Name", "Name 2", "Name 3" and so on under which nothing
    /// that could be written is already there.
    static func freeStem(_ stem: String, in directory: URL, fileManager: FileManager = .default) -> String {
        var candidate = stem
        var number = 2
        while (["mp4", "mov"] + sidecarExtensions).contains(where: {
            fileManager.fileExists(atPath: directory.appendingPathComponent("\(candidate).\($0)").path)
        }) {
            candidate = "\(stem) \(number)"
            number += 1
        }
        return candidate
    }

    private static func copy(videoAt videoURL: URL, stem: String, to directory: URL) async throws -> RecordingDelivery {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: directory.path])
        }

        // Everything is made out of sight first, so that a synced folder never
        // sees half a file.
        let workDirectory = (try? fileManager.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: directory,
            create: true
        )) ?? fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDirectory) }

        var notes: [String] = []
        var staged = workDirectory.appendingPathComponent("copy.mp4")
        if await !remux(videoURL, to: staged) {
            staged = workDirectory.appendingPathComponent("copy.mov")
            try fileManager.copyItem(at: videoURL, to: staged)
            notes.append("The named copy could not be made into an MP4, so it is a .mov.")
        }
        var stagedSidecars: [URL] = []
        for sidecar in sidecars(ofVideoAt: videoURL) {
            let url = workDirectory.appendingPathComponent("copy.\(sidecar.pathExtension)")
            try fileManager.copyItem(at: sidecar, to: url)
            stagedSidecars.append(url)
        }

        let name = freeStem(stem, in: directory)
        var moved: [URL] = []
        do {
            // The video goes last, so its arrival means the set is complete.
            for url in stagedSidecars + [staged] {
                let destination = directory.appendingPathComponent("\(name).\(url.pathExtension)")
                try fileManager.moveItem(at: url, to: destination)
                moved.append(destination)
            }
        } catch {
            for url in moved {
                try? fileManager.removeItem(at: url)
            }
            throw error
        }
        return RecordingDelivery(videoURL: moved.last, files: moved, notes: notes)
    }

    /// Rewraps the video as an MP4 that plays while it downloads.
    private static func remux(_ videoURL: URL, to outputURL: URL) async -> Bool {
        let asset = AVURLAsset(url: videoURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            return false
        }
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        nonisolated(unsafe) let export = session
        let completed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            export.exportAsynchronously {
                continuation.resume(returning: export.status == .completed)
            }
        }
        guard completed else { return false }

        let result = AVURLAsset(url: outputURL)
        guard let tracks = try? await result.loadTracks(withMediaType: .video), !tracks.isEmpty,
              let original = try? await asset.load(.duration).seconds,
              let copied = try? await result.load(.duration).seconds
        else {
            return false
        }
        return abs(original - copied) < 0.1
    }
}
