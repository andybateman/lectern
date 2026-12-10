//
//  CaptionTextRenderer.swift
//  Lectern
//
//  Draws the caption box and its text for one cue, on a transparent background.
//  Apart from the burn-in pass so that the layout checks can use it.
//

import AppKit
import CoreText

/// Lays out and draws caption text at one font size.
nonisolated struct CaptionTextRenderer {
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    let style: CaptionStyle
    private let font: CTFont
    private let attributes: [NSAttributedString.Key: Any]

    init(style: CaptionStyle) {
        self.style = style
        let font = NSFont.systemFont(ofSize: CGFloat(style.fontSize), weight: .semibold) as CTFont
        self.font = font
        attributes = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
        ]
    }

    private func line(_ text: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    func width(of text: String) -> Double {
        Double(CTLineGetTypographicBounds(line(text), nil, nil, nil))
    }

    /// The line with the word being said in its own colour. The colour changes
    /// nothing about where the letters sit.
    private func line(_ text: String, spoken: NSRange?) -> CTLine {
        let string = NSMutableAttributedString(string: text, attributes: attributes)
        if let spoken, NSMaxRange(spoken) <= string.length {
            string.addAttribute(
                NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                value: style.appearance.spokenTextColour.cgColor,
                range: spoken
            )
        }
        return CTLineCreateWithAttributedString(string)
    }

    /// The caption box with its text, on a transparent background.
    ///
    /// - Parameter activeWord: Index into `cue.words` of the word being said.
    ///   It is picked out as the appearance says; nil picks out none.
    func image(for cue: CaptionCue, activeWord: Int? = nil) -> CGImage? {
        let appearance = style.appearance
        let spoken = appearance.highlightsSpokenWord ? activeWord.flatMap { cue.words.indices.contains($0) ? cue.words[$0] : nil } : nil
        let lines = cue.lines.enumerated().map { index, text in
            line(text, spoken: spoken.flatMap { $0.line == index ? NSRange(location: $0.location, length: $0.length) : nil })
        }
        guard !lines.isEmpty else { return nil }

        let widths = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let lineHeight = (ascent + descent).rounded(.up)
        let lineSpacing = CGFloat(style.lineSpacing)
        let horizontalPadding = CGFloat(style.horizontalPadding)
        let verticalPadding = CGFloat(style.verticalPadding)

        let boxWidth = ((widths.max() ?? 0) + horizontalPadding * 2).rounded(.up)
        let boxHeight = (CGFloat(lines.count) * lineHeight
            + CGFloat(lines.count - 1) * lineSpacing
            + verticalPadding * 2).rounded(.up)

        guard let context = CGContext(
            data: nil,
            width: Int(boxWidth),
            height: Int(boxHeight),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: Self.colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }

        let box = CGRect(x: 0, y: 0, width: boxWidth, height: boxHeight)
        let radius = min(CGFloat(style.cornerRadius), boxHeight / 2, boxWidth / 2)
        if style.boxOpacity > 0 {
            context.setFillColor(CGColor(gray: 0, alpha: CGFloat(style.boxOpacity)))
            context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }

        func baseline(_ index: Int) -> CGFloat {
            boxHeight - verticalPadding - ascent - CGFloat(index) * (lineHeight + lineSpacing)
        }
        func left(_ index: Int) -> CGFloat {
            (boxWidth - widths[index]) / 2
        }

        // The chip goes behind the text.
        if let chip = appearance.chipColour, let spoken, lines.indices.contains(spoken.line) {
            let target = lines[spoken.line]
            let from = CTLineGetOffsetForStringIndex(target, spoken.location, nil)
            let to = CTLineGetOffsetForStringIndex(target, spoken.location + spoken.length, nil)
            let margin = CGFloat(style.fontSize) * 0.08
            let rect = CGRect(
                x: left(spoken.line) + from - margin,
                y: baseline(spoken.line) - descent - margin * 0.35,
                width: to - from + margin * 2,
                height: lineHeight + margin * 0.7
            )
            context.setFillColor(chip.cgColor)
            let chipRadius = min(CGFloat(style.cornerRadius), rect.height / 2)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: chipRadius, cornerHeight: chipRadius, transform: nil))
            context.fillPath()
        }

        context.setShouldSmoothFonts(false)
        let outline = CGFloat(style.fontSize * appearance.outlineWidth)
        if outline > 0 {
            // The outline first, so that the letters are not eaten into.
            context.setLineJoin(.round)
            context.setLineWidth(outline)
            context.setStrokeColor(CaptionColour.black.cgColor)
            context.setTextDrawingMode(.stroke)
            for (index, line) in lines.enumerated() {
                context.textPosition = CGPoint(x: left(index), y: baseline(index))
                CTLineDraw(line, context)
            }
            context.setTextDrawingMode(.fill)
        }
        for (index, line) in lines.enumerated() {
            context.textPosition = CGPoint(x: left(index), y: baseline(index))
            CTLineDraw(line, context)
        }

        return context.makeImage()
    }
}
