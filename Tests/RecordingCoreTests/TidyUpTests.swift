import Foundation

private func describe(_ removals: [RecordingEditRemoval]) -> [String] {
    removals.map { String(format: "%.2f-%.2f", $0.startTime, $0.endTime) }
}

private func describe(_ suggestions: [RecordingFillerSuggestion]) -> [String] {
    suggestions.map { String(format: "%.2f-%.2f %@", $0.startTime, $0.endTime, $0.word) }
}

private func wholeTake(_ duration: Double) -> RecordingEditCut {
    RecordingEditCut(startTime: 0, endTime: duration, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
}

private let pausedVoice = CaptionVoiceActivity(intervals: [2.0...5.0, 8.0...10.0, 10.8...12.0], duration: 15)
private let pausedSilences = RecordingPauses.silences(voice: pausedVoice, audioStart: 0, duration: 15)

private func trimmed(
    _ removals: [RecordingEditRemoval],
    settings: RecordingTrimSettings = RecordingTrimSettings()
) -> [RecordingEditRemoval] {
    RecordingTidyUp.trimmingPauses(removals, cuts: [wholeTake(15)], silences: pausedSilences, settings: settings)
}

func testTidyUpPauses() throws {
    let first = trimmed([])
    try expect(
        describe(first) == ["0.00-1.65", "5.25-7.65", "12.50-15.00"],
        "The lead in, the long pause and the end, leaving room either side: \(describe(first))"
    )
    try expect(first.allSatisfy { $0.reason == .pause && $0.isEnabled && !$0.isUserAdjusted }, "Proposals")
    try expect(first[1].note == "3.0 s pause", "Says how long it was: \(first[1].note ?? "none")")
    try expect(trimmed(first) == first, "Working them out again changes nothing")

    var tighter = RecordingTrimSettings()
    tighter.longerThan = 0.6
    tighter.leave = 0.4
    try expect(trimmed(first, settings: tighter).count == 4, "A shorter pause is trimmed when asked")
    tighter.leave = 0.6
    try expect(trimmed(first, settings: tighter).count == 3, "But not for less than 0.3 s")

    // A trim the user has given back stays given back.
    var chosen = first
    chosen[1].isEnabled = false
    chosen[1].isUserAdjusted = true
    let again = trimmed(chosen)
    try expect(again == chosen, "A pause kept by hand is left alone: \(describe(again))")
    try expect(
        RecordingTidyUp.removingPauseTrims(chosen) == [chosen[1]],
        "Switching off removes the trims and remembers what was kept"
    )

    let byHand = RecordingEditRemoval(startTime: 6, endTime: 7)
    let around = trimmed([byHand])
    try expect(around.contains(byHand), "A cut made by hand is not touched")
    try expect(
        describe(around.filter { $0.reason == .pause }) == ["0.00-1.65", "5.25-7.65", "12.50-15.00"],
        "Silence either side of a cut is one pause: \(describe(around))"
    )
}

func testTidyUpClicks() throws {
    let voice = CaptionVoiceActivity(
        intervals: [0.3...0.45, 1.4...1.58, 2.6...5.0, 8.0...9.0, 11.0...11.15],
        duration: 12
    )
    let removals = RecordingTidyUp.trimmingPauses(
        [],
        cuts: [wholeTake(12)],
        silences: RecordingPauses.silences(voice: voice, audioStart: 0, duration: 12),
        settings: RecordingTrimSettings()
    )
    try expect(
        describe(removals) == ["0.00-2.25", "5.25-7.65", "9.50-12.00"],
        "The clicks of starting and stopping do not hold on to the ends: \(describe(removals))"
    )
}

private func word(_ key: String, _ start: Double, _ end: Double) -> CaptionSpokenWord {
    CaptionSpokenWord(text: key, key: key, isCJK: false, end: end, start: start)
}

private let umVoice = CaptionVoiceActivity(intervals: [1.0...3.0, 4.0...4.5, 5.0...5.4, 7.0...10.0], duration: 12)
private let umWords = [
    word("so", 1.0, 1.5), word("hello", 2.0, 2.9), word("um", 4.0, 4.3), word("uh", 5.0, 5.2),
    word("right", 7.1, 7.5), word("er", 8.0, 8.2), word("then", 8.6, 9.0)
]
private func suggestions(audioStart: Double = 0, scriptKeys: Set<String> = []) -> [RecordingFillerSuggestion] {
    RecordingTidyUp.fillerSuggestions(
        words: umWords,
        voice: umVoice,
        audioStart: audioStart,
        duration: 12 + audioStart,
        scriptKeys: scriptKeys
    )
}

private func ums(_ words: [CaptionSpokenWord], _ intervals: [ClosedRange<Double>], duration: Double) -> [String] {
    describe(RecordingTidyUp.fillerSuggestions(
        words: words,
        voice: CaptionVoiceActivity(intervals: intervals, duration: duration),
        audioStart: 0,
        duration: duration
    ))
}

func testTidyUpFillers() throws {
    let found = suggestions()
    try expect(
        describe(found) == ["3.25-6.65 um uh"],
        "Ums between pauses go together, and one in a phrase is not offered: \(describe(found))"
    )
    try expect(describe(suggestions(audioStart: 0.5)) == ["3.75-7.15 um uh"], "Times count from the sound's start")
    try expect(suggestions(scriptKeys: ["um", "uh"]).isEmpty, "A filler in the script is meant")

    var untimed = umWords
    for index in untimed.indices { untimed[index].start = nil }
    try expect(
        ums(untimed, umVoice.intervals, duration: 12).isEmpty,
        "Without a time for each word there is nothing to offer"
    )

    let atEnds = ums(
        [word("um", 0.1, 0.3), word("hello", 1.0, 1.5), word("um", 2.5, 2.8)],
        [0.1...0.4, 1.0...1.6, 2.5...2.9],
        duration: 3
    )
    try expect(atEnds == ["0.00-0.70 um", "1.85-3.00 um"], "One that opens or closes the take goes to its end: \(atEnds)")

    let crowded = ums(
        [word("hello", 1.0, 1.5), word("um", 1.7, 1.9), word("there", 2.6, 3.0)],
        [1.0...1.6, 1.7...2.0, 2.6...3.1],
        duration: 4
    )
    try expect(crowded.isEmpty, "Without silence either side it cannot be cut cleanly: \(crowded)")

    let unheard = ums(
        [word("um", 1.0, 1.3), word("um", 5.0, 5.3)],
        [1.0...1.5, 2.5...3.5, 5.0...6.2],
        duration: 9
    )
    try expect(
        unheard == ["0.00-2.15 um"],
        "A long sound with no words is kept, and so is a long one holding only an um: \(unheard)"
    )
}

func testTidyUpList() throws {
    let found = suggestions()
    let offered = RecordingTidyUp.items(removals: [], suggestions: found)
    try expect(offered.count == 1 && offered.allSatisfy { !$0.isOn && $0.removalID == nil }, "Nothing is ticked to begin with")

    let ticked = RecordingTidyUp.setting(offered[0], on: true, in: [])
    try expect(
        describe(ticked) == ["3.25-6.65"] && ticked[0].reason == .filler && ticked[0].isUserAdjusted,
        "Ticking takes it out: \(describe(ticked))"
    )
    let listed = RecordingTidyUp.items(removals: ticked, suggestions: found)
    try expect(listed.count == 1 && listed[0].isOn && listed[0].removalID == ticked[0].id, "And it stays listed")
    let unticked = RecordingTidyUp.setting(listed[0], on: false, in: ticked)
    try expect(unticked.count == 1 && !unticked[0].isEnabled, "Unticking keeps the footage")
    try expect(RecordingTidyUp.setting(offered[0], on: false, in: []).isEmpty, "Nothing to switch off")

    let byHand = [RecordingEditRemoval(startTime: 3.5, endTime: 6)]
    try expect(RecordingTidyUp.items(removals: byHand, suggestions: found).isEmpty, "Already cut out, so not offered")

    let other = RecordingEditRemoval(
        startTime: 9, endTime: 9.5, reason: RecordingEditRemoval.Reason(rawValue: "later"), isEnabled: false, note: "Said twice"
    )
    let withOther = RecordingTidyUp.items(removals: [other], suggestions: [])
    try expect(withOther.count == 1 && withOther[0].note == "Said twice", "Whatever else proposes a cut is listed too")
    let fluff = RecordingEditRemoval(startTime: 9, endTime: 9.5, reason: .fluffedLine, markID: UUID())
    try expect(RecordingTidyUp.items(removals: [fluff], suggestions: []).isEmpty, "Fluffed lines have their own section")

    // Taking out an um takes the pauses around it with it.
    let silences = RecordingPauses.silences(voice: umVoice, audioStart: 0, duration: 12)
    func trims(_ removals: [RecordingEditRemoval]) -> [String] {
        let all = RecordingTidyUp.trimmingPauses(removals, cuts: [wholeTake(12)], silences: silences, settings: RecordingTrimSettings())
        return describe(all.filter { $0.reason == .pause })
    }
    try expect(trims([]) == ["0.00-0.65", "5.65-6.65", "10.50-12.00"], "Before: \(trims([]))")
    try expect(trims(ticked) == ["0.00-0.65", "10.50-12.00"], "After: \(trims(ticked))")
}

func testTidyUpEdit() throws {
    var operations = RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [wholeTake(15)]),
        wholeTake: wholeTake(15),
        hasCamera: false,
        grid: RecordingEditFrameGrid(frameRate: 30, duration: 15)
    )
    try operations.replaceRemovals(trimmed([]))
    try expect(operations.decision.removals.count == 3, "The trims are part of the edit")
    do {
        try operations.replaceRemovals([RecordingEditRemoval(startTime: 0, endTime: 15)])
        try expect(false, "Taking out everything is refused")
    } catch let refusal as RecordingEditRefusal {
        try expect(refusal == .nothingWouldBeLeft, "Refused for that reason")
    }
    try expect(operations.removals.count == 3, "And nothing changed")

    var settings = RecordingTrimSettings()
    try expect(!settings.trimsPauses, "Off until asked for")
    settings.trimsPauses = true
    settings.longerThan = 1.5
    let data = try JSONEncoder().encode(settings)
    let read = try JSONDecoder().decode(RecordingTrimSettings.self, from: data)
    try expect(read == settings, "Remembered as chosen")
}
