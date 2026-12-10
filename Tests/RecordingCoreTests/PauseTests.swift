import AVFoundation
import Foundation

private func near(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.000_5
}

private func describe(_ pauses: [RecordingPause]) -> [String] {
    pauses.map { String(format: "%.3f-%.3f", $0.start, $0.end) }
}

private func describe(_ bands: [RecordingPauseBand]) -> [String] {
    bands.map { String(format: "%.3f-%.3f", $0.outputStart, $0.outputEnd) }
}

private func kept(_ ranges: [(Double, Double)]) -> RecordingEditTimeMap {
    RecordingEditTimeMap(kept: ranges.map { RecordingEditCut(startTime: $0.0, endTime: $0.1, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle) })
}

func testPauseDetection() throws {
    let voice = CaptionVoiceActivity(intervals: [1.0...3.0, 3.2...5.0, 7.0...9.0], duration: 10)
    let silences = RecordingPauses.silences(voice: voice, audioStart: 0, duration: 10)
    try expect(
        describe(silences) == ["0.000-1.000", "3.000-3.200", "5.000-7.000", "9.000-10.000"],
        "Silences are what the voice leaves: \(describe(silences))"
    )

    let late = RecordingPauses.silences(voice: voice, audioStart: 0.5, duration: 9.7)
    try expect(
        describe(late) == ["0.000-1.500", "3.500-3.700", "5.500-7.500", "9.500-9.700"],
        "Voice times count from where the sound begins: \(describe(late))"
    )
    try expect(
        RecordingPauses.silences(voice: .everything(duration: 10), audioStart: 0, duration: 10).isEmpty,
        "No contrast between voice and room means no pauses"
    )
    try expect(
        RecordingPauses.silences(voice: CaptionVoiceActivity(intervals: [], duration: 10), audioStart: 0, duration: 10).isEmpty,
        "A silent take has no pauses to shorten"
    )

    let whole = RecordingPauses.bands(of: silences, in: kept([(0, 10)]))
    try expect(
        describe(whole) == ["0.000-1.000", "5.000-7.000", "9.000-10.000"],
        "A silence under 0.4 s is not shown: \(describe(whole))"
    )
    try expect(whole[0].opensExport && !whole[0].closesExport, "The first band opens the export")
    try expect(!whole[1].opensExport && !whole[1].closesExport, "The middle band does neither")
    try expect(whole[2].closesExport && !whole[2].opensExport, "The last band closes the export")

    // Taking 5.5-6.5 out leaves one run of silence across the join.
    let joined = RecordingPauses.bands(of: silences, in: kept([(0, 5.5), (6.5, 10)]))
    try expect(
        describe(joined) == ["0.000-1.000", "5.000-6.000", "8.000-9.000"],
        "Silence either side of a join is one band: \(describe(joined))"
    )
    try expect(near(joined[1].sourceStart, 5) && near(joined[1].sourceEnd, 7), "It remembers the footage it covers")

    // Two short halves count together.
    let halves = RecordingPauses.bands(of: silences, in: kept([(0, 5.2), (6.8, 10)]))
    try expect(
        describe(halves) == ["0.000-1.000", "5.000-5.400", "7.400-8.400"],
        "Two halves of 0.2 s make a band of 0.4 s: \(describe(halves))"
    )
    let removed = RecordingPauses.bands(of: silences, in: kept([(0, 5), (7, 10)]))
    try expect(
        describe(removed) == ["0.000-1.000", "7.000-8.000"],
        "A pause taken out whole is gone: \(describe(removed))"
    )
}

func testPauseShortening() throws {
    func band(_ start: Double, _ end: Double, opens: Bool = false, closes: Bool = false) -> RecordingPauseBand {
        RecordingPauseBand(
            outputStart: start, outputEnd: end, sourceStart: start, sourceEnd: end,
            opensExport: opens, closesExport: closes
        )
    }
    func expectCut(_ band: RecordingPauseBand, _ start: Double, _ end: Double, _ message: String) throws {
        let cut = RecordingPauses.shortening(band)
        try expect(cut.map { near($0.start, start) && near($0.end, end) } == true, "\(message): \(String(describing: cut))")
    }

    try expectCut(band(5, 7), 5.25, 6.65, "A middle pause keeps 0.25 s after the words and 0.35 s before the next")
    try expectCut(band(0, 1, opens: true), 0, 0.65, "The head keeps 0.35 s before the first words")
    try expectCut(band(9, 11, closes: true), 9.5, 11, "The tail keeps 0.5 s after the last words")
    try expect(RecordingPauses.shortening(band(5, 5.6)) == nil, "A pause of 0.6 s is short enough")
    try expect(RecordingPauses.shortening(band(9, 9.5, closes: true)) == nil, "So is a tail of 0.5 s")
    try expect(RecordingPauses.shortening(band(0, 10, opens: true, closes: true)) == nil, "Nothing but silence is left alone")
}

func testWaveformLevels() throws {
    let rate = 1_000
    var samples = [Float](repeating: 0, count: 20)
    samples += [Float](repeating: 0.25, count: 10) + [Float](repeating: -1, count: 10)
    samples += [Float](repeating: 0.25, count: 20)
    samples += [Float](repeating: 2, count: 5)

    var whole = RecordingWaveform.Builder(sampleRate: rate)
    whole.append(samples)
    let values = whole.finish()
    try expect(Array(values) == [0, 255, 128, 255], "The loudest of each 20 ms, as a square root: \(Array(values))")

    var pieces = RecordingWaveform.Builder(sampleRate: rate)
    for start in stride(from: 0, to: samples.count, by: 7) {
        pieces.append(Array(samples[start..<min(start + 7, samples.count)]))
    }
    try expect(pieces.finish() == values, "How the sound arrives does not matter")

    try expect(RecordingWaveform.level(in: values, from: 0, to: 0.02) == 0, "The first value is silent")
    try expect(RecordingWaveform.level(in: values, from: 0.04, to: 0.06) == 128, "A span reads its own value")
    try expect(RecordingWaveform.level(in: values, from: 0.045, to: 0.05) == 128, "As does part of one")
    try expect(RecordingWaveform.level(in: values, from: 0, to: 1) == 255, "A wide span reads the loudest")
    try expect(RecordingWaveform.level(in: values, from: -1, to: 0) == 0, "Before the sound is silent")
    try expect(RecordingWaveform.level(in: values, from: 5, to: 6) == 0, "As is after it")
}

/// Tone for the stretches in `speaking`, quiet elsewhere.
private func writeSpeechLikeSound(seconds: Double, speaking: [ClosedRange<Double>], to url: URL) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frames = AVAudioFrameCount(seconds * 48_000)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for frame in 0..<Int(frames) {
        let time = Double(frame) / 48_000
        let loud = speaking.contains { $0.contains(time) }
        buffer.floatChannelData![0][frame] = Float(sin(time * 2 * .pi * 220)) * (loud ? 0.5 : 0.001)
    }
    try file.write(from: buffer)
}

func testTakeAnalysisOfSound() async throws {
    let fileManager = FileManager.default
    let directory = fileManager.temporaryDirectory.appendingPathComponent("lectern-analysis-\(UUID().uuidString)")
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: directory) }
    let recording = directory.appendingPathComponent("Take.caf")
    try writeSpeechLikeSound(seconds: 8, speaking: [1.0...2.5, 4.0...6.0], to: recording)

    guard let analysis = try await RecordingTakeAnalysis.listen(to: recording) else {
        throw TestFailure.failed("A recording with sound should be analysed")
    }
    try expect(analysis.level == .voice && analysis.words.isEmpty, "Listening alone finds no words")
    try expect(abs(analysis.levels.count - 400) <= 2, "Fifty values a second: \(analysis.levels.count)")
    try expect(
        RecordingWaveform.level(in: analysis.levels, from: 1.2, to: 1.4) > 150,
        "Speech should stand tall"
    )
    try expect(RecordingWaveform.level(in: analysis.levels, from: 3, to: 3.5) < 20, "A pause should be flat")

    let silences = RecordingPauses.silences(voice: analysis.voice, audioStart: analysis.audioStart, duration: 8)
    let expected = [(0.0, 1.0), (2.5, 4.0), (6.0, 8.0)]
    try expect(
        silences.count == 3 && zip(silences, expected).allSatisfy { abs($0.start - $1.0) < 0.1 && abs($0.end - $1.1) < 0.1 },
        "The pauses should be where nothing was said: \(describe(silences))"
    )

    try expect(RecordingTakeAnalysis.read(forRecordingAt: recording, sessionDirectory: directory) == nil, "Nothing is saved yet")
    analysis.write(forRecordingAt: recording, sessionDirectory: directory)
    try expect(
        fileManager.fileExists(atPath: directory.appendingPathComponent("Take_analysis.json").path),
        "It is saved beside the take"
    )
    try expect(
        RecordingTakeAnalysis.read(forRecordingAt: recording, sessionDirectory: directory) == analysis,
        "And read back as it was"
    )
    try fileManager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: recording.path)
    try expect(
        RecordingTakeAnalysis.read(forRecordingAt: recording, sessionDirectory: directory) == nil,
        "A rewritten recording is listened to again"
    )

    try fileManager.removeItem(at: recording)
    try fileManager.removeItem(at: directory.appendingPathComponent("Take_analysis.json"))
    analysis.write(forRecordingAt: recording, sessionDirectory: directory)
    try expect(
        !fileManager.fileExists(atPath: directory.appendingPathComponent("Take_analysis.json").path),
        "A deleted take gets no stray file"
    )
}
