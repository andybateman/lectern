//
//  CaptionTokenWords.swift
//  Lectern
//
//  Joins the timed tokens of the Parakeet model into words. A token that
//  begins with a space starts a word, the rest carry on the word before, and
//  punctuation comes as tokens of its own. Before a number the space is a token
//  of its own too, as digits never carry one.
//

import Foundation

nonisolated struct CaptionTimedToken: Equatable, Sendable {
    var text: String
    /// Seconds from the start of the audio.
    var start: Double
    var duration: Double
    var logProbability: Double
}

nonisolated enum CaptionTokenWords {
    private static let assumedDuration = 0.08

    private struct Word {
        var text: String
        var start: Double
        var end: Double
        var logProbabilities: [Double]
    }

    /// The words of audio decoded as one piece.
    static func words(from tokens: [CaptionTimedToken]) -> [CaptionSpokenWord] {
        words(fromPieces: [tokens])
    }

    /// The words of audio decoded in several pieces, in order. No word runs
    /// from one piece into the next.
    static func words(fromPieces pieces: [[CaptionTimedToken]]) -> [CaptionSpokenWord] {
        var words: [Word] = []

        for tokens in pieces {
            let firstOfPiece = words.count
            // Punctuation that opens a word, waiting for the word.
            var opening = ""
            // A space that came as a token of its own.
            var followsSpace = false

            for (index, token) in tokens.enumerated() {
                var opensWord = token.text.hasPrefix(" ") || token.text.hasPrefix("▁")
                let body = token.text
                    .replacingOccurrences(of: "▁", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                guard !body.isEmpty else {
                    followsSpace = followsSpace || opensWord
                    continue
                }
                opensWord = opensWord || followsSpace
                followsSpace = false

                guard body.contains(where: { $0.isLetter || $0.isNumber }) else {
                    // Punctuation joins the text but takes no time.
                    if opensWord {
                        opening += body
                    } else if !opening.isEmpty {
                        opening += body
                    } else if words.count > firstOfPiece {
                        words[words.count - 1].text += body
                    }
                    continue
                }

                var end = token.start + token.duration
                if token.duration <= 0 {
                    let next = index + 1 < tokens.count ? tokens[index + 1].start : token.start
                    end = next > token.start ? next : token.start + assumedDuration
                }

                // "£" then "50" is one word, whether or not the number has a space.
                if opensWord || !opening.isEmpty || words.count == firstOfPiece {
                    words.append(Word(
                        text: opening + body,
                        start: token.start,
                        end: end,
                        logProbabilities: [token.logProbability]
                    ))
                    opening = ""
                } else {
                    words[words.count - 1].text += body
                    words[words.count - 1].end = end
                    words[words.count - 1].logProbabilities.append(token.logProbability)
                }
            }
        }

        var startsSentence = true
        return words.compactMap { word in
            let key = CaptionText.key(for: word.text)
            guard !key.isEmpty else { return nil }
            let mean = word.logProbabilities.reduce(0, +) / Double(word.logProbabilities.count)
            let isCapital = word.text.first(where: { $0.isLetter })?.isUppercase == true
            let spoken = CaptionSpokenWord(
                text: word.text,
                key: key,
                isCJK: word.text.unicodeScalars.contains { $0.isCJK },
                end: word.end,
                start: word.start,
                confidence: min(1, exp(mean)),
                startsSentence: startsSentence && isCapital
            )
            startsSentence = CaptionText.punctuationFlags(for: word.text).endsSentence
            return spoken
        }
    }
}
