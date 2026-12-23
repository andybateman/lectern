//
//  OverlayTiming.swift
//  Lectern
//
//  When a timed image or a cutaway shows. Both are tied to a stretch of the
//  take's own seconds, so that they stay with the words they sit on when a
//  pause is cut out earlier. This turns that stretch into the runs it occupies
//  in the export, and says how far through it the export is.
//

import Foundation

/// A stretch of one take, in its own seconds. `clip` is nil for the take being
/// edited; a later build can name an added clip there instead.
nonisolated struct RecordingTimeSpan: Codable, Equatable, Sendable {
    var clip: UUID?
    var start: Double
    var end: Double

    init(clip: UUID? = nil, start: Double, end: Double) {
        self.clip = clip
        self.start = start
        self.end = end
    }

    var duration: Double { max(0, end - start) }
}

/// A kept stretch of the take: where it is in the recording and where it
/// lands in the export. The editor's time map and the render's resolved cuts
/// both give these.
nonisolated struct OverlayTimePiece: Equatable, Sendable {
    var sourceStart: Double
    var sourceEnd: Double
    var outputStart: Double

    var outputEnd: Double { outputStart + max(0, sourceEnd - sourceStart) }
}

nonisolated extension RecordingEditTimeMap {
    var overlayPieces: [OverlayTimePiece] {
        pieces.map { OverlayTimePiece(sourceStart: $0.sourceStart, sourceEnd: $0.sourceEnd, outputStart: $0.outputStart) }
    }
}

/// Part of a stretch as it plays: one for each kept piece it touches.
nonisolated struct OverlayRun: Equatable, Sendable {
    /// Where it plays in the export.
    var output: ClosedRange<Double>
    /// Seconds of the stretch that played before this run, in play order.
    var elapsedBefore: Double
}

nonisolated enum OverlayTiming {
    /// The runs a source stretch occupies in the export, in play order. Empty
    /// when every second of it has been cut out.
    static func runs(forSource start: Double, to end: Double, in pieces: [OverlayTimePiece]) -> [OverlayRun] {
        guard end > start else { return [] }
        var found: [(output: ClosedRange<Double>, length: Double)] = []
        for piece in pieces {
            let low = max(start, piece.sourceStart)
            let high = min(end, piece.sourceEnd)
            guard high - low > 0.000_5 else { continue }
            let outputLow = piece.outputStart + low - piece.sourceStart
            found.append((outputLow...(outputLow + high - low), high - low))
        }
        found.sort { $0.output.lowerBound < $1.output.lowerBound }
        var before = 0.0
        return found.map { entry in
            defer { before += entry.length }
            return OverlayRun(output: entry.output, elapsedBefore: before)
        }
    }

    /// Seconds of the stretch that play, all runs together.
    static func total(of runs: [OverlayRun]) -> Double {
        runs.reduce(0) { $0 + ($1.output.upperBound - $1.output.lowerBound) }
    }

    /// How far through the stretch the export is at `time`, counting only the
    /// footage that plays, and the length that plays in all. Nil outside it.
    static func elapsed(atOutput time: Double, in runs: [OverlayRun]) -> (elapsed: Double, total: Double)? {
        guard let run = runs.first(where: { time >= $0.output.lowerBound && time < $0.output.upperBound })
        else { return nil }
        return (run.elapsedBefore + time - run.output.lowerBound, total(of: runs))
    }

    /// Opacity from 0 to 1. The fades are in elapsed time, so footage cut out
    /// of the middle of the stretch does not make a step in it.
    static func opacity(elapsed: Double, total: Double, fadeIn: Double, fadeOut: Double) -> Double {
        var value = 1.0
        if fadeIn > 0 { value = min(value, elapsed / fadeIn) }
        if fadeOut > 0 { value = min(value, (total - elapsed) / fadeOut) }
        return min(max(value, 0), 1)
    }
}
