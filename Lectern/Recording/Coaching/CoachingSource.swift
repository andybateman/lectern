//
//  CoachingSource.swift
//  Lectern
//
//  What Review holds about a take, gathered for the analyser: which stretches
//  of the recording to judge, and which earlier attempts were left out. A pure
//  function of values the editor already has, so it changes nothing.
//
//  The judged footage is the raw delivery. It leaves out every fluffed line
//  and every retake, whether Review has them switched on or off (either way
//  they are earlier attempts), and the pieces cut by hand that are switched
//  on. It never leaves out what Tidy Up trims, pauses or ums: if it did,
//  trimming the pauses would hide how the speaker paused.
//

import Foundation

nonisolated struct CoachingSource: Sendable {
    var analysis: RecordingTakeAnalysis
    var script: [CaptionScriptWord]
    var marks: [RecordingTakeMark]
    var removals: [RecordingEditRemoval]
    /// The cuts the take is made of: footage outside them was trimmed away.
    var cuts: [ClosedRange<Double>]
    var duration: Double
    /// Gaps the saved script left blank, and the words typed in for the others
    /// before the take (its fills file). Both empty for a take with no name.
    var placeholders: [CaptionScriptPlaceholder] = []
    var fills: [CoachingFills.Fill] = []
    /// The pitch and loudness, once measured, or why they could not be.
    var tracks: ProsodyTracks?
    var tracksProblem: String?
    /// Where the eyes pointed, once read, or why eye contact is not on the card.
    var gaze: [GazeSample]?
    var gazeProblem: String?
    /// What measured `gaze`: the eyes, or only the head.
    var gazeMethod = GazeMethod.lockedGaze
    /// Look for retakes here, as Review does, when Review has none of its own
    /// (its Remove retakes switch is off, or has not run). Read only: nothing
    /// found is added to the edit.
    var findsRetakesItself = true

    /// A number that changes when anything the card reads changes, so that a
    /// card already worked out is worked out again only then.
    func fingerprint() -> Int {
        var hasher = Hasher()
        hasher.combine(analysis.words.count)
        hasher.combine(analysis.audioStart)
        hasher.combine(analysis.voice.intervals.count)
        hasher.combine(script.count)
        hasher.combine(placeholders.map(\.position))
        hasher.combine(fills.map { $0.label + $0.value })
        hasher.combine(tracks?.frameCount)
        hasher.combine(tracks?.medianHertz)
        hasher.combine(tracksProblem)
        hasher.combine(gaze?.count)
        hasher.combine(gaze?.last)
        hasher.combine(gazeMethod)
        hasher.combine(gazeProblem)
        hasher.combine(marks.map(\.time))
        hasher.combine(duration)
        for removal in removals where isEarlierAttempt(removal) || removal.reason == .manual {
            hasher.combine(removal.id)
            hasher.combine(removal.startTime)
            hasher.combine(removal.endTime)
            hasher.combine(removal.isEnabled)
        }
        for cut in cuts {
            hasher.combine(cut.lowerBound)
            hasher.combine(cut.upperBound)
        }
        return hasher.finalize()
    }

    /// Removals that are earlier attempts, however they are switched.
    private func isEarlierAttempt(_ removal: RecordingEditRemoval) -> Bool {
        removal.reason == .fluffedLine || removal.reason == .retake
    }

    /// Removals that leave footage out of the judging.
    private func isLeftOut(_ removal: RecordingEditRemoval) -> Bool {
        isEarlierAttempt(removal) || (removal.reason == .manual && removal.isEnabled)
    }

    /// The removals that stand for earlier attempts: the edit's own, and
    /// retakes found now where the edit has none.
    func earlierAttempts() -> [RecordingEditRemoval] {
        var attempts = removals.filter(isEarlierAttempt)
        let hasRetakes = removals.contains { $0.reason == .retake }
        if findsRetakesItself, !hasRetakes, analysis.hasEnglishWords, !script.isEmpty {
            attempts += RetakeLocator.proposals(analysis: analysis, script: script, marks: marks, existing: removals)
        }
        return attempts
    }

    func input() -> CoachingInput {
        let attempts = earlierAttempts()
        let leftOut = (attempts + removals.filter(isLeftOut)).map { $0.startTime...max($0.startTime, $0.endTime) }
        return CoachingInput(
            words: analysis.words,
            voice: analysis.voice,
            audioStart: analysis.audioStart,
            duration: duration,
            script: script,
            kept: Self.subtracting(leftOut, from: cuts),
            earlierAttempts: attempts.map {
                CoachingEarlierAttempt(start: $0.startTime, end: $0.endTime, text: $0.note ?? "")
            },
            wentBackCount: marks.count,
            placeholders: placeholders,
            fills: fills,
            tracks: tracks,
            tracksProblem: tracksProblem,
            gaze: gaze,
            gazeProblem: gazeProblem,
            gazeMethod: gazeMethod
        )
    }

    /// The stretches that remain when the left out ones are taken from them.
    static func subtracting(_ leftOut: [ClosedRange<Double>], from stretches: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var remaining = stretches
        for hole in leftOut {
            remaining = remaining.flatMap { stretch -> [ClosedRange<Double>] in
                guard hole.upperBound > stretch.lowerBound, hole.lowerBound < stretch.upperBound else { return [stretch] }
                var pieces: [ClosedRange<Double>] = []
                if hole.lowerBound > stretch.lowerBound { pieces.append(stretch.lowerBound...hole.lowerBound) }
                if hole.upperBound < stretch.upperBound { pieces.append(hole.upperBound...stretch.upperBound) }
                return pieces
            }
        }
        return remaining
    }
}
