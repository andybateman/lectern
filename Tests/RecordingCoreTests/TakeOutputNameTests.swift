//
//  TakeOutputNameTests.swift
//  Lectern
//
//  Numbered export names, and telling a take from the files made from it.
//

import Foundation

private let take = "CameraRecord_2026-12-09_08-43-29"

/// A session folder with a `raw_data` folder in it, removed afterwards.
private func withSessionFolder(_ body: (URL, URL) throws -> Void) throws {
    let fileManager = FileManager.default
    let session = fileManager.temporaryDirectory
        .appendingPathComponent("LecternOutputName-\(UUID().uuidString)", isDirectory: true)
    let rawData = session.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
    defer { try? fileManager.removeItem(at: session) }
    try fileManager.createDirectory(at: rawData, withIntermediateDirectories: true)
    try body(session, rawData)
}

private func write(_ name: String, in directory: URL) throws {
    try Data(name.utf8).write(to: directory.appendingPathComponent(name))
}

func testTakeOutputNameStems() throws {
    let generated = [
        "_edited", "_edited_2", "_edited_12", "_edited 2", "_edited_vertical", "_edited_vertical_2",
        "_edited_video_tmp", "_composited", "_composited_video_tmp", "_camera", "_camera_only"
    ]
    for suffix in generated {
        try expect(RecordingTakeOutputName.isGeneratedOutputStem(take + suffix), "\(suffix) should be a generated file")
    }

    // A raw take ends in its time, and may have been renamed with a number.
    for stem in [take, "\(take)_2", "\(take) 2", "ScreenRecord_2026-06-10_17-33-36", "CameraRecord_edited-talk"] {
        try expect(!RecordingTakeOutputName.isGeneratedOutputStem(stem), "\(stem) should be a take")
    }

    for suffix in ["_edited", "_edited_2", "_edited_square", "_edited_vertical_2"] {
        try expect(RecordingTakeOutputName.isEditedExportStem(take + suffix), "\(suffix) should be an export")
    }
    for suffix in ["", "_camera", "_camera_only", "_composited", "_edited_video_tmp", "_script", "_export", "_metrics", "_overlay"] {
        try expect(!RecordingTakeOutputName.isEditedExportStem(take + suffix), "\(suffix) should not be an export")
    }
    try expect(!RecordingTakeOutputName.isEditedExportStem("notes_edited"), "A file that is not from a take is not an export")
}

func testTakeOutputNameNumbering() throws {
    try withSessionFolder { session, rawData in
        let recordingURL = rawData.appendingPathComponent("\(take).mov")
        try write("\(take).mov", in: rawData)

        func next(shape: String? = nil) -> URL {
            RecordingTakeOutputName.nextEditedURL(forRecordingAt: recordingURL, sessionDirectory: session, shapeSuffix: shape)
        }

        try expect(next().lastPathComponent == "\(take)_edited.mov", "The first export keeps its usual name")
        try expect(next().deletingLastPathComponent().lastPathComponent == "raw_data", "An export is rendered beside its take")

        try write("\(take)_edited.mov", in: session)
        try expect(next().lastPathComponent == "\(take)_edited_2.mov", "A name in the session folder is taken")
        try write("\(take)_edited_2.mov", in: rawData)
        try expect(next().lastPathComponent == "\(take)_edited_3.mov", "A name in raw_data is taken too")
        try expect(next(shape: "vertical").lastPathComponent == "\(take)_edited_vertical.mov", "Each shape numbers its own exports")

        // A subtitle file on its own does not hold a name.
        try write("\(take)_edited_3.srt", in: session)
        try expect(next().lastPathComponent == "\(take)_edited_3.mov", "Only a video holds a name")

        let exports = RecordingTakeOutputName.existingExports(forRecordingAt: recordingURL, sessionDirectory: session)
        try expect(
            Set(exports.map(\.lastPathComponent)) == ["\(take)_edited.mov", "\(take)_edited_2.mov"],
            "Both exports should be listed, and nothing else: \(exports.map(\.lastPathComponent))"
        )
    }
}

func testTakeOutputNameMoveNeverReplaces() throws {
    try withSessionFolder { session, rawData in
        let recordingURL = rawData.appendingPathComponent("\(take).mov")
        try write("\(take)_edited.mov", in: session)
        let rendered = rawData.appendingPathComponent("\(take)_edited.mov")
        try Data("new".utf8).write(to: rendered)

        let moved = try RecordingTakeOutputName.moveExport(at: rendered, toSessionDirectory: session, forRecordingAt: recordingURL)
        try expect(moved.lastPathComponent == "\(take)_edited_2.mov", "A taken name should give the next one: \(moved.lastPathComponent)")
        try expect((try? String(contentsOf: moved, encoding: .utf8)) == "new", "The new export should be the one moved")
        try expect(
            (try? String(contentsOf: session.appendingPathComponent("\(take)_edited.mov"), encoding: .utf8)) == "\(take)_edited.mov",
            "The earlier export should be unchanged"
        )
    }
}

func testTakeDiscoveryIgnoresNumberedExports() throws {
    let fileManager = FileManager.default
    let project = fileManager.temporaryDirectory
        .appendingPathComponent("LecternNumberedExports-\(UUID().uuidString)", isDirectory: true)
    let session = project.appendingPathComponent("Talk - Intro", isDirectory: true)
    let rawData = session.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
    defer { try? fileManager.removeItem(at: project) }
    try fileManager.createDirectory(at: rawData, withIntermediateDirectories: true)

    try write("\(take).mov", in: rawData)
    for name in ["\(take)_edited.mov", "\(take)_edited_2.mov", "\(take)_edited_vertical_2.mov"] {
        try write(name, in: session)
    }

    let takes = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Talk", markdownTitle: "Intro")
    try expect(takes.count == 1, "Exports should not be listed as takes: \(takes.map(\.capturedOutput.outputURL.lastPathComponent))")
}

/// A camera only session as it is on disk after an export, for a page whose
/// title ends in a number.
func testCameraOnlyTakesOfANumberedPage() throws {
    let fileManager = FileManager.default
    let project = fileManager.temporaryDirectory
        .appendingPathComponent("LecternNumberedPage-\(UUID().uuidString)", isDirectory: true)
    defer { try? fileManager.removeItem(at: project) }

    func session(_ folder: String, _ stem: String) throws {
        let sessionURL = project.appendingPathComponent(folder, isDirectory: true)
        let rawData = sessionURL.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: rawData, withIntermediateDirectories: true)
        for name in ["\(stem).mov", "\(stem)_script.txt", "\(stem)_metrics.json"] {
            try write(name, in: rawData)
        }
        try write("\(stem)_edited.mov", in: sessionURL)
    }
    func takes(_ page: String) -> [String] {
        RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Test Projects", markdownTitle: page)
            .map(\.capturedOutput.outputURL.lastPathComponent)
            .sorted()
    }

    let first = "CameraRecord_2026-12-09_08-43-29"
    try session("Test Projects - Run Through 1", first)
    try expect(takes("Run Through 1") == ["\(first).mov"], "The take should be found, and its export not counted: \(takes("Run Through 1"))")
    try expect(takes("Run Through").isEmpty, "Another page's first take folder should not be claimed: \(takes("Run Through"))")

    // A second take of the same page.
    let second = "CameraRecord_2026-12-09_09-10-00"
    try session("Test Projects - Run Through 1 2", second)
    try expect(takes("Run Through 1") == ["\(first).mov", "\(second).mov"], "Both takes should be listed: \(takes("Run Through 1"))")

    // Later takes of a page with no number in its title.
    try session("Test Projects - Intro", "CameraRecord_2026-12-09_10-00-00")
    try session("Test Projects - Intro 12", "CameraRecord_2026-12-09_11-00-00")
    try expect(takes("Intro").count == 2, "Numbered take folders should still be found: \(takes("Intro"))")
}
