//
//  RecordingEditSession+Retakes.swift
//  Lectern
//
//  Lines of the script read more than once: finding the earlier attempts and
//  saying what was found. They are removals like any other, listed in Tidy Up,
//  and each can be switched off or played across.
//

import Foundation

/// What the Remove retakes row of the editor says.
enum RecordingRetakeStatus: Equatable {
    case listening
    /// The English speech model is not installed, so there are no word times.
    case needsModel
    case needsScript
    case none
    case found(count: Int, seconds: Double)
}

extension RecordingEditSession {
    /// The retakes in the take, switched on or off.
    var retakeRemovals: [RecordingEditRemoval] {
        edit.removals.filter { $0.reason == .retake }
    }

    /// What the switch shows. An undo can bring retakes back after the switch
    /// was turned off, so a take that holds them reads as on.
    var retakeSwitchIsOn: Bool {
        findsRetakes || !retakeRemovals.isEmpty
    }

    var retakeStatus: RecordingRetakeStatus {
        let found = retakeRemovals
        if !found.isEmpty {
            let on = found.filter(\.isEnabled)
            return .found(count: found.count, seconds: on.reduce(0) { $0 + $1.endTime - $1.startTime })
        }
        if isFindingWords || sound == .listening { return .listening }
        if !hasWords { return .needsModel }
        if savedScriptWords.isEmpty { return .needsScript }
        return .none
    }

    /// What taking the retakes out is worth, once a take has them and they are on.
    func retakeProposals(existing: [RecordingEditRemoval]) -> [RecordingEditRemoval] {
        guard let analysis = heardAnalysis, analysis.hasEnglishWords else { return [] }
        let script = savedScriptWords
        guard !script.isEmpty else { return [] }

        // What was found before and has not been touched is found again.
        let kept = existing.filter { !($0.reason == .retake && !$0.isUserAdjusted) }
        return RetakeLocator.proposals(analysis: analysis, script: script, marks: fluffMarks, existing: kept)
    }
}
