//
//  PeakLimiter.swift
//  Lectern
//
//  Turns the sound down around any peak that would pass the ceiling. It looks
//  ahead, so the level is already down as the peak arrives, and it adds no
//  delay: what comes out lines up with what went in, to the sample.
//

import Foundation

nonisolated struct PeakLimiter {
    /// 5 ms at 48 kHz.
    static let lookAhead = 240
    /// 80 ms at 48 kHz.
    private static let release = 3_840.0
    /// What true peak reading needs on either side of a sample.
    private static let context = 12

    private let ceiling: Float
    private let channels: Int
    /// Sound received and not yet given back.
    private var pending: [[Float]]
    /// The last of what was given back, for reading true peaks at the seam.
    private var before: [[Float]]
    /// The gain of the `lookAhead` frames before `pending`, newest last.
    private var recentGains: [Float]
    private var held: Float = 1
    private var started = false

    /// - Parameter ceiling: In dBTP.
    init(channels: Int, ceiling: Double) {
        self.channels = max(channels, 1)
        self.ceiling = Float(pow(10, ceiling / 20))
        pending = Array(repeating: [], count: self.channels)
        before = Array(repeating: [], count: self.channels)
        recentGains = Array(repeating: 1, count: Self.lookAhead)
    }

    /// Returns as much as can be settled, which trails the input by the look
    /// ahead. `finish` gives the rest.
    mutating func process(_ input: [[Float]]) -> [[Float]] {
        for index in 0..<min(channels, input.count) {
            pending[index] += input[index]
        }
        return emit(max(0, pending[0].count - Self.lookAhead - Self.context))
    }

    mutating func finish() -> [[Float]] {
        emit(pending[0].count)
    }

    private mutating func emit(_ count: Int) -> [[Float]] {
        guard count > 0 else { return Array(repeating: [], count: channels) }

        // What each frame would need on its own to stay under the ceiling.
        let known = min(pending[0].count, count + Self.lookAhead)
        var needed = [Float](repeating: 1, count: known)
        for channel in 0..<channels {
            let head = before[channel]
            let end = min(pending[channel].count, known + Self.context)
            let peaks = TruePeak.envelope(of: head + pending[channel][0..<end])
            for frame in 0..<known {
                // A peak between two samples counts against both.
                let here = peaks[head.count + frame]
                let previous = head.count + frame > 0 ? peaks[head.count + frame - 1] : 0
                let peak = max(here, previous)
                if peak > ceiling {
                    needed[frame] = min(needed[frame], ceiling / peak)
                }
            }
        }

        // The least any of the frames just ahead needs.
        var ahead = [Float](repeating: 1, count: count)
        var window: [Int] = []
        var head = 0
        var next = 0
        for frame in 0..<count {
            while next < min(known, frame + Self.lookAhead) {
                while window.count > head, let last = window.last, needed[last] >= needed[next] {
                    window.removeLast()
                }
                window.append(next)
                next += 1
            }
            while window.count > head, window[head] < frame {
                head += 1
            }
            ahead[frame] = window.count > head ? needed[window[head]] : 1
        }

        // Let go slowly, then average over the look ahead, which turns a step
        // down into a slope. Every frame averaged is one that saw the peak
        // coming, so the result is never above what the peak needs.
        let rise = Float(1 - exp(-1 / Self.release))
        // Sound that opens on a peak starts already turned down.
        if !started {
            started = true
            held = ahead[0]
            recentGains = Array(repeating: ahead[0], count: Self.lookAhead)
        }
        var gains = recentGains
        gains.reserveCapacity(gains.count + count)
        for frame in 0..<count {
            held = min(ahead[frame], held + (1 - held) * rise)
            gains.append(held)
        }

        var sum = gains[0..<Self.lookAhead].reduce(0.0) { $0 + Double($1) }
        var smoothed = [Float](repeating: 1, count: count)
        for frame in 0..<count {
            sum += Double(gains[Self.lookAhead + frame]) - Double(gains[frame])
            smoothed[frame] = min(1, Float(sum / Double(Self.lookAhead)))
        }
        recentGains = Array(gains.suffix(Self.lookAhead))

        var output: [[Float]] = []
        for channel in 0..<channels {
            var samples = Array(pending[channel][0..<count])
            for frame in 0..<count where smoothed[frame] < 1 {
                samples[frame] *= smoothed[frame]
            }
            output.append(samples)
            before[channel] = Array((before[channel] + pending[channel][0..<count]).suffix(Self.context))
            pending[channel].removeFirst(count)
        }
        return output
    }
}
