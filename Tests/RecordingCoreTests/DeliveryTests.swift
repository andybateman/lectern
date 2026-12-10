//
//  DeliveryTests.swift
//  Lectern
//
//  The named MP4 copy: its name, where it goes, and that later exports and
//  deleting the take treat it properly.
//

import AVFoundation
import Foundation

private let take = "CameraRecord_2026-12-09_08-43-29"
private let auckland = TimeZone(identifier: "Pacific/Auckland")!

private func withTemporaryFolder(_ body: (URL) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("LecternDelivery-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try await body(root)
}

private func folder(_ path: String, in root: URL) throws -> URL {
    let url = root.appendingPathComponent(path, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func exists(_ name: String, in directory: URL) -> Bool {
    FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
}

private func write(_ name: String, in directory: URL) throws {
    try Data(name.utf8).write(to: directory.appendingPathComponent(name))
}

/// One second of grey, 10 frames a second.
private func writeMovie(to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: 320,
        AVVideoHeightKey: 240
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    guard writer.startWriting() else { throw TestFailure.failed("Could not write a test movie") }
    writer.startSession(atSourceTime: .zero)

    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_32BGRA, nil, &buffer)
    guard let buffer else { throw TestFailure.failed("Could not make a test frame") }
    CVPixelBufferLockBaseAddress(buffer, [])
    memset(CVPixelBufferGetBaseAddress(buffer), 128, CVPixelBufferGetDataSize(buffer))
    CVPixelBufferUnlockBaseAddress(buffer, [])

    for frame in 0..<10 {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(5))
        }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 10, timescale: 10))
    await writer.finishWriting()
    try expect(writer.status == .completed, "The test movie should be written")
}

/// The four-character names of an MP4's top-level boxes, in order.
private func boxNames(of url: URL) throws -> [String] {
    let data = try Data(contentsOf: url)
    var names: [String] = []
    var offset = 0
    while offset + 8 <= data.count {
        var size = data[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
        names.append(String(decoding: data[offset + 4..<offset + 8], as: UTF8.self))
        if size == 1, offset + 16 <= data.count {
            size = data[offset + 8..<offset + 16].reduce(0) { $0 << 8 | Int($1) }
        }
        guard size >= 8 else { break }
        offset += size
    }
    return names
}

func testExportNamingStem() throws {
    let date = Date(timeIntervalSince1970: 1_796_760_000) // 9 December 2026 in Auckland
    func stem(_ title: String) -> String {
        RecordingExportNaming.stem(pageTitle: title, date: date, timeZone: auckland)
    }
    try expect(stem("Team update") == "2026-12-09 Team update", stem("Team update"))
    try expect(stem("Plans: next / last?") == "2026-12-09 Plans- next - last-", stem("Plans: next / last?"))
    try expect(stem("  ") == "2026-12-09 Untitled", stem("  "))
    let long = stem(String(repeating: "好", count: 120))
    try expect(long.utf8.count <= 200, "A long title should fit in a file name, got \(long.utf8.count) bytes")
}

func testExportNamingPageTitle() async throws {
    try await withTemporaryFolder { root in
        let project = try folder("Talks", in: root)
        func expectTitle(_ sessionName: String, _ expected: String, _ message: String) throws {
            let session = try folder(sessionName, in: project)
            let title = RecordingExportNaming.pageTitle(
                forRecordingAt: session.appendingPathComponent("\(take).mov"),
                sessionDirectory: session
            )
            try expect(title == expected, "\(message): got \(title)")
        }

        // A take recorded before titles were saved is named from its folder.
        try write("Welcome - part one.md", in: project)
        try expectTitle("Talks - Welcome - part one", "Welcome - part one", "A title with a dash of its own should be whole")
        try expectTitle("Talks - Welcome - part one 2", "Welcome - part one", "A later take's number should go")
        try write("Sprint 12.md", in: project)
        try expectTitle("Talks - Sprint 12", "Sprint 12", "A page's own number should stay")
        try expectTitle("Talks - Sprint 12 3", "Sprint 12", "Only the take number should go")
        _ = try folder("Talks - Old name", in: project)
        try expectTitle("Talks - Old name 2", "Old name", "An earlier folder shows that the number is the take's")
        try expectTitle("Talks - Gone 7", "Gone 7", "With nothing to go by, the number stays")

        // A saved title wins, wherever the take's files have got to.
        let session = try folder("Talks - Welcome - part one", in: project)
        let recordingURL = session.appendingPathComponent("\(take).mov")
        RecordingExportNaming.savePageTitle(" What we did: May ", forRecordingAt: recordingURL)
        try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: session.appendingPathComponent("\(take)_edited.mov"))
        try expect(!exists("\(take)_page.txt", in: session), "The title should go into raw_data with the take")
        try expect(
            RecordingExportNaming.pageTitle(forRecordingAt: recordingURL, sessionDirectory: session) == "What we did: May",
            "The saved title should be used"
        )
    }
}

func testExportFolderStore() async throws {
    try await withTemporaryFolder { root in
        let store = RecordingExportFolderStore(store: MemoryPreferenceStore())
        try expect(store.folder == nil, "No folder to begin with")

        let chosen = try folder("Shared", in: root)
        store.choose(chosen)
        try expect(store.folder?.resolvingSymlinksInPath().path == chosen.resolvingSymlinksInPath().path, "The folder should come back")

        let renamed = root.appendingPathComponent("Shared videos", isDirectory: true)
        try FileManager.default.moveItem(at: chosen, to: renamed)
        try expect(store.folder?.lastPathComponent == "Shared videos", "A renamed folder should be followed, got \(store.folder?.path ?? "nil")")

        try FileManager.default.removeItem(at: renamed)
        try expect(store.folder != nil, "A folder that has gone should still be reported")
        store.clear()
        try expect(store.folder == nil, "Clearing should forget it")
    }
}

func testNamedCopyDelivery() async throws {
    try await withTemporaryFolder { root in
        let session = try folder("session", in: root)
        let shared = try folder("shared", in: root)
        let video = session.appendingPathComponent("\(take)_edited.mov")
        try await writeMovie(to: video)
        try write("\(take)_edited.srt", in: session)
        try write("\(take)_edited.txt", in: session)
        try write("\(take)_script.txt", in: session)

        let first = await RecordingDeliveryExporter.deliver(videoAt: video, stem: "2026-12-09 Tour", folder: shared, sessionDirectory: session)
        try expect(first.notes.isEmpty, "A good folder needs no note: \(first.notes)")
        try expect(
            Set(first.files.map(\.lastPathComponent)) == ["2026-12-09 Tour.mp4", "2026-12-09 Tour.srt", "2026-12-09 Tour.txt"],
            "The copy should have its captions and transcript, not the script: \(first.files.map(\.lastPathComponent))"
        )
        guard let copy = first.videoURL else { throw TestFailure.failed("There should be a video") }
        let boxes = try boxNames(of: copy)
        try expect(boxes.first == "ftyp" && boxes.dropFirst().first == "moov", "The MP4 should start playing before it has all arrived: \(boxes)")
        let duration = try await AVURLAsset(url: copy).load(.duration).seconds
        try expect(abs(duration - 1) < 0.05, "The copy should be as long as the export: \(duration)")

        // Nothing is replaced, even when only a sidecar has the name.
        try FileManager.default.removeItem(at: copy)
        let second = await RecordingDeliveryExporter.deliver(videoAt: video, stem: "2026-12-09 Tour", folder: shared, sessionDirectory: session)
        try expect(second.videoURL?.lastPathComponent == "2026-12-09 Tour 2.mp4", "\(second.videoURL?.lastPathComponent ?? "nil")")
        try expect(exists("2026-12-09 Tour.srt", in: shared), "The earlier files should be left")

        // With no folder, or one that has gone, the copy stays with the take.
        let local = await RecordingDeliveryExporter.deliver(videoAt: video, stem: "2026-12-09 Tour", folder: nil, sessionDirectory: session)
        try expect(local.notes.isEmpty && exists("2026-12-09 Tour.mp4", in: session), "No folder: the copy goes in the take's folder")
        let missing = root.appendingPathComponent("missing", isDirectory: true)
        let fallback = await RecordingDeliveryExporter.deliver(videoAt: video, stem: "2026-12-09 Tour", folder: missing, sessionDirectory: session)
        try expect(fallback.videoURL?.lastPathComponent == "2026-12-09 Tour 2.mp4", "A missing folder falls back to the take's folder")
        try expect(fallback.notes.count == 1 && fallback.notes[0].contains(missing.path), "And says so: \(fallback.notes)")
        try expect(!FileManager.default.fileExists(atPath: missing.path), "The missing folder should not be made")
    }
}

func testNamedCopySurvivesSweepAndGoesWithTake() async throws {
    try await withTemporaryFolder { root in
        let session = try folder("session", in: root)
        let recordingURL = session.appendingPathComponent("\(take).mov")
        try write("\(take).mov", in: session)
        let copies = ["2026-12-09 Tour.mp4", "2026-12-09 Tour.txt", "2026-12-09 Tour.jpg"]
        for name in copies + ["\(take)_edited.mov", "\(take)_edited.jpg", "Notes.txt"] {
            try write(name, in: session)
        }
        let record = RecordingExportRecord(settings: .default, cuts: [], appBuild: "20")
        RecordingExportHistory.begin(record, forRecordingAt: recordingURL, sessionDirectory: session)
        RecordingExportHistory.finish(id: record.id, outputFileName: "\(take)_edited.mov", forRecordingAt: recordingURL, sessionDirectory: session)
        func madeNamedCopy() -> Bool? {
            RecordingExportHistory.read(forRecordingAt: recordingURL, sessionDirectory: session)?.lastExport?.madeNamedCopy
        }
        try expect(madeNamedCopy() == false, "An export has no named copy until one is saved")
        // A copy saved to another folder leaves nothing here to list.
        RecordingExportHistory.addCopies([], id: record.id, forRecordingAt: recordingURL, sessionDirectory: session)
        try expect(madeNamedCopy() == true, "A copy saved elsewhere should still be noted")
        RecordingExportHistory.addCopies(copies, id: record.id, forRecordingAt: recordingURL, sessionDirectory: session)

        // The next export tidies the folder, as a later one does again once
        // the history is in raw_data.
        for number in [2, 3] {
            try write("\(take)_edited_\(number).mov", in: session)
            try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: session.appendingPathComponent("\(take)_edited_\(number).mov"))
            try expect(copies.allSatisfy { exists($0, in: session) }, "Named copies should stay in the take's folder")
            try expect(exists("\(take)_edited.jpg", in: session), "The thumbnail of an earlier export should stay")
        }
        try expect(!exists("Notes.txt", in: session), "Other files are still tidied away")

        let rawData = session.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
        try FileManager.default.removeItem(at: rawData.appendingPathComponent("Notes.txt"))
        try RecordingArtifactOrganizer.deleteArtifacts(for: CapturedRecordingOutput(
            outputURL: rawData.appendingPathComponent("\(take).mov"),
            cameraURL: nil,
            overlayMetadataURL: nil
        ))
        try expect(!FileManager.default.fileExists(atPath: session.path), "Deleting the take should take its copies too")
    }
}

/// A re-export starts from the saved settings.
func testExportSettingsKeepNamedCopy() throws {
    var settings = RecordingExportSettings.default
    try expect(settings.delivery.savesNamedCopy, "A named copy is made unless switched off")
    settings.delivery.savesNamedCopy = false
    let preferences = RecordingExportPreferences(store: MemoryPreferenceStore())
    preferences.remember(settings, eyeContact: .unavailable(reason: GazeAvailability.noCameraReason))
    try expect(!preferences.settings.delivery.savesNamedCopy, "Switching the copy off should be remembered")

    settings.delivery.folder = URL(fileURLWithPath: "/tmp")
    let decoded = try JSONDecoder().decode(RecordingExportSettings.self, from: JSONEncoder().encode(settings))
    try expect(decoded.delivery.folder == nil, "The folder is not saved with an export")
    let older = try JSONDecoder().decode(RecordingExportSettings.self, from: Data("{}".utf8))
    try expect(older.delivery.savesNamedCopy, "Settings saved before there were copies should get one")
}
