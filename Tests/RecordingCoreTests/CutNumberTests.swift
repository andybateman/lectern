import Foundation

private func cut(_ start: Double, _ end: Double, number: Int? = nil) -> RecordingEditCut {
    RecordingEditCut(
        startTime: start, endTime: end, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle, number: number
    )
}

private func operations(_ decision: RecordingEditDecision) -> RecordingEditOperations {
    RecordingEditOperations(
        decision: decision,
        wholeTake: cut(0, 30),
        hasCamera: false,
        grid: RecordingEditFrameGrid(frameRate: 30, duration: 30)
    )
}

/// The numbers of the cuts that show, in order.
private func labels(_ edit: RecordingEditOperations) -> [Int] {
    edit.visibleCutIDs.compactMap { edit.cut(id: $0)?.number }
}

func testCutNumbers() throws {
    var edit = operations(RecordingEditDecision(cuts: [cut(0, 30)]))
    try expect(labels(edit) == [1], "The whole take is cut 1: \(labels(edit))")
    try edit.split(at: 10)
    try edit.split(at: 20)
    try expect(labels(edit) == [1, 2, 3], "Splitting counts on: \(labels(edit))")
    let three = edit

    try edit.delete(edit.visibleCutIDs[1])
    try expect(labels(edit) == [1, 3], "Removing 2 leaves 1 and 3: \(labels(edit))")
    try edit.split(at: 5)
    try expect(labels(edit) == [1, 4, 3], "A new cut takes the next unused number: \(labels(edit))")

    edit.restore(from: 10, to: 20)
    try expect(labels(edit) == [1, 4, 2, 3], "A cut given back has its old number: \(labels(edit))")

    try edit.merge(edit.visibleCutIDs[3])
    try expect(labels(edit) == [1, 4, 2], "Merging keeps the earlier number: \(labels(edit))")
    edit.updateLook(of: edit.visibleCutIDs[1]) { $0.number = 99; $0.cameraShape = .roundedBox }
    try expect(labels(edit) == [1, 4, 2], "Changing the look leaves the number")

    // Undo and redo.
    var removed = three
    try removed.delete(removed.visibleCutIDs[1])
    var history = RecordingEditHistory()
    history.record(RecordingEditSnapshot(operations: three, selectedCutID: nil, playheadTime: 0))
    let after = RecordingEditSnapshot(operations: removed, selectedCutID: nil, playheadTime: 0)
    guard let undone = history.undo(from: after) else { throw TestFailure.failed("Nothing to undo") }
    try expect(labels(undone.operations) == [1, 2, 3], "Undo: \(labels(undone.operations))")
    guard let redone = history.redo(from: undone) else { throw TestFailure.failed("Nothing to redo") }
    try expect(labels(redone.operations) == [1, 3], "Redo: \(labels(redone.operations))")

    // Saved and reopened.
    let fileManager = FileManager.default
    let directory = fileManager.temporaryDirectory.appendingPathComponent("lectern-numbers-\(UUID().uuidString)")
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: directory) }
    let recording = directory.appendingPathComponent("Take.mov")

    var saved = removed
    try saved.split(at: 5)
    RecordingEditDraft.write(saved.decision, forRecordingAt: recording, sessionDirectory: directory)
    let file = try String(contentsOf: directory.appendingPathComponent("Take_edit.json"), encoding: .utf8)
    try expect(file.contains("\"number\" : 4"), "The numbers are in _edit.json")
    guard let draft = RecordingEditDraft.read(forRecordingAt: recording, sessionDirectory: directory) else {
        throw TestFailure.failed("The edit was not read back")
    }
    var reopened = operations(draft.decision)
    try expect(labels(reopened) == [1, 4, 3], "Reopening keeps them: \(labels(reopened))")
    try reopened.split(at: 25)
    try expect(labels(reopened) == [1, 4, 3, 5], "And counts on from there: \(labels(reopened))")

    // An edit saved before cuts were numbered.
    let older = RecordingEditDecision(cuts: [cut(0, 10), cut(10, 20), cut(20, 30)])
    let data = try JSONEncoder().encode(older)
    try expect(!String(decoding: data, as: UTF8.self).contains("number"), "No number is written where there is none")
    let decoded = try JSONDecoder().decode(RecordingEditDecision.self, from: data)
    try expect(labels(operations(decoded)) == [1, 2, 3], "It is numbered in order")

    // Numbers given twice, as a file changed by hand might.
    let twice = RecordingEditDecision(cuts: [cut(0, 10, number: 2), cut(10, 20, number: 2), cut(20, 30)])
    try expect(labels(operations(twice)) == [2, 3, 4], "Each ends up with its own: \(labels(operations(twice)))")

    // Numbering an old export does not make the saved edit look changed.
    let record = RecordingExportRecord(settings: .default, cuts: older.cuts, appBuild: "22")
    let sameEdit = RecordingEditDraft(decision: older.numbered, savedAt: Date())
    try expect(!RecordingEditDraft.differs(sameEdit, from: record), "The same edit, numbered, is the same edit")
    var changed = operations(older)
    try changed.split(at: 5)
    try expect(
        RecordingEditDraft.differs(RecordingEditDraft(decision: changed.decision, savedAt: Date()), from: record),
        "A real change still differs"
    )
}
