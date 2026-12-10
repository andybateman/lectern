//
//  RecordingTakeFraming.swift
//  Lectern
//
//  How a take is framed, kept beside it and never written into the video:
//  where the real picture is when black bars are baked into the frame, and
//  the crop chosen by hand for each shape. The preview and every export read
//  the same record. The geometry is pure, so it can be tested without a camera.
//  Design: Builds/plans/reframe.md.
//

import CoreGraphics
import Foundation

/// A rectangle as fractions of the picture, from the top left.
nonisolated struct FramingRect: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var isWholePicture: Bool {
        x <= 0.0005 && y <= 0.0005 && width >= 0.999 && height >= 0.999
    }
}

/// A crop chosen by hand: how far in, and where its centre is.
nonisolated struct ManualFrame: Codable, Equatable, Sendable {
    /// 1 is the whole shape; larger is closer in.
    var zoom: Double = 1
    /// The centre of the crop, as fractions of the content from the top left.
    var centreX: Double = 0.5
    var centreY: Double = 0.5
}

nonisolated struct RecordingTakeFraming: Codable, Equatable, Sendable {
    static let fileSuffix = "_framing.json"

    var version = 1
    /// The real picture inside the frame, where black bars were found.
    var contentRect: FramingRect?
    /// False puts the bars back.
    var removesBars = true
    /// The crop chosen by hand for a shape, by the shape's `rawValue`.
    var frames: [String: ManualFrame] = [:]

    /// The content that exports and the preview use: the real picture, or
    /// nothing where the whole frame is to be used.
    var activeContent: FramingRect? {
        guard removesBars, let contentRect, !contentRect.isWholePicture else { return nil }
        return contentRect
    }

    func manualFrame(for aspect: RecordingExportAspectRatio) -> ManualFrame? {
        frames[aspect.rawValue]
    }

    // MARK: - The file

    static func read(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> RecordingTakeFraming? {
        let fileURL = RecordingTakeSidecar.url(
            suffix: fileSuffix,
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory
        )
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(RecordingTakeFraming.self, from: data)
    }

    func write(forRecordingAt recordingURL: URL, sessionDirectory: URL) throws {
        let fileURL = RecordingTakeSidecar.url(
            suffix: Self.fileSuffix,
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: fileURL, options: .atomic)
    }
}

nonisolated enum TakeFraming {
    static let maxZoom = 4.0
    static let minimumZoom = 1.0

    /// The real picture in source pixels: the whole frame, or the content with
    /// each edge taken inwards to an even pixel so that a crop stays aligned.
    static func contentRect(sourceSize: CGSize, framing: RecordingTakeFraming?) -> CGRect {
        let whole = CGRect(origin: .zero, size: sourceSize)
        guard let content = framing?.activeContent, sourceSize.width > 0, sourceSize.height > 0 else { return whole }

        func inwardsEven(_ value: Double, up: Bool) -> Double {
            let pixels = up ? value.rounded(.up) : value.rounded(.down)
            let even = Int(pixels)
            return Double(up ? (even + even % 2) : (even - even % 2))
        }
        let left = inwardsEven(content.x * Double(sourceSize.width), up: true)
        let top = inwardsEven(content.y * Double(sourceSize.height), up: true)
        let right = inwardsEven((content.x + content.width) * Double(sourceSize.width), up: false)
        let bottom = inwardsEven((content.y + content.height) * Double(sourceSize.height), up: false)
        guard right - left >= 2, bottom - top >= 2 else { return whole }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top).intersection(whole)
    }

    /// The largest crop of the shape that fits in the content: the content
    /// itself for the recording's own shape.
    static func baseCropSize(content: CGSize, aspect: RecordingExportAspectRatio) -> CGSize {
        guard let ratio = ExportReframe.targetRatio(for: aspect, sourceSize: content) else { return content }
        return ExportReframe.cropSize(sourceSize: content, ratio: ratio)
    }

    static func clampedZoom(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return minimumZoom }
        return min(max(zoom, minimumZoom), maxZoom)
    }

    /// The crop a manual frame makes, in source pixels. It is always inside
    /// the content, so that no black edge shows: the zoom is held to at least
    /// 1 and the position is clamped here, whatever was saved.
    static func manualCrop(content: CGRect, aspect: RecordingExportAspectRatio, frame: ManualFrame) -> CGRect {
        let base = baseCropSize(content: content.size, aspect: aspect)
        let zoom = clampedZoom(frame.zoom)
        let size = CGSize(width: base.width / zoom, height: base.height / zoom)
        let centreX = content.minX + min(max(frame.centreX.isFinite ? frame.centreX : 0.5, 0), 1) * content.width
        let centreY = content.minY + min(max(frame.centreY.isFinite ? frame.centreY : 0.5, 0), 1) * content.height
        let x = min(max(centreX - size.width / 2, content.minX), content.maxX - size.width)
        let y = min(max(centreY - size.height / 2, content.minY), content.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The frame with its centre moved by a drag, as fractions of the content:
    /// dragging the picture right moves what is shown to the left. The centre
    /// is clamped so that the crop stays inside the content.
    static func moved(
        _ frame: ManualFrame,
        byDragFractionX dx: Double,
        y dy: Double,
        content: CGRect,
        aspect: RecordingExportAspectRatio
    ) -> ManualFrame {
        var next = frame
        next.centreX -= dx
        next.centreY -= dy
        return clamped(next, content: content, aspect: aspect)
    }

    /// The frame as the crop it makes, so that what is saved is what is shown.
    static func clamped(_ frame: ManualFrame, content: CGRect, aspect: RecordingExportAspectRatio) -> ManualFrame {
        let crop = manualCrop(content: content, aspect: aspect, frame: frame)
        return ManualFrame(
            zoom: clampedZoom(frame.zoom),
            centreX: Double((crop.midX - content.minX) / max(content.width, 1)),
            centreY: Double((crop.midY - content.minY) / max(content.height, 1))
        )
    }

    /// Face boxes as fractions of the whole frame, turned into fractions of
    /// the content, which is what the face-centred plan works in.
    static func samples(_ samples: [FaceSample], inContent content: CGRect, sourceSize: CGSize) -> [FaceSample] {
        guard content.size != sourceSize, content.width > 0, content.height > 0 else { return samples }
        return samples.map { sample in
            guard let box = sample.box else { return sample }
            let x = (Double(box.minX) * Double(sourceSize.width) - Double(content.minX)) / Double(content.width)
            let y = (Double(box.minY) * Double(sourceSize.height) - Double(content.minY)) / Double(content.height)
            return FaceSample(
                time: sample.time,
                box: CGRect(
                    x: x,
                    y: y,
                    width: Double(box.width) * Double(sourceSize.width) / Double(content.width),
                    height: Double(box.height) * Double(sourceSize.height) / Double(content.height)
                )
            )
        }
    }

    /// Where the crop goes for an export or the preview, or nil where the
    /// whole frame is used as it is.
    ///
    /// A crop chosen by hand wins. Failing that, a shape other than the
    /// recording's own is cut around the speaker, in the content. Failing that,
    /// where bars were removed, the content itself.
    static func path(
        sourceSize: CGSize,
        framing: RecordingTakeFraming?,
        aspect: RecordingExportAspectRatio,
        samples: [FaceSample],
        keptRanges: [ClosedRange<Double>]
    ) -> ReframePath? {
        let content = contentRect(sourceSize: sourceSize, framing: framing)
        let whole = CGRect(origin: .zero, size: sourceSize)

        if let frame = framing?.manualFrame(for: aspect) {
            let crop = manualCrop(content: content, aspect: aspect, frame: frame)
            if crop != whole {
                return ReframePath(sourceSize: sourceSize, cropSize: crop.size, fixedOrigin: crop.origin)
            }
        }

        if let ratio = ExportReframe.targetRatio(for: aspect, sourceSize: content.size) {
            let planned = ExportReframePlanner.plan(
                samples: Self.samples(samples, inContent: content, sourceSize: sourceSize),
                sourceSize: content.size,
                cropSize: ExportReframe.cropSize(sourceSize: content.size, ratio: ratio),
                keptRanges: keptRanges
            )
            return planned.placed(in: content, sourceSize: sourceSize)
        }

        if content != whole {
            return ReframePath(sourceSize: sourceSize, cropSize: content.size, fixedOrigin: content.origin)
        }
        return nil
    }

    /// The part of the source the export or preview shows at a time: the crop
    /// of the path, or the whole frame.
    static func shownRect(path: ReframePath?, sourceSize: CGSize, time: Double) -> CGRect {
        path?.cropRect(atSourceTime: time) ?? CGRect(origin: .zero, size: sourceSize)
    }

    /// What a take is exported as: its size once framed. The same as the
    /// source where nothing is cropped.
    static func framedSourceSize(sourceSize: CGSize, framing: RecordingTakeFraming?) -> CGSize {
        contentRect(sourceSize: sourceSize, framing: framing).size
    }
}
