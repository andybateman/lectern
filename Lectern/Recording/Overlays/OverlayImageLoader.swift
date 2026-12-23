//
//  OverlayImageLoader.swift
//  Lectern
//
//  Brings a logo or an image in: any picture the system can read, an SVG or
//  the first page of a PDF, turned into a PNG of a sensible size in sRGB with
//  its transparency kept. Only the PNG is stored and rendered, so the export
//  never has to draw an SVG or a PDF. The original is never changed.
//

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

nonisolated enum OverlayImageError: Error, Equatable, LocalizedError, Sendable {
    case unreadable
    case tooLarge
    case unsupportedVector

    var errorDescription: String? {
        switch self {
        case .unreadable: return "That file could not be read as a picture."
        case .tooLarge: return "That file is larger than 64 MB."
        case .unsupportedVector: return "That vector file could not be drawn. Save it as a PNG and add that."
        }
    }
}

nonisolated enum OverlayImageLoader {
    /// The longest edge of a picture that is kept, in pixels.
    static let maximumPixels = 4096
    /// The longest edge an SVG or a PDF is drawn at.
    static let maximumVectorPixels = 2048
    static let maximumFileBytes = 64 * 1024 * 1024

    struct Converted {
        var png: Data
        var size: CGSize
    }

    /// The file as a PNG, ready to be stored.
    static func convertedToPNG(from url: URL) throws -> Converted {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let bytes = (attributes?[.size] as? NSNumber)?.intValue, bytes > maximumFileBytes {
            throw OverlayImageError.tooLarge
        }
        let image: CGImage
        switch url.pathExtension.lowercased() {
        case "svg":
            image = try drawnSVG(at: url)
        case "pdf":
            image = try drawnPDF(at: url)
        default:
            image = try readBitmap(at: url)
        }
        guard let png = pngData(of: image) else { throw OverlayImageError.unreadable }
        return Converted(png: png, size: CGSize(width: image.width, height: image.height))
    }

    /// A stored PNG as pixels the render can use: sRGB, premultiplied.
    static func cgImage(fromPNGAt url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return redrawn(image, width: image.width, height: image.height)
    }

    // MARK: - Reading

    /// A bitmap, downscaled while it is read when it is very large.
    private static func readBitmap(at url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw OverlayImageError.unreadable
        }
        // Never asked to be larger than the picture, so a small one is kept
        // as it is, and a very large one is made smaller as it is read.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? maximumPixels
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? maximumPixels
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maximumPixels, max(width, height, 1))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw OverlayImageError.unreadable
        }
        guard let drawn = redrawn(image, width: image.width, height: image.height) else {
            throw OverlayImageError.unreadable
        }
        return drawn
    }

    private static func drawnSVG(at url: URL) throws -> CGImage {
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else {
            throw OverlayImageError.unsupportedVector
        }
        let size = vectorPixelSize(for: image.size)
        guard let context = bitmapContext(width: Int(size.width), height: Int(size.height)) else {
            throw OverlayImageError.unsupportedVector
        }
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        image.draw(in: CGRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let result = context.makeImage() else { throw OverlayImageError.unsupportedVector }
        return result
    }

    private static func drawnPDF(at url: URL) throws -> CGImage {
        guard let page = PDFDocument(url: url)?.page(at: 0) else { throw OverlayImageError.unreadable }
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { throw OverlayImageError.unreadable }
        let size = vectorPixelSize(for: box.size)
        guard let context = bitmapContext(width: Int(size.width), height: Int(size.height)) else {
            throw OverlayImageError.unreadable
        }
        context.scaleBy(x: size.width / box.width, y: size.height / box.height)
        context.translateBy(x: -box.minX, y: -box.minY)
        page.draw(with: .cropBox, to: context)
        guard let result = context.makeImage() else { throw OverlayImageError.unreadable }
        return result
    }

    /// Scaled so that the longer edge is at most `maximumVectorPixels`, and
    /// the shorter at least one pixel.
    static func vectorPixelSize(for size: CGSize) -> CGSize {
        let longest = max(size.width, size.height)
        let scale = Double(maximumVectorPixels) / Double(longest)
        return CGSize(
            width: max(1, (Double(size.width) * scale).rounded()),
            height: max(1, (Double(size.height) * scale).rounded())
        )
    }

    // MARK: - Pixels

    private static func bitmapContext(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// The picture drawn into sRGB with premultiplied alpha.
    private static func redrawn(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = bitmapContext(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func pngData(of image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
