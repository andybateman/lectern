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
    /// A recording's picture and sound cut to the segments, with the levels and
    /// fades the export will have.
    static func item(
        of asset: AVAsset,
        segments: [RecordingAudioSegment],
        sourceDuration: Double?
    ) -> (composition: AVMutableComposition, audioMix: AVAudioMix?) {
        let composition = AVMutableComposition()
        addPicture(of: asset, segments: segments, to: composition)

        let parameters = RecordingEditedAudio.add(
            asset.tracks(withMediaType: .audio),
            segments: segments,
            sourceDuration: sourceDuration,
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
        to composition: AVMutableComposition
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

        var reached = CMTime.zero
        for segment in RecordingAudioSegment.joiningContiguous(segments) {
            let wanted = segment.sourceRange
            let held = wanted.intersection(source.timeRange)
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
    }
}
