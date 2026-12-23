import AppKit
import AVFoundation
import SwiftUI

struct RecordingEditorPreviewCanvas: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    @State private var dragStartFrame: RecordingEditNormalizedRect?
    @State private var resizeStartFrame: RecordingEditNormalizedRect?
    @State private var isCameraFrameSelected = false
    /// The crop and the zoom a drag or a pinch of the picture began from.
    @State private var reframeStart: ManualFrame?
    @State private var zoomStart: Double?

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private enum CameraResizeCorner: CaseIterable, Identifiable {
        case topLeft
        case topRight
        case bottomLeft
        case bottomRight

        var id: Self { self }
    }

    var body: some View {
        GeometryReader { geometry in
            // The shape that will be exported, which is the crop's, not the file's.
            let shownSize = session.supportsFraming ? session.shownRect.size : session.videoSize
            let fittedSize = aspectFit(shownSize, in: geometry.size)

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black)
                    .onTapGesture {
                        isCameraFrameSelected = false
                    }

                if let cut = session.shownCut {
                    ZStack {
                        switch cut.layoutMode {
                        case .cameraFullScreen:
                            if session.hasCamera {
                                cameraLayer
                            } else {
                                unavailableCameraView
                            }
                        case .screenFullScreen:
                            screenLayer(viewport: fittedSize)
                                .overlay { reframeSurface(viewport: fittedSize) }
                        case .screenWithCamera:
                            screenLayer(viewport: fittedSize)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    isCameraFrameSelected = false
                                }
                            if session.hasCamera {
                                draggableCameraOverlay(cut: cut, canvasSize: fittedSize)
                            }
                        }
                    }
                    .frame(width: fittedSize.width, height: fittedSize.height)
                    .overlay { RecordingEditorCutawayPreview(session: session) }
                    .overlay { RecordingEditorOverlayPreview(session: session, canvasSize: fittedSize) }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10))
                    }
                }
            }
            .frame(width: fittedSize.width, height: fittedSize.height)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: session.shownCut?.id) { _, _ in
            isCameraFrameSelected = false
        }
    }

    /// The picture of the take. Where it is cropped, the player is drawn larger
    /// than the canvas and moved, so that the crop fills the canvas and the
    /// rest is clipped away: no second decode.
    @ViewBuilder
    private func screenLayer(viewport: CGSize) -> some View {
        let player = RecordingPlayerLayerView(
            player: session.screenPlayer,
            playbackPlayer: session.playbackScreenPlayer,
            showsPlayback: session.showsPlayback,
            gravity: .resizeAspect
        )
        if session.supportsFraming, session.framedPath != nil {
            let shown = session.shownRect
            let full = session.videoSize
            let scaleX = viewport.width / max(shown.width, 1)
            let scaleY = viewport.height / max(shown.height, 1)
            player
                .frame(width: full.width * scaleX, height: full.height * scaleY, alignment: .topLeading)
                .offset(x: -shown.minX * scaleX, y: -shown.minY * scaleY)
                .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
                .clipped()
        } else {
            player
        }
    }

    /// While reframing: drag the picture to move it, pinch to zoom. The crop
    /// is clamped by `TakeFraming`, so no black edge can be dragged into view.
    @ViewBuilder
    private func reframeSurface(viewport: CGSize) -> some View {
        if session.supportsFraming, session.isReframing {
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    Text(t("Drag to move the picture. Pinch or use Zoom to zoom."))
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                        .foregroundStyle(.white)
                        .padding(8)
                        .allowsHitTesting(false)
                }
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if reframeStart == nil { reframeStart = session.frameToAdjust }
                            guard let start = reframeStart else { return }
                            let content = session.contentRect
                            let shown = session.shownRect
                            // The picture follows the pointer, so the crop goes the other way.
                            session.dragManualFrame(
                                byFractionX: Double(value.translation.width / max(viewport.width, 1))
                                    * Double(shown.width / max(content.width, 1)),
                                y: Double(value.translation.height / max(viewport.height, 1))
                                    * Double(shown.height / max(content.height, 1)),
                                from: start
                            )
                        }
                        .onEnded { _ in
                            reframeStart = nil
                            session.finishManualFrame()
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            if zoomStart == nil { zoomStart = session.frameToAdjust.zoom }
                            guard let start = zoomStart else { return }
                            session.setManualZoom(start * Double(value.magnification))
                        }
                        .onEnded { _ in
                            zoomStart = nil
                            session.finishManualFrame()
                        }
                )
        }
    }

    private var cameraLayer: some View {
        RecordingPlayerLayerView(
            player: session.cameraPlayer,
            playbackPlayer: session.playbackCameraPlayer,
            showsPlayback: session.showsPlayback,
            gravity: .resizeAspectFill
        )
    }

    private var unavailableCameraView: some View {
        VStack(spacing: 8) {
            Image(systemName: "video.slash")
                .font(.system(size: 32, weight: .semibold))
            Text(t("No camera track was recorded."))
                .font(.subheadline)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func draggableCameraOverlay(cut: RecordingEditCut, canvasSize: CGSize) -> some View {
        let frame = cut.cameraFrame.clamped()
        let width = max(44, canvasSize.width * CGFloat(frame.width))
        let height = max(44, canvasSize.height * CGFloat(frame.height))
        let x = canvasSize.width * CGFloat(frame.x) + width / 2
        let y = canvasSize.height * CGFloat(frame.y) + height / 2

        return ZStack {
            RecordingCameraPreviewSurface(shape: cut.cameraShape) { cameraLayer }
                .contentShape(Rectangle())
                .gesture(cameraMoveGesture(of: cut.id, startingFrom: frame, canvasSize: canvasSize))

            if isCameraFrameSelected {
                ForEach(CameraResizeCorner.allCases) { corner in
                    cameraResizeHandle
                        .position(cameraResizeHandlePosition(corner: corner, width: width, height: height))
                        .gesture(cameraResizeGesture(of: cut.id, startingFrom: frame, canvasSize: canvasSize, corner: corner))
                }
            }
        }
        .frame(width: width, height: height)
        .position(x: x, y: y)
        .onTapGesture {
            isCameraFrameSelected = true
        }
        .help(t("Camera frame: drag to move it, click to resize it"))
        .accessibilityLabel(t("Camera Frame"))
    }

    private var cameraResizeHandle: some View {
        Circle()
            .fill(.black.opacity(0.54))
            .frame(width: 18, height: 18)
            .overlay {
                Circle()
                    .strokeBorder(.white.opacity(0.90), lineWidth: 1.5)
            }
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            .padding(5)
            .contentShape(Rectangle())
            .help(t("Resize camera frame: drag a corner"))
    }

    private func cameraResizeHandlePosition(
        corner: CameraResizeCorner,
        width: CGFloat,
        height: CGFloat
    ) -> CGPoint {
        switch corner {
        case .topLeft:
            return CGPoint(x: 0, y: 0)
        case .topRight:
            return CGPoint(x: width, y: 0)
        case .bottomLeft:
            return CGPoint(x: 0, y: height)
        case .bottomRight:
            return CGPoint(x: width, y: height)
        }
    }

    private func cameraMoveGesture(
        of cutID: UUID,
        startingFrom frame: RecordingEditNormalizedRect,
        canvasSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragStartFrame == nil {
                    session.beginInteraction()
                    dragStartFrame = frame
                    isCameraFrameSelected = true
                }
                guard var next = dragStartFrame else { return }
                next.x += Double(value.translation.width / max(canvasSize.width, 1))
                next.y += Double(value.translation.height / max(canvasSize.height, 1))
                next.clamp()
                session.updateLook(of: cutID) { cut in
                    cut.cameraFrame = next
                }
            }
            .onEnded { _ in
                session.endInteraction()
                dragStartFrame = nil
            }
    }

    private func cameraResizeGesture(
        of cutID: UUID,
        startingFrom frame: RecordingEditNormalizedRect,
        canvasSize: CGSize,
        corner: CameraResizeCorner
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if resizeStartFrame == nil {
                    session.beginInteraction()
                    resizeStartFrame = frame
                    isCameraFrameSelected = true
                }
                guard let base = resizeStartFrame else { return }

                let next = resizedCameraFrame(
                    from: base,
                    translation: value.translation,
                    canvasSize: canvasSize,
                    corner: corner
                )
                session.updateLook(of: cutID) { cut in
                    cut.cameraFrame = next
                }
            }
            .onEnded { _ in
                session.endInteraction()
                resizeStartFrame = nil
            }
    }

    private func resizedCameraFrame(
        from base: RecordingEditNormalizedRect,
        translation: CGSize,
        canvasSize: CGSize,
        corner: CameraResizeCorner
    ) -> RecordingEditNormalizedRect {
        let dx = Double(translation.width / max(canvasSize.width, 1))
        let dy = Double(translation.height / max(canvasSize.height, 1))
        let minimumSize = 0.08

        var left = base.x
        var top = base.y
        var right = base.x + base.width
        var bottom = base.y + base.height

        switch corner {
        case .topLeft:
            left = min(max(left + dx, 0), right - minimumSize)
            top = min(max(top + dy, 0), bottom - minimumSize)
        case .topRight:
            right = max(min(right + dx, 1), left + minimumSize)
            top = min(max(top + dy, 0), bottom - minimumSize)
        case .bottomLeft:
            left = min(max(left + dx, 0), right - minimumSize)
            bottom = max(min(bottom + dy, 1), top + minimumSize)
        case .bottomRight:
            right = max(min(right + dx, 1), left + minimumSize)
            bottom = max(min(bottom + dy, 1), top + minimumSize)
        }

        var next = RecordingEditNormalizedRect(
            x: left,
            y: top,
            width: right - left,
            height: bottom - top
        )
        next.clamp()
        return next
    }

    private func aspectFit(_ sourceSize: CGSize, in containerSize: CGSize) -> CGSize {
        let sourceAspect = sourceSize.width / max(sourceSize.height, 1)
        let containerAspect = containerSize.width / max(containerSize.height, 1)

        if sourceAspect > containerAspect {
            let width = containerSize.width
            return CGSize(width: width, height: width / sourceAspect)
        }

        let height = containerSize.height
        return CGSize(width: height * sourceAspect, height: height)
    }
}

struct RecordingCameraPreviewSurface<Content: View>: View {
    let shape: CameraOverlayShape
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch shape {
        case .circle:
            surface
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 2))
        case .roundedSquare, .roundedBox:
            surface
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.85), lineWidth: 2))
        }
    }

    private var surface: some View {
        content()
            .background(Color.black)
    }
}

/// Two layers: the recording under the playhead and, while playing, the edit.
/// Each has its own player, so changing over shows no gap.
struct RecordingPlayerLayerView: NSViewRepresentable {
    let player: AVPlayer?
    let playbackPlayer: AVPlayer?
    let showsPlayback: Bool
    let gravity: AVLayerVideoGravity

    func makeNSView(context: Context) -> RecordingPlayerLayerHostView {
        let view = RecordingPlayerLayerHostView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: RecordingPlayerLayerHostView, context: Context) {
        nsView.playerLayer.player = player
        nsView.playerLayer.videoGravity = gravity
        nsView.playbackLayer.player = playbackPlayer
        nsView.playbackLayer.videoGravity = gravity

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        nsView.playerLayer.opacity = showsPlayback ? 0 : 1
        nsView.playbackLayer.opacity = showsPlayback ? 1 : 0
        CATransaction.commit()
    }
}

final class RecordingPlayerLayerHostView: NSView {
    let playerLayer = AVPlayerLayer()
    let playbackLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(playerLayer)
        layer?.addSublayer(playbackLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
        playbackLayer.frame = bounds
    }
}
