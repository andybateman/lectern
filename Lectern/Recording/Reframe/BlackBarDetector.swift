//
//  BlackBarDetector.swift
//  Lectern
//
//  Finds black bars that are part of a video's picture, such as a 4:3 picture
//  in a 16:9 frame. Several frames across the take are looked at, and an edge
//  only counts as a bar if it is flat, near black and the same in all of them,
//  so that a dark scene is never cropped. The detection is pure and works on
//  grey pictures; `analyse` reads the frames from a file.
//

import AVFoundation
import CoreGraphics
import Foundation

/// A grey picture: one byte of brightness for each pixel, 0 to 255.
nonisolated struct LumaFrame: Sendable {
    var width: Int
    var height: Int
    var pixels: [UInt8]
}

nonisolated enum BlackBarDetector {
    /// Brightness up to this, on average along a line, is black. Video black
    /// is 16 of 255 before any conversion and 0 after one.
    static let blackLevel = 20.0
    /// A line this uneven is picture, however dark: bars are flat.
    static let flatness = 4.0
    /// The brightest a single pixel of a bar may be.
    static let brightestPixel = 40
    /// A side shorter than this share of the picture is not worth cropping.
    static let minimumBarShare = 0.02
    /// What is left has to be at least this share of the picture each way.
    static let minimumContentShare = 0.4
    /// Fewer frames than this are too few to tell a bar from a dark scene.
    static let minimumFrames = 4
    /// How many frames are looked at, and the long side they are read at.
    static let frameCount = 14
    static let decodeLongSide = 1280.0

    /// The real picture as fractions of the frame, or nil where there is no
    /// bar to take away, or where it cannot be told.
    static func detect(frames: [LumaFrame]) -> FramingRect? {
        guard frames.count >= minimumFrames, let first = frames.first,
              first.width >= 16, first.height >= 16,
              frames.allSatisfy({ $0.width == first.width && $0.height == first.height && $0.pixels.count == $0.width * $0.height })
        else {
            return nil
        }
        let width = first.width
        let height = first.height

        // A line is black if it is black, flat and dark in every frame.
        var columnIsBlack = [Bool](repeating: true, count: width)
        var rowIsBlack = [Bool](repeating: true, count: height)
        for frame in frames {
            let columns = columnStatistics(frame)
            let rows = rowStatistics(frame)
            for x in 0..<width where columnIsBlack[x] && !isBlack(columns[x]) { columnIsBlack[x] = false }
            for y in 0..<height where rowIsBlack[y] && !isBlack(rows[y]) { rowIsBlack[y] = false }
        }

        var left = 0
        while left < width, columnIsBlack[left] { left += 1 }
        var right = width
        while right > left, columnIsBlack[right - 1] { right -= 1 }
        var top = 0
        while top < height, rowIsBlack[top] { top += 1 }
        var bottom = height
        while bottom > top, rowIsBlack[bottom - 1] { bottom -= 1 }

        // Black all through, or nearly: a dark scene, not a picture with bars.
        guard Double(right - left) >= minimumContentShare * Double(width),
              Double(bottom - top) >= minimumContentShare * Double(height)
        else {
            return nil
        }

        // A thin dark edge is left alone. A side that is kept is taken in by a
        // pixel, so that a soft edge does not leave a line of bar.
        let minimumX = Int((minimumBarShare * Double(width)).rounded(.up))
        let minimumY = Int((minimumBarShare * Double(height)).rounded(.up))
        let cropLeft = left >= minimumX ? left + 1 : 0
        let cropRight = (width - right) >= minimumX ? right - 1 : width
        let cropTop = top >= minimumY ? top + 1 : 0
        let cropBottom = (height - bottom) >= minimumY ? bottom - 1 : height
        guard cropLeft > 0 || cropRight < width || cropTop > 0 || cropBottom < height else { return nil }

        return FramingRect(
            x: Double(cropLeft) / Double(width),
            y: Double(cropTop) / Double(height),
            width: Double(cropRight - cropLeft) / Double(width),
            height: Double(cropBottom - cropTop) / Double(height)
        )
    }

    private struct LineStatistics {
        var mean: Double
        var deviation: Double
        var brightest: Int
    }

    private static func isBlack(_ line: LineStatistics) -> Bool {
        line.mean <= blackLevel && line.deviation <= flatness && line.brightest <= brightestPixel
    }

    private static func columnStatistics(_ frame: LumaFrame) -> [LineStatistics] {
        let width = frame.width
        let height = frame.height
        var sums = [Double](repeating: 0, count: width)
        var squares = [Double](repeating: 0, count: width)
        var brightest = [Int](repeating: 0, count: width)
        frame.pixels.withUnsafeBufferPointer { pixels in
            for y in 0..<height {
                let row = y * width
                for x in 0..<width {
                    let value = Int(pixels[row + x])
                    sums[x] += Double(value)
                    squares[x] += Double(value * value)
                    if value > brightest[x] { brightest[x] = value }
                }
            }
        }
        return (0..<width).map { x in
            statistics(sum: sums[x], squares: squares[x], count: height, brightest: brightest[x])
        }
    }

    private static func rowStatistics(_ frame: LumaFrame) -> [LineStatistics] {
        let width = frame.width
        return (0..<frame.height).map { y in
            var sum = 0.0
            var squares = 0.0
            var brightest = 0
            frame.pixels.withUnsafeBufferPointer { pixels in
                for x in 0..<width {
                    let value = Int(pixels[y * width + x])
                    sum += Double(value)
                    squares += Double(value * value)
                    if value > brightest { brightest = value }
                }
            }
            return statistics(sum: sum, squares: squares, count: width, brightest: brightest)
        }
    }

    private static func statistics(sum: Double, squares: Double, count: Int, brightest: Int) -> LineStatistics {
        let mean = sum / Double(count)
        let variance = max(0, squares / Double(count) - mean * mean)
        return LineStatistics(mean: mean, deviation: variance.squareRoot(), brightest: brightest)
    }

    // MARK: - Reading a file

    /// The moments looked at: spread across the take, away from its ends,
    /// where a fade or a title may be.
    static func sampleTimes(duration: Double, count: Int = frameCount) -> [Double] {
        guard duration.isFinite, duration > 0, count > 0 else { return [] }
        // Written in steps, in the same order as the single expression it was,
        // so that older and newer Swift compilers both type-check it quickly.
        let total = Double(count)
        return (0..<count).map { (index: Int) -> Double in
            let scaled: Double = 0.92 * (Double(index) + 0.5)
            let fraction: Double = 0.04 + scaled / total
            return duration * fraction
        }
    }

    /// The real picture of a video as fractions of the upright frame, or nil
    /// where there are no bars or they cannot be told.
    static func analyse(videoURL: URL) async -> FramingRect? {
        let asset = AVURLAsset(url: videoURL)
        guard let duration = try? await asset.load(.duration).seconds else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        generator.maximumSize = CGSize(width: decodeLongSide, height: decodeLongSide)

        var frames: [LumaFrame] = []
        for time in sampleTimes(duration: duration) {
            guard let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image,
                  let frame = lumaFrame(from: image)
            else {
                continue
            }
            frames.append(frame)
        }
        // Frames of different sizes cannot be compared: keep the commonest.
        let sizes = Dictionary(grouping: frames) { "\($0.width)x\($0.height)" }
        guard let commonest = sizes.values.max(by: { $0.count < $1.count }) else { return nil }
        return detect(frames: commonest)
    }

    static func lumaFrame(from image: CGImage) -> LumaFrame? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                return false
            }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? LumaFrame(width: width, height: height, pixels: pixels) : nil
    }
}
