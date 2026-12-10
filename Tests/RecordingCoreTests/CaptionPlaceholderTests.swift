//
//  CaptionPlaceholderTests.swift
//  Lectern
//
//  Captions of a take whose script still had a placeholder in it: they keep
//  what was said in its place.
//

import Foundation

/// Words 0.4 s each with no gap. The English model reports starts and
/// punctuation; the built-in one reports neither.
private func speech(_ text: String, engine: CaptionSpeechEngineID) -> (words: [CaptionSpokenWord], voice: CaptionVoiceActivity) {
    var startsSentence = true
    let words = text.split(separator: " ").enumerated().map { index, part in
        let text = String(part)
        let word = CaptionSpokenWord(
            text: text,
            key: CaptionText.key(for: text),
            isCJK: false,
            end: Double(index + 1) * 0.4,
            start: engine == .parakeetV2 ? Double(index) * 0.4 : nil,
            startsSentence: startsSentence && text.first?.isUppercase == true
        )
        startsSentence = CaptionText.punctuationFlags(for: text).endsSentence
        return word
    }
    let end = words.last?.end ?? 0
    return (words, CaptionVoiceActivity(intervals: [0...max(end, 0.1)], duration: end + 1))
}

private func captions(_ script: String, heard: String, engine: CaptionSpeechEngineID) -> [CaptionWord] {
    let parsed = CaptionText.script(from: script)
    let speech = speech(heard, engine: engine)
    return CaptionAligner.captionWords(
        spoken: speech.words,
        script: parsed.words,
        voice: speech.voice,
        options: CaptionAligner.Options(engine: engine),
        placeholders: parsed.placeholders
    )
}

private func line(_ words: [CaptionWord]) -> String {
    words.map(\.text).joined(separator: " ")
}

func testCaptionPlaceholderScript() throws {
    let script = CaptionText.script(from: "Our thanks go to [NAME] for [WHAT THEY DID].")
    let words = script.words.map(\.text)
    try expect(words == ["Our", "thanks", "go", "to", "for"], "The brackets are not script words: \(words)")
    try expect(script.placeholders.map(\.position) == [4, 5], "Where each was: \(script.placeholders)")
    try expect(script.placeholders[1].trailingPunctuation == ".", "The full stop is the placeholder's")
    try expect(script.words[4].endsSentence && script.words[4].text == "for", "The sentence still ends there")

    let marks = CaptionText.script(from: "Meet ([CITY]), then [NAME]'s team — [ROLE] — today.")
    try expect(marks.words.map(\.text) == ["Meet", "then", "team —", "today."], "\(marks.words.map(\.text))")
    try expect(marks.placeholders.first?.leadingPunctuation == "(", "An opening bracket: \(marks.placeholders)")
    try expect(marks.placeholders.first?.trailingPunctuation == "),", "Closer and comma: \(marks.placeholders)")
    try expect(marks.placeholders.count == 3, "\(marks.placeholders)")
    try expect(marks.placeholders[1].trailingPunctuation.isEmpty, "A possessive goes with the name")

    let pair = CaptionText.script(from: "Thank [FIRST NAME] [LAST NAME], everyone.")
    try expect(pair.placeholders.count == 1, "Two side by side are one gap: \(pair.placeholders)")
    try expect(pair.placeholders.first?.trailingPunctuation == ",", "\(pair.placeholders)")

    let alone = CaptionText.script(from: "We start now.\n\n[NAME]\n\nThen we finish.")
    try expect(alone.placeholders.first?.paragraph == 1, "Its own paragraph: \(alone.placeholders)")
    try expect(alone.words.last?.paragraph == 2, "The text after is the next one: \(alone.words.map(\.paragraph))")

    // Notes, links and scripts without placeholders are as they were.
    let plain = "Hello [smile] there, see [THE GUIDE](https://example.com).\n\nBye."
    try expect(CaptionText.script(from: plain).placeholders.isEmpty, "No placeholders here")
    try expect(CaptionText.script(from: plain).words == CaptionText.scriptWords(from: plain), "Same words")
    try expect(
        CaptionText.scriptWords(from: plain).map(\.text) == ["Hello", "there,", "see", "THE", "GUIDE.", "Bye."],
        "\(CaptionText.scriptWords(from: plain).map(\.text))"
    )
}

func testCaptionPlaceholderSpoken() throws {
    for engine in [CaptionSpeechEngineID.parakeetV2, .paraformer] {
        // One word, between two words that were read.
        let heard = engine == .parakeetV2
            ? "I want to thank Priya for their work on the network."
            : "i want to thank priya for their work on the network"
        let middle = captions("I want to thank [NAME] for their work on the network.", heard: heard, engine: engine)
        let expected = engine == .parakeetV2
            ? "I want to thank Priya for their work on the network."
            : "I want to thank priya for their work on the network."
        try expect(line(middle) == expected, "\(engine): \(line(middle))")
        try expect(middle.filter { $0.placeholder != nil }.map(\.text.localizedLowercase) == ["priya"], "\(engine): \(middle)")

        // A longer fill at the very end takes the full stop.
        let tail = engine == .parakeetV2
            ? "Our thanks go to the team for watering every plant daily"
            : "our thanks go to the team for watering every plant daily"
        let end = captions("Our thanks go to the team for [WHAT THEY DID].", heard: tail, engine: engine)
        try expect(
            line(end) == "Our thanks go to the team for watering every plant daily.",
            "\(engine): no stray full stop after \"for\": \(line(end))"
        )
        try expect(end.last?.endsSentence == true, "\(engine): the last word ends the sentence")
        try expect(!end.dropLast().contains { $0.endsSentence }, "\(engine): nothing before it does: \(end)")

        // At the start, and starting a sentence of its own.
        let first = captions(
            "[NAME], welcome aboard. [REASON] made the difference this year.",
            heard: engine == .parakeetV2
                ? "Priya welcome aboard. steady hands made the difference this year."
                : "priya welcome aboard steady hands made the difference this year",
            engine: engine
        )
        try expect(
            line(first) == "Priya, welcome aboard. Steady hands made the difference this year.",
            "\(engine): \(line(first))"
        )
    }

    // The English model's own punctuation is kept, not doubled.
    let punctuated = captions(
        "Thank you for [WHAT THEY DID]. We will see you soon.",
        heard: "Thank you for fixing the printer. We will see you soon.",
        engine: .parakeetV2
    )
    try expect(line(punctuated) == "Thank you for fixing the printer. We will see you soon.", line(punctuated))

    let quoted = captions("We call it “[TITLE]” at home.", heard: "We call it Night Watch at home.", engine: .parakeetV2)
    try expect(line(quoted) == "We call it “Night Watch” at home.", line(quoted))
}

func testCaptionPlaceholderUnsaid() throws {
    for engine in [CaptionSpeechEngineID.parakeetV2, .paraformer] {
        let heard = engine == .parakeetV2
            ? "Thank you for coming along. We start with the network."
            : "thank you for coming along we start with the network"
        let skipped = captions(
            "Thank you for coming along [NAME]. We start with the network.",
            heard: heard,
            engine: engine
        )
        try expect(
            line(skipped) == "Thank you for coming along. We start with the network.",
            "\(engine): a gap left unsaid reads as before: \(line(skipped))"
        )
        try expect(skipped.allSatisfy { $0.placeholder == nil }, "\(engine): \(skipped)")

        // A take stopped early: later chatter is not the fill of a gap far on.
        let stopped = captions(
            "Welcome to the weekly update. First the numbers, then the plans, and last our thanks to [NAME].",
            heard: engine == .parakeetV2
                ? "Welcome to the weekly update. Sorry let me stop."
                : "welcome to the weekly update sorry let me stop",
            engine: engine
        )
        try expect(stopped.allSatisfy { $0.placeholder == nil }, "\(engine): \(line(stopped))")
    }
}

func testCaptionPlaceholderParagraphs() throws {
    for engine in [CaptionSpeechEngineID.parakeetV2, .paraformer] {
        let words = captions(
            "The first part is finished.\n\n[NAME] leads the second part today.",
            heard: engine == .parakeetV2
                ? "The first part is finished. Priya leads the second part today."
                : "the first part is finished priya leads the second part today",
            engine: engine
        )
        let paragraphs = CaptionTranscript.text(from: words).components(separatedBy: "\n\n")
        try expect(paragraphs.count == 2, "\(engine): \(paragraphs)")
        try expect(paragraphs.last?.hasPrefix("Priya leads") == true, "\(engine): the name opens it: \(paragraphs)")
    }
}
