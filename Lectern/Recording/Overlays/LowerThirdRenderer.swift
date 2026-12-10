//
//  LowerThirdRenderer.swift
//  Lectern
//
//  Draws the name caption's panel once, as a picture with a transparent
//  background in sRGB. Core Image converts it into the export's colour space,
//  so the navy on screen is the navy that was chosen.
//

import AppKit
import CoreText

nonisolated enum LowerThirdFonts {
    /// The first font of these that is installed, or nil. CoreText gives
    /// another font without a word when the name is unknown, so the name of
    /// what came back is checked.
    static func installed(_ postScriptNames: [String], size: CGFloat) -> CTFont? {
        for name in postScriptNames {
            let font = CTFontCreateWithName(name as CFString, size, nil)
            if CTFontCopyPostScriptName(font) as String == name {
                return font
            }
        }
        return nil
    }

    static func nameFont(for theme: LowerThirdTheme, size: CGFloat) -> CTFont {
        installed(theme.nameFontNames + theme.nameFallbackFontNames, size: size) ?? NSFont.systemFont(ofSize: size, weight: .heavy) as CTFont
    }

    static func roleFont(for theme: LowerThirdTheme, size: CGFloat) -> CTFont {
        installed(theme.roleFontNames, size: size) ?? NSFont.systemFont(ofSize: size, weight: .medium) as CTFont
    }

    /// The font the name is set in, as a line for Settings to show.
    static func nameFontDescription(for theme: LowerThirdTheme) -> String {
        if installed(theme.nameFontNames, size: 12) != nil || theme.nameFontNames.isEmpty {
            return "Name set in \(theme.nameFontLabel)."
        }
        let stand = installed(theme.nameFallbackFontNames, size: 12).map { CTFontCopyFullName($0) as String }
        return "\(theme.nameFontLabel) is not installed: the name is set in \(stand ?? "the system font")."
    }
}

nonisolated enum LowerThirdRenderer {
    static let colorSpace = CaptionTextRenderer.colorSpace

    /// The panel with its text, or nil for an empty name or a failed draw.
    static func image(
        for configuration: LowerThirdConfiguration,
        layout: ExportOverlayLayout
    ) -> CGImage? {
        let name = configuration.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let theme = configuration.theme
        let short = Double(min(layout.frameSize.width, layout.frameSize.height))
        let padding = LowerThirdMetrics.horizontalPadding * short
        let verticalPadding = LowerThirdMetrics.verticalPadding * short
        let gap = LowerThirdMetrics.lineGap * short
        let barWidth = theme.accent == nil ? 0 : (LowerThirdMetrics.barWidth * short).rounded()

        let nameFont = LowerThirdFonts.nameFont(for: theme, size: CGFloat(layout.nameFontSize))
        let roleFont = LowerThirdFonts.roleFont(for: theme, size: CGFloat(layout.roleFontSize))
        func line(_ text: String, font: CTFont, scale: Double, colour: LowerThirdColour) -> CTLine {
            let scaled = scale == 1 ? font : CTFontCreateCopyWithAttributes(font, CTFontGetSize(font) * CGFloat(scale), nil, nil)
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): scaled,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour.cgColor(in: colorSpace)
            ]))
        }
        func width(_ line: CTLine) -> Double {
            Double(CTLineGetTypographicBounds(line, nil, nil, nil))
        }

        let maxTextWidth = layout.lowerThirdMaxWidth - 2 * padding - barWidth
        let text = LowerThirdTextLayout.fit(
            name: name,
            role: configuration.role.trimmingCharacters(in: .whitespacesAndNewlines),
            maxWidth: maxTextWidth,
            nameWidth: { width(line($0, font: nameFont, scale: 1, colour: theme.nameColour)) },
            roleWidth: { width(line($0, font: roleFont, scale: 1, colour: theme.roleColour)) }
        )

        let nameLine = line(text.name, font: nameFont, scale: text.nameScale, colour: theme.nameColour)
        let roleLines = text.roleLines.map { line($0, font: roleFont, scale: text.roleScale, colour: theme.roleColour) }

        func box(_ font: CTFont, scale: Double) -> (ascent: Double, height: Double) {
            let size = Double(CTFontGetSize(font)) * scale
            let ascent = Double(CTFontGetAscent(font)) * scale
            let natural = ascent + Double(CTFontGetDescent(font)) * scale
            return (ascent, min(natural, LowerThirdMetrics.lineHeight * size).rounded(.up))
        }
        let nameBox = box(nameFont, scale: text.nameScale)
        let roleBox = box(roleFont, scale: text.roleScale)

        let textWidth = ([width(nameLine)] + roleLines.map(width)).max() ?? 0
        let panelWidth = (barWidth + 2 * padding + textWidth).rounded(.up)
        let roleHeight = Double(roleLines.count) * roleBox.height
        let panelHeight = (2 * verticalPadding + nameBox.height + (roleLines.isEmpty ? 0 : gap + roleHeight)).rounded(.up)

        guard let context = CGContext(
            data: nil,
            width: Int(panelWidth),
            height: Int(panelHeight),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }

        let panel = CGRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        let radius = min(LowerThirdMetrics.cornerRadius * short, panelHeight / 2)
        context.saveGState()
        context.addPath(CGPath(roundedRect: panel, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.setFillColor(theme.panel.cgColor(in: colorSpace))
        context.fill(panel)
        if let accent = theme.accent {
            context.setFillColor(accent.cgColor(in: colorSpace))
            context.fill(CGRect(x: 0, y: 0, width: barWidth, height: panelHeight))
        }
        context.restoreGState()

        context.setShouldSmoothFonts(false)
        let left = barWidth + padding
        var baseline = panelHeight - verticalPadding - nameBox.ascent
        context.textPosition = CGPoint(x: left, y: baseline)
        CTLineDraw(nameLine, context)
        baseline -= nameBox.height - nameBox.ascent + gap
        for roleLine in roleLines {
            baseline -= roleBox.ascent
            context.textPosition = CGPoint(x: left, y: baseline)
            CTLineDraw(roleLine, context)
            baseline -= roleBox.height - roleBox.ascent
        }
        return context.makeImage()
    }
}
