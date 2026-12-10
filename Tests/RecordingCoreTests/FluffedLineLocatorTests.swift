import Foundation

private let fluffScript = CaptionText.scriptWords(
    from: "Boil the water first. Then warm the pot and add the leaves. Pour it slowly into every cup."
)

/// A made up take: each phrase is one stretch of sound, 0.3 s a word.
private struct FluffTake {
    var words: [CaptionSpokenWord] = []
    var sounds: [ClosedRange<Double>] = []

    /// - Parameter unheard: Words at the start that make sound but are not recognised.
    mutating func say(_ phrase: String, at start: Double, unheard: Int = 0) {
        let said = phrase.split(separator: " ").map(String.init)
        for (index, text) in said.enumerated().dropFirst(unheard) {
            let from = start + Double(index) * 0.3
            words.append(CaptionSpokenWord(
                text: text,
                key: CaptionText.key(for: text),
                isCJK: false,
                end: from + 0.3,
                start: from
            ))
        }
        sounds.append(start...(start + Double(said.count) * 0.3))
        sounds.sort { $0.lowerBound < $1.lowerBound }
    }

    mutating func noise(at start: Double, lasting length: Double) {
        sounds.append(start...(start + length))
        sounds.sort { $0.lowerBound < $1.lowerBound }
    }

    func proposals(
        _ marks: [RecordingTakeMark],
        script: [CaptionScriptWord] = fluffScript
    ) -> [FluffProposal] {
        FluffedLineLocator.proposals(
            marks: marks,
            words: words,
            voice: CaptionVoiceActivity(intervals: sounds, duration: 60),
            script: script
        )
    }
}

private func fluffMark(
    _ time: Double,
    _ source: RecordingTakeMark.TimeSource = .media,
    sentence: String? = "Then warm the pot and add"
) -> RecordingTakeMark {
    RecordingTakeMark(time: time, timeSource: source, sentence: sentence)
}

/// The sentence said wrongly at 3 s and again at 5.5 s.
private func stumble() -> FluffTake {
    var take = FluffTake()
    take.say("Boil the water first", at: 1)
    take.say("Then warm the pop", at: 3)
    take.say("Then warm the pot and add the leaves", at: 5.5)
    return take
}

private func expectCut(
    _ proposal: FluffProposal?,
    _ start: Double,
    _ end: Double,
    sure: Bool,
    _ message: String
) throws {
    guard let removal = proposal?.removal else {
        throw TestFailure.failed("\(message): no cut, \(proposal?.problem ?? "no proposal")")
    }
    try expect(
        abs(removal.startTime - start) < 0.05 && abs(removal.endTime - end) < 0.05,
        "\(message): got \(removal.startTime) to \(removal.endTime)"
    )
    try expect(
        removal.confidence == (sure ? .high : .low) && removal.isEnabled == sure,
        "\(message): got \(removal.confidence), enabled \(removal.isEnabled)"
    )
}

func testFluffSentenceRestart() throws {
    let mark = fluffMark(4.8)
    let found = stumble().proposals([mark])
    try expectCut(found.first, 2.85, 5.35, sure: true, "From the first attempt to the second")
    try expect(
        found.first?.removal?.reason == .fluffedLine && found.first?.removal?.markID == mark.id
            && found.first?.removal?.isUserAdjusted == false && found.first?.removal?.note == "Then warm the pop",
        "The cut should say what it is, got \(String(describing: found.first?.removal))"
    )

    try expectCut(
        stumble().proposals([fluffMark(4.8, sentence: nil)]).first, 2.85, 5.35, sure: true,
        "Without the prompter's sentence"
    )
}

func testFluffLateAndRoughPresses() throws {
    try expectCut(stumble().proposals([fluffMark(6.4)]).first, 2.85, 5.35, sure: true, "Pressed a second late")
    try expectCut(
        stumble().proposals([fluffMark(6, .wallClock)]).first, 2.85, 5.35, sure: true,
        "A wall clock mark half a second late"
    )

    var clicked = stumble()
    clicked.noise(at: 4.7, lasting: 0.08)
    try expectCut(clicked.proposals([fluffMark(4.75)]).first, 2.85, 5.35, sure: true, "The key press goes too")
}

func testFluffAsides() throws {
    var apart = stumble()
    apart.say("sorry", at: 4.6)
    try expectCut(apart.proposals([fluffMark(4.5)]).first, 2.85, 5.35, sure: true, "An aside on its own goes too")

    var runOn = FluffTake()
    runOn.say("Boil the water first", at: 1)
    runOn.say("Then warm the pop", at: 3)
    runOn.say("sorry Then warm the pot and add the leaves", at: 5)
    try expectCut(
        runOn.proposals([fluffMark(4.5)]).first, 3, 5.25, sure: false,
        "An aside run into the second attempt leaves no pause to cut in"
    )
}

func testFluffTwiceOver() throws {
    var take = FluffTake()
    take.say("Boil the water first", at: 1)
    take.say("Then warm the", at: 3)
    take.say("Then warm the pan", at: 5)
    take.say("Then warm the pot and add the leaves", at: 7.5)
    let found = take.proposals([fluffMark(4.3), fluffMark(6.6)])
    try expect(found.count == 2, "Each mark should have a proposal")
    try expectCut(found.first, 2.85, 4.85, sure: true, "The first attempt")
    try expectCut(found.last, 4.85, 7.35, sure: true, "The second attempt")

    let cuts = RecordingEditDecision(
        cuts: [RecordingEditCut(
            startTime: 0, endTime: 12, layoutMode: .screenFullScreen,
            cameraFrame: .defaultCameraFrame, cameraShape: .circle
        )],
        removals: found.compactMap(\.removal)
    ).keptPieces()
    try expect(
        cuts.count == 2 && abs(cuts[0].endTime - 2.85) < 0.05 && abs(cuts[1].startTime - 7.35) < 0.05,
        "The two cuts should join into one, got \(cuts.map { ($0.startTime, $0.endTime) })"
    )

    // Two goes with one press: both are cut.
    var once = FluffTake()
    once.say("Boil the water first", at: 1)
    once.say("Then warm the", at: 3)
    once.say("Then warm the pan", at: 5)
    once.say("Then warm the pot and add the leaves", at: 7.5)
    try expectCut(once.proposals([fluffMark(6.6)]).first, 2.85, 7.35, sure: true, "Both goes before one press")
}

func testFluffClauseRestart() throws {
    var take = FluffTake()
    take.say("Boil the water first", at: 1)
    take.say("Then warm the pot and add the and add the leaves", at: 3)
    try expectCut(
        take.proposals([fluffMark(5.1)]).first, 4.15, 5.05, sure: false,
        "A restart in mid sentence is cut at the repeated word"
    )
}

func testFluffFirstWordUnheard() throws {
    var take = FluffTake()
    take.say("Boil the water first", at: 1)
    take.say("Then warm the pop", at: 3)
    take.say("Then warm the pot and add the leaves", at: 5.5, unheard: 1)
    try expectCut(
        take.proposals([fluffMark(4.8)]).first, 2.85, 5.35, sure: true,
        "The sentence the prompter went to says where the line starts"
    )
}

/// A script that repeats itself must not cost the earlier, good sentence.
func testFluffRepeatedPhrasing() throws {
    let script = CaptionText.scriptWords(from: "We will build it well. We will test it well. We will ship it.")
    var take = FluffTake()
    take.say("We will build it well", at: 1)
    take.say("We will tess", at: 3.5)
    take.say("We will test it well", at: 6)
    try expectCut(
        take.proposals([fluffMark(5, sentence: "We will test it well.")], script: script).first,
        3.35, 5.85, sure: true,
        "Only the attempt goes"
    )
}

func testFluffWithoutScript() throws {
    try expectCut(
        stumble().proposals([fluffMark(4.8, sentence: nil)], script: []).first, 2.85, 5.35, sure: false,
        "With no script the cut is offered switched off"
    )
}

func testFluffNothingToCut() throws {
    var take = FluffTake()
    take.say("Boil the water first", at: 1)
    take.say("Then warm the pop", at: 3)
    take.say("Pour it slowly into every cup", at: 5.5)
    let found = take.proposals([fluffMark(4.8)])
    try expect(
        found.count == 1 && found[0].removal == nil && found[0].problem != nil,
        "Nothing said again is a mark with no cut, got \(found)"
    )

    let twice = stumble().proposals([fluffMark(4.8), fluffMark(5.2)])
    try expect(
        twice.count == 2 && twice[1].removal == nil && twice[1].problem != nil,
        "A second mark inside the first cut adds nothing, got \(twice)"
    )

    try expect(FluffedLineLocator.proposals(
        marks: [fluffMark(4)], words: [], voice: .everything(duration: 10), script: fluffScript
    ).first?.removal == nil, "No words, no cut")
}

func testFluffProposalsInTheEdit() throws {
    let whole = RecordingEditCut(
        startTime: 0, endTime: 12, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )
    var edit = RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [whole]),
        wholeTake: whole,
        hasCamera: false,
        grid: RecordingEditFrameGrid(frameRate: 30, duration: 12)
    )
    let mark = fluffMark(4.8)
    let proposals = stumble().proposals([mark]).compactMap(\.removal)

    edit.propose(proposals)
    try expect(edit.removals.count == 1 && edit.timeMap.pieces.count == 2, "The proposed cut is made")

    try edit.setRemoval(edit.removals[0].id, enabled: false)
    edit.propose(stumble().proposals([mark]).compactMap(\.removal))
    try expect(
        edit.removals.count == 1 && !edit.removals[0].isEnabled && edit.removals[0].isUserAdjusted,
        "A cut switched off stays off and is not offered twice, got \(edit.removals)"
    )
    try expect(edit.timeMap.pieces.count == 1, "Switched off keeps the footage")

    var everything = RecordingEditRemoval(startTime: 0, endTime: 12, reason: .fluffedLine, markID: UUID())
    everything.isUserAdjusted = false
    edit.propose([everything])
    try expect(
        edit.removals.contains { $0.markID == everything.markID && !$0.isEnabled },
        "A proposal that would leave nothing starts switched off"
    )
    do {
        try edit.setRemoval(everything.id, enabled: true)
        throw TestFailure.failed("Switching it on should be refused")
    } catch let refusal as RecordingEditRefusal {
        try expect(refusal == .nothingWouldBeLeft, "got \(refusal)")
    }
}
