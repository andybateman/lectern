import Foundation

/// Words as the English model reports them, 0.4 s each with no gap unless the
/// text says otherwise: "/" is a second of silence.
private func heard(_ text: String) -> (words: [CaptionSpokenWord], voice: CaptionVoiceActivity) {
    var words: [CaptionSpokenWord] = []
    var intervals: [ClosedRange<Double>] = []
    var time = 0.0
    var soundStart = 0.0
    var startsSentence = true

    for part in text.split(separator: " ") {
        if part == "/" {
            intervals.append(soundStart...time)
            time += 1
            soundStart = time
            continue
        }
        let text = String(part)
        words.append(CaptionSpokenWord(
            text: text,
            key: CaptionText.key(for: text),
            isCJK: false,
            end: time + 0.4,
            start: time,
            startsSentence: startsSentence && text.first?.isUppercase == true
        ))
        startsSentence = CaptionText.punctuationFlags(for: text).endsSentence
        time += 0.4
    }
    intervals.append(soundStart...time)
    return (words, CaptionVoiceActivity(intervals: intervals, duration: time + 1))
}

private func captionWords(
    script: String,
    heard text: String,
    voice: CaptionVoiceActivity? = nil,
    engine: CaptionSpeechEngineID = .parakeetV2
) -> [CaptionWord] {
    let speech = heard(text)
    return CaptionAligner.captionWords(
        spoken: speech.words,
        script: CaptionText.scriptWords(from: script),
        voice: voice ?? speech.voice,
        options: CaptionAligner.Options(engine: engine)
    )
}

private func expectCaptions(script: String, heard: String, _ expected: String, _ message: String) throws {
    let result = captionWords(script: script, heard: heard).map(\.text).joined(separator: " ")
    try expect(result == expected, "\(message): got \"\(result)\"")
}

func testCaptionSpokenWording() throws {
    // Departures from the script are shown as spoken.
    let script = "We will visit the harbour, markets and museum. Then meet your guide; they said so. I hope to see you."
    try expectCaptions(
        script: script,
        heard: "We will visit the harbour, our markets and museum. And meet your guide; they've said so. I'd love to see you.",
        "We will visit the harbour, our markets and museum. And meet your guide; they've said so. I'd love to see you.",
        "Added, swapped and contracted words should be as spoken"
    )
    // The built-in model's captions still lean on the script.
    let leaning = captionWords(
        script: script,
        heard: "we will visit the harbour our markets and museum and meet your guide",
        engine: .paraformer
    ).map(\.text).joined(separator: " ")
    try expect(leaning.contains("Then meet"), "The built-in model should keep the script's wording, got \"\(leaning)\"")

    // The script decides punctuation, capitals and the spelling of names.
    try expectCaptions(
        script: "Please thank Siobhan Fairclough from ACME for the help.",
        heard: "please thank Shivon Faircliff from acme for the help",
        "Please thank Siobhan Fairclough from ACME for the help.",
        "A name heard another way should be spelled as the script has it"
    )

    // A sentence the speaker runs on from their own words.
    try expectCaptions(
        script: "Today we open the new library.",
        heard: "Right. So today we open the new library.",
        "Right. So today we open the new library.",
        "The script's capital should give way mid sentence"
    )
    try expectCaptions(
        script: "The doors are open, come inside.",
        heard: "The doors are open. We're delighted, come inside.",
        "The doors are open, we're delighted, come inside.",
        "A recognised capital should give way after a script comma"
    )
    try expectCaptions(
        script: "The doors are open. Come inside.",
        heard: "The doors are open. please do come inside.",
        "The doors are open. Please do come inside.",
        "A recognised word should open a new sentence with a capital"
    )

    // The same words written another way are not a departure.
    try expectCaptions(
        script: "The setup takes 3 hours and costs 50% less.",
        heard: "The set up takes three hours and costs 50 percent less.",
        "The setup takes 3 hours and costs 50% less.",
        "Joined words, numbers and signs should be written as the script has them"
    )
    try expectCaptions(
        script: "We started in 2019 with fifty people.",
        heard: "We started in twenty nineteen with 50 people.",
        "We started in 2019 with fifty people.",
        "Years and numbers should match their words"
    )
    try expectCaptions(
        script: "We started with 3 people.",
        heard: "We started with five people.",
        "We started with five people.",
        "A different number is a departure"
    )

    // Left out is left out, though the script has the words.
    try expectCaptions(
        script: "This is a really very good result for everyone.",
        heard: "This is a good result for everyone.",
        "This is a good result for everyone.",
        "Skipped words should not be shown"
    )
    try expectCaptions(
        script: "Thank you all for coming. We start with the budget. The report follows.",
        heard: "Thank you all for coming. / The report follows.",
        "Thank you all for coming. The report follows.",
        "A skipped sentence should not be shown"
    )

    // But sound that no word accounts for is where the model dropped one.
    var words = heard("the quarterly figures look strong today").words
    words.removeAll { $0.key == "figures" }
    let restored = CaptionAligner.captionWords(
        spoken: words,
        script: CaptionText.scriptWords(from: "The quarterly figures look strong today."),
        voice: CaptionVoiceActivity(intervals: [0...2.4], duration: 3),
        options: CaptionAligner.Options(engine: .parakeetV2)
    )
    try expect(
        restored.map(\.text).joined(separator: " ") == "The quarterly figures look strong today.",
        "A word the model dropped should be restored, got \(restored.map(\.text))"
    )
    try expect(abs(restored[2].start - 0.8) < 0.001 && restored[2].end <= 1.2001, "It should take the unaccounted sound")
    try expect(restored.map(\.start) == restored.map(\.start).sorted(), "Words should stay in order")

    // A script that opens with something rewritten.
    try expectCaptions(
        script: "3 cheers for the winners. Well done.",
        heard: "Three cheers for the winners. Well done.",
        "3 cheers for the winners. Well done.",
        "A number at the very start should match its words"
    )

    // A noise well away from any speech is not a missed word.
    let spokenApart = heard("we are done here. / goodbye now").words.map { word -> CaptionSpokenWord in
        var word = word
        // Six seconds of quiet after "here.", with a noise in the middle.
        if word.end > 2 {
            word.end += 5
            word.start = word.start.map { $0 + 5 }
        }
        return word
    }
    let noisy = CaptionAligner.captionWords(
        spoken: spokenApart,
        script: CaptionText.scriptWords(from: "We are done here. Absolutely finished. Goodbye now."),
        voice: CaptionVoiceActivity(intervals: [0...1.6, 3.5...5, 7.6...8.4], duration: 9),
        options: CaptionAligner.Options(engine: .parakeetV2)
    ).map(\.text).joined(separator: " ")
    try expect(!noisy.contains("Absolutely"), "A noise should not bring back unsaid words, got \"\(noisy)\"")

    // The script's curly apostrophes carry over to the speaker's own words.
    try expectCaptions(
        script: "We’re open today",
        heard: "We're open today and we're glad.",
        "We’re open today and we’re glad.",
        "Apostrophes should look alike"
    )

    // Nothing in common with the script: simply what was said.
    try expectCaptions(
        script: "An entirely different page.",
        heard: "Testing one two.",
        "Testing one two.",
        "Speech unlike the script should be shown as heard"
    )
}

func testCaptionFillersAndCoverage() throws {
    for filler in ["um", "umm", "uh", "uhm", "er", "erm", "ah", "eh", "hmm", "mm", "mhm"] {
        try expect(CaptionFiller.isFiller(filler), "\(filler) is a filler")
    }
    for word in ["a", "are", "or", "hum", "her", "oh"] {
        try expect(!CaptionFiller.isFiller(word), "\(word) is not a filler")
    }

    try expectCaptions(
        script: "",
        heard: "Um, we are, uh, ready. So er. Next",
        "We are, ready. So. Next",
        "Fillers should go, leaving their full stops behind"
    )
    try expectCaptions(
        script: "We are ready to start.",
        heard: "Um, we are uh ready to start.",
        "We are ready to start.",
        "Fillers should not reach scripted captions"
    )
    try expectCaptions(
        script: "",
        heard: "Leave 10 mm of space.",
        "Leave 10 mm of space.",
        "Millimetres are not a filler"
    )
    try expectCaptions(
        script: "The ER team is here.",
        heard: "The ER team is here.",
        "The ER team is here.",
        "A word the script has is meant"
    )
    let builtIn = captionWords(script: "", heard: "um we are ready", engine: .paraformer)
    try expect(builtIn.first?.text == "um", "The built-in model's words should be as before")

    // The sound of a filler is not a missed script word.
    try expectCaptions(
        script: "This is a really good result.",
        heard: "This is a um good result.",
        "This is a good result.",
        "A skipped word should not be restored over an um"
    )

    let voice = CaptionVoiceActivity(intervals: [0...1, 2...2.3, 3...4], duration: 5)
    func word(_ start: Double, _ end: Double) -> CaptionSpokenWord {
        CaptionSpokenWord(text: "word", key: "word", isCJK: false, end: end, start: start)
    }
    let uncovered = CaptionSpeechCoverage.uncoveredVoice(words: [word(0, 0.95), word(3.5, 4)], voice: voice)
    try expect(uncovered == [2...2.3, 3...3.5], "Sound with no word on it should be found, got \(uncovered)")
    let covered = CaptionSpeechCoverage.uncoveredVoice(words: [word(0, 1), word(2.05, 2.25), word(3, 4)], voice: voice)
    try expect(covered.isEmpty, "Covered sound should not be reported, got \(covered)")
}
