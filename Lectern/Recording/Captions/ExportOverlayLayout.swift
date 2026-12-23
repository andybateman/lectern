//
//  ExportOverlayLayout.swift
//  Lectern
//
//  Where captions and the name caption go in an exported frame, for a wide,
//  square or tall one. Both read their margins from here, so that one never
//  lands on the other. Positions are in pixels from the bottom left, as Core
//  Image has them.
//

import CoreGraphics
import Foundation

nonisolated struct ExportOverlayLayout: Equatable, Sendable {
    enum Shape: Equatable, Sendable {
        case landscape, square, vertical
    }

    let shape: Shape
    let frameSize: CGSize
    /// Where in the frame the captions sit, and how large their text is.
    let captionPlacement: CaptionPlacement
    let captionSize: CaptionSize
    /// Where the bottom of the caption zone sits. For lower captions this is
    /// the bottom of the caption box, as it has always been.
    let captionBottomMargin: Double
    /// How much of the frame's width a line of caption may use, box included.
    let captionMaxLineFraction: Double
    /// The full-width band that the tallest caption can reach, at the chosen
    /// place and size.
    let captionZone: CGRect
    /// The bottom left corner of the name caption's panel.
    let lowerThirdOrigin: CGPoint
    let lowerThirdMaxWidth: Double
    let nameFontSize: Double
    let roleFontSize: Double

    /// Above this ratio a frame counts as wide or tall rather than square.
    static let shapeRatio = 1.2

    /// The caption's font size, which every shape shares.
    static func captionFontSize(for frameSize: CGSize, size: CaptionSize = .medium) -> Double {
        max(12, (min(frameSize.width, frameSize.height) * 0.044 * size.scale).rounded())
    }

    static func shape(of frameSize: CGSize) -> Shape {
        let width = Double(max(frameSize.width, 1))
        let height = Double(max(frameSize.height, 1))
        if width / height > shapeRatio { return .landscape }
        if height / width > shapeRatio { return .vertical }
        return .square
    }

    /// - Parameters:
    ///   - captionsEnabled: With captions the name caption keeps clear of
    ///     their zone; without, it sits low.
    ///   - captionPlacement: Which part of the frame the captions sit in. Not
    ///     looked at without captions.
    ///   - captionSize: How large the caption text is.
    init(
        frameSize: CGSize,
        captionsEnabled: Bool,
        captionPlacement: CaptionPlacement = .lower,
        captionSize: CaptionSize = .medium
    ) {
        self.frameSize = frameSize
        self.captionPlacement = captionPlacement
        self.captionSize = captionSize
        let width = Double(frameSize.width)
        let height = Double(frameSize.height)
        let short = min(width, height)
        let shape = Self.shape(of: frameSize)
        self.shape = shape

        let bottomMargin: Double
        let topMargin: Double
        let lineFraction: Double
        let leftMargin: Double
        let lowerBottomWithoutCaptions: Double
        let maxWidthFraction: Double
        switch shape {
        case .landscape:
            (bottomMargin, topMargin, lineFraction, leftMargin) = (0.05, 0.05, 0.86, 0.05)
            (lowerBottomWithoutCaptions, maxWidthFraction) = (0.08, 0.50)
            (nameFontSize, roleFontSize) = (0.048 * short, 0.026 * short)
        case .square:
            (bottomMargin, topMargin, lineFraction, leftMargin) = (0.06, 0.06, 0.86, 0.06)
            (lowerBottomWithoutCaptions, maxWidthFraction) = (0.08, 0.80)
            (nameFontSize, roleFontSize) = (0.050 * short, 0.028 * short)
        case .vertical:
            // The controls a phone draws sit over the bottom and the top.
            (bottomMargin, topMargin, lineFraction, leftMargin) = (0.14, 0.12, 0.84, 0.07)
            (lowerBottomWithoutCaptions, maxWidthFraction) = (0.16, 0.82)
            (nameFontSize, roleFontSize) = (0.054 * short, 0.030 * short)
        }

        captionMaxLineFraction = lineFraction
        let bandHeight = (3.4 * Self.captionFontSize(for: frameSize, size: captionSize)).rounded(.up)
        let zoneBottom: Double
        switch captionPlacement {
        case .lower: zoneBottom = (height * bottomMargin).rounded()
        case .middle: zoneBottom = ((height - bandHeight) / 2).rounded()
        case .upper: zoneBottom = (height - (height * topMargin).rounded()) - bandHeight
        }
        captionBottomMargin = zoneBottom
        let zone = CGRect(x: 0, y: zoneBottom, width: width, height: bandHeight)
        captionZone = zone

        let panelHeight = Self.panelMaxHeight(short: short, nameFontSize: nameFontSize, roleFontSize: roleFontSize)
        var bottom = lowerBottomWithoutCaptions * height
        if captionsEnabled {
            let gap = 0.02 * height
            if captionPlacement == .lower {
                bottom = zone.maxY + gap
            } else {
                // The usual low place unless the captions are in the way, then
                // above them, then below them.
                let candidates = [bottom, zone.maxY + gap, zone.minY - gap - panelHeight]
                let clear = candidates.first { candidate in
                    let low = candidate.rounded()
                    let high = low + panelHeight
                    return low >= 0 && high <= height
                        && (high + gap <= zone.minY || low >= zone.maxY + gap)
                }
                bottom = clear ?? bottom
            }
        }
        lowerThirdOrigin = CGPoint(x: (leftMargin * width).rounded(), y: bottom.rounded())
        lowerThirdMaxWidth = (maxWidthFraction * width).rounded()
    }

    /// How far in from each edge a logo or image stays, for this shape: the
    /// margins the captions and the name caption already keep, which on a tall
    /// frame leave room for the controls a phone draws over it.
    var safeInsets: SafeInsets {
        switch shape {
        case .landscape: return SafeInsets(horizontal: 0.05, top: 0.05, bottom: 0.05)
        case .square: return SafeInsets(horizontal: 0.06, top: 0.06, bottom: 0.06)
        case .vertical: return SafeInsets(horizontal: 0.07, top: 0.12, bottom: 0.14)
        }
    }

    /// Fractions of the frame's width (sides) and height (top and bottom).
    struct SafeInsets: Equatable, Sendable {
        let horizontal: Double
        let top: Double
        let bottom: Double
    }

    /// The part of the frame inside `safeInsets`, in pixels from the bottom left.
    var safeRect: CGRect {
        let width = Double(frameSize.width)
        let height = Double(frameSize.height)
        let insets = safeInsets
        let left = (insets.horizontal * width).rounded()
        let bottom = (insets.bottom * height).rounded()
        let top = (insets.top * height).rounded()
        return CGRect(x: left, y: bottom, width: width - 2 * left, height: height - bottom - top)
    }

    /// The tallest a name caption's panel gets: a name and a role of two
    /// lines, with its padding.
    private static func panelMaxHeight(short: Double, nameFontSize: Double, roleFontSize: Double) -> Double {
        (2 * LowerThirdMetrics.verticalPadding * short
            + LowerThirdMetrics.lineHeight * nameFontSize
            + LowerThirdMetrics.lineGap * short
            + 2 * LowerThirdMetrics.lineHeight * roleFontSize).rounded(.up)
    }

    /// The tallest the name caption's panel gets: a name and a role of two
    /// lines, with its padding.
    var lowerThirdMaxHeight: Double {
        Self.panelMaxHeight(
            short: Double(min(frameSize.width, frameSize.height)),
            nameFontSize: nameFontSize,
            roleFontSize: roleFontSize
        )
    }

    /// The box the name caption can fill, which stays clear of the captions
    /// and inside the frame.
    var lowerThirdMaxBox: CGRect {
        CGRect(
            x: lowerThirdOrigin.x,
            y: lowerThirdOrigin.y,
            width: lowerThirdMaxWidth,
            height: lowerThirdMaxHeight
        )
    }
}

/// The proportions of the name caption's panel, as fractions of the frame's
/// shorter side except for the line height, which is of the font size.
nonisolated enum LowerThirdMetrics {
    static let horizontalPadding = 0.022
    static let verticalPadding = 0.016
    static let lineGap = 0.006
    static let barWidth = 0.008
    static let cornerRadius = 0.010
    /// A line of text is this many times its font size tall, ascent and descent
    /// of the tallest font used with room to spare.
    static let lineHeight = 1.3
}
