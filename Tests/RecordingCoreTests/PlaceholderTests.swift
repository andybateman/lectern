//
//  PlaceholderTests.swift
//  Lectern
//
//  Which bracketed words are gaps to fill in, and where tracking waits.
//

import Foundation

private func kinds(_ text: String) -> [TeleprompterTokenKind] {
    TeleprompterBrackets.kinds(for: splitTextIntoWords(text))
}

private func placeholders(_ text: String) -> [String] {
    let words = splitTextIntoWords(text)
    return zip(words, TeleprompterBrackets.kinds(for: words)).filter { $0.1 == .placeholder }.map(\.0)
}

func testPlaceholderKinds() throws {
    func expectPlaceholders(_ text: String, _ expected: [String], _ message: String) throws {
        let found = placeholders(text)
        try expect(found == expected, "\(message): got \(found)")
    }

    try expectPlaceholders("Thank [NAME] today", ["[NAME]"], "A single word")
    try expectPlaceholders("Thank [NAME], and [NAME]'s team.", ["[NAME],", "[NAME]'s"], "Punctuation and a possessive stay with it")
    try expectPlaceholders(
        "for [WHAT THEY DID / THE RESULT IT HAD].",
        ["[WHAT", "THEY", "DID", "/", "THE", "RESULT", "IT", "HAD]."],
        "Several words"
    )
    try expectPlaceholders("say (“[CITY]”) here", ["(“[CITY]”)"], "Inside quotes and brackets")
    try expectPlaceholders("[ROOM 4] is open", ["[ROOM", "4]"], "Numbers are allowed")
    try expectPlaceholders("[smile] [Name] [pause for effect] [see NASA]", [], "Notes are not placeholders")
    try expectPlaceholders("[微笑] [2026] [...]", [], "A capital letter is needed")
    try expectPlaceholders("read [THE GUIDE](https://example.com) and [FAQ](x)", [], "A Markdown link is not one")
    try expectPlaceholders("an [OPEN bracket", [], "An unclosed bracket is ordinary text")
    try expectPlaceholders("[HALF\nDONE]", [], "A line break ends the search")
    try expectPlaceholders("[ONE [TWO] end", ["[TWO]"], "A second opening bracket starts again")
    try expectPlaceholders("[A B C D E F G H I J K L M N]", [], "A very long span is ordinary text")

    try expect(kinds("[smile] hello") == [.cue, .spoken], "Notes stay notes")
    let text = "Hi [FIRST NAME] ››go [wave]\n[LAST NAME]"
    try expect(kinds(text).count == splitTextIntoWords(text).count, "One kind for every word")
}

func testPlaceholderHoldsEndOfPage() throws {
    func expectHold(_ text: String, before placeholder: String?, _ message: String) throws {
        let words = splitTextIntoWords(text)
        let source = words.joined(separator: " ")
        let expected = placeholder.flatMap { source.range(of: $0, options: .backwards) }
            .map { source.distance(from: source.startIndex, to: $0.lowerBound) }
        let held = TeleprompterBrackets.holdOffset(for: words)
        try expect(held == expected, "\(message): got \(held.map(String.init) ?? "nil"), expected \(expected.map(String.init) ?? "nil")")
    }

    try expectHold("Thank you [NAME]", before: "[NAME]", "A page ending in a placeholder waits at it")
    try expectHold("Thank you [NAME].\n[smile] 🙂", before: "[NAME].", "Notes and emoji after it are not words")
    try expectHold("Thank you for [WHAT THEY DID].", before: "[WHAT", "A long one waits at its first word")
    try expectHold("From [NAME] [REASON]", before: "[NAME]", "Two together wait at the first")
    try expectHold("Meet [NAME] and hear [REASON]", before: "[REASON]", "A word after the first lets tracking pass it")
    try expectHold("Thank [NAME] for coming.", before: nil, "A placeholder mid-page does not hold")
    try expectHold("Thank you. [smile]", before: nil, "A note does not hold")
    try expectHold("大家好 [NAME]", before: "[NAME]", "Offsets count Chinese as the prompter does")
}
