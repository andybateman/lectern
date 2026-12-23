//
//  CoachingScriptMatch.swift
//  Lectern
//
//  How the take went against the script it was read from: which sentences
//  were said as written, which were changed, which were not said, and which
//  were read more than once. The words are lined up with the script by
//  `CaptionAligner`, as captions do; a sentence is judged by the share of its
//  words that were said.
//
//  The saved script holds the page that was read and every page after it, so
//  a sentence the speaker never got to is not a skipped one. The card works
//  that out from the shares and the thresholds; this only measures.
//

import Foundation

/// A line said more than once, or a line started and left: what was said and
/// where, in seconds of the recording.
nonisolated struct CoachingEarlierAttempt: Equatable, Sendable {
    var start: Double
    var end: Double
    var text: String
}

nonisolated enum CoachingScriptMatch {
    /// How many words of what was said instead are kept.
    static let saidInsteadWords = 8
    /// The last sentence of the script is a key line when this much of it was said.
    static let closingLineSaidShare = 0.5

    /// One sentence of the script.
    struct ScriptSentence: Equatable {
        var opening: String
        var keys: [String]
    }

    /// Where a name, or another fill-in, was said.
    struct NameSpan: Equatable {
        var label: String
        var isBlank: Bool
        /// The words said for it, as places among the words heard. Nil if it was not found.
        var words: Range<Int>?
    }

    struct Result: Equatable {
        /// Runs of the words said, one for each sentence of the script that they matched.
        var runs: [Range<Int>]
        /// The sentence of the script each run is, in the same order.
        var runSentences: [Int] = []
        var lines: [CoachingLine]
        /// Earlier attempts that no line of the script could be found for.
        var unplacedAttempts: Int
        var names: [NameSpan] = []
        /// The sentences that are key lines, and why.
        var keyLines: [Int: String] = [:]
    }

    /// A sentence of the script while it is being gathered.
    private struct Building {
        var opening: [String] = []
        var keys: [String] = []
        var words: [Int] = []
    }

    // MARK: The script's sentences

    /// The sentences of the script, which end where the script says or a
    /// paragraph does, and the sentence each script word is in.
    static func sentences(of script: [CaptionScriptWord]) -> (sentences: [ScriptSentence], ofWord: [Int?]) {
        var sentences: [ScriptSentence] = []
        var ofWord = [Int?](repeating: nil, count: script.count)
        var current = Building()
        var paragraph = script.first?.paragraph ?? 0

        func finish() {
            guard !current.keys.isEmpty else { return }
            for word in current.words { ofWord[word] = sentences.count }
            sentences.append(ScriptSentence(opening: current.opening.joined(separator: " "), keys: current.keys))
            current = Building()
        }

        for (index, word) in script.enumerated() {
            if word.paragraph != paragraph {
                finish()
                paragraph = word.paragraph
            }
            guard !word.key.isEmpty else { continue }
            current.words.append(index)
            current.keys.append(word.key)
            if current.opening.count < CoachingMeasures.openingWords { current.opening.append(word.text) }
            if word.endsSentence { finish() }
        }
        finish()
        return (sentences, ofWord)
    }

    // MARK: Matching

    /// Lines the words up with the script. `spoken` and `heard` are the same
    /// words, in the same order, without the ums.
    static func match(
        spoken: [CaptionSpokenWord],
        heard: [CoachingHeardWord],
        script: [CaptionScriptWord],
        attempts: [CoachingEarlierAttempt],
        placeholders: [CaptionScriptPlaceholder] = [],
        fills: [CoachingFills.Fill] = []
    ) -> Result {
        let (sentences, ofWord) = sentences(of: script)
        guard !sentences.isEmpty else { return Result(runs: [], lines: [], unplacedAttempts: attempts.count) }

        var matched = [Int](repeating: 0, count: sentences.count)
        var said = [[String]](repeating: [], count: sentences.count)
        var sentenceOfSpoken = [Int?](repeating: nil, count: spoken.count)
        var current: Int?

        let columns = CaptionAligner.alignmentColumns(spoken: spoken, script: script)
        for column in columns {
            let sentence = column.script.flatMap { ofWord[$0] }
            if let sentence { current = sentence }
            guard let index = column.spoken else { continue }
            if column.isMatch, let sentence {
                matched[sentence] += 1
                sentenceOfSpoken[index] = sentence
            } else if let owner = sentence ?? current {
                said[owner].append(heard[index].plain)
            }
        }

        // The line said next after an attempt is the likeliest one it was an attempt at.
        let saidNext: (Double) -> Int? = { time in
            heard.indices.first { heard[$0].start >= time - 0.05 && sentenceOfSpoken[$0] != nil }.flatMap { sentenceOfSpoken[$0] }
        }
        let attributed = attribute(attempts, to: sentences, saidNext: saidNext)
        let lines = sentences.indices.map { index in
            CoachingLine(
                index: index,
                opening: sentences[index].opening,
                wordCount: sentences[index].keys.count,
                share: Double(min(matched[index], sentences[index].keys.count)) / Double(sentences[index].keys.count),
                saidInstead: said[index].prefix(saidInsteadWords).joined(separator: " "),
                earlierAttempts: attributed.counts[index, default: 0]
            )
        }
        let found = names(columns: columns, script: script, ofWord: ofWord, placeholders: placeholders, fills: fills)
        var keyLines = found.keyLines
        // The last sentence of the script is a key line if at least half of it was said.
        let (runRanges, runSentences) = runs(of: sentenceOfSpoken)
        if let last = sentences.indices.last, lines[last].share >= closingLineSaidShare, keyLines[last] == nil {
            keyLines[last] = CoachingSentence.KeyLine.closing
        }
        return Result(
            runs: runRanges,
            runSentences: runSentences,
            lines: lines,
            unplacedAttempts: attributed.unplaced,
            names: found.spans,
            keyLines: keyLines
        )
    }

    // MARK: Names

    /// Where each fill-in was said, and the sentence of the script it belongs to.
    /// A fill is found by its words in the saved script, the first time they
    /// appear after the one before. A gap left blank is found by where the
    /// script had it, and what was said there.
    private static func names(
        columns: [CaptionAligner.Column],
        script: [CaptionScriptWord],
        ofWord: [Int?],
        placeholders: [CaptionScriptPlaceholder],
        fills: [CoachingFills.Fill]
    ) -> (spans: [NameSpan], keyLines: [Int: String]) {
        var spans: [NameSpan] = []
        var keyLines: [Int: String] = [:]

        let positions = script.indices.filter { !script[$0].key.isEmpty }
        var searchFrom = 0
        for fill in fills {
            let keys = CaptionText.scriptWords(from: fill.value).map(\.key).filter { !$0.isEmpty }
            var span = NameSpan(label: fill.label, isBlank: false, words: nil)
            if let at = firstRun(of: keys, in: positions.map { script[$0].key }, from: searchFrom) {
                searchFrom = at + keys.count
                let first = positions[at]
                let last = positions[at + keys.count - 1]
                if let sentence = ofWord[first] { keyLines[sentence] = CoachingSentence.KeyLine.fill }
                let said = columns.compactMap { column -> Int? in
                    guard let word = column.script, word >= first, word <= last else { return nil }
                    return column.spoken
                }
                if let low = said.min(), let high = said.max() { span.words = low..<(high + 1) }
            }
            spans.append(span)
        }

        let readFills = CaptionAligner.placeholderFills(columns: columns, placeholders: placeholders)
        for (number, placeholder) in placeholders.enumerated() {
            var span = NameSpan(label: "", isBlank: true, words: nil)
            let said = readFills.filter { $0.value == number }.compactMap { columns[$0.key].spoken }
            if let low = said.min(), let high = said.max() { span.words = low..<(high + 1) }
            spans.append(span)

            // A gap that closes a sentence sits before the next sentence's first word.
            func sentenceOfWord(_ index: Int) -> Int? {
                ofWord.indices.contains(index) ? ofWord[index] : nil
            }
            let before = placeholder.position - 1
            let sentence: Int?
            if script.indices.contains(before), !script[before].endsSentence {
                sentence = sentenceOfWord(before)
            } else {
                sentence = sentenceOfWord(placeholder.position) ?? sentenceOfWord(before)
            }
            if let sentence, keyLines[sentence] == nil { keyLines[sentence] = CoachingSentence.KeyLine.blank }
        }
        return (spans, keyLines)
    }

    /// Where `keys` first appear, one after another, at or after `from`.
    private static func firstRun(of keys: [String], in words: [String], from: Int) -> Int? {
        guard !keys.isEmpty, words.count >= keys.count else { return nil }
        var start = from
        while start + keys.count <= words.count {
            if Array(words[start..<(start + keys.count)]) == keys { return start }
            start += 1
        }
        return nil
    }

    /// The words that went with each sentence: an unmatched word goes with the
    /// sentence before it, and any at the start with the first one that was said.
    private static func runs(of sentenceOfSpoken: [Int?]) -> (ranges: [Range<Int>], sentences: [Int]) {
        var ids = sentenceOfSpoken
        var carry: Int?
        for index in ids.indices {
            if let id = ids[index] { carry = id } else { ids[index] = carry }
        }
        let first = ids.compactMap { $0 }.first ?? 0
        let filled = ids.map { $0 ?? first }

        var runs: [Range<Int>] = []
        var owners: [Int] = []
        var start = 0
        for index in filled.indices.dropFirst() where filled[index] != filled[index - 1] {
            runs.append(start..<index)
            owners.append(filled[start])
            start = index
        }
        if !filled.isEmpty {
            runs.append(start..<filled.count)
            owners.append(filled[start])
        }
        return (runs, owners)
    }

    // MARK: Earlier attempts

    private struct Candidate {
        var index: Int
        /// Words of the attempt found in order in the sentence.
        var score: Int
        var opens: Bool
        var isNext: Bool

        /// What decides between sentences: the words found, then the line said next, then the opening word.
        var rank: Int { score * 4 + (isNext ? 2 : 0) + (opens ? 1 : 0) }
    }

    /// Which sentence each earlier attempt was at. An attempt is words said from
    /// the start of a line, so the sentence it follows in order from its start
    /// furthest is the one, with a nudge towards the line said right after it.
    /// Fewer than two words in order, or less than half of the attempt, and no
    /// sentence is named.
    static func attribute(
        _ attempts: [CoachingEarlierAttempt],
        to sentences: [ScriptSentence],
        saidNext: (Double) -> Int? = { _ in nil }
    ) -> (counts: [Int: Int], unplaced: Int) {
        var counts: [Int: Int] = [:]
        var unplaced = 0
        for attempt in attempts {
            let keys = attempt.text.split(whereSeparator: \.isWhitespace)
                .map { CaptionText.key(for: String($0)) }
                .filter { !$0.isEmpty }
            var best: Candidate?
            let next = saidNext(attempt.end)
            for (index, sentence) in sentences.enumerated() {
                let candidate = Candidate(
                    index: index,
                    score: inOrder(keys, in: sentence.keys),
                    opens: keys.first == sentence.keys.first,
                    isNext: index == next
                )
                if candidate.rank > (best?.rank ?? 0) {
                    best = candidate
                }
            }
            if let best, best.score >= 2, best.score * 2 >= keys.count {
                counts[best.index, default: 0] += 1
            } else {
                unplaced += 1
            }
        }
        return (counts, unplaced)
    }

    /// How many of `keys` are found one after another in `sentence`.
    private static func inOrder(_ keys: [String], in sentence: [String]) -> Int {
        var position = 0
        var found = 0
        for key in keys {
            guard let hit = sentence[position...].firstIndex(of: key) else { continue }
            found += 1
            position = hit + 1
        }
        return found
    }
}
