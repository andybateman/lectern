//
//  RecordingFrameOverlays.swift
//  Lectern
//
//  The logo and the timed images as they go onto a frame of the export. Each is
//  drawn once at its final size, then put over every frame with the opacity of
//  that moment, as the name caption is. With no logo and no image there is
//  nothing to make, and the export is as it has always been.
//

import CoreImage

nonisolated struct OverlayLayerTiming {
    var runs: [OverlayRun]
    var fadeIn: Double
    var fadeOut: Double
}

nonisolated struct RecordingFrameOverlays {
    /// A picture ready to go over a frame: placed, and drawn at its own size.
    struct Layer {
        /// In place in the frame, premultiplied, at its full opacity.
        var image: CIImage
        /// The runs it shows in, with the fades. Nil for the whole video.
        var timing: OverlayLayerTiming?
        /// Stretches of the export where it is left off: the clips played in
        /// sequence, for a logo that is not to show over them.
        var hidden: [ClosedRange<Double>] = []
    }

    /// Timed images first, then the logo, which is over them.
    let layers: [Layer]

    /// Nil when there is nothing to put on: no logo and no image.
    static func make(layers: [Layer]) -> RecordingFrameOverlays? {
        layers.isEmpty ? nil : RecordingFrameOverlays(layers: layers)
    }

    /// The timed images of an export, and what is needed to place them.
    struct TimedImages {
        var images: [RecordingTimedImage] = []
        /// The kept stretches of the take, from the render's own cuts.
        var pieces: [OverlayTimePiece] = []
        /// Where a picture's file is, nil when it is not there.
        var url: (RecordingTimedImage) -> URL? = { _ in nil }
    }

    /// What an export puts over its frames, nil when it has nothing to put.
    /// A logo or a picture that has gone, or cannot be drawn, is left off with
    /// a note. Timed images go first, so the logo is over them.
    static func make(
        settings: RecordingExportSettings,
        frameSize: CGSize,
        nameCaptionEnabled: Bool,
        library: LogoLibrary = LogoLibrary(),
        timedImages: TimedImages = TimedImages(),
        clipRanges: [ClosedRange<Double>] = [],
        notes: inout [String]
    ) -> RecordingFrameOverlays? {
        var layers: [Layer] = []
        layers += imageLayers(timedImages, settings: settings, frameSize: frameSize, notes: &notes)
        if let choice = settings.logo {
            switch library.resolve(choice) {
            case .missing(let note):
                notes.append(note)
            case .ready(let logo):
                let layout = ExportOverlayLayout(
                    frameSize: frameSize,
                    captionsEnabled: settings.captionsEnabled,
                    captionPlacement: settings.captionPlacement,
                    captionSize: settings.captionSize
                )
                if let made = logoLayer(
                    for: logo,
                    layout: layout,
                    captionsEnabled: settings.captionsEnabled,
                    nameCaptionEnabled: nameCaptionEnabled
                ) {
                    var layer = made.layer
                    // An intro or an outro carries its own mark, unless asked.
                    if !choice.showsOverClips { layer.hidden = clipRanges }
                    layers.append(layer)
                } else {
                    notes.append("The logo \"\(logo.name)\" could not be drawn, so the export has none.")
                }
            }
        }
        return make(layers: layers)
    }

    private static func imageLayers(
        _ timed: TimedImages,
        settings: RecordingExportSettings,
        frameSize: CGSize,
        notes: inout [String]
    ) -> [Layer] {
        guard !timed.images.isEmpty else { return [] }
        let layout = ExportOverlayLayout(
            frameSize: frameSize,
            captionsEnabled: settings.captionsEnabled,
            captionPlacement: settings.captionPlacement,
            captionSize: settings.captionSize
        )
        var layers: [Layer] = []
        for image in timed.images {
            let runs = OverlayTiming.runs(forSource: image.span.start, to: image.span.end, in: timed.pieces)
            // Its footage has been cut out: nothing to show, and nothing to say.
            guard !runs.isEmpty else { continue }
            guard let url = timed.url(image), let picture = OverlayImageLoader.cgImage(fromPNGAt: url) else {
                notes.append("The picture \"\(image.label)\" is missing, so the export has none of it.")
                continue
            }
            let placement = ExportOverlayPlacement.image(
                aspect: Double(picture.width) / Double(max(picture.height, 1)),
                anchor: image.anchor,
                offsetX: image.offsetX,
                offsetY: image.offsetY,
                width: image.width,
                layout: layout
            )
            guard let drawn = drawn(picture, in: placement.rect, opacity: image.opacity) else {
                notes.append("The picture \"\(image.label)\" could not be drawn, so the export has none of it.")
                continue
            }
            layers.append(Layer(
                image: drawn,
                timing: OverlayLayerTiming(runs: runs, fadeIn: image.fadeIn, fadeOut: image.fadeOut)
            ))
        }
        return layers
    }

    /// The stretches of the export where a picture is fading, which is where
    /// a still screen needs frames drawn for it to fade smoothly.
    var fadeWindows: [ClosedRange<Double>] {
        layers.flatMap { layer -> [ClosedRange<Double>] in
            guard let timing = layer.timing else { return [] }
            return RecordingFrameClock.fadeWindows(of: timing.runs, fadeIn: timing.fadeIn, fadeOut: timing.fadeOut)
        }
    }

    /// The logo drawn at its place in the frame, or nil if it cannot be drawn.
    /// - Parameter nameCaptionEnabled: Whether the export has a name caption,
    ///   which the logo keeps clear of for the whole video.
    static func logoLayer(
        for logo: ResolvedLogo,
        layout: ExportOverlayLayout,
        captionsEnabled: Bool,
        nameCaptionEnabled: Bool
    ) -> (layer: Layer, placement: OverlayPlacement)? {
        let placement = ExportOverlayPlacement.logo(
            aspect: logo.aspect,
            settings: logo.placement,
            layout: layout,
            captionsEnabled: captionsEnabled,
            nameCaptionEnabled: nameCaptionEnabled
        )
        guard let picture = drawn(logo.image, in: placement.rect, opacity: logo.placement.opacity) else { return nil }
        return (Layer(image: picture, timing: nil), placement)
    }

    /// An image drawn into `rect` of the frame, at `opacity`, as a Core Image
    /// picture the size of the frame's rectangle, placed there.
    static func drawn(_ image: CGImage, in rect: CGRect, opacity: Double) -> CIImage? {
        let width = Int(rect.width.rounded())
        let height = Int(rect.height.rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        context.setAlpha(CGFloat(min(max(opacity, 0), 1)))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let made = context.makeImage() else { return nil }
        return CIImage(cgImage: made)
            .transformed(by: CGAffineTransform(translationX: rect.minX.rounded(), y: rect.minY.rounded()))
    }

    /// `frame` with the layers over it, as it is `seconds` into the export.
    func composited(over frame: CIImage, atOutput seconds: Double) -> CIImage {
        var result = frame
        for layer in layers {
            guard let opacity = Self.opacity(of: layer, atOutput: seconds), opacity > 0 else { continue }
            var image = layer.image
            if opacity < 1 {
                // The picture is premultiplied, so its colour fades with its alpha.
                let value = CGFloat(opacity)
                image = image.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: value, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: value, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: value, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: value)
                ])
            }
            result = image.composited(over: result)
        }
        return result
    }

    /// Nil when the layer is not showing at all.
    static func opacity(of layer: Layer, atOutput seconds: Double) -> Double? {
        if layer.hidden.contains(where: { seconds >= $0.lowerBound && seconds < $0.upperBound }) { return nil }
        guard let timing = layer.timing else { return 1 }
        guard let at = OverlayTiming.elapsed(atOutput: seconds, in: timing.runs) else { return nil }
        return OverlayTiming.opacity(
            elapsed: at.elapsed,
            total: at.total,
            fadeIn: timing.fadeIn,
            fadeOut: timing.fadeOut
        )
    }
}
