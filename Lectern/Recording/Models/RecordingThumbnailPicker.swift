//
//  RecordingThumbnailPicker.swift
//  Lectern
//
//  Choosing the frame for the thumbnail: which moments to look at and which of
//  them to take. Pure, so the choice can be checked without a camera. The frames
//  come from the exported file, so its times are the export's own.
//

import CoreGraphics
import Foundation

/// What was seen at one moment of the export.
nonisolated struct ThumbnailCandidate: Equatable, Sendable {
    var time: Double
    var hasFace: Bool
    /// How wide open the eyes are, from `RecordingThumbnailPicker.eyeOpenness`.
    var eyeOpenness: Double?
    /// Vision's score for how good a picture of the face this is, 0 to 1.
    var quality: Double?
}

nonisolated enum RecordingThumbnailPicker {
    static let interval = 0.5
    static let maximumCandidates = 60
    /// An eye less open than this share of the typical one is a blink.
    static let blinkShare = 0.75

    /// Every half second from 0.5 s to 0.5 s before the end, further apart
    /// where that would be more than 60. A clip too short for that has its
    /// middle.
    static func candidateTimes(duration: Double) -> [Double] {
        guard duration.isFinite, duration > 0 else { return [] }
        let first = interval
        let last = duration - interval
        guard last >= first else { return [duration / 2] }

        let count = Int(((last - first) / interval).rounded(.down)) + 1
        let step = count > maximumCandidates ? (last - first) / Double(maximumCandidates - 1) : interval
        let total = min(count, maximumCandidates)
        return (0..<total).map { first + Double($0) * step }
    }

    /// The area an outline of an eye encloses over the square of its longest
    /// span, so that turning the head does not change it. Nil for something
    /// that is not an outline.
    static func eyeOpenness(outline: [CGPoint]) -> Double? {
        guard outline.count >= 3 else { return nil }
        var area = 0.0
        for index in outline.indices {
            let a = outline[index]
            let b = outline[(index + 1) % outline.count]
            area += Double(a.x * b.y - b.x * a.y)
        }
        area = abs(area) / 2

        var span = 0.0
        for i in outline.indices {
            for j in outline.indices where j > i {
                span = max(span, Double(hypot(outline[i].x - outline[j].x, outline[i].y - outline[j].y)))
            }
        }
        guard span > 0, area > 0 else { return nil }
        return area / (span * span)
    }

    /// A moment a quarter of the way in, at least a second, or the middle of a
    /// clip that is short.
    static func fallbackTime(duration: Double) -> Double {
        guard duration >= 2 else { return duration / 2 }
        return max(1, duration / 4)
    }

    /// The time to take the frame from.
    ///
    /// - Parameter avoiding: A stretch to keep clear of, where the name caption
    ///   is on screen. Ignored if it would leave nothing.
    static func pick(
        _ candidates: [ThumbnailCandidate],
        duration: Double,
        avoiding: ClosedRange<Double>? = nil
    ) -> Double {
        pick(candidates, duration: duration, avoidingAll: avoiding.map { [$0] } ?? [])
    }

    /// As above, keeping clear of several stretches: the name caption, and the
    /// pictures laid over the video. Ignored where it would leave nothing.
    static func pick(
        _ candidates: [ThumbnailCandidate],
        duration: Double,
        avoidingAll avoiding: [ClosedRange<Double>]
    ) -> Double {
        var pool = candidates
        if !avoiding.isEmpty {
            let clear = candidates.filter { candidate in !avoiding.contains { $0.contains(candidate.time) } }
            if !clear.isEmpty { pool = clear }
        }
        let withFace = pool.filter(\.hasFace)
        let opennesses = withFace.compactMap(\.eyeOpenness).sorted()
        var open = withFace
        if !opennesses.isEmpty {
            let median = opennesses[opennesses.count / 2]
            open = withFace.filter { ($0.eyeOpenness ?? median) >= blinkShare * median }
        }
        let target = fallbackTime(duration: duration)
        guard !open.isEmpty else {
            return clearOf(avoiding, time: target, duration: duration)
        }

        let best = open.compactMap(\.quality).max()
        let contenders = best.map { best in open.filter { ($0.quality ?? -1) >= best - 0.001 } } ?? open
        return contenders.min { abs($0.time - target) < abs($1.time - target) }?.time ?? target
    }

    /// `time`, or the end of the stretch when that is inside it and there is
    /// room after it.
    private static func clearOf(_ avoiding: [ClosedRange<Double>], time: Double, duration: Double) -> Double {
        var time = time
        // After each stretch it is in, which may bring it into the next.
        for _ in avoiding {
            guard let inside = avoiding.first(where: { $0.contains(time) }) else { break }
            let after = inside.upperBound + 0.1
            guard after <= duration - 0.5 else { return time }
            time = after
        }
        return time
    }
}
