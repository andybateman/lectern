//
//  RecordingExportOptions.swift
//  Lectern
//
//  Export choices that are more than a single switch. All of them default to
//  what an export did before they existed.
//

import Foundation

nonisolated struct RecordingExportVideoOptions: Equatable, Sendable {
    /// Average bit rate for a 1920 x 1080 frame, which is also the most any
    /// size gets. Smaller frames get their share by pixel count. Nil leaves the
    /// rate to Low, Medium or High.
    var referenceBitRate: Int? = nil
    var minimumBitRate = 2_500_000
    /// Frames closer together than this rate allows are dropped. Nil keeps all.
    var maxFrameRate: Int? = nil
}

nonisolated enum RecordingExportAudioEncoding: Equatable, Sendable {
    case automatic
    case aac(sampleRate: Double, channels: Int, bitRate: Int)
}

nonisolated struct RecordingExportAudioOptions: Equatable, Sendable {
    var evenVolume = false
    /// LUFS for a stereo file.
    var targetLoudness = -16.0
    /// How much of the isolated voice is mixed in, from 0 (off) to 1.
    var noiseReduction = 0.0
    var encoding = RecordingExportAudioEncoding.automatic

    /// What an edited export starts with, until the user says otherwise.
    static let standard = RecordingExportAudioOptions(evenVolume: true, noiseReduction: usualNoiseReduction)
    static let usualNoiseReduction = 0.7

    /// False leaves the sound to be cut and mixed as it always was.
    ///
    /// - Parameter reducingNoise: Whether this take has noise to be reduced:
    ///   see `ExportAudioPlan.canReduceNoise`.
    func needsProcessing(reducingNoise: Bool) -> Bool {
        evenVolume || reducingNoise || encoding != .automatic
    }
}

/// The shape of the export: the recording's own, or cropped around the speaker.
nonisolated enum RecordingExportAspectRatio: String, CaseIterable, Identifiable, Equatable, Sendable {
    case original, widescreen, square, vertical

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .original: return "Original"
        case .widescreen: return "16:9"
        case .square: return "1:1"
        case .vertical: return "9:16"
        }
    }

    /// Ends the name of the export's file, when it is a different shape from
    /// the recording: `_edited_vertical`.
    var fileSuffix: String? {
        switch self {
        case .original: return nil
        case .widescreen: return "wide"
        case .square: return "square"
        case .vertical: return "vertical"
        }
    }

    /// Ends the name of the named copy: `2026-12-09 Team update 9x16`.
    var copyNameSuffix: String? {
        switch self {
        case .original: return nil
        case .widescreen: return "16x9"
        case .square: return "1x1"
        case .vertical: return "9x16"
        }
    }
}

/// A name caption.
nonisolated struct LowerThirdConfiguration: Equatable, Sendable {
    var name: String
    var role: String
    var visibleSeconds: Double
    var startDelay: Double
    var themeID: String
}

nonisolated enum RecordingExportThumbnail: Equatable, Sendable {
    case none
    case automatic
    /// A frame chosen from the take, in seconds from its start.
    case sourceTime(Double)
}

nonisolated enum RecordingExportContainer: String, Equatable, Sendable {
    case mov, mp4
}

/// The named copy made after an edited export.
nonisolated struct RecordingExportDelivery: Equatable, Sendable {
    var savesNamedCopy = true
    /// The folder chosen in Settings, filled in as an export starts. Nil puts
    /// the copy in the take's folder. Not saved with the export, so a re-export
    /// follows the current setting.
    var folder: URL? = nil
    /// The copy is an MP4. Nothing reads another choice yet.
    var container = RecordingExportContainer.mp4
}
