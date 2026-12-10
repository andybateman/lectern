//
//  RetakeLocator.swift
//  Lectern
//
//  Finds the lines of the script that were read more than once in a take and
//  offers the earlier attempts as removals, so that the last good one remains.
//  Attempts are matched to the sentences of the script from the word times, so
//  no marker press is needed; one that was pressed still counts, as a sign
//  that an attempt was bad.
//
//  An attempt that starts at the opening of a sentence and follows it to the
//  end is complete. The last complete attempt not marked as fluffed is the
//  good one. Everything of that line before it goes, with whatever was said
//  between the attempts, up to the next attempt of any line. Ends sit in a
//  pause where there is one, never straight on a word time.
//
//  A removal starts on only when it is sure: both ends in a pause, the good
//  attempt well matched, little said between that matched nothing, and the end
//  where the line is said again. Anything less is offered switched off.
//

import Foundation

nonisolated enum RetakeLocator {
    /// A line read again this long after the last attempt is another reading.
    private static let longestReach = 120.0
    /// A gap in the middle of an attempt this long ends it.
    private static let longestGapInside = 2.5
    /// A 2 word start counts when the line starts again within this.
    private static let longestRestartWait = 3.0
    /// A mark pressed this soon after an attempt began was for the one before.
    private static let latePress = 1.5
    /// A mark belongs to an attempt up to this long after it ended.
    private static let markReach = 3.0
    private static let shortestCut = 0.3
    private static let longestCut = 60.0
    private static let shortestSentence = 3
    private static let completeShare = 0.8
    private static let sureShare = 0.9
    private static let mostStrayWords = 3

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

    private struct Sentence {
        var words: [Written]
        /// Said once in the script, long enough to tell.
        var isEligible: Bool
    }

    private struct Attempt {
        var sentence: Int
        /// Positions in the heard words, first to last matched.
        var first: Int
        var last: Int
        var matched: Int
        var reached: Int
        var mends: Int
        var length: Int
        var start: Double
        var end: Double
        var isBad = false
        var isLater = false
        /// Set on the attempt a chain keeps.
        var isGood = false

        var share: Double { Double(matched) / Double(max(length, 1)) }
        var isComplete: Bool { share >= RetakeLocator.completeShare && reached >= length - 2 }
    }

    /// How far a sentence was followed from a word.
    private struct Followed {
        var matched: Int
        var last: Int
        var reached: Int
        /// Words that had to be mended to follow the sentence.
        var mends: Int
    }

    private struct Take {
        var words: [Heard]
        var all: [Heard]
        var voice: CaptionVoiceActivity
        var sentences: [Sentence]
    }

    // MARK: Entry points

    /// - Parameters:
    ///   - marks: Where fluffs were marked, in seconds of the recording.
    ///   - existing: Removals already there. A suggestion that covers half or
    ///     more of itself with one is left out.
    static func proposals(
        analysis: RecordingTakeAnalysis,
        script: [CaptionScriptWord],
        marks: [RecordingTakeMark],
        existing: [RecordingEditRemoval] = []
    ) -> [RecordingEditRemoval] {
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
        return proposals(words: words, voice: voice, script: script, markTimes: marks.map(\.time), existing: existing)
    }

    /// - Parameters:
    ///   - words: What was heard, timed in seconds of the recording.
    ///   - voice: Where the sound is, on the same clock.
    ///   - markTimes: When a fluff was marked, on the same clock.
    static func proposals(
        words: [CaptionSpokenWord],
        voice: CaptionVoiceActivity,
        script: [CaptionScriptWord],
        markTimes: [Double] = [],
        existing: [RecordingEditRemoval] = []
    ) -> [RecordingEditRemoval] {
        let take = makeTake(words: words, voice: voice, script: script)
        guard !take.words.isEmpty, take.sentences.contains(where: \.isEligible) else { return [] }

        var attempts = qualified(scan(take))
        markChains(&attempts, markTimes: markTimes, in: take)

        var result: [RecordingEditRemoval] = []
        var index = 0
        while index < attempts.count {
            guard attempts[index].isBad else {
                index += 1
                continue
            }
            var end = index
            while end + 1 < attempts.count, attempts[end + 1].isBad { end += 1 }
            let boundary = end + 1 < attempts.count ? attempts[end + 1] : nil
            if let removal = removal(for: Array(attempts[index...end]), before: boundary, in: take),
               !isCovered(removal, by: existing) {
                result.append(removal)
            }
            index = end + 1
        }
        return result
    }

    // MARK: The take

    private static func makeTake(words: [CaptionSpokenWord], voice: CaptionVoiceActivity, script: [CaptionScriptWord]) -> Take {
        var previousEnd = 0.0
        var all: [Heard] = []
        for word in words where !word.key.isEmpty {
            let start = word.start ?? min(word.end, max(previousEnd, word.end - 0.3))
            previousEnd = word.end
            all.append(Heard(text: word.text, key: word.key, sound: CaptionSoundKey(word.key), start: start, end: word.end))
        }

        // Sentences end where the script says so, or where a paragraph does.
        var sentences: [[Written]] = []
        var current: [Written] = []
        var paragraph = script.first?.paragraph ?? 0
        for word in script {
            if word.paragraph != paragraph, !current.isEmpty {
                sentences.append(current)
                current = []
            }
            paragraph = word.paragraph
            guard !word.key.isEmpty else { continue }
            current.append(Written(key: word.key, sound: CaptionSoundKey(word.key)))
            if word.endsSentence {
                sentences.append(current)
                current = []
            }
        }
        if !current.isEmpty { sentences.append(current) }

        var seen: [String: Int] = [:]
        for sentence in sentences {
            seen[sentence.map(\.key).joined(separator: " "), default: 0] += 1
        }
        return Take(
            words: all.filter { !CaptionFiller.isFiller($0.key) },
            all: all,
            voice: voice,
            sentences: sentences.map {
                Sentence(
                    words: $0,
                    isEligible: $0.count >= shortestSentence && seen[$0.map(\.key).joined(separator: " ")] == 1
                )
            }
        )
    }

    private static func matches(_ word: Heard, _ written: Written) -> Bool {
        word.key == written.key || word.sound.soundsLike(written.sound)
    }

    // MARK: Finding the attempts

    /// Follows a sentence from `scriptStart` through the words from `first`,
    /// mending one wrong word, one word left out and one extra word at a time.
    private static func follow(
        _ sentence: Sentence,
        from scriptStart: Int,
        at first: Int,
        in take: Take
    ) -> Followed? {
        let words = take.words
        let written = sentence.words
        var script = scriptStart
        var spoken = first
        var matched = 0
        var mends = 0
        var last = first
        var reached = scriptStart

        func isMatch(_ heard: Int, _ position: Int) -> Bool {
            heard < words.count && position < written.count && matches(words[heard], written[position])
        }

        while spoken < words.count, script < written.count {
            if matched > 0, words[spoken].start - words[last].end > longestGapInside { break }
            if isMatch(spoken, script) {
                matched += 1
                last = spoken
                reached = script
                spoken += 1
                script += 1
            } else if isMatch(spoken + 1, script + 1) {
                // One word heard wrongly, and the next as written: both count.
                matched += 2
                mends += 1
                last = spoken + 1
                reached = script + 1
                spoken += 2
                script += 2
            } else if isMatch(spoken, script + 1) {
                // One word of the script not said.
                mends += 1
                script += 1
            } else if isMatch(spoken + 1, script) {
                // One extra word.
                mends += 1
                spoken += 1
            } else {
                break
            }
        }
        return matched >= 2 ? Followed(matched: matched, last: last, reached: reached, mends: mends) : nil
    }

    /// The words, left to right, as attempts at the sentences of the script.
    /// Each word is in at most one.
    private static func scan(_ take: Take) -> [Attempt] {
        var attempts: [Attempt] = []
        var expected = 0
        var position = 0
        while position < take.words.count {
            var best: Attempt?
            for (index, sentence) in take.sentences.enumerated() where sentence.words.count >= 2 {
                var starts = [0]
                // The first word of a line may have been misheard.
                if sentence.words.count >= 3, position + 1 < take.words.count,
                   matches(take.words[position], sentence.words[1]),
                   matches(take.words[position + 1], sentence.words[2]) {
                    starts.append(1)
                }
                for scriptStart in starts where matches(take.words[position], sentence.words[scriptStart]) {
                    guard let found = follow(sentence, from: scriptStart, at: position, in: take) else { continue }
                    let candidate = Attempt(
                        sentence: index,
                        first: position,
                        last: found.last,
                        matched: found.matched,
                        reached: found.reached,
                        mends: found.mends,
                        length: sentence.words.count,
                        start: take.words[position].start,
                        end: take.words[found.last].end
                    )
                    // The longer wins, then the one needing fewer mended words, and
                    // a tie after that goes to the line the script has next.
                    if let current = best {
                        let nearer = abs(index - expected) < abs(current.sentence - expected)
                        let better = candidate.matched != current.matched
                            ? candidate.matched > current.matched
                            : candidate.mends != current.mends ? candidate.mends < current.mends : nearer
                        if better { best = candidate }
                    } else {
                        best = candidate
                    }
                }
            }
            if let best {
                attempts.append(best)
                expected = best.sentence + 1
                position = best.last + 1
            } else {
                position += 1
            }
        }
        return attempts
    }

    /// Drops starts too short to be told from other speech: three words or
    /// more stand, two only when the same line starts again straight after.
    private static func qualified(_ attempts: [Attempt]) -> [Attempt] {
        attempts.enumerated().compactMap { index, attempt in
            if attempt.matched >= 3 { return attempt }
            guard index + 1 < attempts.count else { return nil }
            let next = attempts[index + 1]
            return next.sentence == attempt.sentence && next.start - attempt.end <= longestRestartWait ? attempt : nil
        }
    }

    // MARK: Which attempts are kept

    /// Sets which attempts are bad: those of a line before its last good
    /// attempt, and any said after it.
    private static func markChains(_ attempts: inout [Attempt], markTimes: [Double], in take: Take) {
        let fluffed = fluffedAttempts(attempts, markTimes: markTimes)
        var byLine: [Int: [Int]] = [:]
        for (index, attempt) in attempts.enumerated() where take.sentences[attempt.sentence].isEligible {
            byLine[attempt.sentence, default: []].append(index)
        }
        for indices in byLine.values {
            // Attempts a long time apart are separate readings.
            var chain: [Int] = []
            func settle() {
                defer { chain = [] }
                guard chain.count >= 2,
                      let good = chain.last(where: { attempts[$0].isComplete && !fluffed.contains($0) })
                else { return }
                attempts[good].isGood = true
                for index in chain where index != good {
                    attempts[index].isBad = true
                    attempts[index].isLater = index > good
                }
            }
            for index in indices {
                if let previous = chain.last, attempts[index].start - attempts[previous].end > longestReach { settle() }
                chain.append(index)
            }
            settle()
        }
    }

    /// The attempts a mark was pressed for: the latest one begun by then,
    /// unless it had only just begun and the same line was said before it, when
    /// the key was pressed late for that.
    private static func fluffedAttempts(_ attempts: [Attempt], markTimes: [Double]) -> Set<Int> {
        var fluffed = Set<Int>()
        for time in markTimes {
            guard var owner = attempts.lastIndex(where: { $0.start <= time + 0.05 }),
                  time <= attempts[owner].end + markReach
            else { continue }
            if time < attempts[owner].start + latePress,
               let before = attempts[..<owner].lastIndex(where: { $0.sentence == attempts[owner].sentence }),
               attempts[owner].start - attempts[before].end <= 8 {
                owner = before
            }
            fluffed.insert(owner)
        }
        return fluffed
    }

    // MARK: The removals

    /// One removal for a run of bad attempts with nothing kept between them,
    /// up to the attempt that follows.
    private static func removal(for run: [Attempt], before boundary: Attempt?, in take: Take) -> RecordingEditRemoval? {
        guard let first = run.first, let last = run.last else { return nil }
        let opening = onset(of: first.first, in: take)
        let lead: Double
        let end: Double
        var endsInPause = true
        if let boundary {
            let closing = onset(of: boundary.first, in: take)
            lead = max(0, min(0.15, silence(before: opening.time, in: take) / 2, silence(before: closing.time, in: take) / 2))
            end = closing.time - lead
            endsInPause = closing.isInPause
        } else {
            lead = max(0, min(0.15, silence(before: opening.time, in: take) / 2))
            let finish = take.voice.interval(containing: take.words[last.last].middle)?.upperBound ?? last.end
            end = max(last.end, finish) + 0.1
        }
        let start = max(0, opening.time - lead)
        guard end - start >= shortestCut, end - start <= longestCut else { return nil }

        let removed = take.all.filter { $0.middle >= start && $0.middle < end }
        let matchedWords = Set(run.flatMap { Array($0.first...$0.last) })
        let strays = take.words.indices.filter { index in
            take.words[index].middle >= start && take.words[index].middle < end && !matchedWords.contains(index)
        }.count

        // Said again: the attempt after the run is the good one of a line in it.
        let saidAgain = boundary.map { next in
            next.isGood && run.contains { $0.sentence == next.sentence }
        } ?? false
        let sure = saidAgain && opening.isInPause && endsInPause
            && (boundary?.share ?? 0) >= sureShare
            && strays <= mostStrayWords
            && !run.contains(where: \.isLater)

        return RecordingEditRemoval(
            startTime: start,
            endTime: end,
            reason: .retake,
            isEnabled: sure,
            confidence: sure ? .high : .low,
            isUserAdjusted: false,
            note: removed.map(\.text).joined(separator: " ")
        )
    }

    private static func isCovered(_ removal: RecordingEditRemoval, by existing: [RecordingEditRemoval]) -> Bool {
        let length = removal.endTime - removal.startTime
        return existing.contains { other in
            let overlap = min(removal.endTime, other.endTime) - max(removal.startTime, other.startTime)
            return overlap >= length / 2
        }
    }

    // MARK: Placing the ends

    /// Where the attempt that starts with a word begins: the start of its
    /// stretch of sound, unless other words come before it there.
    private static func onset(of index: Int, in take: Take) -> (time: Double, isInPause: Bool) {
        let word = take.words[index]
        if let sound = take.voice.interval(containing: word.middle),
           !take.all.contains(where: { $0.start < word.start && $0.middle > sound.lowerBound }) {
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
