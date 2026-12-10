//
//  RecordingImportPlan.swift
//  Lectern
//
//  How a video from outside is brought in as a take: what is copied as it is,
//  what is converted, and the names it is given. The take that results looks
//  like one Lectern recorded (upright, one picture track, at most one sound
//  track, a .mov called CameraRecord_...), so the editor and the export need
//  no special cases for it.
//

import AudioToolbox
import CoreMedia
import Foundation

/// What the import needs to know about a file to decide how to bring it in.
nonisolated struct RecordingImportSource: Equatable, Sendable {
    /// The picture's codec, such as `kCMVideoCodecType_H264`.
    var videoCodec: FourCharCode
    /// False when the file asks the player to rotate or flip the picture, as a
    /// phone held upright does. The export reads the stored pixels, so the
    /// import has to turn them.
    var isUpright: Bool
    /// HLG or PQ. The export reads SDR.
    var usesHDR: Bool
    /// The sound's format, or nil when the file has no sound.
    var audioCodec: FourCharCode?
    var audioChannelCount = 2
}

nonisolated struct RecordingImportPlan: Equatable, Sendable {
    nonisolated enum Video: Equatable, Sendable {
        case copy
        case convert
    }

    nonisolated enum Audio: Equatable, Sendable {
        case none
        case copy
        case convert
    }

    var video: Video
    var audio: Audio
    /// Why anything is converted, for the message and the import record.
    var reasons: [String]

    /// True when no picture or sound is decoded and encoded again.
    var isCopy: Bool {
        video == .copy && audio != .convert
    }

    private static let copiedVideoCodecs: Set<FourCharCode> = [
        kCMVideoCodecType_H264,
        kCMVideoCodecType_HEVC
    ]

    private static let copiedAudioCodecs: Set<FourCharCode> = [
        kAudioFormatMPEG4AAC,
        kAudioFormatLinearPCM,
        kAudioFormatAppleLossless
    ]

    static func make(for source: RecordingImportSource) -> RecordingImportPlan {
        var reasons: [String] = []

        var video = Video.copy
        if !source.isUpright {
            video = .convert
            reasons.append("the picture is rotated or flipped in the file")
        }
        if source.usesHDR {
            video = .convert
            reasons.append("the picture is HDR")
        }
        if !copiedVideoCodecs.contains(source.videoCodec) {
            video = .convert
            reasons.append("the picture is not H.264 or HEVC")
        }

        var audio = Audio.none
        if let audioCodec = source.audioCodec {
            if !copiedAudioCodecs.contains(audioCodec) {
                audio = .convert
                reasons.append("the sound is not AAC")
            } else if source.audioChannelCount > 2 {
                audio = .convert
                reasons.append("the sound has more than two channels")
            } else {
                audio = .copy
            }
        }

        return RecordingImportPlan(video: video, audio: audio, reasons: reasons)
    }

    /// One line for the import record: what was done to the file.
    var summary: String {
        isCopy
            ? "Copied without changing the picture or sound."
            : "Converted because " + reasons.joined(separator: " and ") + "."
    }
}

nonisolated enum RecordingImportError: LocalizedError, Equatable {
    case unsupportedType(String)
    case unreadable(String)
    case noPicture
    case protectedContent
    case notEnoughSpace
    case failed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unsupportedType(let name):
            return "\(name) is not a .mov, .mp4 or .m4v file."
        case .unreadable(let reason):
            return "The file could not be read. \(reason)"
        case .noPicture:
            return "The file has no picture to work on."
        case .protectedContent:
            return "The file is copy protected, so Lectern cannot read it."
        case .notEnoughSpace:
            return "There is not enough free space on the disk for a copy of the video."
        case .failed(let reason):
            return "The video could not be imported. \(reason)"
        case .cancelled:
            return "The import was cancelled."
        }
    }
}

/// What is kept about an imported take, beside the recording.
nonisolated struct RecordingImportRecord: Codable, Equatable, Sendable {
    static let fileSuffix = "_import.json"

    var version = 1
    /// The name of the file it came from. The file itself is never changed.
    var sourceName: String
    var importedAt: Date
    var summary: String

    static func write(_ record: RecordingImportRecord, forRecordingAt recordingURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: url(forRecordingAt: recordingURL), options: .atomic)
    }

    /// The record of a take, wherever its files are now, or nil for a take
    /// that was recorded in Lectern.
    static func read(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> RecordingImportRecord? {
        let fileURL = RecordingTakeSidecar.url(
            suffix: fileSuffix,
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory
        )
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RecordingImportRecord.self, from: data)
    }

    private static func url(forRecordingAt recordingURL: URL) -> URL {
        recordingURL.deletingLastPathComponent()
            .appendingPathComponent(recordingURL.deletingPathExtension().lastPathComponent + fileSuffix)
    }
}

nonisolated enum RecordingImportNaming {
    static let supportedExtensions: Set<String> = ["mov", "mp4", "m4v"]

    static func isSupported(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// `CameraRecord_2026-12-09_21-30-00.mov`, as a take recorded then would be called.
    static func recordingFileName(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "\(CapturedRecordingOutput.cameraOnlyFilePrefix)\(formatter.string(from: date)).mov"
    }

    /// A folder for a new take of the page, named as the recorder names it:
    /// "<project> - <page>", then "... 2", "... 3" for a later take.
    static func newSessionDirectory(
        inProject projectURL: URL,
        sessionName: String,
        fileManager: FileManager = .default
    ) -> URL {
        let baseName = RecordingTakeDiscovery.sanitizedRecordingPathComponent(sessionName)
        var candidate = projectURL.appendingPathComponent(baseName, isDirectory: true)
        var number = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = projectURL.appendingPathComponent("\(baseName) \(number)", isDirectory: true)
            number += 1
        }
        return candidate
    }
}
