import AVFoundation
import Foundation

private final class ProgressReports: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [Double] = []

    var values: [Double] { lock.withLock { reports } }

    func add(_ value: Double) {
        lock.withLock { reports.append(value) }
    }
}

@MainActor
func testCaptionAudioReader() async throws {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("LecternCaptionAudio-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }

    // One second of stereo at 48 kHz with the same tone on both sides.
    do {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16
        ])
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000)!
        buffer.frameLength = 48_000
        for channel in 0..<2 {
            for frame in 0..<48_000 {
                buffer.floatChannelData![channel][frame] = 0.5 * Float(sin(2 * Double.pi * 440 * Double(frame) / 48_000))
            }
        }
        try file.write(from: buffer)
    }

    guard let audio = try await CaptionAudioReader.open(url) else {
        throw TestFailure.failed("A file with a sound track should open")
    }
    var samples: [Float] = []
    let reports = ProgressReports()
    let start = try audio.read(progress: { reports.add($0) }) {
        samples += $0
    }
    let progress = reports.values
    try expect(start == 0, "Audio from the start of a file should begin at 0, got \(start)")
    try expect(samples.count == 16_000, "One second should read as 16,000 samples, got \(samples.count)")
    let peak = samples.map { abs($0) }.max() ?? 0
    try expect(peak > 0.45 && peak < 0.55, "Mixing the channels down should keep the level, got \(peak)")
    try expect(!progress.isEmpty && progress == progress.sorted(), "Reading should report its progress in order")
}
