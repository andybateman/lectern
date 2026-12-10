//
//  EditReorderTests.swift
//  Lectern
//
//  Moving a cut to play at another place: the order, what follows from it in
//  the time map and the operations, and what is saved.
//

import Foundation

private let grid30 = RecordingEditFrameGrid(frameRate: 30, duration: 30)

private func cut(_ start: Double, _ end: Double, _ layout: RecordingEditLayoutMode = .screenFullScreen) -> RecordingEditCut {
    RecordingEditCut(startTime: start, endTime: end, layoutMode: layout, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
}

private func operations(
    _ cuts: [RecordingEditCut],
    removals: [RecordingEditRemoval] = [],
    order: [UUID]? = nil
) -> RecordingEditOperations {
    RecordingEditOperations(
        decision: RecordingEditDecision(cuts: cuts, removals: removals, order: order),
        wholeTake: cut(0, 30),
        hasCamera: true,
        grid: grid30
    )
}

private func near(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.0001
}

/// The kept pieces as (start, end) in the order they play.
private func played(_ edit: RecordingEditOperations) -> [[Double]] {
    edit.pieces.map { [$0.startTime, $0.endTime] }
}

private func expectPlayed(_ edit: RecordingEditOperations, _ expected: [[Double]], _ message: String) throws {
    let got = played(edit)
    try expect(
        got.count == expected.count && zip(got, expected).allSatisfy { near($0[0], $1[0]) && near($0[1], $1[1]) },
        "\(message): got \(got)"
    )
}

func testEditOrderNormalising() throws {
    let cuts = [cut(0, 5), cut(5, 10), cut(10, 15)]
    let ids = cuts.map(\.id)

    try expect(RecordingEditOrder.normalised(nil, cuts: cuts) == nil, "No list is the order of the recording")
    try expect(RecordingEditOrder.normalised([], cuts: cuts) == nil, "An empty list is too")
    try expect(RecordingEditOrder.normalised(ids, cuts: cuts) == nil, "The same order is not kept")
    try expect(
        RecordingEditOrder.normalised([ids[2], ids[0], ids[1]], cuts: cuts) == [ids[2], ids[0], ids[1]],
        "A different order is"
    )
    try expect(
        RecordingEditOrder.normalised([ids[2], UUID(), ids[2], ids[0]], cuts: cuts) == [ids[2], ids[0], ids[1]],
        "Unknown and repeated IDs go, and a cut left out follows the one before it in the recording"
    )
    try expect(
        RecordingEditOrder.normalised([ids[1], ids[2]], cuts: cuts) == [ids[0], ids[1], ids[2]]
            || RecordingEditOrder.normalised([ids[1], ids[2]], cuts: cuts) == nil,
        "A first cut left out goes to the front"
    )

    // Pieces of one cut stay together.
    let pieces = [cut(0, 2), cut(3, 5)].map { piece -> RecordingEditCut in
        var copy = piece
        copy.id = ids[0]
        return copy
    } + [cuts[1]]
    let arranged = RecordingEditOrder.arranged(pieces, by: [ids[1], ids[0], ids[2]], cuts: cuts)
    try expect(arranged.map(\.startTime) == [5, 0, 3], "Both pieces of the first cut come after the second cut: \(arranged.map(\.startTime))")

    try expect(
        RecordingEditOrder.forwardRuns(of: [(0, 5), (5, 10)]) == [0..<2],
        "In the order of the recording is one run"
    )
    try expect(
        RecordingEditOrder.forwardRuns(of: [(10, 15), (0, 5), (5, 8)]) == [0..<1, 1..<3],
        "Going back starts a run, going on does not"
    )
    try expect(RecordingEditOrder.forwardRuns(of: []).isEmpty, "No cuts, no runs")
    try expect(RecordingEditOrder.forwardRuns(of: [(0, 5), (3, 8)]) == [0..<1, 1..<2], "Overlap starts a run")
}

func testEditMoveCut() throws {
    var edit = operations([cut(0, 10, .cameraFullScreen), cut(10, 20), cut(20, 30, .screenWithCamera)])
    let ids = edit.cuts.map(\.id)
    try expect(edit.order == nil && edit.canMove, "Nothing moved yet")

    try edit.moveCut(ids[0], toPosition: 2)
    try expect(edit.order == [ids[1], ids[2], ids[0]], "The first cut plays last")
    try expectPlayed(edit, [[10, 20], [20, 30], [0, 10]], "In the new order")
    try expect(edit.visibleCutIDs == [ids[1], ids[2], ids[0]], "The shown cuts follow")
    try expect(edit.cuts.map(\.id) == ids, "The cuts themselves stay in the order of the recording")
    try expect(edit.cuts[0].layoutMode == .cameraFullScreen, "Its look goes with it")
    try expect(near(edit.timeMap.outputDuration, 30), "Nothing is lost")

    var map = edit.timeMap
    try expect(near(map.outputTime(forSource: 0) ?? -1, 20), "The start of the moved cut is at 20 s of the export")
    try expect(near(map.sourceTime(forOutput: 25), 5), "And 25 s of the export is 5 s into it")
    try expect(near(map.sourceTime(forOutput: 5), 15), "The cut before it is where it was moved from")
    try expect(map.joins.count == 1 && map.joins[0].isReordered && near(map.joins[0].outputTime, 20), "One place where the cut was moved to")
    try expect(map.joins[0].leftOut == 0, "Nothing is left out there")
    try expect(near(map.outputLimit(ofRangeFrom: 3), 20), "A range from the start stops at the move")
    try expect(near(map.outputLimit(ofRangeFrom: 22), 30), "One after it goes to the end")

    // Back where it was: the list is dropped.
    try edit.moveCut(ids[0], toPosition: 0)
    try expect(edit.order == nil, "Back in the order of the recording")
    try expectPlayed(edit, [[0, 10], [10, 20], [20, 30]], "As it was")

    try edit.moveCut(ids[2], toPosition: 0)
    try expect(edit.order == [ids[2], ids[0], ids[1]], "The last cut plays first")
    try edit.moveCut(ids[2], by: 1)
    try expect(edit.order == [ids[0], ids[2], ids[1]], "One place later")
    try edit.moveCut(ids[2], by: -5)
    try expect(edit.order == [ids[2], ids[0], ids[1]], "Past the front it stops at the front")
    try edit.moveCut(ids[2], by: 5)
    try expect(edit.order == [ids[0], ids[1], ids[2]] || edit.order == nil, "Past the end it stops at the end")

    var single = operations([cut(0, 30)])
    do {
        try single.moveCut(single.cuts[0].id, toPosition: 1)
        throw TestFailure.failed("A single cut cannot be moved")
    } catch let refusal as RecordingEditRefusal {
        try expect(refusal == .noNeighbour, "Refused for want of another cut")
    }

    // A cut taken out completely is not somewhere to move past.
    var hidden = operations([cut(0, 10), cut(10, 20), cut(20, 30)])
    try hidden.delete(hidden.cuts[1].id)
    let hiddenIDs = hidden.cuts.map(\.id)
    try hidden.moveCut(hiddenIDs[0], toPosition: 1)
    try expectPlayed(hidden, [[20, 30], [0, 10]], "The hidden cut does not count")
    try hidden.moveCut(hiddenIDs[0], toPosition: 0)
    try expect(hidden.order == nil, "And back")
    map = hidden.timeMap
    try expect(map.joins.allSatisfy { !$0.isReordered }, "Footage taken out is not a move")
}

func testEditMovedCutsKeepWorking() throws {
    var edit = operations([cut(0, 10), cut(10, 20), cut(20, 30)])
    let ids = edit.cuts.map(\.id)
    try edit.moveCut(ids[0], toPosition: 2)

    // Trims stop at the neighbour in the recording, not the one that plays next.
    edit.trim(ids[0], edge: .end, to: 14)
    try expect(near(edit.cuts[0].endTime, 10), "It cannot grow into the cut that follows it in the recording")
    edit.trim(ids[1], edge: .start, to: 4)
    try expect(near(edit.cuts[1].startTime, 10), "Nor can that one grow back into it")
    edit.trim(ids[2], edge: .start, to: 14)
    try expect(near(edit.cuts[2].startTime, 20), "A cut after the moved one is clamped by the cut ahead of it in the recording")
    edit.trim(ids[0], edge: .end, to: 6)
    try expectPlayed(edit, [[10, 20], [20, 30], [0, 6]], "A trim of the moved cut")
    try expect(edit.order == [ids[1], ids[2], ids[0]], "It stays where it plays")

    // A split: both halves play together, in place.
    var split = operations([cut(0, 10), cut(10, 20), cut(20, 30)])
    let splitIDs = split.cuts.map(\.id)
    try split.moveCut(splitIDs[1], toPosition: 0)
    let second = try split.split(at: 15)
    try expect(split.order == [splitIDs[1], second, splitIDs[0], splitIDs[2]], "The second half follows the first: \(String(describing: split.order))")
    try expectPlayed(split, [[10, 15], [15, 20], [0, 10], [20, 30]], "Both halves play first")

    // Merging needs the cuts to follow on in the recording and in the edit.
    var merge = operations([cut(0, 10), cut(10, 20), cut(20, 30)])
    let mergeIDs = merge.cuts.map(\.id)
    try merge.moveCut(mergeIDs[0], toPosition: 2)
    do {
        try merge.merge(mergeIDs[0])
        throw TestFailure.failed("Cuts that were moved are not merged")
    } catch let refusal as RecordingEditRefusal {
        try expect(refusal == .outOfOrder, "Refused as out of order")
    }
    try merge.merge(mergeIDs[2])
    try expectPlayed(merge, [[10, 30], [0, 10]], "The two that were side by side in both are merged")

    // Removals: the pieces of a cut play together.
    var removals = operations([cut(0, 10), cut(10, 30)])
    let removalIDs = removals.cuts.map(\.id)
    try removals.delete(from: 15, to: 20)
    try removals.moveCut(removalIDs[1], toPosition: 0)
    try expectPlayed(removals, [[10, 15], [20, 30], [0, 10]], "A cut with footage taken out moves whole")
    try removals.moveCut(removalIDs[1], toPosition: 1)
    try expectPlayed(removals, [[0, 10], [10, 15], [20, 30]], "And back")

    // Delete and restore are in the recording's time, wherever the cut plays.
    var deleted = operations([cut(0, 10), cut(10, 30)])
    let deletedIDs = deleted.cuts.map(\.id)
    try deleted.moveCut(deletedIDs[1], toPosition: 0)
    try deleted.delete(from: 2, to: 4)
    try expectPlayed(deleted, [[10, 30], [0, 2], [4, 10]], "A range of the recording")
    let join = deleted.timeMap.joins.first { !$0.isReordered }
    try expect(join.map { near($0.sourceStart, 2) && near($0.sourceEnd, 4) } == true, "Left out between 2 s and 4 s")
    deleted.restore(from: 2, to: 4)
    try expectPlayed(deleted, [[10, 30], [0, 10]], "Given back")
}

func testEditMovedTimeMap() throws {
    var edit = operations([cut(0, 10), cut(10, 20), cut(20, 30)])
    let ids = edit.cuts.map(\.id)
    try edit.moveCut(ids[0], toPosition: 2)
    try edit.delete(from: 4, to: 6)
    try expectPlayed(edit, [[10, 20], [20, 30], [0, 4], [6, 10]], "The edit plays in this order")
    let map = edit.timeMap
    try expect(near(map.outputDuration, 28), "Two seconds are left out")

    // Playing starts from the playhead, or from what follows footage taken out.
    try expect(map.playbackStart(fromSource: 15)?.index == 0, "In the first cut to play")
    try expect(near(map.playbackStart(fromSource: 15)?.source ?? -1, 15), "At the playhead")
    try expect(map.playbackStart(fromSource: 2)?.index == 2, "In the moved cut")
    try expect(map.playbackStart(fromSource: 25)?.index == 1, "In the cut in the middle")
    let end = map.playbackStart(fromSource: 9.99)
    try expect(end?.index == 0 && near(end?.source ?? -1, 10), "The end of the last cut to play starts again at the first")
    let gap = map.playbackStart(fromSource: 5)
    try expect(gap?.index == 3 && near(gap?.source ?? -1, 6), "Footage taken out goes on to what follows it in the recording")

    try expect(near(map.nearestOutputTime(forSource: 5), 24), "Which is 24 s into the export")
    try expect(near(map.nearestOutputTime(forSource: 10.5), 0.5), "Kept footage keeps its place")
    try expect(near(map.nearestOutputTime(forSource: 35), 28), "Past everything is the end")

    let joins = map.joins
    try expect(joins.map(\.isReordered) == [true, false], "A move, then a stretch left out: \(joins)")
    try expect(near(joins[1].leftOut, 2), "Two seconds left out")
}

func testEditMovedPauses() throws {
    let silences = [RecordingPause(start: 4, end: 10), RecordingPause(start: 10, end: 16)]
    var edit = operations([cut(0, 10), cut(10, 30)])
    let ids = edit.cuts.map(\.id)
    let before = RecordingPauses.bands(of: silences, in: edit.timeMap)
    try expect(before.count == 1 && near(before[0].length, 12), "One pause across the join in the order of the recording")

    try edit.moveCut(ids[0], toPosition: 1)
    let after = RecordingPauses.bands(of: silences, in: edit.timeMap)
    try expect(after.count == 2, "Two once one of them has been moved: \(after.count)")
    try expect(after.allSatisfy { $0.sourceEnd > $0.sourceStart }, "Each is a stretch of the recording")
}

func testEditMovedSavedAndExported() throws {
    var edit = operations([cut(0, 10), cut(10, 20), cut(20, 30)])
    let ids = edit.cuts.map(\.id)
    try edit.moveCut(ids[2], toPosition: 0)
    try edit.delete(from: 12, to: 14)
    let decision = edit.decision
    try expect(decision.order == [ids[2], ids[0], ids[1]], "The decision has the order")

    let data = try JSONEncoder().encode(decision)
    let decoded = try JSONDecoder().decode(RecordingEditDecision.self, from: data)
    try expect(decoded == decision, "It comes back from JSON")
    let record = RecordingExportRecord(
        settings: .default,
        cuts: decision.cuts,
        removals: decision.removals,
        order: decision.order,
        appBuild: "28"
    )
    let recordData = try JSONEncoder().encode(record)
    let decodedRecord = try JSONDecoder().decode(RecordingExportRecord.self, from: recordData)
    try expect(decodedRecord.decision == decision, "An export record keeps it")

    // Saved before cuts could be moved: no order, and nothing breaks.
    let old = Data(#"{"cuts": [], "removals": []}"#.utf8)
    let decodedOld = try JSONDecoder().decode(RecordingEditDecision.self, from: old)
    try expect(decodedOld.order == nil, "No order in an old edit")
    let garbled = Data(#"{"cuts": [], "removals": [], "order": "nonsense"}"#.utf8)
    let decodedGarbled = try JSONDecoder().decode(RecordingEditDecision.self, from: garbled)
    try expect(decodedGarbled.order == nil, "A garbled order is ignored")

    // What is rendered: one cut for each piece, in the order they play.
    let flat = decision.flattened()
    try expect(flat.removals.isEmpty, "The removals are applied")
    try expect(flat.cuts.map { [$0.startTime, $0.endTime] }.count == 4, "Four pieces")
    try expect(Set(flat.cuts.map(\.id)).count == 4, "Each with an ID of its own")
    let flatMap = RecordingEditTimeMap(kept: flat.keptPieces())
    let originalMap = edit.timeMap
    try expect(
        zip(flatMap.pieces, originalMap.pieces).allSatisfy { near($0.sourceStart, $1.sourceStart) && near($0.outputStart, $1.outputStart) }
            && flatMap.pieces.count == originalMap.pieces.count,
        "The same pieces in the same order after flattening"
    )
    let again = flat.flattened()
    try expect(
        again == flat || again.keptPieces().map(\.startTime) == flat.keptPieces().map(\.startTime),
        "Flattening twice changes nothing"
    )

    // In the order of the recording the list is not kept.
    var plain = operations([cut(0, 10), cut(10, 20)])
    try plain.delete(from: 2, to: 4)
    try expect(plain.decision.flattened().order == nil, "No list for an edit in order")

    // Only a new order, with nothing removed, is still rendered in that order.
    var onlyMoved = operations([cut(0, 10), cut(10, 20)])
    try onlyMoved.moveCut(onlyMoved.cuts[0].id, toPosition: 1)
    let flatMoved = onlyMoved.decision.flattened()
    try expect(flatMoved.keptPieces().map(\.startTime) == [10, 0], "Moved with nothing removed: \(flatMoved.keptPieces().map(\.startTime))")
}

func testEditMoveRandomOperations() throws {
    var seed: UInt64 = 20_261_210
    func random(_ upper: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(upper))
    }

    for run in 0..<300 {
        var edit = operations([cut(0, 30)])
        for step in 0..<40 {
            let time = Double(random(3100)) / 100 - 0.5
            let ids = edit.visibleCutIDs
            let id = ids[random(ids.count)]
            switch random(9) {
            case 0: _ = try? edit.split(at: time)
            case 1: _ = try? edit.merge(id)
            case 2: edit.trim(id, edge: .start, to: time)
            case 3: edit.trim(id, edge: .end, to: time)
            case 4: _ = try? edit.delete(from: time, to: time + Double(random(600)) / 100)
            case 5: _ = try? edit.delete(id)
            case 6, 7: _ = try? edit.moveCut(id, toPosition: random(ids.count + 1))
            default:
                if let join = edit.timeMap.joins.first(where: { !$0.isReordered }) {
                    edit.restore(from: join.sourceStart, to: join.sourceEnd)
                }
            }

            let message = "Run \(run) step \(step)"
            // In the order of the recording cuts never overlap, whatever plays when.
            let sorted = edit.pieces.sorted { $0.startTime < $1.startTime }
            try expect(zip(sorted, sorted.dropFirst()).allSatisfy { $0.endTime <= $1.startTime + 0.000_001 }, "\(message): overlap")
            try expect(!edit.pieces.isEmpty, "\(message): nothing left")
            try expect(edit.cuts.map(\.startTime) == edit.cuts.map(\.startTime).sorted(), "\(message): cuts out of order")
            try expect(Set(edit.cuts.map(\.id)).count == edit.cuts.count, "\(message): two cuts share an ID")

            if let order = edit.order {
                try expect(Set(order) == Set(edit.cuts.map(\.id)) && order.count == edit.cuts.count, "\(message): the order is not every cut once")
                try expect(order != edit.cuts.map(\.id), "\(message): an order that is the recording's is kept")
            }
            // Pieces of one cut sit together.
            let shown = edit.pieces.map(\.id)
            var closed = Set<UUID>()
            for (index, id) in shown.enumerated() where index == 0 || shown[index - 1] != id {
                try expect(closed.insert(id).inserted, "\(message): a cut is split by another")
            }
            let total = edit.pieces.reduce(0) { $0 + ($1.endTime - $1.startTime) }
            try expect(near(edit.timeMap.outputDuration, total), "\(message): the export is not as long as what is kept")
        }
    }
}

func testEditForwardRunsInRender() throws {
    // The runs are what the picture is read in: one for an edit in order.
    let plain = RecordingEditOrder.forwardRuns(of: [(0, 4), (6, 9), (9, 12)])
    try expect(plain == [0..<3], "A gap is not a new run")
    let moved = RecordingEditOrder.forwardRuns(of: [(20, 30), (0, 10), (10, 15), (40, 50), (2, 3)])
    try expect(moved == [0..<1, 1..<4, 4..<5], "Each return starts a run: \(moved)")
}

func testEditDragPosition() throws {
    let ranges: [(start: Double, end: Double)] = [(0, 10), (10, 20), (20, 30)]
    try expect(RecordingEditOrder.position(of: 0, in: ranges, shift: 0) == 0, "Not moved")
    try expect(RecordingEditOrder.position(of: 0, in: ranges, shift: 4) == 0, "A little way")
    try expect(RecordingEditOrder.position(of: 0, in: ranges, shift: 11) == 1, "Over the middle of the next one")
    try expect(RecordingEditOrder.position(of: 0, in: ranges, shift: 40) == 2, "Past the end")
    try expect(RecordingEditOrder.position(of: 2, in: ranges, shift: -11) == 1, "Back one")
    try expect(RecordingEditOrder.position(of: 2, in: ranges, shift: -40) == 0, "To the front")
    try expect(RecordingEditOrder.position(of: 1, in: ranges, shift: 4) == 1, "In the middle, a little")
    try expect(RecordingEditOrder.position(of: 1, in: ranges, shift: 6) == 1, "Not yet over the centre of the last")
    try expect(RecordingEditOrder.position(of: 1, in: ranges, shift: 11) == 2, "Over the centre of the last")
    try expect(RecordingEditOrder.position(of: 5, in: ranges, shift: 0) == 0, "Not one of them")
}
