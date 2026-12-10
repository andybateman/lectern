//
//  RecordingEditSession+Framing.swift
//  Lectern
//
//  The framing of a take made without the screen, for Review: the black bars
//  of an imported take, and the crop chosen by hand for each shape. What is
//  shown here and what is exported both come from `TakeFraming`.
//

import AVFoundation
import Foundation

extension RecordingEditSession {
    /// Only a take of the speaker alone is framed.
    var supportsFraming: Bool { capturedOutput.isCameraOnlyRecording }

    private var isImportedTake: Bool {
        RecordingImportRecord.read(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        ) != nil
    }

    /// Reads the framing kept with the take. An imported take that has none
    /// is looked at once for black bars, and the answer is kept either way.
    func loadFraming() {
        guard supportsFraming else { return }
        framing = RecordingTakeFraming.read(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        )
        guard framing == nil, isImportedTake else { return }

        isLookingForBars = true
        let url = capturedOutput.outputURL
        framingTask = Task { @MainActor [weak self] in
            let content = await BlackBarDetector.analyse(videoURL: url)
            guard !Task.isCancelled, let self else { return }
            // Only if nothing was chosen while it looked.
            if self.framing == nil {
                self.framing = RecordingTakeFraming(contentRect: content)
                self.saveFraming()
            }
            self.isLookingForBars = false
        }
    }

    func saveFraming() {
        guard let framing else { return }
        try? framing.write(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        )
    }

    // MARK: Black bars

    /// Where black bars were found, whether or not they are taken away.
    var foundBars: FramingRect? {
        guard let content = framing?.contentRect, !content.isWholePicture else { return nil }
        return content
    }

    var removesBars: Bool { framing?.removesBars ?? true }

    func setRemovesBars(_ removes: Bool) {
        guard var next = framing else { return }
        next.removesBars = removes
        framing = next
        saveFraming()
    }

    // MARK: What is shown

    /// The real picture in source pixels.
    var contentRect: CGRect {
        TakeFraming.contentRect(sourceSize: videoSize, framing: framing)
    }

    /// The size of the picture an export is made from: the real picture, with
    /// any black bars taken away.
    var framedSourceSize: CGSize {
        supportsFraming ? TakeFraming.framedSourceSize(sourceSize: videoSize, framing: framing) : videoSize
    }

    /// The crop of the shape being previewed, at the playhead's time.
    var framedPath: ReframePath? {
        guard supportsFraming else { return nil }
        return TakeFraming.path(
            sourceSize: videoSize,
            framing: framing,
            aspect: previewAspect,
            samples: faceSamples ?? [],
            keptRanges: []
        )
    }

    /// The part of the picture the preview shows now: the crop, or all of it.
    var shownRect: CGRect {
        TakeFraming.shownRect(path: framedPath, sourceSize: videoSize, time: playheadTime)
    }

    func setPreviewAspect(_ aspect: RecordingExportAspectRatio) {
        previewAspect = aspect
        findFacesIfNeeded()
    }

    /// Finds the speaker once, in the background, when the preview of a shape
    /// cuts around them. Until then the preview shows the centre.
    func findFacesIfNeeded() {
        guard supportsFraming, faceSamples == nil, !isFindingFaces,
              framing?.manualFrame(for: previewAspect) == nil,
              ExportReframe.targetRatio(for: previewAspect, sourceSize: contentRect.size) != nil
        else {
            return
        }
        isFindingFaces = true
        let url = capturedOutput.outputURL
        let length = duration
        Task { @MainActor [weak self] in
            let samples = (try? await FaceTrackAnalyzer.analyse(videoURL: url, keptRanges: [0...length])) ?? []
            guard let self else { return }
            self.faceSamples = samples
            self.isFindingFaces = false
        }
    }

    // MARK: The crop chosen by hand

    /// The crop chosen for the shape being previewed, if there is one.
    var manualFrame: ManualFrame? {
        framing?.manualFrame(for: previewAspect)
    }

    func setManualZoom(_ zoom: Double) {
        var frame = manualFrame ?? ManualFrame()
        frame.zoom = zoom
        commitManualFrame(frame)
    }

    /// Moves what is shown by a drag of the picture, as fractions of the
    /// preview's width and height.
    func dragManualFrame(byFractionX dx: Double, y dy: Double, from start: ManualFrame) {
        let moved = TakeFraming.moved(start, byDragFractionX: dx, y: dy, content: contentRect, aspect: previewAspect)
        commitManualFrame(moved)
    }

    /// The frame to start a drag from: the one chosen, or where the crop is
    /// now, so that the picture does not jump when the first drag begins.
    var frameToAdjust: ManualFrame {
        if let manualFrame { return manualFrame }
        let content = contentRect
        let shown = shownRect
        return ManualFrame(
            zoom: 1,
            centreX: Double((shown.midX - content.minX) / max(content.width, 1)),
            centreY: Double((shown.midY - content.minY) / max(content.height, 1))
        )
    }

    private func commitManualFrame(_ frame: ManualFrame) {
        var next = framing ?? RecordingTakeFraming()
        next.frames[previewAspect.rawValue] = TakeFraming.clamped(frame, content: contentRect, aspect: previewAspect)
        framing = next
    }

    /// Ends a drag or a zoom: what was set is kept with the take.
    func finishManualFrame() {
        saveFraming()
    }

    /// Back to the crop around the speaker.
    func resetManualFrame() {
        guard var next = framing, next.frames[previewAspect.rawValue] != nil else { return }
        next.frames[previewAspect.rawValue] = nil
        framing = next
        saveFraming()
        findFacesIfNeeded()
    }
}
