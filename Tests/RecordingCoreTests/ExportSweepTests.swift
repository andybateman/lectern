//
//  ExportSweepTests.swift
//  Lectern
//
//  What stays in the session folder after an export, and what deleting a take
//  removes.
//

import Foundation

private let take = "CameraRecord_2026-12-09_08-43-29"

func testExportSweepKeepsEarlierExports() throws {
    let fileManager = FileManager.default
    let session = fileManager.temporaryDirectory
        .appendingPathComponent("LecternExportSweep-\(UUID().uuidString)", isDirectory: true)
    let rawData = session.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
    defer { try? fileManager.removeItem(at: session) }
    try fileManager.createDirectory(at: session, withIntermediateDirectories: true)

    func write(_ name: String, in directory: URL = session) throws {
        try Data(name.utf8).write(to: directory.appendingPathComponent(name))
    }
    func exists(_ name: String, in directory: URL = session) -> Bool {
        fileManager.fileExists(atPath: directory.appendingPathComponent(name).path)
    }

    // The first export of a take, with captions.
    let recordingURL = session.appendingPathComponent("\(take).mov")
    for name in ["\(take).mov", "\(take)_script.txt", "\(take)_metrics.json", "\(take)_export.json", "\(take)_camera.mov", "\(take)_edited.mov"] {
        try write(name)
    }
    try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: [session.appendingPathComponent("\(take)_edited.mov")])
    try expect(exists("\(take).mov", in: rawData) && exists("\(take)_camera.mov", in: rawData), "The take and its camera track should move into raw_data")
    try expect(exists("\(take)_export.json", in: rawData), "The history should follow the take")
    try write("\(take)_edited.srt")
    try write("\(take)_edited.jpg")

    // A second export. A subtitle file of its name, left by something else, is out of date.
    try write("\(take)_edited_2.mov")
    try write("\(take)_edited_2.srt")
    try write("\(take)_edited_2.jpg")
    try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: [session.appendingPathComponent("\(take)_edited_2.mov")])
    try expect(exists("\(take)_edited.mov") && exists("\(take)_edited.srt"), "The first export and its subtitles should stay")
    try expect(exists("\(take)_edited_2.mov"), "The new export should stay")
    try expect(!exists("\(take)_edited_2.srt") && exists("\(take)_edited_2.srt", in: rawData), "Stale subtitles of the new export should move away")
    try expect(exists("\(take)_edited.jpg"), "The first export's thumbnail should stay")
    try expect(!exists("\(take)_edited_2.jpg") && exists("\(take)_edited_2.jpg", in: rawData), "A stale thumbnail of the new export should move away")

    // A shaped export and its thumbnail are exports too.
    try write("\(take)_edited_vertical.mov")
    try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: [session.appendingPathComponent("\(take)_edited_vertical.mov")])
    try write("\(take)_edited_vertical.jpg")
    try write("\(take)_edited_square.mov")
    try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: [session.appendingPathComponent("\(take)_edited_square.mov")])
    try expect(exists("\(take)_edited_vertical.mov") && exists("\(take)_edited_vertical.jpg"), "A shaped export and its thumbnail should stay")

    // A render that is not an export still leaves the exports alone.
    try write("\(take)_composited.mov")
    try write("\(take)_edited_video_tmp.mov")
    try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: session.appendingPathComponent("\(take)_composited.mov"))
    try expect(exists("\(take)_edited.mov") && exists("\(take)_edited_2.mov"), "Both exports should stay")
    try expect(exists("\(take)_edited_video_tmp.mov", in: rawData), "A temporary file should move away")

    // Deleting the take removes every export, sidecar, thumbnail and the history.
    try write("\(take)_edited_2.srt")
    try RecordingArtifactOrganizer.deleteArtifacts(
        for: CapturedRecordingOutput(outputURL: rawData.appendingPathComponent(recordingURL.lastPathComponent), cameraURL: nil, overlayMetadataURL: nil)
    )
    try expect(!fileManager.fileExists(atPath: session.path), "Nothing of the take should be left")
}
