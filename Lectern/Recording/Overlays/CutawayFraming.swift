//
//  CutawayFraming.swift
//  Lectern
//
//  How a clip's picture is put into the export's frame: filled, so that it
//  covers the frame and what overhangs is cropped, or fitted, so that all of
//  it shows with black bars. Pure arithmetic, so it can be tested without a
//  video. Rectangles here are in pixels from the top left, as a take's
//  framing record keeps them; `coreImageRect` turns one into Core Image's
//  bottom-left origin.
//

import CoreGraphics
import Foundation

nonisolated enum CutawayFraming {
    struct Placement: Equatable, Sendable {
        /// The part of the clip's picture that is shown, in the clip's pixels.
        var crop: CGRect
        /// Where that part goes in the frame, in the frame's pixels.
        var destination: CGRect
    }

    /// - Parameters:
    ///   - sourceSize: The clip's picture as stored.
    ///   - content: The real picture inside it where black bars were found,
    ///     else the whole.
    ///   - output: The size of the export's frame.
    ///   - manual: A crop chosen by hand for the export's shape, used by Fill.
    static func placement(
        sourceSize: CGSize,
        content: CGRect? = nil,
        output: CGSize,
        fit: RecordingClipFit,
        manual: ManualFrame? = nil
    ) -> Placement? {
        let whole = CGRect(origin: .zero, size: sourceSize)
        let area = (content ?? whole).intersection(whole)
        guard area.width >= 1, area.height >= 1, output.width >= 1, output.height >= 1 else { return nil }

        switch fit {
        case .fill:
            return Placement(
                crop: fillCrop(content: area, output: output, manual: manual),
                destination: CGRect(origin: .zero, size: output)
            )
        case .fit:
            let scale = min(output.width / area.width, output.height / area.height)
            let size = CGSize(width: area.width * scale, height: area.height * scale)
            return Placement(
                crop: area,
                destination: CGRect(
                    x: (output.width - size.width) / 2,
                    y: (output.height - size.height) / 2,
                    width: size.width,
                    height: size.height
                )
            )
        }
    }

    /// The largest crop of the content that has the frame's shape, centred, or
    /// where a manual frame puts it, never reaching outside the content.
    static func fillCrop(content: CGRect, output: CGSize, manual: ManualFrame?) -> CGRect {
        let ratio = output.width / output.height
        var size = content.width / content.height > ratio
            ? CGSize(width: content.height * ratio, height: content.height)
            : CGSize(width: content.width, height: content.width / ratio)

        var centre = CGPoint(x: content.midX, y: content.midY)
        if let manual {
            let zoom = TakeFraming.clampedZoom(manual.zoom)
            size = CGSize(width: size.width / zoom, height: size.height / zoom)
            let fractionX = manual.centreX.isFinite ? min(max(manual.centreX, 0), 1) : 0.5
            let fractionY = manual.centreY.isFinite ? min(max(manual.centreY, 0), 1) : 0.5
            centre = CGPoint(x: content.minX + fractionX * content.width, y: content.minY + fractionY * content.height)
        }
        let x = min(max(centre.x - size.width / 2, content.minX), content.maxX - size.width)
        let y = min(max(centre.y - size.height / 2, content.minY), content.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// A rectangle measured from the top left, as Core Image has it from the
    /// bottom left, in an image `height` high.
    static func coreImageRect(_ rect: CGRect, inHeight height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}
