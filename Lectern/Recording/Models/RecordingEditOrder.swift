//
//  RecordingEditOrder.swift
//  Lectern
//
//  The order in which an edit plays its cuts. Cuts are always kept in the order
//  of the recording and never overlap; moving one only changes this list, so
//  trims, splits and removals go on working in the times of the recording.
//

import Foundation

nonisolated enum RecordingEditOrder {
    /// The cut IDs in the order they play: `order` as far as it goes, with any
    /// cut it leaves out put after the cut that comes before it in the
    /// recording. Nil when that is the order of the recording.
    ///
    /// - Parameter cuts: In the order of the recording.
    static func normalised(_ order: [UUID]?, cuts: [RecordingEditCut]) -> [UUID]? {
        guard let order, !order.isEmpty else { return nil }

        let known = Set(cuts.map(\.id))
        var seen = Set<UUID>()
        var result = order.filter { known.contains($0) && seen.insert($0).inserted }

        for (index, cut) in cuts.enumerated() where !seen.contains(cut.id) {
            let before = cuts[..<index].reversed().compactMap { cut in result.firstIndex(of: cut.id) }.first
            result.insert(cut.id, at: before.map { $0 + 1 } ?? 0)
            seen.insert(cut.id)
        }
        return result == cuts.map(\.id) ? nil : result
    }

    /// Pieces, or whole cuts, put in the order they play. Those of one cut stay
    /// together and in the order of the recording.
    ///
    /// - Parameters:
    ///   - pieces: In the order of the recording.
    ///   - cuts: As given to `normalised`.
    static func arranged(
        _ pieces: [RecordingEditCut],
        by order: [UUID]?,
        cuts: [RecordingEditCut]
    ) -> [RecordingEditCut] {
        guard let order = normalised(order, cuts: cuts) else { return pieces }
        var byCut: [UUID: [RecordingEditCut]] = [:]
        for piece in pieces {
            byCut[piece.id, default: []].append(piece)
        }
        return order.flatMap { byCut[$0] ?? [] }
    }

    /// Where `id` plays among the cuts that show something, once it is taken
    /// out of the list: so the place to move it to is any number from 0 to the
    /// count of the others.
    ///
    /// - Parameters:
    ///   - shown: The cut IDs that show something, in the order they play.
    ///   - all: Every cut ID, in the order they play.
    /// - Returns: The full order with `id` moved, nil if it is not shown.
    static func moving(_ id: UUID, toPosition position: Int, shown: [UUID], all: [UUID]) -> [UUID]? {
        guard shown.contains(id) else { return nil }
        let others = shown.filter { $0 != id }
        var result = all.filter { $0 != id }
        let target = min(max(position, 0), others.count)

        if target >= others.count {
            // After the last one that shows something, and its hidden neighbours.
            let after = others.last.flatMap { result.firstIndex(of: $0) }.map { $0 + 1 } ?? result.count
            result.insert(id, at: after)
        } else {
            result.insert(id, at: result.firstIndex(of: others[target]) ?? result.count)
        }
        return result
    }

    /// The place a cut dragged along the timeline lands in, among the others.
    ///
    /// - Parameters:
    ///   - ranges: Where each shown cut sits in the export, in the order they play.
    ///   - dragged: Its place in `ranges`.
    ///   - shift: How far it has been dragged, in seconds of the export.
    static func position(of dragged: Int, in ranges: [(start: Double, end: Double)], shift: Double) -> Int {
        guard ranges.indices.contains(dragged) else { return 0 }
        let centre = (ranges[dragged].start + ranges[dragged].end) / 2 + shift
        return ranges.indices
            .filter { $0 != dragged }
            .filter { (ranges[$0].start + ranges[$0].end) / 2 < centre }
            .count
    }

    /// The stretches of cuts that go forwards through the recording. A cut that
    /// begins before the one ahead of it ends starts a new one, and so does a
    /// cut moved to play later.
    ///
    /// - Parameter ranges: Start and end of each cut, in the order they play.
    /// - Returns: Positions in `ranges`, one range for an edit in the order of
    ///   the recording, and none for no cuts.
    static func forwardRuns(of ranges: [(Double, Double)]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var first = 0
        for index in ranges.indices.dropFirst() where ranges[index].0 < ranges[index - 1].1 - 0.001 {
            runs.append(first..<index)
            first = index
        }
        if !ranges.isEmpty {
            runs.append(first..<ranges.count)
        }
        return runs
    }
}
