//
//  RecordingEditOperations+Cutaways.swift
//  Lectern
//
//  What the editor can do to the cutaways of a take, with no player or window
//  involved. Pure, so it undoes with the rest of the edit. Cutaways may not
//  overlap: a move or a trim stops at the neighbour.
//

import Foundation

nonisolated extension RecordingEditOperations {
    func cutaway(id: UUID) -> RecordingCutaway? {
        cutaways.first { $0.id == id }
    }

    /// The cutaways in the order they come in the take.
    private var cutawaysInOrder: [RecordingCutaway] {
        cutaways.sorted { $0.span.start < $1.span.start }
    }

    /// The room around a cutaway: where the one before ends and the one after
    /// begins, and so how far its edges may go.
    private func room(around id: UUID?, at span: RecordingTimeSpan) -> (lower: Double, upper: Double) {
        var lower = 0.0
        var upper = duration
        for other in cutaways where other.id != id {
            if other.span.end <= span.start + 0.000_5 {
                lower = max(lower, other.span.end)
            } else if other.span.start >= span.end - 0.000_5 {
                upper = min(upper, other.span.start)
            }
        }
        return (lower, upper)
    }

    /// A cutaway starting at `time`, as long as is usual, as the clip allows
    /// and as the room before the next cutaway allows.
    /// - Returns: Its ID, or nil if the time is inside another cutaway or there
    ///   is no room for one.
    @discardableResult
    mutating func addCutaway(
        source: RecordingClipSource,
        at time: Double,
        length: Double = RecordingCutaway.defaultLength
    ) -> UUID? {
        let minimum = RecordingCutaway.minimumLength
        guard duration >= minimum else { return nil }
        let time = min(max(0, time), duration)
        guard !cutaways.contains(where: { time > $0.span.start + 0.000_5 && time < $0.span.end - 0.000_5 }) else {
            return nil
        }

        var length = min(max(length, minimum), duration)
        if let clipLength = source.length { length = min(length, max(clipLength, minimum)) }
        let around = room(around: nil, at: RecordingTimeSpan(start: time, end: time))
        // Near the end of the room the cutaway starts earlier rather than not at all.
        var start = min(time, around.upper - minimum)
        start = max(start, around.lower)
        let end = min(start + length, around.upper)
        guard end - start >= minimum - 0.000_5 else { return nil }

        let cutaway = RecordingCutaway(source: source, span: RecordingTimeSpan(start: start, end: end))
        cutaways.append(cutaway)
        return cutaway.id
    }

    /// Slides a cutaway along the take, keeping its length, and stopping at
    /// the cutaway before or after it.
    mutating func moveCutaway(_ id: UUID, toStart start: Double) {
        guard let index = cutaways.firstIndex(where: { $0.id == id }) else { return }
        let length = cutaways[index].span.duration
        let around = room(around: id, at: cutaways[index].span)
        let target = min(max(around.lower, start), max(around.lower, around.upper - length))
        cutaways[index].span.start = target
        cutaways[index].span.end = target + length
    }

    /// Moves one end of a cutaway's stretch, never closer to the other than
    /// the shortest length, never into a neighbour or out of the take, and the
    /// right end never past what is left of the clip. The left end takes the
    /// clip with it, so the picture stays with the same words.
    mutating func trimCutaway(_ id: UUID, edge: RecordingEditEdge, to time: Double) {
        guard let index = cutaways.firstIndex(where: { $0.id == id }) else { return }
        let minimum = RecordingCutaway.minimumLength
        let current = cutaways[index]
        let around = room(around: id, at: current.span)
        switch edge {
        case .start:
            // The clip cannot start before its own beginning.
            let earliest = max(around.lower, current.span.start - current.clipStart)
            let start = min(max(earliest, time), current.span.end - minimum)
            cutaways[index].clipStart = max(0, current.clipStart + start - current.span.start)
            cutaways[index].span.start = start
        case .end:
            var latest = around.upper
            if let remaining = current.clipRemaining { latest = min(latest, current.span.start + max(remaining, minimum)) }
            cutaways[index].span.end = max(min(latest, time), current.span.start + minimum)
        }
    }

    /// Where in the clip the cutaway begins, held to the clip.
    mutating func setCutawayClipStart(_ id: UUID, to seconds: Double) {
        guard let index = cutaways.firstIndex(where: { $0.id == id }) else { return }
        var latest = Double.greatestFiniteMagnitude
        if let length = cutaways[index].source.length { latest = max(0, length - cutaways[index].span.duration) }
        cutaways[index].clipStart = min(max(0, seconds), latest)
    }

    mutating func setCutawayFit(_ id: UUID, to fit: RecordingClipFit) {
        guard let index = cutaways.firstIndex(where: { $0.id == id }) else { return }
        cutaways[index].fit = fit
    }

    /// Gives a cutaway another clip. It starts at the beginning of the new
    /// clip, and is shortened if the clip is shorter than the stretch.
    mutating func changeCutawayClip(_ id: UUID, to source: RecordingClipSource) {
        guard let index = cutaways.firstIndex(where: { $0.id == id }) else { return }
        cutaways[index].source = source
        cutaways[index].clipStart = 0
        if let length = source.length {
            let shortest = RecordingCutaway.minimumLength
            let end = cutaways[index].span.start + max(length, shortest)
            cutaways[index].span.end = min(cutaways[index].span.end, end)
        }
    }

    mutating func deleteCutaway(_ id: UUID) {
        cutaways.removeAll { $0.id == id }
    }

    /// Cutaways as they are kept: inside the take, long enough to be seen, in
    /// order, and none over another. The later of two that overlap starts where
    /// the earlier ends, and goes if that leaves it too short.
    static func sanitisedCutaways(_ cutaways: [RecordingCutaway], duration: Double) -> [RecordingCutaway] {
        var kept: [RecordingCutaway] = []
        for cutaway in cutaways.sorted(by: { $0.span.start < $1.span.start }) {
            var next = cutaway
            next.clipStart = max(0, next.clipStart)
            next.span.start = min(max(0, next.span.start), duration)
            next.span.end = min(max(next.span.start, next.span.end), duration)
            if let previous = kept.last, next.span.start < previous.span.end {
                next.clipStart += previous.span.end - next.span.start
                next.span.start = previous.span.end
            }
            if next.span.duration >= 0.05 { kept.append(next) }
        }
        return kept
    }
}
