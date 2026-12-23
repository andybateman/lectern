//
//  ExportOverlayPlacement.swift
//  Lectern
//
//  Where a logo or an image goes in an exported frame, worked out from the
//  frame's layout alone. The editor's preview and the render both ask here, so
//  what is drawn is what is exported. Rectangles are in pixels from the bottom
//  left, as Core Image has them.
//

import CoreGraphics
import Foundation

/// One of the nine places an image can be anchored to.
nonisolated enum OverlayAnchor: String, Codable, CaseIterable, Sendable {
    case topLeft, top, topRight
    case left, center, right
    case bottomLeft, bottom, bottomRight

    /// -1 for the left, 0 for the middle, 1 for the right.
    var horizontal: Int {
        switch self {
        case .topLeft, .left, .bottomLeft: return -1
        case .top, .center, .bottom: return 0
        case .topRight, .right, .bottomRight: return 1
        }
    }

    /// -1 for the top, 0 for the middle, 1 for the bottom.
    var vertical: Int {
        switch self {
        case .topLeft, .top, .topRight: return -1
        case .left, .center, .right: return 0
        case .bottomLeft, .bottom, .bottomRight: return 1
        }
    }
}

/// The four places a logo can sit.
nonisolated enum LogoCorner: String, Codable, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight

    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }

    var label: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }
}

/// How a logo is placed, as fractions of the frame's shorter side.
nonisolated struct LogoPlacementSettings: Equatable, Sendable {
    static let widthRange = 0.04...0.40
    static let marginRange = 0.0...0.10

    var corner = LogoCorner.topRight
    /// The size of the box the logo is fitted into.
    var width = 0.12
    /// Space kept inside the safe area, on top of it.
    var margin = 0.02
    var opacity = 1.0

    var clamped: LogoPlacementSettings {
        LogoPlacementSettings(
            corner: corner,
            width: min(max(width, Self.widthRange.lowerBound), Self.widthRange.upperBound),
            margin: min(max(margin, Self.marginRange.lowerBound), Self.marginRange.upperBound),
            opacity: min(max(opacity, 0), 1)
        )
    }
}

nonisolated struct OverlayPlacement: Equatable, Sendable {
    var rect: CGRect
    /// The logo was made smaller to fit between the captions and the edge.
    var wasShrunk = false
    /// Something is still in the way: no room was left.
    var isCrowded = false
}

nonisolated enum ExportOverlayPlacement {
    /// A logo is never made smaller than this, as a fraction of the short side.
    static let smallestLogo = 0.02
    /// Air kept between a logo and what it moves clear of.
    static let gap = 0.01

    /// A logo in its corner of the safe area. It moves clear of the captions
    /// when they are on, and of the box the name caption can fill when that is
    /// on, for the whole video so that it does not jump as the caption fades.
    ///
    /// - Parameters:
    ///   - aspect: The image's width over its height.
    ///   - layout: Made with the same caption setting as the export.
    static func logo(
        aspect: Double,
        settings: LogoPlacementSettings,
        layout: ExportOverlayLayout,
        captionsEnabled: Bool,
        nameCaptionEnabled: Bool
    ) -> OverlayPlacement {
        let settings = settings.clamped
        let aspect = aspect.isFinite && aspect > 0 ? aspect : 1
        let short = Double(min(layout.frameSize.width, layout.frameSize.height))
        let safe = layout.safeRect
        let area = safe.insetBy(dx: settings.margin * short, dy: settings.margin * short)
        guard area.width > 1, area.height > 1 else {
            return OverlayPlacement(rect: safe, wasShrunk: true, isCrowded: true)
        }

        // Fitted into a square of the chosen size, so a tall logo is no taller
        // than a wide one is wide.
        let box = min(settings.width * short, area.width, area.height)
        var size = fitted(aspect: aspect, box: box)

        var obstacles: [CGRect] = []
        if captionsEnabled { obstacles.append(layout.captionZone) }
        if nameCaptionEnabled { obstacles.append(layout.lowerThirdMaxBox) }
        let gap = Self.gap * short

        func rect(for size: CGSize) -> CGRect {
            CGRect(
                x: settings.corner.isLeft ? area.minX : area.maxX - size.width,
                y: settings.corner.isTop ? area.maxY - size.height : area.minY,
                width: size.width,
                height: size.height
            )
        }

        var wasShrunk = size.width < fitted(aspect: aspect, box: settings.width * short).width - 0.5
        var current = rect(for: size)
        // The most it can move in is the area itself.
        for _ in 0..<(obstacles.count + 1) {
            guard let hit = obstacles.first(where: { $0.intersects(current) }) else { break }
            if settings.corner.isTop {
                let room = hit.minY - gap - area.minY
                if room >= size.height {
                    current.origin.y = hit.minY - gap - size.height
                } else {
                    size = shrunk(size, toHeight: room, aspect: aspect, smallest: Self.smallestLogo * short)
                    wasShrunk = true
                    current = rect(for: size)
                    current.origin.y = max(area.minY, hit.minY - gap - size.height)
                }
            } else {
                let room = area.maxY - (hit.maxY + gap)
                if room >= size.height {
                    current.origin.y = hit.maxY + gap
                } else {
                    size = shrunk(size, toHeight: room, aspect: aspect, smallest: Self.smallestLogo * short)
                    wasShrunk = true
                    current = rect(for: size)
                    current.origin.y = min(area.maxY - size.height, hit.maxY + gap)
                }
            }
        }
        let crowded = obstacles.contains { $0.intersects(current) }
        return OverlayPlacement(rect: current.integral.intersection(safe), wasShrunk: wasShrunk, isCrowded: crowded)
    }

    /// An image at an anchor of the safe area, offset from it by fractions of
    /// the safe area (right and down are positive), and kept inside it.
    /// - Parameter width: A fraction of the frame's shorter side.
    static func image(
        aspect: Double,
        anchor: OverlayAnchor,
        offsetX: Double,
        offsetY: Double,
        width: Double,
        layout: ExportOverlayLayout
    ) -> OverlayPlacement {
        let aspect = aspect.isFinite && aspect > 0 ? aspect : 1
        let short = Double(min(layout.frameSize.width, layout.frameSize.height))
        let safe = layout.safeRect
        var imageWidth = min(max(width, 0.01), 1) * short
        var imageHeight = imageWidth / aspect
        var wasShrunk = false
        // An image larger than the safe area is made to fit it.
        let fit = min(1, safe.width / imageWidth, safe.height / imageHeight)
        if fit < 1 {
            imageWidth *= fit
            imageHeight *= fit
            wasShrunk = true
        }

        let slackX = safe.width - imageWidth
        let slackY = safe.height - imageHeight
        let startX = safe.minX + slackX * Double(anchor.horizontal + 1) / 2
        // Pixels run up from the bottom, anchors down from the top.
        let startY = safe.maxY - imageHeight - slackY * Double(anchor.vertical + 1) / 2
        var x = startX + offsetX * safe.width
        var y = startY - offsetY * safe.height
        x = min(max(x, safe.minX), safe.maxX - imageWidth)
        y = min(max(y, safe.minY), safe.maxY - imageHeight)
        return OverlayPlacement(rect: CGRect(x: x, y: y, width: imageWidth, height: imageHeight), wasShrunk: wasShrunk)
    }

    /// Whether an image sits over the caption zone or the name caption's box,
    /// for the editor to say so. It is never moved for that.
    static func clashes(_ rect: CGRect, layout: ExportOverlayLayout, captionsEnabled: Bool, nameCaptionEnabled: Bool) -> Bool {
        (captionsEnabled && rect.intersects(layout.captionZone))
            || (nameCaptionEnabled && rect.intersects(layout.lowerThirdMaxBox))
    }

    private static func fitted(aspect: Double, box: Double) -> CGSize {
        aspect >= 1
            ? CGSize(width: box, height: box / aspect)
            : CGSize(width: box * aspect, height: box)
    }

    private static func shrunk(_ size: CGSize, toHeight height: Double, aspect: Double, smallest: Double) -> CGSize {
        let target = max(height, smallest)
        guard target < size.height else { return size }
        return CGSize(width: target * aspect, height: target)
    }
}
