//
//  CoachingThresholds.swift
//  Lectern
//
//  Where the coaching card draws its lines: how fast is fast, how short a
//  pause is worth counting. They are settings, not constants, so that they can
//  be tuned. Findings are worked out from a report's numbers and the
//  thresholds in force when the card is shown, so changing one re-judges what
//  is already measured.
//
//  Every value has a default and a range. A value outside its range is pulled
//  back into it, a pair that has to be in order is put in order, and a stored
//  file that lacks a newer key reads with that key's default.
//

import Foundation

nonisolated struct CoachingThresholds: Codable, Equatable, Sendable {
    // MARK: Ranges

    /// Words a minute.
    static let paceTargetRange = 100.0...260.0
    static let paceTooFastRange = 150.0...300.0
    static let paceTooSlowRange = 60.0...180.0
    static let sentenceRushedRange = 160.0...400.0
    static let sentenceOverOwnPaceRange = 1.0...2.0
    static let keyLineOverOwnPaceRange = 1.0...2.0
    static let shortestJudgedSentenceRange = 3...12
    /// Seconds.
    static let pauseCountsFromRange = 0.15...1.0
    static let namePauseRange = 0.1...2.0
    static let hesitationFromRange = 0.8...5.0
    static let sentenceEndPauseShareRange = 0.0...1.0
    static let fillersPerMinuteRange = 0.0...20.0
    static let skippedBelowRange = 0.05...0.5
    static let changedBelowRange = 0.5...0.95
    static let shortestRunRange = 5.0...120.0
    /// Semitones.
    static let pitchFlatRange = 0.5...6.0
    static let pitchLivelyRange = 1.0...10.0
    static let endingLevelBandRange = 0.2...4.0
    static let risingEndingsCountRange = 1...10
    static let risingEndingsShareRange = 0.1...1.0
    static let shortestPitchSampleRange = 2.0...60.0
    /// Decibels.
    static let loudnessSteadyRange = 0.5...10.0
    static let trailOffDropRange = 2.0...20.0
    static let trailOffShareRange = 0.1...1.0
    static let loudnessDriftRange = 1.0...15.0
    /// Degrees, counted whole.
    static let lookingWithinDegreesRange = 3.0...30.0
    static let facingWithinDegreesRange = 5.0...45.0
    /// A share of the frames with a face.
    static let lookingShareFromRange = 0.2...0.95

    // MARK: Pace

    /// The calm band for the whole run, in words a minute.
    var paceTargetLow = 170.0
    var paceTargetHigh = 190.0
    /// Above this the card says the run was fast.
    var paceTooFast = 200.0
    /// Below this, slow, or a lot of stopping.
    var paceTooSlow = 130.0
    /// A sentence at least this fast is listed...
    var sentenceRushedAt = 240.0
    /// ...when it also beats the run's own pace by this factor.
    var sentenceOverOwnPace = 1.2
    /// Shorter sentences are not judged for pace: word times sit on a coarse grid.
    var shortestJudgedSentence = 5
    /// A key line (the one with the name, and the last one) at least this many
    /// times the pace of the other sentences is flagged. Not yet tuned.
    var keyLineOverOwnPace = 1.1

    // MARK: Pauses

    /// A silence this long, in seconds, counts as a pause.
    var pauseCountsFrom = 0.25
    /// A pause this long inside a sentence is a hesitation.
    var hesitationFrom = 1.5
    /// At least this share of sentence ends should have a pause.
    var sentenceEndPauseShare = 0.5
    /// The pause wanted before a name, and after it, in seconds. Not yet tuned.
    var namePauseBefore = 0.4
    var namePauseAfter = 0.3

    // MARK: Words

    var fillersPerMinute = 3.0
    /// A line of the script with less than this share of its words said is skipped...
    var skippedBelow = 0.2
    /// ...and with less than this, changed.
    var changedBelow = 0.8

    // MARK: Voice (none of these is tuned yet)

    /// The spread of the pitch, in semitones, under which the voice is called flat
    /// and from which it is called lively.
    var pitchFlatBelow = 2.0
    var pitchLivelyFrom = 3.0
    /// An ending that changes by less than this many semitones is level.
    var endingLevelBand = 1.0
    /// Rising endings are flagged from this many statements, and from this share of them.
    var risingEndingsCount = 2
    var risingEndingsShare = 0.4
    /// Seconds with a pitch (or with voice, for loudness) needed before the voice rows judge.
    var shortestPitchSample = 5.0
    /// A spread of the loudness, in decibels, under which the volume is called very even.
    var loudnessSteadyBelow = 2.5
    /// The last word of a sentence this many decibels under the rest of it trails off,
    /// and it is flagged when this share of the sentences do.
    var trailOffDrop = 6.0
    var trailOffShare = 0.4
    /// The last third of the run this many decibels under the first.
    var loudnessDrift = 4.0

    // MARK: Eyes (none of these is tuned yet)

    /// A frame counts as looking at the lens when the eye pitch and yaw are both within this many degrees of it.
    var lookingWithinDegrees = 10.0
    /// The same for the head, when Vision's head pose stands in for Locked Gaze: a frame counts as facing the
    /// lens when the head's pitch and yaw are both within this many degrees. Wider than the eyes' because
    /// a head moves less than the eyes do, nods a little while speaking, and Vision's angles are coarser.
    var facingWithinDegrees = 15.0
    /// The share of the frames with a face that should be looking at the lens.
    var lookingShareFrom = 0.6

    // MARK: Whole run

    /// Seconds of speech under which the card says the run was too short to judge.
    var shortestRun = 15.0

    init() {}

    private enum CodingKeys: String, CodingKey {
        case paceTargetLow, paceTargetHigh, paceTooFast, paceTooSlow
        case sentenceRushedAt, sentenceOverOwnPace, shortestJudgedSentence, keyLineOverOwnPace
        case pauseCountsFrom, hesitationFrom, sentenceEndPauseShare, namePauseBefore, namePauseAfter
        case fillersPerMinute, skippedBelow, changedBelow, shortestRun
        case pitchFlatBelow, pitchLivelyFrom, endingLevelBand, risingEndingsCount, risingEndingsShare
        case shortestPitchSample, loudnessSteadyBelow, trailOffDrop, trailOffShare, loudnessDrift
        case lookingWithinDegrees, facingWithinDegrees, lookingShareFrom
    }

    /// Reads what is there. A key that is missing, or that cannot be read, has
    /// its default, so a file written by an older or newer build still loads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let defaults = CoachingThresholds()
        paceTargetLow = value(.paceTargetLow, defaults.paceTargetLow)
        paceTargetHigh = value(.paceTargetHigh, defaults.paceTargetHigh)
        paceTooFast = value(.paceTooFast, defaults.paceTooFast)
        paceTooSlow = value(.paceTooSlow, defaults.paceTooSlow)
        sentenceRushedAt = value(.sentenceRushedAt, defaults.sentenceRushedAt)
        sentenceOverOwnPace = value(.sentenceOverOwnPace, defaults.sentenceOverOwnPace)
        shortestJudgedSentence = value(.shortestJudgedSentence, defaults.shortestJudgedSentence)
        keyLineOverOwnPace = value(.keyLineOverOwnPace, defaults.keyLineOverOwnPace)
        pauseCountsFrom = value(.pauseCountsFrom, defaults.pauseCountsFrom)
        hesitationFrom = value(.hesitationFrom, defaults.hesitationFrom)
        sentenceEndPauseShare = value(.sentenceEndPauseShare, defaults.sentenceEndPauseShare)
        namePauseBefore = value(.namePauseBefore, defaults.namePauseBefore)
        namePauseAfter = value(.namePauseAfter, defaults.namePauseAfter)
        fillersPerMinute = value(.fillersPerMinute, defaults.fillersPerMinute)
        skippedBelow = value(.skippedBelow, defaults.skippedBelow)
        changedBelow = value(.changedBelow, defaults.changedBelow)
        shortestRun = value(.shortestRun, defaults.shortestRun)
        pitchFlatBelow = value(.pitchFlatBelow, defaults.pitchFlatBelow)
        pitchLivelyFrom = value(.pitchLivelyFrom, defaults.pitchLivelyFrom)
        endingLevelBand = value(.endingLevelBand, defaults.endingLevelBand)
        risingEndingsCount = value(.risingEndingsCount, defaults.risingEndingsCount)
        risingEndingsShare = value(.risingEndingsShare, defaults.risingEndingsShare)
        shortestPitchSample = value(.shortestPitchSample, defaults.shortestPitchSample)
        loudnessSteadyBelow = value(.loudnessSteadyBelow, defaults.loudnessSteadyBelow)
        trailOffDrop = value(.trailOffDrop, defaults.trailOffDrop)
        trailOffShare = value(.trailOffShare, defaults.trailOffShare)
        loudnessDrift = value(.loudnessDrift, defaults.loudnessDrift)
        lookingWithinDegrees = value(.lookingWithinDegrees, defaults.lookingWithinDegrees)
        facingWithinDegrees = value(.facingWithinDegrees, defaults.facingWithinDegrees)
        lookingShareFrom = value(.lookingShareFrom, defaults.lookingShareFrom)
        self = clamped()
    }

    /// The angle a frame has to be within to count, for how it was measured.
    func degrees(for method: GazeMethod) -> Double {
        method == .lockedGaze ? lookingWithinDegrees : facingWithinDegrees
    }

    /// Every value inside its range, and the pairs in order: slow below the
    /// calm band, the calm band low to high, fast above it, and skipped below
    /// changed. A number that is not a number takes the default.
    func clamped() -> CoachingThresholds {
        let defaults = CoachingThresholds()
        func fix(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
        }
        var next = self
        next.paceTargetLow = fix(paceTargetLow, Self.paceTargetRange, defaults.paceTargetLow)
        next.paceTargetHigh = max(next.paceTargetLow, fix(paceTargetHigh, Self.paceTargetRange, defaults.paceTargetHigh))
        next.paceTooSlow = min(next.paceTargetLow, fix(paceTooSlow, Self.paceTooSlowRange, defaults.paceTooSlow))
        next.paceTooFast = max(next.paceTargetHigh, fix(paceTooFast, Self.paceTooFastRange, defaults.paceTooFast))
        next.sentenceRushedAt = fix(sentenceRushedAt, Self.sentenceRushedRange, defaults.sentenceRushedAt)
        next.sentenceOverOwnPace = fix(sentenceOverOwnPace, Self.sentenceOverOwnPaceRange, defaults.sentenceOverOwnPace)
        next.shortestJudgedSentence = min(
            max(shortestJudgedSentence, Self.shortestJudgedSentenceRange.lowerBound),
            Self.shortestJudgedSentenceRange.upperBound
        )
        next.keyLineOverOwnPace = fix(keyLineOverOwnPace, Self.keyLineOverOwnPaceRange, defaults.keyLineOverOwnPace)
        next.namePauseBefore = fix(namePauseBefore, Self.namePauseRange, defaults.namePauseBefore)
        next.namePauseAfter = fix(namePauseAfter, Self.namePauseRange, defaults.namePauseAfter)
        next.pauseCountsFrom = fix(pauseCountsFrom, Self.pauseCountsFromRange, defaults.pauseCountsFrom)
        next.hesitationFrom = max(
            next.pauseCountsFrom,
            fix(hesitationFrom, Self.hesitationFromRange, defaults.hesitationFrom)
        )
        next.sentenceEndPauseShare = fix(sentenceEndPauseShare, Self.sentenceEndPauseShareRange, defaults.sentenceEndPauseShare)
        next.fillersPerMinute = fix(fillersPerMinute, Self.fillersPerMinuteRange, defaults.fillersPerMinute)
        next.skippedBelow = fix(skippedBelow, Self.skippedBelowRange, defaults.skippedBelow)
        next.changedBelow = max(next.skippedBelow, fix(changedBelow, Self.changedBelowRange, defaults.changedBelow))
        next.shortestRun = fix(shortestRun, Self.shortestRunRange, defaults.shortestRun)
        next.pitchFlatBelow = fix(pitchFlatBelow, Self.pitchFlatRange, defaults.pitchFlatBelow)
        next.pitchLivelyFrom = max(next.pitchFlatBelow, fix(pitchLivelyFrom, Self.pitchLivelyRange, defaults.pitchLivelyFrom))
        next.endingLevelBand = fix(endingLevelBand, Self.endingLevelBandRange, defaults.endingLevelBand)
        next.risingEndingsCount = min(
            max(risingEndingsCount, Self.risingEndingsCountRange.lowerBound),
            Self.risingEndingsCountRange.upperBound
        )
        next.risingEndingsShare = fix(risingEndingsShare, Self.risingEndingsShareRange, defaults.risingEndingsShare)
        next.shortestPitchSample = fix(shortestPitchSample, Self.shortestPitchSampleRange, defaults.shortestPitchSample)
        next.loudnessSteadyBelow = fix(loudnessSteadyBelow, Self.loudnessSteadyRange, defaults.loudnessSteadyBelow)
        next.trailOffDrop = fix(trailOffDrop, Self.trailOffDropRange, defaults.trailOffDrop)
        next.trailOffShare = fix(trailOffShare, Self.trailOffShareRange, defaults.trailOffShare)
        next.loudnessDrift = fix(loudnessDrift, Self.loudnessDriftRange, defaults.loudnessDrift)
        next.lookingWithinDegrees = fix(lookingWithinDegrees, Self.lookingWithinDegreesRange, defaults.lookingWithinDegrees).rounded()
        next.facingWithinDegrees = fix(facingWithinDegrees, Self.facingWithinDegreesRange, defaults.facingWithinDegrees).rounded()
        next.lookingShareFrom = fix(lookingShareFrom, Self.lookingShareFromRange, defaults.lookingShareFrom)
        return next
    }
}

/// The thresholds as last chosen, in the preferences. Nothing is written until
/// one is changed, and Reset takes the key away again, so an app whose
/// thresholds were never touched has no trace of them.
nonisolated struct CoachingThresholdStore {
    static let key = "coachingThresholds"

    var store: RecordingExportPreferenceStore = UserDefaults.standard

    var thresholds: CoachingThresholds {
        Self.thresholds(from: store.data(forKey: Self.key))
    }

    /// The thresholds in stored data, for a view that watches the key itself.
    /// Nothing, or data that cannot be read, is the defaults.
    static func thresholds(from data: Data?) -> CoachingThresholds {
        data.flatMap { try? JSONDecoder().decode(CoachingThresholds.self, from: $0) } ?? CoachingThresholds()
    }

    /// Keeps the thresholds, pulled into their ranges. The defaults are not
    /// written: they are what an empty store reads as.
    func remember(_ thresholds: CoachingThresholds) {
        let next = thresholds.clamped()
        guard next != CoachingThresholds() else {
            reset()
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(next) else { return }
        store.set(data, forKey: Self.key)
    }

    func reset() {
        store.set(nil, forKey: Self.key)
    }
}
