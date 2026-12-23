import Foundation

// What build 0.34 wrote, kept as it was. With no logo, no images and no
// cutaways an export, a saved edit and an export record must still be these
// bytes, so that an older build reads them and a re-export is the same.

private let goldenIDs = (0..<4).map { UUID(uuidString: "00000000-0000-0000-0000-00000000000\($0)")! }

private func goldenDecision() -> RecordingEditDecision {
    let first = RecordingEditCut(
        id: goldenIDs[0], startTime: 0, endTime: 10, layoutMode: .cameraFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle, number: 1
    )
    let second = RecordingEditCut(
        id: goldenIDs[1], startTime: 10, endTime: 20, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle, number: 2
    )
    let removal = RecordingEditRemoval(
        id: goldenIDs[2], startTime: 4, endTime: 5, reason: .pause,
        isEnabled: true, confidence: .high, isUserAdjusted: false
    )
    return RecordingEditDecision(cuts: [first, second], removals: [removal], order: [goldenIDs[1], goldenIDs[0]])
}

private func text(_ data: Data) -> String {
    String(bytes: data, encoding: .utf8) ?? ""
}

private func compactEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    return encoder
}

// swiftlint:disable line_length
private let goldenSettings = #"""
{"aspectRatio":"original","bitRatePreset":"medium","captionAppearance":"standard","captionPlacement":"lower","captionSize":"medium","captionsEnabled":false,"evenVolume":true,"eyeContactEnabled":false,"namedCopyEnabled":true,"noiseReduction":0.7,"presetID":"","resolutionPreset":"p4K","thumbnailEnabled":false,"webVTTEnabled":false}
"""#

private let goldenRecord = #"""
{"appBuild":"34","copyFileNames":[],"cuts":[{"cameraFrame":{"height":0.24,"width":0.24,"x":0.68,"y":0.08},"cameraShape":{"circle":{}},"endTime":10,"id":"00000000-0000-0000-0000-000000000000","layoutMode":"cameraFullScreen","number":1,"startTime":0},{"cameraFrame":{"height":0.24,"width":0.24,"x":0.68,"y":0.08},"cameraShape":{"circle":{}},"endTime":20,"id":"00000000-0000-0000-0000-000000000001","layoutMode":"screenFullScreen","number":2,"startTime":10}],"date":"2027-01-15T08:00:00Z","id":"00000000-0000-0000-0000-000000000003","madeNamedCopy":false,"order":["00000000-0000-0000-0000-000000000001","00000000-0000-0000-0000-000000000000"],"outputFileName":"out.mp4","removals":[{"confidence":"high","endTime":5,"id":"00000000-0000-0000-0000-000000000002","isEnabled":true,"isUserAdjusted":false,"reason":"pause","startTime":4}],"settings":{"aspectRatio":"original","bitRatePreset":"medium","captionAppearance":"standard","captionPlacement":"lower","captionSize":"medium","captionsEnabled":false,"evenVolume":true,"eyeContactEnabled":false,"namedCopyEnabled":true,"noiseReduction":0.7,"presetID":"","resolutionPreset":"p4K","thumbnailEnabled":false,"webVTTEnabled":false}}
"""#

private let goldenDecisionJSON = #"""
{"cuts":[{"cameraFrame":{"height":0.24,"width":0.24,"x":0.68,"y":0.08},"cameraShape":{"circle":{}},"endTime":10,"id":"00000000-0000-0000-0000-000000000000","layoutMode":"cameraFullScreen","number":1,"startTime":0},{"cameraFrame":{"height":0.24,"width":0.24,"x":0.68,"y":0.08},"cameraShape":{"circle":{}},"endTime":20,"id":"00000000-0000-0000-0000-000000000001","layoutMode":"screenFullScreen","number":2,"startTime":10}],"order":["00000000-0000-0000-0000-000000000001","00000000-0000-0000-0000-000000000000"],"removals":[{"confidence":"high","endTime":5,"id":"00000000-0000-0000-0000-000000000002","isEnabled":true,"isUserAdjusted":false,"reason":"pause","startTime":4}]}
"""#

private let goldenDraft = #"""
{
  "cuts" : [
    {
      "cameraFrame" : {
        "height" : 0.24,
        "width" : 0.24,
        "x" : 0.68,
        "y" : 0.08
      },
      "cameraShape" : {
        "circle" : {

        }
      },
      "endTime" : 10,
      "id" : "00000000-0000-0000-0000-000000000000",
      "layoutMode" : "cameraFullScreen",
      "number" : 1,
      "startTime" : 0
    },
    {
      "cameraFrame" : {
        "height" : 0.24,
        "width" : 0.24,
        "x" : 0.68,
        "y" : 0.08
      },
      "cameraShape" : {
        "circle" : {

        }
      },
      "endTime" : 20,
      "id" : "00000000-0000-0000-0000-000000000001",
      "layoutMode" : "screenFullScreen",
      "number" : 2,
      "startTime" : 10
    }
  ],
  "order" : [
    "00000000-0000-0000-0000-000000000001",
    "00000000-0000-0000-0000-000000000000"
  ],
  "removals" : [
    {
      "confidence" : "high",
      "endTime" : 5,
      "id" : "00000000-0000-0000-0000-000000000002",
      "isEnabled" : true,
      "isUserAdjusted" : false,
      "reason" : "pause",
      "startTime" : 4
    }
  ],
  "savedAt" : "2027-01-15T08:00:00Z",
  "version" : 1
}
"""#

// swiftlint:enable line_length

/// The settings of an export with no logo are written as in 0.34, and read back the same.
func testSettingsWithoutALogoAreWrittenAsBefore() throws {
    let data = try compactEncoder().encode(RecordingExportSettings.default)
    try expect(text(data) == goldenSettings, "The default settings changed: \(text(data))")
    let back = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(goldenSettings.utf8))
    try expect(back.logo == nil, "An older record has no logo")
    try expect(back == RecordingExportSettings.default, "An older record reads as the default")
}

/// A logo is written and read back, and an unreadable one is the same as none.
func testSettingsKeepALogo() throws {
    var settings = RecordingExportSettings.default
    settings.logo = LogoChoice(presetID: "abc", name: "Mark")
    let data = try compactEncoder().encode(settings)
    let back = try JSONDecoder().decode(RecordingExportSettings.self, from: data)
    try expect(back.logo == LogoChoice(presetID: "abc", name: "Mark"), "The logo is repeated by a re-export")

    var text = text(data)
    text = text.replacingOccurrences(of: "\"logo\":{\"name\":\"Mark\",\"presetID\":\"abc\"}", with: "\"logo\":7")
    let damaged = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(text.utf8))
    try expect(damaged.logo == nil, "A logo that cannot be read is none")
}

/// An export record with no logo is written as in 0.34.
func testExportRecordWithoutALogoIsWrittenAsBefore() throws {
    let decision = goldenDecision()
    var record = RecordingExportRecord(
        date: Date(timeIntervalSince1970: 1_800_000_000), outputFileName: "out.mp4", settings: .default,
        cuts: decision.cuts, removals: decision.removals, order: decision.order, appBuild: "34"
    )
    record.id = goldenIDs[3]
    let data = try compactEncoder().encode(record)
    try expect(text(data) == goldenRecord, "The export record changed")

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let back = try decoder.decode(RecordingExportRecord.self, from: Data(goldenRecord.utf8))
    try expect(back == record, "An 0.34 export record reads back as it was")
}

/// An edit with no images is written as in 0.34, as the decision and as the saved edit, and 0.34's files read back.
func testEditWithoutImagesIsWrittenAsBefore() throws {
    let data = try compactEncoder().encode(goldenDecision())
    try expect(text(data) == goldenDecisionJSON, "The decision changed: \(text(data))")
    let back = try JSONDecoder().decode(RecordingEditDecision.self, from: Data(goldenDecisionJSON.utf8))
    try expect(back == goldenDecision(), "A 0.34 decision reads back as it was")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-golden-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let recording = folder.appendingPathComponent("CameraRecord_x.mov")
    FileManager.default.createFile(atPath: recording.path, contents: Data())
    RecordingEditDraft.write(
        goldenDecision(), forRecordingAt: recording, sessionDirectory: folder,
        date: Date(timeIntervalSince1970: 1_800_000_000)
    )
    let written = try Data(contentsOf: RecordingEditDraft.url(forRecordingAt: recording, sessionDirectory: folder))
    try expect(text(written) == goldenDraft, "The saved edit changed:\n\(text(written))")

    // The saved edit of 0.34 is read by this build.
    try Data(goldenDraft.utf8).write(to: RecordingEditDraft.url(forRecordingAt: recording, sessionDirectory: folder))
    let read = RecordingEditDraft.read(forRecordingAt: recording, sessionDirectory: folder)
    try expect(read?.decision == goldenDecision(), "A 0.34 saved edit reads back as it was")
}

/// With nothing chosen and nothing added the export has nothing to put on a frame.
func testNothingAddedMeansNothingMade() throws {
    var notes: [String] = []
    let overlays = RecordingFrameOverlays.make(
        settings: .default, frameSize: CGSize(width: 1920, height: 1080), nameCaptionEnabled: false, notes: &notes
    )
    try expect(overlays == nil && notes.isEmpty, "No logo and no images give no overlays and no notes")
}
