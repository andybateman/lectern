//
//  RecordingTakeOutputName.swift
//  Lectern
//
//  The file names made from a take. Every export gets a name of its own, so a
//  later export never replaces an earlier one: <take>_edited, then
//  <take>_edited_2, _3 and so on.
//

import Foundation

nonisolated enum RecordingTakeOutputName {
    private static let recordingPrefixes = [
        "ScreenRecord_",
        "AreaRecord_",
        "WindowRecord_",
        CapturedRecordingOutput.cameraOnlyFilePrefix
    ]

    /// `_edited`, with an optional shape and number. " 2" is how an older
    /// export was renamed when two of the same name met in `raw_data`.
    private static let editedSuffix = "_edited(_(wide|square|vertical))?([_ ][0-9]+)?"

    static func isRecordingStem(_ stem: String) -> Bool {
        recordingPrefixes.contains { stem.hasPrefix($0) }
    }

    /// Anything the app makes from a take: camera tracks, renders, exports and
    /// temporary files. None of these is a take of its own.
    static func isGeneratedOutputStem(_ stem: String) -> Bool {
        matches(stem, "(_camera|_camera_only|_composited|_composited_video_tmp|_edited_video_tmp|\(editedSuffix))( [0-9]+)?$")
    }

    /// A finished export of a take, or one of the files that goes with it.
    static func isEditedExportStem(_ stem: String) -> Bool {
        isRecordingStem(stem) && matches(stem, "\(editedSuffix)$")
    }

    /// Where the next export of a take is rendered: beside the recording, under
    /// the first name no video holds in the session folder or `raw_data`.
    static func nextEditedURL(
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        shapeSuffix: String? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let takeStem = recordingURL.deletingPathExtension().lastPathComponent
        let baseStem = [takeStem, "edited", shapeSuffix].compactMap { $0 }.joined(separator: "_")
        let directories = exportDirectories(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)

        var number = 1
        while true {
            let fileName = (number == 1 ? baseStem : "\(baseStem)_\(number)") + ".mov"
            let isTaken = directories.contains {
                fileManager.fileExists(atPath: $0.appendingPathComponent(fileName).path)
            }
            if !isTaken {
                return recordingURL.deletingLastPathComponent().appendingPathComponent(fileName)
            }
            number += 1
        }
    }

    /// The exported videos of a take that are on disk now, oldest first.
    static func existingExports(
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> [URL] {
        let takeStem = recordingURL.deletingPathExtension().lastPathComponent
        let pattern = "^\(NSRegularExpression.escapedPattern(for: takeStem))\(editedSuffix)$"
        var found: [(url: URL, date: Date)] = []
        var seenPaths = Set<String>()

        for directory in exportDirectories(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory) {
            let contents = (try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            for url in contents where url.pathExtension.lowercased() == "mov" {
                guard matches(url.deletingPathExtension().lastPathComponent, pattern),
                      seenPaths.insert(url.standardizedFileURL.path).inserted
                else {
                    continue
                }
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                found.append((url, date ?? .distantPast))
            }
        }

        return found
            .sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
            }
            .map(\.url)
    }

    /// Moves a finished export from `raw_data` up into the session folder. If
    /// its name has been taken there meanwhile, it gets the next free one.
    static func moveExport(
        at exportURL: URL,
        toSessionDirectory sessionDirectory: URL,
        forRecordingAt recordingURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        var destinationURL = sessionDirectory.appendingPathComponent(exportURL.lastPathComponent)
        if fileManager.fileExists(atPath: destinationURL.path) {
            let freeName = nextEditedURL(
                forRecordingAt: recordingURL,
                sessionDirectory: sessionDirectory,
                fileManager: fileManager
            ).lastPathComponent
            destinationURL = sessionDirectory.appendingPathComponent(freeName)
        }

        try fileManager.moveItem(at: exportURL, to: destinationURL)
        return destinationURL
    }

    private static func exportDirectories(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> [URL] {
        var seenPaths = Set<String>()
        return [
            sessionDirectory,
            sessionDirectory.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true),
            recordingURL.deletingLastPathComponent()
        ].filter { seenPaths.insert($0.standardizedFileURL.path).inserted }
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}
