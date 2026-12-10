//
//  RecordingTranscript.swift
//  Lectern
//
//  The words of a take as the editor's transcript shows them, and where leaving
//  some of them out cuts the footage. Nothing here keeps a state of its own: what
//  is struck through is worked out from the edit, so the transcript, the
//  timeline and the rows for fluffed lines and Tidy Up always agree.
//

import Foundation

/// A word of the take, in seconds of the raw recording.
nonisolated struct RecordingTranscriptWord: Identifiable, Equatable, Sendable {
    /// Its place among the words.
    let id: Int
    let text: String
    let start: Double
    let end: Double
    /// A stretch of silence before it, long enough to start a new line.
    var startsLine = false

    var midpoint: Double { (start + end) / 2 }
}

nonisolated enum RecordingTranscriptState: Equatable, Sendable {
    case kept
    /// Left out. The reason is nil where no cut covers it at all.
    case removed(RecordingEditRemoval.Reason?)

    var isRemoved: Bool {
        if case .removed = self { return true }
        return false
    }
}

nonisolated struct RecordingTranscript: Equatable, Sendable {
    /// What is taken off either side of a word that is deleted, so that no
    /// half of a consonant is left behind.
    static let padding = 0.03
    /// How near a stretch of silence has to be for the cut to move into it.
    static let snapDistance = 0.08
    /// A silence this long between two words starts a new line.
    static let lineBreak = 0.8

    let words: [RecordingTranscriptWord]

    init(words: [RecordingTranscriptWord]) {
        self.words = words
    }

    /// - Parameter audioStart: Where the sound begins in the recording; the
    ///   times of the words are measured from there.
    init(words spoken: [CaptionSpokenWord], audioStart: Double) {
        var made: [RecordingTranscriptWord] = []
        var previousEnd = 0.0
        for word in spoken {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, word.end.isFinite else { continue }
            let end = word.end + audioStart
            // A word the model gave no start for begins where the last one ended.
            let start = min(max(word.start.map { $0 + audioStart } ?? previousEnd, previousEnd), end)
            var next = RecordingTranscriptWord(id: made.count, text: text, start: start, end: max(end, start + 0.01))
            next.startsLine = made.isEmpty || next.start - previousEnd >= Self.lineBreak
            made.append(next)
            previousEnd = next.end
        }
        words = made
    }

    var isEmpty: Bool { words.isEmpty }

    /// The word being said at a time, or the last one said before it.
    func wordIndex(atSource time: Double) -> Int? {
        guard let first = words.first, time >= first.start else { return nil }
        var low = 0
        var high = words.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if words[middle].start <= time { low = middle } else { high = middle - 1 }
        }
        return low
    }

    // MARK: What is left out

    /// Whether the edit keeps a word. It is judged by the middle of the word, so
    /// the padding of a neighbouring cut does not strike it through.
    func state(
        of index: Int,
        in timeMap: RecordingEditTimeMap,
        removals: [RecordingEditRemoval]
    ) -> RecordingTranscriptState {
        let middle = words[index].midpoint
        if timeMap.pieceIndex(atSource: middle) != nil { return .kept }
        let reason = removals.first { $0.isEnabled && $0.startTime <= middle && $0.endTime > middle }?.reason
        return .removed(reason)
    }

    func states(in timeMap: RecordingEditTimeMap, removals: [RecordingEditRemoval]) -> [RecordingTranscriptState] {
        words.indices.map { state(of: $0, in: timeMap, removals: removals) }
    }

    // MARK: Cutting words

    /// The stretch of the recording that leaves out a run of words. It reaches a
    /// little either side of them, never into the words next to them, and moves
    /// into a stretch of silence that is close by, where a cut is not heard.
    func removalRange(
        ofWords range: ClosedRange<Int>,
        silences: [RecordingPause],
        duration: Double
    ) -> (start: Double, end: Double)? {
        guard !words.isEmpty, range.lowerBound >= 0, range.upperBound < words.count else { return nil }
        let first = words[range.lowerBound]
        let last = words[range.upperBound]
        let before = range.lowerBound > 0 ? words[range.lowerBound - 1].end : 0
        let after = range.upperBound + 1 < words.count ? words[range.upperBound + 1].start : duration

        var start = max(first.start - Self.padding, before)
        var end = min(last.end + Self.padding, after)

        // Into the silence either side if it is near, but never into the words
        // beside them or short of the words themselves.
        if let quiet = Self.nearestSilence(to: start, in: silences) {
            start = min(max(min(max(start, quiet.start), quiet.end), before), first.start)
        }
        if let quiet = Self.nearestSilence(to: end, in: silences) {
            end = max(min(min(max(end, quiet.start), quiet.end), after), last.end)
        }
        guard end - start > RecordingEditTimeMap.skipTolerance else { return nil }
        return (start, min(end, duration))
    }

    /// The silence that holds a time, or lies within the snap distance of it.
    private static func nearestSilence(to time: Double, in silences: [RecordingPause]) -> RecordingPause? {
        silences
            .filter { $0.start - snapDistance <= time && $0.end + snapDistance >= time }
            .min { distance(from: time, to: $0) < distance(from: time, to: $1) }
    }

    private static func distance(from time: Double, to silence: RecordingPause) -> Double {
        time < silence.start ? silence.start - time : max(0, time - silence.end)
    }

    /// The stretch to give back for a run of words: where they are, a little
    /// either side, so that a cut made with padding is undone with it. It is on
    /// frames, as the cut was, so that no sliver of it is left over.
    func restoreRange(ofWords range: ClosedRange<Int>, grid: RecordingEditFrameGrid) -> (start: Double, end: Double)? {
        guard !words.isEmpty, range.lowerBound >= 0, range.upperBound < words.count else { return nil }
        let first = words[range.lowerBound]
        let last = words[range.upperBound]
        let before = range.lowerBound > 0 ? words[range.lowerBound - 1].end : 0
        let after = range.upperBound + 1 < words.count ? words[range.upperBound + 1].start : last.end + Self.padding
        let start = max(first.start - Self.padding, before)
        let end = min(last.end + Self.padding, after)
        let snapped = (grid.snap(start), grid.snap(end))
        return snapped.1 > snapped.0 ? snapped : nil
    }
}
