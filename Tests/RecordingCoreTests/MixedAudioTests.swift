import AVFoundation
import Foundation

// The sound of an edit with clips in it, made through real files: a take and
// two clips recorded at different rates, channels and levels.

private func tone(_ seconds: Double, rate: Double, decibels: Double, frequency: Double = 500) -> [Float] {
    let amplitude = pow(10, decibels / 20)
    return (0..<Int(seconds * rate)).map {
        Float(amplitude * sin(2 * Double.pi * frequency * Double($0) / rate))
    }
}

/// An AAC file of tone, silent except in the bursts, or all through if none.
private func writeSound(
    to url: URL,
    seconds: Double,
    rate: Double,
    channels: Int,
    decibels: Double,
    bursts: [Double]? = nil
) throws {
    var samples = [Float](repeating: 0, count: Int(seconds * rate))
    if let bursts {
        for onset in bursts {
            let burst = tone(0.8, rate: rate, decibels: decibels)
            let first = Int(onset * rate)
            samples.replaceSubrange(first..<(first + burst.count), with: burst)
        }
    } else {
        samples = tone(seconds, rate: rate, decibels: decibels)
    }
    let file = try AVAudioFile(forWriting: url, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: rate,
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

private struct Played {
    var channels: [[Float]]
    var rate: Double
    var duration: Double { Double(channels[0].count) / rate }

    /// Where each burst of sound begins, in seconds: where it passes a tenth of
    /// the highest of them, so that the lead-in of the encoder is not counted.
    var onsets: [Double] {
        var times: [Double] = []
        var quietFor = Int.max / 2
        let threshold = 0.1 * (channels[0].map(abs).max() ?? 0)
        for (index, sample) in channels[0].enumerated() {
            if abs(sample) > threshold {
                if quietFor > Int(0.2 * rate) { times.append(Double(index) / rate) }
                quietFor = 0
            } else {
                quietFor += 1
            }
        }
        return times
    }

    /// The level of the sound between two times, in dBFS, of the left side.
    func level(from start: Double, to end: Double) -> Double {
        let samples = channels[0][Int(start * rate)..<Int(end * rate)]
        let mean = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)
        return 10 * log10(max(mean, 1e-12))
    }
}

private func play(_ url: URL) throws -> Played {
    let file = try AVAudioFile(forReading: url)
    var channels = Array(repeating: [Float](), count: Int(file.processingFormat.channelCount))
    try ExportAudioFile.read(url) { piece in
        for index in channels.indices { channels[index] += piece[index] }
    }
    return Played(channels: channels, rate: file.processingFormat.sampleRate)
}

func testExportAudioPlanGivesEachSourceItsOwnGain() throws {
    // The take is raised by 14 dB at the end, as it is without clips; the others
    // are given what they need beyond that.
    let gains = ExportAudioPlan.perSourceGains(measured: [0: -30, 1: -20, 2: -40], target: -16)
    try expect(gains.take == 14, "The take's own gain: \(gains.take)")
    try expect(gains.relative[0] == 0, "Nothing beyond it for the take")
    try expect(gains.relative[1] == -10, "A louder clip is brought down: \(String(describing: gains.relative[1]))")
    try expect(gains.relative[2] == 6, "A quieter one is raised, but no more than the most: \(String(describing: gains.relative[2]))")

    let silentTake = ExportAudioPlan.perSourceGains(measured: [1: -20], target: -16)
    try expect(silentTake.take == 0 && silentTake.relative[1] == 4, "A silent take leaves a clip its own gain")
    try expect(ExportAudioPlan.perSourceGains(measured: [:], target: -16).relative.isEmpty, "Nothing measured, nothing to give")
}

func testSoundSegmentsOfAProgrammeWithoutClipsAreAsBefore() throws {
    func cut(_ start: Double, _ end: Double) -> RecordingEditCut {
        RecordingEditCut(startTime: start, endTime: end, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
    }
    let programme = RecordingProgramme.make(kept: [cut(0, 3), cut(5, 9.5), cut(12, 13)])
    let before = programme.resolvedCuts.map {
        RecordingAudioSegment(sourceStart: $0.startSeconds, duration: $0.duration, outputStart: $0.outputStartSeconds)
    }
    try expect(programme.soundSegments(clips: []) == before, "The take's stretches, as the export has always laid them")
}

func testSoundSegmentsOfAProgrammeWithClips() throws {
    func cut(_ start: Double, _ end: Double) -> RecordingEditCut {
        RecordingEditCut(startTime: start, endTime: end, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
    }
    let source = RecordingClipSource(folder: "Other", file: "other.mov", label: "Other", length: 30)
    let intro = RecordingSequenceClip(source: source, position: .start, clipStart: 2, clipEnd: 5)
    let middle = RecordingSequenceClip(source: source, position: .before(4), clipStart: 10, clipEnd: 11.5)
    let outro = RecordingSequenceClip(source: source, position: .end, clipStart: 0, clipEnd: 2)
    let clips = [intro, middle, outro]
    let programme = RecordingProgramme.make(kept: [cut(0, 8)], insertions: clips.insertions)
    let segments = programme.soundSegments(clips: clips)
    try expect(segments == [
        RecordingAudioSegment(source: 1, sourceStart: 2, duration: 3, outputStart: 0),
        RecordingAudioSegment(source: 0, sourceStart: 0, duration: 4, outputStart: 3),
        RecordingAudioSegment(source: 2, sourceStart: 10, duration: 1.5, outputStart: 7),
        RecordingAudioSegment(source: 0, sourceStart: 4, duration: 4, outputStart: 8.5),
        RecordingAudioSegment(source: 3, sourceStart: 0, duration: 2, outputStart: 12.5)
    ], "Each clip where it plays, numbered by its place in the edit: \(segments)")
}

func testSoundOfClipsInSequenceIsMixedAtOneRate() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-mixed-audio-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    // A mono take at 44.1 kHz, an intro in stereo at 48 kHz that is much louder,
    // and an outro in mono at 44.1 kHz that is a little quieter.
    let takeURL = folder.appendingPathComponent("take.m4a")
    let introURL = folder.appendingPathComponent("intro.m4a")
    let outroURL = folder.appendingPathComponent("outro.m4a")
    try writeSound(to: takeURL, seconds: 6, rate: 44_100, channels: 1, decibels: -30, bursts: [0.5, 2.5, 4.5])
    try writeSound(to: introURL, seconds: 3, rate: 48_000, channels: 2, decibels: -18, bursts: [0.3])
    try writeSound(to: outroURL, seconds: 3, rate: 44_100, channels: 1, decibels: -35, bursts: [0.2])
    let assets = [takeURL, introURL, outroURL].map { AVURLAsset(url: $0) }
    var tracks: [[AVAssetTrack]] = []
    for asset in assets {
        try await tracks.append(asset.loadTracks(withMediaType: .audio))
    }

    // Intro, the whole take, outro. 1.5 s of each clip.
    let segments = [
        RecordingAudioSegment(source: 1, sourceStart: 0, duration: 1.5, outputStart: 0),
        RecordingAudioSegment(source: 0, sourceStart: 0, duration: 6, outputStart: 1.5),
        RecordingAudioSegment(source: 2, sourceStart: 0, duration: 1.5, outputStart: 7.5)
    ]
    let clips = [
        ExportSoundSource(source: 1, tracks: tracks[1], duration: 3, reducesNoise: false),
        ExportSoundSource(source: 2, tracks: tracks[2], duration: 3, reducesNoise: false)
    ]
    func process(_ options: RecordingExportAudioOptions, _ name: String, clips: [ExportSoundSource]) async throws -> (ExportAudioSummary, Played) {
        let output = folder.appendingPathComponent(name)
        guard let summary = await ExportAudioProcessor.process(
            audioTracks: tracks[0],
            segments: segments,
            sourceDuration: 6,
            clips: clips,
            options: options,
            reducesNoise: false,
            outputURL: output
        ) else {
            throw TestFailure.failed("Processing failed")
        }
        return try (summary, play(output))
    }

    let (summary, evened) = try await process(RecordingExportAudioOptions(evenVolume: true), "evened.m4a", clips: clips)
    try expect(evened.rate == 48_000 && evened.channels.count == 2, "One rate and both sides: \(evened.rate), \(evened.channels.count)")
    try expect(abs(evened.duration - 9) < 0.003, "The length of the whole: \(evened.duration)")
    let times = evened.onsets
    try expect(
        times.count == 5 && zip(times, [0.3, 2.0, 4.0, 6.0, 7.7]).allSatisfy { abs($0 - $1) < 0.003 },
        "Each burst where it plays, whichever recording it is from: \(times)"
    )

    // Recorded 17 dB apart; each is brought to the same level.
    let levels = [0.3, 2.0, 4.0, 6.0, 7.7].map { evened.level(from: $0 + 0.1, to: $0 + 0.7) }
    try expect((levels.max() ?? 0) - (levels.min() ?? 0) < 1.5, "The bursts come out alike: \(levels)")
    try expect(abs((summary.loudnessAfter ?? 0) + 16) <= 0.6, "At the target: \(summary.logLine)")
    try expect((summary.truePeakAfter ?? 0) <= -1, "Under the peak limit: \(summary.logLine)")

    // Without evening, the clips come in as recorded.
    let (_, plain) = try await process(RecordingExportAudioOptions(), "plain.m4a", clips: clips)
    let recorded = [0.3, 2.0, 4.0, 6.0, 7.7].map { plain.level(from: $0 + 0.1, to: $0 + 0.7) }
    try expect(recorded[0] - recorded[1] > 8, "The intro is louder than the take, as recorded: \(recorded)")
    try expect(recorded[1] - recorded[4] > 3, "The outro is quieter, as recorded: \(recorded)")
    try expect(abs(plain.duration - 9) < 0.003, "The same length: \(plain.duration)")

    // A clip with no sound leaves silence where it plays, and the take stays put.
    let (_, silent) = try await process(RecordingExportAudioOptions(evenVolume: true), "silent.m4a", clips: [
        ExportSoundSource(source: 1, tracks: [], duration: 3, reducesNoise: false),
        clips[1]
    ])
    try expect(abs(silent.duration - 9) < 0.003, "Still the whole length: \(silent.duration)")
    try expect(silent.onsets.count == 4 && abs(silent.onsets[0] - 2.0) < 0.003, "Only the take and the outro sound: \(silent.onsets)")
    withExtendedLifetime(assets) {}
}

func testSoundOfClipsHasNoStepAtTheJoins() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-mixed-joins-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    // Tone all the way through, in all three, so a join would show as a step.
    let takeURL = folder.appendingPathComponent("take.m4a")
    let clipURL = folder.appendingPathComponent("clip.m4a")
    try writeSound(to: takeURL, seconds: 40, rate: 44_100, channels: 1, decibels: -20)
    try writeSound(to: clipURL, seconds: 4, rate: 48_000, channels: 1, decibels: -20)
    let takeAsset = AVURLAsset(url: takeURL)
    let clipAsset = AVURLAsset(url: clipURL)
    let takeTracks = try await takeAsset.loadTracks(withMediaType: .audio)
    let clipTracks = try await clipAsset.loadTracks(withMediaType: .audio)

    // The clip goes in the middle of the take, then again after it: a long way
    // into the whole, so that what is skipped to reach it is exercised.
    let segments = [
        RecordingAudioSegment(source: 0, sourceStart: 0, duration: 20, outputStart: 0),
        RecordingAudioSegment(source: 1, sourceStart: 1, duration: 2, outputStart: 20),
        RecordingAudioSegment(source: 0, sourceStart: 20, duration: 20, outputStart: 22),
        RecordingAudioSegment(source: 1, sourceStart: 0, duration: 2, outputStart: 42)
    ]
    let output = folder.appendingPathComponent("joined.m4a")
    let summary = await ExportAudioProcessor.process(
        audioTracks: takeTracks,
        segments: segments,
        sourceDuration: 40,
        clips: [ExportSoundSource(source: 1, tracks: clipTracks, duration: 4, reducesNoise: false)],
        options: RecordingExportAudioOptions(),
        reducesNoise: false,
        outputURL: output
    )
    try expect(summary != nil, "Processing worked")
    let heard = try play(output)
    try expect(abs(heard.duration - 44) < 0.003, "The length of the whole: \(heard.duration)")

    // The most the sound moves between two samples, in the 0.2 s after a time.
    func steps(of played: Played, from time: Double) -> (most: Double, at: Double) {
        let first = Int(time * played.rate)
        var most = 0.0
        var at = 0
        for index in first..<(first + Int(0.2 * played.rate)) {
            let moved = abs(Double(played.channels[0][index + 1] - played.channels[0][index]))
            if moved > most { (most, at) = (moved, index) }
        }
        return (most, Double(at) / played.rate)
    }

    // An ordinary cut in the take, made the way it always was, is what to match:
    // the encoder spreads some noise ahead of any fade to silence and back.
    let cutURL = folder.appendingPathComponent("cut.m4a")
    let cutSummary = await ExportAudioProcessor.process(
        audioTracks: takeTracks,
        segments: [
            RecordingAudioSegment(source: 0, sourceStart: 0, duration: 20, outputStart: 0),
            RecordingAudioSegment(source: 0, sourceStart: 22, duration: 18, outputStart: 20)
        ],
        sourceDuration: 40,
        options: RecordingExportAudioOptions(),
        reducesNoise: false,
        outputURL: cutURL
    )
    try expect(cutSummary != nil, "The plain cut worked")
    let cut = try play(cutURL)
    let ordinary = steps(of: cut, from: 10).most
    let cutJoin = steps(of: cut, from: 19.9).most
    try expect(ordinary < 0.1 * 2 * Double.pi * 500 / cut.rate * 1.5, "The tone alone: \(ordinary)")
    for join in [20.0, 22.0, 42.0] {
        let found = steps(of: heard, from: join - 0.1)
        try expect(found.most <= cutJoin * 1.25, "No more of a click than a cut has at \(join) s: \(found.most) at \(found.at), against \(cutJoin)")
    }
    // Sound plays on both sides of each, and dips at the join, not before it.
    try expect(heard.level(from: 19, to: 19.9) > -30, "The take plays up to the first join")
    try expect(heard.level(from: 20.2, to: 21.8) > -30, "The clip plays after it")
    try expect(heard.level(from: 23, to: 24) > -30, "The take after it")
    try expect(heard.level(from: 42.2, to: 43.8) > -30, "And the clip at the end, far into the whole")
    withExtendedLifetime((takeAsset, clipAsset)) {}
}

func testClipThatKeepsItsOwnSoundIsNotLevelled() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-own-sound-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    // Loud music in the intro, and a quiet voice in the take.
    let takeURL = folder.appendingPathComponent("take.m4a")
    let introURL = folder.appendingPathComponent("intro.m4a")
    try writeSound(to: takeURL, seconds: 6, rate: 44_100, channels: 1, decibels: -30, bursts: [0.5, 2.5, 4.5])
    try writeSound(to: introURL, seconds: 3, rate: 48_000, channels: 2, decibels: -6, bursts: [0.3])
    let takeAsset = AVURLAsset(url: takeURL)
    let introAsset = AVURLAsset(url: introURL)
    let takeTracks = try await takeAsset.loadTracks(withMediaType: .audio)
    let introTracks = try await introAsset.loadTracks(withMediaType: .audio)
    let segments = [
        RecordingAudioSegment(source: 1, sourceStart: 0, duration: 1.5, outputStart: 0),
        RecordingAudioSegment(source: 0, sourceStart: 0, duration: 6, outputStart: 1.5)
    ]

    struct Made {
        var summary: ExportAudioSummary
        var url: URL
        var played: Played
    }
    func process(_ options: RecordingExportAudioOptions, keeps: Bool, _ name: String) async throws -> Made {
        let output = folder.appendingPathComponent(name)
        guard let summary = await ExportAudioProcessor.process(
            audioTracks: takeTracks,
            segments: segments,
            sourceDuration: 6,
            clips: [ExportSoundSource(source: 1, tracks: introTracks, duration: 3, reducesNoise: false, keepsOwnSound: keeps)],
            options: options,
            reducesNoise: false,
            outputURL: output
        ) else {
            throw TestFailure.failed("Processing failed")
        }
        return try Made(summary: summary, url: output, played: play(output))
    }

    let recorded = try await process(RecordingExportAudioOptions(), keeps: false, "recorded.m4a").played
    let made = try await process(RecordingExportAudioOptions(evenVolume: true), keeps: true, "kept.m4a")
    let kept = made.summary
    let heard = made.played
    let levelled = try await process(RecordingExportAudioOptions(evenVolume: true), keeps: false, "levelled.m4a").played

    // The music is as it was recorded; the voice is raised to the target.
    let music = heard.level(from: 0.4, to: 1.0)
    try expect(abs(music - recorded.level(from: 0.4, to: 1.0)) < 1, "The intro as recorded: \(music)")
    try expect(abs(music - levelled.level(from: 0.4, to: 1.0)) > 6, "Where it would be levelled it is not: \(levelled.level(from: 0.4, to: 1.0))")
    let voice = heard.level(from: 2.1, to: 2.7)
    try expect(abs(voice - levelled.level(from: 2.1, to: 2.7)) < 1, "The voice is levelled the same: \(voice)")
    try expect(heard.onsets.count == 4 && abs(heard.onsets[0] - 0.3) < 0.01 && abs(heard.onsets[1] - 2) < 0.01, "In their places: \(heard.onsets)")
    try expect(abs(heard.duration - 7.5) < 0.003, "The length of the whole: \(heard.duration)")

    // The music is not counted in what is aimed at, so the voice is not turned
    // down to make room for it, and the whole is held under the peak limit.
    try expect(abs((kept.loudnessAfter ?? 0) + 16) <= 0.6, "The voice at the target: \(kept.logLine)")
    let whole = try ExportAudioProcessor.measure(made.url, channels: 2)
    try expect((whole.loudness ?? -99) > (kept.loudnessAfter ?? 0) + 1, "The music is louder than the voice, in the whole: \(String(describing: whole.loudness))")
    try expect((kept.truePeakAfter ?? 0) <= -1, "Under the peak limit: \(kept.logLine)")
    withExtendedLifetime((takeAsset, introAsset)) {}
}
