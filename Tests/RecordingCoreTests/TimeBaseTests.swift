//
//  TimeBaseTests.swift
//  Lectern
//
//  The editor's time map and the export agree about where each kept stretch
//  lands. The export works out its stretches in its own place from the
//  flattened cuts, the editor from `keptPieces`; here both are built from one
//  decision, with a split, a removal and a moved cut, and compared. The
//  render's rule is held below exactly as build 0.35 had it, so that a change
//  to how the export resolves its cuts shows up as a difference.
//

import Foundation

/// The render's cuts as build 0.35 resolved them: a copy of the rule, kept
/// here so that it can be held to.
private struct LegacyResolvedCut: Equatable {
    var start: Double
    var end: Double
    var outputStart: Double
}

private func legacyResolvedCuts(
    _ cuts: [RecordingEditCut],
    order: [UUID]?,
    totalDuration: Double,
    hasCamera: Bool
) -> [LegacyResolvedCut] {
    let safeDuration = max(totalDuration.isFinite ? totalDuration : 0, 0.1)
    var outputStart = 0.0
    let sanitizedCuts = RecordingEditDecision.sanitisedCuts(cuts, duration: safeDuration)
        .map { cut -> RecordingEditCut in
            var sanitized = cut
            if sanitized.layoutMode.requiresCamera && !hasCamera {
                sanitized.layoutMode = .screenFullScreen
            }
            sanitized.cameraFrame = sanitized.cameraFrame.clamped()
            return sanitized
        }
    let sourceCuts: [RecordingEditCut]
    if sanitizedCuts.isEmpty {
        sourceCuts = [
            RecordingEditCut(
                startTime: 0,
                endTime: safeDuration,
                layoutMode: hasCamera ? .screenWithCamera : .screenFullScreen,
                cameraFrame: .defaultCameraFrame,
                cameraShape: .circle
            )
        ]
    } else {
        sourceCuts = RecordingEditOrder.arranged(sanitizedCuts, by: order, cuts: sanitizedCuts)
    }
    return sourceCuts.map { cut in
        defer { outputStart += max(0, cut.endTime - cut.startTime) }
        return LegacyResolvedCut(start: cut.startTime, end: cut.endTime, outputStart: outputStart)
    }
}

private func baseCut(_ start: Double, _ end: Double) -> RecordingEditCut {
    RecordingEditCut(startTime: start, endTime: end, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
}

private func nearly(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.000_001
}

/// A fixed set of decisions: the whole take, a split, a removal, a moved cut,
/// and a moved cut with a removal inside it.
private func timeBaseDecisions() -> [(name: String, decision: RecordingEditDecision)] {
    let whole = baseCut(0, 30)
    let first = baseCut(0, 10)
    let second = baseCut(10, 20)
    let third = baseCut(20, 30)
    let removal = RecordingEditRemoval(startTime: 3, endTime: 4.5)
    let another = RecordingEditRemoval(startTime: 12, endTime: 13)
    return [
        ("whole take", RecordingEditDecision(cuts: [whole])),
        ("a split", RecordingEditDecision(cuts: [baseCut(0, 12), baseCut(12, 30)])),
        ("a removal", RecordingEditDecision(cuts: [whole], removals: [removal])),
        ("two removals", RecordingEditDecision(cuts: [first, second, third], removals: [removal, another])),
        ("a moved cut", RecordingEditDecision(cuts: [first, second, third], order: [third.id, first.id, second.id])),
        (
            "a moved cut and a removal",
            RecordingEditDecision(cuts: [first, second, third], removals: [removal, another], order: [second.id, third.id, first.id])
        )
    ]
}

func testEditorTimeMapAgreesWithTheRendersCuts() throws {
    for (name, decision) in timeBaseDecisions() {
        // The export flattens first, then resolves; the editor keeps the pieces.
        let flat = decision.flattened()
        let resolved = legacyResolvedCuts(flat.cuts, order: flat.order, totalDuration: 30, hasCamera: true)
        let map = RecordingEditTimeMap(kept: decision.keptPieces())
        try expect(resolved.count == map.pieces.count, "\(name): the same number of stretches, \(resolved.count) and \(map.pieces.count)")
        for (cut, piece) in zip(resolved, map.pieces) {
            try expect(nearly(cut.start, piece.sourceStart) && nearly(cut.end, piece.sourceEnd), "\(name): the same footage")
            try expect(nearly(cut.outputStart, piece.outputStart), "\(name): it lands in the same place, \(cut.outputStart) and \(piece.outputStart)")
        }
        try expect(
            nearly(resolved.last.map { $0.outputStart + $0.end - $0.start } ?? 0, map.outputDuration),
            "\(name): the same length"
        )

        // The export now resolves its cuts in the one place the editor's map is
        // also made from. With no clips it gives what 0.35 gave.
        let shared = RecordingProgramme.resolve(flat.cuts, order: flat.order, totalDuration: 30, hasCamera: true).resolvedCuts
        try expect(shared.count == resolved.count, "\(name): the shared builder gives the same stretches")
        for (cut, made) in zip(resolved, shared) {
            try expect(
                cut.start == made.startSeconds && cut.end == made.endSeconds && cut.outputStart == made.outputStartSeconds,
                "\(name): and to the last digit the same times"
            )
        }
    }
}

/// With clips in, the editor's map and the render's cuts still agree, since both
/// come from one programme.
func testEditorTimeMapAgreesWithTheRendersCutsWithClips() throws {
    let insertions = [
        RecordingProgramme.Insertion(id: UUID(), position: .start, duration: 4),
        RecordingProgramme.Insertion(id: UUID(), position: .before(7.25), duration: 2.5),
        RecordingProgramme.Insertion(id: UUID(), position: .end, duration: 3)
    ]
    for (name, decision) in timeBaseDecisions() {
        let flat = decision.flattened()
        let programme = RecordingProgramme.resolve(
            flat.cuts, order: flat.order, totalDuration: 30, hasCamera: true, insertions: insertions
        )
        let map = RecordingEditTimeMap(kept: decision.keptPieces(), insertions: insertions)
        let resolved = programme.resolvedCuts
        try expect(resolved.count == map.pieces.count, "\(name) with clips: the same stretches")
        for (cut, piece) in zip(resolved, map.pieces) {
            try expect(
                nearly(cut.startSeconds, piece.sourceStart) && nearly(cut.endSeconds, piece.sourceEnd)
                    && nearly(cut.outputStartSeconds, piece.outputStart),
                "\(name) with clips: the same footage in the same place"
            )
        }
        try expect(nearly(programme.outputDuration, map.outputDuration), "\(name) with clips: the same length")
        let kept = decision.keptPieces().reduce(0) { $0 + $1.duration }
        try expect(nearly(map.outputDuration, kept + 9.5), "\(name) with clips: the take's length and the clips'")
    }
}

/// What build 0.35 wrote for the sound of a decision: held, so that an export
/// without clips has the same stretches of sound and the same fades.
func testSoundSegmentsOfAnEditWithoutClipsAreHeld() throws {
    for (name, decision) in timeBaseDecisions() {
        let flat = decision.flattened()
        let resolved = legacyResolvedCuts(flat.cuts, order: flat.order, totalDuration: 30, hasCamera: true)
        let segments = resolved.map {
            RecordingAudioSegment(sourceStart: $0.start, duration: $0.end - $0.start, outputStart: $0.outputStart)
        }
        let joined = RecordingAudioSegment.joiningContiguous(segments)
        // Stretches that follow on in the recording are one, and no others.
        var expected = 0
        for (index, segment) in segments.enumerated() where index == 0 || segments[index - 1].isFollowedByASkip(to: segment) {
            expected += 1
        }
        try expect(joined.count == expected, "\(name): contiguous stretches join, \(joined.count) and \(expected)")
        let total = segments.reduce(0) { $0 + $1.duration }
        try expect(nearly(joined.reduce(0) { $0 + $1.duration }, total), "\(name): joining keeps the length")
        let ramps = RecordingJoinFades.ramps(for: segments, sourceDuration: 30)
        try expect(
            zip(ramps, ramps.dropFirst()).allSatisfy { $0.range.end <= $1.range.start },
            "\(name): fades do not overlap"
        )
    }

    // Fixed values, as build 0.35 gave them.
    func describe(_ ramps: [RecordingJoinFades.Ramp]) -> [String] {
        ramps.map { String(format: "%@ %.3f-%.3f", $0.rises ? "in" : "out", $0.range.start.seconds, $0.range.end.seconds) }
    }
    let removal = RecordingEditDecision(cuts: [baseCut(0, 30)], removals: [RecordingEditRemoval(startTime: 3, endTime: 4.5)]).flattened()
    let segments = legacyResolvedCuts(removal.cuts, order: removal.order, totalDuration: 30, hasCamera: true).map {
        RecordingAudioSegment(sourceStart: $0.start, duration: $0.end - $0.start, outputStart: $0.outputStart)
    }
    try expect(
        describe(RecordingJoinFades.ramps(for: segments, sourceDuration: 30)) == ["out 2.975-3.000", "in 3.000-3.025"],
        "A removal is a fade out and in at 3 s: \(describe(RecordingJoinFades.ramps(for: segments, sourceDuration: 30)))"
    )
}
