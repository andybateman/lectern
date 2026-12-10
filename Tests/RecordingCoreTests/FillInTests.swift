//
//  FillInTests.swift
//  Lectern
//
//  Words typed for placeholders: which are asked for, where they go, and what
//  the prompter and the take's script then hold.
//

import Foundation

private func filledWords(_ filled: TeleprompterFillIns.Filled) -> [String] {
    let words = splitTextIntoWords(filled.text)
    return filled.filledWordIndices.sorted().map { words[$0] }
}

func testFillInLabels() throws {
    let text = "Thank [NAME] for [WHAT  THEY DID].\n[smile] See you, [NAME]'s team in [ROOM 4]."
    let labels = TeleprompterFillIns.labels(in: text)
    try expect(labels == ["NAME", "WHAT THEY DID", "ROOM 4"], "In order, once each: got \(labels)")
    try expect(TeleprompterFillIns.labels(in: "[smile] read [FAQ](x), x[NAME] and [OPEN").isEmpty, "Only placeholders are asked for")

    // The boxes ask for exactly what the prompter colours.
    let cases = [
        "Thank [NAME] today", "Thank [NAME], and [NAME]'s team.", "for [WHAT THEY DID / THE RESULT IT HAD].",
        "say (“[CITY]”) here", "[ROOM 4] is open", "[smile] [Name] [pause for effect] [see NASA]",
        "[微笑] [2026] [...]", "read [THE GUIDE](https://example.com) and [FAQ](x)", "an [OPEN bracket",
        "[HALF\nDONE]", "[ONE [TWO] end", "[A B C D E F G H I J K L M N]", "x[NAME] [NAME][CITY]",
        "大家好[NAME]。", "go ››[FIRST -- LAST] now", "| [NAME] | [CITY]\n\n[NAME]"
    ]
    for text in cases {
        let words = splitTextIntoWords(text)
        let kinds = TeleprompterBrackets.kinds(for: words)
        let starts = words.indices.filter { kinds[$0] == .placeholder && words[$0].contains("[") }.count
        let found = TeleprompterBrackets.placeholders(in: text)
        try expect(found.count == starts, "\(text): \(found.count) found, \(starts) coloured")
        try expect(found.allSatisfy { text[$0.range].hasPrefix("[") && text[$0.range].hasSuffix("]") },
                   "\(text): a range should run from bracket to bracket")
    }
}

func testFillInApply() throws {
    let values = ["NAME": "Sam", "WHAT THEY DID": "fixing the lift", "CITY": "  "]
    func fill(_ text: String, _ expected: String, _ words: [String], _ message: String) throws {
        let filled = TeleprompterFillIns.apply(values: values, to: text)
        try expect(filled.text == expected, "\(message): got \(filled.text)")
        try expect(filledWords(filled) == words, "\(message): marked \(filledWords(filled))")
    }

    try fill("Thank [NAME], all.", "Thank Sam, all.", ["Sam,"], "Punctuation stays with the word")
    try fill("for [WHAT THEY DID].", "for fixing the lift.", ["fixing", "the", "lift."], "Three words")
    try fill("Hello\n\n[NAME]\n[NAME]'s team", "Hello\n\nSam\nSam's team", ["Sam", "Sam's"], "Line breaks do not shift the words")
    try fill("go ››[NAME] (“[NAME]”)", "go ››Sam (“Sam”)", ["Sam", "(“Sam”)"], "After a pace cue and inside quotes")
    try fill("Meet [NAME] in [CITY].", "Meet Sam in [CITY].", ["Sam"], "A blank value leaves the placeholder")
    try fill("[smile] [FAQ](x) [UNKNOWN]", "[smile] [FAQ](x) [UNKNOWN]", [], "Nothing else changes")

    let chinese = TeleprompterFillIns.apply(values: ["NAME": "王小明"], to: "谢谢[NAME]")
    try expect(filledWords(chinese) == ["王", "小", "明"], "Chinese splits per character: \(filledWords(chinese))")

    let messy = TeleprompterFillIns.apply(values: ["NAME": " [SAM]\n | Lee "], to: "Thank [NAME]")
    try expect(messy.text == "Thank SAM Lee", "Brackets, breaks and marks are taken out: \(messy.text)")
}

/// The prompter waits at a placeholder with no value, not at a filled one.
func testFillInTracking() throws {
    let page = "Our thanks go to [NAME]."
    let blank = TeleprompterFillIns.apply(values: [:], to: page)
    try expect(TeleprompterBrackets.holdOffset(for: splitTextIntoWords(blank.text)) != nil, "A blank one still holds")
    let filled = TeleprompterFillIns.apply(values: ["NAME": "Sam Lee"], to: page)
    let words = splitTextIntoWords(filled.text)
    try expect(TeleprompterBrackets.holdOffset(for: words) == nil, "A filled one is read like any word")
    try expect(!TeleprompterBrackets.kinds(for: words).contains(.placeholder), "And is no longer a gap")
}

private final class MemoryFillInStorage: TeleprompterFillInStorage {
    private var values: [String: Any] = [:]
    func dictionary(forKey defaultName: String) -> [String: Any]? { values[defaultName] as? [String: Any] }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
}

/// The script saved with a take holds the typed words, so a re-export captions
/// them however the boxes are filled by then.
@MainActor
func testFillInStoreAndSavedScript() async throws {
    let storage = MemoryFillInStorage()
    let store = TeleprompterFillInStore(storage: storage)
    store.set("Sam", for: "NAME")
    store.set("Wellington", for: "CITY")
    try expect(TeleprompterFillInStore(storage: storage).values == ["NAME": "Sam", "CITY": "Wellington"], "Values are kept")

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fill-ins-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let recording = directory.appendingPathComponent("CameraRecord_take.mov")
    let pages = ["Thank [NAME].", "Now to [CITY]."]
    let script = RecordingCaptionScript.text(
        pages: pages.map { TeleprompterFillIns.apply(values: store.values, to: $0).text },
        startingAt: 0
    )
    let saved = RecordingCaptionScript.save(script, forRecordingAt: recording)

    store.set("Alex", for: "NAME")
    store.clear(["CITY"])
    try expect(store.values == ["NAME": "Alex"], "Clear empties the boxes it is given")
    store.set("", for: "NAME")
    try expect(store.values.isEmpty, "An emptied box is forgotten")

    let words = try saved.map { CaptionText.scriptWords(from: try String(contentsOf: $0, encoding: .utf8)).map(\.text) }
    try expect(words == ["Thank", "Sam.", "Now", "to", "Wellington."], "The saved script holds the words: \(words ?? [])")
}
