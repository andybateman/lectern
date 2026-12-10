//
//  RecordingSnapping.swift
//  Lectern
//
//  What a drag on the editor's timeline is drawn to: the playhead, the edges of
//  cuts, the edges of pauses and the starts and ends of words.
//

import Foundation

nonisolated struct RecordingSnapTarget: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case playhead
        case edge
        case pause
        case word

        var label: String {
            switch self {
            case .playhead: return "Playhead"
            case .edge: return "Cut edge"
            case .pause: return "Pause"
            case .word: return "Word"
            }
        }

        /// The lower wins when two are about as near.
        fileprivate var rank: Double {
            switch self {
            case .playhead, .edge: return 0
            case .pause: return 1
            case .word: return 2
            }
        }
    }

    /// In seconds of the recording or of the export, as the drag is.
    var time: Double
    var kind: Kind
}

nonisolated enum RecordingSnapping {
    static let reachInPoints = 8.0
    /// However far out the timeline is zoomed.
    static let longestReach = 0.3

    /// How near a drag has to come, in seconds.
    static func reach(pixelsPerSecond: Double) -> Double {
        min(longestReach, reachInPoints / max(pixelsPerSecond, 0.001))
    }

    /// The target a time is drawn to, or nil if none is within reach.
    static func target(
        for time: Double,
        among targets: [RecordingSnapTarget],
        within reach: Double
    ) -> RecordingSnapTarget? {
        func score(_ target: RecordingSnapTarget) -> Double {
            abs(target.time - time) + target.kind.rank * reach / 4
        }
        var best: RecordingSnapTarget?
        for target in targets where abs(target.time - time) <= reach {
            if best.map({ score(target) < score($0) }) ?? true {
                best = target
            }
        }
        return best
    }

    /// For trimming an edge, in seconds of the recording. Footage already
    /// removed counts, as a trim can bring it back.
    ///
    /// - Parameters:
    ///   - cuts: The cuts as they were when the drag began.
    ///   - dragged: The edge being moved, which is no target for itself.
    static func targetsInRecording(
        cuts: [RecordingEditCut],
        dragged: (id: UUID, edge: RecordingEditEdge),
        silences: [RecordingPause],
        wordTimes: [Double],
        playhead: Double
    ) -> [RecordingSnapTarget] {
        var targets = [RecordingSnapTarget(time: playhead, kind: .playhead)]
        for cut in cuts {
            if cut.id != dragged.id || dragged.edge != .start {
                targets.append(RecordingSnapTarget(time: cut.startTime, kind: .edge))
            }
            if cut.id != dragged.id || dragged.edge != .end {
                targets.append(RecordingSnapTarget(time: cut.endTime, kind: .edge))
            }
        }
        for silence in silences {
            targets.append(RecordingSnapTarget(time: silence.start, kind: .pause))
            targets.append(RecordingSnapTarget(time: silence.end, kind: .pause))
        }
        targets += wordTimes.map { RecordingSnapTarget(time: $0, kind: .word) }
        return targets
    }

    /// For the ruler and the playhead, in seconds of the export. What has been
    /// removed offers nothing.
    ///
    /// - Parameter playhead: Where it was when the drag began, in export time;
    ///   nil when the drag is moving the playhead itself.
    static func targetsInExport(
        map: RecordingEditTimeMap,
        silences: [RecordingPause],
        wordTimes: [Double],
        playhead: Double?
    ) -> [RecordingSnapTarget] {
        var targets = map.edges.map { RecordingSnapTarget(time: $0, kind: .edge) }
        if let playhead {
            targets.append(RecordingSnapTarget(time: playhead, kind: .playhead))
        }
        let pauseTimes = silences.flatMap { [$0.start, $0.end] }
        for piece in map.pieces {
            func add(_ times: [Double], _ kind: RecordingSnapTarget.Kind) {
                for time in times where time >= piece.sourceStart && time <= piece.sourceEnd {
                    targets.append(RecordingSnapTarget(time: piece.outputStart + time - piece.sourceStart, kind: kind))
                }
            }
            add(pauseTimes, .pause)
            add(wordTimes, .word)
        }
        return targets
    }

    /// Where each word begins and ends, in seconds of the recording.
    static func wordTimes(of words: [CaptionSpokenWord], audioStart: Double) -> [Double] {
        words.flatMap { [$0.start, $0.end].compactMap { $0 } }
            .map { $0 + audioStart }
            .sorted()
    }
}
