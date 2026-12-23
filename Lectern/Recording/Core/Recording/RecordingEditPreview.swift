//
//  RecordingEditPreview.swift
//  Lectern
//
//  The edit as one thing to play: the kept stretches of a recording laid end to
//  end, so that the editor does not have to seek over what was left out.
//

import AVFoundation
import Foundation

nonisolated enum RecordingEditPreview {
    /// What the preview needs of a clip's recording: loaded by the caller, as
    /// the tracks and length of a file are not read here.
    struct ClipSound {
        /// Kept so that the tracks stay valid.
        var asset: AVAsset
        var tracks: [AVAssetTrack]
        var duration: Double
    }

    /// A recording's picture and sound cut to the segments, with the levels and
    /// fades the export will have.
    ///
    /// - Parameters:
    ///   - clipSounds: The sound of the clips played in sequence, by the
    ///     number their segments carry. It is mixed in; their picture is shown
    ///     by the editor over this one, so here they are a gap.
    ///   - outputDuration: How long the export plays, so that a clip after the
    ///     last stretch is played too.
    static func item(
        of asset: AVAsset,
        segments: [RecordingAudioSegment],
        sourceDuration: Double?,
        clipSounds: [Int: ClipSound] = [:],
        outputDuration: Double? = nil
    ) -> (composition: AVMutableComposition, audioMix: AVAudioMix?) {
        let composition = AVMutableComposition()
        addPicture(
            of: asset,
            segments: segments.filter { $0.source == 0 },
            to: composition,
            holdingUntil: outputDuration
        )

        var sources = [0: asset.tracks(withMediaType: .audio)]
        for (number, clip) in clipSounds { sources[number] = clip.tracks }
        let parameters = RecordingEditedAudio.add(
            sources: sources,
            segments: segments,
            sourceDuration: sourceDuration,
            clipDurations: clipSounds.mapValues(\.duration),
            to: composition
        )

        guard !parameters.isEmpty else { return (composition, nil) }
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = parameters
        return (composition, audioMix)
    }

    /// The picture alone, for the camera. Where its file starts late or ends
    /// early there is nothing, so that it stays in step with the screen.
    static func addPicture(
        of asset: AVAsset,
        segments: [RecordingAudioSegment],
        to composition: AVMutableComposition,
        holdingUntil outputDuration: Double? = nil
    ) {
        guard let source = asset.tracks(withMediaType: .video).first,
              let track = composition.addMutableTrack(
                  withMediaType: .video,
                  preferredTrackID: kCMPersistentTrackID_Invalid
              )
        else {
            return
        }
        track.preferredTransform = source.preferredTransform

        let sourceRange = source.timeRange
        var reached = CMTime.zero
        for segment in RecordingAudioSegment.joiningContiguous(segments) {
            let wanted = segment.sourceRange
            let held = wanted.intersection(sourceRange)
            guard held.duration > .zero else { continue }

            let at = CMTimeAdd(segment.outputTime, CMTimeSubtract(held.start, wanted.start))
            if at > reached {
                track.insertEmptyTimeRange(CMTimeRange(start: reached, end: at))
            }
            do {
                try track.insertTimeRange(held, of: source, at: at)
                reached = CMTimeAdd(at, held.duration)
            } catch {
                print("⚠️  Failed to add a stretch to the preview: \(error.localizedDescription)")
            }
        }

        // A clip after everything else is part of what plays. A track's empty
        // time at the end does not count towards its length, so a little of
        // the picture is stretched over it, where the clip is shown in front.
        if let outputDuration {
            let missing = outputDuration - reached.seconds
            let slice = CMTimeRange(
                start: sourceRange.start,
                duration: CMTimeMinimum(sourceRange.duration, CMTime(value: 1, timescale: 10))
            )
            if missing > 0.001, slice.duration > .zero,
               (try? track.insertTimeRange(slice, of: source, at: reached)) != nil {
                track.scaleTimeRange(
                    CMTimeRange(start: reached, duration: slice.duration),
                    toDuration: CMTime(seconds: missing, preferredTimescale: 48_000)
                )
            }
        }
    }
}
