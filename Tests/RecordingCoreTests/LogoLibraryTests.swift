import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-logo-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A picture drawn in code: a red square on a transparent ground, so that its
/// alpha can be checked.
func drawnPNG(at url: URL, width: Int, height: Int, square: CGRect? = nil) throws {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else { throw TestFailure.failed("No context") }
    context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    context.fill(square ?? CGRect(x: 0, y: 0, width: width / 2, height: height))
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw TestFailure.failed("No image") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw TestFailure.failed("Not written") }
}

struct ImagePixel: Equatable {
    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8
}

func imagePixel(of image: CGImage, x: Int, y: Int) -> ImagePixel? {
    var bytes = [UInt8](repeating: 0, count: 4)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else { return nil }
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return ImagePixel(r: bytes[0], g: bytes[1], b: bytes[2], a: bytes[3])
}

/// Add, rename, change, delete: each is saved and read back.
func testLogoLibraryManagesPresets() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = LogoLibrary(directory: folder.appendingPathComponent("Logos"))
    try expect(library.presets.isEmpty, "A new library is empty")

    let source = folder.appendingPathComponent("mark.png")
    try drawnPNG(at: source, width: 200, height: 100)
    let added = try library.add(name: "Mark", from: source)
    try expect(library.presets.count == 1 && library.presets[0].name == "Mark", "The logo was added")
    try expect(library.imageURL(for: added) != nil, "Its picture is stored")
    try expect(added.placement == LogoPlacementSettings(), "A new logo has the starting placement")

    try library.rename(id: added.id, to: "Light mark")
    try expect(library.preset(id: added.id)?.name == "Light mark", "Renamed")

    var changed = try XCTUnwrap(library.preset(id: added.id), "found")
    changed.placement = LogoPlacementSettings(corner: .bottomLeft, width: 0.2, margin: 0.03, opacity: 0.5)
    changed.file = "ignored.png"
    try library.update(changed)
    let stored = try XCTUnwrap(library.preset(id: added.id), "found again")
    try expect(stored.corner == .bottomLeft && stored.width == 0.2 && stored.opacity == 0.5, "Placement was saved")
    try expect(stored.file == added.file, "The picture file cannot be pointed elsewhere")

    try library.delete(id: added.id)
    try expect(library.presets.isEmpty, "Deleted from the list")
    try expect(library.imageURL(for: added) == nil, "Its picture went with it")
    do {
        try library.delete(id: "nothing")
        throw TestFailure.failed("Deleting an unknown logo should fail")
    } catch LogoLibraryError.unknownPreset {}
}

/// A list that cannot be read is kept under another name and a new one started.
func testLogoLibraryKeepsACorruptList() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = LogoLibrary(directory: folder)
    try Data("not json".utf8).write(to: folder.appendingPathComponent(LogoLibrary.fileName))

    let loaded = library.load()
    try expect(loaded.presets.isEmpty, "Nothing is read from a corrupt list")
    let aside = try XCTUnwrap(loaded.setAsideFile, "The list is set aside")
    try expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(aside).path), "It is kept")
    try expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(LogoLibrary.fileName).path), "A new one starts")

    // A list from a newer build is not read either, and is kept.
    let newer = #"{"version": 9, "presets": []}"#
    try Data(newer.utf8).write(to: folder.appendingPathComponent(LogoLibrary.fileName))
    try expect(library.load().setAsideFile != nil, "A newer list is set aside, not overwritten")
}

/// A choice resolves to a picture, or says what is missing.
func testLogoLibraryResolvesAChoice() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = LogoLibrary(directory: folder.appendingPathComponent("Logos"))
    let source = folder.appendingPathComponent("mark.png")
    try drawnPNG(at: source, width: 120, height: 60)
    let preset = try library.add(name: "Mark", from: source)

    guard case .ready(let logo) = library.resolve(LogoChoice(presetID: preset.id, name: "Mark")) else {
        throw TestFailure.failed("A stored logo resolves")
    }
    try expect(logo.image.width == 120 && abs(logo.aspect - 2) < 0.001, "The picture is as stored")

    let imageFile = try XCTUnwrap(library.imageURL(for: preset), "image")
    try FileManager.default.removeItem(at: imageFile)
    guard case .missing(let note) = library.resolve(LogoChoice(presetID: preset.id, name: "Mark")) else {
        throw TestFailure.failed("A logo with no picture is missing")
    }
    try expect(note.contains("Mark"), "The note names the logo: \(note)")

    guard case .missing(let gone) = library.resolve(LogoChoice(presetID: "deleted", name: "Old mark")) else {
        throw TestFailure.failed("A deleted logo is missing")
    }
    try expect(gone.contains("Old mark"), "The note names the deleted logo: \(gone)")
}

/// A PNG with transparency keeps its alpha; an oversized one is made smaller;
/// a small one is not made larger.
func testOverlayImageLoaderKeepsAlphaAndLimitsSize() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let small = folder.appendingPathComponent("small.png")
    try drawnPNG(at: small, width: 40, height: 20)
    let converted = try OverlayImageLoader.convertedToPNG(from: small)
    try expect(converted.size == CGSize(width: 40, height: 20), "A small picture stays small: \(converted.size)")
    let stored = folder.appendingPathComponent("stored.png")
    try converted.png.write(to: stored)
    let image = try XCTUnwrap(OverlayImageLoader.cgImage(fromPNGAt: stored), "decoded")
    let solid = try XCTUnwrap(imagePixel(of: image, x: 5, y: 5), "solid pixel")
    let clear = try XCTUnwrap(imagePixel(of: image, x: 35, y: 5), "clear pixel")
    try expect(solid.a == 255 && solid.r == 255, "The drawn part is solid red: \(solid)")
    try expect(clear.a == 0, "The rest is transparent: \(clear)")

    let wide = folder.appendingPathComponent("wide.png")
    try drawnPNG(at: wide, width: 6000, height: 30)
    let made = try OverlayImageLoader.convertedToPNG(from: wide)
    try expect(Int(max(made.size.width, made.size.height)) == OverlayImageLoader.maximumPixels, "Oversized is downscaled: \(made.size)")
    try expect(abs(made.size.width / made.size.height - 200) < 8, "The shape is kept: \(made.size)")

    do {
        _ = try OverlayImageLoader.convertedToPNG(from: folder.appendingPathComponent("missing.png"))
        throw TestFailure.failed("A missing file should fail")
    } catch OverlayImageError.unreadable {}
}

/// A PDF drawn in code becomes a PNG of its first page; an SVG becomes one or
/// is reported as unsupported without failing the run.
func testOverlayImageLoaderTurnsVectorsIntoPNG() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let pdf = folder.appendingPathComponent("mark.pdf")
    var box = CGRect(x: 0, y: 0, width: 200, height: 100)
    guard let context = CGContext(pdf as CFURL, mediaBox: &box, nil) else { throw TestFailure.failed("No PDF context") }
    context.beginPDFPage(nil)
    context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
    context.endPDFPage()
    context.closePDF()
    let fromPDF = try OverlayImageLoader.convertedToPNG(from: pdf)
    try expect(
        Int(fromPDF.size.width) == OverlayImageLoader.maximumVectorPixels
            && Int(fromPDF.size.height) == OverlayImageLoader.maximumVectorPixels / 2,
        "The PDF is drawn at the vector size: \(fromPDF.size)"
    )
    let pdfPNG = folder.appendingPathComponent("pdf.png")
    try fromPDF.png.write(to: pdfPNG)
    let page = try XCTUnwrap(OverlayImageLoader.cgImage(fromPNGAt: pdfPNG), "decoded")
    let left = try XCTUnwrap(imagePixel(of: page, x: 10, y: 10), "left")
    let right = try XCTUnwrap(imagePixel(of: page, x: page.width - 10, y: 10), "right")
    try expect(left.b == 255 && left.a == 255, "The filled half is blue: \(left)")
    try expect(right.a == 0, "The rest is transparent: \(right)")

    let svg = folder.appendingPathComponent("mark.svg")
    let text = #"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="50"><rect width="50" height="50" fill="red"/></svg>"#
    try Data(text.utf8).write(to: svg)
    do {
        let fromSVG = try OverlayImageLoader.convertedToPNG(from: svg)
        try expect(fromSVG.size.width > 0, "The SVG was drawn")
    } catch OverlayImageError.unsupportedVector {
        print("note: this system could not draw the test SVG, which is reported as unsupported")
    }
}

func XCTUnwrap<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else { throw TestFailure.failed("Expected a value: \(message)") }
    return value
}
