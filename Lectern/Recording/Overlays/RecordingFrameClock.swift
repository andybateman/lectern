//
//  RecordingFrameClock.swift
//  Lectern
//
//  The edited export is drawn once for each frame of the take. A camera take
//  has a steady stream of them, but a screen take sends none while nothing
//  moves, so a picture fading in over a still desktop would jump rather than
//  fade. This says when to draw extra frames from the held picture, and only
//  inside the stretches where something is changing. With none of those, which
//  is every export without pictures over the video, it says never.
//

import Foundation

nonisolated enum RecordingFrameClock {
    /// A gap this many times the frame step is a gap, not a late frame.
    static let gapFactor = 1.5

    /// The export times to draw extra frames at, between the last frame drawn
    /// and the next one.
    /// - Parameters:
    ///   - last: When the last frame was drawn.
    ///   - next: When the next one comes.
    ///   - rate: Frames a second to fill at.
    ///   - active: The stretches where something changes, in export time.
    static func fillTimes(after last: Double, before next: Double, rate: Double, active: [ClosedRange<Double>]) -> [Double] {
        guard !active.isEmpty, rate > 0, rate.isFinite else { return [] }
        let step = 1 / rate
        guard next - last > gapFactor * step else { return [] }
        var times: [Double] = []
        var time = last + step
        while time < next - step / 2 {
            if active.contains(where: { $0.contains(time) }) { times.append(time) }
            time += step
        }
        return times
    }

    /// The stretches a picture is fading in or out, in export time, from its
    /// runs and fades. The middle of a picture, where nothing changes, is not
    /// one of them.
    static func fadeWindows(of runs: [OverlayRun], fadeIn: Double, fadeOut: Double) -> [ClosedRange<Double>] {
        guard let first = runs.first, let last = runs.last else { return [] }
        var windows: [ClosedRange<Double>] = []
        if fadeIn > 0 {
            windows.append(first.output.lowerBound...(first.output.lowerBound + fadeIn))
        }
        if fadeOut > 0 {
            windows.append((last.output.upperBound - fadeOut)...last.output.upperBound)
        }
        return windows
    }
}
