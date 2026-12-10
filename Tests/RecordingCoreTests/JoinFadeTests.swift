//
//  JoinFadeTests.swift
//  Lectern
//
//  The fades at the joins of an edit: where they are, and what the mixed sound
//  does across them.
//

import AVFoundation
import Foundation

private func segment(_ start: Double, _ end: Double, at output: Double) -> RecordingAudioSegment {
    RecordingAudioSegment(sourceStart: start, duration: end - start, outputStart: output)
}

private func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.000_5) -> Bool {
    abs(a - b) <= tolerance
}

/// Cuts sit on frames, and many frame times are not whole ticks of a coarse clock.
private func testSegmentsAbut() throws {
    for first in 1..<600 {
        let one = segment(0, Double(first) / 60, at: 0)
        let two = segment(10, 12, at: one.duration)
        try expect(one.outputRange.end == two.outputTime, "One stretch ends exactly where the next begins")
        try expect(one.sourceRange.duration == one.outputRange.duration, "And is as long in as out")
    }

    let joined = RecordingAudioSegment.joiningContiguous(
        [segment(0, 4.033333333333333, at: 0), segment(4.033333333333333, 9, at: 4.033333333333333), segment(11, 12, at: 9)]
    )
    try expect(joined.count == 2 && joined[0].sourceStart == 0 && near(joined[0].duration, 9, 0.000_001), "A split is one stretch of sound")
}

func testJoinFadeRanges() throws {
    try testSegmentsAbut()

    func ramps(_ segments: [RecordingAudioSegment], of duration: Double? = 20) -> [RecordingJoinFades.Ramp] {
        RecordingJoinFades.ramps(for: segments, sourceDuration: duration)
    }
    func describe(_ ramps: [RecordingJoinFades.Ramp]) -> [String] {
        ramps.map {
            String(format: "%@ %.3f-%.3f", $0.rises ? "in" : "out", $0.range.start.seconds, $0.range.end.seconds)
        }
    }

    try expect(ramps([segment(0, 20, at: 0)]).isEmpty, "The whole take has no fades")
    try expect(
        ramps([segment(0, 7, at: 0), segment(7, 20, at: 7)]).isEmpty,
        "A split with nothing left out, such as a change of layout, has none"
    )
    try expect(
        ramps([segment(0, 7, at: 0), segment(7.000_5, 20, at: 7)]).isEmpty,
        "Nor does a skip under a millisecond"
    )

    try expect(
        describe(ramps([segment(0, 5, at: 0), segment(8, 20, at: 5)])) == ["out 4.975-5.000", "in 5.000-5.025"],
        "Out over the last 25 ms, in over the first 25 ms"
    )
    try expect(
        describe(ramps([segment(2, 18, at: 0)])) == ["in 0.000-0.025", "out 15.975-16.000"],
        "Footage cut off either end is faded too"
    )
    try expect(
        describe(ramps([segment(0, 19.98, at: 0)])).isEmpty,
        "The last few milliseconds of a take are not a cut"
    )
    try expect(
        describe(ramps([segment(0, 18, at: 0)], of: nil)).isEmpty,
        "With the length unknown the end is left alone"
    )

    let short = ramps([segment(0, 1, at: 0), segment(3, 3.04, at: 1), segment(6, 20, at: 1.04)])
    try expect(
        near(short[1].range.duration.seconds, 0.02) && near(short[2].range.duration.seconds, 0.02),
        "No fade is longer than half of its stretch"
    )

    // Times from older edits sit between the timescale's ticks.
    var generator = SystemRandomNumberGenerator()
    for _ in 0..<500 {
        var segments: [RecordingAudioSegment] = []
        var source = 0.0
        var output = 0.0
        for _ in 0..<6 {
            source += Bool.random() ? 0 : Double.random(in: 0.002...0.4, using: &generator)
            let length = Double.random(in: 0.05...0.5, using: &generator)
            segments.append(segment(source, source + length, at: output))
            source += length
            output += length
        }
        let result = ramps(segments, of: 30)
        try expect(
            zip(result, result.dropFirst()).allSatisfy { $0.range.end <= $1.range.start }
                && result.allSatisfy { $0.range.duration > .zero },
            "Fades never overlap, which AVFoundation does not allow"
        )
    }
}

/// A steady level, so that the sound's loudness at any moment is the fade's.
private func writeLevel(_ level: Float, seconds: Double, to url: URL) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 48_000))!
    buffer.frameLength = buffer.frameCapacity
    for frame in 0..<Int(buffer.frameLength) {
        buffer.floatChannelData![0][frame] = level
    }
    try file.write(from: buffer)
}

private func mixedSamples(of composition: AVMutableComposition, mix: [AVAudioMixInputParameters]) async throws -> [Float] {
    let tracks = try await composition.loadTracks(withMediaType: .audio)
    let reader = try AVAssetReader(asset: composition)
    let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 48_000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false
    ])
    let audioMix = AVMutableAudioMix()
    audioMix.inputParameters = mix
    output.audioMix = audioMix
    reader.add(output)
    try expect(reader.startReading(), "The composition can be read")

    var samples: [Float] = []
    while let buffer = output.copyNextSampleBuffer() {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
        var piece = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
        _ = piece.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
        }
        samples += piece
    }
    return samples
}

@MainActor
func testJoinFadesInTheMix() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("LecternFades-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("level.wav")
    try writeLevel(0.5, seconds: 4, to: url)

    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .audio)

    func render(_ audioTracks: [AVAssetTrack], _ segments: [RecordingAudioSegment]) async throws -> [Float] {
        let composition = AVMutableComposition()
        let mix = RecordingEditedAudio.add(audioTracks, segments: segments, sourceDuration: 4, to: composition)
        return try await mixedSamples(of: composition, mix: mix)
    }
    func level(_ samples: [Float], at time: Double) -> Double {
        Double(samples[min(max(Int(time * 48_000), 0), samples.count - 1)])
    }
    func biggestStep(_ samples: [Float]) -> Float {
        zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
    }

    let split = try await render(tracks, [segment(0, 2, at: 0), segment(2, 4, at: 2)])
    try expect(split.allSatisfy { abs($0 - 0.5) < 0.001 }, "A split leaves the sound as it was")

    // One second left out of the middle: the join is at 1 s of the result.
    let cut = try await render(tracks, [segment(0, 1, at: 0), segment(2, 4, at: 1)])
    try expect(abs(cut.count - 3 * 48_000) <= 48, "Three seconds of sound, as of picture")
    try expect(near(level(cut, at: 0.97), 0.5, 0.001) && near(level(cut, at: 1.03), 0.5, 0.001), "Full level either side")
    try expect(near(level(cut, at: 0.9875), 0.25, 0.02), "Half way down half way through the fade")
    try expect(near(level(cut, at: 1), 0, 0.01), "Silent at the join")
    try expect(near(level(cut, at: 1.0125), 0.25, 0.02), "Half way up after")
    try expect(biggestStep(cut) < 0.01, "No jump from one sample to the next, so no click")

    // Head and tail cut off.
    let trimmed = try await render(tracks, [segment(0.5, 3, at: 0)])
    try expect(near(level(trimmed, at: 0), 0, 0.01), "Starts from silence")
    try expect(near(level(trimmed, at: 0.5), 0.5, 0.001), "At full level in between")
    try expect(level(trimmed, at: 2.5 - 1.0 / 48_000) < 0.01, "Ends in silence")

    // System sound and microphone keep their own levels either side of a fade.
    let both = try await render(tracks + tracks, [segment(0, 1, at: 0), segment(2, 4, at: 1)])
    let full = 0.5 * 0.55 + 0.5 * 0.85
    try expect(near(level(both, at: 0.5), full, 0.002) && near(level(both, at: 2), full, 0.002), "Mixed at the usual levels")
    try expect(near(level(both, at: 1), 0, 0.02), "Both faded at the join")
}
