//
//  RecordingEditOperations.swift
//  Lectern
//
//  What the editor can do to a take, with no player or window involved. Splits,
//  trims and merges move cuts; deleting adds a removal, so the footage can be
//  given back. Times are seconds of the raw recording.
//

import Foundation

nonisolated enum RecordingEditEdge: Equatable, Sendable {
    case start
    case end
}

/// Why an operation did nothing.
nonisolated enum RecordingEditRefusal: Error, Equatable, Sendable {
    case tooCloseToEdge
    case outsideFootage
    case nothingSelected
    case nothingWouldBeLeft
    case noNeighbour
    case outOfOrder

    var message: String {
        switch self {
        case .tooCloseToEdge: return "Too close to the edge of a cut to split."
        case .outsideFootage: return "There is nothing there to edit."
        case .nothingSelected: return "Nothing is selected."
        case .nothingWouldBeLeft: return "Something has to be left. Use Delete Recording to remove the take."
        case .noNeighbour: return "There is no other cut to merge with."
        case .outOfOrder: return "Cuts that have been moved cannot be merged. Put them back in order first."
        }
    }
}

nonisolated struct RecordingEditOperations: Equatable, Sendable {
    /// The shortest piece a split or a trim leaves.
    static let minimumLength = RecordingEditDecision.minimumKeptDuration

    private(set) var cuts: [RecordingEditCut]
    private(set) var removals: [RecordingEditRemoval]
    /// The IDs of the cuts in the order they play, nil for the order of the
    /// recording. See `RecordingEditOrder`.
    private(set) var order: [UUID]?
    /// Pictures over the video: see `RecordingEditOperations+Overlays`.
    var images: [RecordingTimedImage]
    var cutaways: [RecordingCutaway]
    /// Clips played in sequence with the take: see `RecordingEditOperations+Clips`.
    var clips: [RecordingSequenceClip]
    let duration: Double
    let hasCamera: Bool
    let grid: RecordingEditFrameGrid

    /// - Parameter wholeTake: Used when the decision holds nothing usable.
    init(
        decision: RecordingEditDecision,
        wholeTake: RecordingEditCut,
        hasCamera: Bool,
        grid: RecordingEditFrameGrid
    ) {
        self.duration = max(grid.duration, 0.1)
        self.hasCamera = hasCamera
        self.grid = grid

        // Saved times are kept as they are: only what is edited moves to a frame.
        var cleaned = RecordingEditDecision.sanitisedCuts(decision.cuts, duration: duration)
        if cleaned.isEmpty {
            cleaned = [wholeTake]
        }
        for index in cleaned.indices {
            if cleaned[index].layoutMode.requiresCamera && !hasCamera {
                cleaned[index].layoutMode = .screenFullScreen
            }
            cleaned[index].cameraFrame = cleaned[index].cameraFrame.clamped()
        }
        cuts = RecordingEditDecision.numberedCuts(cleaned)

        removals = decision.removals.compactMap { removal in
            var next = removal
            next.startTime = min(max(0, next.startTime), max(grid.duration, 0.1))
            next.endTime = min(max(0, next.endTime), max(grid.duration, 0.1))
            return next.endTime > next.startTime ? next : nil
        }
        order = RecordingEditOrder.normalised(decision.order, cuts: cuts)
        images = Self.sanitisedImages(decision.images, duration: max(grid.duration, 0.1))
        cutaways = Self.sanitisedCutaways(decision.cutaways, duration: max(grid.duration, 0.1))
        clips = Self.sanitisedClips(decision.clips, duration: max(grid.duration, 0.1))
        if pieces.isEmpty {
            removals = []
        }
    }

    /// What is saved and exported.
    var decision: RecordingEditDecision {
        RecordingEditDecision(
            cuts: cuts,
            removals: removals,
            order: order,
            images: images,
            cutaways: cutaways,
            clips: clips
        )
    }

    /// What is kept: see `RecordingEditDecision.keptPieces`.
    var pieces: [RecordingEditCut] {
        decision.keptPieces()
    }

    var timeMap: RecordingEditTimeMap {
        RecordingEditTimeMap(kept: pieces, insertions: clips.insertions)
    }

    /// The cuts that still show something, in order.
    var visibleCutIDs: [UUID] {
        var seen = Set<UUID>()
        return pieces.map(\.id).filter { seen.insert($0).inserted }
    }

    func cut(id: UUID) -> RecordingEditCut? {
        cuts.first { $0.id == id }
    }

    /// From the first to the last of a cut that is kept.
    func keptRange(of id: UUID) -> (start: Double, end: Double)? {
        let own = pieces.filter { $0.id == id }
        guard let first = own.first, let last = own.last else { return nil }
        return (first.startTime, last.endTime)
    }

    /// Changes how a cut looks. Its times are left alone.
    mutating func updateLook(of id: UUID, _ change: (inout RecordingEditCut) -> Void) {
        guard let index = cuts.firstIndex(where: { $0.id == id }) else { return }
        var next = cuts[index]
        change(&next)
        next.id = cuts[index].id
        next.number = cuts[index].number
        next.startTime = cuts[index].startTime
        next.endTime = cuts[index].endTime
        if next.layoutMode.requiresCamera && !hasCamera {
            next.layoutMode = .screenFullScreen
        }
        next.cameraFrame = next.cameraFrame.clamped()
        cuts[index] = next
    }

    /// Takes a new set of removals, as worked out by `RecordingTidyUp`.
    mutating func replaceRemovals(_ next: [RecordingEditRemoval]) throws {
        guard next != removals else { return }
        guard !RecordingEditDecision(cuts: cuts, removals: next, order: order).keptPieces().isEmpty else {
            throw RecordingEditRefusal.nothingWouldBeLeft
        }
        removals = next
    }

    // MARK: Split and merge

    /// Divides the cut at a time. Both halves keep its look.
    /// - Returns: The ID of the second half.
    @discardableResult
    mutating func split(at time: Double) throws -> UUID {
        let kept = pieces
        let time = grid.snap(time)
        let minimum = Self.minimumLength - 0.0005

        // Where footage has been removed from the middle of a cut, the join is
        // a place to divide it.
        if let join = kept.indices.dropFirst().first(where: {
            kept[$0].id == kept[$0 - 1].id
                && time >= kept[$0 - 1].endTime - 0.0005
                && time <= kept[$0].startTime + 0.0005
        }) {
            return divide(kept[join].id, at: kept[join].startTime)
        }

        guard let piece = kept.last(where: { time >= $0.startTime && time <= $0.endTime }) else {
            throw RecordingEditRefusal.outsideFootage
        }
        guard time - piece.startTime >= minimum, piece.endTime - time >= minimum else {
            throw RecordingEditRefusal.tooCloseToEdge
        }
        return divide(piece.id, at: time)
    }

    private mutating func divide(_ id: UUID, at time: Double) -> UUID {
        guard let index = cuts.firstIndex(where: { $0.id == id }) else { return id }
        var second = cuts[index]
        second.id = UUID()
        second.number = (cuts.compactMap(\.number).max() ?? 0) + 1
        second.startTime = time
        cuts[index].endTime = time
        cuts.insert(second, at: index + 1)
        // The second half plays straight after the first, wherever that is.
        if var arranged = order, let place = arranged.firstIndex(of: id) {
            arranged.insert(second.id, at: place + 1)
            order = RecordingEditOrder.normalised(arranged, cuts: cuts)
        }
        return second.id
    }

    var canMerge: Bool {
        visibleCutIDs.count > 1
    }

    /// Joins a cut to the one before it, or after it if it is the first. They
    /// take the look of the earlier one. Footage left out between them stays
    /// out.
    /// - Returns: The ID of the cut that remains.
    @discardableResult
    mutating func merge(_ id: UUID) throws -> UUID {
        let visible = visibleCutIDs
        guard let position = visible.firstIndex(of: id) else { throw RecordingEditRefusal.nothingSelected }
        guard visible.count > 1 else { throw RecordingEditRefusal.noNeighbour }

        let firstID = position > 0 ? visible[position - 1] : id
        let secondID = position > 0 ? id : visible[position + 1]
        guard let first = cuts.firstIndex(where: { $0.id == firstID }),
              let second = cuts.firstIndex(where: { $0.id == secondID })
        else {
            throw RecordingEditRefusal.noNeighbour
        }
        // Joined cuts have to follow one another in the recording too, with no
        // other cut that shows something between them.
        guard first < second,
              !cuts[(first + 1)..<second].contains(where: { visible.contains($0.id) })
        else {
            throw RecordingEditRefusal.outOfOrder
        }

        let gapStart = cuts[first].endTime
        let gapEnd = cuts[second].startTime
        cuts[first].endTime = cuts[second].endTime
        cuts.removeSubrange((first + 1)...second)
        order = RecordingEditOrder.normalised(order, cuts: cuts)
        if gapEnd - gapStart > RecordingEditTimeMap.skipTolerance {
            removals = Self.adding(gapStart, gapEnd, to: removals)
        }
        return firstID
    }

    // MARK: Trim

    /// Moves the start or end of a cut, no further than the footage kept by its
    /// neighbour and never so far that less than `minimumLength` remains.
    /// Moving outwards brings back what was removed.
    mutating func trim(_ id: UUID, edge: RecordingEditEdge, to time: Double) {
        // Neighbours are those in the recording, wherever the edit plays them.
        let kept = pieces.sorted { $0.startTime < $1.startTime }
        guard let firstIndex = kept.firstIndex(where: { $0.id == id }),
              let lastIndex = kept.lastIndex(where: { $0.id == id }),
              let index = cuts.firstIndex(where: { $0.id == id })
        else {
            return
        }

        switch edge {
        case .start:
            let first = kept[firstIndex]
            let lowest = firstIndex > 0 ? kept[firstIndex - 1].endTime : 0
            let highest = first.endTime - Self.minimumLength
            guard highest >= lowest else { return }
            let target = min(max(grid.snap(time), lowest), highest)
            if target < first.startTime {
                restoreRemovals(target, first.startTime)
            }
            cuts[index].startTime = target
        case .end:
            let last = kept[lastIndex]
            let lowest = last.startTime + Self.minimumLength
            let highest = lastIndex + 1 < kept.count ? kept[lastIndex + 1].startTime : duration
            guard highest >= lowest else { return }
            let target = min(max(grid.snap(time), lowest), highest)
            if target > last.endTime {
                restoreRemovals(last.endTime, target)
            }
            cuts[index].endTime = target
        }
        clipOtherCuts(around: id)
    }

    /// Cuts never overlap: the others give way to the one just moved.
    private mutating func clipOtherCuts(around id: UUID) {
        guard let moved = cut(id: id) else { return }
        cuts = cuts.compactMap { cut in
            guard cut.id != id, cut.startTime < moved.endTime, cut.endTime > moved.startTime else { return cut }
            var next = cut
            if next.startTime < moved.startTime {
                next.endTime = moved.startTime
            } else {
                next.startTime = moved.endTime
            }
            return next.endTime - next.startTime > 0.05 ? next : nil
        }
        .sorted { $0.startTime < $1.startTime }
        order = RecordingEditOrder.normalised(order, cuts: cuts)
    }

    // MARK: Move

    /// Whether there is another cut to move this one past.
    var canMove: Bool {
        visibleCutIDs.count > 1
    }

    /// Where a cut plays among the others that show something, counting from 0.
    func position(of id: UUID) -> Int? {
        visibleCutIDs.firstIndex(of: id)
    }

    /// Plays a cut at another place. Nothing of it changes but when it plays,
    /// so its trims, removals and layout go with it.
    ///
    /// - Parameter position: Among the other cuts that show something, from 0
    ///   for first to their count for last.
    mutating func moveCut(_ id: UUID, toPosition position: Int) throws {
        let shown = visibleCutIDs
        guard shown.contains(id) else { throw RecordingEditRefusal.nothingSelected }
        guard shown.count > 1 else { throw RecordingEditRefusal.noNeighbour }

        let all = order ?? cuts.map(\.id)
        guard let moved = RecordingEditOrder.moving(id, toPosition: position, shown: shown, all: all) else {
            throw RecordingEditRefusal.nothingSelected
        }
        // Where cuts that show nothing are does not matter: if the rest play in
        // the order of the recording, nothing has been moved.
        let inRecording = cuts.map(\.id).filter { shown.contains($0) }
        order = moved.filter { shown.contains($0) } == inRecording
            ? nil
            : RecordingEditOrder.normalised(moved, cuts: cuts)
    }

    /// One place earlier or later.
    mutating func moveCut(_ id: UUID, by places: Int) throws {
        guard let current = position(of: id) else { throw RecordingEditRefusal.nothingSelected }
        try moveCut(id, toPosition: current + places)
    }

    // MARK: Proposed cuts

    /// Adds the cuts proposed for marks that have none yet. One that is there
    /// already, switched on or off, is the user's and is left as it is.
    mutating func propose(_ proposals: [RecordingEditRemoval]) {
        let known = Set(removals.compactMap(\.markID))
        for var removal in proposals {
            guard let mark = removal.markID, !known.contains(mark) else { continue }
            if removal.isEnabled, !wouldLeaveSomething(removals + [removal]) {
                removal.isEnabled = false
            }
            removals.append(removal)
        }
        removals.sort { $0.startTime < $1.startTime }
    }

    /// Puts the retakes found in place of those found before. A retake the user
    /// has switched or changed is kept as it is.
    mutating func replaceRetakes(_ proposals: [RecordingEditRemoval]) {
        removals.removeAll { $0.reason == .retake && !$0.isUserAdjusted }
        for var removal in proposals where removal.reason == .retake {
            if removal.isEnabled, !wouldLeaveSomething(removals + [removal]) {
                removal.isEnabled = false
            }
            removals.append(removal)
        }
        removals.sort { $0.startTime < $1.startTime }
    }

    /// Takes every retake out of the list, switched on or off.
    mutating func removeRetakes() {
        removals.removeAll { $0.reason == .retake }
    }

    /// Switches a removal on, or off to keep its footage.
    mutating func setRemoval(_ id: UUID, enabled: Bool) throws {
        guard let index = removals.firstIndex(where: { $0.id == id }) else {
            throw RecordingEditRefusal.nothingSelected
        }
        var next = removals
        next[index].isEnabled = enabled
        next[index].isUserAdjusted = true
        guard wouldLeaveSomething(next) else { throw RecordingEditRefusal.nothingWouldBeLeft }
        removals = next
    }

    private func wouldLeaveSomething(_ removals: [RecordingEditRemoval]) -> Bool {
        !RecordingEditDecision(cuts: cuts, removals: removals, order: order).keptPieces().isEmpty
    }

    // MARK: Delete and restore

    /// Leaves a stretch out. What follows moves up in the export.
    mutating func delete(from start: Double, to end: Double) throws {
        let lower = grid.snap(min(start, end))
        let upper = grid.snap(max(start, end))
        guard upper - lower > RecordingEditTimeMap.skipTolerance else {
            throw RecordingEditRefusal.nothingSelected
        }
        try remove(lower, upper)
    }

    /// Leaves out a whole cut.
    mutating func delete(_ id: UUID) throws {
        guard let range = keptRange(of: id) else { throw RecordingEditRefusal.nothingSelected }
        try remove(range.start, range.end)
    }

    private mutating func remove(_ start: Double, _ end: Double) throws {
        guard pieces.contains(where: { $0.startTime < end && $0.endTime > start }) else {
            throw RecordingEditRefusal.outsideFootage
        }
        let next = Self.adding(start, end, to: removals)
        guard wouldLeaveSomething(next) else {
            throw RecordingEditRefusal.nothingWouldBeLeft
        }
        removals = next
    }

    /// Gives back everything left out between two kept pieces.
    mutating func restore(from start: Double, to end: Double) {
        guard end > start else { return }
        restoreRemovals(start, end)

        // What no cut covers goes to the cut before it.
        for index in cuts.indices {
            let following = index + 1 < cuts.count ? cuts[index + 1].startTime : duration
            let reach = min(following, end)
            if cuts[index].endTime >= start - 0.0005, cuts[index].endTime < reach {
                cuts[index].endTime = reach
            }
        }
    }

    /// Takes a stretch out of the removals. One that was proposed rather than
    /// made by hand is switched off if all of it is wanted, so that it is not
    /// proposed again.
    private mutating func restoreRemovals(_ start: Double, _ end: Double) {
        removals = removals.flatMap { removal -> [RecordingEditRemoval] in
            guard removal.isEnabled, removal.startTime < end + 0.0005, removal.endTime > start - 0.0005 else {
                return [removal]
            }
            let coversAll = start <= removal.startTime + 0.0005 && end >= removal.endTime - 0.0005
            if coversAll {
                guard removal.reason != .manual else { return [] }
                var off = removal
                off.isEnabled = false
                off.isUserAdjusted = true
                return [off]
            }

            var parts: [RecordingEditRemoval] = []
            if removal.startTime < start - 0.0005 {
                var head = removal
                head.endTime = start
                head.isUserAdjusted = true
                parts.append(head)
            }
            if removal.endTime > end + 0.0005 {
                var tail = removal
                tail.id = parts.isEmpty ? removal.id : UUID()
                tail.startTime = end
                tail.isUserAdjusted = true
                parts.append(tail)
            }
            return parts
        }
    }

    /// A removal made by hand, taking in any others made by hand that it meets.
    private static func adding(
        _ start: Double,
        _ end: Double,
        to removals: [RecordingEditRemoval]
    ) -> [RecordingEditRemoval] {
        var lower = start
        var upper = end
        var others: [RecordingEditRemoval] = []
        for removal in removals.sorted(by: { $0.startTime < $1.startTime }) {
            if removal.reason == .manual, removal.isEnabled,
               removal.startTime <= upper + 0.001, removal.endTime >= lower - 0.001 {
                lower = min(lower, removal.startTime)
                upper = max(upper, removal.endTime)
            } else {
                others.append(removal)
            }
        }
        others.append(RecordingEditRemoval(startTime: lower, endTime: upper))
        return others.sorted { $0.startTime < $1.startTime }
    }
}
