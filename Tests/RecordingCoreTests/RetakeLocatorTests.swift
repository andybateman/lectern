//
//  RetakeLocatorTests.swift
//  Lectern
//
//  Retakes found from made-up word times: a line read twice, three times, a
//  partial restart, a line read once, and the cases that must be left alone.
//

import Foundation

private let retakeScript = CaptionText.scriptWords(
    from: "Boil the water first. Then warm the pot and add the leaves. Pour it slowly into every cup. Serve it while it is hot."
)

private let boil = "Boil the water first"
private let warm = "Then warm the pot and add the leaves"
private let pour = "Pour it slowly into every cup"
private let serve = "Serve it while it is hot"

/// A made up take: each phrase is one stretch of sound, 0.3 s a word.
private struct RetakeTake {
    var words: [CaptionSpokenWord] = []
    var sounds: [ClosedRange<Double>] = []
    var marks: [Double] = []

    mutating func say(_ phrase: String, at start: Double) {
        let said = phrase.split(separator: " ").map(String.init)
        for (index, text) in said.enumerated() {
            let from = start + Double(index) * 0.3
            words.append(CaptionSpokenWord(text: text, key: CaptionText.key(for: text), isCJK: false, end: from + 0.3, start: from))
        }
        sounds.append(start...(start + Double(said.count) * 0.3))
        sounds.sort { $0.lowerBound < $1.lowerBound }
    }

    /// Words said straight on, in the same stretch of sound as the last phrase.
    mutating func continueOn(_ phrase: String) {
        guard let last = words.last, let sound = sounds.popLast() else { return }
        say(phrase, at: last.end)
        if let added = sounds.popLast() {
            sounds.append(sound.lowerBound...added.upperBound)
        }
    }

    func proposals(
        script: [CaptionScriptWord] = retakeScript,
        existing: [RecordingEditRemoval] = []
    ) -> [RecordingEditRemoval] {
        RetakeLocator.proposals(
            words: words,
            voice: CaptionVoiceActivity(intervals: sounds, duration: 60),
            script: script,
            markTimes: marks,
            existing: existing
        )
    }
}

private func expectRetake(
    _ removals: [RecordingEditRemoval],
    _ start: Double,
    _ end: Double,
    sure: Bool,
    _ message: String
) throws {
    guard removals.count == 1, let removal = removals.first else {
        throw TestFailure.failed("\(message): expected one removal, got \(removals.map { ($0.startTime, $0.endTime) })")
    }
    try expect(
        abs(removal.startTime - start) < 0.2 && abs(removal.endTime - end) < 0.2,
        "\(message): got \(removal.startTime) to \(removal.endTime)"
    )
    try expect(
        removal.reason == .retake && removal.confidence == (sure ? .high : .low) && removal.isEnabled == sure && !removal.isUserAdjusted,
        "\(message): got \(removal.confidence), enabled \(removal.isEnabled)"
    )
}

func testRetakeLineReadTwice() throws {
    var take = RetakeTake()
    take.say(boil, at: 1)
    take.say(warm, at: 3)
    take.say(warm, at: 7)
    take.say(pour, at: 10)
    let removals = take.proposals()
    try expectRetake(removals, 3, 7, sure: true, "The first reading goes")
    try expect(removals[0].note == warm, "The note says what goes: \(removals[0].note ?? "")")
}

func testRetakeLineReadThreeTimes() throws {
    var take = RetakeTake()
    take.say(boil, at: 1)
    take.say(warm, at: 3)
    take.say(warm, at: 6)
    take.say(warm, at: 9)
    take.say(pour, at: 12)
    try expectRetake(take.proposals(), 3, 9, sure: true, "Two readings go as one cut")
}

func testRetakePartialRestart() throws {
    for start in ["Then warm the", "Then warm"] {
        var take = RetakeTake()
        take.say(boil, at: 1)
        take.say(start, at: 3)
        take.say(warm, at: 5)
        take.say(pour, at: 8)
        try expectRetake(take.proposals(), 3, 5, sure: true, "A restart after \(start.split(separator: " ").count) words")
    }

    // Straight on, with no pause to cut in: offered, but not switched on.
    var take = RetakeTake()
    take.say(boil, at: 1)
    take.say("Then warm the", at: 3)
    take.continueOn(warm)
    take.say(pour, at: 8)
    let removals = take.proposals()
    try expect(removals.count == 1 && !removals[0].isEnabled && removals[0].confidence == .low, "A restart with no pause is for checking")

    // Two words alone, with nothing said again, is not a retake.
    var chance = RetakeTake()
    chance.say(boil, at: 1)
    chance.say("Then warm", at: 3)
    chance.say(pour, at: 8)
    try expect(chance.proposals().isEmpty, "Two words that start a line are not enough on their own")
}

func testRetakeLineReadOnce() throws {
    var take = RetakeTake()
    take.say(boil, at: 1)
    take.say(warm, at: 3)
    take.say(pour, at: 7)
    take.say(serve, at: 10)
    try expect(take.proposals().isEmpty, "A line read once has nothing to remove")
    try expect(RetakeTake().proposals().isEmpty, "A take with no words has nothing")
    try expect(take.proposals(script: []).isEmpty, "With no script there is nothing to match")
}

func testRetakeIgnoresLinesTheScriptRepeats() throws {
    let script = CaptionText.scriptWords(from: "Thank you all very much. Boil the water first. Thank you all very much.")
    var take = RetakeTake()
    take.say("Thank you all very much", at: 1)
    take.say(boil, at: 4)
    take.say("Thank you all very much", at: 7)
    try expect(take.proposals(script: script).isEmpty, "A line the script says twice is read twice on purpose")
}

func testRetakeKeepsTheLastGoodAttempt() throws {
    // The second reading was marked as fluffed: the first is kept, the second goes.
    var take = RetakeTake()
    take.say(warm, at: 3)
    take.say(warm, at: 7)
    take.marks = [9.5]
    let second = take.proposals()
    try expectRetake(second, 7, 9.5, sure: false, "A marked reading is not good, and what follows it is for checking")
    try expect(second[0].startTime > 6.5, "The first reading stays")

    // Read again after the marked one: both earlier readings go.
    take.say(warm, at: 12)
    try expectRetake(take.proposals(), 3, 12, sure: true, "The last reading is kept")

    // Pressed just after starting again, which is for the reading before.
    var late = RetakeTake()
    late.say(warm, at: 3)
    late.say(warm, at: 7)
    late.marks = [7.4]
    try expectRetake(late.proposals(), 3, 7, sure: true, "A late press is for the reading before")

    // No reading is complete: nothing is offered.
    var broken = RetakeTake()
    broken.say("Then warm the pot", at: 3)
    broken.say("Then warm the pot and", at: 6)
    try expect(broken.proposals().isEmpty, "Without a good reading nothing goes")
}

func testRetakeLaterAttemptIsOnlyForChecking() throws {
    var take = RetakeTake()
    take.say(warm, at: 3)
    take.say("Then warm the pot", at: 7)
    take.say(pour, at: 10)
    try expectRetake(take.proposals(), 7, 9.9, sure: false, "A start made after a good reading is for checking")
}

func testRetakeChatterBetweenAttempts() throws {
    var take = RetakeTake()
    take.say(warm, at: 3)
    take.say("sorry let me do that one again", at: 6)
    take.say(warm, at: 9)
    let removals = take.proposals()
    try expectRetake(removals, 3, 9, sure: false, "Words said between are taken with it, for checking")
    try expect(removals[0].note?.contains("sorry") == true, "The note shows them")

    var short = RetakeTake()
    short.say(warm, at: 3)
    short.say("oops", at: 6)
    short.say(warm, at: 8)
    try expectRetake(short.proposals(), 3, 8, sure: true, "One word between is no cause to doubt")
}

func testRetakeJumpBackIsOneCut() throws {
    // Lines 2 and 3 read, then 2 and 3 again: one cut, ending where line 2 returns.
    var take = RetakeTake()
    take.say(boil, at: 1)
    take.say(warm, at: 3)
    take.say(pour, at: 6.5)
    take.say(warm, at: 10)
    take.say(pour, at: 13.5)
    take.say(serve, at: 17)
    try expectRetake(take.proposals(), 3, 10, sure: true, "Both lines go together")
}

func testRetakeHeardWrongInTheGoodAttempt() throws {
    var take = RetakeTake()
    take.say(warm, at: 3)
    take.say("Then warm the pop and add the leaves", at: 7)
    try expectRetake(take.proposals(), 3, 7, sure: true, "A word heard wrongly does not spoil the good reading")

    // The speaker read a line out of the script's order, not twice.
    var order = RetakeTake()
    order.say(pour, at: 1)
    order.say(boil, at: 4)
    try expect(order.proposals().isEmpty, "Lines out of order are not retakes")
}

func testRetakeLeavesWhatIsAlreadyOut() throws {
    var take = RetakeTake()
    take.say(warm, at: 3)
    take.say(warm, at: 7)
    let fluff = RecordingEditRemoval(startTime: 3, endTime: 6.8, reason: .fluffedLine, isEnabled: false)
    try expect(take.proposals(existing: [fluff]).isEmpty, "A cut already there, on or off, is not offered again")
    let elsewhere = RecordingEditRemoval(startTime: 20, endTime: 22, reason: .manual)
    try expect(take.proposals(existing: [elsewhere]).count == 1, "One elsewhere does not matter")
}

func testRetakesReachTheEditAndCanBeSwitchedOff() throws {
    let cut = RecordingEditCut(
        startTime: 0, endTime: 20, layoutMode: .cameraFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )
    var take = RetakeTake()
    take.say(warm, at: 3)
    take.say(warm, at: 7)
    take.say(pour, at: 10)
    let removals = take.proposals()
    guard let removal = removals.first else { throw TestFailure.failed("A retake was expected") }

    let without = RecordingEditDecision(cuts: [cut])
    let with = RecordingEditDecision(cuts: [cut], removals: removals)
    let length = with.flattened().cuts.reduce(0) { $0 + $1.endTime - $1.startTime }
    try expect(abs(length - (20 - (removal.endTime - removal.startTime))) < 0.01, "The export is shorter by the retake: \(length)")

    var off = removals
    off[0].isEnabled = false
    try expect(RecordingEditDecision(cuts: [cut], removals: off).flattened().cuts == without.flattened().cuts, "Off leaves the edit as it was")
    try expect(without.flattened().cuts == [cut], "No removals leave the cuts alone")

    // Saved and read back, also by a build that knows no such reason.
    let decoded = try JSONDecoder().decode(RecordingEditDecision.self, from: JSONEncoder().encode(with))
    try expect(decoded == with, "The removal survives a round trip")
    let unknown = try JSONDecoder().decode(
        RecordingEditRemoval.self,
        from: Data(#"{"startTime": 1, "endTime": 2, "reason": "retake"}"#.utf8)
    )
    try expect(unknown.reason == .retake, "The reason is read from a file")
}

/// Two lines that open alike, each read once, are not a line read twice, and a
/// reading that goes on past the shared words is given to the line it follows.
func testRetakeSharedOpening() throws {
    let script = CaptionText.scriptWords(from: "Thank you for coming today. Thank you for watching this video.")
    var take = RetakeTake()
    take.say("Thank you for coming today", at: 1)
    take.say("Thank you for watching this video", at: 5)
    try expect(take.proposals(script: script).isEmpty, "Lines that open alike, each read once, are not retakes")

    take.say("Thank you for watching this video", at: 9)
    try expectRetake(take.proposals(script: script), 5, 9, sure: true, "The second line read twice goes once")
}

func testRetakeSettingsAndRows() throws {
    // On until switched off, and remembered.
    let store = MemoryPreferenceStore()
    var preferences = RecordingRetakePreferences()
    preferences.store = store
    try expect(preferences.findsRetakes, "Retakes are looked for until switched off")
    preferences.remember(false)
    try expect(!preferences.findsRetakes, "The choice is remembered")
    preferences.remember(true)
    try expect(preferences.findsRetakes, "And can be switched on again")

    // The pause settings an older build saved still read as they were.
    let older = Data(#"{"trimsPauses":true,"longerThan":1.5,"leave":0.5}"#.utf8)
    let settings = try JSONDecoder().decode(RecordingTrimSettings.self, from: older)
    try expect(settings.trimsPauses && settings.longerThan == 1.5 && settings.leave == 0.5, "Pause settings are untouched")

    // Retakes are rows of Tidy Up's list, with a mark where they want a look.
    let sure = RecordingEditRemoval(startTime: 3, endTime: 7, reason: .retake, isEnabled: true, isUserAdjusted: false, note: "Then warm")
    let unsure = RecordingEditRemoval(
        startTime: 9, endTime: 12, reason: .retake, isEnabled: false, confidence: .low, isUserAdjusted: false, note: "Pour it"
    )
    let items = RecordingTidyUp.items(removals: [sure, unsure], suggestions: [])
    try expect(items.count == 2 && items.allSatisfy { $0.reason == .retake }, "Both are listed")
    try expect(items[0].isOn && !items[0].needsCheck && items[0].note == "Retake: Then warm", "A sure one is on")
    try expect(!items[1].isOn && items[1].needsCheck, "An unsure one is off and asks for a look")

    // Replacing them keeps one the user has touched and drops the rest.
    let cut = RecordingEditCut(startTime: 0, endTime: 20, layoutMode: .cameraFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
    var touched = unsure
    touched.isUserAdjusted = true
    var operations = RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [cut], removals: [sure, touched]),
        wholeTake: cut,
        hasCamera: false,
        grid: RecordingEditFrameGrid(frameRate: 30, duration: 30)
    )
    let fresh = RecordingEditRemoval(startTime: 14, endTime: 16, reason: .retake, isUserAdjusted: false)
    operations.replaceRetakes([fresh])
    try expect(operations.removals.map(\.startTime) == [9, 14], "The untouched one is replaced and the touched one kept")
    operations.removeRetakes()
    try expect(operations.removals.isEmpty, "Off takes them all out")
}

/// Lines that differ by one word in the middle: a reading with a word heard
/// wrongly is given to the line it follows, not the line the script has next.
func testRetakeSimilarLinesAndMendedWords() throws {
    let script = CaptionText.scriptWords(from: "Thank you to the design team. Thank you to the support team.")
    var take = RetakeTake()
    take.say("Thank you to the design team", at: 1)
    take.say("Thank you to the design team", at: 4)
    take.say("Thank you to the support team", at: 7)
    try expectRetake(take.proposals(script: script), 1, 4, sure: true, "The first design reading goes")

    // The same with the first reading broken off and the second heard wrongly.
    var partial = RetakeTake()
    partial.say("Thank you to the", at: 1)
    partial.say("Thank you to the dezine team", at: 4)
    partial.say("Thank you to the support team", at: 8)
    try expectRetake(partial.proposals(script: script), 1, 4, sure: true, "A broken off start goes, the line heard wrongly stays")
}
