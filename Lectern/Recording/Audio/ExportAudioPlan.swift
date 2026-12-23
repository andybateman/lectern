//
//  ExportAudioPlan.swift
//  Lectern
//
//  The choices made about an export's sound before any of it is read: how it is
//  encoded, how loud it should be and whether noise may be reduced.
//

import Foundation

/// What the processing did, and what the user should be told.
nonisolated struct ExportAudioSummary: Equatable, Sendable {
    /// LUFS before and after, nil where not measured.
    var loudnessBefore: Double?
    var loudnessAfter: Double?
    /// True peak of the written file, in dBTP.
    var truePeakAfter: Double?
    var gain = 0.0
    var reducedNoise = false
    var notes: [String] = []

    var logLine: String {
        func figure(_ value: Double?) -> String {
            value.map { String(format: "%.1f", $0) } ?? "not measured"
        }
        return "Sound: \(figure(loudnessBefore)) LUFS to \(figure(loudnessAfter)) LUFS, "
            + "peak \(figure(truePeakAfter)) dBTP, gain \(String(format: "%+.1f", gain)) dB"
            + (reducedNoise ? ", noise reduced" : "")
    }
}

/// What the AAC encoder is asked for.
nonisolated struct ExportAudioFormat: Equatable, Sendable {
    var sampleRate: Double
    var channels: Int
    var bitRate: Int
}

nonisolated enum ExportAudioPlan {
    /// Processing is done at this rate, whatever the take was recorded at.
    static let sampleRate = 48_000.0
    /// A recording this much too quiet is not raised the whole way: it would
    /// be mostly noise.
    static let mostGain = 20.0
    /// The limiter holds true peaks here. The encoder adds a little on top, and
    /// what is written must stay at or under `highestPeak`.
    static let limiterCeiling = -1.5
    static let highestPeak = -1.0
    /// Further from the target than this and the pass is run again.
    static let loudnessTolerance = 0.5

    /// The channels of the exported track.
    ///
    /// - Parameter sourceChannels: The most of any of the take's tracks.
    static func channelCount(encoding: RecordingExportAudioEncoding, sourceChannels: Int) -> Int {
        if case .aac(_, let channels, _) = encoding {
            return min(max(channels, 1), 2)
        }
        return min(max(sourceChannels, 1), 2)
    }

    static func encoding(for requested: RecordingExportAudioEncoding, channels: Int) -> ExportAudioFormat {
        if case .aac(let sampleRate, _, let bitRate) = requested {
            return ExportAudioFormat(sampleRate: sampleRate, channels: channels, bitRate: bitRate)
        }
        return ExportAudioFormat(sampleRate: sampleRate, channels: channels, bitRate: channels > 1 ? 192_000 : 128_000)
    }

    /// A mono file plays through both speakers, so it is made 3 LU quieter to
    /// sound the same as a stereo one at the target.
    static func targetLoudness(_ stereoTarget: Double, channels: Int) -> Double {
        channels > 1 ? stereoTarget : stereoTarget - 3
    }

    static func gain(from measured: Double, to target: Double) -> Double {
        min(target - measured, mostGain)
    }

    /// What each recording in an edit needs to come to `target`, when the take
    /// and its clips were recorded at different volumes.
    ///
    /// The take's gain is applied to the whole at the end, as it is without
    /// clips, so each clip's is given relative to it: the clip ends at the same
    /// level either way. A recording that is silent has no gain.
    ///
    /// - Parameter measured: Integrated loudness by source number (0 is the
    ///   take); left out where the recording is silent.
    /// - Returns: The take's gain, and the gain each source needs beyond it.
    static func perSourceGains(
        measured: [Int: Double],
        target: Double
    ) -> (take: Double, relative: [Int: Double]) {
        let gains = measured.mapValues { gain(from: $0, to: target) }
        let take = gains[0] ?? 0
        return (take, gains.mapValues { $0 - take })
    }

    /// Noise is only reduced where the one track is the microphone: voice
    /// isolation would strip the sound of whatever the computer was playing.
    /// A screen take records the computer in stereo and the microphone in mono.
    ///
    /// - Parameter channelCounts: Of each of the take's sound tracks.
    static func canReduceNoise(channelCounts: [Int], isCameraOnly: Bool) -> Bool {
        guard channelCounts.count == 1 else { return false }
        return isCameraOnly || channelCounts[0] == 1
    }
}
