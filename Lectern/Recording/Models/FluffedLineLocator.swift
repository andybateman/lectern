//
//  FluffedLineLocator.swift
//  Lectern
//
//  Turns the marks of a take into stretches to cut. The line was said again
//  after each mark, so what goes is from the first time its opening words were
//  said to the next. Both ends are put in a pause where there is one, never
//  straight on a word time.
//
//  A cut that rests on a pause at both ends and on the script starts switched
//  on. Anything less sure is offered switched off.
//

import Foundation

nonisolated struct FluffProposal: Equatable, Sendable, Identifiable {
    var mark: RecordingTakeMark
    var removal: RecordingEditRemoval?
    /// Why there is no cut to offer.
    var problem: String?

    var id: UUID { mark.id }
}

nonisolated enum FluffedLineLocator {
    /// How long after a mark the line may be started again.
    private static let longestWait = 15.0
    /// How long before the second saying the first may lie.
    private static let longestReach = 30.0
    private static let shortestCut = 0.3
    private static let longestCut = 60.0

    private struct Heard {
        var text: String
        var key: String
        var sound: CaptionSoundKey
        var start: Double
        var end: Double

        var middle: Double { (start + end) / 2 }
    }

    private struct Written {
        var key: String
        var sound: CaptionSoundKey
    }

    /// The same line, said twice.
    private struct Repeat {
        /// The first word of the first saying, and of the second.
        var first: Int
        var again: Int
        var followsScript: Bool
    }

    private struct Take {
        /// Fillers aside, which are in `all`.
        var words: [Heard]
        var all: [Heard]
        var script: [Written]
        var voice: CaptionVoiceActivity
    }

    static func proposals(
        marks: [RecordingTakeMark],
        analysis: RecordingTakeAnalysis,
        script: [CaptionScriptWord]
    ) -> [FluffProposal] {
        let offset = analysis.audioStart
        let voice = CaptionVoiceActivity(
            intervals: analysis.voice.intervals.map { ($0.lowerBound + offset)...($0.upperBound + offset) },
            duration: analysis.voice.duration + offset
        )
        let words = analysis.words.map { word in
            var next = word
            next.end += offset
            next.start = word.start.map { $0 + offset }
            return next
        }
        return proposals(marks: marks, words: words, voice: voice, script: script)
    }

    /// - Parameters:
    ///   - words: What was heard, timed in seconds of the recording.
    ///   - voice: Where the sound is, on the same clock.
    ///   - script: Empty when none was saved with the take.
    static func proposals(
        marks: [RecordingTakeMark],
        words: [CaptionSpokenWord],
        voice: CaptionVoiceActivity,
        script: [CaptionScriptWord]
    ) -> [FluffProposal] {
        var previousEnd = 0.0
        var all: [Heard] = []
        for word in words where !word.key.isEmpty {
            let start = word.start ?? min(word.end, max(previousEnd, word.end - 0.3))
            previousEnd = word.end
            all.append(Heard(
                text: word.text,
                key: word.key,
                sound: CaptionSoundKey(word.key),
                start: start,
                end: word.end
            ))
        }
        let take = Take(
            words: all.filter { !CaptionFiller.isFiller($0.key) },
            all: all,
            script: script.map { Written(key: $0.key, sound: CaptionSoundKey($0.key)) },
            voice: voice
        )

        var floor = 0.0
        return marks.sorted { $0.time < $1.time }.map { mark in
            let proposal = propose(for: mark, in: take, after: floor)
            floor = proposal.removal?.endTime ?? floor
            return proposal
        }
    }

    private static func propose(for mark: RecordingTakeMark, in take: Take, after floor: Double) -> FluffProposal {
        func problem(_ text: String) -> FluffProposal {
            FluffProposal(mark: mark, problem: text)
        }
        guard mark.time > floor else {
            return problem("The cut before this one already covers it.")
        }
        guard let found = findRepeat(for: mark, in: take, after: floor) else {
            return problem("Nothing said again was found after this mark.")
        }

        let first = onset(of: found.first, in: take, nearEstimate: true)
        let again = onset(of: found.again, in: take, nearEstimate: false)
        let lead = max(0, min(0.15, silence(before: first.time, in: take) / 2, silence(before: again.time, in: take) / 2))
        let start = max(0, first.time - lead)
        let end = again.time - lead

        guard start >= floor - 0.001, end - start >= shortestCut, end - start <= longestCut else {
            return problem("The line to cut could not be placed.")
        }

        let sure = found.followsScript && first.isInPause && again.isInPause
        let removed = take.all.filter { $0.middle >= start && $0.middle < end }
        return FluffProposal(
            mark: mark,
            removal: RecordingEditRemoval(
                startTime: start,
                endTime: end,
                reason: .fluffedLine,
                isEnabled: sure,
                confidence: sure ? .high : .low,
                isUserAdjusted: false,
                note: removed.map(\.text).joined(separator: " "),
                markID: mark.id
            )
        )
    }

    // MARK: Finding the two sayings

    private static func findRepeat(for mark: RecordingTakeMark, in take: Take, after floor: Double) -> Repeat? {
        let sentences = scriptPositions(of: mark.sentence, in: take.script)
        func isNearSentence(_ position: Int) -> Bool {
            sentences.contains { (0...2).contains(position - $0) }
        }

        let slack = mark.timeSource == .media ? 0.25 : 1.0
        var found = scripted(from: mark.time - slack, mark: mark, sentences: sentences, in: take, after: floor)

        // Pressed after starting again: look a little further back for the
        // start of the sentence the prompter went to.
        if !sentences.isEmpty, found.map({ !isNearSentence($0.position) }) ?? true,
           let late = scripted(from: mark.time - 4, mark: mark, sentences: sentences, in: take, after: floor),
           isNearSentence(late.position) {
            found = late
        }
        return found?.match ?? unscripted(from: mark.time - slack, mark: mark, in: take, after: floor)
    }

    /// The places in the script where the marked sentence starts.
    private static func scriptPositions(of sentence: String?, in script: [Written]) -> [Int] {
        guard let sentence else { return [] }
        let opening = CaptionText.scriptWords(from: sentence).prefix(3).map(\.key)
        guard !opening.isEmpty, script.count >= opening.count else { return [] }
        return (0...(script.count - opening.count)).filter { start in
            opening.indices.allSatisfy { script[start + $0].key == opening[$0] }
        }
    }

    /// The first words after `time` that follow the script and had been said
    /// before.
    private static func scripted(
        from time: Double,
        mark: RecordingTakeMark,
        sentences: [Int],
        in take: Take,
        after floor: Double
    ) -> (match: Repeat, position: Int)? {
        guard !take.script.isEmpty else { return nil }

        for again in candidates(from: time, until: mark.time + longestWait, in: take, after: floor) {
            let positions = take.script.indices.filter { isRun(at: again, scriptAt: $0, before: take.words.count, in: take) }
            let nearestFirst = positions.sorted { one, other in
                let distance = { (position: Int) in sentences.map { abs(position - $0) }.min() ?? 0 }
                return distance(one) < distance(other)
            }
            for position in nearestFirst {
                guard let first = firstSaying(of: position, before: again, sentences: sentences, in: take, after: floor)
                else { continue }
                return (Repeat(first: first, again: again, followsScript: true), position)
            }
        }
        return nil
    }

    /// Where the script from `position` was said before the word at `again`.
    private static func firstSaying(
        of position: Int,
        before again: Int,
        sentences: [Int],
        in take: Take,
        after floor: Double
    ) -> Int? {
        let earliest = max(floor, take.words[again].start - longestReach)
        let sentence = sentences.first { (1...2).contains(position - $0) } ?? position

        // The first word or two of the first attempt may have been misheard.
        for skipped in 0...2 where position + skipped < take.script.count {
            let said = (0..<again).filter { index in
                take.words[index].start >= earliest - 0.001
                    && (isRun(at: index, scriptAt: position + skipped, before: again, in: take)
                        // Broken off after one word.
                        || (index == again - 1 && take.words[index].key == take.script[position + skipped].key))
            }
            guard var first = said.last else { continue }

            // An earlier saying belongs to the same fluff, unless the speaker
            // had got past the sentence before this one in between.
            for index in said.dropLast().reversed() {
                let between = take.words[index..<first]
                if sentence > 0, between.contains(where: { matches($0, take.script[sentence - 1]) }) { break }
                first = index
            }

            // Back over the words that were missed, within the same breath.
            var missed = skipped + position - sentence
            while missed > 0, first > 0, take.words[first - 1].start >= earliest,
                  take.voice.interval(containing: take.words[first - 1].middle)
                  == take.voice.interval(containing: take.words[first].middle),
                  sentence == 0 || !matches(take.words[first - 1], take.script[sentence - 1]) {
                first -= 1
                missed -= 1
            }
            return first
        }
        return nil
    }

    /// With no script to go by: words that open a stretch of sound after the
    /// mark and were said before it, two of the first three at least.
    private static func unscripted(
        from time: Double,
        mark: RecordingTakeMark,
        in take: Take,
        after floor: Double
    ) -> Repeat? {
        for again in candidates(from: time, until: mark.time + longestWait, in: take, after: floor)
            where onset(of: again, in: take, nearEstimate: false).isInPause {
            let earliest = max(floor, take.words[again].start - longestReach)
            let said = (0..<again).last { index in
                guard take.words[index].start >= earliest else { return false }
                let alike = (0..<3).filter { step in
                    index + step < again && again + step < take.words.count
                        && matches(take.words[index + step], take.words[again + step])
                }
                return alike.count >= 2
            }
            if let said {
                return Repeat(first: said, again: again, followsScript: false)
            }
        }
        return nil
    }

    private static func candidates(from time: Double, until: Double, in take: Take, after floor: Double) -> [Int] {
        let after = take.words.indices.filter { take.words[$0].end > time && take.words[$0].start >= floor }
        return after.prefix(20).filter { take.words[$0].start <= until }
    }

    /// Two words in a row as the script has them, or one long one exactly.
    private static func isRun(at index: Int, scriptAt position: Int, before limit: Int, in take: Take) -> Bool {
        let word = take.words[index]
        let written = take.script[position]
        if word.key == written.key, written.key.count >= 5 { return true }

        return matches(word, written)
            && index + 1 < limit
            && position + 1 < take.script.count
            && matches(take.words[index + 1], take.script[position + 1])
    }

    private static func matches(_ word: Heard, _ written: Written) -> Bool {
        word.key == written.key || word.sound.soundsLike(written.sound)
    }

    private static func matches(_ word: Heard, _ other: Heard) -> Bool {
        word.key == other.key || word.sound.soundsLike(other.sound)
    }

    // MARK: Placing the ends

    /// Where the saying that starts with a word begins: the start of its
    /// stretch of sound, unless other words come before it there.
    ///
    /// - Parameter nearEstimate: Whether only a start close to the word counts,
    ///   which allows for a word the model did not hear at all.
    private static func onset(of index: Int, in take: Take, nearEstimate: Bool) -> (time: Double, isInPause: Bool) {
        let word = take.words[index]
        let sound: ClosedRange<Double>?
        if nearEstimate {
            sound = take.voice.intervals
                .filter { $0.lowerBound >= word.start - 0.8 && $0.lowerBound <= word.start + 0.3 }
                .min { abs($0.lowerBound - word.start) < abs($1.lowerBound - word.start) }
        } else {
            sound = take.voice.interval(containing: word.middle)
        }

        if let sound, !take.all.contains(where: { $0.start < word.start && $0.middle > sound.lowerBound }) {
            return (sound.lowerBound, true)
        }
        return (max(0, word.start - 0.05), false)
    }

    private static func silence(before time: Double, in take: Take) -> Double {
        if let sound = take.voice.interval(containing: time), time > sound.lowerBound + 0.001 {
            return 0
        }
        return time - (take.voice.lastInterval(endingBy: time)?.upperBound ?? 0)
    }
}
