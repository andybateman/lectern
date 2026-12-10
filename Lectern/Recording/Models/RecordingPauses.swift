//
//  RecordingPauses.swift
//  Lectern
//
//  Where nobody is speaking, as the editor's timeline shows it, and what
//  shortening a pause takes out.
//

import Foundation

/// A stretch without speech, in seconds of the raw recording.
nonisolated struct RecordingPause: Equatable, Sendable {
    var start: Double
    var end: Double
}

/// Silence that the edit keeps, as one run of the export. It can span a join,
/// where what was removed had silence either side.
nonisolated struct RecordingPauseBand: Identifiable, Equatable, Sendable {
    var outputStart: Double
    var outputEnd: Double
    var sourceStart: Double
    var sourceEnd: Double
    /// The export begins or ends with it.
    var opensExport: Bool
    var closesExport: Bool

    var id: Double { sourceStart }
    var length: Double { outputEnd - outputStart }
}

nonisolated enum RecordingPauses {
    /// A shorter silence is part of the phrase around it.
    static let shortestShown = 0.4

    /// What shortening leaves: a tail after what was said and room for the
    /// breath before what comes next. At either end of the export only one of
    /// those is needed, or a little more.
    static let keptAfterSpeech = 0.25
    static let keptBeforeSpeech = 0.35
    static let keptAtEnd = 0.5

    /// The silences of a recording, however short. None if the sound gives no
    /// way to tell speech from the room.
    ///
    /// - Parameter audioStart: Where the sound begins in the recording; the
    ///   voice times are measured from there.
    static func silences(voice: CaptionVoiceActivity, audioStart: Double, duration: Double) -> [RecordingPause] {
        guard !voice.intervals.isEmpty, voice != .everything(duration: voice.duration) else { return [] }

        var silences: [RecordingPause] = []
        var from = 0.0
        for sound in voice.intervals {
            let start = min(max(sound.lowerBound + audioStart, 0), duration)
            if start > from {
                silences.append(RecordingPause(start: from, end: start))
            }
            from = max(from, min(sound.upperBound + audioStart, duration))
        }
        if duration > from {
            silences.append(RecordingPause(start: from, end: duration))
        }
        return silences
    }

    /// The pauses long enough to show, where the edit has them.
    static func bands(of silences: [RecordingPause], in map: RecordingEditTimeMap) -> [RecordingPauseBand] {
        var runs: [RecordingPauseBand] = []
        // Silence either side of a place where a cut was moved is two pauses.
        let moves = map.joins.filter(\.isReordered).map(\.outputTime)
        for piece in map.pieces {
            for silence in silences where silence.end > piece.sourceStart && silence.start < piece.sourceEnd {
                let start = max(silence.start, piece.sourceStart)
                let end = min(silence.end, piece.sourceEnd)
                let outputStart = piece.outputStart + start - piece.sourceStart
                let outputEnd = outputStart + end - start
                if let last = runs.last, outputStart - last.outputEnd < 0.001,
                   !moves.contains(where: { abs($0 - outputStart) < 0.001 }) {
                    runs[runs.count - 1].outputEnd = outputEnd
                    runs[runs.count - 1].sourceEnd = end
                } else {
                    runs.append(RecordingPauseBand(
                        outputStart: outputStart,
                        outputEnd: outputEnd,
                        sourceStart: start,
                        sourceEnd: end,
                        opensExport: outputStart < 0.001,
                        closesExport: false
                    ))
                }
            }
        }
        for index in runs.indices {
            runs[index].closesExport = runs[index].outputEnd > map.outputDuration - 0.001
        }
        return runs.filter { $0.length >= shortestShown - 0.0005 }
    }

    /// What to take out of a pause to shorten it, in export time. Nil if it is
    /// short enough already.
    static func shortening(_ band: RecordingPauseBand) -> (start: Double, end: Double)? {
        let start: Double
        let end: Double
        switch (band.opensExport, band.closesExport) {
        case (true, true):
            return nil
        case (true, false):
            start = band.outputStart
            end = band.outputEnd - keptBeforeSpeech
        case (false, true):
            start = band.outputStart + keptAtEnd
            end = band.outputEnd
        case (false, false):
            start = band.outputStart + keptAfterSpeech
            end = band.outputEnd - keptBeforeSpeech
        }
        return end - start >= 0.05 ? (start, end) : nil
    }
}
