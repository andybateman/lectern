//
//  SequenceClipTests.swift
//  Lectern
//
//  Clips played in sequence with the take: what the editor can do to them, how
//  they are kept in the decision, the saved edit and the export record, and that
//  an edit without any is written as it was.
//

import Foundation

private let sequenceGrid = RecordingEditFrameGrid(frameRate: 30, duration: 30)

private func wholeCut() -> RecordingEditCut {
    RecordingEditCut(
        startTime: 0, endTime: 30, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )
}

private func sequenceOperations(clips: [RecordingSequenceClip] = []) -> RecordingEditOperations {
    RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [wholeCut()], clips: clips),
        wholeTake: wholeCut(),
        hasCamera: true,
        grid: sequenceGrid
    )
}

private func source(length: Double? = 12, file: String = "CameraRecord_2026-12-09_22-00-00.mov") -> RecordingClipSource {
    RecordingClipSource(folder: "Team update - Intro", file: file, label: "Intro", length: length)
}

private func close(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.0001
}

func testSequenceClipOperations() throws {
    var edit = sequenceOperations()
    let before = edit
    let intro = try XCTUnwrap(edit.addClip(source: source(), at: .start), "added")
    let added = try XCTUnwrap(edit.clip(id: intro), "found")
    try expect(close(added.clipStart, 0) && close(added.clipEnd, 12) && close(added.duration, 12), "The whole clip plays: \(added)")
    try expect(added.fit == .fill && !added.keepsOwnSound, "Fill, with its sound processed")
    try expect(edit != before, "An edit with a clip is not the edit without")
    try expect(close(edit.timeMap.outputDuration, 42), "The edit is as long as the take and the clip: \(edit.timeMap.outputDuration)")
    try expect(close(edit.timeMap.pieces[0].outputStart, 12), "The take waits for the intro")

    // A place in the take is clamped to the take.
    let middle = try XCTUnwrap(edit.addClip(source: source(length: 6), at: .before(99), from: 1, to: 4), "a part of a clip")
    try expect(edit.clip(id: middle)?.position == RecordingClipPosition.before(30), "A place past the take is the end of it: \(String(describing: edit.clip(id: middle)?.position))")
    try expect(close(edit.clip(id: middle)?.duration ?? 0, 3), "Only the part asked for")
    edit.moveClip(middle, to: .before(10))
    try expect(close(edit.timeMap.outputDuration, 45), "Three seconds more: \(edit.timeMap.outputDuration)")
    try expect(edit.timeMap.pieces.count == 2, "The clip in the middle splits the take there")
    try expect(close(edit.timeMap.pieces[1].outputStart, 12 + 10 + 3), "And what follows it is later")

    // Trims hold to the shortest length and to the recording.
    edit.trimClip(intro, edge: .end, to: 0.1)
    try expect(close(edit.clip(id: intro)?.duration ?? 0, RecordingSequenceClip.minimumLength), "Shortest: \(String(describing: edit.clip(id: intro)))")
    edit.trimClip(intro, edge: .end, to: 50)
    try expect(close(edit.clip(id: intro)?.clipEnd ?? 0, 12), "No further than the recording")
    edit.trimClip(intro, edge: .start, to: 4)
    try expect(close(edit.clip(id: intro)?.clipStart ?? 0, 4) && close(edit.clip(id: intro)?.duration ?? 0, 8), "The start moves in")
    edit.trimClip(intro, edge: .start, to: -3)
    try expect(close(edit.clip(id: intro)?.clipStart ?? 1, 0), "Not before the start")

    edit.setClipFit(intro, to: .fit)
    edit.setClipKeepsOwnSound(intro, to: true)
    try expect(edit.clip(id: intro)?.fit == .fit && edit.clip(id: intro)?.keepsOwnSound == true, "Fit, and its sound left as it is")

    // A new recording starts from its beginning and is no longer than it.
    edit.changeClipSource(intro, to: source(length: 5, file: "CameraRecord_2026-12-09_23-00-00.mov"))
    try expect(close(edit.clip(id: intro)?.clipStart ?? 1, 0) && close(edit.clip(id: intro)?.clipEnd ?? 0, 5), "Another recording: \(String(describing: edit.clip(id: intro)))")

    edit.deleteClip(middle)
    edit.deleteClip(intro)
    try expect(edit.clips.isEmpty && edit.timeMap.outputDuration == 30, "Gone, and the edit is the take again")

    // Too short to be worth playing is not added.
    try expect(edit.addClip(source: source(length: 0.2), at: .end) == nil, "A clip of a fraction of a second is not added")
}

/// A clip's place is a point of the take, so it stays with the footage as cuts change.
func testSequenceClipStaysWithItsFootage() throws {
    var edit = sequenceOperations()
    let clip = try XCTUnwrap(edit.addClip(source: source(length: 4), at: .before(20)), "added")
    try expect(edit.clip(id: clip)?.position == RecordingClipPosition.before(20), "Placed before 20 s")
    // Take out the first ten seconds: the clip still comes in front of what was at 20 s.
    try edit.replaceRemovals([RecordingEditRemoval(startTime: 0, endTime: 10)])
    let map = edit.timeMap
    try expect(close(map.outputTime(forSource: 20) ?? -1, 10 + 4), "It still plays just before the footage at 20 s: \(String(describing: map.outputTime(forSource: 20)))")
    try expect(close(map.outputDuration, 20 + 4), "And the length follows: \(map.outputDuration)")
    // Remove the footage around it: it plays before what comes next.
    try edit.replaceRemovals([RecordingEditRemoval(startTime: 15, endTime: 25)])
    let after = edit.timeMap
    try expect(close(after.outputTime(forSource: 25) ?? -1, 15 + 4), "With 15 to 25 s gone it plays before 25 s: \(String(describing: after.outputTime(forSource: 25)))")
    // A split does not move it.
    let kept = try XCTUnwrap(edit.clip(id: clip), "still there")
    var split = sequenceOperations(clips: [kept])
    _ = try split.split(at: 12)
    try expect(split.clip(id: clip)?.position == RecordingClipPosition.before(20) && close(split.timeMap.outputDuration, 34), "A split leaves it where it was")
}

private func decisionWithClips() -> (RecordingEditDecision, RecordingSequenceClip) {
    let clip = RecordingSequenceClip(
        source: source(), position: .before(7.5), clipStart: 1, clipEnd: 6, fit: .fit, keepsOwnSound: true
    )
    let removal = RecordingEditRemoval(startTime: 3, endTime: 4)
    return (RecordingEditDecision(cuts: [wholeCut()], removals: [removal], clips: [clip]), clip)
}

func testDecisionCarriesClips() throws {
    let (decision, clip) = decisionWithClips()
    try expect(decision.flattened().clips == [clip], "flattened() keeps the clips")
    try expect(decision.numbered.clips == [clip], "numbered keeps the clips")
    let plain = RecordingEditDecision(cuts: [wholeCut()], removals: decision.removals)
    try expect(plain.numbered != decision.numbered, "An edit with a clip differs from one without")
    let nothingLeft = RecordingEditDecision(cuts: [wholeCut()], removals: [RecordingEditRemoval(startTime: 0, endTime: 30)], clips: [clip])
    try expect(nothingLeft.flattened().clips == [clip], "Even the fallback keeps them")

    let data = try JSONEncoder().encode(decision)
    let roundTrip = try JSONDecoder().decode(RecordingEditDecision.self, from: data)
    try expect(roundTrip == decision, "Clips round-trip in a decision")
    let bare = try JSONEncoder().encode(plain)
    try expect(!(String(bytes: bare, encoding: .utf8) ?? "").contains("clips"), "No clips, no key")

    // The flag for the sound is only written when it is ticked.
    let unticked = try JSONEncoder().encode(RecordingSequenceClip(source: source(), position: .end, clipEnd: 4))
    try expect(!(String(bytes: unticked, encoding: .utf8) ?? "").contains("keepsOwnSound"), "Not ticked, no key")
    let readBack = try JSONDecoder().decode(RecordingSequenceClip.self, from: unticked)
    try expect(readBack.keepsOwnSound == false, "And it reads as not ticked")

    // One that cannot be read does not lose the other, and one with no length is skipped.
    var text = String(bytes: data, encoding: .utf8) ?? ""
    let damaged = "{\"source\":3},{\"source\":{\"folder\":\"a\",\"file\":\"b\"},\"clipStart\":2,\"clipEnd\":2},"
    text = text.replacingOccurrences(of: "\"clips\":[", with: "\"clips\":[" + damaged)
    let lossy = try JSONDecoder().decode(RecordingEditDecision.self, from: Data(text.utf8))
    try expect(lossy.clips == [clip], "Damaged clips are skipped: \(lossy.clips)")
}

func testEditDraftAndRecordKeepClips() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-clip-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let recording = folder.appendingPathComponent("CameraRecord_test.mov")
    FileManager.default.createFile(atPath: recording.path, contents: Data())
    let draftURL = RecordingEditDraft.url(forRecordingAt: recording, sessionDirectory: folder)

    let plain = RecordingEditDecision(cuts: [wholeCut()])
    RecordingEditDraft.write(plain, forRecordingAt: recording, sessionDirectory: folder)
    var text = try String(bytes: Data(contentsOf: draftURL), encoding: .utf8) ?? ""
    try expect(text.contains("\"version\" : 1") && !text.contains("clips"), "No items: version 1, no new key")

    let (withClip, clip) = decisionWithClips()
    RecordingEditDraft.write(withClip, forRecordingAt: recording, sessionDirectory: folder)
    text = try String(bytes: Data(contentsOf: draftURL), encoding: .utf8) ?? ""
    // A build that does not know clips reads versions up to 2 and would save over it.
    try expect(text.contains("\"version\" : 3") && text.contains("clips"), "A clip makes it version 3")
    let readBack = RecordingEditDraft.read(forRecordingAt: recording, sessionDirectory: folder)
    try expect(readBack?.decision.clips == [clip], "Clips read back")
    // Pictures or cutaways alone are still version 2.
    let cutaway = RecordingCutaway(source: source(), span: RecordingTimeSpan(start: 2, end: 6))
    RecordingEditDraft.write(RecordingEditDecision(cuts: [wholeCut()], cutaways: [cutaway]), forRecordingAt: recording, sessionDirectory: folder)
    text = try String(bytes: Data(contentsOf: draftURL), encoding: .utf8) ?? ""
    try expect(text.contains("\"version\" : 2") && !text.contains("clips"), "A cutaway alone is version 2")

    let record = RecordingExportRecord(settings: .default, cuts: plain.cuts, appBuild: "36")
    try expect(
        RecordingEditDraft.differs(RecordingEditDraft(decision: withClip, savedAt: Date()), from: record),
        "An added clip makes the saved edit differ from the export"
    )
    let repeated = RecordingExportRecord(settings: .default, cuts: [wholeCut()], clips: [clip], appBuild: "36")
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let back = try decoder.decode(RecordingExportRecord.self, from: encoder.encode(repeated))
    try expect(back.clips == [clip] && back.decision?.clips == [clip], "Re-export repeats the clips")
    let bare = try encoder.encode(RecordingExportRecord(settings: .default, cuts: [wholeCut()], appBuild: "36"))
    try expect(!(String(bytes: bare, encoding: .utf8) ?? "").contains("clips"), "No clips, no key in the record")
}

/// Deleting a take that another plays in sequence warns, as one used for a cutaway does.
func testClipUsageIncludesClipsInSequence() throws {
    let project = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-usage-\(UUID().uuidString)")
    let intro = project.appendingPathComponent("Team update - Intro")
    let main = project.appendingPathComponent("Team update - Main")
    try FileManager.default.createDirectory(at: intro, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: main, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: project) }
    let introFile = "CameraRecord_2026-12-09_22-00-00.mov"
    FileManager.default.createFile(atPath: intro.appendingPathComponent(introFile).path, contents: Data())
    let mainRecording = main.appendingPathComponent("CameraRecord_2026-12-10_09-00-00.mov")
    FileManager.default.createFile(atPath: mainRecording.path, contents: Data())

    try expect(RecordingClipUsage.takesUsing(file: introFile, inProject: project).isEmpty, "Nothing uses it yet")
    let clip = RecordingSequenceClip(source: source(file: introFile), position: .start, clipEnd: 8)
    RecordingEditDraft.write(RecordingEditDecision(cuts: [wholeCut()], clips: [clip]), forRecordingAt: mainRecording, sessionDirectory: main)
    let users = RecordingClipUsage.takesUsing(file: introFile, inProject: project)
    try expect(users.map(\.page) == ["Main"], "A clip in sequence counts: \(users)")
    try expect(RecordingClipUsage.warning(for: users) == "Used as a clip in: Main.", "And the warning names it")
}

func testClipGoesToTheNearestJoinWhenDragged() throws {
    // A 30 s take cut at 10 to 12 s and 20 to 22 s leaves three stretches, with
    // an intro of 4 s and an outro of 2 s.
    func cut(_ start: Double, _ end: Double) -> RecordingEditCut {
        RecordingEditCut(
            startTime: start, endTime: end, layoutMode: .screenFullScreen,
            cameraFrame: .defaultCameraFrame, cameraShape: .circle
        )
    }
    let first = cut(0, 10), second = cut(12, 20), third = cut(22, 30)
    let intro = RecordingSequenceClip(source: source(length: 4), position: .start, clipEnd: 4)
    let outro = RecordingSequenceClip(source: source(length: 2), position: .end, clipEnd: 2)
    var edit = RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [first, second, third], clips: [intro, outro]),
        wholeTake: wholeCut(),
        hasCamera: true,
        grid: sequenceGrid
    )
    // Intro 0 to 4, then 4 to 14, 14 to 22, 22 to 30 of the take at 4, 14, 22; outro 30 to 32.
    try expect(close(edit.timeMap.outputDuration, 32), "As long as everything: \(edit.timeMap.outputDuration)")

    // The intro dragged by the start of the second stretch: with it gone that is at 10.
    try expect(edit.clipPosition(nearestTo: 9, moving: intro.id) == RecordingClipPosition.before(12), "Before the second stretch")
    try expect(edit.clipPosition(nearestTo: 0.5, moving: intro.id) == RecordingClipPosition.start, "Back at the start")
    try expect(edit.clipPosition(nearestTo: 40, moving: intro.id) == RecordingClipPosition.end, "Or the end")
    // The outro dropped near the start of the third stretch goes in front of it.
    try expect(edit.clipPosition(nearestTo: 19, moving: outro.id) == RecordingClipPosition.before(22), "Before the third stretch")
    try expect(edit.clipPosition(nearestTo: 1, moving: UUID()) == nil, "A clip that is not there goes nowhere")

    // The edit it makes is the one asked for.
    if let place = edit.clipPosition(nearestTo: 9, moving: intro.id) { edit.moveClip(intro.id, to: place) }
    try expect(close(edit.timeMap.pieces[0].outputStart, 0), "The take now starts at once")
    try expect(close(edit.timeMap.clipBlocks.first { $0.id == intro.id }?.outputStart ?? -1, 10), "The intro plays after the first stretch")
    try expect(edit.timeMap.clipBlock(atOutput: 11)?.id == intro.id, "And is what plays at 11 s")
}
