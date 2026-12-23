//
//  RecordingEditSession+Cutaways.swift
//  Lectern
//
//  The editor's cutaways: what the timeline row shows, finding each clip,
//  adding one from another take or an imported video, dragging, trimming and
//  deleting, and what the preview player shows at the playhead. The editing
//  itself is in `RecordingEditOperations+Cutaways`.
//

import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Whether a cutaway's clip can be used, and what it is.
enum CutawayClipState: Equatable {
    case ready(URL, size: CGSize)
    /// A file of the same name, not the length it was.
    case changed
    case missing

    var url: URL? {
        if case .ready(let url, _) = self { return url }
        return nil
    }
}

/// The cutaway, or clip played in sequence, the preview is showing.
struct ShownCutaway: Equatable {
    let id: UUID
    let fit: RecordingClipFit
    /// A clip played in sequence takes the whole frame, bars and all.
    var coversPicture = false
}

/// A cutaway as the Cutaways row draws it.
struct RecordingCutawayBlock: Identifiable, Equatable {
    let id: UUID
    let label: String
    /// Where it plays, one for each kept stretch it touches. Empty when its
    /// footage has all been cut out.
    let runs: [OverlayRun]
    /// Nil while its clip is being looked for.
    let state: CutawayClipState?
    let isSelected: Bool

    var hasProblem: Bool { state == .changed || state == .missing }
    var outputStart: Double? { runs.first?.output.lowerBound }
    var outputEnd: Double? { runs.last?.output.upperBound }
}

@MainActor
extension RecordingEditSession {
    /// The project's folder, which holds the take folders.
    var projectURL: URL {
        capturedOutput.sessionDirectory.deletingLastPathComponent()
    }

    var cutawayBlocks: [RecordingCutawayBlock] {
        let pieces = timeMap.overlayPieces
        return edit.cutaways.map { cutaway in
            RecordingCutawayBlock(
                id: cutaway.id,
                label: cutaway.source.label,
                runs: OverlayTiming.runs(forSource: cutaway.span.start, to: cutaway.span.end, in: pieces),
                state: cutawayClips[cutaway.id],
                isSelected: cutaway.id == selectedCutawayID
            )
        }
    }

    var selectedCutaway: RecordingCutaway? {
        selectedCutawayID.flatMap { edit.cutaway(id: $0) }
    }

    // MARK: Finding the clips

    /// Looks for the clip of each cutaway, once for each clip.
    func refreshCutawayClips() {
        cutawayClipTask?.cancel()
        let cutaways = edit.cutaways
        guard !cutaways.isEmpty else {
            cutawayClips = [:]
            updateCutawayPreview()
            return
        }
        let project = projectURL
        cutawayClipTask = Task { [weak self] in
            var states: [UUID: CutawayClipState] = [:]
            var bySource: [String: CutawayClipState] = [:]
            for cutaway in cutaways {
                let source = cutaway.source
                let key = "\(source.folder)/\(source.file)/\(source.length ?? -1)"
                if let state = bySource[key] {
                    states[cutaway.id] = state
                    continue
                }
                let state: CutawayClipState
                switch await source.resolve(inProject: project) {
                case .found(let url):
                    if let probe = await RecordingClipSource.probe(url), probe.isUpright {
                        state = .ready(url, size: probe.size)
                    } else {
                        state = .changed
                    }
                case .changed:
                    state = .changed
                case .missing:
                    state = .missing
                }
                bySource[key] = state
                states[cutaway.id] = state
            }
            guard !Task.isCancelled else { return }
            self?.cutawayClips = states
            self?.updateCutawayPreview()
        }
    }

    /// Called when the edit changes: the clips are looked for again if a
    /// cutaway came or went, and the preview follows.
    func cutawaysDidChange(from before: RecordingEditOperations) {
        let changed = before.cutaways.map(\.id) != edit.cutaways.map(\.id)
            || before.cutaways.map(\.source) != edit.cutaways.map(\.source)
        if changed { refreshCutawayClips() }
        updateCutawayPreview()
    }

    // MARK: The preview

    /// Puts the clip of the cutaway at the playhead on the preview player, at
    /// the frame the export would show, and takes it away elsewhere.
    func updateCutawayPreview() {
        // Inside a clip played in sequence, the preview shows it in full.
        if let inside = clipPlayhead, let clip = edit.clip(id: inside.id) {
            guard let url = sequenceClipFiles[clip.id]?.url else {
                if shownCutaway != nil {
                    shownCutaway = nil
                    cutawayPreview.hide()
                }
                return
            }
            let shown = ShownCutaway(id: clip.id, fit: clip.fit, coversPicture: true)
            if shownCutaway != shown { shownCutaway = shown }
            cutawayPreview.show(url, at: clip.clipStart + inside.offset, playing: isPlaying && showsPlayback)
            return
        }
        guard !edit.cutaways.isEmpty else {
            if shownCutaway != nil {
                shownCutaway = nil
                cutawayPreview.hide()
            }
            return
        }
        let output = outputPlayheadTime
        let pieces = timeMap.overlayPieces
        for cutaway in edit.cutaways {
            let runs = OverlayTiming.runs(forSource: cutaway.span.start, to: cutaway.span.end, in: pieces)
            guard let at = OverlayTiming.elapsed(atOutput: output, in: runs) else { continue }
            guard let url = cutawayClips[cutaway.id]?.url else { break }
            let shown = ShownCutaway(id: cutaway.id, fit: cutaway.fit)
            if shownCutaway != shown { shownCutaway = shown }
            cutawayPreview.show(url, at: cutaway.clipStart + at.elapsed, playing: isPlaying && showsPlayback)
            return
        }
        if shownCutaway != nil {
            shownCutaway = nil
            cutawayPreview.hide()
        }
    }

    // MARK: Choosing and adding

    func selectCutaway(_ id: UUID?) {
        pause()
        focusedHandle = nil
        clearRange()
        selectedImageID = nil
        selectedClipID = nil
        selectedCutawayID = id
        if let id, let start = cutawayBlocks.first(where: { $0.id == id })?.outputStart {
            seek(toSource: timeMap.sourceTime(forOutput: start))
            selectedCutawayID = id
        }
    }

    /// Puts a clip over the take from the playhead.
    func addCutaway(_ source: RecordingClipSource) {
        endInteraction()
        var newID: UUID?
        let at = playheadTime
        if apply({ newID = $0.addCutaway(source: source, at: at) }), let newID {
            selectedImageID = nil
            selectedClipID = nil
            selectedCutawayID = newID
        } else {
            show("There is no room for a cutaway here: the playhead is inside another, or too close to it.")
        }
    }

    func changeSelectedCutawayClip(to source: RecordingClipSource) {
        guard let id = selectedCutawayID else { return }
        apply { $0.changeCutawayClip(id, to: source) }
    }

    func setCutawaySpan(_ id: UUID, start: Double? = nil, end: Double? = nil) {
        apply { edit in
            if let end { edit.trimCutaway(id, edge: .end, to: end) }
            if let start { edit.trimCutaway(id, edge: .start, to: start) }
        }
    }

    func setCutawayClipStart(_ id: UUID, to seconds: Double) {
        apply { $0.setCutawayClipStart(id, to: seconds) }
    }

    func setCutawayFit(_ id: UUID, to fit: RecordingClipFit) {
        apply { $0.setCutawayFit(id, to: fit) }
    }

    /// - Returns: Whether a cutaway was selected, and has gone.
    @discardableResult
    func deleteSelectedCutaway() -> Bool {
        guard let id = selectedCutawayID else { return false }
        selectedCutawayID = nil
        return apply { $0.deleteCutaway(id) }
    }

    // MARK: Dragging

    /// Moves a cutaway along the take by `seconds` of export time from where
    /// the drag began, worked out in the take's own seconds.
    func dragCutaway(_ id: UUID, byOutputSeconds seconds: Double) {
        if interactionOperations == nil { beginInteraction() }
        guard let base = interactionOperations, let cutaway = base.cutaway(id: id) else { return }
        let map = base.timeMap
        guard let first = OverlayTiming.runs(forSource: cutaway.span.start, to: cutaway.span.end, in: map.overlayPieces).first
        else { return }
        let origin = first.output.lowerBound
        let moved = min(max(0, origin + seconds), map.outputDuration)
        var next = base
        next.moveCutaway(id, toStart: cutaway.span.start + (map.sourceTime(forOutput: moved) - map.sourceTime(forOutput: origin)))
        changeDuringInteraction(next)
        selectedCutawayID = id
    }

    /// Moves one end of a cutaway to a place in export time.
    func trimCutaway(_ id: UUID, edge: RecordingEditEdge, toOutput output: Double) {
        if interactionOperations == nil { beginInteraction() }
        guard let base = interactionOperations else { return }
        let map = base.timeMap
        var next = base
        next.trimCutaway(id, edge: edge, to: map.sourceTime(forOutput: output, preferringEarlier: edge == .end))
        changeDuringInteraction(next)
        selectedCutawayID = id
    }

    // MARK: Other takes, and videos brought in

    /// The takes of the project that could be a clip: every one but this.
    func clipCandidates() -> [RecordingTake] {
        let folders = RecordingTakeDiscovery.takeFolderNames(in: projectURL)
        return RecordingTakeDiscovery.takes(inFolders: folders, of: projectURL, fileManager: .default)
            .filter { $0.capturedOutput.outputURL.standardizedFileURL != capturedOutput.outputURL.standardizedFileURL }
    }

    /// Brings videos in as takes of this page, and offers each to `onTake`
    /// as it arrives.
    func importClips(_ urls: [URL], onChange: @escaping () -> Void, onTake: @escaping (RecordingClipSource) -> Void) {
        let before = Set(clipCandidates().map(\.id))
        let folder = capturedOutput.sessionDirectory.lastPathComponent
        let target = RecordingImportController.Target(
            projectURL: projectURL,
            sessionName: RecordingTakeDiscovery.removingTakeFolderNumber(from: folder),
            pageTitle: RecordingExportNaming.pageTitle(
                forRecordingAt: capturedOutput.outputURL,
                sessionDirectory: capturedOutput.sessionDirectory
            ),
            scriptText: ""
        )
        clipImport.start(urls, into: target) { [weak self] in
            onChange()
            guard let self else { return }
            for take in self.clipCandidates() where !before.contains(take.id) {
                Task { @MainActor in
                    guard let probe = await RecordingClipSource.probe(take.capturedOutput.outputURL) else { return }
                    onTake(RecordingClipSource.source(of: take, length: probe.duration))
                }
            }
        }
    }

    func chooseVideoToImport(onChange: @escaping () -> Void, onTake: @escaping (RecordingClipSource) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = RecordingImportNaming.supportedExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
        panel.message = "Choose a video to show over this take."
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importClips([url], onChange: onChange, onTake: onTake)
    }
}

@MainActor
extension RecordingClipSource {
    /// A take as a clip: its folder and file name, and what to call it.
    static func source(of take: RecordingTake, length: Double?) -> RecordingClipSource {
        let page = pageName(ofFolder: take.sessionDirectoryName)
        let when = take.createdAt.map { $0.formatted(date: .abbreviated, time: .shortened) }
        return RecordingClipSource(
            folder: take.sessionDirectoryName,
            file: take.capturedOutput.outputURL.lastPathComponent,
            label: when.map { "\(page), \($0)" } ?? page,
            length: length
        )
    }
}
