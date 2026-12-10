//
//  CaptionAppearance.swift
//  Lectern
//
//  How burnt-in captions look. Every look uses the same font, size and place,
//  so the lines break in the same places whichever is chosen, the .srt and
//  .vtt files are the same, and the caption stays inside the zone that
//  ExportOverlayLayout keeps for it.
//

import CoreGraphics
import Foundation

/// A colour as red, green, blue and alpha, each 0 to 1, in sRGB.
nonisolated struct CaptionColour: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha = 1.0

    init(_ red: Double, _ green: Double, _ blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    static let white = CaptionColour(1, 1, 1)
    static let black = CaptionColour(0, 0, 0)

    var cgColor: CGColor {
        CGColor(
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            components: [red, green, blue, alpha]
        ) ?? CGColor(gray: 1, alpha: 1)
    }
}

/// The choice made for an export.
nonisolated enum CaptionAppearance: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// White on a translucent dark box: what captions have always been.
    case standard
    /// As standard, with the word being said in coral.
    case highlight
    /// A darker box, and the word being said on a coral chip.
    case chip
    /// No box: heavy outlined text, and the word being said in yellow.
    case outline

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .highlight: return "Highlight"
        case .chip: return "Word chip"
        case .outline: return "Outline"
        }
    }

    var detail: String {
        switch self {
        case .standard: return "White text on a dark box."
        case .highlight: return "The word being said is coral."
        case .chip: return "The word being said sits on a coral chip."
        case .outline: return "Outlined text with no box. The word being said is yellow."
        }
    }

    /// Whether the word being said looks different from the rest.
    var highlightsSpokenWord: Bool { self != .standard }

    /// Opacity of the box behind the text. Nil for none.
    var boxOpacity: Double? {
        switch self {
        case .standard, .highlight: return nil
        case .chip: return 0.82
        case .outline: return 0
        }
    }

    var textColour: CaptionColour { .white }

    /// The word being said, as text.
    var spokenTextColour: CaptionColour {
        switch self {
        case .standard, .chip: return .white
        case .highlight: return CaptionAppearance.coral
        case .outline: return CaptionAppearance.yellow
        }
    }

    /// Fills the space behind the word being said. Nil for none.
    var chipColour: CaptionColour? {
        self == .chip ? CaptionAppearance.coral : nil
    }

    /// The outline of the text, as a share of the font size. Zero for none.
    var outlineWidth: Double { self == .outline ? 0.13 : 0 }

    static let coral = CaptionColour(0.918, 0.408, 0.322)
    static let yellow = CaptionColour(1, 0.847, 0.29)
}
