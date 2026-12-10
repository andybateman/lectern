//
//  ExportHistoryTests.swift
//  Lectern
//
//  The <take>_export.json record of each export.
//

import Foundation

private let take = "CameraRecord_2026-12-09_08-43-29"

private func withTake(_ body: (_ recordingURL: URL, _ session: URL, _ historyURL: URL) throws -> Void) throws {
    let fileManager = FileManager.default
    let session = fileManager.temporaryDirectory
        .appendingPathComponent("LecternExportHistory-\(UUID().uuidString)", isDirectory: true)
    defer { try? fileManager.removeItem(at: session) }
    try fileManager.createDirectory(at: session, withIntermediateDirectories: true)
    try body(
        session.appendingPathComponent("\(take).mov"),
        session,
        session.appendingPathComponent("\(take)_export.json")
    )
}

private func record(captions: Bool) -> RecordingExportRecord {
    RecordingExportRecord(
        // Whole seconds, which is what the file keeps.
        date: Date(timeIntervalSince1970: 1_796_800_000),
        settings: RecordingExportSettings(resolutionPreset: .p1080, bitRatePreset: .high, captionsEnabled: captions),
        cuts: [
            RecordingEditCut(startTime: 0, endTime: 4, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle),
            RecordingEditCut(startTime: 6, endTime: 9.5, layoutMode: .screenWithCamera, cameraFrame: .defaultCameraFrame, cameraShape: .roundedBox)
        ],
        appBuild: "13"
    )
}

func testExportHistoryRoundTrip() throws {
    try withTake { recordingURL, session, historyURL in
        try expect(RecordingExportHistory.read(forRecordingAt: recordingURL, sessionDirectory: session) == nil, "A new take has no history")

        var first = record(captions: false)
        var second = record(captions: true)
        try expect(RecordingExportHistory.begin(first, forRecordingAt: recordingURL, sessionDirectory: session), "The first export should be noted")
        try expect(
            RecordingExportHistory.read(forRecordingAt: recordingURL, sessionDirectory: session)?.lastExport == nil,
            "An export that has not finished is not the last export"
        )
        RecordingExportHistory.finish(id: first.id, outputFileName: "\(take)_edited.mov", forRecordingAt: recordingURL, sessionDirectory: session)
        RecordingExportHistory.begin(second, forRecordingAt: recordingURL, sessionDirectory: session)
        RecordingExportHistory.finish(id: second.id, outputFileName: "\(take)_edited_2.mov", forRecordingAt: recordingURL, sessionDirectory: session)
        first.outputFileName = "\(take)_edited.mov"
        second.outputFileName = "\(take)_edited_2.mov"

        let history = RecordingExportHistory.read(forRecordingAt: recordingURL, sessionDirectory: session)
        try expect(history?.exports == [first, second], "Settings and cuts should survive a round trip")
        try expect(history?.lastExport == second, "The newest export is the last one")
        try expect(history?.record(forOutputFileName: "\(take)_edited.mov") == first, "An export should be found by its file")

        // A failed export leaves no trace.
        let failed = record(captions: true)
        RecordingExportHistory.begin(failed, forRecordingAt: recordingURL, sessionDirectory: session)
        RecordingExportHistory.finish(id: failed.id, outputFileName: nil, forRecordingAt: recordingURL, sessionDirectory: session)
        try expect(
            RecordingExportHistory.read(forRecordingAt: recordingURL, sessionDirectory: session)?.exports == [first, second],
            "A failed export should be forgotten"
        )

        // Once the take moves into raw_data, so does the history.
        let rawData = session.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: rawData, withIntermediateDirectories: true)
        let movedURL = rawData.appendingPathComponent(historyURL.lastPathComponent)
        try FileManager.default.moveItem(at: historyURL, to: movedURL)
        try expect(
            RecordingExportHistory.url(forRecordingAt: recordingURL, sessionDirectory: session).path == movedURL.path,
            "The history should be found in raw_data"
        )
    }
}

func testExportHistoryTolerance() throws {
    try withTake { recordingURL, session, historyURL in
        func read() -> RecordingExportHistory? {
            RecordingExportHistory.read(forRecordingAt: recordingURL, sessionDirectory: session)
        }
        func writeFile(_ text: String) throws {
            try text.write(to: historyURL, atomically: true, encoding: .utf8)
        }

        // Unknown fields and values, a field missing, and one damaged entry.
        try writeFile(#"""
        {"version": 1, "later": true, "exports": [
          {"outputFileName": "a.mov", "mystery": 3,
           "settings": {"resolutionPreset": "p8K", "captionsEnabled": true, "aspectRatio": "vertical"},
           "cuts": [{"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "startTime": 0, "endTime": 1,
                     "layoutMode": "hologram", "cameraFrame": {"x": 0, "y": 0, "width": 0.2, "height": 0.2}, "cameraShape": "circle"}]},
          "not an object"
        ]}
        """#)
        let tolerant = read()
        try expect(tolerant?.exports.count == 1, "A damaged entry should be skipped, not the whole file")
        try expect(tolerant?.lastExport?.settings.captionsEnabled == true, "Known fields should still load")
        try expect(tolerant?.lastExport?.settings.eyeContactEnabled == false, "A missing switch should be off")
        try expect(tolerant?.lastExport?.settings.resolutionPreset == RecordingExportSettings.default.resolutionPreset, "An unknown preset should fall back")
        try expect(tolerant?.lastExport?.cuts.isEmpty == true, "Cuts that cannot be read should be dropped, not guessed")

        // A newer build's file is ignored, and never written over.
        let newer = #"{"version": 2, "exports": "something else"}"#
        try writeFile(newer)
        try expect(read() == nil, "A newer history should be ignored")
        try expect(!RecordingExportHistory.begin(record(captions: false), forRecordingAt: recordingURL, sessionDirectory: session), "A newer history should not be written")
        try expect((try? String(contentsOf: historyURL, encoding: .utf8)) == newer, "A newer history should be unchanged")

        let garbage = "not json"
        try writeFile(garbage)
        try expect(read() == nil, "A damaged history should be ignored")
        RecordingExportHistory.begin(record(captions: false), forRecordingAt: recordingURL, sessionDirectory: session)
        try expect((try? String(contentsOf: historyURL, encoding: .utf8)) == garbage, "A damaged history should be unchanged")

        try writeFile("")
        try expect(read() == nil, "An empty file is no history")
        try expect(RecordingExportHistory.begin(record(captions: false), forRecordingAt: recordingURL, sessionDirectory: session), "An empty file can be filled")
        try expect(read()?.exports.count == 1, "The export should be noted")
    }
}

func testExportSettingsDecodingDefaults() throws {
    let settings = try JSONDecoder().decode(RecordingExportSettings.self, from: Data("{}".utf8))
    try expect(settings == RecordingExportSettings.default, "Nothing recorded should mean today's defaults")
}

final class MemoryPreferenceStore: RecordingExportPreferenceStore {
    private var values: [String: Data] = [:]

    func data(forKey defaultName: String) -> Data? { values[defaultName] }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value as? Data }
}

func testExportPreferencesRememberLastUsed() throws {
    let preferences = RecordingExportPreferences(store: MemoryPreferenceStore())
    try expect(preferences.settings == RecordingExportSettings.default, "Nothing used yet should mean the defaults")

    let chosen = RecordingExportSettings(resolutionPreset: .p720, bitRatePreset: .low, captionsEnabled: true, eyeContactEnabled: true)
    let available = GazeAvailability.available(modelsDirectory: URL(fileURLWithPath: "/"))
    let missing = GazeAvailability.unavailable(reason: GazeAvailability.noCameraReason)
    preferences.remember(chosen, eyeContact: available)
    try expect(preferences.settings == chosen, "The choices last used should come back")

    let unavailable = preferences.settings.gated(by: missing)
    try expect(!unavailable.eyeContactEnabled, "Eye contact should not run where it is unavailable")
    try expect(unavailable.captionsEnabled, "Other choices should be unchanged")
    try expect(preferences.settings.gated(by: available) == chosen, "An available eye contact choice should run")

    preferences.remember(unavailable, eyeContact: missing)
    try expect(preferences.settings.eyeContactEnabled, "A take that cannot have eye contact should not switch it off")
    preferences.remember(unavailable, eyeContact: available)
    try expect(!preferences.settings.eyeContactEnabled, "Switching eye contact off should be remembered")
}
