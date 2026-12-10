import AVFoundation
import CoreVideo
import Foundation

/// The colour handling the export renders share.
///
/// Movies are written with Rec. 709 tags, so Core Image has to render into the
/// colour space those tags stand for. Rendering into device RGB, which Core Image
/// treats as sRGB, and then labelling the result Rec. 709 lifts the mid-tones.
/// `CGColorSpace.itur_709` is a different curve and lifts them further, so do not
/// swap it in.
nonisolated enum RecordingVideoColor {
    /// The tags the movies are written with.
    static var rec709Properties: [String: Any] {
        [
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]
    }

    private static var rec709Attachments: [CFString: CFString] {
        [
            kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
            kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2
        ]
    }

    /// The colour space those tags stand for, as Core Video builds it for a decoded frame.
    static let renderColorSpace: CGColorSpace = {
        if let colorSpace = CVImageBufferCreateColorSpaceFromAttachments(rec709Attachments as CFDictionary) {
            return colorSpace.takeRetainedValue()
        }
        print("⚠️  No Rec. 709 colour space, rendering in device RGB")
        return CGColorSpaceCreateDeviceRGB()
    }()

    /// Marks a rendered buffer as Rec. 709 so nothing downstream has to guess.
    static func tag(_ pixelBuffer: CVPixelBuffer) {
        for (key, value) in rec709Attachments {
            CVBufferSetAttachment(pixelBuffer, key, value, .shouldPropagate)
        }
    }
}
