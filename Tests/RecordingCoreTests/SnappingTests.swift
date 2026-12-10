import Foundation

private func near(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.000_5
}

private func cut(_ start: Double, _ end: Double) -> RecordingEditCut {
    RecordingEditCut(startTime: start, endTime: end, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
}

private func target(_ time: Double, _ kind: RecordingSnapTarget.Kind) -> RecordingSnapTarget {
    RecordingSnapTarget(time: time, kind: kind)
}

func testSnapping() throws {
    try expect(near(RecordingSnapping.reach(pixelsPerSecond: 80), 0.1), "Eight points, in seconds")
    try expect(near(RecordingSnapping.reach(pixelsPerSecond: 4), 0.3), "But never more than 0.3 s")

    func snapped(_ time: Double, _ targets: [RecordingSnapTarget]) -> RecordingSnapTarget? {
        RecordingSnapping.target(for: time, among: targets, within: 0.2)
    }
    let word = target(5.0, .word)
    try expect(snapped(5.19, [word]) == word, "Within reach")
    try expect(snapped(5.21, [word]) == nil, "Out of reach")
    try expect(snapped(5.0, []) == nil, "Nothing to snap to")
    try expect(
        snapped(5.04, [word, target(5.1, .word)])?.time == 5.0,
        "The nearer of two"
    )
    // A tie, or nearly one, goes to the edge or playhead, then the pause.
    try expect(snapped(5.03, [word, target(5.06, .pause)])?.kind == .pause, "A pause beats a word about as near")
    try expect(snapped(5.03, [word, target(5.06, .pause), target(4.96, .edge)])?.kind == .edge, "An edge beats both")
    try expect(snapped(5.01, [word, target(5.15, .playhead)])?.kind == .word, "A word much nearer still wins")

    let first = cut(0, 5)
    let second = cut(8, 12)
    let silences = [RecordingPause(start: 3, end: 4), RecordingPause(start: 9, end: 9.5)]
    let recording = RecordingSnapping.targetsInRecording(
        cuts: [first, second],
        dragged: (second.id, .start),
        silences: silences,
        wordTimes: [2.5],
        playhead: 6.5
    )
    func times(_ targets: [RecordingSnapTarget], _ kind: RecordingSnapTarget.Kind) -> [Double] {
        targets.filter { $0.kind == kind }.map(\.time).sorted()
    }
    try expect(times(recording, .edge) == [0, 5, 12], "Every edge but the one being dragged: \(times(recording, .edge))")
    try expect(times(recording, .pause) == [3, 4, 9, 9.5], "Both ends of each pause")
    try expect(times(recording, .word) == [2.5] && times(recording, .playhead) == [6.5], "Words and the playhead")

    // 5 to 8 is removed, so the export is 0-5 then 8-12 as 5-9.
    let map = RecordingEditTimeMap(kept: [first, second])
    let export = RecordingSnapping.targetsInExport(map: map, silences: silences, wordTimes: [2.5, 6, 11], playhead: 1)
    try expect(times(export, .edge) == [0, 5, 9], "The joins and ends of the export: \(times(export, .edge))")
    try expect(times(export, .pause) == [3, 4, 6, 6.5], "Pauses move up with what was removed: \(times(export, .pause))")
    try expect(times(export, .word) == [2.5, 8], "A removed word offers nothing: \(times(export, .word))")
    try expect(times(export, .playhead) == [1], "The playhead is in export time already")
    try expect(
        times(RecordingSnapping.targetsInExport(map: map, silences: [], wordTimes: [], playhead: nil), .playhead).isEmpty,
        "No playhead while it is the thing dragged"
    )

    let words = [
        CaptionSpokenWord(text: "So", key: "so", isCJK: false, end: 0.4, start: 0.1),
        CaptionSpokenWord(text: "then", key: "then", isCJK: false, end: 0.9)
    ]
    let wordTimes = RecordingSnapping.wordTimes(of: words, audioStart: 0.5)
    try expect(
        wordTimes.count == 3 && zip(wordTimes, [0.6, 0.9, 1.4]).allSatisfy { near($0, $1) },
        "Starts and ends, counted from the start of the recording: \(wordTimes)"
    )

    var analysis = RecordingTakeAnalysis(
        level: .voice, sourceByteCount: 1, sourceModified: Date(timeIntervalSinceReferenceDate: 0),
        voice: CaptionVoiceActivity(intervals: [0...1], duration: 1), audioStart: 0, levels: Data([1, 2])
    )
    try expect(!analysis.hasEnglishWords, "Listening alone has no words")
    analysis.add(words: words, voice: analysis.voice, audioStart: 0.5, engine: .parakeetV2)
    try expect(analysis.hasEnglishWords && analysis.levels == Data([1, 2]), "Words are added and the waveform stays")
    analysis.modelRevision = "older"
    try expect(!analysis.hasEnglishWords, "Words from older model files are redone")
}
