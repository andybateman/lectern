import AVFoundation
import Foundation

private let rate = 48_000.0

private func sine(_ frequency: Double, decibels: Double, seconds: Double, sampleRate: Double = rate, phase: Double = 0) -> [Float] {
    let amplitude = pow(10, decibels / 20)
    return (0..<Int(seconds * sampleRate)).map {
        Float(amplitude * sin(2 * Double.pi * frequency * Double($0) / sampleRate + phase))
    }
}

private func loudness(_ channels: [[Float]]) -> Double? {
    var meter = LoudnessMeter(channels: channels.count)
    meter.append(channels)
    return meter.integratedLoudness
}

private func peak(_ channels: [[Float]]) -> Double {
    var meter = TruePeak.Meter(channels: channels.count)
    meter.append(channels)
    return meter.decibels ?? -.infinity
}

func testLoudnessMeter() throws {
    let tone = sine(1_000, decibels: -23, seconds: 5)
    let stereo = loudness([tone, tone]) ?? 0
    try expect(abs(stereo + 23) < 0.1, "A -23 dBFS stereo tone is -23 LUFS: \(stereo)")
    let mono = loudness([tone]) ?? 0
    try expect(abs(stereo - mono - 3.01) < 0.05, "One channel is 3 LU quieter: \(mono)")

    let quiet = sine(1_000, decibels: -53, seconds: 5)
    let gated = loudness([tone + quiet]) ?? 0
    try expect(abs(gated - mono) < 0.3, "A much quieter stretch does not count: \(gated)")

    try expect(loudness([[Float](repeating: 0, count: 96_000)]) == nil, "Silence has no loudness")
    try expect(loudness([Array(tone.prefix(9_600))]) == nil, "Nor does less than a block")

    // The same however it is handed over.
    var pieces = LoudnessMeter(channels: 1)
    stride(from: 0, to: tone.count, by: 1_111).forEach { pieces.append([Array(tone[$0..<min($0 + 1_111, tone.count)])]) }
    try expect(pieces.integratedLoudness == mono, "Pieces make no difference")
}

func testTruePeak() throws {
    // The samples of this miss the top of the wave by 3 dB.
    let between = sine(12_000, decibels: 0, seconds: 0.1, phase: Double.pi / 4)
    let samplePeak = 20 * log10(Double(between.map(abs).max() ?? 0))
    try expect(abs(samplePeak + 3.01) < 0.1, "The samples reach -3 dB: \(samplePeak)")
    let read = peak([between])
    try expect(abs(read) < 0.4, "The wave between them reaches 0 dB: \(read)")

    var pieces = TruePeak.Meter(channels: 1)
    stride(from: 0, to: between.count, by: 97).forEach { pieces.append([Array(between[$0..<min($0 + 97, between.count)])]) }
    try expect(abs((pieces.decibels ?? -.infinity) - read) < 0.2, "Seams add no peaks")
}

private func limit(_ input: [[Float]], ceiling: Double, piece: Int = 5_000) -> [[Float]] {
    var limiter = PeakLimiter(channels: input.count, ceiling: ceiling)
    var output = Array(repeating: [Float](), count: input.count)
    func add(_ next: [[Float]]) {
        for index in output.indices { output[index] += next[index] }
    }
    for start in stride(from: 0, to: input[0].count, by: piece) {
        add(limiter.process(input.map { Array($0[start..<min(start + piece, $0.count)]) }))
    }
    add(limiter.finish())
    return output
}

func testPeakLimiter() throws {
    let quiet = sine(300, decibels: -12, seconds: 1)
    try expect(limit([quiet], ceiling: -1.5) == [quiet], "Sound under the ceiling comes out untouched")

    // Opens on a peak, has a burst in the middle, and a lone spike.
    var loud = sine(300, decibels: 3, seconds: 0.2) + quiet + sine(2_000, decibels: 6, seconds: 0.05) + quiet
    loud[40_000] = 1.9
    let limited = limit([loud, quiet + loud.dropFirst(quiet.count)], ceiling: -1.5)
    try expect(limited[0].count == loud.count && limited[1].count == loud.count, "Nothing is added or lost")
    let highest = peak(limited)
    try expect(highest <= -1.35, "Peaks stay at the ceiling: \(highest)")
    try expect(zip(limited[0], loud).allSatisfy { abs($0) <= abs($1) + 0.000_001 }, "It only ever turns down")
    // Well away from any peak, what went in comes out, at the same moment.
    let clear = 30_000..<38_000
    try expect(zip(limited[0][clear], loud[clear]).allSatisfy { abs($0 - $1) < 0.02 }, "Quiet parts are let be")
    let small = limit([loud], ceiling: -1.5, piece: 333)[0]
    try expect(zip(small, limit([loud], ceiling: -1.5, piece: 70_000)[0]).allSatisfy { abs($0 - $1) < 0.000_01 }, "Pieces make no difference")
}

func testExportAudioPlan() throws {
    try expect(ExportAudioPlan.targetLoudness(-16, channels: 2) == -16, "Stereo")
    try expect(ExportAudioPlan.targetLoudness(-16, channels: 1) == -19, "Mono is made quieter, to sound the same")
    try expect(ExportAudioPlan.gain(from: -27, to: -16) == 11, "The difference")
    try expect(ExportAudioPlan.gain(from: -50, to: -16) == 20, "But never more than 20 dB")
    try expect(ExportAudioPlan.gain(from: -10, to: -16) == -6, "Down as well as up")

    try expect(ExportAudioPlan.channelCount(encoding: .automatic, sourceChannels: 1) == 1, "As recorded")
    try expect(ExportAudioPlan.channelCount(encoding: .automatic, sourceChannels: 6) == 2, "Two at most")
    let forced = RecordingExportAudioEncoding.aac(sampleRate: 48_000, channels: 2, bitRate: 192_000)
    try expect(ExportAudioPlan.channelCount(encoding: forced, sourceChannels: 1) == 2, "A preset's choice")
    try expect(ExportAudioPlan.encoding(for: .automatic, channels: 1).bitRate == 128_000, "Mono rate")
    try expect(ExportAudioPlan.encoding(for: .automatic, channels: 2).bitRate == 192_000, "Stereo rate")

    func reduces(_ counts: [Int], _ cameraOnly: Bool) -> Bool {
        ExportAudioPlan.canReduceNoise(channelCounts: counts, isCameraOnly: cameraOnly)
    }
    try expect(reduces([1], true) && reduces([2], true), "A camera take has only its microphone")
    try expect(reduces([1], false), "A screen take's microphone is mono")
    try expect(!reduces([2], false), "A lone stereo track of a screen take is the computer's sound")
    try expect(!reduces([2, 1], false) && !reduces([], true), "Never with two tracks, or none")

    try expect(!RecordingExportAudioOptions().needsProcessing(reducingNoise: false), "Nothing asked, nothing done")
    try expect(RecordingExportAudioOptions.standard.needsProcessing(reducingNoise: false), "Even volume")
    try expect(RecordingExportAudioOptions(encoding: forced).needsProcessing(reducingNoise: false), "A chosen encoding")
    try expect(RecordingExportAudioOptions().needsProcessing(reducingNoise: true), "Noise")
}

/// The usual choices reach anyone who has made none, and a choice is kept.
func testExportSettingsKeepSoundChoices() throws {
    let before = Data(#"{"resolutionPreset":"p1080","bitRatePreset":"medium","captionsEnabled":true}"#.utf8)
    let old = try JSONDecoder().decode(RecordingExportSettings.self, from: before)
    try expect(old.audio.evenVolume && old.audio.noiseReduction == 0.7, "On where nothing was chosen")

    var settings = RecordingExportSettings.default
    try expect(settings.audio == .standard, "On from the start")
    settings.audio.evenVolume = false
    settings.audio.noiseReduction = 0
    let read = try JSONDecoder().decode(RecordingExportSettings.self, from: JSONEncoder().encode(settings))
    try expect(!read.audio.evenVolume && read.audio.noiseReduction == 0, "Off stays off")

    settings.presetID = RecordingExportPreset.teamsReady.id
    let teams = settings.applyingPreset()
    try expect(teams.audio.evenVolume && teams.audio.noiseReduction == 0, "Teams-ready evens, and leaves noise alone")
    try expect(teams.audio.encoding == .aac(sampleRate: 48_000, channels: 2, bitRate: 192_000), "Stereo AAC")
}

// MARK: Through real files

/// Bursts of tone, as an AAC file like a recorded take's.
private func writeBursts(
    to url: URL,
    onsets: [Double],
    seconds: Double,
    sampleRate: Double,
    channels: Int,
    decibels: Double
) throws {
    var samples = [Float](repeating: 0, count: Int(seconds * sampleRate))
    for onset in onsets {
        let burst = sine(500, decibels: decibels, seconds: 0.8, sampleRate: sampleRate)
        let first = Int(onset * sampleRate)
        samples.replaceSubrange(first..<(first + burst.count), with: burst)
    }
    let file = try AVAudioFile(forWriting: url, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: channels,
        AVEncoderBitRateKey: 128_000
    ], commonFormat: .pcmFormatFloat32, interleaved: false)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)),
          let data = buffer.floatChannelData
    else {
        throw TestFailure.failed("No buffer for the test tone")
    }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    for channel in 0..<channels {
        samples.withUnsafeBufferPointer { pointer in
            if let base = pointer.baseAddress { data[channel].update(from: base, count: samples.count) }
        }
    }
    try file.write(from: buffer)
}

private struct Heard {
    /// Where each burst begins, in seconds.
    var times: [Double]
    var duration: Double
    var channels: [[Float]]
    var rate: Double
}

private func onsets(of url: URL) throws -> Heard {
    let asset = try AVAudioFile(forReading: url)
    let fileRate = asset.processingFormat.sampleRate
    var channels = Array(repeating: [Float](), count: Int(asset.processingFormat.channelCount))
    try ExportAudioFile.read(url) { piece in
        for index in channels.indices { channels[index] += piece[index] }
    }
    var times: [Double] = []
    var quietFor = Int.max / 2
    for (index, sample) in channels[0].enumerated() {
        if abs(sample) > 0.02 {
            if quietFor > Int(0.2 * fileRate) { times.append(Double(index) / fileRate) }
            quietFor = 0
        } else {
            quietFor += 1
        }
    }
    return Heard(times: times, duration: Double(channels[0].count) / fileRate, channels: channels, rate: fileRate)
}

func testExportAudioProcessorEvensAndEncodes() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-audio-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let source = folder.appendingPathComponent("take.m4a")
    try writeBursts(to: source, onsets: [0.5, 2.5, 4.5], seconds: 6, sampleRate: 44_100, channels: 1, decibels: -30)
    // A track is only good while its asset is.
    let asset = AVURLAsset(url: source)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    let whole = [RecordingAudioSegment(sourceStart: 0, duration: 6, outputStart: 0)]

    func process(
        _ options: RecordingExportAudioOptions,
        _ segments: [RecordingAudioSegment],
        _ name: String
    ) async throws -> (ExportAudioSummary, URL) {
        let output = folder.appendingPathComponent(name)
        guard let summary = await ExportAudioProcessor.process(
            audioTracks: tracks,
            segments: segments,
            sourceDuration: 6,
            options: options,
            reducesNoise: false,
            outputURL: output
        ) else {
            throw TestFailure.failed("Processing failed")
        }
        return (summary, output)
    }

    // Mono stays mono, 3 LU under the stereo target, with its timing kept.
    let (mono, monoURL) = try await process(RecordingExportAudioOptions(evenVolume: true), whole, "mono.m4a")
    try expect(abs((mono.loudnessAfter ?? 0) + 19) <= 0.5, "-19 LUFS in mono: \(mono.logLine)")
    try expect((mono.truePeakAfter ?? 0) <= -1, "Under the peak limit: \(mono.logLine)")
    let heard = try onsets(of: monoURL)
    try expect(heard.channels.count == 1 && heard.rate == 48_000, "48 kHz mono")
    try expect(abs(heard.duration - 6) < 0.002, "The same length: \(heard.duration)")
    try expect(heard.times.count == 3 && zip(heard.times, [0.5, 2.5, 4.5]).allSatisfy { abs($0 - $1) < 0.002 },
               "Each burst where it was: \(heard.times)")

    // Teams-ready: both sides carry the sound, at the stereo target.
    var teams = RecordingExportAudioOptions(evenVolume: true)
    teams.encoding = .aac(sampleRate: 48_000, channels: 2, bitRate: 192_000)
    let (stereo, stereoURL) = try await process(teams, whole, "stereo.m4a")
    try expect(abs((stereo.loudnessAfter ?? 0) + 16) <= 0.5, "-16 LUFS in stereo: \(stereo.logLine)")
    let both = try onsets(of: stereoURL)
    try expect(both.channels.count == 2, "Two channels")
    let middle = Int(0.9 * both.rate)
    try expect(abs(both.channels[0][middle] - both.channels[1][middle]) < 0.01, "The same on both sides")
    let format = try await AVURLAsset(url: stereoURL).loadTracks(withMediaType: .audio).first?.load(.formatDescriptions).first
    try expect(format.map { CMFormatDescriptionGetMediaSubType($0) } == kAudioFormatMPEG4AAC, "AAC")

    // Cut footage moves up, as it does without any processing.
    let cut = [
        RecordingAudioSegment(sourceStart: 0, duration: 1.5, outputStart: 0),
        RecordingAudioSegment(sourceStart: 4, duration: 2, outputStart: 1.5)
    ]
    let (_, cutURL) = try await process(RecordingExportAudioOptions(evenVolume: true), cut, "cut.m4a")
    let joined = try onsets(of: cutURL)
    try expect(abs(joined.duration - 3.5) < 0.002, "The kept length: \(joined.duration)")
    try expect(joined.times.count == 2 && abs(joined.times[1] - 2) < 0.002, "The third burst moves up: \(joined.times)")

    // Silence is left as it is.
    let silent = folder.appendingPathComponent("silent.m4a")
    try writeBursts(to: silent, onsets: [], seconds: 2, sampleRate: 44_100, channels: 1, decibels: -30)
    let silentAsset = AVURLAsset(url: silent)
    let silentTracks = try await silentAsset.loadTracks(withMediaType: .audio)
    let summary = await ExportAudioProcessor.process(
        audioTracks: silentTracks,
        segments: [RecordingAudioSegment(sourceStart: 0, duration: 2, outputStart: 0)],
        sourceDuration: 2,
        options: RecordingExportAudioOptions(evenVolume: true),
        reducesNoise: false,
        outputURL: folder.appendingPathComponent("silent-out.m4a")
    )
    try expect(summary?.gain == 0 && summary?.notes.count == 1, "Nothing to raise, and it says so")
    withExtendedLifetime((asset, silentAsset)) {}
}

/// With none of the isolated voice mixed in, the unit hands back what it was
/// given, so anything left over is a delay that was not taken off.
func testVoiceIsolationKeepsTime() async throws {
    guard VoiceIsolationRenderer.isAvailable else {
        print("SKIP voice isolation is not on this Mac")
        return
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-audio-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    // A tone high enough for the high pass to leave alone.
    var samples = [Float](repeating: 0, count: 96_000)
    samples.replaceSubrange(24_000..<48_000, with: sine(2_000, decibels: -12, seconds: 0.5))
    let input = folder.appendingPathComponent("in.caf")
    try ExportAudioFile.write(to: input, channels: 1) { try $0([samples]) }
    let output = folder.appendingPathComponent("out.caf")
    try VoiceIsolationRenderer.render(input, to: output, amount: 0, workDirectory: folder)

    var result: [Float] = []
    try ExportAudioFile.read(output) { result += $0[0] }
    try expect(result.count == samples.count, "The same length: \(result.count)")
    let onset = result.firstIndex { abs($0) > 0.05 } ?? 0
    try expect(abs(onset - 24_000) <= 48, "Within a millisecond: \(onset)")
    let difference = zip(result[26_000..<46_000], samples[26_000..<46_000]).map { abs($0 - $1) }.max() ?? 1
    try expect(difference < 0.02, "And the same sound: \(difference)")

    // At the usual amount it still runs, and keeps the length.
    let usual = folder.appendingPathComponent("usual.caf")
    try VoiceIsolationRenderer.render(input, to: usual, amount: 0.7, workDirectory: folder)
    var processed = 0
    try ExportAudioFile.read(usual) { processed += $0[0].count }
    try expect(processed == samples.count, "The same length at 70%: \(processed)")
}
