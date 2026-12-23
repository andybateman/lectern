//
//  RecordingEditorOverlayPreview.swift
//  Lectern
//
//  The logo and the pictures over the video, drawn above the preview canvas.
//  Their places come from the same function the export uses, worked out at a
//  nominal 1080 pixels on the short side and scaled, so changing the shape
//  shows where they land in a wide, a square and a tall frame. The guides draw
//  the safe area, the caption zone and the name caption's box.
//

import AppKit
import SwiftUI

struct RecordingEditorOverlayPreview: View {
    @ObservedObject var session: RecordingEditSession
    /// The size the canvas is drawn at, which has the shape of the export.
    let canvasSize: CGSize

    @State private var logo: ResolvedLogo?
    @State private var pictures: [String: CGImage] = [:]

    /// The frame the layout is worked out for, in the shape shown.
    static func nominalFrame(for shape: CGSize) -> CGSize {
        let short = max(min(shape.width, shape.height), 1)
        let scale = 1080 / short
        return CGSize(width: (shape.width * scale).rounded(), height: (shape.height * scale).rounded())
    }

    private var layout: ExportOverlayLayout {
        let settings = session.previewSettings
        return ExportOverlayLayout(
            frameSize: Self.nominalFrame(for: canvasSize),
            captionsEnabled: settings.captionsEnabled,
            captionPlacement: settings.captionPlacement,
            captionSize: settings.captionSize
        )
    }

    private var scale: CGFloat {
        canvasSize.width / max(layout.frameSize.width, 1)
    }

    /// A frame's rectangle, from the bottom left, as a place in this view.
    private func frame(for rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX * scale,
            y: canvasSize.height - rect.maxY * scale,
            width: rect.width * scale,
            height: rect.height * scale
        )
    }

    var body: some View {
        let layout = layout
        let settings = session.previewSettings
        let nameCaptionOn = settings.lowerThird != nil
        ZStack(alignment: .topLeading) {
            ForEach(shownImages(), id: \.image.id) { shown in
                if let picture = pictures[shown.image.file] {
                    let placement = ExportOverlayPlacement.image(
                        aspect: Double(picture.width) / Double(max(picture.height, 1)),
                        anchor: shown.image.anchor,
                        offsetX: shown.image.offsetX,
                        offsetY: shown.image.offsetY,
                        width: shown.image.width,
                        layout: layout
                    )
                    let place = frame(for: placement.rect)
                    Image(decorative: picture, scale: 1)
                        .resizable()
                        .opacity(shown.image.opacity * shown.opacity)
                        .frame(width: place.width, height: place.height)
                        .offset(x: place.minX, y: place.minY)
                }
            }

            if let logo {
                let placement = ExportOverlayPlacement.logo(
                    aspect: logo.aspect,
                    settings: logo.placement,
                    layout: layout,
                    captionsEnabled: settings.captionsEnabled,
                    nameCaptionEnabled: nameCaptionOn
                )
                let place = frame(for: placement.rect)
                Image(decorative: logo.image, scale: 1)
                    .resizable()
                    .opacity(logo.placement.opacity)
                    .frame(width: place.width, height: place.height)
                    .offset(x: place.minX, y: place.minY)
            }

            if session.showsOverlayGuides {
                guides(layout: layout, captionsEnabled: settings.captionsEnabled, nameCaptionOn: nameCaptionOn)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .onAppear(perform: refresh)
        .onChange(of: session.previewSettings.logo) { _, _ in refresh() }
        .onChange(of: session.edit.images) { _, _ in refresh() }
    }

    private func guides(layout: ExportOverlayLayout, captionsEnabled: Bool, nameCaptionOn: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            let safe = frame(for: layout.safeRect)
            Rectangle()
                .strokeBorder(Color.yellow.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .frame(width: safe.width, height: safe.height)
                .offset(x: safe.minX, y: safe.minY)
            if captionsEnabled {
                let zone = frame(for: layout.captionZone)
                Rectangle()
                    .fill(Color.cyan.opacity(0.18))
                    .frame(width: zone.width, height: zone.height)
                    .offset(x: zone.minX, y: zone.minY)
            }
            if nameCaptionOn {
                let box = frame(for: layout.lowerThirdMaxBox)
                Rectangle()
                    .fill(Color.green.opacity(0.18))
                    .frame(width: box.width, height: box.height)
                    .offset(x: box.minX, y: box.minY)
            }
        }
    }

    private struct ShownImage {
        var image: RecordingTimedImage
        var opacity: Double
    }

    /// The pictures showing at the playhead, with their fades.
    private func shownImages() -> [ShownImage] {
        let pieces = session.timeMap.overlayPieces
        let now = session.outputPlayheadTime
        return session.edit.images.compactMap { image in
            let runs = OverlayTiming.runs(forSource: image.span.start, to: image.span.end, in: pieces)
            guard let at = OverlayTiming.elapsed(atOutput: now, in: runs) else { return nil }
            let opacity = OverlayTiming.opacity(
                elapsed: at.elapsed, total: at.total, fadeIn: image.fadeIn, fadeOut: image.fadeOut
            )
            return opacity > 0 ? ShownImage(image: image, opacity: opacity) : nil
        }
    }

    /// Reads the logo and the pictures that are not yet read.
    private func refresh() {
        logo = nil
        if let choice = session.previewSettings.logo, case .ready(let resolved) = LogoLibrary().resolve(choice) {
            logo = resolved
        }
        for image in session.edit.images where pictures[image.file] == nil {
            if let url = session.imageURL(for: image), let picture = OverlayImageLoader.cgImage(fromPNGAt: url) {
                pictures[image.file] = picture
            }
        }
    }
}
