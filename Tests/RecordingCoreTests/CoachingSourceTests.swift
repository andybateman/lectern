import Foundation

private func removal(_ start: Double, _ end: Double, _ reason: RecordingEditRemoval.Reason, enabled: Bool = true, note: String? = nil) -> RecordingEditRemoval {
    RecordingEditRemoval(startTime: start, endTime: end, reason: reason, isEnabled: enabled, note: note)
}

private func source(removals: [RecordingEditRemoval], cuts: [ClosedRange<Double>] = [0...60]) -> CoachingSource {
    var analysis = RecordingTakeAnalysis(
        level: .voice,
        sourceByteCount: 1,
        sourceModified: Date(timeIntervalSince1970: 0),
        voice: CaptionVoiceActivity(intervals: [], duration: 60),
        audioStart: 0
    )
    analysis.words = []
    return CoachingSource(
        analysis: analysis,
        script: [],
        marks: [],
        removals: removals,
        cuts: cuts,
        duration: 60,
        findsRetakesItself: false
    )
}

func testCoachingJudgesTheRawDelivery() throws {
    let all = [
        removal(5, 8, .fluffedLine, note: "Thanks for"),
        removal(12, 15, .fluffedLine, enabled: false, note: "Your help"),
        removal(20, 24, .retake, note: "Please keep the old"),
        removal(30, 31, .pause),
        removal(40, 41, .filler),
        removal(50, 52, .manual),
        removal(55, 57, .manual, enabled: false)
    ]
    let input = source(removals: all).input()
    // Fluffed lines and retakes are out whether on or off; a manual cut only when it is on;
    // what Tidy Up trims (a pause, an um) stays in; a manual cut that is off is given back.
    try expect(
        CoachingKept(input.kept).ranges == [0...5, 8...12, 15...20, 24...50, 52...60],
        "The judged footage: \(CoachingKept(input.kept).ranges)"
    )
    try expect(input.earlierAttempts.map(\.text) == ["Thanks for", "Your help", "Please keep the old"], "Earlier attempts: \(input.earlierAttempts.map(\.text))")
    try expect(input.earlierAttempts.map(\.start) == [5, 12, 20], "With their times")

    // Footage trimmed away from the take is not judged.
    let trimmed = source(removals: [removal(5, 8, .fluffedLine)], cuts: [2...10, 20...30]).input()
    try expect(CoachingKept(trimmed.kept).ranges == [2...5, 8...10, 20...30], "Outside the cuts is not judged: \(CoachingKept(trimmed.kept).ranges)")

    // A removal that ends where the take does, or covers a whole cut.
    let wholly = source(removals: [removal(0, 60, .fluffedLine)]).input()
    try expect(wholly.kept.isEmpty, "Nothing is left when it is all earlier attempts")
}

func testCoachingOnlyReadsTheEdit() throws {
    let cuts = [
        RecordingEditCut(startTime: 0, endTime: 30, layoutMode: .cameraFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle, number: 1)
    ]
    let removals = [removal(5, 8, .fluffedLine), removal(10, 11, .pause)]
    let decision = RecordingEditDecision(cuts: cuts, removals: removals)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let before = try encoder.encode(decision)

    var run = coachingRun(sentences: 6)
    run.say("Thanks for", then: 0.5)
    var analysis = RecordingTakeAnalysis(
        level: .speech,
        sourceByteCount: 1,
        sourceModified: Date(timeIntervalSince1970: 0),
        voice: run.voice,
        audioStart: 0
    )
    analysis.words = run.words
    let gathered = CoachingSource(
        analysis: analysis,
        script: [],
        marks: [],
        removals: decision.removals,
        cuts: decision.cuts.map { $0.startTime...$0.endTime },
        duration: 30
    )
    let report = CoachingAnalyser.report(for: gathered.input())
    _ = CoachingCard.make(report: report, thresholds: CoachingThresholds())

    let after = try encoder.encode(decision)
    try expect(after == before, "Looking at a take leaves its edit exactly as it was")
    try expect(report.wordCount > 0, "And the card has something to say")
}

func testCoachingFindsRetakesWhereReviewHasNone() throws {
    let script = CaptionText.scriptWords(from: (0..<5).map { CoachingRun.sentence($0, words: 8) }.joined(separator: " "))
    var run = CoachingRun()
    let line = CoachingRun.sentence(1, words: 8)
    run.say(CoachingRun.sentence(0, words: 8), perWord: 0.35, then: 0.6)
    run.say(line.split(separator: " ").prefix(5).joined(separator: " "), perWord: 0.35, then: 1.2)
    run.say(line, perWord: 0.35, then: 0.6)
    for number in 2..<5 { run.say(CoachingRun.sentence(number, words: 8), perWord: 0.35, then: 0.6) }
    var analysis = RecordingTakeAnalysis(
        level: .speech,
        sourceByteCount: 1,
        sourceModified: Date(timeIntervalSince1970: 0),
        voice: run.voice,
        audioStart: 0
    )
    analysis.words = run.words
    analysis.engine = .parakeetV2
    analysis.modelRevision = RecordingTakeAnalysis.revision(of: .parakeetV2)
    let make = { (finds: Bool) in
        CoachingSource(
            analysis: analysis,
            script: script,
            marks: [],
            removals: [],
            cuts: [0...run.time],
            duration: run.time,
            findsRetakesItself: finds
        )
    }
    let found = make(true).earlierAttempts()
    try expect(found.count == 1 && found[0].reason == .retake, "The restart is found as a retake: \(found.count)")
    try expect(make(false).earlierAttempts().isEmpty, "Not looked for when told not to")

    // With a retake already in the edit it is used as it is and nothing is looked for twice.
    let existing = RecordingEditRemoval(startTime: 1, endTime: 2, reason: .retake, isEnabled: false)
    var again = make(true)
    again.removals = [existing]
    try expect(again.earlierAttempts() == [existing], "Review's own retakes are the ones used")
}
