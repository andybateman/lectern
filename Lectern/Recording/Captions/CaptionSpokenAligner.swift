//
//  CaptionSpokenAligner.swift
//  Lectern
//
//  Captions for the English model, which hears well enough to be believed: they
//  say what was said. A word takes the script's form where it is the same word,
//  so the script still decides spelling, capitals and punctuation, but where the
//  speaker left the script the captions leave it too.
//
//  The built-in model garbles and drops words, so its captions lean on the
//  script instead; that is the rest of CaptionAligner.
//

import Foundation

nonisolated extension CaptionAligner {
    static func spokenCaptionWords(
        spoken: [CaptionSpokenWord],
        script: [CaptionScriptWord],
        voice: CaptionVoiceActivity,
        fillers: [CaptionSpokenWord] = [],
        placeholders: [CaptionScriptPlaceholder] = []
    ) -> [CaptionWord] {
        SpokenResolver(
            spoken: spoken,
            script: script,
            voice: voice,
            fillers: fillers,
            placeholders: placeholders
        ).captionWords()
    }
}

private nonisolated struct SpokenResolver {
    let spoken: [CaptionSpokenWord]
    let script: [CaptionScriptWord]
    let voice: CaptionVoiceActivity
    /// Left out of `spoken`, but their sound is still theirs.
    let fillers: [CaptionSpokenWord]
    let placeholders: [CaptionScriptPlaceholder]

    /// Less unaccounted sound than this and an unheard word was not said. A gap
    /// shorter than a quarter of a second still counts as sound, so the limit
    /// has to be longer than that.
    private static let leastUnheardSound = 0.3
    /// A missed word sits beside the words that were heard. Sound further from
    /// them than this is a noise.
    private static let unheardReach = 1.0
    /// At the very start and end only the sentence in progress is restored, and
    /// not more than this many words of it.
    private static let longestEdgeSentence = 40
    /// A name or a number may be heard as a few words, but not as many more.
    private static let longestRewritten = 5

    /// Signs the script writes where the speaker says a word.
    private static let spokenSigns: [(sign: Character, words: Set<String>)] = [
        ("%", ["percent"]), ("$", ["dollars", "dollar"]), ("£", ["pounds", "pound"]),
        ("€", ["euros", "euro"]), ("&", ["and"])
    ]

    private struct Output {
        var word: CaptionWord
        /// The word as it was heard, if it was.
        var heard: CaptionSpokenWord?
        var scriptIndex: Int?
    }

    func captionWords() -> [CaptionWord] {
        guard !script.isEmpty else {
            return harmonisingCase(spoken.map { output(heard: $0) })
        }

        let columns = CaptionAligner.alignmentColumns(spoken: spoken, script: script)
        let resolver = CaptionAligner.Resolver(columns: columns, spoken: spoken, script: script, voice: voice)
        let anchors = resolver.trustedAnchors()
        guard anchors.contains(true) else {
            // Nothing in the recording matched the script.
            return harmonisingCase(spoken.map { output(heard: $0) })
        }
        let rate = resolver.speakingRate(anchors: anchors)

        /// Whether the pair is the script word, heard right or not.
        func isScriptWord(_ index: Int) -> Bool {
            let column = columns[index]
            guard let scriptIndex = column.script, let spokenIndex = column.spoken else { return false }
            if anchors[index], column.match == .exact { return true }

            // A name the model spelled its own way, beside words that are on
            // the script.
            let isBeside = anchors[index]
                || (index > 0 && anchors[index - 1])
                || (index + 1 < columns.count && anchors[index + 1])
            return isBeside && isName(scriptIndex)
                && sounds(spoken[spokenIndex].key, like: script[scriptIndex].key)
        }
        let isFixed = columns.indices.map(isScriptWord)
        let fills = CaptionAligner.placeholderFills(columns: columns, placeholders: placeholders)

        // The columns between two words that are certainly the script's, which
        // may be the script's words written another way.
        var rewritten: [Int: (range: Range<Int>, script: [Int], spoken: [Int])] = [:]
        var regionStart = 0
        for index in 0...columns.count where index == columns.count || isFixed[index] || fills[index] != nil {
            if regionStart < index {
                let region = columns[regionStart..<index]
                let scriptIndices = region.compactMap(\.script)
                let spokenIndices = region.compactMap(\.spoken)
                if isRewritten(scriptIndices, as: spokenIndices) {
                    rewritten[regionStart] = (regionStart..<index, scriptIndices, spokenIndices)
                }
            }
            regionStart = index + 1
        }

        var result: [Output] = []
        /// Script words not heard since the last word that was.
        var unheard: [Int] = []
        var hasHeardScript = false

        func restoreUnheard(before next: CaptionSpokenWord?) {
            defer { unheard = [] }
            var indices = unheard
            guard !indices.isEmpty else { return }

            if !hasHeardScript {
                // Only the sentence the speaker joined part way through.
                if let sentenceEnd = indices.lastIndex(where: { script[$0].endsSentence }) {
                    indices.removeSubrange(...sentenceEnd)
                }
                indices = Array(indices.suffix(Self.longestEdgeSentence))
            } else if next == nil {
                // Only the rest of the sentence they stopped in.
                if let previous = result.last(where: { $0.scriptIndex != nil })?.scriptIndex,
                   script[previous].endsSentence {
                    indices = []
                } else if let sentenceEnd = indices.firstIndex(where: { script[$0].endsSentence }) {
                    indices.removeSubrange((sentenceEnd + 1)...)
                }
                indices = Array(indices.prefix(Self.longestEdgeSentence))
            }
            guard !indices.isEmpty else { return }

            // The model drops a word now and then. The words were said if there
            // is sound for them that nothing else accounts for.
            let previousEnd = result.last?.word.end
            let nextStart = next.map { $0.start ?? $0.end }
            let units = indices.map { CaptionText.speechUnits(forKey: script[$0].key, isCJK: script[$0].isCJK) }
            let needed = units.reduce(0, +) * rate
            guard let sound = longestUnaccountedSound(after: previousEnd, before: nextStart),
                  sound.upperBound - sound.lowerBound >= max(Self.leastUnheardSound, needed * 0.6)
            else { return }

            let length = min(sound.upperBound - sound.lowerBound, needed)
            result += spread(indices, over: sound.lowerBound...(sound.lowerBound + length))
        }

        func append(_ new: Output, heard: CaptionSpokenWord) {
            restoreUnheard(before: heard)
            result.append(new)
        }

        var index = 0
        while index < columns.count {
            if let region = rewritten[index], let first = region.spoken.first, let last = region.spoken.last {
                restoreUnheard(before: spoken[first])
                let start = spoken[first].start ?? spoken[first].end
                var words = spread(region.script, over: start...max(start, spoken[last].end))
                words[0].heard = spoken[first]
                result += words
                hasHeardScript = true
                index = region.range.upperBound
                continue
            }

            let column = columns[index]
            if let spokenIndex = column.spoken {
                let heard = spoken[spokenIndex]
                if let number = fills[index] {
                    // Script words still to be placed stay on their side of the gap.
                    let later = unheard.filter { $0 >= placeholders[number].position }
                    unheard.removeAll { $0 >= placeholders[number].position }
                    var new = output(heard: heard)
                    new.word.placeholder = number
                    new.word.scriptParagraph = placeholders[number].paragraph
                    append(new, heard: heard)
                    unheard = later
                } else if isFixed[index], let scriptIndex = column.script {
                    append(output(script: scriptIndex, heard: heard), heard: heard)
                    hasHeardScript = true
                } else if let last = result.indices.last, let scriptIndex = result[last].scriptIndex,
                          unheard.isEmpty, isSaidSign(heard.key, in: script[scriptIndex].text) {
                    // "50%" is already on screen when "percent" is heard.
                    result[last].word.end = max(result[last].word.end, heard.end)
                } else {
                    // The speaker's own word, even where the script has another.
                    var new = output(heard: heard)
                    new.word.scriptParagraph = column.script.map { script[$0].paragraph }
                    append(new, heard: heard)
                }
            } else if let scriptIndex = column.script {
                unheard.append(scriptIndex)
            }
            index += 1
        }
        restoreUnheard(before: nil)

        return harmonisingCase(result)
    }

    private func output(heard: CaptionSpokenWord) -> Output {
        Output(word: CaptionAligner.captionWord(forSpoken: heard), heard: heard)
    }

    private func output(script index: Int, heard: CaptionSpokenWord) -> Output {
        var word = scriptWord(index, from: heard.start ?? heard.end, to: heard.end)
        word.hasMeasuredStart = heard.start != nil
        return Output(word: word, heard: heard, scriptIndex: index)
    }

    private func scriptWord(_ index: Int, from start: Double, to end: Double) -> CaptionWord {
        let word = script[index]
        return CaptionWord(
            text: word.text,
            isCJK: word.isCJK,
            start: start,
            end: end,
            endsSentence: word.endsSentence,
            endsClause: word.endsClause,
            isFromScript: true,
            hasMeasuredStart: true,
            scriptParagraph: word.paragraph,
            gapPunctuation: word.gapPunctuation
        )
    }

    /// Script words given the time in `range` in proportion to their lengths.
    private func spread(_ indices: [Int], over range: ClosedRange<Double>) -> [Output] {
        let units = indices.map { CaptionText.speechUnits(forKey: script[$0].key, isCJK: script[$0].isCJK) }
        let total = max(1, units.reduce(0, +))
        var used = 0.0
        return zip(indices, units).map { index, unit in
            let start = range.lowerBound + (range.upperBound - range.lowerBound) * used / total
            used += unit
            let end = range.lowerBound + (range.upperBound - range.lowerBound) * used / total
            return Output(word: scriptWord(index, from: start, to: end), scriptIndex: index)
        }
    }

    /// The longest stretch of sound with no word on it, close by the word
    /// before the gap or the one after it.
    private func longestUnaccountedSound(after previousEnd: Double?, before nextStart: Double?) -> ClosedRange<Double>? {
        let from = previousEnd ?? 0
        let until = nextStart ?? voice.duration
        guard until > from else { return nil }
        return CaptionSpeechCoverage
            .uncoveredVoice(words: fillers, voice: voice, within: from...until)
            .filter { sound in
                (previousEnd != nil && sound.lowerBound - from <= Self.unheardReach)
                    || (nextStart != nil && until - sound.upperBound <= Self.unheardReach)
            }
            .max { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }
    }

    // MARK: - Same words

    /// An acronym, or a capital where the script's sentence does not call for one.
    private func isName(_ index: Int) -> Bool {
        let word = script[index]
        let letters = word.text.filter(\.isLetter)
        guard !word.isCJK, letters.first?.isUppercase == true else { return false }
        if letters.count >= 2, letters == letters.uppercased() { return true }
        return word.key.utf8.count >= 3 && index > 0 && !script[index - 1].endsSentence
    }

    private func sounds(_ heard: String, like written: String) -> Bool {
        CaptionSoundKey(heard).soundsLike(CaptionSoundKey(written))
            || CaptionText.similarity(heard, written) >= 0.5
    }

    private func isSaidSign(_ key: String, in text: String) -> Bool {
        Self.spokenSigns.contains { text.contains($0.sign) && $0.words.contains(key) }
    }

    /// Whether the stretch heard is the script's stretch written another way:
    /// joined up differently ("set up"), a number as words, or a name in pieces.
    private func isRewritten(_ scriptIndices: [Int], as spokenIndices: [Int]) -> Bool {
        guard !scriptIndices.isEmpty, !spokenIndices.isEmpty,
              scriptIndices.count <= Self.longestRewritten, spokenIndices.count <= Self.longestRewritten + 3
        else { return false }

        let written = scriptIndices.map { script[$0].key }
        let heard = spokenIndices.map { spoken[$0].key }
        if written.joined() == heard.joined() { return true }

        let hasDigit = (written + heard).contains { $0.contains(where: \.isNumber) }
        if hasDigit {
            let signs = scriptIndices.flatMap { index in
                Self.spokenSigns.filter { script[index].text.contains($0.sign) }.compactMap { $0.words.first }
            }
            let writtenForms = Self.inWords(written + signs)
            if !writtenForms.isDisjoint(with: Self.inWords(heard)) { return true }
        }

        return scriptIndices.allSatisfy(isName)
            && spokenIndices.count > scriptIndices.count
            && CaptionText.similarity(written.joined(), heard.joined()) >= 0.5
    }

    private static let spellOut: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: "en_GB")
        return formatter
    }()

    /// The ways of saying a run of keys with any digits written out, "and" left
    /// out. A year can be said in two halves.
    private static func inWords(_ keys: [String]) -> Set<String> {
        func words(_ number: Int) -> String {
            (spellOut.string(from: NSNumber(value: number)) ?? "")
                .split { !$0.isLetter }
                .filter { $0 != "and" }
                .joined()
        }

        var forms: Set<String> = [""]
        for key in keys where key != "and" {
            var ways = [key]
            if let number = Int(key) {
                ways = [words(number)]
                if (1_100...2_999).contains(number), number % 100 >= 10 {
                    ways.append(words(number / 100) + words(number % 100))
                }
            }
            forms = Set(forms.flatMap { form in ways.map { form + $0 } })
        }
        return forms
    }

    // MARK: - Case

    /// Makes capitals and apostrophes agree where recognised and script words
    /// meet.
    private func harmonisingCase(_ outputs: [Output]) -> [CaptionWord] {
        let scriptCurls = script.contains { $0.text.contains("’") }
        var words: [CaptionWord] = []
        for item in outputs {
            var word = item.word
            var beginsSentence = words.last?.endsSentence ?? true
            // The word before a gap is marked as ending the sentence that the
            // words said in the gap in fact carry on.
            if let number = word.placeholder, let last = words.last, last.placeholder != number {
                beginsSentence = CaptionText.punctuationFlags(for: last.text).endsSentence
            }
            if scriptCurls, item.scriptIndex == nil {
                word.text = word.text.replacingOccurrences(of: "'", with: "’")
            }

            if let index = item.scriptIndex {
                // A script sentence now carried on from words of the speaker's
                // own, where the model heard no capital.
                let beganScriptSentence = index == 0 || script[index - 1].endsSentence
                if !beginsSentence, beganScriptSentence, let heard = item.heard, !heard.startsSentence,
                   heard.text.first?.isLowercase == true {
                    word.text = Self.lowercasingFirst(word.text)
                }
            } else if let heard = item.heard {
                if beginsSentence {
                    word.text = Self.capitalisingFirst(word.text)
                } else if heard.startsSentence {
                    word.text = Self.lowercasingFirst(word.text)
                }
            }
            words.append(word)
        }
        return words
    }

    private static func capitalisingFirst(_ text: String) -> String {
        guard let first = text.firstIndex(where: \.isLetter) else { return text }
        return text.replacingCharacters(in: first...first, with: text[first].uppercased())
    }

    /// "I" and acronyms keep their capitals.
    private static func lowercasingFirst(_ text: String) -> String {
        guard let first = text.firstIndex(where: \.isLetter) else { return text }
        let word = text[first...].prefix { $0.isLetter }
        if word == "I" || (word.count > 1 && word.dropFirst().contains(where: \.isUppercase)) {
            return text
        }
        return text.replacingCharacters(in: first...first, with: text[first].lowercased())
    }
}
