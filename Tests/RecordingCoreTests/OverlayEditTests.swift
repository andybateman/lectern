import Foundation

private let overlayGrid = RecordingEditFrameGrid(frameRate: 30, duration: 30)

private func wholeCut() -> RecordingEditCut {
    RecordingEditCut(
        startTime: 0, endTime: 30, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )
}

private func overlayOperations(images: [RecordingTimedImage] = []) -> RecordingEditOperations {
    RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [wholeCut()], images: images),
        wholeTake: wholeCut(),
        hasCamera: true,
        grid: overlayGrid
    )
}

private func savedText(_ url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    return String(bytes: data, encoding: .utf8) ?? ""
}

private func approx(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.0001
}

/// Add, move, trim, change, duplicate and delete, each undone by going back to
/// the earlier value, as the editor's history does.
func testTimedImageOperations() throws {
    var edit = overlayOperations()
    let before = edit
    let id = try XCTUnwrap(edit.addImage(file: "take_image_ab12cd34.png", label: "Chart", at: 5), "added")
    let added = try XCTUnwrap(edit.image(id: id), "found")
    try expect(approx(added.span.start, 5) && approx(added.span.end, 9), "An image starts at the playhead and lasts 4 s: \(added.span)")
    try expect(added.anchor == .center && added.width == 0.3 && added.fadeIn == 0.3, "It starts in the centre, 30% wide, with 0.3 s fades")
    try expect(edit != before, "An edit with an image is not the edit without")

    edit.moveImage(id, toStart: 28)
    let slid = edit.image(id: id)?.span
    try expect(approx(slid?.end ?? 0, 30) && approx(slid?.duration ?? 0, 4), "A move keeps the length and stops at the end of the take")
    edit.moveImage(id, toStart: -3)
    try expect(approx(edit.image(id: id)?.span.start ?? 1, 0), "A move stops at the start of the take")

    edit.trimImage(id, edge: .end, to: 0.05)
    try expect(approx(edit.image(id: id)?.span.duration ?? 0, RecordingTimedImage.minimumLength), "A trim leaves the shortest length")
    edit.trimImage(id, edge: .end, to: 12)
    edit.trimImage(id, edge: .start, to: 10)
    try expect(approx(edit.image(id: id)?.span.start ?? 0, 10) && approx(edit.image(id: id)?.span.end ?? 0, 12), "Both edges trim")

    edit.updateImageLook(id) {
        $0.width = 5
        $0.opacity = -1
        $0.fadeIn = 99
        $0.anchor = .bottomRight
        $0.span = RecordingTimeSpan(start: 0, end: 1)
        $0.file = "other.png"
    }
    let changed = try XCTUnwrap(edit.image(id: id), "changed")
    try expect(changed.width == 0.9 && changed.opacity == 0 && changed.fadeIn == 5, "Numbers are held to their limits: \(changed)")
    try expect(changed.anchor == .bottomRight, "The anchor changed")
    try expect(approx(changed.span.start, 10) && changed.file == "take_image_ab12cd34.png", "A look change leaves the stretch and the picture alone")

    let copy = try XCTUnwrap(edit.duplicateImage(id), "duplicated")
    try expect(copy != id && edit.images.count == 2, "A copy was made")
    try expect(approx(edit.image(id: copy)?.span.start ?? 0, 12), "The copy follows the image")

    edit.replaceImagePicture(id, file: "second.png", label: "Second")
    try expect(edit.image(id: id)?.file == "second.png", "The picture was replaced")

    edit.deleteImage(id)
    edit.deleteImage(copy)
    try expect(edit.images.isEmpty && edit == before, "Deleting both leaves the edit as it was")
}

/// An image in the last seconds duplicates before itself; a take too short for
/// an image refuses.
func testTimedImageLimits() throws {
    var edit = overlayOperations()
    let id = try XCTUnwrap(edit.addImage(file: "a.png", label: "A", at: 29, length: 4), "added at the end")
    let image = try XCTUnwrap(edit.image(id: id), "found")
    try expect(approx(image.span.end, 30) && approx(image.span.start, 26), "An image is pulled back inside the take: \(image.span)")
    let copy = try XCTUnwrap(edit.duplicateImage(id), "copy")
    try expect(approx(edit.image(id: copy)?.span.end ?? 0, 26), "With no room after it, the copy goes before")

    let tiny = RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [wholeCut()]),
        wholeTake: wholeCut(),
        hasCamera: true,
        grid: RecordingEditFrameGrid(frameRate: 30, duration: 0.1)
    )
    var short = tiny
    try expect(short.addImage(file: "a.png", label: "A", at: 0) == nil, "A take of 0.1 s has no room for an image")
}

/// Images in a saved edit are put right on load: clamped to the take, and one
/// with nothing left is dropped.
func testTimedImagesAreSanitisedOnLoad() throws {
    let good = RecordingTimedImage(file: "a.png", label: "A", span: RecordingTimeSpan(start: 2, end: 6))
    let outside = RecordingTimedImage(file: "b.png", label: "B", span: RecordingTimeSpan(start: 28, end: 40), width: 9)
    let beyond = RecordingTimedImage(file: "c.png", label: "C", span: RecordingTimeSpan(start: 50, end: 60))
    let edit = overlayOperations(images: [good, outside, beyond])
    try expect(edit.images.count == 2, "An image past the end of the take is dropped: \(edit.images.map(\.label))")
    try expect(approx(edit.images[1].span.end, 30) && edit.images[1].width == 0.9, "One that runs over is cut at the end and held to its limits")
    try expect(edit.decision.images == edit.images, "The decision carries the images")
}

/// The decision keeps its images through flattening, numbering and the saved
/// forms, and each item's footage can be cut out without losing it.
func testDecisionCarriesImages() throws {
    let image = RecordingTimedImage(file: "a.png", label: "A", span: RecordingTimeSpan(start: 2, end: 6))
    let removal = RecordingEditRemoval(startTime: 3, endTime: 4)
    let decision = RecordingEditDecision(cuts: [wholeCut()], removals: [removal], images: [image])
    try expect(decision.flattened().images == [image], "flattened() keeps the images")
    try expect(decision.numbered.images == [image], "numbered keeps the images")
    let none = RecordingEditDecision(cuts: [wholeCut()], removals: [removal])
    try expect(none.numbered != decision.numbered, "An edit with an image differs from one without")
    let everythingGone = RecordingEditDecision(
        cuts: [wholeCut()], removals: [RecordingEditRemoval(startTime: 0, endTime: 30)], images: [image]
    )
    try expect(everythingGone.flattened().images == [image], "Even the fallback keeps them")

    let encoder = JSONEncoder()
    let data = try encoder.encode(decision)
    let back = try JSONDecoder().decode(RecordingEditDecision.self, from: data)
    try expect(back == decision, "Images round-trip in a decision")

    // One image that cannot be read does not lose the other.
    var text = String(bytes: data, encoding: .utf8) ?? ""
    text = text.replacingOccurrences(of: "\"images\":[", with: "\"images\":[{\"file\":3},")
    let lossy = try JSONDecoder().decode(RecordingEditDecision.self, from: Data(text.utf8))
    try expect(lossy.images == [image], "A damaged image is skipped: \(lossy.images)")
}

/// A saved edit with no images is version 1 with no new keys; with images it is
/// version 2, which this build reads and rewrites and an older build leaves alone.
func testEditDraftVersionsAndImages() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-draft-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let recording = folder.appendingPathComponent("CameraRecord_test.mov")
    FileManager.default.createFile(atPath: recording.path, contents: Data())
    let draftURL = RecordingEditDraft.url(forRecordingAt: recording, sessionDirectory: folder)

    let plain = RecordingEditDecision(cuts: [wholeCut()])
    try expect(RecordingEditDraft.write(plain, forRecordingAt: recording, sessionDirectory: folder), "Written")
    var text = try savedText(draftURL)
    try expect(text.contains("\"version\" : 1") && !text.contains("images"), "No images: version 1 and no new key")
    try expect(RecordingEditDraft.read(forRecordingAt: recording, sessionDirectory: folder)?.decision.images.isEmpty == true, "Reads back")

    let image = RecordingTimedImage(file: "a.png", label: "A", span: RecordingTimeSpan(start: 2, end: 6))
    let withImage = RecordingEditDecision(cuts: [wholeCut()], images: [image])
    try expect(RecordingEditDraft.write(withImage, forRecordingAt: recording, sessionDirectory: folder), "Written with an image")
    text = try savedText(draftURL)
    try expect(text.contains("\"version\" : 2") && text.contains("images"), "An image makes it version 2")
    try expect(RecordingEditDraft.read(forRecordingAt: recording, sessionDirectory: folder)?.decision.images == [image], "Images read back")
    try expect(
        RecordingEditDraft.write(plain, forRecordingAt: recording, sessionDirectory: folder),
        "This build rewrites its own version 2"
    )

    // A file from a build that is ahead of this one is left alone.
    let newer = #"{"version": 9, "savedAt": "2027-01-01T00:00:00Z", "cuts": [], "removals": []}"#
    try Data(newer.utf8).write(to: draftURL)
    try expect(!RecordingEditDraft.write(withImage, forRecordingAt: recording, sessionDirectory: folder), "A newer file is not rewritten")

    // Edits saved before images existed still differ from an export that has none only by their images.
    let record = RecordingExportRecord(settings: .default, cuts: plain.cuts, appBuild: "35")
    try expect(!RecordingEditDraft.differs(RecordingEditDraft(decision: plain, savedAt: Date()), from: record), "Same edit, not different")
    let edited = RecordingEditDraft(decision: withImage, savedAt: Date())
    try expect(RecordingEditDraft.differs(edited, from: record), "An added image makes the saved edit differ from the export")
}

/// The export record repeats the images, writes none when there are none, and
/// an older record still reads.
func testExportRecordKeepsImages() throws {
    let image = RecordingTimedImage(file: "a.png", label: "A", span: RecordingTimeSpan(start: 2, end: 6))
    let record = RecordingExportRecord(
        settings: .default, cuts: [wholeCut()], images: [image], appBuild: "35"
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(record)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let back = try decoder.decode(RecordingExportRecord.self, from: data)
    try expect(back.images == [image] && back.decision?.images == [image], "Re-export repeats the images")

    let bare = try encoder.encode(RecordingExportRecord(settings: .default, cuts: [wholeCut()], appBuild: "35"))
    try expect(!(String(bytes: bare, encoding: .utf8) ?? "").contains("images"), "No images, no key")
}

/// Image files are named by content beside the take, and adding the same
/// picture twice keeps one file.
func testTimedImageFilesAreStoredBesideTheTake() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-images-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let recording = folder.appendingPathComponent("CameraRecord_2026-12-09_21-30-00.mov")
    FileManager.default.createFile(atPath: recording.path, contents: Data())
    let source = folder.appendingPathComponent("My Chart.png")
    try drawnPNG(at: source, width: 80, height: 40)

    let first = try RecordingTimedImageFiles.store(source, forRecordingAt: recording, sessionDirectory: folder)
    let second = try RecordingTimedImageFiles.store(source, forRecordingAt: recording, sessionDirectory: folder)
    try expect(first == second, "The same picture is stored once")
    try expect(first.label == "My Chart" && first.size == CGSize(width: 80, height: 40), "Named as picked: \(first)")
    try expect(first.file.hasPrefix("CameraRecord_2026-12-09_21-30-00_image_") && first.file.hasSuffix(".png"), "Named for the take: \(first.file)")
    try expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(first.file).path), "It is beside the take")
    try expect(RecordingTakeOutputName.isRecordingStem(recording.deletingPathExtension().lastPathComponent), "The take is a take")
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    try expect(!names.contains { $0.hasSuffix(".mov") && $0.contains("_image_") }, "No video is written")

    // After the export moves the take's files, the picture is found in raw_data.
    let raw = folder.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName)
    try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: folder.appendingPathComponent(first.file), to: raw.appendingPathComponent(first.file))
    let found = RecordingTimedImageFiles.url(forFile: first.file, recordingURL: recording, sessionDirectory: folder)
    try expect(found?.deletingLastPathComponent().lastPathComponent == "raw_data", "Found in raw_data: \(String(describing: found))")
}
