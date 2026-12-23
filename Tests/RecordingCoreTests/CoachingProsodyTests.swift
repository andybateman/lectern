import Foundation

// The voice rows of the coaching card: how much the pitch moved, how sentences
// ended, how even the volume was, trailing off and drift. The tracks here are
// made up frame by frame, so the answers are known; the tracker itself is
// tried on synthetic sound in PitchTrackerTests. Every sentence is invented.

private func card(_ report: CoachingReport, _ thresholds: CoachingThresholds = CoachingThresholds()) -> CoachingCardContent {
    CoachingCard.make(report: report, thresholds: thresholds)
}

private func finding(_ id: String, in content: CoachingCardContent) -> CoachingFinding? {
    content.findings.first { $0.id == id }
}

/// A made-up sentence of `count` words, spread over `span`.
private func madeUpSentence(_ words: Int, from start: Double, to end: Double, question: Bool = false) -> [CoachingHeardWord] {
    let step = (end - start) / Double(words)
    return (0..<words).map { index in
        let last = index == words - 1
        let text = last ? (question ? "move?" : "move.") : "word\(index)"
        return CoachingHeardWord(
            text: text,
            key: "w\(index)",
            start: start + Double(index) * step,
            end: start + Double(index + 1) * step,
            startsSentence: index == 0
        )
    }
}

private struct MadeUpSpan {
    var from: Double
    var to: Double
    var question: Bool
}

private struct MadeUpSpeech {
    var words: [CoachingHeardWord]
    var sentences: [CoachingProsodyMeasures.Sentence]
    var voice: CaptionVoiceActivity
}

/// Several sentences with a half second between them, as words and as places among them.
private func madeUpSpeech(
    _ spans: [MadeUpSpan],
    words each: Int = 6
) -> MadeUpSpeech {
    var words: [CoachingHeardWord] = []
    var sentences: [CoachingProsodyMeasures.Sentence] = []
    var intervals: [ClosedRange<Double>] = []
    for span in spans {
        let said = madeUpSentence(each, from: span.from, to: span.to, question: span.question)
        sentences.append(CoachingProsodyMeasures.Sentence(
            words: words.count..<(words.count + said.count),
            start: span.from,
            opening: "Sentence at \(Int(span.from))"
        ))
        words += said
        // The detector pads a sound by 30 ms before and 40 ms after.
        intervals.append((span.from - 0.03)...(span.to + 0.04))
    }
    return MadeUpSpeech(words: words, sentences: sentences, voice: CaptionVoiceActivity(intervals: intervals, duration: (spans.last?.to ?? 0) + 1))
}

private func measure(
    _ tracks: ProsodyTracks,
    _ speech: MadeUpSpeech,
    kept: [ClosedRange<Double>]? = nil
) -> CoachingProsody {
    let judged = CoachingKept(kept ?? [0...Double(tracks.frameCount) / 100])
    return CoachingProsodyMeasures.measure(
        tracks: tracks,
        words: speech.words,
        sentences: speech.sentences,
        voice: speech.voice,
        kept: judged
    )
}

/// Twelve sentences of 1.5 s with 0.5 s between them: 24 s.
private let evenSpans = (0..<12).map { MadeUpSpan(from: Double($0) * 2, to: Double($0) * 2 + 1.5, question: false) }

func testCoachingPitchSpread() throws {
    let speech = madeUpSpeech(evenSpans)
    // The pitch is only there while the voice is.
    func spoken(_ time: Double) -> Bool { time.truncatingRemainder(dividingBy: 2) < 1.5 }

    let flat = madeUpTracks(seconds: 24, pitch: { spoken($0) ? 0.3 * sin($0 * 3) : nil }, level: { _ in -30 })
    let flatResult = measure(flat, speech)
    try expect(coachingNear(flatResult.voicedSeconds, 18, within: 0.1), "The voiced time is counted: \(flatResult.voicedSeconds)")
    try expect((flatResult.pitchSpread ?? 9) < 0.5, "A little wobble is flat: \(String(describing: flatResult.pitchSpread))")
    let flatCard = finding("pitch", in: card(report(with: flatResult)))
    try expect(flatCard?.status == .tryThis && flatCard?.said.hasPrefix("Your voice stayed on nearly one note") == true, "Said so: \(flatCard?.said ?? "")")

    let lively = madeUpTracks(seconds: 24, pitch: { spoken($0) ? 5 * sin($0 * 1.3) : nil }, level: { _ in -30 })
    let livelyResult = measure(lively, speech)
    try expect((livelyResult.pitchSpread ?? 0) > 3, "A slow swing of five semitones is not flat: \(String(describing: livelyResult.pitchSpread))")
    let livelyCard = finding("pitch", in: card(report(with: livelyResult)))
    try expect(livelyCard?.status == .fine && livelyCard?.said.hasPrefix("Your voice moved well") == true, "And is lively: \(livelyCard?.said ?? "")")

    let between = madeUpTracks(seconds: 24, pitch: { spoken($0) ? 3.2 * sin($0 * 1.3) : nil }, level: { _ in -30 })
    let betweenCard = finding("pitch", in: card(report(with: measure(between, speech))))
    try expect(betweenCard?.status == .fine && betweenCard?.said.contains("a little") == true, "In between is fine and says so: \(betweenCard?.said ?? "")")

    // One glitch in the track does not make a flat voice lively: the trimmed figure leaves it out.
    let glitched = madeUpTracks(seconds: 24, pitch: { time in
        guard spoken(time) else { return nil }
        return abs(time - 5.0) < 0.03 ? 30 : 0.3 * sin(time * 3)
    }, level: { _ in -30 })
    let glitchedResult = measure(glitched, speech)
    let plain = CoachingProsodyMeasures.deviation(glitched.pitch.filter { $0 != ProsodyTracks.unvoiced }.map { Double($0) / 10 })
    try expect(plain > 0.8 && (glitchedResult.pitchSpread ?? 9) < 0.5, "The plain figure is \(plain), the trimmed one \(String(describing: glitchedResult.pitchSpread))")

    // Too little voice to judge.
    let brief = madeUpTracks(seconds: 24, pitch: { $0 < 3 && spoken($0) ? sin($0 * 5) : nil }, level: { _ in -30 })
    let briefCard = finding("pitch", in: card(report(with: measure(brief, speech))))
    try expect(briefCard?.status == .notJudged && briefCard?.said.contains("Not enough sound") == true, "Under five seconds is not judged: \(briefCard?.said ?? "")")
    var patient = CoachingThresholds()
    patient.shortestPitchSample = 2
    try expect(finding("pitch", in: card(report(with: measure(brief, speech)), patient))?.status != .notJudged, "A lower minimum judges it")

    // Only the judged footage counts.
    let leftOut = measure(lively, speech, kept: [0...12])
    try expect(coachingNear(leftOut.voicedSeconds, 9, within: 0.1), "Half the run left out, half the voiced time: \(leftOut.voicedSeconds)")
}

/// A report with these voice measures, long enough to be judged, with nothing else of note.
private func report(with prosody: CoachingProsody?, problem: String? = nil) -> CoachingReport {
    var made = CoachingAnalyser.report(for: coachingRun(sentences: 12).input())
    made.prosody = prosody
    made.prosodyProblem = problem
    return made
}

func testCoachingSentenceEndings() throws {
    // Six sentences of 1.5 s. The last 0.4 s of each does what its row says.
    enum End { case fall, level, rise, creak }
    let ends: [(End, Bool)] = [(.fall, false), (.fall, false), (.level, false), (.rise, false), (.rise, true), (.creak, false)]
    let spans = ends.indices.map { MadeUpSpan(from: Double($0) * 2, to: Double($0) * 2 + 1.5, question: ends[$0].1) }
    let speech = madeUpSpeech(spans)
    let tracks = madeUpTracks(seconds: 12, pitch: { time in
        let number = min(ends.count - 1, Int(time / 2))
        let into = time - Double(number) * 2
        guard into < 1.5 else { return nil }
        let tail = max(0, into - 1.1) / 0.4
        switch ends[number].0 {
        case .fall: return 2 - 6 * tail
        case .level: return 1
        case .rise: return 0 + 5 * tail
        case .creak: return into > 1.2 ? nil : 1
        }
    }, level: { _ in -30 })

    let result = measure(tracks, speech)
    try expect(result.endings.count == 6, "Every sentence is looked at: \(result.endings.count)")
    let changes = result.endings.map { $0.change }
    try expect((changes[0] ?? 0) < -4 && (changes[1] ?? 0) < -4, "Falls fall: \(changes)")
    try expect(abs(changes[2] ?? 9) < 0.5, "Level is level: \(changes)")
    try expect((changes[3] ?? 0) > 3, "A rise rises: \(changes)")
    try expect(result.endings[4].isQuestion && !result.endings[3].isQuestion, "A question is marked")
    try expect(changes[5] == nil, "A creaky ending is not clear: \(changes)")

    let said = finding("endings", in: card(report(with: result)))
    try expect(said?.status == .fine, "One rise in four statements is not a pattern: \(said?.said ?? "")")
    try expect(said?.said.contains("2 fell") == true && said?.said.contains("1 level") == true && said?.said.contains("1 rose") == true, "The counts: \(said?.said ?? "")")
    try expect(said?.said.contains("1 was not clear") == true && said?.said.contains("1 question") == true, "Not clear and questions are counted apart: \(said?.said ?? "")")

    // Rises are flagged when there are enough of them and they are enough of the whole.
    var rising = result
    rising.endings = (0..<6).map { CoachingEnding(start: Double($0), opening: "Sentence \($0)", isQuestion: false, change: $0 < 3 ? 4 : -3) }
    let flagged = finding("endings", in: card(report(with: rising)))
    try expect(flagged?.status == .tryThis && flagged?.said.hasPrefix("3 of 6 statements ended going up") == true, "Said so: \(flagged?.said ?? "")")
    try expect(flagged?.next == "End the key line on a downward note.", "With one thing to try: \(flagged?.next ?? "")")
    var tolerant = CoachingThresholds()
    tolerant.risingEndingsShare = 0.6
    try expect(finding("endings", in: card(report(with: rising), tolerant))?.status == .fine, "A higher share of them lets it go")
    var lenient = CoachingThresholds()
    lenient.endingLevelBand = 4
    try expect(finding("endings", in: card(report(with: rising), lenient))?.status == .fine, "A wider band makes these level")

    // Too few clear endings to say anything.
    var few = result
    few.endings = Array(result.endings.prefix(2))
    try expect(finding("endings", in: card(report(with: few)))?.status == .notJudged, "Two statements are too few")
}

func testCoachingLoudness() throws {
    let speech = madeUpSpeech(evenSpans)
    func spoken(_ time: Double) -> Bool { time.truncatingRemainder(dividingBy: 2) < 1.5 }
    // Quiet room between sentences, so only the sounding frames are the voice.
    func level(_ time: Double, steady: Bool, tail: Double = 0, lift: Double = 0, fade: Double = 0) -> Double {
        guard spoken(time) else { return -70 }
        var value = steady ? -30.0 : (Int(time / 0.25) % 2 == 0 ? -34 : -26)
        // The last 0.35 s of each sentence is quieter by `tail`.
        if time.truncatingRemainder(dividingBy: 2) > 1.15 { value -= tail }
        // Louder at the start of the run and quieter by `fade` at the end.
        value -= fade * time / 24
        return value + lift
    }

    let even = madeUpTracks(seconds: 24, pitch: { _ in nil }, level: { level($0, steady: true) })
    let evenResult = measure(even, speech)
    try expect((evenResult.loudnessSpread ?? 9) < 0.1, "Constant volume has no spread: \(String(describing: evenResult.loudnessSpread))")
    let evenCard = finding("loudness", in: card(report(with: evenResult)))
    try expect(evenCard?.status == .tryThis && evenCard?.said == "Your volume was very even.", "Said so: \(evenCard?.said ?? "")")

    let stepped = madeUpTracks(seconds: 24, pitch: { _ in nil }, level: { level($0, steady: false) })
    let steppedResult = measure(stepped, speech)
    try expect(abs((steppedResult.loudnessSpread ?? 0) - 4) < 0.6, "Steps of eight decibels have a spread near four: \(String(describing: steppedResult.loudnessSpread))")
    try expect(finding("loudness", in: card(report(with: steppedResult)))?.status == .fine, "That moves with the meaning")

    // Absolute gain is the microphone: ten decibels more changes nothing.
    let louder = madeUpTracks(seconds: 24, pitch: { _ in nil }, level: { level($0, steady: false, lift: 10) })
    let louderResult = measure(louder, speech)
    try expect(coachingNear(louderResult.loudnessSpread ?? -1, steppedResult.loudnessSpread ?? -2, within: 0.001), "The same spread at another gain")
    try expect(
        card(report(with: louderResult)).findings.map { $0.status } == card(report(with: steppedResult)).findings.map { $0.status },
        "The same findings at another gain"
    )

    // Trailing off: the last word of each sentence ten decibels down.
    let trailing = madeUpTracks(seconds: 24, pitch: { _ in nil }, level: { level($0, steady: true, tail: 10) })
    let trailingResult = measure(trailing, speech)
    try expect(trailingResult.trailing.count == 12 && trailingResult.trailingJudged == 12, "Every sentence is compared: \(trailingResult.trailing.count)")
    try expect(trailingResult.trailing.allSatisfy { abs($0.drop - 10) < 1.5 }, "By about ten decibels: \(trailingResult.trailing.map(\.drop))")
    let trailingCard = finding("trailing", in: card(report(with: trailingResult)))
    try expect(
        trailingCard?.status == .tryThis && trailingCard?.said == "12 of 12 sentences got quieter at the last word.",
        "Said so: \(trailingCard?.said ?? "")"
    )
    let held = measure(even, speech)
    try expect(held.trailing.allSatisfy { abs($0.drop) < 0.5 }, "A steady sentence has no drop")
    try expect(finding("trailing", in: card(report(with: held)))?.status == .fine, "And is fine")

    // Drift: the whole run gets quieter, by six decibels from start to end.
    let fading = madeUpTracks(seconds: 24, pitch: { _ in nil }, level: { level($0, steady: true, fade: 9) })
    let fadingResult = measure(fading, speech)
    try expect(abs((fadingResult.drift ?? 0) - 6) < 1, "The last third is about six decibels down: \(String(describing: fadingResult.drift))")
    let fadingCard = finding("drift", in: card(report(with: fadingResult)))
    try expect(fadingCard?.status == .tryThis && fadingCard?.said.hasPrefix("You got quieter as you went: about 6 dB") == true, "Said so: \(fadingCard?.said ?? "")")
    try expect(finding("drift", in: card(report(with: held)))?.status == .fine, "A steady run has none")

    // Too little sound.
    let tiny = madeUpTracks(seconds: 24, pitch: { _ in nil }, level: { level($0, steady: true) })
    let few = measure(tiny, madeUpSpeech([MadeUpSpan(from: 0, to: 1.5, question: false), MadeUpSpan(from: 2, to: 3.5, question: false)]))
    try expect(finding("loudness", in: card(report(with: few)))?.status == .notJudged, "Three seconds of sound are not enough")
}

func testCoachingVoiceRowsAndWhenTheyAppear() throws {
    // No tracks asked for, nothing about them in the report: the card is the one of build 0.37.
    let before = card(report(with: nil))
    try expect(!before.findings.contains { $0.group == .voice }, "No voice rows without tracks")
    try expect(before.findings.first?.id == "pace" && before.findings.contains { $0.id == "fillers" }, "The older rows are there")

    // Tracks that could not be made: every voice row says why, and nothing hangs.
    let failed = card(report(with: nil, problem: "The sound could not be read."))
    let rows = failed.findings.filter { $0.group == .voice }
    try expect(rows.count == 1 && rows[0].status == .notJudged && rows[0].said.contains("could not be read"), "One row with the reason: \(rows.map(\.said))")
    try expect(failed.findings.contains { $0.id == "pace" }, "The other rows are still there")

    // With the measures, the rows are in a group of their own, between pauses and words.
    var measured = CoachingProsody()
    measured.voicedSeconds = 20
    measured.soundingSeconds = 20
    measured.pitchSpread = 2.5
    measured.loudnessSpread = 4
    let groups = card(report(with: measured)).findings.map(\.group)
    let order = CoachingFinding.Group.allCases
    try expect(order.firstIndex(of: .voice) == order.firstIndex(of: .pauses).map { $0 + 1 }, "Voice comes after Pauses: \(order)")
    try expect(groups.contains(.voice), "The rows are there")

    // The footer says what the card measures.
    try expect(CoachingCardContent.footer.contains("pitch") && CoachingCardContent.footer.contains("loudness"), "Footer: \(CoachingCardContent.footer)")
}

func testCoachingVoiceThresholds() throws {
    let defaults = CoachingThresholds()
    try expect(defaults.pitchFlatBelow == 2 && defaults.pitchLivelyFrom == 3 && defaults.endingLevelBand == 1, "Pitch lines")
    try expect(defaults.risingEndingsCount == 2 && defaults.risingEndingsShare == 0.4 && defaults.shortestPitchSample == 5, "Ending and sample lines")
    try expect(defaults.loudnessSteadyBelow == 2.5 && defaults.trailOffDrop == 6, "Loudness lines")
    try expect(defaults.trailOffShare == 0.4 && defaults.loudnessDrift == 4, "Trailing off lines")
    try expect(defaults.clamped() == defaults, "The defaults are in range and in order")

    var wild = CoachingThresholds()
    wild.pitchFlatBelow = 9
    wild.pitchLivelyFrom = 1
    wild.endingLevelBand = -1
    wild.risingEndingsCount = 0
    wild.risingEndingsShare = 4
    wild.shortestPitchSample = .nan
    wild.loudnessSteadyBelow = 99
    wild.trailOffDrop = 0
    wild.trailOffShare = 0
    wild.loudnessDrift = 50
    let fixed = wild.clamped()
    try expect(fixed.pitchLivelyFrom >= fixed.pitchFlatBelow, "Lively is never below flat: \(fixed.pitchFlatBelow), \(fixed.pitchLivelyFrom)")
    try expect(CoachingThresholds.endingLevelBandRange.contains(fixed.endingLevelBand), "A band is pulled in")
    try expect(fixed.risingEndingsCount == CoachingThresholds.risingEndingsCountRange.lowerBound, "A count is pulled up")
    try expect(fixed.risingEndingsShare == 1, "A share is pulled down")
    try expect(fixed.shortestPitchSample == defaults.shortestPitchSample, "Not a number takes the default")
    try expect(fixed.loudnessSteadyBelow == CoachingThresholds.loudnessSteadyRange.upperBound, "A spread is pulled down")
    try expect(fixed.clamped() == fixed, "Clamping twice changes nothing")

    // A file kept by build 0.37 or by 0.38's first part has none of these.
    let old = try JSONDecoder().decode(CoachingThresholds.self, from: Data(#"{"paceTooFast":240,"namePauseBefore":0.5}"#.utf8))
    try expect(old.paceTooFast == 240 && old.namePauseBefore == 0.5 && old.pitchFlatBelow == 2 && old.trailOffDrop == 6, "New keys take their defaults")
    var changed = CoachingThresholds()
    changed.trailOffDrop = 8
    changed.risingEndingsCount = 3
    let again = try JSONDecoder().decode(CoachingThresholds.self, from: JSONEncoder().encode(changed))
    try expect(again == changed, "A changed one reads back")

    // A card is re-judged with them.
    var run = CoachingProsody()
    run.voicedSeconds = 30
    run.pitchSpread = 2.5
    let made = report(with: run)
    try expect(finding("pitch", in: card(made))?.said.contains("a little") == true, "2.5 is between flat and lively")
    var flatter = CoachingThresholds()
    flatter.pitchFlatBelow = 3
    flatter.pitchLivelyFrom = 4
    try expect(finding("pitch", in: card(made, flatter))?.said.hasPrefix("Your voice stayed on nearly one note") == true, "Under a higher line it is flat")
}

func testCoachingReportKeepsVoiceNumbersOnly() throws {
    var prosody = CoachingProsody()
    prosody.voicedSeconds = 12.5
    prosody.pitchSpread = 2.1
    prosody.endings = [CoachingEnding(start: 3, opening: "Thanks for helping us", isQuestion: false, change: -2.5)]
    prosody.trailing = [CoachingTrailing(start: 3, opening: "Thanks for helping us", drop: 4.5)]
    prosody.drift = 1.5
    var made = report(with: prosody, problem: nil)
    made.prosodyProblem = "Not yet"
    let data = try JSONEncoder().encode(made)
    let readBack = try JSONDecoder().decode(CoachingReport.self, from: data)
    try expect(readBack == made, "It reads back as it was")

    // A report from before any of it, and one that a later build wrote with other keys.
    let old = try JSONDecoder().decode(CoachingReport.self, from: Data(#"{"version":1,"wordCount":4}"#.utf8))
    try expect(old.prosody == nil && old.prosodyProblem == nil, "Missing keys read as no voice rows")
    let odd = try JSONDecoder().decode(CoachingProsody.self, from: Data(#"{"pitchSpread":"high","drift":2,"later":true,"endings":[{"change":1}]}"#.utf8))
    try expect(odd.pitchSpread == nil && odd.drift == 2 && odd.endings.count == 1 && odd.endings[0].change == 1, "A key of another kind is read as missing")
}
