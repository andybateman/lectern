import AppKit
import CoreImage
import Foundation

private let overlaySizes: [CGSize] = [
    CGSize(width: 1920, height: 1080), CGSize(width: 1280, height: 720),
    CGSize(width: 1080, height: 1080), CGSize(width: 720, height: 720),
    CGSize(width: 1080, height: 1920), CGSize(width: 720, height: 1280)
]

private func testConfiguration(
    name: String = "Test Name",
    role: String = "Test Role, Test Group",
    themeID: String = LowerThirdTheme.slate.id
) -> LowerThirdConfiguration {
    LowerThirdConfiguration(name: name, role: role, visibleSeconds: 5, startDelay: 0.5, themeID: themeID)
}

private func isInside(_ box: CGRect, _ frame: CGSize) -> Bool {
    CGRect(origin: .zero, size: frame).contains(box)
}

/// The name caption at its largest allowed size never touches the captions,
/// and both are inside the frame, in every shape.
func testOverlayLayoutKeepsClear() throws {
    for size in overlaySizes {
        let layout = ExportOverlayLayout(frameSize: size, captionsEnabled: true)
        try expect(isInside(layout.captionZone, size), "The caption band should be inside \(size)")
        try expect(isInside(layout.lowerThirdMaxBox, size), "The name caption should be inside \(size)")
        try expect(
            !layout.lowerThirdMaxBox.intersects(layout.captionZone),
            "The name caption should clear the captions in \(size)"
        )
        try expect(
            layout.lowerThirdMaxBox.minY >= layout.captionZone.maxY,
            "The name caption should sit above the captions in \(size)"
        )
    }
}

/// The band is honest: the box the caption renderer really draws for two lines
/// of the widest allowed width lies inside the band the layout reserves.
func testOverlayCaptionBandHoldsTheRealBox() throws {
    for size in overlaySizes {
        let layout = ExportOverlayLayout(frameSize: size, captionsEnabled: true)
        let style = CaptionStyle(videoSize: size)
        let renderer = CaptionTextRenderer(style: style)
        // Lines of the widest the builder lets a line be.
        var line = ""
        while renderer.width(of: line + "m") <= style.maxLineWidth { line += "m" }
        let cue = CaptionCue(start: 0, end: 1, lines: [line, line])
        guard let image = renderer.image(for: cue) else {
            throw TestFailure.failed("The caption box should draw for \(size)")
        }
        let scale = min(1, style.maxBoxWidth / Double(image.width))
        let box = CGRect(
            x: 0,
            y: style.bottomMargin,
            width: Double(image.width) * scale,
            height: Double(image.height) * scale
        )
        try expect(
            box.minY >= layout.captionZone.minY - 0.5 && box.maxY <= layout.captionZone.maxY + 0.5,
            "The caption box \(box) should be inside the band \(layout.captionZone) for \(size)"
        )
        try expect(
            Double(image.width) <= size.width * layout.captionMaxLineFraction + 2 * style.horizontalPadding
                || scale < 1,
            "The caption box should not be wider than the line fraction for \(size)"
        )
    }
}

func testOverlayLayoutWithoutCaptions() throws {
    for size in overlaySizes {
        let with = ExportOverlayLayout(frameSize: size, captionsEnabled: true)
        let without = ExportOverlayLayout(frameSize: size, captionsEnabled: false)
        try expect(isInside(without.lowerThirdMaxBox, size), "The name caption should be inside \(size) without captions")
        try expect(
            without.lowerThirdOrigin.y < with.lowerThirdOrigin.y,
            "The name caption should sit lower without captions in \(size)"
        )
    }
}

/// A wide frame keeps the margins captions had before there were other shapes.
func testOverlayLandscapeCaptionNumbersUnchanged() throws {
    for size in [CGSize(width: 1920, height: 1080), CGSize(width: 1280, height: 720), CGSize(width: 3840, height: 2160)] {
        let style = CaptionStyle(videoSize: size)
        try expect(style.bottomMargin == (Double(size.height) * 0.05).rounded(), "Landscape bottom margin is 5% of the height")
        let expected = max(
            style.fontSize * 4,
            min(Double(size.width) * 0.86 - 2 * style.horizontalPadding, style.fontSize * 21)
        )
        try expect(style.maxLineWidth == expected, "Landscape line width is as it was for \(size)")
    }
    let vertical = CaptionStyle(videoSize: CGSize(width: 1080, height: 1920))
    try expect(vertical.bottomMargin == (1920 * 0.14).rounded(), "A tall frame lifts the captions")
    try expect(ExportOverlayLayout.shape(of: CGSize(width: 1080, height: 1080)) == .square, "1:1 is square")
    try expect(ExportOverlayLayout.shape(of: CGSize(width: 1100, height: 1000)) == .square, "Nearly square is square")
    try expect(ExportOverlayLayout.shape(of: CGSize(width: 1920, height: 1080)) == .landscape, "16:9 is landscape")
    try expect(ExportOverlayLayout.shape(of: CGSize(width: 1080, height: 1920)) == .vertical, "9:16 is vertical")
}

func testLowerThirdTiming() throws {
    let configuration = testConfiguration()
    let duration = 30.0
    func state(_ seconds: Double, duration: Double = duration) -> (opacity: Double, slide: Double) {
        LowerThirdTiming.state(at: seconds, for: configuration, exportDuration: duration)
    }
    try expect(state(0.2).opacity == 0, "Hidden before the delay")
    try expect(state(0.5).opacity == 0, "Hidden at the first instant")
    try expect(state(0.5 + 0.35).opacity == 1, "Fully on after the fade in")
    try expect(state(3).opacity == 1 && state(3).slide == 1, "Held at rest")
    try expect(state(5.6).opacity == 0, "Gone after the window")
    let fadingOut = state(5.5 - 0.175).opacity
    try expect(abs(fadingOut - 0.5) < 0.01, "Half way through the fade out is half opaque: \(fadingOut)")
    let arriving = state(0.5 + 0.175)
    try expect(arriving.opacity > 0.5 && arriving.opacity < 1 && arriving.slide < 1, "Slowing as it arrives")
    for tenth in 0..<400 {
        let value = state(Double(tenth) / 10)
        try expect((0...1).contains(value.opacity) && (0...1).contains(value.slide), "State stays within 0 to 1")
    }

    try expect(LowerThirdTiming.window(for: configuration, exportDuration: 1.9) == nil, "Skipped under 2 s")
    let shortened = LowerThirdTiming.window(for: configuration, exportDuration: 4)
    try expect(shortened == 0.5...4, "Shortened to fit a short export: \(String(describing: shortened))")
    let tiny = LowerThirdTiming.window(for: configuration, exportDuration: 2.0)
    try expect(tiny == 0.5...2, "An export of 2 s still has one")
    try expect(state(1, duration: 1.5).opacity == 0, "Nothing in a skipped export")
}

func testLowerThirdTextLayout() throws {
    // A fake measure: ten units for every character.
    func width(_ text: String) -> Double { Double(text.count) * 10 }
    let role = "Lead Sample Officer - Gadgets, Example Group"

    let fits = LowerThirdTextLayout.fit(name: "Ann", role: "Short role", maxWidth: 500, nameWidth: width, roleWidth: width)
    try expect(fits.roleLines == ["Short role"] && fits.roleScale == 1 && fits.nameScale == 1, "Fits on one line")

    let wraps = LowerThirdTextLayout.fit(name: "Ann", role: role, maxWidth: 320, nameWidth: width, roleWidth: width)
    try expect(
        wraps.roleLines == ["Lead Sample Officer - Gadgets,", "Example Group"] && wraps.roleScale == 1,
        "Breaks after the last comma: \(wraps.roleLines)"
    )

    let shrinks = LowerThirdTextLayout.fit(name: "Ann", role: role, maxWidth: 250, nameWidth: width, roleWidth: width)
    try expect(shrinks.roleLines.count == 2 && shrinks.roleScale == 0.75, "Shrinks to 75%: \(shrinks.roleScale)")

    let cut = LowerThirdTextLayout.fit(name: "Ann", role: role, maxWidth: 200, nameWidth: width, roleWidth: width)
    try expect(
        cut.roleScale == 0.75 && cut.roleLines.contains { $0.hasSuffix("\u{2026}") },
        "Cut short with an ellipsis: \(cut.roleLines)"
    )
    for line in cut.roleLines {
        try expect(width(line) * cut.roleScale <= 200 + 0.001, "Every cut line fits: \(line)")
    }

    let noComma = LowerThirdTextLayout.fit(name: "Ann", role: "One long role with no commas", maxWidth: 200, nameWidth: width, roleWidth: width)
    try expect(noComma.roleLines.count == 1 && noComma.roleScale == 0.75, "One line, smaller: \(noComma.roleLines)")

    let longName = LowerThirdTextLayout.fit(name: "A Very Long Name Indeed Yes", role: "", maxWidth: 200, nameWidth: width, roleWidth: width)
    try expect(longName.nameScale == 0.75 && longName.name.hasSuffix("\u{2026}"), "A long name is cut short: \(longName.name)")
    try expect(longName.roleLines.isEmpty, "No role, no lines")
}

private struct Pixel {
    var r: Double
    var g: Double
    var b: Double
    var a: Double
}

private func pixel(_ image: CGImage, x: Int, y: Int) throws -> Pixel {
    guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
        throw TestFailure.failed("The picture has no pixels")
    }
    // The renderer draws 32-bit little endian with premultiplied alpha first: B G R A.
    let offset = y * image.bytesPerRow + x * 4
    let alpha = Double(bytes[offset + 3]) / 255
    guard alpha > 0 else { return Pixel(r: 0, g: 0, b: 0, a: 0) }
    return Pixel(
        r: Double(bytes[offset + 2]) / alpha,
        g: Double(bytes[offset + 1]) / alpha,
        b: Double(bytes[offset]) / alpha,
        a: alpha
    )
}

func testLowerThirdRenderer() throws {
    let configuration = testConfiguration(name: "Alex Example", role: "Lead Sample Officer - Gadgets, Example Group")
    let panelColour = LowerThirdTheme.slate.panel
    let barColour = try XCTUnwrap(LowerThirdTheme.slate.accent)
    for size in overlaySizes {
        for captionsEnabled in [true, false] {
            let layout = ExportOverlayLayout(frameSize: size, captionsEnabled: captionsEnabled)
            guard let image = LowerThirdRenderer.image(for: configuration, layout: layout) else {
                throw TestFailure.failed("The panel should draw for \(size)")
            }
            try expect(Double(image.width) <= layout.lowerThirdMaxWidth, "The panel is no wider than allowed in \(size)")
            try expect(Double(image.height) <= layout.lowerThirdMaxHeight, "The panel is no taller than allowed in \(size)")
            try expect(
                !CGRect(x: layout.lowerThirdOrigin.x, y: layout.lowerThirdOrigin.y, width: Double(image.width), height: Double(image.height))
                    .intersects(captionsEnabled ? layout.captionZone : .null),
                "The panel clears the captions in \(size)"
            )

            // Core Graphics rows run from the top. The bar is the left edge,
            // and the panel's colour is found a little way in from the right.
            let middle = image.height / 2
            let bar = try pixel(image, x: 1, y: middle)
            try expect(
                abs(bar.r - barColour.red * 255) <= 3 && abs(bar.g - barColour.green * 255) <= 3 && abs(bar.b - barColour.blue * 255) <= 3,
                "The bar has its colour in \(size): \(bar)"
            )
            let body = try pixel(image, x: image.width - 4, y: middle)
            try expect(
                abs(body.r - panelColour.red * 255) <= 3 && abs(body.g - panelColour.green * 255) <= 3 && abs(body.b - panelColour.blue * 255) <= 3,
                "The panel has its colour in \(size): \(body)"
            )
            try expect(abs(body.a - 0.92) < 0.02, "The panel is 92% opaque in \(size): \(body.a)")

            if let directory = ProcessInfo.processInfo.environment["LOWER_THIRD_PREVIEW_DIR"] {
                let name = "lowerthird-\(Int(size.width))x\(Int(size.height))-\(captionsEnabled ? "captions" : "bare").png"
                let rep = NSBitmapImageRep(cgImage: image)
                try rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
            }
        }
    }
    try expect(
        LowerThirdRenderer.image(for: testConfiguration(name: "  "), layout: ExportOverlayLayout(frameSize: overlaySizes[0], captionsEnabled: true)) == nil,
        "An empty name draws nothing"
    )
    let standard = LowerThirdRenderer.image(
        for: testConfiguration(themeID: "standard"),
        layout: ExportOverlayLayout(frameSize: overlaySizes[0], captionsEnabled: true)
    )
    try expect(standard != nil, "The standard theme draws")
    try expect(
        LowerThirdTheme.theme(id: "no such theme") == .standard,
        "An unknown theme is the standard one"
    )
}

private func XCTUnwrap<T>(_ value: T?) throws -> T {
    guard let value else { throw TestFailure.failed("A value was missing") }
    return value
}

/// A colour from an sRGB picture, put over a Rec. 709 frame and rendered into the
/// export's colour space, comes out as the converted colour.
func testLowerThirdColourThroughThePipeline() throws {
    let width = 64
    guard let context = CGContext(
        data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: 0,
        space: LowerThirdRenderer.colorSpace,
        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    ) else { throw TestFailure.failed("No context") }
    let colour = LowerThirdColour(hex: 0x1F4E79)
    context.setFillColor(colour.cgColor(in: LowerThirdRenderer.colorSpace))
    context.fill(CGRect(x: 0, y: 0, width: width, height: width))
    guard let picture = context.makeImage() else { throw TestFailure.failed("No picture") }

    let configuration = testConfiguration()
    let overlay = LowerThirdOverlay(
        image: picture, origin: .zero, configuration: configuration, frameWidth: Double(width), exportDuration: 30
    )
    let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: width, height: width))
    let composed = overlay.composited(over: grey, at: 3)

    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, width, kCVPixelFormatType_32BGRA, nil, &buffer)
    guard let buffer else { throw TestFailure.failed("No buffer") }
    CIContext().render(
        composed, to: buffer, bounds: CGRect(x: 0, y: 0, width: width, height: width),
        colorSpace: RecordingVideoColor.renderColorSpace
    )
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
    let (blue, green, red) = (Double(bytes[0]), Double(bytes[1]), Double(bytes[2]))

    guard let expected = colour.cgColor(in: LowerThirdRenderer.colorSpace)
        .converted(to: RecordingVideoColor.renderColorSpace, intent: .defaultIntent, options: nil),
        let parts = expected.components, parts.count >= 3
    else { throw TestFailure.failed("No conversion") }
    try expect(
        abs(red - parts[0] * 255) <= 3 && abs(green - parts[1] * 255) <= 3 && abs(blue - parts[2] * 255) <= 3,
        "The colour comes out as \(parts.prefix(3).map { $0 * 255 }) but was \(red), \(green), \(blue)"
    )

    // Not showing, the frame is untouched; fading, it is part way.
    let before = overlay.composited(over: grey, at: 0.1)
    try expect(before.extent == grey.extent, "Before the delay the frame is unchanged")
}
