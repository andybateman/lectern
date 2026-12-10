import AVFoundation
import CoreImage
import CoreVideo
import Foundation

// Grey steps across the video range, each a square patch side by side.
private let videoColorSteps = [16, 64, 128, 192, 235]
private let videoColorPatch = 64
private var videoColorWidth: Int { videoColorSteps.count * videoColorPatch }

private func makeVideoColorBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer)
    guard let buffer else { throw TestFailure.failed("Could not create a pixel buffer") }
    return buffer
}

/// A Rec. 709 tagged frame of grey patches. `alphas` gives each patch its opacity (premultiplied).
private func makeGreyStepBuffer(alphas: [Int]? = nil) throws -> CVPixelBuffer {
    let buffer = try makeVideoColorBuffer(width: videoColorWidth, height: videoColorPatch)
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)

    for y in 0..<videoColorPatch {
        for x in 0..<videoColorWidth {
            let patch = x / videoColorPatch
            let alpha = alphas?[patch] ?? 255
            let value = UInt8(videoColorSteps[patch] * alpha / 255)
            let offset = y * bytesPerRow + x * 4
            bytes[offset] = value
            bytes[offset + 1] = value
            bytes[offset + 2] = value
            bytes[offset + 3] = UInt8(alpha)
        }
    }
    RecordingVideoColor.tag(buffer)
    return buffer
}

/// The BGRA bytes at the centre of each patch.
private func patchCentres(_ buffer: CVPixelBuffer) -> [[Int]] {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)

    return videoColorSteps.indices.map { patch in
        let offset = (videoColorPatch / 2) * bytesPerRow + (patch * videoColorPatch + videoColorPatch / 2) * 4
        return (0..<4).map { Int(bytes[offset + $0]) }
    }
}

/// One export render: Core Image reads the tagged frame and writes into `colorSpace`.
private func renderVideoColor(
    _ source: CVPixelBuffer,
    into colorSpace: CGColorSpace,
    context: CIContext
) throws -> CVPixelBuffer {
    let output = try makeVideoColorBuffer(width: videoColorWidth, height: videoColorPatch)
    context.render(
        CIImage(cvPixelBuffer: source),
        to: output,
        bounds: CGRect(x: 0, y: 0, width: videoColorWidth, height: videoColorPatch),
        colorSpace: colorSpace
    )
    return output
}

func testVideoColorRenderKeepsLevels() throws {
    let context = CIContext()
    let source = try makeGreyStepBuffer()
    let rendered = try renderVideoColor(source, into: RecordingVideoColor.renderColorSpace, context: context)

    for (input, output) in zip(patchCentres(source), patchCentres(rendered)) {
        for channel in 0..<4 {
            try expect(
                abs(input[channel] - output[channel]) <= 1,
                "A Rec. 709 render should keep levels, got \(output) for \(input)"
            )
        }
    }
}

/// Describes the fault the helper exists for: if this stops failing the old way,
/// the meaning of one of the colour spaces has changed.
func testVideoColorDeviceRGBLiftsMidTones() throws {
    let rendered = try renderVideoColor(
        try makeGreyStepBuffer(),
        into: CGColorSpaceCreateDeviceRGB(),
        context: CIContext()
    )
    let midGrey = patchCentres(rendered)[2][0]
    try expect(midGrey > 128 + 5, "Rendering Rec. 709 into device RGB should lift 128, got \(midGrey)")
}

func testVideoColorRenderKeepsAlpha() throws {
    let context = CIContext()
    let source = try makeGreyStepBuffer(alphas: [0, 255, 128, 128, 255])
    let rendered = try renderVideoColor(source, into: RecordingVideoColor.renderColorSpace, context: context)

    for (input, output) in zip(patchCentres(source), patchCentres(rendered)) {
        try expect(abs(input[3] - output[3]) <= 1, "Alpha should be untouched, got \(output) for \(input)")
        try expect(abs(input[0] - output[0]) <= 2, "Premultiplied colour should be kept, got \(output) for \(input)")
    }
}

func testVideoColorTag() throws {
    let buffer = try makeVideoColorBuffer(width: 16, height: 16)
    RecordingVideoColor.tag(buffer)

    let expected: [(CFString, CFString)] = [
        (kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
        (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
        (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
    ]
    for (key, value) in expected {
        let attached = CVBufferCopyAttachment(buffer, key, nil) as? String
        try expect(attached == value as String, "\(key) should be \(value), got \(attached ?? "nothing")")
    }
}

/// Writes ten frames from `frame` as an H.264 movie tagged the way exports are.
private func writeVideoColorMovie(to url: URL, frame: () throws -> CVPixelBuffer) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: videoColorWidth,
        AVVideoHeightKey: videoColorPatch,
        AVVideoColorPropertiesKey: RecordingVideoColor.rec709Properties
    ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    writer.add(input)
    guard writer.startWriting() else { throw TestFailure.failed("Could not start the colour test movie") }
    writer.startSession(atSourceTime: .zero)

    for index in 0..<10 {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
        let appended = adaptor.append(try frame(), withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30))
        try expect(appended, "Colour test frame \(index) should be written")
    }

    input.markAsFinished()
    let finished = DispatchSemaphore(value: 0)
    writer.finishWriting { finished.signal() }
    finished.wait()
    try expect(writer.status == .completed, "The colour test movie should finish")
}

private func firstVideoColorFrame(of url: URL) throws -> CVPixelBuffer {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first else {
        throw TestFailure.failed("The colour test movie has no video track")
    }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    reader.add(output)
    guard reader.startReading(),
          let sample = output.copyNextSampleBuffer(),
          let buffer = CMSampleBufferGetImageBuffer(sample) else {
        throw TestFailure.failed("Could not read the colour test movie back")
    }
    return buffer
}

/// The whole export path: decode a tagged movie, render it with Core Image, encode it again.
func testVideoColorMovieRoundTrip() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("LecternVideoColorTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let firstURL = directory.appendingPathComponent("first.mov")
    let secondURL = directory.appendingPathComponent("second.mov")
    try writeVideoColorMovie(to: firstURL) { try makeGreyStepBuffer() }

    let context = CIContext()
    let decoded = try firstVideoColorFrame(of: firstURL)
    try writeVideoColorMovie(to: secondURL) {
        let rendered = try renderVideoColor(decoded, into: RecordingVideoColor.renderColorSpace, context: context)
        RecordingVideoColor.tag(rendered)
        return rendered
    }

    let first = patchCentres(decoded)
    let second = patchCentres(try firstVideoColorFrame(of: secondURL))
    for (before, after) in zip(first, second) {
        for channel in 0..<3 {
            try expect(
                abs(before[channel] - after[channel]) <= 3,
                "An export pass should keep levels, got \(after) for \(before)"
            )
        }
    }
}
