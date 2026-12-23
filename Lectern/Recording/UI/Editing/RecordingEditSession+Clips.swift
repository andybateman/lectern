//
//  RecordingEditSession+Clips.swift
//  Lectern
//
//  The editor's clips played in sequence: an intro, an outro, or another take
//  between two parts of this one. What the cut track shows, finding each clip's
//  recording, adding, moving and deleting them, the playhead inside one, and
//  what the preview shows there. The editing itself is in
//  `RecordingEditOperations+Clips`.
//

import AVFoundation
import Foundation

/// Where the playhead is, when it is inside a clip rather than the take.
struct ClipPlayhead: Equatable {
    let id: UUID
    /// Seconds into the clip as it plays.
    var offset: Double
}

/// A clip as the cut track draws it, in the time of the export.
struct RecordingClipBlock: Identifiable, Equatable {
    let id: UUID
    /// Its place in the order they were added, from 1.
    let number: Int
    let label: String
    let outputStart: Double
    let duration: Double
    /// Nil while its recording is being looked for.
    let state: CutawayClipState?
    let isSelected: Bool

    var outputEnd: Double { outputStart + duration }
    var hasProblem: Bool { state == .changed || state == .missing }
}

/// Where a clip is put: at the start, in front of the footage at the playhead,
/// or at the end.
enum RecordingClipPlacement: Hashable {
    case start
    case playhead
    case end
}

@MainActor
extension RecordingEditSession {
    var clipBlocks: [RecordingClipBlock] {
        let places = Dictionary(timeMap.clipBlocks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return edit.clips.enumerated().compactMap { index, clip in
            guard let place = places[clip.id] else { return nil }
            return RecordingClipBlock(
                id: clip.id,
                number: index + 1,
                label: clip.source.label,
                outputStart: place.outputStart,
                duration: place.duration,
                state: sequenceClipFiles[clip.id],
                isSelected: clip.id == selectedClipID
            )
        }
        .sorted { $0.outputStart < $1.outputStart }
    }

    var selectedClip: RecordingSequenceClip? {
        selectedClipID.flatMap { edit.clip(id: $0) }
    }

    /// The sound of each clip that can be played, by the number it carries in
    /// the edit as it plays.
    func sequenceClipSoundsByNumber() -> [Int: RecordingEditPreview.ClipSound] {
        var sounds: [Int: RecordingEditPreview.ClipSound] = [:]
        for (index, clip) in edit.clips.enumerated() {
            if let sound = sequenceClipSounds[clip.id] { sounds[index + 1] = sound }
        }
        return sounds
    }

    // MARK: Finding the recordings

    /// Looks for the recording of each clip, once for each.
    func refreshSequenceClips() {
        sequenceClipTask?.cancel()
        let clips = edit.clips
        guard !clips.isEmpty else {
            sequenceClipFiles = [:]
            sequenceClipSounds = [:]
            updateCutawayPreview()
            return
        }
        let project = projectURL
        sequenceClipTask = Task { [weak self] in
            var states: [UUID: CutawayClipState] = [:]
            var sounds: [UUID: RecordingEditPreview.ClipSound] = [:]
            var bySource: [String: CutawayClipState] = [:]
            var soundBySource: [String: RecordingEditPreview.ClipSound] = [:]
            for clip in clips {
                let source = clip.source
                let key = "\(source.folder)/\(source.file)/\(source.length ?? -1)"
                if let state = bySource[key] {
                    states[clip.id] = state
                    sounds[clip.id] = soundBySource[key]
                    continue
                }
                let state: CutawayClipState
                switch await source.resolve(inProject: project) {
                case .found(let url):
                    if let probe = await RecordingClipSource.probe(url), probe.isUpright {
                        state = .ready(url, size: probe.size)
                        let asset = AVURLAsset(url: url)
                        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
                        soundBySource[key] = RecordingEditPreview.ClipSound(
                            asset: asset,
                            tracks: tracks,
                            duration: probe.duration
                        )
                        sounds[clip.id] = soundBySource[key]
                    } else {
                        state = .changed
                    }
                case .changed:
                    state = .changed
                case .missing:
                    state = .missing
                }
                bySource[key] = state
                states[clip.id] = state
            }
            guard !Task.isCancelled else { return }
            self?.sequenceClipSounds = sounds
            self?.sequenceClipFiles = states
            self?.updateCutawayPreview()
        }
    }

    /// Called when the edit changes: the recordings are looked for again if a
    /// clip came or went, and the players are given the new order.
    func clipsDidChange(from before: RecordingEditOperations) {
        let changed = before.clips.map(\.id) != edit.clips.map(\.id)
            || before.clips.map(\.source) != edit.clips.map(\.source)
        if changed { refreshSequenceClips() }
        if let id = selectedClipID, edit.clip(id: id) == nil { selectedClipID = nil }
        if let playhead = clipPlayhead, edit.clip(id: playhead.id) == nil { clipPlayhead = nil }
        updateCutawayPreview()
    }

    // MARK: The playhead

    /// Puts the playhead inside a clip. The take's own time holds where the clip
    /// comes in, so what needs footage acts on the join beside it.
    func enterClip(_ block: RecordingEditTimeMap.ClipBlock, atOutput time: Double) {
        seek(toSource: timeMap.sourceTime(forOutput: block.outputStart, preferringEarlier: true))
        clipPlayhead = ClipPlayhead(id: block.id, offset: min(max(0, time - block.outputStart), block.duration))
        updateCutawayPreview()
    }

    /// Follows the players: inside a clip while the export plays one.
    func setClipPlayhead(atOutput output: Double) {
        if let block = timeMap.clipBlock(atOutput: output) {
            let next = ClipPlayhead(id: block.id, offset: output - block.outputStart)
            if clipPlayhead != next { clipPlayhead = next }
        } else if clipPlayhead != nil {
            clipPlayhead = nil
        }
        updateCutawayPreview()
    }

    // MARK: Choosing and adding

    func selectClip(_ id: UUID?) {
        pause()
        focusedHandle = nil
        clearRange()
        selectedImageID = nil
        selectedCutawayID = nil
        selectedClipID = id
        if let id, let block = timeMap.clipBlocks.first(where: { $0.id == id }) {
            enterClip(block, atOutput: block.outputStart)
            selectedClipID = id
        }
    }

    /// Where `placement` is in the take.
    private func clipPosition(for placement: RecordingClipPlacement) -> RecordingClipPosition {
        switch placement {
        case .start: return .start
        case .end: return .end
        case .playhead: return .before(playheadTime)
        }
    }

    /// Puts a recording in with the take, whole.
    func addClip(_ source: RecordingClipSource, at placement: RecordingClipPlacement) {
        endInteraction()
        var newID: UUID?
        let position = clipPosition(for: placement)
        if apply({ newID = $0.addClip(source: source, at: position) }), let newID {
            selectedImageID = nil
            selectedCutawayID = nil
            selectedClipID = newID
        } else {
            show("That recording is too short to be a clip.")
        }
    }

    func moveSelectedClip(to placement: RecordingClipPlacement) {
        guard let id = selectedClipID else { return }
        let position = clipPosition(for: placement)
        apply { $0.moveClip(id, to: position) }
    }

    /// Moves a clip to the join or end of the export nearest where its left
    /// edge was dropped, in export time, the way a drag along the track does.
    func moveClip(_ id: UUID, toNearestJoinTo output: Double) {
        endInteraction()
        guard let position = edit.clipPosition(nearestTo: output, moving: id) else { return }
        selectedClipID = id
        apply { $0.moveClip(id, to: position) }
    }

    func setClipFit(_ id: UUID, to fit: RecordingClipFit) {
        apply { $0.setClipFit(id, to: fit) }
    }

    func setClipKeepsOwnSound(_ id: UUID, to keeps: Bool) {
        apply { $0.setClipKeepsOwnSound(id, to: keeps) }
    }

    func setClipSpan(_ id: UUID, start: Double? = nil, end: Double? = nil) {
        apply { edit in
            if let end { edit.trimClip(id, edge: .end, to: end) }
            if let start { edit.trimClip(id, edge: .start, to: start) }
        }
    }

    func changeSelectedClipSource(to source: RecordingClipSource) {
        guard let id = selectedClipID else { return }
        apply { $0.changeClipSource(id, to: source) }
    }

    /// - Returns: Whether a clip was selected, and has gone.
    @discardableResult
    func deleteSelectedClip() -> Bool {
        guard let id = selectedClipID else { return false }
        selectedClipID = nil
        return apply { $0.deleteClip(id) }
    }
}
