import Foundation

private func card(_ report: CoachingReport, _ thresholds: CoachingThresholds = CoachingThresholds()) -> CoachingCardContent {
    CoachingCard.make(report: report, thresholds: thresholds)
}

private func finding(_ id: String, in content: CoachingCardContent) -> CoachingFinding? {
    content.findings.first { $0.id == id }
}

func testCoachingKeptFootage() throws {
    let kept = CoachingKept([5...8, 0...3, 2...4, 9...9, 10...12])
    try expect(kept.ranges == [0...4, 5...8, 10...12], "Overlapping stretches join, empty ones go: \(kept.ranges)")
    try expect(coachingNear(kept.length, 9), "Nine seconds are judged")
    try expect(coachingNear(kept.keptTime(4.5), 4), "A moment between stretches is the time judged before it")
    try expect(coachingNear(kept.keptTime(6), 5), "Time inside a stretch counts from its start")
    try expect(coachingNear(kept.keptTime(20), 9), "After the last stretch is all of it")
    try expect(kept.index(containing: 4.5) == nil && kept.index(containing: 11) == 2, "Which stretch holds a time")
}

func testCoachingPaceOfARun() throws {
    // 12 sentences of 10 words at 0.3 s a word, 0.4 s between: 40.4 s for 120 words.
    let run = coachingRun(sentences: 12)
    let report = CoachingAnalyser.report(for: run.input())
    try expect(report.wordCount == 120, "Every word is counted: \(report.wordCount)")
    try expect(coachingNear(report.spokenSeconds, 40.4), "First word to last: \(report.spokenSeconds)")
    try expect(coachingNear(report.wordsPerMinute ?? 0, 120 * 60 / 40.4, within: 0.01), "Overall pace")
    try expect(report.sentences.count == 12, "Sentences come from the full stops: \(report.sentences.count)")
    try expect(report.sentencesAreGuessed && !report.hasScript, "With no script they are a guess")
    try expect(coachingNear(report.sentences[0].wordsPerMinute ?? 0, 200, within: 0.01), "A sentence at 0.3 s a word is 200 a minute")

    let steady = finding("pace", in: card(report))
    try expect(steady?.said == "A steady 178 words a minute." && steady?.status == .fine, "Inside the calm band: \(steady?.said ?? "")")

    // The same words, faster.
    let quick = CoachingAnalyser.report(for: coachingRun(sentences: 10, perWord: 0.2, pause: 0.3).input())
    let fast = finding("pace", in: card(quick))
    try expect(fast?.status == .tryThis && fast?.said.contains("264 words a minute, fast.") == true, "Fast: \(fast?.said ?? "")")
    try expect(fast?.next?.isEmpty == false, "A fast run has one thing to try")

    // Slow because of the stops, not the speaking: 105 over the run, 200 speaking.
    let stopped = CoachingAnalyser.report(for: coachingRun(sentences: 10, pause: 3).input())
    let slow = finding("pace", in: card(stopped))
    try expect(slow?.status == .tryThis && slow?.said.contains("the stops slowed it") == true, "Slow from stopping: \(slow?.said ?? "")")

    // A pace outside the band but inside the limits is fine, and says so.
    var narrow = CoachingThresholds()
    narrow.paceTargetLow = 150
    narrow.paceTargetHigh = 160
    let outside = finding("pace", in: card(report, narrow))
    try expect(
        outside?.status == .fine && outside?.said.contains("above the calm range of 150 to 160") == true,
        "Above the band but fine: \(outside?.said ?? "")"
    )
}

func testCoachingFastSentencesAreListed() throws {
    var run = coachingRun(sentences: 6)
    run.say("Please read this quickly now.", perWord: 0.2, then: 0.4)
    run.say("Go on then.", perWord: 0.15, then: 0.4)
    run.say(CoachingRun.sentence(9), then: 0.4)
    let report = CoachingAnalyser.report(for: run.input())
    let content = card(report)

    let rushed = finding("rushed", in: content)
    try expect(rushed?.status == .tryThis, "A long sentence well over the pace is listed: \(rushed?.said ?? "")")
    try expect(
        rushed?.said.contains("Please read this quickly now.") == true && rushed?.said.contains("at 300") == true,
        "It names the line and its pace: \(rushed?.said ?? "")"
    )
    let short = content.sentenceRows.first { $0.opening.hasPrefix("Go on") }
    try expect(short?.isJudged == false && short?.isRushed == false, "A 3 word sentence is not judged however fast")

    var loose = CoachingThresholds()
    loose.shortestJudgedSentence = 3
    let looser = finding("rushed", in: card(report, loose))
    try expect(looser?.said.contains("at 400") == true, "With a shorter floor the short one is the fastest: \(looser?.said ?? "")")

    var tight = CoachingThresholds()
    tight.sentenceRushedAt = 400
    try expect(finding("rushed", in: card(report, tight))?.status == .fine, "Nothing beats a higher line")
}

func testCoachingPauses() throws {
    // Six sentences with five gaps: 0.2 (too short to count), 0.3, 0.8, 0.2, 0.6.
    for audioStart in [0.0, 0.5] {
        var run = CoachingRun()
        for (number, pause) in [0.2, 0.3, 0.8, 0.2, 0.6, 0.5].enumerated() {
            run.say(CoachingRun.sentence(number), perWord: 0.35, then: pause)
        }
        let report = CoachingAnalyser.report(for: run.input(audioStart: audioStart))
        let counted = report.pauses.filter { $0.length >= 0.25 }
        try expect(report.soundTellsPauses && report.pauses.count == 5, "Five gaps between six sentences: \(report.pauses.count)")
        try expect(
            counted.count == 3 && coachingNear(counted.reduce(0) { $0 + $1.length }, 1.7),
            "Three count, 1.7 s: \(counted.map(\.length))"
        )
        try expect(counted.allSatisfy(\.atSentenceEnd), "All of them fell at the end of a sentence")
        // The second gap starts where the second sentence's sound ends (7.2 s of audio and 50 ms of padding).
        try expect(
            coachingNear(report.pauses[1].start, 7.25 + audioStart),
            "A pause starts on the clock of the recording: \(report.pauses[1].start)"
        )

        let pauses = finding("pauses", in: card(report))
        try expect(
            pauses?.status == .fine && pauses?.said.contains("3 pauses, 1.7 s in all, 3 of them at the end of a sentence") == true,
            "Pauses: \(pauses?.said ?? "")"
        )

        var strict = CoachingThresholds()
        strict.sentenceEndPauseShare = 0.8
        let few = finding("pauses", in: card(report, strict))
        try expect(
            few?.status == .tryThis && few?.said.hasPrefix("Only 3 of 5 sentence ends had a pause") == true,
            "Too few pauses at ends: \(few?.said ?? "")"
        )

        var shorter = CoachingThresholds()
        shorter.pauseCountsFrom = 0.15
        try expect(finding("pauses", in: card(report, shorter))?.said.contains("5 pauses") == true, "A lower line counts the short ones")
    }
}

func testCoachingStopInsideASentence() throws {
    let script = CaptionText.scriptWords(from: (0..<5).map { CoachingRun.sentence($0, words: 8) }.joined(separator: " "))
    var run = CoachingRun()
    // The second sentence is stopped for 2.3 s in the middle.
    run.say(CoachingRun.sentence(0, words: 8), perWord: 0.35, then: 0.5)
    let words = CoachingRun.sentence(1, words: 8).split(separator: " ")
    run.say(words[0..<4].joined(separator: " "), perWord: 0.35, then: 2.3)
    run.say(words[4...].joined(separator: " "), perWord: 0.35, then: 0.5, startsSentence: false)
    for number in 2..<5 { run.say(CoachingRun.sentence(number, words: 8), perWord: 0.35, then: 0.5) }

    let report = CoachingAnalyser.report(for: run.input(script: script))
    let inside = report.pauses.filter { !$0.atSentenceEnd }
    try expect(report.hasScript && !report.sentencesAreGuessed && report.sentences.count == 5, "Sentences come from the script: \(report.sentences.count)")
    try expect(inside.count == 1 && coachingNear(inside[0].length, 2.3), "One stop inside a sentence: \(inside.map(\.length))")

    let stop = finding("hesitation", in: card(report))
    try expect(
        stop?.status == .tryThis && stop?.said.hasPrefix("A 2.3 s stop in the middle of a sentence") == true,
        "It is named: \(stop?.said ?? "")"
    )
    var patient = CoachingThresholds()
    patient.hesitationFrom = 3
    try expect(finding("hesitation", in: card(report, patient))?.status == .fine, "A longer limit lets it go")
}

func testCoachingLeavesOutEarlierAttempts() throws {
    let sentence = CoachingRun.sentence(0, words: 8)
    var run = CoachingRun()
    for number in 0..<2 { run.say(CoachingRun.sentence(number, words: 8), perWord: 0.35, then: 0.5) }
    // A line started and left, then said again.
    let attempt = run.say(sentence.split(separator: " ").prefix(4).joined(separator: " "), perWord: 0.35, then: 1.0)
    run.say(sentence, perWord: 0.35, then: 0.5)
    for number in 3..<6 { run.say(CoachingRun.sentence(number, words: 8), perWord: 0.35, then: 0.5) }

    let whole = run.input()
    let left = (attempt.lowerBound - 0.1)...(attempt.upperBound + 0.5)
    let kept = [0...left.lowerBound, left.upperBound...whole.duration]
    let said = CoachingEarlierAttempt(start: attempt.lowerBound, end: attempt.upperBound, text: "Thanks for helping us")
    let judged = CoachingAnalyser.report(for: run.input(kept: kept, attempts: [said], wentBack: 1))
    let everything = CoachingAnalyser.report(for: whole)

    try expect(everything.wordCount == judged.wordCount + 4, "The attempt's four words are left out: \(everything.wordCount) and \(judged.wordCount)")
    try expect(judged.earlierAttemptCount == 1 && judged.wentBackCount == 1, "The attempt and the mark are counted")
    try expect(coachingNear(judged.leftOutSeconds, left.upperBound - left.lowerBound), "How much was left out: \(judged.leftOutSeconds)")
    let span = (judged.lastWordTime - judged.firstWordTime) - (left.upperBound - left.lowerBound)
    try expect(coachingNear(judged.spokenSeconds, span), "Time spoken has the left out stretch taken away: \(judged.spokenSeconds) and \(span)")
    try expect(judged.pauses.filter(\.touchesLeftOut).count == 1, "A silence next to the stretch is marked, and only that one")
    let pauses = finding("pauses", in: card(judged))
    try expect(pauses?.said.contains("4 pauses") == true && pauses?.said.contains("4 of them") == true, "The marked one is not counted: \(pauses?.said ?? "")")
    let notes = card(judged).notes
    try expect(notes.contains { $0.hasPrefix("Left out of what was measured: 1 earlier attempt") }, "The card says what it left out: \(notes)")
    try expect(judged.sentences.map(\.wordCount) == [8, 8, 8, 8, 8, 8], "Six whole sentences are left: \(judged.sentences.map(\.wordCount))")
}

func testCoachingFillers() throws {
    var run = CoachingRun()
    for number in 0..<4 {
        run.say("So um we begin the part \(number) today. Thanks for helping, uh, us all.", perWord: 0.4, then: 0.6)
    }
    let report = CoachingAnalyser.report(for: run.input())
    try expect(report.fillers.count == 8, "Eight ums and uhs: \(report.fillers.count)")
    try expect(report.fillers.first?.after == "So", "Where the first was: \(report.fillers.first?.after ?? "")")
    try expect(report.fillers.first.map { $0.time > 0.3 && $0.time < 1.2 } == true, "With its time on the recording's clock")
    try expect(report.wordCount == run.words.count - 8, "They are not counted as words")

    let heavy = finding("fillers", in: card(report))
    try expect(heavy?.status == .tryThis && heavy?.said.hasPrefix("8 ums and uhs in") == true, "Too many: \(heavy?.said ?? "")")
    try expect(heavy?.said.contains("At least this many") == true, "It is a floor, and says so")
    var easy = CoachingThresholds()
    easy.fillersPerMinute = 20
    try expect(finding("fillers", in: card(report, easy))?.status == .fine, "A higher limit lets them be")

    // A filler that the script has is meant.
    let script = CaptionText.scriptWords(from: "So um we begin the part today. Thanks for helping, uh, us all.")
    let scripted = CoachingAnalyser.report(for: run.input(script: script))
    try expect(scripted.fillers.isEmpty, "Words the script has are not ums: \(scripted.fillers.count)")

    var clean = CoachingRun()
    for number in 0..<4 { clean.say(CoachingRun.sentence(number, words: 14), perWord: 0.35, then: 0.5) }
    let none = finding("fillers", in: card(CoachingAnalyser.report(for: clean.input())))
    try expect(none?.status == .fine && none?.said.contains("the least there were") == true, "None heard: \(none?.said ?? "")")
}

func testCoachingLinesAgainstTheScript() throws {
    let sentences = [
        "Thanks for helping us move to the new office.",
        "Your help made the move easy for everyone.",
        "Please keep the old keys until the end of May.",
        "Thanks [NAME] for everything you did this year.",
        "We will see you all at the party in June.",
        "A second page starts here and carries on for a while.",
        "It goes on to say one more thing about the summer."
    ]
    let script = CaptionText.script(from: sentences.joined(separator: " ")).words
    var run = CoachingRun()
    run.say(sentences[0], perWord: 0.4, then: 0.6)
    // Sentence 1 is not said at all; 2 is changed; 3 has a name said in the gap.
    run.say("Please hand back the old keys at the end of the month.", perWord: 0.4, then: 0.6)
    let attempt = run.say("Thanks Priya for", perWord: 0.4, then: 0.8)
    run.say("Thanks Priya for everything you did this year.", perWord: 0.4, then: 0.6)
    run.say(sentences[4], perWord: 0.4, then: 0.6)

    let attempts = [CoachingEarlierAttempt(start: attempt.lowerBound, end: attempt.upperBound, text: "Thanks Priya for")]
    let report = CoachingAnalyser.report(for: run.input(script: script, attempts: attempts))
    try expect(report.lines.count == 7, "Seven sentences in the script: \(report.lines.count)")
    try expect(report.lines[0].share == 1, "A line said as written is all there")
    try expect(report.lines[1].share < 0.2, "A line not said: \(report.lines[1].share)")
    try expect(report.lines[2].share > 0.2 && report.lines[2].share < 0.8, "A line changed: \(report.lines[2].share)")
    try expect(report.lines[2].saidInstead.contains("hand"), "It keeps what was said instead: \(report.lines[2].saidInstead)")
    try expect(report.lines[3].share == 1, "A name said in the gap is not a change: \(report.lines[3].share)")
    try expect(report.lines.map(\.earlierAttempts) == [0, 0, 0, 1, 0, 0, 0], "The attempt is placed at its line: \(report.lines.map(\.earlierAttempts))")
    try expect(report.lines[5].share == 0 && report.lines[6].share == 0, "Lines of the second page were not reached")

    let content = card(report)
    let skipped = finding("skipped", in: content)
    try expect(
        skipped?.status == .tryThis && skipped?.said == "Skipped: \u{2018}Your help made the move easy\u{2026}\u{2019}",
        "Skipped: \(skipped?.said ?? "")"
    )
    try expect(skipped?.said.contains("A second page") == false, "A page that was not reached is not skipped")
    let changed = finding("changed", in: content)
    try expect(
        changed?.said.contains("became") == true && changed?.said.contains("Please keep the old keys") == true,
        "Changed: \(changed?.said ?? "")"
    )
    let twice = finding("readTwice", in: content)
    try expect(
        twice?.status == .fine && twice?.said.contains("Thanks for everything you did this") == true && twice?.said.contains("read twice") == true,
        "Read twice: \(twice?.said ?? "")"
    )

    var forgiving = CoachingThresholds()
    forgiving.changedBelow = 0.5
    try expect(finding("changed", in: card(report, forgiving))?.status == .fine, "A lower line lets a changed line pass")
}

func testCoachingWithoutAScriptOrTheVoice() throws {
    // An imported video: no script, so sentences are guessed and lines are not judged.
    let run = coachingRun(sentences: 8, words: 9)
    let report = CoachingAnalyser.report(for: run.input())
    let content = card(report)
    try expect(report.lines.isEmpty && finding("lines", in: content)?.status == .notJudged, "No lines without a script")
    try expect(content.notes.contains { $0.contains("sentences are a guess") }, "It says the sentences are a guess: \(content.notes)")
    try expect(finding("pauses", in: content)?.status != .notJudged, "Pauses are still judged")

    // A long gap and a capital end a sentence when there is no full stop.
    var plain = CoachingRun()
    plain.say("one two three four five", then: 1.0)
    plain.say("six seven eight", then: 0.1, startsSentence: false)
    plain.say("nine ten", then: 0.1, startsSentence: true)
    let heard = CoachingMeasures.heardWords(plain.words, audioStart: 0, kept: CoachingKept([0...20])).heard
    let guessed = CoachingMeasures.guessedSentences(heard)
    try expect(guessed == [0..<5, 5..<8, 8..<10], "Gaps and capitals end sentences: \(guessed)")

    // No contrast between voice and room: pauses are not judged, not zero.
    var flat = run.input()
    flat.voice = .everything(duration: run.time)
    let noPauses = CoachingAnalyser.report(for: flat)
    try expect(!noPauses.soundTellsPauses && noPauses.pauses.isEmpty, "No pauses without a voice to go by")
    let flatCard = card(noPauses)
    try expect(finding("pauses", in: flatCard)?.status == .notJudged && finding("hesitation", in: flatCard) == nil, "Pauses are not judged")
    try expect(finding("pace", in: flatCard)?.status != .notJudged, "Pace still is")

    // Nothing heard, and a run too short.
    let empty = card(CoachingAnalyser.report(for: CoachingRun().input()))
    try expect(empty.notJudgedReason?.hasPrefix("No words were heard") == true && empty.findings.isEmpty, "Nothing heard: \(empty.notJudgedReason ?? "")")
    var brief = CoachingRun()
    brief.say(CoachingRun.sentence(0, words: 8), perWord: 0.35, then: 0.5)
    brief.say(CoachingRun.sentence(1, words: 8), perWord: 0.35, then: 0)
    let short = card(CoachingAnalyser.report(for: brief.input()))
    try expect(short.notJudgedReason?.contains("too short") == true && short.findings.isEmpty, "Too short: \(short.notJudgedReason ?? "")")
    var lenient = CoachingThresholds()
    lenient.shortestRun = 5
    try expect(card(CoachingAnalyser.report(for: brief.input()), lenient).notJudgedReason == nil, "A shorter minimum judges it")
}

func testCoachingReportKeepsNumbersOnly() throws {
    var run = coachingRun(sentences: 6)
    run.say("Skipped and changed.", then: 0)
    let report = CoachingAnalyser.report(for: run.input(wentBack: 2))
    let data = try JSONEncoder().encode(report)
    let text = String(bytes: data, encoding: .utf8) ?? ""
    try expect(!text.contains("paceTooFast") && !text.contains("hesitationFrom"), "A report holds no thresholds")
    let readBack = try JSONDecoder().decode(CoachingReport.self, from: data)
    try expect(readBack == report, "It reads back as it was kept")

    let bare = try JSONDecoder().decode(CoachingReport.self, from: Data("{}".utf8))
    try expect(bare == CoachingReport(), "Nothing recorded is an empty report")
    let older = #"{"wordCount":40,"spokenSeconds":20,"pauses":[{"length":0.5}],"futureThing":[1,2]}"#
    let loaded = try JSONDecoder().decode(CoachingReport.self, from: Data(older.utf8))
    try expect(loaded.wordCount == 40 && loaded.pauses.count == 1 && loaded.pauses[0].length == 0.5, "Missing keys take defaults, new ones are ignored")
    try expect(loaded.pauses[0].before.isEmpty && loaded.fillers.isEmpty, "A pause with no words is still a pause")
}

func testCoachingCardIsRejudgedWithTheThresholds() throws {
    let report = CoachingAnalyser.report(for: coachingRun(sentences: 8, perWord: 0.2, pause: 0.1).input())
    let first = card(report)
    var other = CoachingThresholds()
    other.paceTooFast = 300
    try expect(
        finding("pace", in: first)?.status == .tryThis && finding("pace", in: card(report, other))?.status == .fine,
        "A looser pace limit changes the pace row"
    )
    try expect(card(report) == first, "The same report and thresholds give the same card")

    let top = first.topThree
    try expect(top.count == 2 && top.allSatisfy { $0.status == .tryThis }, "Two things to try, no more: \(top.map(\.id))")
    try expect(zip(top, top.dropFirst()).allSatisfy { $0.strength >= $1.strength }, "Furthest past the line first: \(top.map(\.strength))")

    var calm = CoachingThresholds()
    calm.paceTooFast = 300
    calm.sentenceEndPauseShare = 0
    let relaxed = card(report, calm)
    try expect(relaxed.topThree.isEmpty && !relaxed.findings.isEmpty, "When all is fine there is nothing to try, and the rows still say so")
    try expect(CoachingCardContent.footer.contains("cannot tell whether you sounded warm"), "The footer says what is not measured")
}

func testCoachingDetectorFloor() throws {
    // The card relies on what the voice detector does to a silence: it reports it
    // about 90 ms shorter than it was, and does not see one under about 0.27 s.
    func reported(gap: Double) -> Double? {
        var seed: UInt64 = 7
        func room(_ seconds: Double) -> [Float] {
            (0..<Int(seconds * 16_000)).map { _ in
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(Int64(seed >> 33) % 2000 - 1000) / 1_000_000
            }
        }
        func voice(_ seconds: Double) -> [Float] {
            (0..<Int(seconds * 16_000)).map { 0.3 * sinf(Float($0) * 2 * .pi * 150 / 16_000) }
        }
        var detector = CaptionVoiceActivityDetector()
        detector.append(room(1) + voice(1) + room(gap) + voice(1) + room(1))
        let intervals = detector.activity().intervals
        return intervals.count == 2 ? intervals[1].lowerBound - intervals[0].upperBound : nil
    }

    try expect(reported(gap: 0.2) == nil, "A 0.2 s gap is bridged and never seen")
    try expect(reported(gap: 0.26) == nil, "So is a 0.26 s one: the shortest pause that can be seen is a little over 0.27 s")
    let long = reported(gap: 0.6)
    try expect(
        long.map { coachingNear($0 + CoachingMeasures.detectorPadding, 0.6, within: 0.015) } == true,
        "A 0.6 s gap is seen, and the padding put back gives it: \(long ?? -1)"
    )
    let medium = reported(gap: 0.3)
    try expect(
        medium.map { coachingNear($0 + CoachingMeasures.detectorPadding, 0.3, within: 0.015) } == true,
        "A 0.3 s gap is seen: \(medium ?? -1)"
    )
}
