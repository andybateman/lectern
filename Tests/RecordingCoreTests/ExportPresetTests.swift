//
//  ExportPresetTests.swift
//  Lectern
//
//  The export presets, the fixed bit rate and the frame rate cap.
//

import AVFoundation
import Foundation

private let hd = CGSize(width: 1920, height: 1080)

private final class PresetPreferenceStore: RecordingExportPreferenceStore {
    private var values: [String: Data] = [:]
    func data(forKey defaultName: String) -> Data? { values[defaultName] }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value as? Data }
}

/// With no preset an export has the choices it had before there were presets.
func testExportSettingsWithoutPresetAreUnchanged() throws {
    let settings = RecordingExportSettings.default
    try expect(settings.preset == nil && settings.applyingPreset() == settings, "No preset by default")
    try expect(settings.video == RecordingExportVideoOptions() && settings.video.maxFrameRate == nil, "No fixed rate or cap")
    try expect(settings.audio.encoding == .automatic && settings.audio == .standard, "The usual sound choices")
    try expect(settings.aspectRatio == .original && settings.lowerThird == nil && settings.thumbnail == .none, "Picture as it was")
    try expect(settings.delivery.container == .mp4, "The named copy is an MP4")
    try expect(settings.averageBitRate(for: hd) == RecordingExportBitRatePreset.medium.averageBitRate(for: hd), "Medium's bit rate")
    try expect(settings.editedOutputSize(for: hd) == settings.outputSize(for: hd), "And its size")

    let properties = settings.videoCompressionProperties(for: hd, keyFrameInterval: 30, expectedFrameRate: 60)
    try expect(properties.count == 5, "Five keys: \(properties.keys.sorted())")
    try expect(properties[AVVideoQualityKey] == nil, "No quality value to override the rate")
    try expect(properties[AVVideoAverageBitRateKey] as? Int == 12_000_000, "8 Mbit/s and half as much again at 60 fps")
    try expect(properties[AVVideoExpectedSourceFrameRateKey] as? Int == 60, "Frame rate hint is passed on")
}

/// Low, Medium and High are bit rates, by size and frame rate.
func testCustomBitRates() throws {
    func rate(_ preset: RecordingExportBitRatePreset, _ width: Int, _ height: Int, _ frames: Int = 30) -> Int {
        RecordingExportSettings(resolutionPreset: .p4K, bitRatePreset: preset)
            .averageBitRate(for: CGSize(width: width, height: height), frameRate: frames)
    }
    let levels = RecordingExportBitRatePreset.allCases
    try expect(levels.map { rate($0, 1920, 1080) } == [4_000_000, 8_000_000, 16_000_000], "1080p30")
    try expect(levels.map { rate($0, 1080, 1920) } == [4_000_000, 8_000_000, 16_000_000], "On its side too")
    try expect(levels.map { rate($0, 3840, 2160) } == [16_000_000, 32_000_000, 64_000_000], "4K is four times")
    try expect(levels.map { rate($0, 1920, 1080, 60) } == [6_000_000, 12_000_000, 24_000_000], "60 fps")
    try expect(rate(.medium, 1280, 720) == 3_555_555, "720p: \(rate(.medium, 1280, 720))")
    try expect(levels.map { rate($0, 320, 180) } == [1_500_000, 2_500_000, 4_000_000], "Floors")
    try expect(rate(.medium, 1920, 1080, 8) == rate(.medium, 1920, 1080, 24), "A still screen counts as 24")
    try expect(rate(.medium, 1920, 1080, 120) == rate(.medium, 1920, 1080, 60), "Nothing gains past 60")
}

/// Every pass of a Custom export aims by the take's frame rate, whatever rate
/// the pass itself would report.
func testCustomBitRateGoesByTheTakesFrameRate() throws {
    var settings = RecordingExportSettings.default
    settings.takeFrameRate = 60
    let properties = settings.videoCompressionProperties(for: hd, keyFrameInterval: 30, expectedFrameRate: 35)
    try expect(properties[AVVideoAverageBitRateKey] as? Int == 12_000_000, "A screen take is 60 fps")
    try expect(properties[AVVideoExpectedSourceFrameRateKey] as? Int == 60, "And the encoder is told so")

    settings.presetID = "teamsReady"
    let preset = settings.applyingPreset().videoCompressionProperties(for: hd, keyFrameInterval: 30, expectedFrameRate: 30)
    try expect(preset[AVVideoExpectedSourceFrameRateKey] as? Int == 30, "The preset keeps its own")
}

func testExportPresetTeamsReady() throws {
    var base = RecordingExportSettings(resolutionPreset: .p4K, bitRatePreset: .high)
    base.presetID = RecordingExportPreset.teamsReady.id
    base.delivery.savesNamedCopy = false
    let settings = base.applyingPreset()

    try expect(settings.resolutionPreset == .p1080, "1080p")
    try expect(settings.video.maxFrameRate == 30, "30 fps at most")
    try expect(settings.delivery.savesNamedCopy && settings.delivery.container == .mp4, "With an MP4 copy")
    try expect(settings.audio.noiseReduction == base.audio.noiseReduction && settings.thumbnail == .automatic, "A thumbnail, and noise reduction left alone")
    try expect(settings.lowerThird == nil && settings.aspectRatio == base.aspectRatio, "No name caption or shape of its own")
    try expect(settings.audio.evenVolume && settings.audio.encoding != .automatic, "Even volume as stereo AAC")
    try expect(base.resolutionPreset == .p4K && !base.delivery.savesNamedCopy, "The user's own choices are kept")

    func rate(_ width: Int, _ height: Int) -> Int {
        settings.averageBitRate(for: CGSize(width: width, height: height))
    }
    try expect(rate(1920, 1080) == 8_000_000 && rate(1080, 1920) == 8_000_000, "8 Mbit/s at 1080p")
    try expect(rate(1080, 1080) == 4_500_000, "A square gets its share")
    try expect(rate(1280, 720) == 3_555_555, "So does 720p: \(rate(1280, 720))")
    try expect(rate(640, 360) == 2_500_000, "Never under the floor")
    try expect(rate(3840, 2160) == 8_000_000, "Never over the reference")
    try expect(settings.averageBitRate(for: hd, frameRate: 60) == 8_000_000, "The preset's rate is by size alone")
    let properties = settings.videoCompressionProperties(for: hd, keyFrameInterval: 30, expectedFrameRate: 30)
    try expect(properties[AVVideoQualityKey] == nil, "The quality key is left out")
    try expect(properties[AVVideoAverageBitRateKey] as? Int == 8_000_000, "The rate is asked for")

    try expect(!settings.isOverFixedBitRate(11_000_000, for: hd), "A little over is normal")
    try expect(settings.isOverFixedBitRate(13_000_000, for: hd), "Half as much again is not")
    try expect(!base.isOverFixedBitRate(30_000_000, for: hd), "Without a fixed rate there is no target")

    try expect(RecordingExportPreset.preset(id: "") == nil, "Empty is Custom")
    try expect(RecordingExportPreset.preset(id: "nonsense") == nil, "So is an unknown id")
}

/// A preset leaves the choices that are the user's own.
func testExportPresetNeverSwitchesTheUsersChoices() throws {
    for on in [true, false] {
        var base = RecordingExportSettings.default
        base.captionsEnabled = on
        base.webVTTEnabled = on
        base.eyeContactEnabled = on
        base.audio.noiseReduction = on ? 0.7 : 0
        base.lowerThird = on ? LowerThirdConfiguration(name: "A", role: "B", visibleSeconds: 5, startDelay: 1, themeID: "plain") : nil
        for preset in RecordingExportPreset.builtIn {
            let settings = preset.applied(to: base)
            try expect(settings.captionsEnabled == on && settings.webVTTEnabled == on, "\(preset.id): captions")
            try expect(settings.eyeContactEnabled == on, "\(preset.id): eye contact")
            try expect(settings.audio.noiseReduction == base.audio.noiseReduction, "\(preset.id): noise reduction")
            try expect(settings.lowerThird == base.lowerThird, "\(preset.id): name caption")
        }
    }
}

/// Re-export reads the preset from the take's history, and the next export
/// from the preferences.
func testExportSettingsKeepPreset() throws {
    var chosen = RecordingExportSettings(resolutionPreset: .p4K, bitRatePreset: .high)
    chosen.presetID = "teamsReady"

    let preferences = RecordingExportPreferences(store: PresetPreferenceStore())
    preferences.remember(chosen, eyeContact: .unavailable(reason: GazeAvailability.noCameraReason))
    try expect(preferences.settings == chosen, "The preset and the Custom choices are remembered")

    let record = RecordingExportRecord(settings: chosen, cuts: [], appBuild: "21")
    let read = try JSONDecoder().decode(RecordingExportRecord.self, from: JSONEncoder().encode(record))
    try expect(read.settings == chosen, "The history keeps what was chosen, not what the preset made of it")
    try expect(read.settings.applyingPreset().video.referenceBitRate == 8_000_000, "So a re-export holds the preset's rate")

    let older = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(#"{"bitRatePreset": "high"}"#.utf8))
    try expect(older.presetID.isEmpty && older.bitRatePreset == .high, "Takes from before presets stay Custom")
    let unknown = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(#"{"presetID": "later"}"#.utf8))
    try expect(unknown.presetID.isEmpty, "A preset this build does not have is Custom")
}

func testExportFrameLimiter() throws {
    func kept(_ times: [Double]) -> Int {
        var limiter = RecordingExportFrameLimiter(maxFrameRate: 30)
        return times.filter { limiter.shouldKeep($0) }.count
    }
    func second(at rate: Int) -> [Double] {
        (0..<rate).map { Double($0) / Double(rate) }
    }
    try expect(kept(second(at: 60)) == 30, "60 becomes 30")
    try expect(kept(second(at: 50)) == 25, "50 becomes 25")
    try expect(kept(second(at: 30)) == 30, "30 loses nothing")
    try expect(kept(second(at: 24)) == 24, "24 loses nothing")
    try expect(kept(second(at: 30).enumerated().map { $0.element + ($0.offset.isMultiple(of: 2) ? 0.004 : -0.003) }) == 30,
               "Uneven timing loses nothing")
}

/// The encoder holds the rate it is asked for, for the preset and for Custom.
func testExportFixedBitRateHolds() async throws {
    var teams = RecordingExportSettings.default
    teams.presetID = "teamsReady"
    for (name, settings) in [("Teams-ready", teams.applyingPreset()), ("Custom Medium", .default)] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bit-rate-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeBusyMovie(to: url, settings: settings, seconds: 4)

        guard let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first else {
            throw TestFailure.failed("No video track")
        }
        let dataRate = Double(try await track.load(.estimatedDataRate))
        try expect(dataRate > 6_000_000 && dataRate < 10_000_000, "\(name), about 8 Mbit/s: got \(Int(dataRate))")
    }
}

/// Noise that changes every frame. At Medium or High quality it comes out far
/// above 8 Mbit/s (27 at High on an M-series Mac), so the rate here is held,
/// not just what the picture needs.
private func writeBusyMovie(to url: URL, settings: RecordingExportSettings, seconds: Int) async throws {
    let width = Int(hd.width)
    let height = Int(hd.height)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: settings.videoCompressionProperties(
            for: hd,
            keyFrameInterval: 30,
            expectedFrameRate: 30
        )
    ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    guard writer.startWriting() else { throw TestFailure.failed("The writer did not start") }
    writer.startSession(atSourceTime: .zero)

    var state: UInt64 = 88_172_645_463_325_252
    let noise: [UInt8] = (0..<(width * 2)).map { _ in
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return UInt8(truncatingIfNeeded: state % 96) &+ 80
    }
    for frame in 0..<(seconds * 30) {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { throw TestFailure.failed("No pixel buffer") }
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        noise.withUnsafeBufferPointer { noise in
            for y in 0..<height {
                // Blocks of eight pixels, each row of blocks read from its own
                // place in the noise.
                let start = ((y / 8) * 977 + frame * 7919) % width
                let row = base + y * rowBytes
                for x in 0..<width {
                    let value = noise[start + x / 8]
                    row[x * 4] = value
                    row[x * 4 + 1] = value
                    row[x * 4 + 2] = value
                    row[x * 4 + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw TestFailure.failed("The busy movie was not written") }
}
