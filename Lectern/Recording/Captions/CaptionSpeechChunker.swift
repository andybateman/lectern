//
//  CaptionSpeechChunker.swift
//  Lectern
//
//  Splits a recording into pieces for a speech model that takes a whole piece
//  at a time. Long audio decoded in one go costs gigabytes and garbles words,
//  and a cut in mid-sentence breaks the text, so the cuts go in the longest
//  pauses.
//

import Foundation

nonisolated enum CaptionSpeechChunker {
    /// A run of sound longer than this, with no pause in it, is cut anyway.
    static let longestUnbrokenSound = 40.0
    /// A piece with less sound than this is noise, and noise alone makes the
    /// model invent words.
    static let leastSound = 0.3

    /// Pieces to decode one at a time, in seconds from the start of the audio.
    ///
    /// - Parameter quietestTime: Where to cut sound that has no pause. Without
    ///   it such sound is cut half way.
    static func chunks(
        voice: CaptionVoiceActivity,
        maximumLength: Double = 20,
        padding: Double = 0.3,
        quietestTime: ((ClosedRange<Double>) -> Double)? = nil
    ) -> [ClosedRange<Double>] {
        let sounds = voice.intervals.flatMap { cut($0, quietestTime: quietestTime) }
        guard !sounds.isEmpty else { return [] }

        func groups(_ range: ClosedRange<Int>) -> [ClosedRange<Int>] {
            let first = range.lowerBound
            let last = range.upperBound
            guard first < last, sounds[last].upperBound - sounds[first].lowerBound > maximumLength else {
                return [range]
            }
            func pause(after index: Int) -> Double {
                sounds[index + 1].lowerBound - sounds[index].upperBound
            }
            var longest = first
            for index in first..<last where pause(after: index) > pause(after: longest) {
                longest = index
            }
            return groups(first...longest) + groups((longest + 1)...last)
        }

        return groups(0...(sounds.count - 1)).compactMap { group in
            let sound = group.reduce(0) { $0 + sounds[$1].upperBound - sounds[$1].lowerBound }
            guard sound >= leastSound else { return nil }

            let start = sounds[group.lowerBound].lowerBound
            let end = sounds[group.upperBound].upperBound
            // Never past the middle of the pause shared with a neighbour.
            let earliest = group.lowerBound == 0
                ? 0
                : (sounds[group.lowerBound - 1].upperBound + start) / 2
            let latest = group.upperBound == sounds.count - 1
                ? voice.duration
                : (end + sounds[group.upperBound + 1].lowerBound) / 2
            return max(earliest, start - padding)...min(latest, end + padding)
        }
    }

    /// Sound with no pause for too long, cut at its quietest moment near the
    /// middle. This is the one place a cut may fall in sound.
    private static func cut(
        _ sound: ClosedRange<Double>,
        quietestTime: ((ClosedRange<Double>) -> Double)?
    ) -> [ClosedRange<Double>] {
        let length = sound.upperBound - sound.lowerBound
        guard length > longestUnbrokenSound else { return [sound] }

        let middle = (sound.lowerBound + length / 3)...(sound.upperBound - length / 3)
        let wanted = quietestTime?(middle) ?? (middle.lowerBound + middle.upperBound) / 2
        let time = min(middle.upperBound, max(middle.lowerBound, wanted))
        return cut(sound.lowerBound...time, quietestTime: quietestTime)
            + cut(time...sound.upperBound, quietestTime: quietestTime)
    }

    /// The middle of the quietest 10 ms of `samples` within `range`.
    static func quietestTime(
        in samples: [Float],
        range: ClosedRange<Double>,
        sampleRate: Int = CaptionAudioReader.sampleRate
    ) -> Double {
        let frame = sampleRate / 100
        var quietest = (energy: Float.infinity, time: (range.lowerBound + range.upperBound) / 2)
        var start = max(0, Int(range.lowerBound * Double(sampleRate)))
        let end = min(samples.count, Int(range.upperBound * Double(sampleRate)))
        while start + frame <= end {
            var energy: Float = 0
            for index in start..<(start + frame) {
                energy += samples[index] * samples[index]
            }
            if energy < quietest.energy {
                quietest = (energy, Double(start + frame / 2) / Double(sampleRate))
            }
            start += frame
        }
        return quietest.time
    }
}
