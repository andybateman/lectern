import CoreImage
import Foundation

private let compositeSize = CGSize(width: 640, height: 360)

private func redSquare(side: Int = 64) throws -> CGImage {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else { throw TestFailure.failed("No context") }
    context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    guard let image = context.makeImage() else { throw TestFailure.failed("No image") }
    return image
}

private func greyFrame() -> CIImage {
    CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
        .cropped(to: CGRect(origin: .zero, size: compositeSize))
}

/// One render as the export does it: into the render colour space.
private func rendered(_ image: CIImage) throws -> CGImage {
    let context = CIContext()
    guard let result = context.createCGImage(
        image,
        from: CGRect(origin: .zero, size: compositeSize),
        format: .RGBA8,
        colorSpace: RecordingVideoColor.renderColorSpace
    ) else { throw TestFailure.failed("Not rendered") }
    return result
}

private func logoOverlays(opacity: Double, notes: inout [String]) throws -> (RecordingFrameOverlays, CGRect) {
    var settings = RecordingExportSettings.default
    settings.logo = LogoChoice(presetID: "test", name: "Test")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-composite-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = LogoLibrary(directory: folder)
    let source = folder.appendingPathComponent("source.png")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try drawnPNG(at: source, width: 64, height: 64, square: CGRect(x: 0, y: 0, width: 64, height: 64))
    var preset = try library.add(name: "Test", from: source)
    preset.opacity = opacity
    try library.update(preset)
    settings.logo = LogoChoice(presetID: preset.id, name: preset.name)

    guard let overlays = RecordingFrameOverlays.make(
        settings: settings, frameSize: compositeSize, nameCaptionEnabled: false, library: library, notes: &notes
    ) else { throw TestFailure.failed("A chosen logo should give overlays") }
    let layout = ExportOverlayLayout(frameSize: compositeSize, captionsEnabled: false)
    let placement = ExportOverlayPlacement.logo(
        aspect: 1, settings: preset.placement, layout: layout, captionsEnabled: false, nameCaptionEnabled: false
    )
    return (overlays, placement.rect)
}

/// A logo at full and at half opacity over a grey frame: solid red where it is,
/// half way where it is faded, and every pixel outside it untouched.
func testLogoCompositeOpacityAndUntouchedPixels() throws {
    var notes: [String] = []
    let plain = try rendered(greyFrame())
    let (full, rect) = try logoOverlays(opacity: 1, notes: &notes)
    let (half, _) = try logoOverlays(opacity: 0.5, notes: &notes)
    try expect(notes.isEmpty, "No notes for a logo that is there: \(notes)")

    let withFull = try rendered(full.composited(over: greyFrame(), atOutput: 1))
    let withHalf = try rendered(half.composited(over: greyFrame(), atOutput: 1))
    let centreX = Int(rect.midX)
    let centreY = Int(compositeSize.height - rect.midY)

    let grey = try XCTUnwrap(imagePixel(of: plain, x: centreX, y: centreY), "grey")
    let solid = try XCTUnwrap(imagePixel(of: withFull, x: centreX, y: centreY), "solid")
    let faded = try XCTUnwrap(imagePixel(of: withHalf, x: centreX, y: centreY), "faded")
    try expect(solid.r > 240 && solid.g < 20 && solid.b < 20, "A logo at 100% is solid red: \(solid)")
    try expect(
        faded.r > 150 && faded.g > solid.g + 20 && faded.g < grey.g - 20,
        "A logo at 50% is half way: \(faded) over \(grey)"
    )

    // Outside the logo's rectangle nothing changes, by a hair or at all.
    for (x, y) in [(5, 5), (320, 180), (600, 340), (Int(rect.minX) - 6, centreY)] where x >= 0 {
        let before = try XCTUnwrap(imagePixel(of: plain, x: x, y: y), "before")
        let after = try XCTUnwrap(imagePixel(of: withFull, x: x, y: y), "after")
        try expect(before == after, "Pixels outside the logo are untouched at \(x),\(y): \(before) \(after)")
    }
}

/// With no logo chosen there is nothing to make, and a missing one is left off
/// with a note naming it.
func testFrameOverlaysAreNilWithoutAnything() throws {
    var notes: [String] = []
    let none = RecordingFrameOverlays.make(
        settings: .default, frameSize: compositeSize, nameCaptionEnabled: true, notes: &notes
    )
    try expect(none == nil && notes.isEmpty, "No logo, no overlays, no note")

    var settings = RecordingExportSettings.default
    settings.logo = LogoChoice(presetID: "gone", name: "Old mark")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-empty-\(UUID().uuidString)")
    let missing = RecordingFrameOverlays.make(
        settings: settings, frameSize: compositeSize, nameCaptionEnabled: false,
        library: LogoLibrary(directory: folder), notes: &notes
    )
    try expect(missing == nil, "A logo that is gone gives no overlays")
    try expect(notes.count == 1 && notes[0].contains("Old mark"), "The note names it: \(notes)")
    try expect(RecordingFrameOverlays.make(layers: []) == nil, "No layers, no overlays")
}

/// A timed layer shows only inside its runs, with the fades.
func testFrameOverlayLayerTiming() throws {
    let image = CIImage(color: CIColor.red).cropped(to: CGRect(x: 0, y: 0, width: 10, height: 10))
    let timing = OverlayLayerTiming(runs: [OverlayRun(output: 2...6, elapsedBefore: 0)], fadeIn: 1, fadeOut: 1)
    let layer = RecordingFrameOverlays.Layer(image: image, timing: timing)
    try expect(RecordingFrameOverlays.opacity(of: layer, atOutput: 1) == nil, "Not before it starts")
    try expect(RecordingFrameOverlays.opacity(of: layer, atOutput: 2.5) == 0.5, "Half way into the fade in")
    try expect(RecordingFrameOverlays.opacity(of: layer, atOutput: 4) == 1, "Full in the middle")
    try expect(RecordingFrameOverlays.opacity(of: layer, atOutput: 6.5) == nil, "Not after it ends")
    try expect(RecordingFrameOverlays.opacity(of: RecordingFrameOverlays.Layer(image: image, timing: nil), atOutput: 99) == 1, "A logo is always there")
}

/// A timed image over a grey frame: untouched before and after, fading in and
/// out, solid in the middle, and left off with a note when its file is gone.
func testTimedImagesCompositeWithTheirFades() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-timed-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("picture.png")
    try drawnPNG(at: file, width: 64, height: 64, square: CGRect(x: 0, y: 0, width: 64, height: 64))

    // 0...10 of the take is kept except 4...5, which is cut out: the picture
    // covers 2...8 of the take, so it plays for 5 seconds, from 2 to 7.
    let pieces = [
        OverlayTimePiece(sourceStart: 0, sourceEnd: 4, outputStart: 0),
        OverlayTimePiece(sourceStart: 5, sourceEnd: 10, outputStart: 4)
    ]
    var image = RecordingTimedImage(file: "picture.png", label: "Chart", span: RecordingTimeSpan(start: 2, end: 8), width: 0.4)
    image.fadeIn = 1
    image.fadeOut = 1
    var notes: [String] = []
    let overlays = try XCTUnwrap(RecordingFrameOverlays.make(
        settings: .default,
        frameSize: compositeSize,
        nameCaptionEnabled: false,
        timedImages: RecordingFrameOverlays.TimedImages(images: [image], pieces: pieces, url: { _ in file }),
        notes: &notes
    ), "an image gives overlays")
    try expect(notes.isEmpty, "Nothing to say: \(notes)")
    try expect(overlays.fadeWindows == [2...3, 6...7], "The fades are where the clock must fill: \(overlays.fadeWindows)")

    let layout = ExportOverlayLayout(frameSize: compositeSize, captionsEnabled: false)
    let place = ExportOverlayPlacement.image(aspect: 1, anchor: .center, offsetX: 0, offsetY: 0, width: 0.4, layout: layout).rect
    let x = Int(place.midX)
    let y = Int(compositeSize.height - place.midY)
    func greenAt(_ seconds: Double) throws -> Int {
        let frame = try rendered(overlays.composited(over: greyFrame(), atOutput: seconds))
        let pixel = try XCTUnwrap(imagePixel(of: frame, x: x, y: y), "pixel")
        return Int(pixel.g)
    }
    let grey = try greenAt(0)
    let before = try greenAt(1.9)
    let after = try greenAt(7.1)
    try expect(before == grey && after == grey, "Untouched before it and after it")
    let half = try greenAt(2.5)
    try expect(half < grey - 20 && half > 10, "Half way in the fade: \(half) from \(grey)")
    let middle = try greenAt(4.5)
    try expect(middle < 20, "Solid in the middle, across the cut")
    let outHalf = try greenAt(6.5)
    try expect(abs(outHalf - half) <= 3, "The fade out mirrors the fade in: \(outHalf) and \(half)")

    // The picture's file has gone.
    var gone: [String] = []
    let none = RecordingFrameOverlays.make(
        settings: .default,
        frameSize: compositeSize,
        nameCaptionEnabled: false,
        timedImages: RecordingFrameOverlays.TimedImages(images: [image], pieces: pieces, url: { _ in nil }),
        notes: &gone
    )
    try expect(none == nil && gone.count == 1 && gone[0].contains("Chart"), "A missing picture is left off with a note: \(gone)")

    // Its footage has been cut out: nothing shows, and nothing is said.
    var cut: [String] = []
    let hidden = RecordingFrameOverlays.make(
        settings: .default,
        frameSize: compositeSize,
        nameCaptionEnabled: false,
        timedImages: RecordingFrameOverlays.TimedImages(
            images: [image], pieces: [OverlayTimePiece(sourceStart: 20, sourceEnd: 30, outputStart: 0)], url: { _ in nil }
        ),
        notes: &cut
    )
    try expect(hidden == nil && cut.isEmpty, "A picture over cut footage is not an error")
}
