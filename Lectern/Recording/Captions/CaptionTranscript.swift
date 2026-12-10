//
//  CaptionTranscript.swift
//  Lectern
//
//  The words of a captioned export as plain text: no timestamps, one line to a
//  paragraph. A script's own paragraphs are kept. Without any, breaks come
//  from pauses and from the length of a paragraph.
//

import Foundation

nonisolated enum CaptionTranscript {
    /// A pause this long after a sentence starts a new paragraph.
    static let sentencePause = 2.0
    /// Speech with no sentence marks breaks at a shorter pause.
    static let unscriptedPause = 1.2
    static let maximumSentences = 5
    static let maximumCharacters = 600

    static func url(forVideoAt videoURL: URL) -> URL {
        videoURL.deletingPathExtension().appendingPathExtension("txt")
    }

    static func text(from words: [CaptionWord]) -> String {
        let paragraphs = paragraphs(of: words.filter { !$0.text.isEmpty })
        guard !paragraphs.isEmpty else { return "" }
        return paragraphs.map(line(for:)).joined(separator: "\n\n") + "\n"
    }

    private static func paragraphs(of words: [CaptionWord]) -> [[CaptionWord]] {
        let followsScript = words.contains { ($0.scriptParagraph ?? 0) > 0 }
        var paragraphs: [[CaptionWord]] = []
        var current: [CaptionWord] = []
        var scriptParagraph = 0
        var sentences = 0
        var characters = 0

        for word in words {
            if let previous = current.last {
                let startsNew: Bool
                if followsScript {
                    startsNew = word.scriptParagraph.map { $0 > scriptParagraph } ?? false
                } else {
                    let gap = word.start - previous.end
                    let isLong = sentences >= maximumSentences || characters >= maximumCharacters
                    startsNew = (previous.endsSentence && (gap >= sentencePause || isLong))
                        || (!previous.isFromScript && !word.isFromScript && gap >= unscriptedPause)
                }
                if startsNew {
                    paragraphs.append(current)
                    current = []
                    sentences = 0
                    characters = 0
                }
            }

            current.append(word)
            scriptParagraph = max(scriptParagraph, word.scriptParagraph ?? 0)
            sentences += word.endsSentence ? 1 : 0
            characters += word.text.count + 1
        }

        if !current.isEmpty {
            paragraphs.append(current)
        }
        return paragraphs
    }

    /// Words the speaker added get a capital at the start of a paragraph and a
    /// full stop at its end, if they came with neither. Nothing else is made up.
    private static func line(for words: [CaptionWord]) -> String {
        var line = ""
        var previous: CaptionWord?
        for word in words {
            if let previous, CaptionText.needsSpace(between: previous, and: word) {
                line += " "
            }
            line += word.text
            previous = word
        }

        if let first = words.first, !first.isFromScript {
            line = line.prefix(1).uppercased() + line.dropFirst()
        }
        if let last = words.last, !last.isFromScript, !last.endsSentence,
           line.last?.isLetter == true || line.last?.isNumber == true {
            line += last.isCJK ? "。" : "."
        }
        return line
    }
}
