//
//  LoudnessMeter.swift
//  Lectern
//
//  How loud sound is, as ITU-R BS.1770-4 measures it, and how high its peaks
//  reach between samples. Both take sound at 48 kHz in pieces of any size, one
//  array for each channel.
//

import Accelerate
import Foundation

/// A second order filter.
nonisolated struct AudioBiquad {
    private let b0, b1, b2, a1, a2: Double
    private var z1 = 0.0
    private var z2 = 0.0

    init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    /// Removes rumble and hum below `frequency`.
    static func highPass(frequency: Double, sampleRate: Double) -> AudioBiquad {
        let omega = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(omega) / 2.squareRoot()
        let cosine = cos(omega)
        let a0 = 1 + alpha
        return AudioBiquad(
            b0: (1 + cosine) / 2 / a0,
            b1: -(1 + cosine) / a0,
            b2: (1 + cosine) / 2 / a0,
            a1: -2 * cosine / a0,
            a2: (1 - alpha) / a0
        )
    }

    mutating func process(_ input: Double) -> Double {
        let output = b0 * input + z1
        z1 = b1 * input - a1 * output + z2
        z2 = b2 * input - a2 * output
        return output
    }
}

nonisolated struct LoudnessMeter {
    /// 100 ms: blocks of 400 ms begin this far apart.
    private static let hop = 4_800
    private static let hopsPerBlock = 4
    private static let absoluteGate = -70.0
    private static let relativeGate = -10.0

    private var filters: [[AudioBiquad]]
    private var hopEnergy = 0.0
    private var hopCount = 0
    /// The summed squares of each finished hop, over all channels.
    private var hops: [Double] = []

    init(channels: Int) {
        // The weighting of the standard for 48 kHz: a high shelf, then a high pass.
        let shelf = AudioBiquad(
            b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285,
            a1: -1.69065929318241, a2: 0.73248077421585
        )
        let highPass = AudioBiquad(b0: 1, b1: -2, b2: 1, a1: -1.99004745483398, a2: 0.99007225036621)
        filters = Array(repeating: [shelf, highPass], count: max(channels, 1))
    }

    mutating func append(_ channels: [[Float]]) {
        guard let frames = channels.first?.count else { return }
        let count = min(channels.count, filters.count)
        for frame in 0..<frames {
            for channel in 0..<count {
                var value = Double(channels[channel][frame])
                value = filters[channel][0].process(value)
                value = filters[channel][1].process(value)
                hopEnergy += value * value
            }
            hopCount += 1
            if hopCount == Self.hop {
                hops.append(hopEnergy)
                hopEnergy = 0
                hopCount = 0
            }
        }
    }

    /// In LUFS. Nil for silence, or less than 400 ms of sound.
    var integratedLoudness: Double? {
        guard hops.count >= Self.hopsPerBlock else { return nil }
        let blockFrames = Double(Self.hop * Self.hopsPerBlock)
        let blocks = (0...(hops.count - Self.hopsPerBlock)).map { first in
            hops[first..<(first + Self.hopsPerBlock)].reduce(0, +) / blockFrames
        }
        func loudness(_ energy: Double) -> Double { -0.691 + 10 * log10(energy) }
        func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }

        let heard = blocks.filter { $0 > 0 && loudness($0) > Self.absoluteGate }
        guard !heard.isEmpty else { return nil }
        // Quiet stretches between phrases do not count against the whole.
        let gate = loudness(mean(heard)) + Self.relativeGate
        let loud = heard.filter { loudness($0) > gate }
        guard !loud.isEmpty else { return nil }
        return loudness(mean(loud))
    }
}

/// Reads between the samples, at four times the rate, where a playback chain
/// can reach higher than any sample does.
nonisolated enum TruePeak {
    private static let reach = 6

    /// For the points a quarter, half and three quarters of the way to the next
    /// sample: a sinc, windowed, over the samples either side.
    private static let phases: [[Float]] = [0.25, 0.5, 0.75].map { offset in
        let taps = (-reach + 1...reach).map { index -> Double in
            let x = Double(index) - offset
            let window = 0.5 + 0.5 * cos(Double.pi * x / Double(reach))
            return sin(Double.pi * x) / (Double.pi * x) * window
        }
        let sum = taps.reduce(0, +)
        return taps.map { Float($0 / sum) }
    }

    /// For each sample, the highest the signal reaches from it up to the next.
    static func envelope(of samples: [Float]) -> [Float] {
        let count = samples.count
        guard count > 0 else { return [] }
        let silence = [Float](repeating: 0, count: reach)
        let padded = silence.dropFirst() + samples + silence
        var peaks = [Float](repeating: 0, count: count)
        vDSP_vabs(samples, 1, &peaks, 1, vDSP_Length(count))
        var between = [Float](repeating: 0, count: count)
        let input = Array(padded)
        for taps in phases {
            vDSP_conv(input, 1, taps, 1, &between, 1, vDSP_Length(count), vDSP_Length(taps.count))
            vDSP_vmaxmg(peaks, 1, between, 1, &peaks, 1, vDSP_Length(count))
        }
        return peaks
    }

    /// The peak of sound handed over in pieces.
    struct Meter {
        private var tails: [[Float]]
        private var peak: Float = 0

        init(channels: Int) {
            tails = Array(repeating: [], count: max(channels, 1))
        }

        mutating func append(_ channels: [[Float]]) {
            for index in 0..<min(channels.count, tails.count) {
                // A sample is read once the ones around it are all known.
                let joined = tails[index] + channels[index]
                let first = tails[index].isEmpty ? 0 : TruePeak.reach
                let end = joined.count - TruePeak.reach
                if end > first {
                    peak = max(peak, TruePeak.envelope(of: joined)[first..<end].max() ?? 0)
                }
                tails[index] = Array(joined.suffix(TruePeak.reach * 2))
            }
        }

        /// In dBTP, nil for silence.
        var decibels: Double? {
            let rest = tails.map { TruePeak.envelope(of: $0).dropFirst(TruePeak.reach).max() ?? 0 }
            let highest = max(peak, rest.max() ?? 0)
            return highest > 0 ? 20 * log10(Double(highest)) : nil
        }
    }
}
