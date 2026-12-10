//
//  RecordingEditFrameGrid.swift
//  Lectern
//
//  The times a cut can be made at. A cut that starts on a frame keeps that
//  frame, where one placed by pointer position alone could start the picture
//  late.
//

import AVFoundation
import Foundation

nonisolated struct RecordingEditFrameGrid: Equatable, Sendable {
    /// What screen recordings are captured at. A still screen gives no frames,
    /// so their own count says little.
    static let screenFrameRate = 60.0

    let frameDuration: Double
    let duration: Double
    /// When the frames of the recording really are, in order. May be empty.
    let frameTimes: [Double]

    init(frameRate: Double, duration: Double, frameTimes: [Double] = []) {
        frameDuration = 1 / (frameRate.isFinite && frameRate >= 1 ? frameRate : 30)
        self.duration = max(duration, 0)
        self.frameTimes = frameTimes
    }

    /// The nearest place to cut: a real frame if there is one within half a
    /// frame, else a point of the regular grid. The end of the take counts.
    func snap(_ time: Double) -> Double {
        let time = min(max(0, time), duration)
        if duration - time <= frameDuration / 2 { return duration }

        // The first frame at or after the time, and the one before it.
        var low = 0
        var high = frameTimes.count
        while low < high {
            let middle = (low + high) / 2
            if frameTimes[middle] < time { low = middle + 1 } else { high = middle }
        }
        let nearest = [low - 1, low]
            .filter { frameTimes.indices.contains($0) }
            .map { frameTimes[$0] }
            .min { abs($0 - time) < abs($1 - time) }
        if let nearest, abs(nearest - time) <= frameDuration / 2, nearest <= duration {
            return max(0, nearest)
        }

        return min((time / frameDuration).rounded() * frameDuration, duration)
    }

    /// `frames` on from a time, backwards if negative.
    func step(from time: Double, frames: Int) -> Double {
        snap(time + Double(frames) * frameDuration)
    }

    /// The grid of a recording.
    static func load(videoURL: URL, isCameraOnly: Bool, duration: Double) -> RecordingEditFrameGrid {
        let track = AVURLAsset(url: videoURL).tracks(withMediaType: .video).first
        let nominal = Double(track?.nominalFrameRate ?? 0)
        let cameraRate = nominal >= 10 && nominal <= 120 ? nominal : 30
        return RecordingEditFrameGrid(
            frameRate: isCameraOnly ? cameraRate : screenFrameRate,
            duration: duration,
            frameTimes: track.map(frameTimes(of:)) ?? []
        )
    }

    /// Read from the file's tables, without touching the pictures.
    private static func frameTimes(of track: AVAssetTrack) -> [Double] {
        guard track.canProvideSampleCursors,
              let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder()
        else {
            return []
        }

        // A cursor counts in the track's own time, which an edit list can shift
        // from the time of the file.
        let offset = track.segments.first { !$0.isEmpty }
            .map { CMTimeSubtract($0.timeMapping.target.start, $0.timeMapping.source.start) } ?? .zero

        var times: [Double] = []
        repeat {
            let seconds = CMTimeGetSeconds(CMTimeAdd(cursor.presentationTimeStamp, offset))
            if seconds.isFinite { times.append(seconds) }
        } while times.count < 1_000_000 && cursor.stepInDecodeOrder(byCount: 1) == 1
        return times.sorted()
    }
}
