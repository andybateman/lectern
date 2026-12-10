//
//  RecordingTakeSidecar.swift
//  Lectern
//
//  The files kept about a take, named after its recording. They move into
//  raw_data with it.
//

import Foundation

nonisolated enum RecordingTakeSidecar {
    /// The file wherever it currently is, or where it will be written: beside
    /// the recording.
    static func url(
        suffix: String,
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let fileName = recordingURL.deletingPathExtension().lastPathComponent + suffix
        let beside = recordingURL.deletingLastPathComponent().appendingPathComponent(fileName)
        let candidates = [
            sessionDirectory
                .appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
                .appendingPathComponent(fileName),
            beside,
            sessionDirectory.appendingPathComponent(fileName)
        ]
        return candidates.first { fileManager.fileExists(atPath: $0.path) } ?? beside
    }
}
