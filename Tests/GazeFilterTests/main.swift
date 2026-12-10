// GazeFrameFilter checks with a fake model provider and synthetic buffers: no weights.
// Run with scripts/run-gaze-tests.sh.

import CoreVideo
import Foundation

/// Either finds nothing, fails, or describes a frontal face well enough to reach the composite.
nonisolated final class FakeModels: NSObject, LGModelProvider {
    enum Mode { case noFace, failure, face }
    var mode: Mode = .noFace
    var calls = 0

    func predictModel(_ name: String, inputs: [String: LGTensorBuffer], outputs: [String: LGTensorBuffer]) throws {
        calls += 1
        if mode == .failure {
            throw NSError(domain: "Test", code: 4, userInfo: [NSLocalizedDescriptionKey: "Injected model error"])
        }
        for output in outputs.values {
            output.pointer.assumingMemoryBound(to: Float.self).update(repeating: 0, count: Int(output.count))
        }
        guard mode == .face else { return }
        func floats(_ key: String) -> UnsafeMutablePointer<Float> {
            outputs[key]!.pointer.assumingMemoryBound(to: Float.self)
        }
        switch name {
        case "face":
            floats("output_cov/Sigmoid")[6 * 23 + 11] = 1
            for channel in 0..<4 { floats("output_bbox")[channel * 299 + 6 * 23 + 11] = 1 }
        case "landmarks":
            let points = frontalFace()
            // The pipeline's crop for the detection above on a 640 x 360 frame, scaled to 160 x 160.
            let cropX: Float = 234, cropY: Float = 95, scale: Float = 160 / 146
            for index in 0..<68 {
                floats("kpts")[index] = (points[index].x - cropX) * scale + (scale - 1) / 2
                floats("kpts")[index + 68] = (points[index].y - cropY) * scale + (scale - 1) / 2
                floats("confidence")[index] = 1
            }
        case "decoder":
            floats("gaze_redirected_image").update(repeating: 0.5, count: 3 * 64 * 256)
        default:
            break
        }
    }

    /// The pipeline's own 3D anchors seen head on from half a metre, plus open eyelids.
    private func frontalFace() -> [(x: Float, y: Float)] {
        let anchors: [(Float, Float, Float)] = [
            (0.058, -7.607, -15.698), (-0.104, 8.648, -22.131), (-0.245, 23.375, -31.460), (-0.377, 35.094, -36.403),
            (-12.362, 46.712, -14.983), (-7.142, 49.088, -18.295), (-0.204, 50.279, -19.509), (6.810, 49.120, -18.351),
            (12.066, 46.734, -15.024), (-46.256, -1.648, 2.872), (-19.015, 1.530, -3.102), (19.168, 1.497, -2.837),
            (46.102, -1.379, 3.066)
        ]
        let indices = [27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 39, 42, 45]
        let focal = Float(320 / tan(40 * Double.pi / 180))
        var points = [(x: Float, y: Float)](repeating: (307, 170), count: 68)
        for (anchor, index) in zip(anchors, indices) {
            let depth = anchor.2 + 500
            points[index] = (320 + focal * (anchor.0 - 17) / depth, 180 + focal * (anchor.1 - 39) / depth)
        }
        for corner in [36, 42] {
            let start = points[corner], end = points[corner + 3]
            let width = end.x - start.x, open = 0.15 * width
            func lid(_ fraction: Float, _ offset: Float) -> (x: Float, y: Float) {
                (start.x + width * fraction, start.y + (end.y - start.y) * fraction + offset)
            }
            points[corner + 1] = lid(1 / 3, -open)
            points[corner + 2] = lid(2 / 3, -open)
            points[corner + 4] = lid(2 / 3, open)
            points[corner + 5] = lid(1 / 3, open)
        }
        return points
    }
}

func makeBuffer(_ width: Int, _ height: Int) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess)
    CVPixelBufferLockBaseAddress(buffer!, [])
    let pointer = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer!)
    for y in 0..<height {
        for x in 0..<width {
            pointer[y * stride + x * 4] = UInt8((x * 7 + y * 3) % 256)
            pointer[y * stride + x * 4 + 1] = UInt8((x * 5) % 256)
            pointer[y * stride + x * 4 + 2] = UInt8((y * 11) % 256)
            pointer[y * stride + x * 4 + 3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer!, [])
    return buffer!
}

func pixels(_ buffer: CVPixelBuffer) -> Data {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    var result = Data()
    let pointer = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<CVPixelBufferGetHeight(buffer) {
        result.append(pointer + y * CVPixelBufferGetBytesPerRow(buffer), count: CVPixelBufferGetWidth(buffer) * 4)
    }
    return result
}

let source = makeBuffer(640, 360)
let original = pixels(source)

// A bypassed frame is the source itself.
var models = FakeModels()
var filter = GazeFrameFilter(models: models)
precondition(filter.process(source, at: 0) === source, "Bypass must return the source buffer")
precondition(filter.summary.bypassedFrames == ["no_face": 1] && filter.summary.correctedFrames == 0)
print("PASS: bypass returns the source buffer and counts the reason")

// A corrected frame is a new buffer carrying the source's colour attachments.
CVBufferSetAttachment(source, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
models.mode = .face
filter.reset()
let corrected = filter.process(source, at: 0.033)
precondition(filter.summary.correctedFrames == 1, "Expected a corrected frame: \(filter.summary.logLine)")
precondition(corrected !== source, "A corrected frame must be a new buffer")
precondition(pixels(source) == original, "The source must never be written to")
precondition(pixels(corrected) != original, "The corrected frame should differ")
let primaries = CVBufferCopyAttachment(corrected, kCVImageBufferColorPrimariesKey, nil) as? String
precondition(primaries == kCVImageBufferColorPrimaries_ITU_R_709_2 as String, "Colour attachments must follow")
print("PASS: corrected frame is a new buffer with the source's attachments; source untouched")

// An error returns the source, and only a long run of them turns the filter off.
models = FakeModels()
filter = GazeFrameFilter(models: models)
models.mode = .failure
precondition(filter.process(source, at: 0) === source)
precondition(filter.summary.errorFrames == 1 && !filter.summary.turnedOffAfterErrors)
for index in 1..<(GazeFrameFilter.maximumConsecutiveErrors - 1) { _ = filter.process(source, at: Double(index) / 30) }
models.mode = .noFace
filter.reset()
precondition(filter.process(source, at: 2) === source && filter.summary.bypassedFrames["no_face"] == 1,
             "A good frame after errors must be processed normally")
models.mode = .failure
for index in 0..<(GazeFrameFilter.maximumConsecutiveErrors - 1) { _ = filter.process(source, at: 3 + Double(index) / 30) }
precondition(!filter.summary.turnedOffAfterErrors, "A good frame must restart the error count")
_ = filter.process(source, at: 5)
precondition(filter.summary.turnedOffAfterErrors, "60 errors in a row must turn the filter off")
let callsWhenOff = models.calls
models.mode = .noFace
filter.reset()
precondition(filter.process(source, at: 6) === source && models.calls == callsWhenOff,
             "A turned off filter must stay off for the rest of the export")
precondition(filter.summary.problemMessage != nil)
print("PASS: errors return the source; \(GazeFrameFilter.maximumConsecutiveErrors) in a row turn the filter off")

// A change of frame size, and a frame too large for the pipeline.
filter = GazeFrameFilter(models: FakeModels())
let small = makeBuffer(320, 180), large = makeBuffer(4097, 16)
precondition(filter.process(source, at: 0) === source)
precondition(filter.process(small, at: 0.033) === small)
precondition(filter.process(large, at: 0.066) === large && filter.summary.errorFrames == 1)
print("PASS: frame size changes and oversized frames are handled")

// The real loader refuses a folder with no models, and agrees with the cheap check about the pins.
let empty = FileManager.default.temporaryDirectory.appendingPathComponent("gaze-empty-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
var refused = false
do { _ = try GazeFrameFilter(modelsDirectory: empty) } catch { refused = true }
try? FileManager.default.removeItem(at: empty)
precondition(refused, "An empty models folder must be refused")
precondition(GazeAvailability.sourceHashes == ModelStore.sourceHashes, "The two pin tables differ")
print("PASS: model loader refuses an empty folder; pin tables match")
