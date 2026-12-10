//
//  RecordingEditSession+Transcript.swift
//  Lectern
//
//  Editing by the words: deleting and restoring them from the transcript makes
//  the same removals as the timeline does, so everything stays in step.
//

import Foundation

extension RecordingEditSession {
    /// Whether each word of the transcript is kept, from the edit as it is now.
    var transcriptStates: [RecordingTranscriptState] {
        transcript?.states(in: timeMap, removals: edit.removals) ?? []
    }

    /// The word being said at the playhead.
    var currentWordIndex: Int? {
        transcript?.wordIndex(atSource: playheadTime)
    }

    /// Why the transcript has no words, if it has none.
    var transcriptNote: String? {
        if transcript != nil { return nil }
        if isFindingWords { return "Listening for the words..." }
        if hasWords { return nil }
        return "The words need the English speech model. Captions settings has it."
    }

    /// Leaves a run of words out of the export. The pauses either side are
    /// judged again if Tidy Up is trimming them.
    func deleteWords(_ range: ClosedRange<Int>) {
        guard let transcript,
              let cut = transcript.removalRange(ofWords: range, silences: silences, duration: duration) else { return }
        // Words that are already out leave nothing to do.
        let states = transcriptStates
        guard range.contains(where: { states.indices.contains($0) && !states[$0].isRemoved }) else {
            show("Those words are already left out.")
            return
        }
        pause()
        let joinOutput = timeMap.nearestOutputTime(forSource: cut.start)
        let trimsPauses = hasPauseTrims
        guard apply({
            try $0.delete(from: cut.start, to: cut.end)
            if trimsPauses { try $0.replaceRemovals(retrimmed($0)) }
        }) else { return }
        seek(toSource: timeMap.sourceTime(forOutput: min(joinOutput, timeMap.outputDuration)))
    }

    /// Gives a run of words back, whatever left them out: only the stretch of
    /// those words is given back, and the rest of a longer cut stays.
    func restoreWords(_ range: ClosedRange<Int>) {
        guard let transcript,
              let back = transcript.restoreRange(ofWords: range, grid: edit.grid) else { return }
        let states = transcriptStates
        guard range.contains(where: { states.indices.contains($0) && states[$0].isRemoved }) else {
            show("Those words are all there already.")
            return
        }
        pause()
        let trimsPauses = hasPauseTrims
        // An um's cut is switched off whole, as its row in Tidy Up would, rather
        // than split round the word and left as a row that is on with the um kept.
        let middles = range.compactMap { states.indices.contains($0) && states[$0].isRemoved ? transcript.words[$0].midpoint : nil }
        let ums = edit.removals.filter { removal in
            removal.reason == .filler && removal.isEnabled
                && middles.contains { removal.startTime <= $0 && $0 < removal.endTime }
        }.map(\.id)
        guard apply({
            for id in ums { try $0.setRemoval(id, enabled: false) }
            $0.restore(from: back.start, to: back.end)
            if trimsPauses { try $0.replaceRemovals(retrimmed($0)) }
        }) else { return }
        seek(toSource: back.start)
    }

    /// Moves the playhead to a word, in the footage that is kept.
    func seek(toWord index: Int) {
        guard let transcript, transcript.words.indices.contains(index) else { return }
        pause()
        focusedHandle = nil
        seek(toSource: transcript.words[index].start)
    }
}
