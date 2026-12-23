//
//  RecordingEditTimeMap.swift
//  Lectern
//
//  What an edit keeps. The editor and the exporter both work from here, so what
//  the timeline shows is what is rendered: cuts are put in order and never
//  overlap, removals are taken out of them, and the time map says where each
//  moment of the raw recording lands in the export.
//

import Foundation

nonisolated extension RecordingEditDecision {
    /// A piece that a removal leaves shorter than this is dropped as well.
    static let minimumKeptDuration = 0.1

    /// The cuts as they can be rendered: inside the take, in order, and none
    /// starting before the one ahead of it has ended.
    static func sanitisedCuts(_ cuts: [RecordingEditCut], duration: Double) -> [RecordingEditCut] {
        let ordered = cuts
            .map { cut -> RecordingEditCut in
                var next = cut
                next.startTime = min(max(0, next.startTime), duration)
                next.endTime = min(max(next.startTime + 0.05, next.endTime), duration)
                return next
            }
            .filter { $0.duration > 0.05 }
            .sorted { $0.startTime < $1.startTime }

        var result: [RecordingEditCut] = []
        for cut in ordered {
            var next = cut
            if let previous = result.last, next.startTime < previous.endTime {
                next.startTime = previous.endTime
                guard next.endTime - next.startTime > 0.05 else { continue }
            }
            result.append(next)
        }
        return result
    }

    /// The cuts with a number each: its own, or else the next one unused. An
    /// edit saved before cuts were numbered counts from 1 in order.
    static func numberedCuts(_ cuts: [RecordingEditCut]) -> [RecordingEditCut] {
        var taken = Set<Int>()
        var next = cuts.map { cut -> RecordingEditCut in
            var copy = cut
            if let number = copy.number, !taken.insert(number).inserted {
                copy.number = nil
            }
            return copy
        }
        var highest = taken.max() ?? 0
        for index in next.indices where next[index].number == nil {
            highest += 1
            next[index].number = highest
        }
        return next
    }

    /// With every cut numbered, to compare edits saved before and after.
    var numbered: RecordingEditDecision {
        RecordingEditDecision(
            cuts: Self.numberedCuts(cuts),
            removals: removals,
            order: RecordingEditOrder.normalised(order, cuts: cuts),
            images: images,
            cutaways: cutaways,
            clips: clips
        )
    }

    /// The stretches that are kept, in the order they play. Each carries the
    /// layout and the ID of its cut, so a cut with footage removed from its
    /// middle gives two with the same ID. Empty if everything has been removed.
    func keptPieces(minimumKeptDuration: Double = Self.minimumKeptDuration) -> [RecordingEditCut] {
        let ordered = Self.sanitisedCuts(cuts, duration: .greatestFiniteMagnitude)
        return RecordingEditOrder.arranged(
            piecesInRecordingOrder(of: ordered, minimumKeptDuration: minimumKeptDuration),
            by: order,
            cuts: ordered
        )
    }

    private func piecesInRecordingOrder(
        of ordered: [RecordingEditCut],
        minimumKeptDuration: Double
    ) -> [RecordingEditCut] {
        let removed = mergedRemovedRanges()
        guard !removed.isEmpty else { return ordered }

        return ordered.flatMap { cut -> [RecordingEditCut] in
            let touching = removed.filter {
                $0.start < cut.endTime - 0.0005 && $0.end > cut.startTime + 0.0005
            }
            // A short cut made by hand is left alone.
            guard !touching.isEmpty else { return [cut] }

            var pieces: [RecordingEditCut] = []
            var start = cut.startTime
            func keep(upTo end: Double) {
                guard end - start >= minimumKeptDuration - 0.0005 else { return }
                var piece = cut
                piece.startTime = start
                piece.endTime = end
                pieces.append(piece)
            }
            for range in touching {
                keep(upTo: range.start)
                start = max(start, range.end)
            }
            keep(upTo: cut.endTime)
            return pieces
        }
    }

    /// The decision with its removals applied, which is what gets rendered.
    /// Without removals or a new order, or if nothing would be left, the cuts
    /// are as they were.
    func flattened(minimumKeptDuration: Double = Self.minimumKeptDuration) -> RecordingEditDecision {
        guard !removals.isEmpty || order != nil else { return self }
        var pieces = keptPieces(minimumKeptDuration: minimumKeptDuration)
        guard !pieces.isEmpty else {
            print("⚠️  The removals leave nothing, so the cuts are used as they are")
            return RecordingEditDecision(cuts: cuts, images: images, cutaways: cutaways, clips: clips)
        }

        var seen = Set<UUID>()
        for index in pieces.indices where !seen.insert(pieces[index].id).inserted {
            pieces[index].id = UUID()
        }
        // Only a list that differs from the order of the recording is kept.
        let inRecordingOrder = zip(pieces, pieces.dropFirst()).allSatisfy { $0.startTime <= $1.startTime }
        return RecordingEditDecision(
            cuts: pieces,
            order: inRecordingOrder ? nil : pieces.map(\.id),
            images: images,
            cutaways: cutaways,
            clips: clips
        )
    }

    /// Removals that are on, joined where they overlap or nearly touch.
    private func mergedRemovedRanges() -> [(start: Double, end: Double)] {
        let ranges = removals
            .filter { $0.isEnabled && $0.endTime > $0.startTime }
            .sorted { $0.startTime < $1.startTime }

        var merged: [(start: Double, end: Double)] = []
        for range in ranges {
            if let last = merged.last, range.startTime - last.end <= 0.05 {
                merged[merged.count - 1].end = max(last.end, range.endTime)
            } else {
                merged.append((range.startTime, range.endTime))
            }
        }
        return merged
    }
}

/// "Source" is a time of the raw recording, "output" a time of the export.
nonisolated struct RecordingEditTimeMap: Equatable, Sendable {
    nonisolated struct Piece: Equatable, Sendable {
        let cut: RecordingEditCut
        let outputStart: Double

        var sourceStart: Double { cut.startTime }
        var sourceEnd: Double { cut.endTime }
        var outputEnd: Double { outputStart + cut.duration }
    }

    /// A place where the export jumps to other footage.
    nonisolated struct Join: Equatable, Sendable {
        let outputTime: Double
        /// The footage left out between the two stretches. Where a cut has been
        /// moved the end is not after the start, and nothing is left out.
        let sourceStart: Double
        let sourceEnd: Double
        /// A cut has been moved here, so that what follows is not what came
        /// next in the recording.
        var isReordered = false

        /// Seconds of footage that would come back if restored.
        var leftOut: Double { isReordered ? 0 : max(0, sourceEnd - sourceStart) }
    }

    /// A clip added to the edit, where it plays in the export.
    nonisolated struct ClipBlock: Equatable, Sendable {
        let id: UUID
        let outputStart: Double
        let duration: Double

        var outputEnd: Double { outputStart + duration }
    }

    /// A join this short in the source plays straight through.
    static let skipTolerance = 0.001

    let pieces: [Piece]
    /// Clips added before, between and after the pieces, in play order.
    let clipBlocks: [ClipBlock]

    /// - Parameters:
    ///   - kept: What `keptPieces` returned.
    ///   - insertions: The clips, which push what follows them later. A clip in
    ///     the middle of a piece splits the piece in two.
    init(kept: [RecordingEditCut], insertions: [RecordingProgramme.Insertion] = []) {
        self.init(programme: RecordingProgramme.make(kept: kept, insertions: insertions))
    }

    init(programme: RecordingProgramme) {
        pieces = programme.stretches.map { Piece(cut: $0.cut, outputStart: $0.outputStart) }
        clipBlocks = programme.clips.map {
            ClipBlock(id: $0.insertion.id, outputStart: $0.outputStart, duration: $0.insertion.duration)
        }
    }

    /// Of the pieces and the clips.
    var outputDuration: Double {
        max(pieces.last?.outputEnd ?? 0, clipBlocks.last?.outputEnd ?? 0)
    }

    /// The clip playing at a time of the export, if one is. Where two touch,
    /// the later one.
    func clipBlock(atOutput time: Double) -> ClipBlock? {
        clipBlocks.last { time >= $0.outputStart - 0.000_001 && time < $0.outputEnd - 0.000_001 }
    }

    var joins: [Join] {
        zip(pieces, pieces.dropFirst()).compactMap { previous, next in
            let skipped = next.sourceStart - previous.sourceEnd
            guard abs(skipped) > Self.skipTolerance else { return nil }
            // Going forwards over footage that plays elsewhere is a move, not
            // a stretch left out.
            let isReordered = skipped < 0 || pieces.contains {
                $0.sourceStart >= previous.sourceEnd - Self.skipTolerance
                    && $0.sourceEnd <= next.sourceStart + Self.skipTolerance
            }
            return Join(
                outputTime: next.outputStart,
                sourceStart: previous.sourceEnd,
                sourceEnd: next.sourceStart,
                isReordered: isReordered
            )
        }
    }

    /// Where a range marked from `time` has to stop, in the export: the next
    /// place a cut has been moved, or the end. A range runs over footage in
    /// the order of the recording only.
    func outputLimit(ofRangeFrom time: Double) -> Double {
        joins.first { $0.isReordered && $0.outputTime > time + Self.skipTolerance }?.outputTime ?? outputDuration
    }

    /// Where pieces and clips begin and end, in output time: splits as well as joins.
    var edges: [Double] {
        guard !clipBlocks.isEmpty else {
            return pieces.map(\.outputStart) + (pieces.isEmpty ? [] : [outputDuration])
        }
        let all = pieces.map(\.outputStart) + clipBlocks.flatMap { [$0.outputStart, $0.outputEnd] } + [outputDuration]
        var result: [Double] = []
        for edge in all.sorted() where result.last.map({ edge - $0 > 0.000_001 }) ?? true {
            result.append(edge)
        }
        return result
    }

    /// The piece showing at a source time. Where two touch, the later one; the
    /// very end of the last belongs to it.
    func pieceIndex(atSource time: Double) -> Int? {
        if let index = pieces.lastIndex(where: { time >= $0.sourceStart && time < $0.sourceEnd }) {
            return index
        }
        if let last = pieces.last, time >= last.sourceStart, time <= last.sourceEnd + Self.skipTolerance {
            return pieces.count - 1
        }
        return pieces.lastIndex { abs(time - $0.sourceEnd) <= Self.skipTolerance }
    }

    /// Nil if that footage has been left out.
    func outputTime(forSource time: Double) -> Double? {
        pieceIndex(atSource: time).map { index in
            let piece = pieces[index]
            return piece.outputStart + min(max(time, piece.sourceStart), piece.sourceEnd) - piece.sourceStart
        }
    }

    /// As `outputTime`, with footage that has been left out at its join.
    func nearestOutputTime(forSource time: Double) -> Double {
        if let output = outputTime(forSource: time) { return output }
        // The one that follows in the recording, wherever the edit plays it.
        return pieces.filter { $0.sourceStart > time }.min { $0.sourceStart < $1.sourceStart }?.outputStart
            ?? outputDuration
    }

    /// - Parameter preferringEarlier: At a join, answer with the end of what
    ///   comes before rather than the start of what follows.
    func sourceTime(forOutput time: Double, preferringEarlier: Bool = false) -> Double {
        guard let first = pieces.first, let last = pieces.last else { return 0 }
        if time <= 0 { return first.sourceStart }
        if time >= outputDuration { return last.sourceEnd }
        // Before the first piece, where a clip comes first.
        if time < first.outputStart { return first.sourceStart }

        let piece = preferringEarlier
            ? pieces.first { time <= $0.outputEnd + 0.000_001 }
            : pieces.last { time >= $0.outputStart - 0.000_001 }
        guard let piece else { return last.sourceEnd }
        return min(max(piece.sourceStart + time - piece.outputStart, piece.sourceStart), piece.sourceEnd)
    }

    /// The source time to show for one that may have been left out.
    func nearestKeptSourceTime(to time: Double) -> Double {
        pieceIndex(atSource: time) == nil ? sourceTime(forOutput: nearestOutputTime(forSource: time)) : time
    }

    /// Where playing starts from: the playhead, what follows it if it is in
    /// footage that has been left out, or the beginning once at the end.
    func playbackStart(fromSource time: Double) -> (source: Double, index: Int)? {
        guard let last = pieces.last else { return nil }
        if let index = pieceIndex(atSource: time) {
            if index == pieces.count - 1, time >= last.sourceEnd - 0.02 {
                return (pieces[0].sourceStart, 0)
            }
            return (time, index)
        }
        if time >= last.sourceEnd - 0.02 {
            return (pieces[0].sourceStart, 0)
        }
        let next = pieces.indices
            .filter { pieces[$0].sourceStart > time }
            .min { pieces[$0].sourceStart < pieces[$1].sourceStart }
        let index = next ?? 0
        return (pieces[index].sourceStart, index)
    }
}
