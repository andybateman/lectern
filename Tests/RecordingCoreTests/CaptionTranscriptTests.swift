//
//  CaptionTranscriptTests.swift
//  Lectern
//
//  The plain transcript and WebVTT written beside the .srt.
//

import Foundation

/// Script words 0.4 s apart, as the aligner would hand them on.
private func scripted(_ script: String) -> [CaptionWord] {
    var time = 0.0
    return CaptionText.scriptWords(from: script).map { word in
        defer { time += 0.4 }
        return CaptionWord(
            text: word.text,
            isCJK: word.isCJK,
            start: time,
            end: time + 0.4,
            endsSentence: word.endsSentence,
            endsClause: word.endsClause,
            isFromScript: true,
            scriptParagraph: word.paragraph
        )
    }
}

private func spoken(_ text: String, at start: Double, sentence: Bool = false) -> CaptionWord {
    CaptionWord(text: text, isCJK: false, start: start, end: start + 0.3, endsSentence: sentence)
}

private func expectTranscript(_ words: [CaptionWord], _ expected: String, _ message: String) throws {
    let result = CaptionTranscript.text(from: words)
    try expect(result == expected, "\(message): got \(result.debugDescription)")
}

func testCaptionScriptParagraphs() throws {
    let words = CaptionText.scriptWords(from: "One two.\nthree.\n \n\n\nFour five.\r\n\r\nSix.")
    try expect(words.map(\.paragraph) == [0, 0, 0, 1, 1, 2], "Blank lines should separate paragraphs, single ones not: \(words.map(\.paragraph))")
    try expect(words[2].endsClause, "A line break should still end a clause")

    let noted = CaptionText.scriptWords(from: "\n\nHello there.\n[wave to the room]\nGoodbye.")
    try expect(noted.map(\.paragraph) == [0, 0, 1], "A line holding only a note should count as blank: \(noted.map(\.paragraph))")
    try expect(noted.map(\.text) == ["Hello", "there.", "Goodbye."], "No marker should reach the words")
}

func testCaptionTranscript() throws {
    try expectTranscript(
        scripted("Welcome to the tour. We start here.\n\nThen we walk on."),
        "Welcome to the tour. We start here.\n\nThen we walk on.\n",
        "The script's paragraphs should be kept"
    )

    var added = scripted("Welcome to the tour.\n\nThen we walk on.")
    added[4].isFromScript = false
    added[4].text = "and"
    try expectTranscript(
        added,
        "Welcome to the tour.\n\nAnd we walk on.\n",
        "A break should survive a paragraph that opens with the speaker's own word"
    )

    var paused = scripted("Welcome to the tour. We start here.\n\nThen we walk on.")
    for index in 4..<paused.count {
        paused[index].start += 5
        paused[index].end += 5
    }
    try expectTranscript(
        paused,
        "Welcome to the tour. We start here.\n\nThen we walk on.\n",
        "A pause inside a script paragraph should not split it"
    )

    var oneBlock = scripted("It is done. It works.")
    for index in 3..<oneBlock.count {
        oneBlock[index].start += 2.5
        oneBlock[index].end += 2.5
    }
    try expectTranscript(oneBlock, "It is done.\n\nIt works.\n", "With no script paragraphs, a long pause should break")

    let many = scripted(Array(repeating: "Go now.", count: 7).joined(separator: " "))
    try expect(
        CaptionTranscript.text(from: many).components(separatedBy: "\n\n").count == 2,
        "A long block should break after five sentences"
    )

    try expectTranscript(
        [spoken("so", at: 0), spoken("here", at: 0.4), spoken("we", at: 2.4), spoken("are", at: 2.8)],
        "So here.\n\nWe are.\n",
        "Speech with no script should break at pauses, with a capital and a full stop"
    )

    let chinese = ["大", "家", "好"].enumerated().map { index, text in
        CaptionWord(text: text, isCJK: true, start: Double(index), end: Double(index) + 0.5, isFromScript: true)
    }
    try expectTranscript(chinese, "大家好\n", "Chinese should join without spaces")
    try expect(CaptionTranscript.text(from: []).isEmpty, "No words should give an empty transcript")
}

/// Both aligners have to hand the script's paragraphs on.
func testCaptionTranscriptThroughAligners() throws {
    let script = "The morning train leaves early.\n\nPlease bring your ticket with you."
    let heard = "The morning train leaves early. Kindly bring your ticket with you."
        .split(separator: " ")
        .enumerated()
        .map { index, part in
            CaptionSpokenWord(
                text: String(part),
                key: CaptionText.key(for: String(part)),
                isCJK: false,
                end: Double(index) * 0.4 + 0.4,
                start: Double(index) * 0.4
            )
        }
    let voice = CaptionVoiceActivity(intervals: [0...4.4], duration: 5)

    for engine in [CaptionSpeechEngineID.parakeetV2, .paraformer] {
        let words = CaptionAligner.captionWords(
            spoken: heard,
            script: CaptionText.scriptWords(from: script),
            voice: voice,
            options: CaptionAligner.Options(engine: engine)
        )
        let paragraphs = CaptionTranscript.text(from: words).components(separatedBy: "\n\n")
        try expect(paragraphs.count == 2, "\(engine): two paragraphs expected, got \(paragraphs)")
        try expect(paragraphs[0].hasSuffix("early."), "\(engine): the first paragraph should end the first sentence: \(paragraphs)")
        try expect(paragraphs[1].contains("ticket"), "\(engine): \(paragraphs)")
    }
}

func testCaptionWebVTT() throws {
    let cues = [
        CaptionCue(start: 0.5, end: 2, lines: ["Tea & scones", "<now>"]),
        CaptionCue(start: 3661.25, end: 3662, lines: ["Bye"])
    ]
    let expected = "WEBVTT\n\n00:00:00.500 --> 00:00:02.000\nTea &amp; scones\n&lt;now&gt;\n\n01:01:01.250 --> 01:01:02.000\nBye\n\n"
    let result = CaptionVTT.string(from: cues)
    try expect(result == expected, "WebVTT: got \(result.debugDescription)")

    let video = URL(fileURLWithPath: "/tmp/a/Take_edited.mov")
    try expect(CaptionVTT.url(forVideoAt: video).lastPathComponent == "Take_edited.vtt", "The .vtt should share the video's name")
    try expect(CaptionTranscript.url(forVideoAt: video).lastPathComponent == "Take_edited.txt", "The transcript should share the video's name")
}

/// A re-export starts from the saved settings, so the choice has to be saved.
func testExportSettingsKeepWebVTT() throws {
    var settings = RecordingExportSettings.default
    try expect(!settings.webVTTEnabled, "WebVTT should be off by default")
    settings.webVTTEnabled = true
    let decoded = try JSONDecoder().decode(RecordingExportSettings.self, from: JSONEncoder().encode(settings))
    try expect(decoded == settings, "The WebVTT choice should survive a round trip")
    let older = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(#"{"captionsEnabled": true}"#.utf8))
    try expect(older.captionsEnabled && !older.webVTTEnabled, "An older record has no WebVTT")
}
