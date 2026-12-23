//
//  CoachingMeasures.swift
//  Lectern
//
//  The measures that need only the words and where the voice is: what was
//  judged, how fast each sentence went, where the pauses were and the ums.
//  Pure, with no files and no speech model, so tests can feed it made-up
//  timings.
//
//  Everything is worked out on the footage that is judged: the take with the
//  earlier attempts and the pieces cut by hand left out. A silence that
//  touches a left-out stretch is not the speaker's pause, so it is marked and
//  not counted.
//

import Foundation

/// The stretches of the recording that are judged, in seconds of the recording.
nonisolated struct CoachingKept: Equatable, Sendable {
    private(set) var ranges: [ClosedRange<Double>]

    /// Sorted and joined where they touch or overlap. Empty stretches go.
    init(_ stretches: [ClosedRange<Double>]) {
        var merged: [ClosedRange<Double>] = []
        for stretch in stretches.sorted(by: { $0.lowerBound < $1.lowerBound }) where stretch.upperBound > stretch.lowerBound {
            if let last = merged.last, stretch.lowerBound <= last.upperBound + 0.000_001 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, stretch.upperBound)
            } else {
                merged.append(stretch)
            }
        }
        ranges = merged
    }

    var length: Double {
        ranges.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
    }

    /// Which stretch holds the time, if any.
    func index(containing time: Double) -> Int? {
        ranges.firstIndex { $0.contains(time) }
    }

    /// Seconds of judged footage before the time, which is how long it took
    /// to say what comes before it once what was left out is gone.
    func keptTime(_ time: Double) -> Double {
        var total = 0.0
        for range in ranges {
            if time >= range.upperBound {
                total += range.upperBound - range.lowerBound
            } else {
                if time > range.lowerBound { total += time - range.lowerBound }
                break
            }
        }
        return total
    }
}

/// A word with its times worked out on the clock of the recording.
nonisolated struct CoachingHeardWord: Equatable, Sendable {
    var text: String
    var key: String
    var start: Double
    var end: Double
    var startsSentence: Bool

    var middle: Double { (start + end) / 2 }

    /// The text without the marks that came with it, for saying it back.
    var plain: String {
        text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }

    var endsSentence: Bool {
        CaptionText.punctuationFlags(for: text).endsSentence
    }
}

/// A stretch of sound, with whether a left-out stretch cut it short.
nonisolated struct CoachingSound: Equatable, Sendable {
    var start: Double
    var end: Double
    /// The stretch of the judged footage it is in.
    var piece: Int
}

nonisolated enum CoachingMeasures {
    /// A gap the voice detector reports is this much shorter than the silence
    /// that was there. It pads each sound by 30 ms before and 40 ms after, and
    /// smooths the level over 30 ms, which takes about 20 ms more. Measured on
    /// synthetic sound (`testCoachingDetectorFloor`): true gaps of 0.28, 0.3
    /// and 0.6 s were reported as 0.19, 0.21 and 0.51 s. A true gap under about
    /// 0.27 s is bridged and never seen, so the shortest pause that can be
    /// counted is a little over a quarter of a second.
    static let detectorPadding = 0.09
    /// With no script, a gap this long between words ends a sentence.
    static let guessedSentenceGap = 0.6
    /// Sentences are named by this many of their first words.
    static let openingWords = 6

    // MARK: Words and sound on the judged footage

    /// The words said inside the judged footage, on the clock of the recording,
    /// with the model's own words beside them in the same order. A word's start
    /// is the model's measure, or a guess from the word before.
    static func heardWords(
        _ spoken: [CaptionSpokenWord],
        audioStart: Double,
        kept: CoachingKept
    ) -> (heard: [CoachingHeardWord], spoken: [CaptionSpokenWord]) {
        var previousEnd = 0.0
        var heard: [CoachingHeardWord] = []
        var inside: [CaptionSpokenWord] = []
        for word in spoken where !word.key.isEmpty {
            let end = word.end + audioStart
            let start = word.start.map { $0 + audioStart } ?? min(end, max(previousEnd, end - 0.3))
            previousEnd = end
            let item = CoachingHeardWord(text: word.text, key: word.key, start: start, end: end, startsSentence: word.startsSentence)
            if kept.index(containing: item.middle) != nil {
                heard.append(item)
                inside.append(word)
            }
        }
        return (heard, inside)
    }

    /// The sound inside the judged footage, cut where a stretch ends.
    static func sounds(_ voice: CaptionVoiceActivity, audioStart: Double, kept: CoachingKept) -> [CoachingSound] {
        var sounds: [CoachingSound] = []
        for interval in voice.intervals {
            let start = interval.lowerBound + audioStart
            let end = interval.upperBound + audioStart
            for (index, range) in kept.ranges.enumerated() {
                let from = max(start, range.lowerBound)
                let to = min(end, range.upperBound)
                if to > from { sounds.append(CoachingSound(start: from, end: to, piece: index)) }
            }
        }
        return sounds
    }

    /// Whether the sound separates speech from the room, so that its gaps are pauses.
    static func soundTellsPauses(_ voice: CaptionVoiceActivity) -> Bool {
        !voice.intervals.isEmpty && voice != .everything(duration: voice.duration)
    }

    // MARK: Sentences

    /// Where sentences end when there is no script to say: a full stop, a
    /// capital that only began a sentence, or a long gap. Runs of word positions.
    static func guessedSentences(_ words: [CoachingHeardWord]) -> [Range<Int>] {
        guard !words.isEmpty else { return [] }
        var runs: [Range<Int>] = []
        var first = 0
        for index in words.indices.dropLast() {
            let next = words[index + 1]
            if words[index].endsSentence || next.startsSentence || next.start - words[index].end > guessedSentenceGap {
                runs.append(first..<(index + 1))
                first = index + 1
            }
        }
        runs.append(first..<words.count)
        return runs
    }

    /// Words a minute for each sentence, with how long it took: its first
    /// word to its last, on the judged footage.
    static func sentences(_ runs: [Range<Int>], of words: [CoachingHeardWord], kept: CoachingKept) -> [CoachingSentence] {
        runs.map { run in
            let first = words[run.lowerBound]
            let last = words[run.upperBound - 1]
            let seconds = kept.keptTime(last.end) - kept.keptTime(first.start)
            let pace = run.count >= 2 && seconds >= 0.4 ? Double(run.count) * 60 / seconds : nil
            return CoachingSentence(
                start: first.start,
                end: last.end,
                wordCount: run.count,
                opening: opening(of: words[run]),
                wordsPerMinute: pace
            )
        }
    }

    static func opening(of words: ArraySlice<CoachingHeardWord>) -> String {
        words.prefix(openingWords).map(\.text).joined(separator: " ")
    }

    // MARK: Pauses

    /// The gaps between one sound and the next, between the first word and the
    /// last, with where each fell. Two gaps with no word between them (a click
    /// in the middle of a pause) are one pause.
    static func pauses(
        sounds: [CoachingSound],
        words: [CoachingHeardWord],
        sentenceEnds: Set<Int>,
        kept: CoachingKept
    ) -> [CoachingPause] {
        var pauses: [CoachingPause] = []
        var lastBefore: Int?
        for (earlier, later) in zip(sounds, sounds.dropFirst()) {
            let middle = (earlier.end + later.start) / 2
            let before = words.lastIndex { $0.middle < middle }
            guard let before, before + 1 < words.count else { continue }

            let touchesLeftOut = earlier.piece != later.piece
            if before == lastBefore, var pause = pauses.popLast() {
                // Another sound in the same silence: it is one pause, to the later sound.
                pause.touchesLeftOut = pause.touchesLeftOut || touchesLeftOut
                pause.length = length(from: pause.start, to: later.start, clean: !pause.touchesLeftOut, kept: kept)
                pauses.append(pause)
                continue
            }
            lastBefore = before
            pauses.append(CoachingPause(
                start: earlier.end,
                length: length(from: earlier.end, to: later.start, clean: !touchesLeftOut, kept: kept),
                atSentenceEnd: sentenceEnds.contains(before),
                touchesLeftOut: touchesLeftOut,
                before: words[before].plain,
                after: words[before + 1].plain,
                wordIndex: before
            ))
        }
        return pauses
    }

    /// How long the silence was, with the detector's padding put back where
    /// both ends are the voice's own. Across a left-out stretch it is the time
    /// on the judged footage, and is not the speaker's to be judged on.
    private static func length(from start: Double, to end: Double, clean: Bool, kept: CoachingKept) -> Double {
        kept.keptTime(end) - kept.keptTime(start) + (clean ? detectorPadding : 0)
    }

    // MARK: Ums and uhs

    /// The ums and uhs on the judged footage, and the words with them taken out.
    static func fillers(
        in spoken: [CaptionSpokenWord],
        audioStart: Double,
        kept: CoachingKept,
        scriptKeys: Set<String>
    ) -> (words: [CaptionSpokenWord], fillers: [CoachingFiller]) {
        let removed = CaptionFiller.removing(from: spoken, scriptKeys: scriptKeys)
        let wordsBefore = heardWords(removed.words, audioStart: audioStart, kept: kept).heard
        var fillers: [CoachingFiller] = []
        for filler in removed.fillers {
            let end = filler.end + audioStart
            let start = filler.start.map { $0 + audioStart } ?? end - 0.3
            let time = (start + end) / 2
            guard kept.index(containing: time) != nil else { continue }
            fillers.append(CoachingFiller(
                time: time,
                text: filler.text,
                after: wordsBefore.last { $0.end <= time + 0.05 }?.plain ?? ""
            ))
        }
        return (removed.words, fillers)
    }
}
