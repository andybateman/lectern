//
//  LowerThirdOverlay.swift
//  Lectern
//
//  The name caption as it goes onto a frame of the export: the panel drawn
//  once, then put over each frame with the opacity and slide of that moment.
//

import CoreImage

nonisolated struct LowerThirdOverlay {
    private let panel: CIImage
    private let configuration: LowerThirdConfiguration
    private let frameWidth: Double
    let exportDuration: Double

    /// - Parameters:
    ///   - image: The panel, as `LowerThirdRenderer` draws it.
    ///   - origin: Its bottom left corner in the frame.
    init(
        image: CGImage,
        origin: CGPoint,
        configuration: LowerThirdConfiguration,
        frameWidth: Double,
        exportDuration: Double
    ) {
        panel = CIImage(cgImage: image).transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
        self.configuration = configuration
        self.frameWidth = frameWidth
        self.exportDuration = exportDuration
    }

    /// Nil when there is nothing to show: no name, an export too short for it,
    /// or a panel that could not be drawn (`failed` says which of the last).
    static func make(
        configuration: LowerThirdConfiguration,
        frameSize: CGSize,
        captionsEnabled: Bool,
        captionPlacement: CaptionPlacement = .lower,
        captionSize: CaptionSize = .medium,
        exportDuration: Double
    ) -> (overlay: LowerThirdOverlay?, failed: Bool) {
        let name = configuration.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              LowerThirdTiming.window(for: configuration, exportDuration: exportDuration) != nil
        else {
            return (nil, false)
        }
        let layout = ExportOverlayLayout(
            frameSize: frameSize,
            captionsEnabled: captionsEnabled,
            captionPlacement: captionPlacement,
            captionSize: captionSize
        )
        guard let image = LowerThirdRenderer.image(for: configuration, layout: layout) else {
            return (nil, true)
        }
        return (
            LowerThirdOverlay(
                image: image,
                origin: layout.lowerThirdOrigin,
                configuration: configuration,
                frameWidth: Double(frameSize.width),
                exportDuration: exportDuration
            ),
            false
        )
    }

    /// `frame` with the name caption over it, as it is `seconds` into the
    /// export. The frame itself when the caption is not showing.
    func composited(over frame: CIImage, at seconds: Double) -> CIImage {
        let state = LowerThirdTiming.state(at: seconds, for: configuration, exportDuration: exportDuration)
        guard state.opacity > 0 else { return frame }

        // The picture is premultiplied, so its colour fades with its alpha.
        let opacity = CGFloat(state.opacity)
        var image = panel
        if opacity < 1 {
            image = panel.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: opacity, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: opacity, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: opacity, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)
            ])
        }
        let slide = -(1 - state.slide) * LowerThirdTiming.slideFraction * frameWidth
        return image
            .transformed(by: CGAffineTransform(translationX: CGFloat(slide), y: 0))
            .composited(over: frame)
    }
}
