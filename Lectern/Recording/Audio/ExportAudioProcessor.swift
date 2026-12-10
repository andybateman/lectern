//
//  ExportAudioProcessor.swift
//  Lectern
//
//  Makes the sound track of an edited export when anything more than cutting
//  and mixing is asked of it: noise reduced, volume evened, and AAC at settings
//  of our choosing. Each stage writes a file for the next:
//  mix, noise, gain and limit, encode, and a measure of what came out.
//

import AVFoundation
import Foundation

nonisolated enum ExportAudioProcessor {
    /// Writes the processed track to `outputURL` as an .m4a.
    ///
    /// - Parameters:
    ///   - segments: The kept stretches, as the export's own mix uses.
    ///   - reducesNoise: Already gated by `ExportAudioPlan.canReduceNoise`.
    /// - Returns: Nil if it failed, when the caller makes the track as before.
    static func process(
        audioTracks: [AVAssetTrack],
        segments: [RecordingAudioSegment],
        sourceDuration: Double,
        options: RecordingExportAudioOptions,
        reducesNoise: Bool,
        outputURL: URL,
        progress: RecordingExportPassProgress? = nil
    ) async -> ExportAudioSummary? {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("lectern-audio-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }

        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

            var sourceChannels = 1
            for track in audioTracks {
                sourceChannels = max(sourceChannels, await channelCount(of: track))
            }
            let channels = ExportAudioPlan.channelCount(encoding: options.encoding, sourceChannels: sourceChannels)
            var summary = ExportAudioSummary()

            var current = work.appendingPathComponent("mix.caf")
            try writeMix(
                of: audioTracks,
                segments: segments,
                sourceDuration: sourceDuration,
                sourceChannels: min(sourceChannels, 2),
                channels: channels,
                to: current
            )
            progress?(0.3)

            if reducesNoise, options.noiseReduction > 0 {
                do {
                    let clean = work.appendingPathComponent("clean.caf")
                    try VoiceIsolationRenderer.render(
                        current,
                        to: clean,
                        amount: options.noiseReduction,
                        workDirectory: work
                    )
                    current = clean
                    summary.reducedNoise = true
                } catch {
                    print("⚠️  Noise reduction failed: \(error.localizedDescription)")
                    summary.notes.append("Noise could not be reduced, so it was left in.")
                }
            }
            progress?(0.6)

            var target: Double?
            if options.evenVolume {
                summary.loudnessBefore = try measure(current, channels: channels).loudness
                if let measured = summary.loudnessBefore {
                    let wanted = ExportAudioPlan.targetLoudness(options.targetLoudness, channels: channels)
                    target = wanted
                    summary.gain = ExportAudioPlan.gain(from: measured, to: wanted)
                    if summary.gain < wanted - measured {
                        summary.notes.append("The recording is very quiet, so it is still below the usual volume.")
                    }
                } else {
                    summary.notes.append("The sound is silent, so its volume was left as it is.")
                }
            }

            let limits = target != nil || summary.reducedNoise
            var ceiling = ExportAudioPlan.limiterCeiling
            let levelled = work.appendingPathComponent("levelled.caf")

            func render() async throws {
                var source = current
                if limits {
                    try? FileManager.default.removeItem(at: levelled)
                    try level(current, to: levelled, channels: channels, gain: summary.gain, ceiling: ceiling)
                    source = levelled
                }
                try await ExportAudioEncoder.encode(
                    source,
                    to: outputURL,
                    settings: ExportAudioPlan.encoding(for: options.encoding, channels: channels)
                )
                if target != nil {
                    let result = try measure(outputURL, channels: channels)
                    summary.loudnessAfter = result.loudness
                    summary.truePeakAfter = result.truePeak
                }
            }

            try await render()
            progress?(0.85)

            // The encoder moves peaks a little, and a limiter that worked hard
            // leaves the whole a little short. One correction settles both.
            if let target, let after = summary.loudnessAfter {
                let overshoot = (summary.truePeakAfter ?? -.infinity) - ExportAudioPlan.highestPeak
                let short = target - after
                if overshoot > 0 || abs(short) > ExportAudioPlan.loudnessTolerance {
                    summary.gain = min(summary.gain + short, ExportAudioPlan.mostGain)
                    ceiling -= max(0, overshoot + 0.1)
                    try await render()
                }
            }
            progress?(1)

            print("🎚️  \(summary.logLine)")
            return summary
        } catch {
            print("⚠️  Audio processing failed: \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
    }

    static func channelCount(of track: AVAssetTrack) async -> Int {
        guard let description = try? await track.load(.formatDescriptions).first,
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
        else {
            return 1
        }
        return max(1, Int(format.mChannelsPerFrame))
    }

    /// Integrated loudness in LUFS and true peak in dBTP.
    static func measure(_ url: URL, channels: Int) throws -> (loudness: Double?, truePeak: Double?) {
        var loudness = LoudnessMeter(channels: channels)
        var peak = TruePeak.Meter(channels: channels)
        try ExportAudioFile.read(url) { samples in
            loudness.append(samples)
            peak.append(samples)
        }
        return (loudness.integratedLoudness, peak.decibels)
    }

    private static func level(
        _ input: URL,
        to output: URL,
        channels: Int,
        gain: Double,
        ceiling: Double
    ) throws {
        let factor = Float(pow(10, gain / 20))
        var limiter = PeakLimiter(channels: channels, ceiling: ceiling)
        try ExportAudioFile.write(to: output, channels: channels) { append in
            try ExportAudioFile.read(input) { samples in
                try append(limiter.process(samples.map { channel in channel.map { $0 * factor } }))
            }
            try append(limiter.finish())
        }
    }

    // MARK: The mix

    /// The kept stretches of every sound track, at their levels and with the
    /// fades at the joins, brought to 48 kHz. The file is exactly as long as
    /// the edit, with silence wherever the take has none to give.
    private static func writeMix(
        of audioTracks: [AVAssetTrack],
        segments: [RecordingAudioSegment],
        sourceDuration: Double,
        sourceChannels: Int,
        channels: Int,
        to url: URL
    ) throws {
        let composition = AVMutableComposition()
        let parameters = RecordingEditedAudio.add(
            audioTracks,
            segments: segments,
            sourceDuration: sourceDuration,
            to: composition
        )
        guard !parameters.isEmpty else { throw ExportAudioError.unreadable("no sound track") }
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = parameters

        let reader = try AVAssetReader(asset: composition)
        // The rate is left alone: see CaptionAudioResampler for why.
        let output = AVAssetReaderAudioMixOutput(
            audioTracks: composition.tracks(withMediaType: .audio),
            audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: sourceChannels
            ]
        )
        output.audioMix = audioMix
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ExportAudioError.unreadable("unsupported audio track") }
        reader.add(output)
        guard reader.startReading() else {
            throw ExportAudioError.unreadable(reader.error?.localizedDescription ?? "reader failed to start")
        }

        let length = composition.duration.seconds
        let totalFrames = Int((length * ExportAudioPlan.sampleRate).rounded())

        try ExportAudioFile.write(to: url, channels: channels) { append in
            var rate = 0.0
            var resamplers: [CaptionAudioResampler] = []
            var read = 0
            var written = 0

            func emit(_ converted: [[Float]]) throws {
                let count = min(converted.first?.count ?? 0, totalFrames - written)
                guard count > 0 else { return }
                let kept = converted.map { Array($0[0..<count]) }
                // A mono microphone goes to both sides of a stereo file.
                try append((0..<channels).map { kept[min($0, kept.count - 1)] })
                written += count
            }

            func feed(_ native: [[Float]]) throws {
                guard rate != ExportAudioPlan.sampleRate else {
                    try emit(native)
                    return
                }
                try emit(native.indices.map { resamplers[$0].process(native[$0]) })
            }

            while let sampleBuffer = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer),
                      let description = CMSampleBufferGetFormatDescription(sampleBuffer),
                      let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
                else { continue }

                var interleaved = [Float](repeating: 0, count: CMBlockBufferGetDataLength(blockBuffer) / 4)
                let status = interleaved.withUnsafeMutableBytes { bytes -> OSStatus in
                    guard let base = bytes.baseAddress else { return -1 }
                    return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: bytes.count, destination: base)
                }
                guard status == kCMBlockBufferNoErr, !interleaved.isEmpty else { continue }

                let count = max(1, Int(format.mChannelsPerFrame))
                if resamplers.isEmpty {
                    rate = format.mSampleRate
                    resamplers = (0..<count).map { _ in
                        CaptionAudioResampler(inputRate: rate, outputRate: ExportAudioPlan.sampleRate, zeroCrossings: 32)
                    }
                }
                var native = (0..<count).map { channel in
                    stride(from: channel, to: interleaved.count, by: count).map { interleaved[$0] }
                }

                // Each piece goes where its time says, so nothing slides.
                let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                let expected = time.isNumeric ? Int((time.seconds * rate).rounded()) : read
                if expected > read + 1 {
                    try feed(Array(repeating: [Float](repeating: 0, count: expected - read), count: count))
                    read = expected
                } else if expected < read - 1 {
                    let overlap = min(read - expected, native[0].count)
                    native = native.map { Array($0.dropFirst(overlap)) }
                }
                guard !native[0].isEmpty else { continue }
                try feed(native)
                read += native[0].count
            }

            guard reader.status == .completed else {
                throw ExportAudioError.unreadable(reader.error?.localizedDescription ?? "reading stopped early")
            }
            guard !resamplers.isEmpty else { throw ExportAudioError.unreadable("no samples") }
            if rate != ExportAudioPlan.sampleRate {
                try emit(resamplers.indices.map { resamplers[$0].finish() })
            }
            while written < totalFrames {
                let silence = [Float](repeating: 0, count: min(ExportAudioFile.blockFrames, totalFrames - written))
                try emit(Array(repeating: silence, count: channels))
            }
        }
    }
}
