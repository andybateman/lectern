// measureGazeForPixelBuffer: with a fake model provider and made-up buffers: no weights, no camera, no face.
// It must return the encoder's eye angles and the blink flag without the decoder, without writing to the
// frame, and without touching what the export path does. Run with scripts/run-gaze-tests.sh.

import CoreVideo
import Foundation

final class FakeModels: NSObject, LGModelProvider {
    enum Mode { case noFace, failure, face }
    var mode: Mode = .noFace
    var calls: [String: Int] = [:]
    var eyePitch: Float = 0
    var eyeYaw: Float = 0
    /// Half the eyelid opening as a share of the eye's width. 0.15 is open, 0.02 is shut.
    var lid: Float = 0.15
    /// Millimetres from the camera to the face, plus the 500 of the anchors' own offset.
    var distance: Float = 500
    /// Where the pipeline crops for the landmarks: the face found on the first frame, then the last points.
    var cropX: Float = 234, cropY: Float = 95, cropSide: Float = 146
    private(set) var lastPoints: [(x: Float, y: Float)] = []

    func predictModel(_ name: String, inputs: [String: LGTensorBuffer], outputs: [String: LGTensorBuffer]) throws {
        calls[name, default: 0] += 1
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
            lastPoints = points
            let scale = 160 / cropSide
            for index in 0..<68 {
                floats("kpts")[index] = (points[index].x - cropX) * scale + (scale - 1) / 2
                floats("kpts")[index + 68] = (points[index].y - cropY) * scale + (scale - 1) / 2
                floats("confidence")[index] = 1
            }
        case "encoder":
            floats("pseudo_labels_flat")[10] = eyePitch
            floats("pseudo_labels_flat")[11] = eyeYaw
        case "decoder":
            floats("gaze_redirected_image").update(repeating: 0.5, count: 3 * 64 * 256)
        default:
            break
        }
    }

    /// After the first frame the pipeline crops round the points it kept, and so must the fake.
    func followTracking() {
        var minX = Float.infinity, minY = Float.infinity, maxX = -Float.infinity, maxY = -Float.infinity
        for point in lastPoints {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        let height = (maxY - minY) * 1.2
        let top = max(maxY - height, 0), width = maxX - minX
        let radius = max(width * 0.5 * 1.3, height * 0.5 * 1.3)
        let side = (radius + radius).rounded()
        cropX = (minX + width * 0.5 - side * 0.5).rounded()
        cropY = (top + height * 0.5 - side * 0.5).rounded()
        cropSide = side
    }

    /// The pipeline's own 3D anchors seen head on, plus eyelids as open as `lid` says.
    private func frontalFace() -> [(x: Float, y: Float)] {
        let anchors: [SIMD3<Float>] = [
            [0.058, -7.607, -15.698], [-0.104, 8.648, -22.131], [-0.245, 23.375, -31.460], [-0.377, 35.094, -36.403],
            [-12.362, 46.712, -14.983], [-7.142, 49.088, -18.295], [-0.204, 50.279, -19.509], [6.810, 49.120, -18.351],
            [12.066, 46.734, -15.024], [-46.256, -1.648, 2.872], [-19.015, 1.530, -3.102], [19.168, 1.497, -2.837],
            [46.102, -1.379, 3.066]
        ]
        let indices = [27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 39, 42, 45]
        let focal = Float(320 / tan(40 * Double.pi / 180))
        var points = [(x: Float, y: Float)](repeating: (307, 170), count: 68)
        for (anchor, index) in zip(anchors, indices) {
            let depth = anchor.z + distance
            points[index] = (320 + focal * (anchor.x - 17) / depth, 180 + focal * (anchor.y - 39) / depth)
        }
        for corner in [36, 42] {
            let start = points[corner], end = points[corner + 3]
            let width = end.x - start.x, open = lid * width
            func eyelid(_ fraction: Float, _ offset: Float) -> (x: Float, y: Float) {
                (start.x + width * fraction, start.y + (end.y - start.y) * fraction + offset)
            }
            points[corner + 1] = eyelid(1 / 3, -open)
            points[corner + 2] = eyelid(2 / 3, -open)
            points[corner + 4] = eyelid(2 / 3, open)
            points[corner + 5] = eyelid(1 / 3, open)
        }
        return points
    }
}

func makeBuffer(_ width: Int, _ height: Int, format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, width, height, format, nil, &buffer) == kCVReturnSuccess)
    CVPixelBufferLockBaseAddress(buffer!, [])
    let pointer = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer!)
    for y in 0..<height {
        for x in 0..<width where x * 4 + 3 < stride {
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

func measure(_ pipeline: LGFramePipeline, _ buffer: CVPixelBuffer) -> LGGazeMeasurement {
    do {
        return try pipeline.measureGaze(for: buffer)
    } catch {
        preconditionFailure("measure failed: \(error.localizedDescription)")
    }
}

func failure(_ pipeline: LGFramePipeline, _ buffer: CVPixelBuffer) -> String? {
    do {
        _ = try pipeline.measureGaze(for: buffer)
        return nil
    } catch {
        return error.localizedDescription
    }
}

let source = makeBuffer(640, 360)
let original = pixels(source)

// No face: a bypass with the pipeline's own reason, one model asked, the frame untouched.
var models = FakeModels()
var pipeline = LGFramePipeline(models: models)
var result = measure(pipeline, source)
precondition(result.status == "bypass" && result.reason == "no_face" && !result.faceFound && !result.hasHead)
precondition(models.calls == ["face": 1], "A frame with no face must stop after the face model")
precondition(pixels(source) == original, "Measuring must not write to the frame")
print("PASS: no face is a bypass with its reason after one model; the frame is untouched")

// A face: the encoder's eye angles come back as they are, with no decoder call.
models = FakeModels()
models.mode = .face
models.eyePitch = -0.2
models.eyeYaw = 0.1
pipeline = LGFramePipeline(models: models)
result = measure(pipeline, source)
precondition(result.status == "measured" && result.faceFound && result.hasHead && !result.blink, "\(result.status) \(result.reason)")
precondition(abs(result.eyePitch + 0.2) < 1e-6 && abs(result.eyeYaw - 0.1) < 1e-6, "The eye angles are the encoder's own")
precondition(abs(result.headPitch) < 0.15 && abs(result.headYaw) < 0.15, "A head-on face has small head angles: \(result.headPitch) \(result.headYaw)")
precondition(models.calls["decoder"] == nil, "The decoder must never be called")
precondition(models.calls["encoder"] == 1 && models.calls["landmarks"] == 1 && models.calls["face"] == 1)
precondition(pixels(source) == original, "Measuring must not write to the frame")
print("PASS: a face returns the encoder's eye angles and the head angles; the decoder is never called")

// The angles follow the model on the next frames, which the pipeline tracks without the face model.
models.followTracking()
models.eyePitch = 0.3
models.eyeYaw = -0.25
result = measure(pipeline, source)
precondition(result.status == "measured" && abs(result.eyePitch - 0.3) < 1e-6 && abs(result.eyeYaw + 0.25) < 1e-6)
precondition(models.calls["face"] == 1 && models.calls["decoder"] == nil)
print("PASS: tracked frames follow the model's angles")

// A blink is flagged once the eyelids have shut, and cleared when they open.
models = FakeModels()
models.mode = .face
pipeline = LGFramePipeline(models: models)
for _ in 0..<8 {
    result = measure(pipeline, source)
    precondition(result.status == "measured" && !result.blink, "Open eyes are not a blink")
    models.followTracking()
}

models.lid = 0.02
var sawBlink = false
for _ in 0..<6 where !sawBlink {
    result = measure(pipeline, source)
    precondition(result.status == "measured", "\(result.status) \(result.reason)")
    sawBlink = result.blink
    models.followTracking()
}

precondition(sawBlink, "Shut eyelids must be flagged as a blink")
models.lid = 0.15
var cleared = false
for _ in 0..<10 where !cleared {
    result = measure(pipeline, source)
    cleared = result.status == "measured" && !result.blink
    models.followTracking()
}

precondition(cleared, "A blink must clear when the eyes open")
precondition(models.calls["decoder"] == nil)
print("PASS: a blink is flagged and then cleared")

// A face too far away never reaches the encoder: it is found, with its head angles, and not measured.
models = FakeModels()
models.mode = .face
models.distance = 2500
pipeline = LGFramePipeline(models: models)
result = measure(pipeline, source)
precondition(result.status == "bypass" && result.reason == "eyes_or_head_out_of_range", "\(result.status) \(result.reason)")
precondition(result.faceFound && result.hasHead)
precondition(models.calls["encoder"] == nil && models.calls["decoder"] == nil)
print("PASS: a face out of range is found, has head angles and is not measured")

// Failures come back as errors, not as a measurement.
models = FakeModels()
models.mode = .failure
pipeline = LGFramePipeline(models: models)
precondition(failure(pipeline, source) == "Injected model error")
let wrongFormat = makeBuffer(640, 360, format: kCVPixelFormatType_32ARGB)
precondition(failure(pipeline, wrongFormat) != nil)
let tiny = makeBuffer(8, 8)
precondition(failure(pipeline, tiny) != nil)
print("PASS: a model failure, a wrong format and a tiny frame are errors")

// The export path is not touched: it still corrects the same frame to the same bytes, whether or not a
// measurement was made on a pipeline of its own first, and it is the only path that calls the decoder.
struct Exported {
    var bytes: Data
    var calls: [String: Int]
    var status: String
}

func exported(measuringFirst: Bool) -> Exported {
    let models = FakeModels()
    models.mode = .face
    if measuringFirst {
        let measuring = LGFramePipeline(models: models)
        for _ in 0..<3 {
            _ = measure(measuring, source)
            models.followTracking()
        }
        models.cropX = 234; models.cropY = 95; models.cropSide = 146
        models.calls = [:]
    }
    let pipeline = LGFramePipeline(models: models)
    let output = makeBuffer(640, 360)
    do {
        try pipeline.processPixelBuffer(source, into: output)
    } catch {
        preconditionFailure("export failed: \(error.localizedDescription)")
    }
    return Exported(bytes: pixels(output), calls: models.calls, status: pipeline.lastStatus)
}

let plain = exported(measuringFirst: false)
let after = exported(measuringFirst: true)
precondition(plain.status == "corrected" && after.status == "corrected")
precondition(plain.bytes != original && plain.bytes == after.bytes, "The export must give the same bytes")
precondition(plain.calls["decoder"] == 1 && after.calls["decoder"] == 1, "The export still runs the decoder once")
print("PASS: the export path still corrects the frame, to the same bytes, with the decoder")
print("PASS gaze measure tests")
