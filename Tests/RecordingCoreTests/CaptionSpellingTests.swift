import Foundation

func testCaptionSpelling() throws {
    let respelt = [
        "organize": "organise", "organization,": "organisation,", "Realized": "Realised",
        "analyzing": "analysing", "color-coded": "colour-coded", "neighbor's": "neighbour's",
        "favorite.": "favourite.", "behavioral": "behavioural", "center": "centre",
        "centered": "centred", "theaters": "theatres", "kilometers": "kilometres",
        "catalogs": "catalogues", "defense": "defence", "traveled": "travelled",
        "canceling": "cancelling", "enrollment": "enrolment", "fulfill": "fulfil",
        "gray": "grey", "COLOR": "COLOUR", "unauthorized": "unauthorised"
    ]
    for (american, british) in respelt {
        let result = CaptionSpelling.british(american)
        try expect(result == british, "\(american) should become \(british), got \(result)")
    }

    let left = [
        "size", "prize", "seize", "doctor", "actor", "enter", "water", "humorous", "honorary",
        "vigorous", "program", "license", "meter", "organ", "author", "recognise", "colour",
        "travel", "dialogue", "enrol", "it's", "50%"
    ]
    for word in left {
        let result = CaptionSpelling.british(word)
        try expect(result == word, "\(word) should be left alone, got \(result)")
    }

    // Every entry has to be a change, or the table has a slip in it.
    try expect(CaptionSpelling.table.count > 500, "The table should hold a few hundred words")
    try expect(CaptionSpelling.table.allSatisfy { $0.key != $0.value }, "No entry should map a word to itself")

    try expect(CaptionSpelling.british("Center", startsSentence: false) == "Center", "A name should keep its spelling")
    try expect(CaptionSpelling.british("Center", startsSentence: true) == "Centre", "A sentence start is not a name")
    try expect(CaptionSpelling.british("meters", previous: "20") == "metres", "A length should be metres")
    try expect(CaptionSpelling.british("meter", previous: "smart") == "meter", "A device should stay a meter")

    // Recognised words are respelt; the script's own spelling is left to it,
    // and either spelling matches the other.
    func spoken(_ text: String) -> [CaptionSpokenWord] {
        text.split(separator: " ").enumerated().map { index, word in
            CaptionSpokenWord(
                text: String(word),
                key: CaptionText.key(for: String(word)),
                isCJK: false,
                end: Double(index + 1) * 0.4,
                start: Double(index) * 0.4
            )
        }
    }
    func captions(_ heard: String, script: String, engine: CaptionSpeechEngineID) -> String {
        let words = spoken(heard)
        let end = words.last?.end ?? 0
        return CaptionAligner.captionWords(
            spoken: words,
            script: CaptionText.scriptWords(from: script),
            voice: CaptionVoiceActivity(intervals: [0...end], duration: end + 1),
            options: CaptionAligner.Options(engine: engine)
        ).map(\.text).joined(separator: " ")
    }
    let heard = "please organize the colors"
    try expect(captions(heard, script: "", engine: .parakeetV2) == "Please organise the colours", "Recognised words should be British")
    try expect(captions(heard, script: "", engine: .paraformer) == heard, "The built-in model's words should be as before")
    try expect(
        captions(heard, script: "Please organize the colors.", engine: .parakeetV2) == "Please organize the colors.",
        "The script should keep its own spelling"
    )
    try expect(
        captions(heard, script: "Please organise the colours.", engine: .parakeetV2) == "Please organise the colours.",
        "An American spelling should match the British script"
    )
}
