//
//  RecordingEditedAudio.swift
//  Lectern
//
//  The sound of an edit: the kept stretches laid end to end, with a very short
//  fade out and back in wherever footage was left out, so that a cut does not
//  click. The export and the editor's preview are both built here.
//

import AVFoundation
import Foundation

/// A stretch of the recording and where it lands in the export, in seconds.
nonisolated struct RecordingAudioSegment: Equatable, Sendable {
    /// Which recording it is of: 0 is the take being edited, and each clip added
    /// to the edit is another number.
    var source = 0
    var sourceStart: Double
    var duration: Double
    var outputStart: Double

    init(source: Int = 0, sourceStart: Double, duration: Double, outputStart: Double) {
        self.source = source
        self.sourceStart = sourceStart
        self.duration = duration
        self.outputStart = outputStart
    }

    var sourceEnd: Double { sourceStart + duration }

    /// Whether footage is left out between this and the next. Another recording
    /// is always a skip.
    func isFollowedByASkip(to next: RecordingAudioSegment) -> Bool {
        source != next.source
            || abs(next.sourceStart - sourceEnd) > 0.001
            // A clip put between two stretches that follow on in the recording.
            || abs(next.outputStart - (outputStart + duration)) > 0.001
    }

    /// A sample of the recorder's sound. Times are rounded to the nearest one:
    /// rounded down, one stretch could start before or after the one ahead of
    /// it ends, which clicks.
    private static func ticks(_ seconds: Double) -> CMTime {
        CMTime(value: CMTimeValue((seconds * 48_000).rounded()), timescale: 48_000)
    }

    var outputTime: CMTime {
        Self.ticks(outputStart)
    }

    var outputRange: CMTimeRange {
        CMTimeRange(start: outputTime, end: Self.ticks(outputStart + duration))
    }

    var sourceRange: CMTimeRange {
        CMTimeRange(start: Self.ticks(sourceStart), duration: outputRange.duration)
    }

    /// Stretches that follow on in the recording, as two halves of a split do,
    /// are one stretch of sound.
    static func joiningContiguous(_ segments: [RecordingAudioSegment]) -> [RecordingAudioSegment] {
        segments.reduce(into: []) { result, segment in
            if let last = result.last, !last.isFollowedByASkip(to: segment) {
                result[result.count - 1].duration = segment.outputStart + segment.duration - last.outputStart
            } else {
                result.append(segment)
            }
        }
    }
}

nonisolated enum RecordingJoinFades {
    /// Long enough not to click, too short to be heard as a fade. AVFoundation
    /// takes this long to move a track from silence to full, so a shorter ramp
    /// would stop part way and still click.
    static let length = 0.025

    /// A recording's length is not exact to the last few milliseconds.
    private static let tailTolerance = 0.05

    struct Ramp: Equatable, Sendable {
        var range: CMTimeRange
        /// From silence up to the track's level, or down to silence.
        var rises: Bool
    }

    /// The fades of an export made of these stretches, in order. Footage left
    /// out before the first or after the last counts as a cut too. No fade is
    /// longer than half of its stretch, and none overlaps another.
    ///
    /// - Parameters:
    ///   - sourceDuration: Of the recording, or nil if not known.
    ///   - clipDurations: Of each clip's recording, by source number, where known.
    static func ramps(
        for segments: [RecordingAudioSegment],
        sourceDuration: Double? = nil,
        clipDurations: [Int: Double] = [:]
    ) -> [Ramp] {
        let segments = RecordingAudioSegment.joiningContiguous(segments)
        var ramps: [Ramp] = []
        var reached = CMTime.zero

        func add(from start: CMTime, to end: CMTime, rises: Bool) {
            let start = CMTimeMaximum(start, reached)
            guard end > start else { return }
            ramps.append(Ramp(range: CMTimeRange(start: start, end: end), rises: rises))
            reached = end
        }

        for (index, segment) in segments.enumerated() {
            // Joined above, so there is a skip between any two that are left.
            let skippedBefore = index > 0 || segment.sourceStart > 0.001
            let recordingLength = segment.source == 0 ? sourceDuration : clipDurations[segment.source]
            let skippedAfter = index + 1 < segments.count
                || (recordingLength.map { segment.sourceEnd < $0 - tailTolerance } ?? false)
            guard skippedBefore || skippedAfter else { continue }

            let range = segment.outputRange
            let fade = CMTimeMinimum(
                CMTime(seconds: length, preferredTimescale: 48_000),
                CMTimeMultiplyByRatio(range.duration, multiplier: 1, divisor: 2)
            )
            if skippedBefore {
                add(from: range.start, to: CMTimeAdd(range.start, fade), rises: true)
            }
            if skippedAfter {
                add(from: CMTimeSubtract(range.end, fade), to: range.end, rises: false)
            }
        }
        return ramps
    }
}

nonisolated enum RecordingEditedAudio {
    /// How loud each of a take's sound tracks is when they are mixed.
    static func volume(forTrackAt index: Int, of trackCount: Int) -> Float {
        guard trackCount > 1 else { return 1.0 }

        // AVAssetWriter adds system audio before microphone audio. Keep headroom
        // when both are present so playback apps do not clip while summing.
        return index == 0 ? 0.55 : 0.85
    }

    /// Adds each sound track of a take to a composition, cut to the segments.
    /// - Returns: The mix that goes with them: levels and fades.
    static func add(
        _ audioTracks: [AVAssetTrack],
        segments: [RecordingAudioSegment],
        sourceDuration: Double?,
        to composition: AVMutableComposition
    ) -> [AVMutableAudioMixInputParameters] {
        add(sources: [0: audioTracks], segments: segments, sourceDuration: sourceDuration, to: composition)
    }

    /// Adds the sound tracks of the take and of the clips added to it, each
    /// cut to its own segments, with the fades at every join between them.
    ///
    /// - Parameters:
    ///   - sources: Each recording's sound tracks, by the number its segments
    ///     carry. 0 is the take.
    ///   - clipDurations: The length of each clip's recording, so that the end
    ///     of a clip that stops short of it is faded.
    ///   - only: Adds the tracks of this source alone, with the fades the whole
    ///     programme has, so that each can be made apart and put back together.
    static func add(
        sources: [Int: [AVAssetTrack]],
        segments: [RecordingAudioSegment],
        sourceDuration: Double?,
        clipDurations: [Int: Double] = [:],
        only: Int? = nil,
        to composition: AVMutableComposition
    ) -> [AVMutableAudioMixInputParameters] {
        let ramps = RecordingJoinFades.ramps(for: segments, sourceDuration: sourceDuration, clipDurations: clipDurations)
        let joined = RecordingAudioSegment.joiningContiguous(segments)

        var parameters: [AVMutableAudioMixInputParameters] = []
        for source in sources.keys.sorted() where only.map({ $0 == source }) ?? true {
            let audioTracks = sources[source] ?? []
            let mine = joined.filter { $0.source == source }
            for (index, audioTrack) in audioTracks.enumerated() {
                guard let track = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                    continue
                }

                for segment in mine {
                    do {
                        try track.insertTimeRange(segment.sourceRange, of: audioTrack, at: segment.outputTime)
                    } catch {
                        print("⚠️  Failed to insert edited audio segment: \(error.localizedDescription)")
                    }
                }

                let level = volume(forTrackAt: index, of: audioTracks.count)
                let input = AVMutableAudioMixInputParameters(track: track)
                // A fade in at the very start sets the level itself.
                if !(ramps.first.map { $0.rises && $0.range.start == .zero } ?? false) {
                    input.setVolume(level, at: .zero)
                }
                for ramp in ramps {
                    input.setVolumeRamp(
                        fromStartVolume: ramp.rises ? 0 : level,
                        toEndVolume: ramp.rises ? level : 0,
                        timeRange: ramp.range
                    )
                }
                parameters.append(input)
            }
        }
        return parameters
    }
}
