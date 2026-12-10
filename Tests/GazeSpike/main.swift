// Eye contact spike: loads the models of the installed Locked Gaze app in place, runs a video's
// frames through the pipeline and prints timings. Needs the weights, so it is not part of the
// scripted tests. Run it with scripts/gaze-spike.sh, for example after a Locked Gaze update.

import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 3 else {
    print("usage: gaze-spike <models directory> <video> <output directory> [max frames, 0 = all]")
    exit(2)
}
let modelsDirectory = URL(fileURLWithPath: arguments[0])
let videoURL = URL(fileURLWithPath: arguments[1])
let outputDirectory = URL(fileURLWithPath: arguments[2])
let maximumFrames = arguments.count > 3 ? Int(arguments[3]) ?? 0 : 0
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

func now() -> Double { ProcessInfo.processInfo.systemUptime }

func percentile(_ values: [Double], _ fraction: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * fraction + 0.5))]
}

func describe(_ values: [Double]) -> String {
    guard !values.isEmpty else { return "none" }
    return String(format: "%d frames, mean %.1f ms, p95 %.1f ms, max %.1f ms",
                  values.count, values.reduce(0, +) / Double(values.count),
                  percentile(values, 0.95), values.max()!)
}

let firstStart = now()
var store = try ModelStore(directory: modelsDirectory)
print(String(format: "model load, first:  %.0f ms", (now() - firstStart) * 1000))
let secondStart = now()
store = try ModelStore(directory: modelsDirectory)
print(String(format: "model load, second: %.0f ms", (now() - secondStart) * 1000))

let pipeline = LGFramePipeline(models: store)
pipeline.profilingEnabled = true

let asset = AVURLAsset(url: videoURL)
guard let track = try await asset.loadTracks(withMediaType: .video).first else {
    print("no video track"); exit(1)
}
let size = try await track.load(.naturalSize)
let frameRate = try await track.load(.nominalFrameRate)
let duration = try await asset.load(.duration).seconds
print(String(format: "clip: %.0fx%.0f, %.2f fps, %.1f s", size.width, size.height, frameRate, duration))

let reader = try AVAssetReader(asset: asset)
let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
])
readerOutput.alwaysCopiesSampleData = false
reader.add(readerOutput)
guard reader.startReading() else { print("cannot read: \(String(describing: reader.error))"); exit(1) }

let context = CIContext()
func writePNG(_ buffer: CVPixelBuffer, crop: CGRect?, scale: CGFloat, name: String) {
    var image = CIImage(cvPixelBuffer: buffer)
    if let crop { image = image.cropped(to: crop) }
    image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let url = outputDirectory.appendingPathComponent(name)
    guard let cgImage = context.createCGImage(image, from: image.extent),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(destination, cgImage, nil)
    CGImageDestinationFinalize(destination)
}

/// Bounding box of the pixels the pipeline changed, in Core Image (bottom-left) coordinates.
func changedRect(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> CGRect? {
    CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(b, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(b, .readOnly); CVPixelBufferUnlockBaseAddress(a, .readOnly) }
    let width = CVPixelBufferGetWidth(a), height = CVPixelBufferGetHeight(a)
    let first = CVPixelBufferGetBaseAddress(a)!.assumingMemoryBound(to: UInt8.self)
    let second = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
    let firstStride = CVPixelBufferGetBytesPerRow(a), secondStride = CVPixelBufferGetBytesPerRow(b)
    var minX = width, minY = height, maxX = -1, maxY = -1
    for y in 0..<height {
        for x in 0..<width {
            for channel in 0..<3 where first[y * firstStride + x * 4 + channel] != second[y * secondStride + x * 4 + channel] {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                break
            }
        }
    }
    guard maxX >= 0 else { return nil }
    return CGRect(x: minX, y: height - 1 - maxY, width: maxX - minX + 1, height: maxY - minY + 1)
}

var outcomes: [String: Int] = [:]
var all: [Double] = [], corrected: [Double] = [], bypassed: [Double] = []
var stages: [String: [Double]] = [:]
var output: CVPixelBuffer?
var frames = 0
var savedFrames = 0
let runStart = now()

while maximumFrames == 0 || frames < maximumFrames {
    let finished: Bool = autoreleasepool {
        guard let sample = readerOutput.copyNextSampleBuffer(),
              let source = CMSampleBufferGetImageBuffer(sample) else { return true }
        if output == nil {
            CVPixelBufferCreate(nil, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source),
                                kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &output)
        }
        let start = now()
        var status: String
        do {
            try pipeline.processPixelBuffer(source, into: output!)
            status = pipeline.lastStatus == "corrected" ? "corrected" : "bypass: \(pipeline.lastReason)"
        } catch {
            status = "error: \(error.localizedDescription)"
        }
        let milliseconds = (now() - start) * 1000
        frames += 1
        outcomes[status, default: 0] += 1
        all.append(milliseconds)
        if status == "corrected" {
            corrected.append(milliseconds)
            for (name, value) in pipeline.lastStageTimings { stages[name, default: []].append(value.doubleValue) }
            // Save a few corrected frames, spread over the clip, with an enlarged crop of what changed.
            if savedFrames < 4, corrected.count % 40 == 10 {
                savedFrames += 1
                CVBufferPropagateAttachments(source, output!)
                writePNG(source, crop: nil, scale: 0.5, name: "frame\(frames)-original.png")
                writePNG(output!, crop: nil, scale: 0.5, name: "frame\(frames)-corrected.png")
                if let rect = changedRect(source, output!) {
                    let padded = rect.insetBy(dx: -30, dy: -30)
                    writePNG(source, crop: padded, scale: 3, name: "frame\(frames)-eyes-original.png")
                    writePNG(output!, crop: padded, scale: 3, name: "frame\(frames)-eyes-corrected.png")
                    print("frame \(frames): changed pixels within \(Int(rect.width))x\(Int(rect.height))")
                }
            }
        } else if status.hasPrefix("bypass") {
            bypassed.append(milliseconds)
        }
        return false
    }
    if finished { break }
}

let elapsed = now() - runStart
print("frames processed: \(frames)")
for (status, count) in outcomes.sorted(by: { $0.value > $1.value }) {
    print(String(format: "  %@: %d (%.1f%%)", status, count, 100 * Double(count) / Double(max(frames, 1))))
}
print("all frames:       \(describe(all))")
print("corrected frames: \(describe(corrected))")
print("bypassed frames:  \(describe(bypassed))")
print("stages of corrected frames, mean ms:")
for (name, values) in stages.sorted(by: { $0.key < $1.key }) {
    print(String(format: "  %@: %.2f", name, values.reduce(0, +) / Double(values.count)))
}
let mean = all.isEmpty ? 0 : all.reduce(0, +) / Double(all.count)
print(String(format: "pipeline total: %.1f s, wall time with decoding: %.1f s for %.1f s of video",
             all.reduce(0, +) / 1000, elapsed, Double(frames) / Double(max(frameRate, 1))))
print(String(format: "added export time: about %.2fx the length of the take", mean * Double(frameRate) / 1000))
