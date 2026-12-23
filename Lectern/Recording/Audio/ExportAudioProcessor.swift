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

/// The sound of a clip played in sequence with the take, to be made apart from
/// the take's and put back with it.
nonisolated struct ExportSoundSource {
    /// The number the clip's segments carry: 1 or more, since 0 is the take.
    var source: Int
    var tracks: [AVAssetTrack]
    /// Seconds in the clip's whole recording, so that a clip that ends before
    /// it does is faded out.
    var duration: Double
    /// Whether noise may be reduced in it: see `ExportAudioPlan.canReduceNoise`.
    var reducesNoise: Bool
    /// Its sound is left as recorded: no noise taken out, no volume changed,
    /// and not counted when the rest is measured.
    var keepsOwnSound = false
}

/// What `mixClips` makes: the whole, the loudness it aims at, and any sound
/// held back to be put in at the end.
private nonisolated struct ClipMix {
    var url: URL
    var target: Double?
    var own: OwnSound?
}

/// Sound that is to be left as recorded, made apart from the rest and put in at
/// the end, where the whole is held under the limit.
private nonisolated struct OwnSound {
    var url: URL
    /// Where it plays, in frames of the whole, so that it is not measured.
    var ranges: [Range<Int>]
}

nonisolated enum ExportAudioProcessor {
    /// Writes the processed track to `outputURL` as an .m4a.
    ///
    /// - Parameters:
    ///   - segments: The kept stretches, as the export's own mix uses, and the
    ///     parts of the clips played in sequence with them, if any.
    ///   - clips: The sound of those clips. Each is made on its own and the whole
    ///     put together, so that every one has the levelling and the noise
    ///     reduction its own recording needs.
    ///   - reducesNoise: Already gated by `ExportAudioPlan.canReduceNoise`.
    /// - Returns: Nil if it failed, when the caller makes the track as before.
    static func process(
        audioTracks: [AVAssetTrack],
        segments: [RecordingAudioSegment],
        sourceDuration: Double,
        clips: [ExportSoundSource] = [],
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
            for track in audioTracks + clips.flatMap(\.tracks) {
                sourceChannels = max(sourceChannels, await channelCount(of: track))
            }
            let channels = ExportAudioPlan.channelCount(encoding: options.encoding, sourceChannels: sourceChannels)
            var summary = ExportAudioSummary()

            var current = work.appendingPathComponent("mix.caf")
            var target: Double?
            var own: OwnSound?
            if clips.isEmpty {
                try writeMix(
                    sources: [0: audioTracks],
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
            } else {
                let take = ExportSoundSource(source: 0, tracks: audioTracks, duration: sourceDuration, reducesNoise: reducesNoise)
                let whole = try await mixClips(
                    take: take,
                    clips: clips,
                    segments: segments,
                    options: options,
                    channels: channels,
                    work: work,
                    summary: &summary,
                    progress: progress
                )
                current = whole.url
                target = whole.target
                own = whole.own
            }

            let limits = target != nil || summary.reducedNoise
            var ceiling = ExportAudioPlan.limiterCeiling
            let levelled = work.appendingPathComponent("levelled.caf")

            func render() async throws {
                var source = current
                if limits {
                    try? FileManager.default.removeItem(at: levelled)
                    try level(current, to: levelled, channels: channels, gain: summary.gain, ceiling: ceiling, adding: own?.url)
                    source = levelled
                }
                try await ExportAudioEncoder.encode(
                    source,
                    to: outputURL,
                    settings: ExportAudioPlan.encoding(for: options.encoding, channels: channels)
                )
                if target != nil {
                    // The sound left as recorded is not part of what is levelled.
                    let result = try measure(outputURL, channels: channels, skipping: own?.ranges ?? [])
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
    ///
    /// - Parameter skipping: Frames the loudness does not count, such as sound
    ///   that is left as recorded. The peak is of all of it.
    static func measure(
        _ url: URL,
        channels: Int,
        skipping: [Range<Int>] = []
    ) throws -> (loudness: Double?, truePeak: Double?) {
        var loudness = LoudnessMeter(channels: channels)
        var peak = TruePeak.Meter(channels: channels)
        var position = 0
        try ExportAudioFile.read(url) { samples in
            let count = samples.first?.count ?? 0
            if skipping.isEmpty {
                loudness.append(samples)
            } else {
                // The stretches of this piece that are not skipped, in order.
                var from = 0
                for range in skipping.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                    let start = max(range.lowerBound - position, 0)
                    let end = min(range.upperBound - position, count)
                    guard end > start, start >= from else { continue }
                    if start > from { loudness.append(samples.map { Array($0[from..<start]) }) }
                    from = end
                }
                if from < count { loudness.append(samples.map { Array($0[from..<count]) }) }
            }
            peak.append(samples)
            position += count
        }
        return (loudness.integratedLoudness, peak.decibels)
    }

    private static func level(
        _ input: URL,
        to output: URL,
        channels: Int,
        gain: Double,
        ceiling: Double,
        adding added: URL? = nil
    ) throws {
        let factor = Float(pow(10, gain / 20))
        var limiter = PeakLimiter(channels: channels, ceiling: ceiling)
        try ExportAudioFile.write(to: output, channels: channels) { append in
            // Sound left as recorded joins the rest here, at the level it has,
            // so that the limiter holds the whole.
            let extra = try added.map { try AVAudioFile(forReading: $0, commonFormat: .pcmFormatFloat32, interleaved: false) }
            try ExportAudioFile.read(input) { samples in
                var levelled = samples.map { channel in channel.map { $0 * factor } }
                if let extra {
                    try ExportAudioFile.add(from: extra, to: &levelled)
                }
                try append(limiter.process(levelled))
            }
            try append(limiter.finish())
        }
    }

    // MARK: Clips played in sequence

    /// The sound of the take and of each clip, made apart and put together.
    ///
    /// Each recording gets its own file, from where its first stretch lands to
    /// where its last ends, so that noise is not reduced in silence. Each has
    /// its noise reduced if it may be, and its volume brought to the target on
    /// its own measure: the take's gain is left for the end, as it is without
    /// clips, and the others are given relative to it. They are then added up.
    /// Recordings do not overlap, so this lays them end to end.
    ///
    /// - Returns: The whole, and the loudness aimed at, nil if there is none.
    private static func mixClips(
        take: ExportSoundSource,
        clips: [ExportSoundSource],
        segments: [RecordingAudioSegment],
        options: RecordingExportAudioOptions,
        channels: Int,
        work: URL,
        summary: inout ExportAudioSummary,
        progress: RecordingExportPassProgress?
    ) async throws -> ClipMix {
        let sources = [take] + clips
        let tracks = Dictionary(uniqueKeysWithValues: sources.map { ($0.source, $0.tracks) })
        let clipDurations = Dictionary(uniqueKeysWithValues: clips.map { ($0.source, $0.duration) })
        let rate = ExportAudioPlan.sampleRate

        // Those with sound to give, and the stretch of the whole each covers.
        struct Piece {
            var source: ExportSoundSource
            var window: Range<Int>
            var url: URL
        }
        var pieces: [Piece] = []
        for source in sources where !source.tracks.isEmpty {
            let mine = segments.filter { $0.source == source.source }
            guard let first = mine.map(\.outputStart).min(),
                  let last = mine.map({ $0.outputStart + $0.duration }).max()
            else { continue }
            let window = Int((first * rate).rounded())..<Int((last * rate).rounded())
            guard !window.isEmpty else { continue }
            pieces.append(Piece(source: source, window: window, url: work.appendingPathComponent("mix-\(source.source).caf")))
        }
        guard !pieces.isEmpty else { throw ExportAudioError.unreadable("no sound track") }

        for (index, piece) in pieces.enumerated() {
            var most = 1
            for track in piece.source.tracks {
                most = max(most, await channelCount(of: track))
            }
            try writeMix(
                sources: tracks,
                only: piece.source.source,
                segments: segments,
                sourceDuration: take.duration,
                clipDurations: clipDurations,
                window: piece.window,
                sourceChannels: min(most, 2),
                channels: channels,
                to: piece.url
            )
            progress?(0.3 * Double(index + 1) / Double(pieces.count))
        }

        var files = pieces.map { ($0, $0.url) }
        var noiseFailed = false
        if options.noiseReduction > 0 {
            for (index, piece) in pieces.enumerated() where piece.source.reducesNoise && !piece.source.keepsOwnSound {
                do {
                    let clean = work.appendingPathComponent("clean-\(piece.source.source).caf")
                    try VoiceIsolationRenderer.render(
                        piece.url,
                        to: clean,
                        amount: options.noiseReduction,
                        workDirectory: work
                    )
                    files[index].1 = clean
                    summary.reducedNoise = true
                } catch {
                    print("⚠️  Noise reduction failed: \(error.localizedDescription)")
                    noiseFailed = true
                }
            }
        }
        if noiseFailed { summary.notes.append("Noise could not be reduced, so it was left in.") }
        progress?(0.6)

        // The take's volume is measured as it is without clips; a clip's on its own.
        var target: Double?
        var relative: [Int: Double] = [:]
        if options.evenVolume {
            var measured: [Int: Double] = [:]
            for (piece, url) in files where !piece.source.keepsOwnSound {
                if let loudness = try measure(url, channels: channels).loudness {
                    measured[piece.source.source] = loudness
                }
            }
            summary.loudnessBefore = measured[0]
            let wanted = ExportAudioPlan.targetLoudness(options.targetLoudness, channels: channels)
            let gains = ExportAudioPlan.perSourceGains(measured: measured, target: wanted)
            if !measured.isEmpty {
                target = wanted
                summary.gain = gains.take
                relative = gains.relative
                if let own = measured[0], gains.take < wanted - own {
                    summary.notes.append("The recording is very quiet, so it is still below the usual volume.")
                }
                if measured.contains(where: { $0.key != 0 && ExportAudioPlan.gain(from: $0.value, to: wanted) < wanted - $0.value }) {
                    summary.notes.append("A clip is very quiet, so it is still below the usual volume.")
                }
            }
            if measured[0] == nil, tracks[0].map({ !$0.isEmpty }) ?? false {
                summary.notes.append("The sound is silent, so its volume was left as it is.")
            }
        }

        // Sound left as recorded is made apart if there is anything to level it
        // with, and put in at the end; with nothing, it simply goes in.
        let levels = target != nil || summary.reducedNoise
        let apart = files.filter { $0.0.source.keepsOwnSound }
        let together = files.filter { !$0.0.source.keepsOwnSound || !levels }
        func parts(_ list: [(Piece, URL)]) -> [ExportAudioFile.Part] {
            list.map { piece, url in
                ExportAudioFile.Part(
                    url: url,
                    startFrame: piece.window.lowerBound,
                    factor: Float(pow(10, (relative[piece.source.source] ?? 0) / 20))
                )
            }
        }
        let whole = work.appendingPathComponent("whole.caf")
        let frames = Int(((segments.map { $0.outputStart + $0.duration }.max() ?? 0) * rate).rounded())
        try ExportAudioFile.sum(parts(together), channels: channels, frames: frames, to: whole)
        guard levels, !apart.isEmpty else { return ClipMix(url: whole, target: target) }

        let own = work.appendingPathComponent("own.caf")
        try ExportAudioFile.sum(parts(apart), channels: channels, frames: frames, to: own)
        return ClipMix(url: whole, target: target, own: OwnSound(url: own, ranges: apart.map(\.0.window)))
    }

    // MARK: The mix

    /// The kept stretches of every sound track, at their levels and with the
    /// fades at the joins, brought to 48 kHz. The file is exactly as long as
    /// the edit, with silence wherever the take has none to give.
    ///
    /// - Parameters:
    ///   - sources: The sound tracks of the take, as 0, and of each clip.
    ///   - only: Mixes this recording alone, with the fades the whole has.
    ///   - window: The frames of the whole to write, where it is not all of it.
    private static func writeMix(
        sources: [Int: [AVAssetTrack]],
        only: Int? = nil,
        segments: [RecordingAudioSegment],
        sourceDuration: Double,
        clipDurations: [Int: Double] = [:],
        window: Range<Int>? = nil,
        sourceChannels: Int,
        channels: Int,
        to url: URL
    ) throws {
        let composition = AVMutableComposition()
        let parameters = RecordingEditedAudio.add(
            sources: sources,
            segments: segments,
            sourceDuration: sourceDuration,
            clipDurations: clipDurations,
            only: only,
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
        let totalFrames = window?.upperBound ?? Int((length * ExportAudioPlan.sampleRate).rounded())
        let firstFrame = window?.lowerBound ?? 0

        try ExportAudioFile.write(to: url, channels: channels) { append in
            var rate = 0.0
            var resamplers: [CaptionAudioResampler] = []
            var read = 0
            var written = 0

            func emit(_ converted: [[Float]]) throws {
                let count = min(converted.first?.count ?? 0, totalFrames - written)
                guard count > 0 else { return }
                // Frames before the window are read and let go.
                let skipped = min(count, max(0, firstFrame - written))
                if skipped < count {
                    let kept = converted.map { Array($0[skipped..<count]) }
                    // A mono microphone goes to both sides of a stereo file.
                    try append((0..<channels).map { kept[min($0, kept.count - 1)] })
                }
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
                    var gap = expected - read
                    if window != nil {
                        // Silence ahead of the window is not made, and the rest
                        // in blocks: a clip near the end of a long take would
                        // otherwise be an hour of it in memory.
                        let skippable = min(firstFrame - written, Int(Double(gap) * ExportAudioPlan.sampleRate / rate)) - 48_000
                        if skippable > 0 {
                            written += skippable
                            gap -= Int((Double(skippable) * rate / ExportAudioPlan.sampleRate).rounded(.down))
                        }
                        while gap > 0 {
                            let piece = min(gap, Int(rate))
                            try feed(Array(repeating: [Float](repeating: 0, count: piece), count: count))
                            gap -= piece
                        }
                    } else {
                        try feed(Array(repeating: [Float](repeating: 0, count: gap), count: count))
                    }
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
