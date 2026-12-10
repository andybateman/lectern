//
//  CueTextTokenizer.swift
//  Lectern
//

import Foundation

enum TeleprompterLineBreak {
    nonisolated static let markerToken = "\u{2028}"
    nonisolated static let newlineToken = "\u{2029}"
    nonisolated static let markers: Set<Character> = ["|", "｜"]

    nonisolated static func isBreakToken(_ word: String) -> Bool {
        word == markerToken || word == newlineToken
    }

    nonisolated static func isMarkerBreakToken(_ word: String) -> Bool {
        word == markerToken
    }
}

enum TeleprompterPaceCue {
    nonisolated static let fastToken = "\u{E000}"
    nonisolated static let slowToken = "\u{E001}"

    private nonisolated static let fastMarkers = ["››"]
    private nonisolated static let slowMarkers = ["--(慢)", "--（慢）", "--"]

    nonisolated static func isCueToken(_ word: String) -> Bool {
        word == fastToken || word == slowToken
    }

    nonisolated static func isFastToken(_ word: String) -> Bool {
        word == fastToken
    }

    nonisolated static func isSlowToken(_ word: String) -> Bool {
        word == slowToken
    }

    nonisolated static func matchedCueToken(in text: String, at index: String.Index) -> (token: String, length: Int)? {
        let suffix = text[index...]

        if let marker = fastMarkers.first(where: { suffix.hasPrefix($0) }) {
            return (fastToken, marker.count)
        }

        if let marker = slowMarkers.first(where: { suffix.hasPrefix($0) }) {
            return (slowToken, marker.count)
        }

        return nil
    }
}

extension Unicode.Scalar {
    nonisolated var isCJK: Bool {
        let value = value
        return (value >= 0x4E00 && value <= 0x9FFF)
            || (value >= 0x3400 && value <= 0x4DBF)
            || (value >= 0x20000 && value <= 0x2A6DF)
            || (value >= 0xF900 && value <= 0xFAFF)
            || (value >= 0x3040 && value <= 0x309F)
            || (value >= 0x30A0 && value <= 0x30FF)
            || (value >= 0xAC00 && value <= 0xD7AF)
    }
}

/// Splits text into display-ready words. CJK characters are split individually
/// and explicit cue breaks become internal line-break tokens.
nonisolated func splitTextIntoWords(_ text: String) -> [String] {
    var result: [String] = []
    var buffer = ""

    func appendToken(_ token: String) {
        guard !token.isEmpty else { return }

        guard token.unicodeScalars.contains(where: { $0.isCJK }) else {
            result.append(token)
            return
        }

        var latinBuffer = ""
        for char in token {
            if char.unicodeScalars.first.map({ $0.isCJK }) == true {
                if !latinBuffer.isEmpty {
                    result.append(latinBuffer)
                    latinBuffer = ""
                }
                result.append(String(char))
            } else {
                latinBuffer.append(char)
            }
        }

        if !latinBuffer.isEmpty {
            result.append(latinBuffer)
        }
    }

    func flushBuffer() {
        appendToken(buffer)
        buffer = ""
    }

    func appendBreak(_ breakToken: String) {
        if let last = result.last, TeleprompterLineBreak.isBreakToken(last) {
            if TeleprompterLineBreak.isMarkerBreakToken(breakToken),
               !TeleprompterLineBreak.isMarkerBreakToken(last) {
                result[result.count - 1] = breakToken
            }
            return
        }
        result.append(breakToken)
    }

    var index = text.startIndex
    while index < text.endIndex {
        if let cue = TeleprompterPaceCue.matchedCueToken(in: text, at: index) {
            flushBuffer()
            result.append(cue.token)
            index = text.index(index, offsetBy: cue.length)
            continue
        }

        let char = text[index]
        if TeleprompterLineBreak.markers.contains(char) {
            flushBuffer()
            appendBreak(TeleprompterLineBreak.markerToken)
        } else if char == "\n" || char == "\r" {
            flushBuffer()
            appendBreak(TeleprompterLineBreak.newlineToken)
        } else if char.isWhitespace {
            flushBuffer()
        } else {
            buffer.append(char)
        }
        index = text.index(after: index)
    }

    flushBuffer()

    if let last = result.last, TeleprompterLineBreak.isBreakToken(last) {
        result.removeLast()
    }

    return result
}

/// Finds where to go back to when a line has to be said again.
nonisolated enum TeleprompterSentence {
    private static let enders: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
    private static let closers: Set<Character> = [")", "]", "\"", "'", "”", "’", "»", "）", "」"]

    /// The start of the sentence last read from. With nothing of a sentence
    /// read yet, that is the one before it.
    ///
    /// - Parameter charOffset: How far the reader is, in characters of the
    ///   words joined by spaces.
    /// - Returns: The start in the same measure, and its first few words.
    static func lastRead(in words: [String], charOffset: Int) -> (charOffset: Int, opening: String?) {
        var offset = 0
        var start = (index: 0, offset: 0)
        var startsHere = true
        for (index, word) in words.enumerated() {
            guard offset < charOffset else { break }
            if TeleprompterLineBreak.isBreakToken(word) {
                startsHere = startsHere || word == TeleprompterLineBreak.newlineToken
            } else if !TeleprompterPaceCue.isCueToken(word) {
                if startsHere {
                    start = (index, offset)
                }
                startsHere = endsSentence(word)
            }
            offset += word.count + 1
        }
        return (start.offset, opening(of: words, from: start.index))
    }

    private static func endsSentence(_ word: String) -> Bool {
        var word = Substring(word)
        while let last = word.last, closers.contains(last) {
            word.removeLast()
        }
        return word.last.map(enders.contains) ?? false
    }

    private static func opening(of words: [String], from start: Int) -> String? {
        let kinds = TeleprompterBrackets.kinds(for: words)
        let spoken = words.indices.dropFirst(start).filter { index in
            kinds[index] == .spoken && words[index].contains { $0.isLetter || $0.isNumber }
        }
        let opening = spoken.prefix(6).map { words[$0] }.joined(separator: " ")
        return opening.isEmpty ? nil : opening
    }
}

nonisolated enum TeleprompterTokenKind: Equatable, Sendable {
    case spoken
    /// A note to the speaker, such as [smile].
    case cue
    /// A gap to fill in aloud, written in capitals: [NAME].
    case placeholder
}

/// Tells a placeholder from the other things written in square brackets. The
/// words are never split differently, because tracking counts characters in
/// them.
nonisolated enum TeleprompterBrackets {
    private static let longestSpan = 12
    private static let openers: Set<Character> = ["(", "\"", "'", "“", "‘", "«"]

    /// At least one capital and no small letter. Chinese has neither, so a
    /// note in Chinese stays a note.
    static func isPlaceholderContent(_ content: Substring) -> Bool {
        content.contains(where: \.isUppercase) && !content.contains(where: \.isLowercase)
    }

    /// One kind per word, in the same order.
    static func kinds(for words: [String]) -> [TeleprompterTokenKind] {
        var kinds = words.map { word -> TeleprompterTokenKind in
            word.hasPrefix("[") && word.hasSuffix("]") ? .cue : .spoken
        }

        for span in spans(in: words) {
            for position in span {
                kinds[position] = .placeholder
            }
        }
        return kinds
    }

    /// The words of each placeholder, in order.
    private static func spans(in words: [String]) -> [ClosedRange<Int>] {
        var spans: [ClosedRange<Int>] = []
        var index = 0
        while index < words.count {
            if let end = placeholderEnd(startingAt: index, in: words) {
                spans.append(index...end)
                index = end + 1
            } else {
                index += 1
            }
        }
        return spans
    }

    /// Where each placeholder is written in `text`, from its "[" to its "]",
    /// by the same rule as `kinds(for:)`. The label is what stands between
    /// them, with runs of spaces made one.
    static func placeholders(in text: String) -> [(range: Range<String.Index>, label: String)] {
        let words = splitTextIntoWords(text)

        // The words are pieces of the text, in order. Breaks and pace cues
        // stand for marks in it, and a cue's mark is stepped over.
        var positions: [Range<String.Index>?] = []
        var cursor = text.startIndex
        for word in words {
            if TeleprompterPaceCue.isCueToken(word) {
                while cursor < text.endIndex {
                    if let cue = TeleprompterPaceCue.matchedCueToken(in: text, at: cursor) {
                        cursor = text.index(cursor, offsetBy: cue.length)
                        break
                    }
                    cursor = text.index(after: cursor)
                }
                positions.append(nil)
            } else if !TeleprompterLineBreak.isBreakToken(word),
                      let range = text.range(of: word, options: .literal, range: cursor..<text.endIndex) {
                positions.append(range)
                cursor = range.upperBound
            } else {
                positions.append(nil)
            }
        }

        return spans(in: words).compactMap { span in
            guard let first = positions[span.lowerBound],
                  let last = positions[span.upperBound],
                  let open = text[first].firstIndex(of: "["),
                  let close = text[max(open, last.lowerBound)..<last.upperBound].firstIndex(of: "]")
            else {
                return nil
            }
            let label = text[text.index(after: open)..<close]
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            return (open..<text.index(after: close), label)
        }
    }

    /// Where voice tracking has to stop: the start of the first placeholder
    /// that no word of the script follows, as a character offset into the words
    /// joined by spaces. The page then stays up while it is filled in aloud.
    /// Nil when the page ends with a word.
    static func holdOffset(for words: [String]) -> Int? {
        let kinds = kinds(for: words)
        var held: Int?
        for index in words.indices.reversed() {
            if kinds[index] == .placeholder {
                held = index
            } else if kinds[index] == .spoken, words[index].contains(where: { $0.isLetter || $0.isNumber }) {
                break
            }
        }
        return held.map { index in
            words[..<index].reduce(0) { $0 + $1.count + 1 }
        }
    }

    /// The last word of a placeholder that begins at `start`.
    private static func placeholderEnd(startingAt start: Int, in words: [String]) -> Int? {
        var opening = Substring(words[start])
        while let first = opening.first, openers.contains(first) {
            opening.removeFirst()
        }
        guard opening.first == "[" else { return nil }

        var content = ""
        for index in start..<min(words.count, start + longestSpan) {
            if TeleprompterLineBreak.isBreakToken(words[index]) {
                return nil
            }
            let part = index == start ? opening.dropFirst() : Substring(words[index])
            let close = part.firstIndex(of: "]")
            // A second opening bracket means the first was never closed.
            if part[..<(close ?? part.endIndex)].contains("[") {
                return nil
            }
            if let close {
                content += part[..<close]
                var rest = part[part.index(after: close)...]
                // "](" is a Markdown link.
                if rest.first == "(" {
                    return nil
                }
                if rest.hasPrefix("'s") || rest.hasPrefix("’s") {
                    rest = rest.dropFirst(2)
                }
                guard !rest.contains(where: { $0.isLetter || $0.isNumber }),
                      isPlaceholderContent(content[...])
                else {
                    return nil
                }
                return index
            }
            content += part + " "
        }
        return nil
    }
}
