//
//  EditOperationsTests.swift
//  Lectern
//
//  Splitting, trimming, merging, deleting and giving back, and undo.
//

import Foundation

private let grid30 = RecordingEditFrameGrid(frameRate: 30, duration: 30)

private func cut(_ start: Double, _ end: Double, _ layout: RecordingEditLayoutMode = .screenFullScreen) -> RecordingEditCut {
    RecordingEditCut(startTime: start, endTime: end, layoutMode: layout, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
}

private func operations(
    _ cuts: [RecordingEditCut] = [cut(0, 30)],
    removals: [RecordingEditRemoval] = [],
    hasCamera: Bool = true
) -> RecordingEditOperations {
    RecordingEditOperations(
        decision: RecordingEditDecision(cuts: cuts, removals: removals),
        wholeTake: cut(0, 30),
        hasCamera: hasCamera,
        grid: grid30
    )
}

private func near(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.0001
}

private func expectPieces(_ edit: RecordingEditOperations, _ expected: [(Double, Double)], _ message: String) throws {
    let pieces = edit.pieces
    try expect(
        pieces.count == expected.count && zip(pieces, expected).allSatisfy { near($0.startTime, $1.0) && near($0.endTime, $1.1) },
        "\(message): got \(pieces.map { ($0.startTime, $0.endTime) })"
    )
}

private func expectRefusal(_ refusal: RecordingEditRefusal, _ message: String, _ body: () throws -> Void) throws {
    do {
        try body()
    } catch let error as RecordingEditRefusal {
        try expect(error == refusal, "\(message): refused with \(error)")
        return
    }
    throw TestFailure.failed("\(message): not refused")
}

/// Cuts and kept pieces in order, none overlapping, and something left.
private func expectSound(_ edit: RecordingEditOperations, _ message: String) throws {
    for list in [edit.cuts, edit.pieces] {
        try expect(zip(list, list.dropFirst()).allSatisfy { $0.endTime <= $1.startTime + 0.000_001 }, "\(message): overlap")
        try expect(list.allSatisfy { $0.startTime >= 0 && $0.endTime <= edit.duration + 0.000_001 && $0.endTime > $0.startTime }, "\(message): outside the take")
    }
    try expect(!edit.pieces.isEmpty, "\(message): nothing left")
    try expect(Set(edit.cuts.map(\.id)).count == edit.cuts.count, "\(message): two cuts share an ID")
}

func testEditSplit() throws {
    var edit = operations([cut(0, 30, .screenWithCamera)])
    let original = edit.cuts[0].id
    let second = try edit.split(at: 10.01)
    try expectPieces(edit, [(0, 10), (10, 30)], "A split lands on a frame")
    try expect(edit.cuts[0].id == original && edit.cuts[1].id == second && second != original, "The second half is new")
    try expect(edit.cuts.allSatisfy { $0.layoutMode == .screenWithCamera }, "Both halves keep the look")

    try expectRefusal(.tooCloseToEdge, "Near the start of a cut") { try edit.split(at: 10.05) }
    try expectRefusal(.tooCloseToEdge, "Near the end of the take") { try edit.split(at: 29.95) }
    try edit.split(at: 0.1)
    try expectPieces(edit, [(0, 0.1), (0.1, 10), (10, 30)], "A piece of exactly the minimum is allowed")

    var gapped = operations([cut(0, 10), cut(15, 30)])
    try expectRefusal(.outsideFootage, "In a gap") { try gapped.split(at: 12) }
    try expect(gapped.cuts.count == 2, "A refused split changes nothing")

    // The join left by a delete is where the cut can be divided.
    var deleted = operations()
    try deleted.delete(from: 10, to: 12)
    try expect(deleted.cuts.count == 1 && deleted.visibleCutIDs.count == 1, "A delete leaves one cut")
    let after = try deleted.split(at: 12)
    try expectPieces(deleted, [(0, 10), (12, 30)], "Dividing at a join keeps the same footage")
    try expect(deleted.visibleCutIDs == [deleted.cuts[0].id, after], "Each side of the join is its own cut")
    try expectSound(deleted, "After dividing at a join")
}

func testEditDelete() throws {
    var start = operations()
    try start.delete(from: 0, to: 5)
    try expectPieces(start, [(5, 30)], "From the start")

    var end = operations()
    try end.delete(from: 25, to: 30)
    try expectPieces(end, [(0, 25)], "To the end")

    var middle = operations([cut(0, 30, .cameraFullScreen)])
    try middle.delete(from: 12, to: 10)
    try expectPieces(middle, [(0, 10), (12, 30)], "From the middle, whichever way it was marked")
    try expect(middle.pieces.allSatisfy { $0.layoutMode == .cameraFullScreen }, "Both sides keep the look")
    try expect(middle.removals.count == 1 && middle.removals[0].reason == .manual && middle.removals[0].isUserAdjusted, "A delete is a removal made by hand")
    try expect(near(middle.cuts[0].endTime, 30), "The cut itself is not shortened")

    // Ripple: what follows moves up in the export.
    try expect(near(middle.timeMap.outputDuration, 28), "The export is shorter by what was deleted")
    try expect(near(middle.timeMap.outputTime(forSource: 20) ?? -1, 18), "Later footage moves up")
    try middle.delete(from: 2, to: 3)
    try expect(near(middle.timeMap.outputTime(forSource: 20) ?? -1, 17), "And again")
    try expect(middle.timeMap.joins.count == 2, "A join for each delete")

    var across = operations([cut(0, 10, .screenFullScreen), cut(10, 20, .cameraFullScreen), cut(20, 30, .screenWithCamera)])
    try across.delete(from: 8, to: 22)
    try expectPieces(across, [(0, 8), (22, 30)], "Across three cuts")
    try expect(across.pieces.map(\.layoutMode) == [.screenFullScreen, .screenWithCamera], "The join keeps both looks")

    var overlapping = operations()
    try overlapping.delete(from: 5, to: 8)
    try overlapping.delete(from: 7, to: 9)
    try overlapping.delete(from: 9, to: 10)
    try expect(overlapping.removals.count == 1 && near(overlapping.removals[0].startTime, 5) && near(overlapping.removals[0].endTime, 10), "Deletes that meet are one")

    // A sliver left behind goes too.
    var sliver = operations()
    try sliver.delete(from: 0.0667, to: 10)
    try expectPieces(sliver, [(10, 30)], "Less than 0.1 s is not left")
    var short = operations([cut(0, 0.08), cut(1, 30)])
    try short.delete(from: 5, to: 6)
    try expectPieces(short, [(0, 0.08), (1, 5), (6, 30)], "A short cut made by hand is left alone")

    var whole = operations([cut(0, 10), cut(10, 30, .cameraFullScreen)])
    try whole.delete(whole.cuts[0].id)
    try expectPieces(whole, [(10, 30)], "A whole cut")
    try expectRefusal(.nothingWouldBeLeft, "The last cut") { try whole.delete(whole.cuts[1].id) }
    try expectRefusal(.nothingWouldBeLeft, "Everything") { try whole.delete(from: 0, to: 30) }
    try expectRefusal(.outsideFootage, "Already deleted") { try whole.delete(from: 2, to: 4) }
    try expectRefusal(.nothingSelected, "An empty range") { try whole.delete(from: 15, to: 15.001) }
    try expectSound(whole, "After refusals")
}

func testEditMerge() throws {
    var split = operations()
    try split.split(at: 10)
    let merged = try split.merge(split.cuts[1].id)
    try expect(split.cuts.count == 1 && split.cuts[0].id == merged && split.removals.isEmpty, "Merging undoes a split")
    try expectPieces(split, [(0, 30)], "Whole again")

    // A gap left on purpose is not filled in.
    var trimmed = operations([cut(0, 10, .cameraFullScreen), cut(15, 30, .screenWithCamera)])
    try trimmed.merge(trimmed.cuts[1].id)
    try expectPieces(trimmed, [(0, 10), (15, 30)], "The trimmed gap stays out")
    try expect(trimmed.cuts.count == 1 && trimmed.pieces.allSatisfy { $0.layoutMode == .cameraFullScreen }, "One cut with the earlier look")

    var deleted = operations()
    try deleted.split(at: 10)
    try deleted.delete(from: 8, to: 12)
    try deleted.merge(deleted.cuts[0].id)
    try expectPieces(deleted, [(0, 8), (12, 30)], "The first cut merges forwards, and the delete stays")

    // A cut deleted altogether sits between its neighbours and stays gone.
    var three = operations([cut(0, 10), cut(10, 20, .cameraFullScreen), cut(20, 30)])
    try three.delete(three.cuts[1].id)
    try three.merge(three.cuts[2].id)
    try expectPieces(three, [(0, 10), (20, 30)], "A deleted cut is not brought back")
    try expectSound(three, "After merging over a deleted cut")

    try expect(!three.canMerge, "Nothing to merge with")
    try expectRefusal(.noNeighbour, "One cut") { try three.merge(three.cuts[0].id) }
}

func testEditTrim() throws {
    var edit = operations([cut(0, 10), cut(15, 20), cut(25, 30)])
    let middle = edit.cuts[1].id

    edit.trim(middle, edge: .start, to: 3)
    try expectPieces(edit, [(0, 10), (10, 20), (25, 30)], "A start stops at the cut before")
    edit.trim(middle, edge: .end, to: 28)
    try expectPieces(edit, [(0, 10), (10, 25), (25, 30)], "An end stops at the cut after")
    try expectSound(edit, "Trimmed against both neighbours")

    edit.trim(middle, edge: .end, to: 2)
    try expectPieces(edit, [(0, 10), (10, 10.1), (25, 30)], "At least 0.1 s is left")
    edit.trim(middle, edge: .start, to: 29)
    try expectPieces(edit, [(0, 10), (10, 10.1), (25, 30)], "From either end")

    edit.trim(edit.cuts[0].id, edge: .start, to: -5)
    edit.trim(edit.cuts[2].id, edge: .end, to: 99)
    try expectPieces(edit, [(0, 10), (10, 10.1), (25, 30)], "Never outside the take")

    edit.trim(edit.cuts[2].id, edge: .start, to: 26.012)
    try expectPieces(edit, [(0, 10), (10, 10.1), (26, 30)], "A trim lands on a frame")

    // Dragging outwards over a delete brings the footage back.
    var deleted = operations()
    try deleted.delete(from: 0, to: 5)
    deleted.trim(deleted.cuts[0].id, edge: .start, to: 3)
    try expectPieces(deleted, [(3, 30)], "Part of it comes back")
    deleted.trim(deleted.cuts[0].id, edge: .start, to: 0)
    try expectPieces(deleted, [(0, 30)], "All of it comes back")
    try expect(deleted.removals.isEmpty, "Nothing is left removed")

    var tail = operations()
    try tail.split(at: 12)
    try tail.delete(from: 10, to: 12)
    tail.trim(tail.cuts[0].id, edge: .end, to: 11)
    try expectPieces(tail, [(0, 11), (12, 30)], "An end dragged into its own removed tail")
    tail.trim(tail.cuts[0].id, edge: .end, to: 8)
    try expectPieces(tail, [(0, 8), (12, 30)], "And back in")

    // The cut before a removed head gives way.
    var head = operations([cut(0, 10), cut(10, 30)])
    try head.delete(from: 8, to: 12)
    head.trim(head.cuts[1].id, edge: .start, to: 9)
    try expectPieces(head, [(0, 8), (9, 30)], "Into the footage removed from both")
    try expectSound(head, "After the neighbour gave way")
}

func testEditRestore() throws {
    var edit = operations([cut(0, 10), cut(10, 20, .cameraFullScreen), cut(20, 30)])
    try edit.delete(from: 8, to: 22)
    let join = edit.timeMap.joins[0]
    edit.restore(from: join.sourceStart, to: join.sourceEnd)
    try expectPieces(edit, [(0, 10), (10, 20), (20, 30)], "A delete is given back")
    try expect(edit.pieces[1].layoutMode == .cameraFullScreen && edit.removals.isEmpty, "With each cut's own look")

    var gap = operations([cut(0, 10), cut(15, 30)])
    gap.restore(from: 10, to: 15)
    try expectPieces(gap, [(0, 15), (15, 30)], "A trimmed gap goes to the cut before")

    // A proposed removal is switched off, not forgotten.
    var proposed = operations(removals: [RecordingEditRemoval(startTime: 4, endTime: 6, reason: .pause, isUserAdjusted: false)])
    proposed.restore(from: 4, to: 6)
    try expectPieces(proposed, [(0, 30)], "Switched off")
    try expect(proposed.removals.count == 1 && !proposed.removals[0].isEnabled && proposed.removals[0].isUserAdjusted, "Kept, as the user's choice")
}

func testEditOverlapRepair() throws {
    let overlapping = [cut(0, 12), cut(10, 20, .cameraFullScreen), cut(11, 18), cut(25, 40)]
    let repaired = RecordingEditDecision.sanitisedCuts(overlapping, duration: 30)
    try expect(
        repaired.map(\.startTime) == [0, 12, 25] && repaired.map(\.endTime) == [12, 20, 30],
        "No footage is used twice: \(repaired.map { ($0.startTime, $0.endTime) })"
    )
    try expectSound(operations(overlapping), "A saved edit with overlaps opens repaired")

    let untouched = [cut(0, 4), cut(4, 9.5)]
    try expect(RecordingEditDecision.sanitisedCuts(untouched, duration: 30) == untouched, "Good cuts are not changed")

    // Without a camera, camera looks fall back.
    let noCamera = operations([cut(0, 30, .screenWithCamera)], hasCamera: false)
    try expect(noCamera.cuts[0].layoutMode == .screenFullScreen, "No camera, no camera look")
    let empty = operations([])
    try expect(empty.cuts.count == 1 && empty.cuts[0].duration == 30, "Nothing saved is the whole take")
}

func testEditFlatten() throws {
    let plain = RecordingEditDecision(cuts: [cut(0, 4), cut(6, 9.5)])
    try expect(plain.flattened() == plain, "Without removals nothing changes")

    let decision = RecordingEditDecision(
        cuts: [cut(0, 20, .cameraFullScreen)],
        removals: [
            RecordingEditRemoval(startTime: 4, endTime: 6),
            RecordingEditRemoval(startTime: 6.03, endTime: 8, reason: .pause),
            RecordingEditRemoval(startTime: 12, endTime: 13, isEnabled: false)
        ]
    )
    let flat = decision.flattened()
    try expect(flat.removals.isEmpty && flat.cuts.map(\.startTime) == [0, 8] && flat.cuts.map(\.endTime) == [4, 20], "Near neighbours join and switched off ones are skipped")
    try expect(flat.cuts[0].id != flat.cuts[1].id && flat.cuts.allSatisfy { $0.layoutMode == .cameraFullScreen }, "Two cuts with one look")
    try expect(flat.flattened() == flat, "Flattening twice is flattening once")

    let gone = RecordingEditDecision(cuts: [cut(0, 5)], removals: [RecordingEditRemoval(startTime: 0, endTime: 5)])
    try expect(gone.keptPieces().isEmpty && gone.flattened().cuts == gone.cuts, "Never an empty export")

    let reason = RecordingEditRemoval(startTime: 1, endTime: 2, reason: .init(rawValue: "cough"))
    let data = try JSONEncoder().encode(RecordingEditDecision(cuts: [cut(0, 5)], removals: [reason]))
    let reread = try JSONDecoder().decode(RecordingEditDecision.self, from: data)
    try expect(reread.removals == [reason], "An unknown reason survives")
    let old = try JSONEncoder().encode(["cuts": [cut(0, 5)]])
    let withoutRemovals = try JSONDecoder().decode(RecordingEditDecision.self, from: old)
    try expect(withoutRemovals.removals.isEmpty, "A decision without removals still reads")
}

/// Any run of operations leaves a sound edit.
func testEditRandomOperations() throws {
    var seed: UInt64 = 20_261_209
    func random(_ upper: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(upper))
    }

    for run in 0..<400 {
        var edit = operations()
        for step in 0..<40 {
            let time = Double(random(3100)) / 100 - 0.5
            let ids = edit.visibleCutIDs
            let id = ids[random(ids.count)]
            switch random(7) {
            case 0: _ = try? edit.split(at: time)
            case 1: _ = try? edit.merge(id)
            case 2: edit.trim(id, edge: .start, to: time)
            case 3: edit.trim(id, edge: .end, to: time)
            case 4: _ = try? edit.delete(from: time, to: time + Double(random(600)) / 100)
            case 5: _ = try? edit.delete(id)
            default:
                if let join = edit.timeMap.joins.first {
                    edit.restore(from: join.sourceStart, to: join.sourceEnd)
                }
            }
            try expectSound(edit, "Run \(run) step \(step)")
        }
    }
}

func testEditUndo() throws {
    var history = RecordingEditHistory()
    var edit = operations([cut(0, 10), cut(15, 30, .cameraFullScreen)])
    func state() -> RecordingEditSnapshot {
        RecordingEditSnapshot(operations: edit, selectedCutID: edit.cuts.first?.id, playheadTime: 0)
    }
    try expect(!history.canUndo && !history.canRedo && history.undo(from: state()) == nil, "Nothing to undo yet")

    let beforeMerge = state()
    history.record(beforeMerge)
    try edit.merge(edit.cuts[1].id)
    let afterMerge = state()

    edit = history.undo(from: afterMerge)!.operations
    try expect(edit == beforeMerge.operations && edit.cuts.count == 2 && edit.removals.isEmpty, "Undoing a merge restores both cuts and the gap")
    try expect(history.canRedo, "It can be redone")
    edit = history.redo(from: state())!.operations
    try expect(edit == afterMerge.operations, "Redo")

    // A new change forgets what could be redone.
    edit = history.undo(from: state())!.operations
    history.record(state())
    try edit.delete(from: 2, to: 4)
    try expect(!history.canRedo, "No redo after a new change")

    var long = RecordingEditHistory()
    for number in 0..<(RecordingEditHistory.limit + 20) {
        long.record(RecordingEditSnapshot(operations: edit, selectedCutID: nil, playheadTime: Double(number)))
    }
    var steps = 0
    var oldest = 0.0
    while let previous = long.undo(from: state()) {
        steps += 1
        oldest = previous.playheadTime
    }
    try expect(steps == RecordingEditHistory.limit && oldest == 20, "The oldest steps are dropped: \(steps), \(oldest)")
}

func testEditTimeMap() throws {
    var edit = operations([cut(0, 10), cut(15, 20), cut(20, 25)])
    try edit.delete(from: 2, to: 4)
    let map = edit.timeMap
    try expect(near(map.outputDuration, 18) && near(map.outputDuration, edit.pieces.reduce(0) { $0 + $1.duration }), "The length is the sum of what is kept")
    try expect(map.joins.map(\.outputTime) == [2, 8], "Joins where footage is skipped, none at a split: \(map.joins.map(\.outputTime))")
    try expect(map.edges == [0, 2, 8, 13, 18], "Edges include splits: \(map.edges)")

    try expect(map.outputTime(forSource: 1) == 1 && map.outputTime(forSource: 17) == 10, "Source to output")
    try expect(map.outputTime(forSource: 3) == nil && map.outputTime(forSource: 12) == nil, "Removed footage has no output time")
    try expect(map.nearestOutputTime(forSource: 3) == 2 && map.nearestOutputTime(forSource: 12) == 8 && map.nearestOutputTime(forSource: 28) == 18, "It sits at its join")
    try expect(map.sourceTime(forOutput: 1) == 1 && map.sourceTime(forOutput: 10) == 17, "Output to source")
    try expect(map.sourceTime(forOutput: 2) == 4 && map.sourceTime(forOutput: 2, preferringEarlier: true) == 2, "Either side of a join")
    try expect(map.sourceTime(forOutput: -1) == 0 && map.sourceTime(forOutput: 99) == 25, "Within the export")
    try expect(map.nearestKeptSourceTime(to: 3) == 4 && map.nearestKeptSourceTime(to: 6) == 6, "Nearest kept footage")
    try expect(map.pieceIndex(atSource: 20) == 3 && map.pieceIndex(atSource: 25) == 3 && map.pieceIndex(atSource: 2) == 0, "Which piece shows")

    // Playing the edit.
    try expect(map.playbackStart(fromSource: 6)! == (6, 1), "From the playhead")
    try expect(map.playbackStart(fromSource: 12)! == (15, 2), "From what follows removed footage")
    try expect(map.playbackStart(fromSource: 25)! == (0, 0), "From the top once at the end")
}

func testEditorKeys() throws {
    func key(_ code: UInt16, _ text: String = "", command: Bool = false, shift: Bool = false, option: Bool = false) -> RecordingEditorCommand? {
        RecordingEditorCommand.forKey(keyCode: code, characters: text, command: command, shift: shift, option: option)
    }
    try expect(key(1, "s") == .split && key(11, "b", command: true) == .split && key(1, "S", shift: true) == .split, "S and Command-B split")
    try expect(key(51) == .delete && key(117) == .delete, "Both delete keys")
    try expect(key(123) == .stepBackward && key(124) == .stepForward, "Arrows step a frame")
    try expect(key(123, shift: true) == .secondBackward && key(124, shift: true) == .secondForward, "With Shift a second")
    try expect(key(126) == .previousEdge && key(125) == .nextEdge, "Up and down jump between cuts")
    try expect(key(6, "z", command: true) == .undo && key(6, "z", command: true, shift: true) == .redo, "Undo and redo")
    try expect(key(34, "i") == .markStart && key(31, "o") == .markEnd && key(53) == .clearRange && key(49, " ") == .playPause, "Range and play")
    try expect(key(33, "[") == .moveEarlier && key(30, "]") == .moveLater, "Square brackets move a cut")
    try expect(key(33, "[", command: true) == nil && key(30, "]", option: true) == nil, "Only on their own")
    try expect(key(1, "s", command: true) == nil && key(31, "o", command: true) == nil && key(51, command: true) == nil, "Other Command keys are left to the app")
    try expect(key(1, "s", option: true) == nil && key(36, "\r") == nil && key(24, "+", command: true) == nil, "Return and zoom are not taken")
    try expect(key(51, option: true) == .deleteAll && key(117, option: true) == .deleteAll, "Option-Delete takes a whole pause")
    try expect(key(51, command: true, option: true) == nil && key(51, shift: true, option: true) == nil, "Only with Option alone")
    try expect(!RecordingEditorCommand.delete.repeats && !RecordingEditorCommand.split.repeats && RecordingEditorCommand.stepForward.repeats, "Holding delete does not eat the take")
}
