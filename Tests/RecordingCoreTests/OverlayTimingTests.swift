import Foundation

private func pieces(_ values: [[Double]]) -> [OverlayTimePiece] {
    values.map { OverlayTimePiece(sourceStart: $0[0], sourceEnd: $0[1], outputStart: $0[2]) }
}

/// A stretch across a removal plays as two runs, and the second carries on
/// counting where the first stopped.
func testOverlayRunsAcrossARemoval() throws {
    // 0...4 and 5...10 kept: the second second of footage between is cut out.
    let map = pieces([[0, 4, 0], [5, 10, 4]])
    let runs = OverlayTiming.runs(forSource: 2, to: 7, in: map)
    try expect(runs.count == 2, "A stretch over a removal has two runs: \(runs)")
    try expect(runs[0].output == 2...4 && runs[0].elapsedBefore == 0, "First run: \(runs[0])")
    try expect(runs[1].output == 4...6 && runs[1].elapsedBefore == 2, "Second run: \(runs[1])")
    try expect(OverlayTiming.total(of: runs) == 4, "Four seconds play of the five")

    let at = OverlayTiming.elapsed(atOutput: 5, in: runs)
    try expect(at?.elapsed == 3 && at?.total == 4, "Elapsed counts only what plays: \(String(describing: at))")
    try expect(OverlayTiming.elapsed(atOutput: 1, in: runs) == nil, "Nothing before it starts")
    try expect(OverlayTiming.elapsed(atOutput: 6, in: runs) == nil, "Nothing after it ends")
}

/// A stretch whose footage is all cut out has no runs.
func testOverlayRunsOfCutFootage() throws {
    let map = pieces([[0, 4, 0], [5, 10, 4]])
    try expect(OverlayTiming.runs(forSource: 4.2, to: 4.8, in: map).isEmpty, "A removed stretch has no run")
    try expect(OverlayTiming.runs(forSource: 3, to: 3, in: map).isEmpty, "An empty stretch has no run")
}

/// Where a cut has been moved the stretch plays out of order: runs are in the
/// order they play.
func testOverlayRunsOfAMovedCut() throws {
    // The second half of the take plays first.
    let map = pieces([[5, 10, 0], [0, 5, 5]])
    let runs = OverlayTiming.runs(forSource: 3, to: 7, in: map)
    try expect(runs.count == 2, "Two runs: \(runs)")
    try expect(runs[0].output == 0...2 && runs[0].elapsedBefore == 0, "The later footage plays first: \(runs[0])")
    try expect(runs[1].output == 8...10 && runs[1].elapsedBefore == 2, "Then the earlier: \(runs[1])")
}

/// Fades are in elapsed time: no step where footage was cut out, and they rise
/// and fall once.
func testOverlayFadesHaveNoStep() throws {
    let map = pieces([[0, 4, 0], [5, 10, 4]])
    let runs = OverlayTiming.runs(forSource: 2, to: 7, in: map)
    let total = OverlayTiming.total(of: runs)
    var previous = -1.0
    var peaked = false
    var worstStep = 0.0
    var time = 2.0
    while time < 6.0 {
        let at = try XCTUnwrap(OverlayTiming.elapsed(atOutput: time, in: runs), "inside")
        let value = OverlayTiming.opacity(elapsed: at.elapsed, total: total, fadeIn: 1, fadeOut: 1)
        try expect(value >= 0 && value <= 1, "Opacity is a fraction")
        if previous >= 0 {
            worstStep = max(worstStep, abs(value - previous))
            if value < previous { peaked = true } else {
                try expect(!peaked, "Opacity falls once and does not rise again: \(time)")
            }
        }
        previous = value
        time += 0.01
    }
    try expect(worstStep <= 0.011, "No step at the join: \(worstStep)")
    try expect(OverlayTiming.opacity(elapsed: 0, total: 4, fadeIn: 1, fadeOut: 1) == 0, "Starts clear")
    try expect(OverlayTiming.opacity(elapsed: 2, total: 4, fadeIn: 1, fadeOut: 1) == 1, "Full in the middle")
    try expect(OverlayTiming.opacity(elapsed: 0, total: 4, fadeIn: 0, fadeOut: 0) == 1, "No fade is full at once")
    // A stretch shorter than its fades meets in the middle.
    try expect(OverlayTiming.opacity(elapsed: 0.5, total: 1, fadeIn: 1, fadeOut: 1) == 0.5, "Short fades meet")
}

/// The time map of an edit and the plain list the render supplies give the same runs.
func testOverlayPiecesFromTheTimeMap() throws {
    let cut = { (start: Double, end: Double) in
        RecordingEditCut(
            startTime: start, endTime: end, layoutMode: .screenFullScreen,
            cameraFrame: .defaultCameraFrame, cameraShape: .circle
        )
    }
    let decision = RecordingEditDecision(
        cuts: [cut(0, 10)],
        removals: [RecordingEditRemoval(startTime: 4, endTime: 5)]
    )
    let map = RecordingEditTimeMap(kept: decision.keptPieces())
    let fromMap = OverlayTiming.runs(forSource: 2, to: 7, in: map.overlayPieces)
    let flattened = decision.flattened().keptPieces()
    var start = 0.0
    let plain = flattened.map { piece -> OverlayTimePiece in
        defer { start += piece.duration }
        return OverlayTimePiece(sourceStart: piece.startTime, sourceEnd: piece.endTime, outputStart: start)
    }
    try expect(OverlayTiming.runs(forSource: 2, to: 7, in: plain) == fromMap, "The render's pieces agree with the editor's")
}
