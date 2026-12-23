//
//  RecordingEditOperations+Clips.swift
//  Lectern
//
//  What the editor can do to the clips played in sequence with a take, with no
//  player or window involved. Pure, so it undoes with the rest of the edit.
//  A clip's place is a point of the take (see `RecordingClipPosition`), so it
//  stays with the footage it came in front of as cuts come and go.
//

import Foundation

nonisolated extension RecordingEditOperations {
    func clip(id: UUID) -> RecordingSequenceClip? {
        clips.first { $0.id == id }
    }

    /// Adds a clip of the whole of another take's recording, or the part of it
    /// given. The clip's length is held to what the recording has.
    /// - Returns: Its ID, or nil if there is nothing of it to play.
    @discardableResult
    mutating func addClip(
        source: RecordingClipSource,
        at position: RecordingClipPosition,
        from clipStart: Double = 0,
        to clipEnd: Double? = nil
    ) -> UUID? {
        let length = source.length ?? clipEnd
        let start = max(0, clipStart)
        var end = clipEnd ?? length ?? 0
        if let length { end = min(end, length) }
        guard end - start >= RecordingSequenceClip.minimumLength - 0.000_5 else { return nil }
        let clip = RecordingSequenceClip(source: source, position: clampedPosition(position), clipStart: start, clipEnd: end)
        clips.append(clip)
        return clip.id
    }

    /// Where a place may be: a point inside the take.
    func clampedPosition(_ position: RecordingClipPosition) -> RecordingClipPosition {
        if case .before(let time) = position {
            return .before(min(max(0, time), duration))
        }
        return position
    }

    /// Plays a clip somewhere else, without changing what it plays.
    mutating func moveClip(_ id: UUID, to position: RecordingClipPosition) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[index].position = clampedPosition(position)
    }

    /// Moves one end of the part of the clip that plays, never closer to the
    /// other than the shortest length and never outside the recording.
    mutating func trimClip(_ id: UUID, edge: RecordingEditEdge, to seconds: Double) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let minimum = RecordingSequenceClip.minimumLength
        let current = clips[index]
        switch edge {
        case .start:
            clips[index].clipStart = min(max(0, seconds), current.clipEnd - minimum)
        case .end:
            var latest = Double.greatestFiniteMagnitude
            if let length = current.source.length { latest = length }
            clips[index].clipEnd = max(min(latest, seconds), current.clipStart + minimum)
        }
    }

    /// The place, in front of a stretch of the take or at either end, that puts
    /// the left edge of clip `id` nearest `output`, a time of the export.
    func clipPosition(nearestTo output: Double, moving id: UUID) -> RecordingClipPosition? {
        let map = timeMap
        guard let clip = map.clipBlocks.first(where: { $0.id == id }) else { return nil }
        // What comes after the clip is earlier by its length once it has gone.
        func landing(_ time: Double) -> Double {
            time >= clip.outputEnd - 0.000_001 ? time - clip.duration : time
        }
        var places: [(distance: Double, position: RecordingClipPosition)] = [
            (abs(output), .start),
            (abs(output - (map.outputDuration - clip.duration)), .end)
        ]
        for piece in map.pieces {
            places.append((abs(output - landing(piece.outputStart)), .before(piece.sourceStart)))
        }
        return places.min { $0.distance < $1.distance }?.position
    }

    mutating func setClipFit(_ id: UUID, to fit: RecordingClipFit) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[index].fit = fit
    }

    mutating func setClipKeepsOwnSound(_ id: UUID, to keeps: Bool) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[index].keepsOwnSound = keeps
    }

    /// Gives a clip another recording to play, from its beginning, as much of
    /// it as the clip played before, or all there is.
    mutating func changeClipSource(_ id: UUID, to source: RecordingClipSource) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let wanted = clips[index].duration
        clips[index].source = source
        clips[index].clipStart = 0
        var end = max(wanted, RecordingSequenceClip.minimumLength)
        if let length = source.length { end = min(end, max(length, RecordingSequenceClip.minimumLength)) }
        clips[index].clipEnd = end
    }

    mutating func deleteClip(_ id: UUID) {
        clips.removeAll { $0.id == id }
    }

    /// Clips as they are kept: with something to play, a place inside the take,
    /// and the part that plays inside the recording where its length is known.
    static func sanitisedClips(_ clips: [RecordingSequenceClip], duration: Double) -> [RecordingSequenceClip] {
        clips.compactMap { clip in
            var next = clip
            next.clipStart = max(0, next.clipStart)
            if let length = next.source.length {
                next.clipEnd = min(next.clipEnd, length)
            }
            guard next.clipEnd - next.clipStart >= 0.05 else { return nil }
            if case .before(let time) = next.position {
                next.position = .before(min(max(0, time), duration))
            }
            return next
        }
    }
}
