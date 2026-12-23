//
//  PitchTracker.swift
//  Lectern
//
//  The pitch of a voice, found with the YIN method (de Cheveigne and Kawahara,
//  2002) over the 16 kHz mono sound the speech models take. No model and no
//  other program: sums over short stretches of the samples, with Accelerate
//  doing the dot products.
//
//  For each 10 ms step it looks at a 32 ms window and finds the lags at which
//  the sound repeats itself, then keeps the likeliest. A second pass narrows the
//  range to what the speaker's own voice does, which removes most jumps of an
//  octave, and the track is cleaned: single odd frames, jumps that do not hold
//  and very short stretches go.
//
//  It is accurate enough to say whether a voice moved by two semitones or by
//  four, and whether a sentence ended going up, level or down. It is not a
//  scoring instrument and does not match any other tool to the decimal.
//

import Accelerate
import Foundation

/// One place in a frame where the sound repeats itself.
nonisolated struct PitchCandidate: Equatable, Sendable {
    /// The repeat length in samples, between samples.
    var lag: Float
    /// How unlike itself the sound is at that lag: 0 is a perfect repeat.
    var dip: Float
}

nonisolated enum PitchTracker {
    static let sampleRate = 16_000.0
    /// Samples between one frame and the next: 10 ms.
    static let hop = 160
    /// Samples compared at each lag: 32 ms.
    static let window = 512
    /// The longest repeat looked for: 70 Hz.
    static let longestLag = 229
    /// The shortest: about 457 Hz.
    static let shortestLag = 35
    /// Lags beyond the longest, so that the last one has neighbours to interpolate with.
    private static let spareLags = 2
    /// Samples a frame needs: the window and the longest lag.
    static let frameSampleCount = window + longestLag + spareLags
    /// A dip under this is a repeat, and under the first the lag is taken at once.
    static let firstDip: Float = 0.15
    static let voicedDip: Float = 0.2
    /// The most candidates kept for a frame.
    private static let mostCandidates = 8

    /// Lags in samples for a frequency range.
    static func lagRange(hertz: ClosedRange<Double>) -> ClosedRange<Float> {
        Float(sampleRate / hertz.upperBound)...Float(sampleRate / hertz.lowerBound)
    }

    static func hertz(forLag lag: Float) -> Double {
        sampleRate / Double(lag)
    }

    /// The places the sound repeats itself in one frame. `samples` holds
    /// `frameSampleCount` of them, from the start of the window. Nothing for
    /// silence, which has no pitch.
    static func candidates(in samples: UnsafePointer<Float>) -> [PitchCandidate] {
        let lags = longestLag + spareLags
        // Running sum of squares, so that the energy of any shifted window is a difference.
        var squares = [Double](repeating: 0, count: window + lags + 1)
        for index in 0..<(window + lags) {
            let sample = Double(samples[index])
            squares[index + 1] = squares[index] + sample * sample
        }
        let energy = squares[window]
        guard energy / Double(window) > 1e-9 else { return [] }

        // Difference function, then each lag against the average of those before it.
        var normalised = [Float](repeating: 1, count: lags + 1)
        var runningSum = 0.0
        for lag in 1...lags {
            var cross: Float = 0
            vDSP_dotpr(samples, 1, samples + lag, 1, &cross, vDSP_Length(window))
            let shifted = squares[lag + window] - squares[lag]
            let difference = max(0, energy + shifted - 2 * Double(cross))
            runningSum += difference
            normalised[lag] = runningSum > 0 ? Float(difference * Double(lag) / runningSum) : 1
        }

        var found: [PitchCandidate] = []
        for lag in max(2, shortestLag)...longestLag {
            let dip = normalised[lag]
            guard dip < voicedDip, dip < normalised[lag - 1], dip <= normalised[lag + 1] else { continue }
            // A parabola through the three points round the dip.
            let before = normalised[lag - 1]
            let after = normalised[lag + 1]
            let curve = before - 2 * dip + after
            let offset: Float = abs(curve) > 1e-9 ? max(-1, min(1, (before - after) / (2 * curve))) : 0
            found.append(PitchCandidate(lag: Float(lag) + offset, dip: dip))
            if found.count == mostCandidates { break }
        }
        return found
    }

    /// The lag a frame's candidates give within a range, nil if none repeat well
    /// enough. The first dip under 0.15 wins, as in the method: a longer lag
    /// that also repeats is the same pitch an octave down.
    static func choose(from candidates: [PitchCandidate], within range: ClosedRange<Float>) -> Float? {
        let inRange = candidates.filter { range.contains($0.lag) }
        if let first = inRange.first(where: { $0.dip < firstDip }) { return first.lag }
        guard let best = inRange.min(by: { $0.dip < $1.dip }), best.dip < voicedDip else { return nil }
        return best.lag
    }
}
