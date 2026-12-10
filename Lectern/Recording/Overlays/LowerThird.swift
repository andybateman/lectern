//
//  LowerThird.swift
//  Lectern
//
//  The name caption: its looks (themes), when it is on screen and how its
//  text is fitted into a width. Pure, so the renderer and the checks share it.
//

import CoreGraphics
import Foundation

/// A colour as sRGB, from the six digits of a web colour.
nonisolated struct LowerThirdColour: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    var alpha = 1.0

    init(hex: UInt32, alpha: Double = 1) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
        self.alpha = alpha
    }

    func cgColor(in colorSpace: CGColorSpace) -> CGColor {
        CGColor(colorSpace: colorSpace, components: [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)])
            ?? CGColor(gray: 0, alpha: CGFloat(alpha))
    }
}

/// How a name caption looks. The font names are PostScript names tried in
/// order, the wanted ones then the stand-ins; when none is installed the
/// system's heavy (name) or medium (role) is used.
nonisolated struct LowerThirdTheme: Equatable, Sendable {
    let id: String
    let displayName: String
    let panel: LowerThirdColour
    /// A bar down the left edge, if the theme has one.
    let accent: LowerThirdColour?
    let nameColour: LowerThirdColour
    let roleColour: LowerThirdColour
    let nameFontNames: [String]
    let nameFallbackFontNames: [String]
    /// What the wanted name font is called, for Settings to say.
    let nameFontLabel: String
    let roleFontNames: [String]

    /// Black at the opacity of a caption box, white system type.
    static let standard = LowerThirdTheme(
        id: "standard",
        displayName: "Standard",
        panel: LowerThirdColour(hex: 0x000000, alpha: 0.62),
        accent: nil,
        nameColour: LowerThirdColour(hex: 0xFFFFFF),
        roleColour: LowerThirdColour(hex: 0xE5E7EB),
        nameFontNames: [],
        nameFallbackFontNames: [],
        nameFontLabel: "the system font",
        roleFontNames: []
    )

    /// A dark slate panel with a blue bar down its left edge, in system type.
    static let slate = LowerThirdTheme(
        id: "slate",
        displayName: "Slate",
        panel: LowerThirdColour(hex: 0x1F2937, alpha: 0.92),
        accent: LowerThirdColour(hex: 0x3B82F6),
        nameColour: LowerThirdColour(hex: 0xFFFFFF),
        roleColour: LowerThirdColour(hex: 0xE5E7EB),
        nameFontNames: [],
        nameFallbackFontNames: [],
        nameFontLabel: "the system font",
        roleFontNames: []
    )

    /// The themes to choose from: any a local file adds (see PersonalExample/),
    /// then the built-in ones.
    static var all: [LowerThirdTheme] { personalThemes + [slate, standard] }

    /// The theme with this ID, or the standard one.
    static func theme(id: String) -> LowerThirdTheme {
        all.first { $0.id == id } ?? .standard
    }
}

nonisolated extension LowerThirdConfiguration {
    static let defaultVisibleSeconds = 5.0
    static let defaultStartDelay = 0.5
    static let visibleSecondsRange = 3.0...10.0

    var theme: LowerThirdTheme { LowerThirdTheme.theme(id: themeID) }
}

/// When the name caption is on screen, in seconds of the export.
nonisolated enum LowerThirdTiming {
    static let fadeSeconds = 0.35
    /// How far it slides, as a fraction of the frame's width.
    static let slideFraction = 0.03
    /// An export shorter than this has no name caption.
    static let minimumExportSeconds = 2.0

    /// From the first frame it shows on to the end of its fade out, shortened
    /// where the export ends first. Nil if the export is too short for it.
    static func window(
        for configuration: LowerThirdConfiguration,
        exportDuration: Double
    ) -> ClosedRange<Double>? {
        guard exportDuration >= minimumExportSeconds else { return nil }
        let start = max(0, configuration.startDelay)
        let end = min(start + max(configuration.visibleSeconds, 0), exportDuration)
        guard end - start > 0.1 else { return nil }
        return start...end
    }

    /// How opaque it is, and how far along its slide: 0 is the start of the
    /// slide and 1 is at rest.
    static func state(
        at seconds: Double,
        for configuration: LowerThirdConfiguration,
        exportDuration: Double
    ) -> (opacity: Double, slide: Double) {
        guard let window = window(for: configuration, exportDuration: exportDuration),
              window.contains(seconds)
        else {
            return (0, 1)
        }
        let fade = min(fadeSeconds, (window.upperBound - window.lowerBound) / 2)
        let sinceStart = seconds - window.lowerBound
        let untilEnd = window.upperBound - seconds
        let arriving = min(1, max(0, sinceStart / fade))
        let leaving = min(1, max(0, untilEnd / fade))
        // Slowing as it arrives; leaving is a plain fade.
        let eased = 1 - (1 - arriving) * (1 - arriving)
        return (min(eased, leaving), eased)
    }
}

/// The name and role, fitted into the width a caption may use.
nonisolated struct LowerThirdTextLayout: Equatable, Sendable {
    var name: String
    var nameScale: Double
    var roleLines: [String]
    var roleScale: Double

    static let shrinkScale = 0.75
    static let ellipsis = "\u{2026}"

    /// - Parameters:
    ///   - maxWidth: The widest a line of text may be.
    ///   - nameWidth: Width of a piece of text in the name's font at full size.
    ///   - roleWidth: The same for the role.
    static func fit(
        name: String,
        role: String,
        maxWidth: Double,
        nameWidth: (String) -> Double,
        roleWidth: (String) -> Double
    ) -> LowerThirdTextLayout {
        let (fittedName, nameScale) = single(name, maxWidth: maxWidth, width: nameWidth)
        let (roleLines, roleScale) = wrapped(role, maxWidth: maxWidth, width: roleWidth)
        return LowerThirdTextLayout(name: fittedName, nameScale: nameScale, roleLines: roleLines, roleScale: roleScale)
    }

    /// One line: full size, else smaller, else cut short with an ellipsis.
    private static func single(_ text: String, maxWidth: Double, width: (String) -> Double) -> (String, Double) {
        if width(text) <= maxWidth { return (text, 1) }
        if width(text) * shrinkScale <= maxWidth { return (text, shrinkScale) }
        return (truncated(text, maxWidth: maxWidth / shrinkScale, width: width), shrinkScale)
    }

    /// One line if it fits, else two broken after the last comma, else smaller,
    /// else cut short.
    private static func wrapped(_ text: String, maxWidth: Double, width: (String) -> Double) -> ([String], Double) {
        guard !text.isEmpty else { return ([], 1) }
        if width(text) <= maxWidth { return ([text], 1) }

        var lines = [text]
        if let comma = text.lastIndex(of: ",") {
            let first = String(text[...comma]).trimmingCharacters(in: .whitespaces)
            let second = String(text[text.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
            if !first.isEmpty, !second.isEmpty {
                lines = [first, second]
            }
        }
        let widest = lines.map(width).max() ?? 0
        if widest <= maxWidth { return (lines, 1) }
        if widest * shrinkScale <= maxWidth { return (lines, shrinkScale) }
        let limit = maxWidth / shrinkScale
        return (lines.map { width($0) <= limit ? $0 : truncated($0, maxWidth: limit, width: width) }, shrinkScale)
    }

    private static func truncated(_ text: String, maxWidth: Double, width: (String) -> Double) -> String {
        var characters = Array(text)
        while !characters.isEmpty {
            let candidate = String(characters).trimmingCharacters(in: .whitespaces) + ellipsis
            if width(candidate) <= maxWidth { return candidate }
            characters.removeLast()
        }
        return ellipsis
    }
}
