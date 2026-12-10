//
//  RecordingExportPreset.swift
//  Lectern
//
//  Named sets of export settings, and what holding a bit rate and a frame rate
//  takes.
//

import AVFoundation
import Foundation

/// Overrides applied on top of the user's own choices as an export starts.
/// What a preset leaves nil stays as chosen. A preset never switches captions,
/// eye contact, the name caption or noise reduction.
nonisolated struct RecordingExportPreset: Identifiable, Equatable, Sendable {
    let id: String
    let displayName: String
    /// Only what this build does.
    let summary: String
    var resolution: RecordingExportResolutionPreset? = nil
    var video: RecordingExportVideoOptions? = nil
    var savesNamedCopy: Bool? = nil
    var container: RecordingExportContainer? = nil
    var evenVolume: Bool?
    var audioEncoding: RecordingExportAudioEncoding?
    /// Saves a thumbnail. A frame the user chose is kept.
    var thumbnail: RecordingExportThumbnail?

    func applied(to base: RecordingExportSettings) -> RecordingExportSettings {
        var settings = base
        if let resolution { settings.resolutionPreset = resolution }
        if let video { settings.video = video }
        if let savesNamedCopy { settings.delivery.savesNamedCopy = savesNamedCopy }
        if let container { settings.delivery.container = container }
        if let evenVolume { settings.audio.evenVolume = evenVolume }
        if let audioEncoding { settings.audio.encoding = audioEncoding }
        if let thumbnail, settings.thumbnail == .none { settings.thumbnail = thumbnail }
        return settings
    }

    /// Microsoft's upload guidance for Teams and Stream.
    static let teamsReady = RecordingExportPreset(
        id: "teamsReady",
        displayName: "Teams-ready",
        summary: "1080p at most, 30 fps at most, H.264 at about 8 Mbit/s, "
            + "even volume, stereo AAC at 192 kbit/s, with a named MP4 copy and a thumbnail.",
        resolution: .p1080,
        video: RecordingExportVideoOptions(
            referenceBitRate: 8_000_000,
            minimumBitRate: 2_500_000,
            maxFrameRate: 30
        ),
        savesNamedCopy: true,
        container: .mp4,
        evenVolume: true,
        audioEncoding: .aac(sampleRate: 48_000, channels: 2, bitRate: 192_000),
        thumbnail: .automatic
    )

    static let builtIn: [RecordingExportPreset] = [teamsReady]

    static func preset(id: String) -> RecordingExportPreset? {
        builtIn.first { $0.id == id }
    }
}

nonisolated extension RecordingExportSettings {
    /// Nil for the user's own choices.
    var preset: RecordingExportPreset? {
        RecordingExportPreset.preset(id: presetID)
    }

    /// What an edited export runs. The settings themselves keep the user's own
    /// resolution and bit rate, for when no preset is chosen.
    func applyingPreset() -> RecordingExportSettings {
        preset?.applied(to: self) ?? self
    }

    /// How the video is compressed, in every pass that encodes an H.264
    /// export. There is never a quality value: the encoder would follow that
    /// and ignore the average bit rate.
    func videoCompressionProperties(
        for outputSize: CGSize,
        keyFrameInterval: Int,
        expectedFrameRate: Int
    ) -> [String: Any] {
        // Custom goes by the take's rate, so that every pass aims for the same.
        let expectedFrameRate = video.referenceBitRate == nil ? takeFrameRate ?? expectedFrameRate : expectedFrameRate
        return [
            AVVideoAverageBitRateKey: averageBitRate(for: outputSize, frameRate: expectedFrameRate),
            AVVideoMaxKeyFrameIntervalKey: keyFrameInterval,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoAllowFrameReorderingKey: false,
            AVVideoExpectedSourceFrameRateKey: expectedFrameRate
        ]
    }

    /// True when a file with a fixed bit rate came out well over it, which
    /// means some step encoded it its own way.
    func isOverFixedBitRate(_ dataRate: Double, for outputSize: CGSize) -> Bool {
        video.referenceBitRate != nil && dataRate > 1.5 * Double(averageBitRate(for: outputSize))
    }
}

/// Drops frames that come sooner than the frame rate allows: 60 a second
/// becomes 30, 50 becomes 25, and 30 or fewer are all kept.
nonisolated struct RecordingExportFrameLimiter {
    private let minimumSpacing: Double
    private var lastKept: Double?

    init(maxFrameRate: Int) {
        // Short of a whole frame, so that uneven timing loses nothing.
        minimumSpacing = 0.75 / Double(max(maxFrameRate, 1))
    }

    mutating func shouldKeep(_ seconds: Double) -> Bool {
        if let lastKept, seconds - lastKept < minimumSpacing {
            return false
        }
        lastKept = seconds
        return true
    }
}
