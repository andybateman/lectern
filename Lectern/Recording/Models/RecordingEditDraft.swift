//
//  RecordingEditDraft.swift
//  Lectern
//
//  The edit of a take as it stands, kept in <take>_edit.json and written after
//  every change, so that closing the editor loses nothing but the undo history.
//

import Foundation

nonisolated struct RecordingEditDraft: Equatable, Sendable {
    static let currentVersion = 1
    static let fileSuffix = "_edit.json"

    var decision: RecordingEditDecision
    var savedAt: Date

    private struct File: Codable {
        var version: Int
        var savedAt: Date
        var cuts: [RecordingEditCut]
        var removals: [RecordingEditRemoval]
        /// Absent in a file saved before cuts could be moved.
        var order: [UUID]?
    }

    private struct Version: Decodable {
        var version: Int
    }

    static func url(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> URL {
        RecordingTakeSidecar.url(suffix: fileSuffix, forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
    }

    /// Nil when there is no saved edit that this build can read.
    static func read(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> RecordingEditDraft? {
        let fileURL = url(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
        guard let data = try? Data(contentsOf: fileURL) else { return nil }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let version = try? decoder.decode(Version.self, from: data).version,
              version <= currentVersion,
              let file = try? decoder.decode(File.self, from: data),
              !file.cuts.isEmpty
        else {
            return nil
        }
        return RecordingEditDraft(
            decision: RecordingEditDecision(cuts: file.cuts, removals: file.removals, order: file.order),
            savedAt: file.savedAt
        )
    }

    /// - Returns: False if nothing was written.
    @discardableResult
    static func write(
        _ decision: RecordingEditDecision,
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        date: Date = Date()
    ) -> Bool {
        let fileURL = url(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)

        // A file from a newer build is not rewritten.
        if let data = try? Data(contentsOf: fileURL), !data.isEmpty,
           (try? JSONDecoder().decode(Version.self, from: data).version).map({ $0 > currentVersion }) ?? false {
            print("⚠️  Saved edit left as it is, this build cannot read it: \(fileURL.lastPathComponent)")
            return false
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let file = File(
                version: currentVersion,
                savedAt: date,
                cuts: decision.cuts,
                removals: decision.removals,
                order: decision.order
            )
            try encoder.encode(file).write(to: fileURL, options: .atomic)
            return true
        } catch {
            print("⚠️  Failed to save the edit: \(error.localizedDescription)")
            return false
        }
    }

    /// The newer of the saved edit and what was last exported, which is where
    /// "Edit cuts" starts. Nil for the whole take.
    static func latest(
        draft: RecordingEditDraft?,
        lastExport: RecordingExportRecord?
    ) -> RecordingEditDecision? {
        let exported = lastExport?.decision
        guard let draft else { return exported }
        guard let exported, let lastExport, lastExport.date >= draft.savedAt else { return draft.decision }
        return exported
    }

    /// Whether the saved edit is something other than what was last exported.
    static func differs(_ draft: RecordingEditDraft?, from lastExport: RecordingExportRecord?) -> Bool {
        guard let draft else { return false }
        return draft.decision.numbered != lastExport?.decision?.numbered
    }
}
