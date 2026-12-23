import Foundation

private let cutawayGrid = RecordingEditFrameGrid(frameRate: 30, duration: 30)

private func fullCut() -> RecordingEditCut {
    RecordingEditCut(
        startTime: 0, endTime: 30, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )
}

private func cutawayOperations(cutaways: [RecordingCutaway] = []) -> RecordingEditOperations {
    RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [fullCut()], cutaways: cutaways),
        wholeTake: fullCut(),
        hasCamera: true,
        grid: cutawayGrid
    )
}

private func clip(length: Double? = 20, file: String = "CameraRecord_2026-12-09_21-30-00.mov") -> RecordingClipSource {
    RecordingClipSource(folder: "Team update - Intro", file: file, label: "Intro, take 2", length: length)
}

private func near(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.0001
}

/// Add, move, trim, set and delete, with the rules for room between cutaways.
func testCutawayOperations() throws {
    var edit = cutawayOperations()
    let before = edit
    let first = try XCTUnwrap(edit.addCutaway(source: clip(), at: 5), "added")
    let added = try XCTUnwrap(edit.cutaway(id: first), "found")
    try expect(near(added.span.start, 5) && near(added.span.end, 8), "A cutaway starts at the playhead and lasts 3 s: \(added.span)")
    try expect(added.fit == .fill && added.clipStart == 0 && added.span.clip == nil, "Fill, from the start of the clip, in the take's own seconds")
    try expect(edit != before, "An edit with a cutaway is not the edit without")

    let short = try XCTUnwrap(edit.addCutaway(source: clip(length: 1.5), at: 20), "a short clip")
    try expect(near(edit.cutaway(id: short)?.span.duration ?? 0, 1.5), "A short clip makes a short cutaway")
    try expect(edit.addCutaway(source: clip(), at: 6) == nil, "None starts inside another")

    // Room: the new one stops where the next begins, or starts earlier to fit.
    let squeezed = try XCTUnwrap(edit.addCutaway(source: clip(), at: 3), "room before the next one")
    try expect(near(edit.cutaway(id: squeezed)?.span.end ?? 0, 5), "It stops at the next cutaway: \(String(describing: edit.cutaway(id: squeezed)?.span))")
    edit.deleteCutaway(squeezed)

    // Moves keep the length and stop at the neighbour.
    edit.moveCutaway(first, toStart: 19)
    try expect(near(edit.cutaway(id: first)?.span.start ?? 0, 17), "A move stops at the neighbour: \(String(describing: edit.cutaway(id: first)?.span))")
    edit.moveCutaway(first, toStart: -4)
    try expect(near(edit.cutaway(id: first)?.span.start ?? 1, 0), "A move stops at the start of the take")

    // Trims: shortest length, the neighbour, and what is left of the clip.
    edit.trimCutaway(first, edge: .end, to: 0.1)
    try expect(near(edit.cutaway(id: first)?.span.duration ?? 0, RecordingCutaway.minimumLength), "A trim leaves the shortest length")
    edit.trimCutaway(first, edge: .end, to: 28)
    try expect(near(edit.cutaway(id: first)?.span.end ?? 0, 20), "The right edge stops at the neighbour: \(String(describing: edit.cutaway(id: first)?.span))")
    edit.setCutawayClipStart(first, to: 15)
    try expect(near(edit.cutaway(id: first)?.clipStart ?? 1, 0), "A 20 s stretch fills the 20 s clip, so it cannot start 15 s in: \(String(describing: edit.cutaway(id: first)))")
}

/// The clip bounds the right edge, and the left edge takes the clip with it.
func testCutawayTrimsFollowTheClip() throws {
    var edit = cutawayOperations()
    let id = try XCTUnwrap(edit.addCutaway(source: clip(length: 5), at: 10, length: 4), "added")
    edit.setCutawayClipStart(id, to: 2)
    try expect(near(edit.cutaway(id: id)?.clipStart ?? 0, 1), "Held so the stretch still fits in the clip: \(String(describing: edit.cutaway(id: id)))")
    edit.trimCutaway(id, edge: .end, to: 25)
    let span = try XCTUnwrap(edit.cutaway(id: id)?.span, "span")
    try expect(near(span.end, span.start + 4), "The right edge stops at what is left of the clip: \(span)")

    let start = span.start
    edit.trimCutaway(id, edge: .start, to: start + 1)
    let after = try XCTUnwrap(edit.cutaway(id: id), "found")
    try expect(near(after.span.start, start + 1) && near(after.clipStart, 2), "Trimming the left edge moves the clip on with it: \(after)")
    edit.trimCutaway(id, edge: .start, to: start - 6)
    let back = try XCTUnwrap(edit.cutaway(id: id), "found")
    try expect(back.clipStart >= 0 && back.span.start >= start - 3, "The clip cannot begin before its own start: \(back)")

    // Another clip: back to its beginning, shortened if it is shorter.
    edit.changeCutawayClip(id, to: clip(length: 2, file: "CameraRecord_other.mov"))
    let changed = try XCTUnwrap(edit.cutaway(id: id), "found")
    try expect(changed.clipStart == 0 && near(changed.span.duration, 2) && changed.source.file == "CameraRecord_other.mov", "A shorter clip shortens the stretch: \(changed)")
    edit.setCutawayFit(id, to: .fit)
    try expect(edit.cutaway(id: id)?.fit == .fit, "Fit is kept")
}

/// An edit that is read back keeps its cutaways inside the take and apart.
func testCutawaysAreSanitisedOnLoad() throws {
    func make(_ start: Double, _ end: Double, clipStart: Double = 0) -> RecordingCutaway {
        RecordingCutaway(source: clip(), span: RecordingTimeSpan(start: start, end: end), clipStart: clipStart)
    }
    let edit = cutawayOperations(cutaways: [make(10, 14), make(2, 6), make(12, 18, clipStart: 1), make(40, 50), make(29, 45)])
    let spans = edit.cutaways.map { [$0.span.start, $0.span.end] }
    try expect(spans == [[2, 6], [10, 14], [14, 18], [29, 30]], "In order, inside the take, none over another: \(spans)")
    try expect(near(edit.cutaways[2].clipStart, 3), "A cutaway moved on by an overlap keeps its picture with its words: \(edit.cutaways[2].clipStart)")
    try expect(edit.decision.cutaways == edit.cutaways, "The decision carries the cutaways")
}

/// The decision keeps its cutaways through flattening, numbering and the saved forms.
func testDecisionCarriesCutaways() throws {
    let cutaway = RecordingCutaway(source: clip(), span: RecordingTimeSpan(start: 2, end: 6), clipStart: 1, fit: .fit)
    let removal = RecordingEditRemoval(startTime: 3, endTime: 4)
    let decision = RecordingEditDecision(cuts: [fullCut()], removals: [removal], cutaways: [cutaway])
    try expect(decision.flattened().cutaways == [cutaway], "flattened() keeps the cutaways")
    try expect(decision.numbered.cutaways == [cutaway], "numbered keeps the cutaways")
    let none = RecordingEditDecision(cuts: [fullCut()], removals: [removal])
    try expect(none.numbered != decision.numbered, "An edit with a cutaway differs from one without")
    let nothingLeft = RecordingEditDecision(
        cuts: [fullCut()], removals: [RecordingEditRemoval(startTime: 0, endTime: 30)], cutaways: [cutaway]
    )
    try expect(nothingLeft.flattened().cutaways == [cutaway], "Even the fallback keeps them")

    let data = try JSONEncoder().encode(decision)
    let back = try JSONDecoder().decode(RecordingEditDecision.self, from: data)
    try expect(back == decision, "Cutaways round-trip in a decision")
    let bare = try JSONEncoder().encode(none)
    try expect(!(String(bytes: bare, encoding: .utf8) ?? "").contains("cutaways"), "No cutaways, no key")

    // One that cannot be read does not lose the other.
    var text = String(bytes: data, encoding: .utf8) ?? ""
    text = text.replacingOccurrences(of: "\"cutaways\":[", with: "\"cutaways\":[{\"source\":3},")
    let lossy = try JSONDecoder().decode(RecordingEditDecision.self, from: Data(text.utf8))
    try expect(lossy.cutaways == [cutaway], "A damaged cutaway is skipped: \(lossy.cutaways)")

    // Images and cutaways together.
    let image = RecordingTimedImage(file: "a.png", label: "A", span: RecordingTimeSpan(start: 8, end: 9))
    let both = RecordingEditDecision(cuts: [fullCut()], images: [image], cutaways: [cutaway])
    try expect(both.flattened().images == [image] && both.flattened().cutaways == [cutaway], "Both survive")
}

/// A saved edit with cutaways is version 2, one without is still version 1, and the export record repeats them.
func testEditDraftAndRecordKeepCutaways() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-cutaway-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let recording = folder.appendingPathComponent("CameraRecord_test.mov")
    FileManager.default.createFile(atPath: recording.path, contents: Data())
    let draftURL = RecordingEditDraft.url(forRecordingAt: recording, sessionDirectory: folder)

    let plain = RecordingEditDecision(cuts: [fullCut()])
    RecordingEditDraft.write(plain, forRecordingAt: recording, sessionDirectory: folder)
    var text = try String(bytes: Data(contentsOf: draftURL), encoding: .utf8) ?? ""
    try expect(text.contains("\"version\" : 1") && !text.contains("cutaways"), "No cutaways: version 1, no new key")

    let cutaway = RecordingCutaway(source: clip(), span: RecordingTimeSpan(start: 2, end: 6))
    let withCutaway = RecordingEditDecision(cuts: [fullCut()], cutaways: [cutaway])
    RecordingEditDraft.write(withCutaway, forRecordingAt: recording, sessionDirectory: folder)
    text = try String(bytes: Data(contentsOf: draftURL), encoding: .utf8) ?? ""
    try expect(text.contains("\"version\" : 2") && text.contains("cutaways"), "A cutaway makes it version 2")
    try expect(
        RecordingEditDraft.read(forRecordingAt: recording, sessionDirectory: folder)?.decision.cutaways == [cutaway],
        "Cutaways read back"
    )
    let record = RecordingExportRecord(settings: .default, cuts: plain.cuts, appBuild: "35")
    try expect(
        RecordingEditDraft.differs(RecordingEditDraft(decision: withCutaway, savedAt: Date()), from: record),
        "An added cutaway makes the saved edit differ from the export"
    )

    let repeated = RecordingExportRecord(settings: .default, cuts: [fullCut()], cutaways: [cutaway], appBuild: "35")
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let back = try decoder.decode(RecordingExportRecord.self, from: encoder.encode(repeated))
    try expect(back.cutaways == [cutaway] && back.decision?.cutaways == [cutaway], "Re-export repeats the cutaways")
    let bare = try encoder.encode(RecordingExportRecord(settings: .default, cuts: [fullCut()], appBuild: "35"))
    try expect(!(String(bytes: bare, encoding: .utf8) ?? "").contains("cutaways"), "No cutaways, no key in the record")
}
