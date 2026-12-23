import CoreGraphics
import Foundation

private let placementSizes: [CGSize] = [
    CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 2160),
    CGSize(width: 1080, height: 1080), CGSize(width: 1080, height: 1920),
    CGSize(width: 720, height: 1280)
]

/// The logo, in every corner of every shape with every caption setting and the
/// name caption on and off: inside the safe area, never over the captions or
/// the name caption's box.
func testLogoPlacementKeepsClear() throws {
    for size in placementSizes {
        for corner in LogoCorner.allCases {
            for captions in [false, true] {
                for placement in CaptionPlacement.allCases {
                    for nameCaption in [false, true] {
                        let layout = ExportOverlayLayout(
                            frameSize: size,
                            captionsEnabled: captions,
                            captionPlacement: placement
                        )
                        let settings = LogoPlacementSettings(corner: corner)
                        let result = ExportOverlayPlacement.logo(
                            aspect: 2,
                            settings: settings,
                            layout: layout,
                            captionsEnabled: captions,
                            nameCaptionEnabled: nameCaption
                        )
                        let context = "\(corner) \(size) captions \(captions) \(placement) name \(nameCaption)"
                        try expect(layout.safeRect.contains(result.rect), "The logo should be inside the safe area: \(context)")
                        try expect(!result.isCrowded, "The logo should have room: \(context)")
                        if captions {
                            try expect(!result.rect.intersects(layout.captionZone), "The logo should clear the captions: \(context)")
                        }
                        if nameCaption {
                            try expect(
                                !result.rect.intersects(layout.lowerThirdMaxBox),
                                "The logo should clear the name caption: \(context)"
                            )
                        }
                        let again = ExportOverlayPlacement.logo(
                            aspect: 2,
                            settings: settings,
                            layout: layout,
                            captionsEnabled: captions,
                            nameCaptionEnabled: nameCaption
                        )
                        try expect(again == result, "The placement should be the same each time: \(context)")
                    }
                }
            }
        }
    }
}

/// The starting values: top right, 12% of the short side, 2% margin.
func testLogoPlacementDefaults() throws {
    let settings = LogoPlacementSettings()
    try expect(settings.corner == .topRight, "The logo starts top right")
    try expect(settings.width == 0.12 && settings.margin == 0.02 && settings.opacity == 1, "The starting size, margin and opacity")

    let layout = ExportOverlayLayout(frameSize: CGSize(width: 1920, height: 1080), captionsEnabled: false)
    let result = ExportOverlayPlacement.logo(
        aspect: 1,
        settings: settings,
        layout: layout,
        captionsEnabled: false,
        nameCaptionEnabled: false
    )
    // 12% of 1080 is 130, in the top right of the safe area less 2%.
    try expect(abs(result.rect.width - 130) <= 1, "The logo is 12% of the short side wide: \(result.rect)")
    let safe = layout.safeRect
    try expect(abs(result.rect.maxX - (safe.maxX - 0.02 * 1080)) <= 1, "The margin is kept at the right: \(result.rect)")
    try expect(abs(result.rect.maxY - (safe.maxY - 0.02 * 1080)) <= 1, "The margin is kept at the top: \(result.rect)")
    try expect(!result.wasShrunk, "Nothing needed shrinking")
}

/// The same logo at 1080p and 4K sits in the same place, scaled.
func testLogoPlacementScalesWithTheFrame() throws {
    let small = ExportOverlayLayout(frameSize: CGSize(width: 1920, height: 1080), captionsEnabled: true)
    let large = ExportOverlayLayout(frameSize: CGSize(width: 3840, height: 2160), captionsEnabled: true)
    for corner in LogoCorner.allCases {
        let settings = LogoPlacementSettings(corner: corner)
        let one = ExportOverlayPlacement.logo(
            aspect: 1.5, settings: settings, layout: small, captionsEnabled: true, nameCaptionEnabled: true
        )
        let two = ExportOverlayPlacement.logo(
            aspect: 1.5, settings: settings, layout: large, captionsEnabled: true, nameCaptionEnabled: true
        )
        try expect(abs(one.rect.minX * 2 - two.rect.minX) <= 12, "The logo scales across: \(corner)")
        try expect(abs(one.rect.minY * 2 - two.rect.minY) <= 12, "The logo scales up: \(corner)")
        try expect(abs(one.rect.width * 2 - two.rect.width) <= 3, "The logo scales in size: \(corner)")
    }
}

/// A bottom logo with lower captions moves up over them; a tiny frame shrinks
/// the logo and keeps it inside the frame.
func testLogoPlacementMovesAndShrinks() throws {
    let layout = ExportOverlayLayout(frameSize: CGSize(width: 1920, height: 1080), captionsEnabled: true)
    var settings = LogoPlacementSettings(corner: .bottomLeft)
    let moved = ExportOverlayPlacement.logo(
        aspect: 1, settings: settings, layout: layout, captionsEnabled: true, nameCaptionEnabled: true
    )
    try expect(moved.rect.minY >= layout.captionZone.maxY, "A bottom logo moves above the captions: \(moved.rect)")

    // Margin and width are held to their limits.
    settings = LogoPlacementSettings(corner: .topRight, width: 5, margin: -1, opacity: 4)
    try expect(settings.clamped.width == 0.40 && settings.clamped.margin == 0 && settings.clamped.opacity == 1, "Values are clamped")

    // A frame so small that middle captions leave little room above them: the
    // logo gets smaller and stays inside.
    let tiny = ExportOverlayLayout(
        frameSize: CGSize(width: 320, height: 180), captionsEnabled: true, captionPlacement: .middle
    )
    let squeezed = ExportOverlayPlacement.logo(
        aspect: 1,
        settings: LogoPlacementSettings(corner: .topRight, width: 0.4),
        layout: tiny,
        captionsEnabled: true,
        nameCaptionEnabled: true
    )
    try expect(tiny.safeRect.contains(squeezed.rect), "A squeezed logo stays inside the safe area: \(squeezed.rect)")
    try expect(squeezed.wasShrunk, "A squeezed logo is made smaller")
}

/// An image at each anchor stays inside the safe area, an offset moves it, and
/// it is held at the edge.
func testImagePlacement() throws {
    for size in placementSizes {
        let layout = ExportOverlayLayout(frameSize: size, captionsEnabled: false)
        for anchor in OverlayAnchor.allCases {
            let result = ExportOverlayPlacement.image(
                aspect: 1.5, anchor: anchor, offsetX: 0, offsetY: 0, width: 0.3, layout: layout
            )
            try expect(layout.safeRect.contains(result.rect), "The image is inside the safe area: \(anchor) \(size)")
            try expect(abs(result.rect.width - 0.3 * Double(min(size.width, size.height))) <= 1, "The image has its width")
        }
        let centre = ExportOverlayPlacement.image(
            aspect: 1, anchor: .center, offsetX: 0, offsetY: 0, width: 0.2, layout: layout
        ).rect
        try expect(abs(centre.midX - layout.safeRect.midX) <= 1 && abs(centre.midY - layout.safeRect.midY) <= 1, "Centre is the middle")

        let moved = ExportOverlayPlacement.image(
            aspect: 1, anchor: .center, offsetX: 0.1, offsetY: 0.1, width: 0.2, layout: layout
        ).rect
        try expect(moved.minX > centre.minX && moved.minY < centre.minY, "Right and down are positive")

        let pushed = ExportOverlayPlacement.image(
            aspect: 1, anchor: .center, offsetX: 5, offsetY: -5, width: 0.2, layout: layout
        ).rect
        try expect(layout.safeRect.contains(pushed), "An offset is held inside the safe area")

        let huge = ExportOverlayPlacement.image(
            aspect: 1, anchor: .center, offsetX: 0, offsetY: 0, width: 5, layout: layout
        )
        try expect(layout.safeRect.contains(huge.rect) && huge.wasShrunk, "An image bigger than the safe area is fitted to it")
    }
}

func testImageClashWarning() throws {
    let layout = ExportOverlayLayout(frameSize: CGSize(width: 1920, height: 1080), captionsEnabled: true)
    try expect(
        ExportOverlayPlacement.clashes(layout.captionZone, layout: layout, captionsEnabled: true, nameCaptionEnabled: false),
        "An image on the captions is a clash"
    )
    try expect(
        !ExportOverlayPlacement.clashes(layout.captionZone, layout: layout, captionsEnabled: false, nameCaptionEnabled: false),
        "With captions off there is no clash"
    )
    try expect(
        ExportOverlayPlacement.clashes(layout.lowerThirdMaxBox, layout: layout, captionsEnabled: false, nameCaptionEnabled: true),
        "An image on the name caption is a clash"
    )
}
