//
//  RecordingEditSession+Overlays.swift
//  Lectern
//
//  The editor's pictures over the video: what the timeline row shows, adding
//  one, dragging and trimming it, and deleting it. The editing itself is in
//  `RecordingEditOperations+Overlays`.
//

import AppKit
import Foundation
import UniformTypeIdentifiers

/// A timed image as the Images row draws it.
struct RecordingImageBlock: Identifiable, Equatable {
    let id: UUID
    let label: String
    /// Where it plays, one for each kept stretch it touches. Empty when its
    /// footage has all been cut out.
    let runs: [OverlayRun]
    let isMissing: Bool
    let isSelected: Bool

    var outputStart: Double? { runs.first?.output.lowerBound }
    var outputEnd: Double? { runs.last?.output.upperBound }
}

@MainActor
extension RecordingEditSession {
    var imageBlocks: [RecordingImageBlock] {
        let pieces = timeMap.overlayPieces
        return edit.images.map { image in
            RecordingImageBlock(
                id: image.id,
                label: image.label,
                runs: OverlayTiming.runs(forSource: image.span.start, to: image.span.end, in: pieces),
                isMissing: imageURL(for: image) == nil,
                isSelected: image.id == selectedImageID
            )
        }
    }

    var selectedImage: RecordingTimedImage? {
        selectedImageID.flatMap { edit.image(id: $0) }
    }

    func imageURL(for image: RecordingTimedImage) -> URL? {
        RecordingTimedImageFiles.url(
            forFile: image.file,
            recordingURL: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        )
    }

    func selectImage(_ id: UUID?) {
        pause()
        focusedHandle = nil
        clearRange()
        selectedCutawayID = nil
        selectedClipID = nil
        selectedImageID = id
        if let id, let start = imageBlocks.first(where: { $0.id == id })?.outputStart {
            seek(toSource: timeMap.sourceTime(forOutput: start))
            selectedImageID = id
        }
    }

    /// Asks for a picture, a PNG, a JPEG, an SVG or a PDF, and puts it at the playhead.
    func chooseImageToAdd() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .svg, .pdf, .image]
        panel.message = "Choose a picture to show over the video."
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addImage(from: url)
    }

    func addImage(from url: URL) {
        endInteraction()
        do {
            let stored = try RecordingTimedImageFiles.store(
                url,
                forRecordingAt: capturedOutput.outputURL,
                sessionDirectory: capturedOutput.sessionDirectory
            )
            var newID: UUID?
            let at = playheadTime
            if apply({ newID = $0.addImage(file: stored.file, label: stored.label, at: at) }), let newID {
                selectedImageID = newID
            } else {
                show("There is no room for a picture in this take.")
            }
        } catch {
            show(error.localizedDescription)
        }
    }

    /// Changes a picture's place, size, opacity or fades, as one step to undo.
    func updateImage(_ id: UUID, _ change: @escaping (inout RecordingTimedImage) -> Void) {
        if interactionOperations != nil {
            guard var next = interactionOperations else { return }
            next.updateImageLook(id, change)
            changeDuringInteraction(next)
        } else {
            apply { $0.updateImageLook(id, change) }
        }
    }

    func setImageSpan(_ id: UUID, start: Double? = nil, end: Double? = nil) {
        apply { edit in
            if let end { edit.trimImage(id, edge: .end, to: end) }
            if let start { edit.trimImage(id, edge: .start, to: start) }
        }
    }

    func duplicateSelectedImage() {
        guard let id = selectedImageID else { return }
        var copy: UUID?
        if apply({ copy = $0.duplicateImage(id) }), let copy { selectedImageID = copy }
    }

    func replaceSelectedImagePicture() {
        guard let id = selectedImageID else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .svg, .pdf, .image]
        panel.prompt = "Replace"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let stored = try RecordingTimedImageFiles.store(
                url,
                forRecordingAt: capturedOutput.outputURL,
                sessionDirectory: capturedOutput.sessionDirectory
            )
            apply { $0.replaceImagePicture(id, file: stored.file, label: stored.label) }
        } catch {
            show(error.localizedDescription)
        }
    }

    /// - Returns: Whether a picture was selected, and has gone.
    @discardableResult
    func deleteSelectedImage() -> Bool {
        guard let id = selectedImageID else { return false }
        selectedImageID = nil
        return apply { $0.deleteImage(id) }
    }

    // MARK: Dragging

    /// Moves a picture along the take by `seconds` of export time from where
    /// the drag began. The new place is worked out in the take's own seconds,
    /// so it ends up on the footage it was dropped over.
    func dragImage(_ id: UUID, byOutputSeconds seconds: Double) {
        if interactionOperations == nil { beginInteraction() }
        guard let base = interactionOperations, let image = base.image(id: id) else { return }
        let map = base.timeMap
        guard let first = OverlayTiming.runs(forSource: image.span.start, to: image.span.end, in: map.overlayPieces).first
        else { return }
        let origin = first.output.lowerBound
        let moved = min(max(0, origin + seconds), map.outputDuration)
        var next = base
        next.moveImage(id, toStart: image.span.start + (map.sourceTime(forOutput: moved) - map.sourceTime(forOutput: origin)))
        changeDuringInteraction(next)
        selectedImageID = id
    }

    /// Moves one end of a picture to a place in export time.
    func trimImage(_ id: UUID, edge: RecordingEditEdge, toOutput output: Double) {
        if interactionOperations == nil { beginInteraction() }
        guard let base = interactionOperations else { return }
        let map = base.timeMap
        var next = base
        let source = map.sourceTime(forOutput: output, preferringEarlier: edge == .end)
        next.trimImage(id, edge: edge, to: source)
        changeDuringInteraction(next)
        selectedImageID = id
    }
}
