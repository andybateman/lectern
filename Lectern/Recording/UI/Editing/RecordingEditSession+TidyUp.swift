//
//  RecordingEditSession+TidyUp.swift
//  Lectern
//
//  Trimming pauses and taking out ums in the editor. Each change is one step to
//  undo and is saved with the edit, like any other.
//

import Foundation

extension RecordingEditSession {
    /// Everything taken out that was not cut by hand, and the ums that could be.
    var tidyItems: [RecordingTidyItem] {
        RecordingTidyUp.items(removals: edit.decision.removals, suggestions: fillerSuggestions)
    }

    var hasPauseTrims: Bool {
        edit.removals.contains { $0.reason == .pause && $0.isEnabled }
    }

    /// What the switch shows: whether this take's pauses are being trimmed.
    var isTrimmingPauses: Bool {
        // With no pause long enough there is nothing to show for it.
        hasPauseTrims || (trimSettings.trimsPauses && pauseTrimsAreEmpty)
    }

    private var pauseTrimsAreEmpty: Bool {
        !trimmed(edit.removals).contains { $0.reason == .pause && $0.isEnabled }
    }

    /// How much shorter the export is for the pauses and ums taken out.
    var tidyUpSaving: Double {
        let byHand = edit.removals.filter { $0.reason == .manual || $0.reason == .fluffedLine }
        let without = RecordingEditDecision(cuts: edit.cuts, removals: byHand, order: edit.order)
        return max(0, RecordingEditTimeMap(kept: without.keptPieces()).outputDuration - timeMap.outputDuration)
    }

    /// Switches pause trimming, and remembers it for the next new take.
    func setTrimsPauses(_ trims: Bool) {
        trimSettings.trimsPauses = trims
        RecordingTrimPreferences().remember(trimSettings)
        if trims {
            trimPauses()
        } else {
            apply { try $0.replaceRemovals(RecordingTidyUp.removingPauseTrims($0.removals)) }
        }
    }

    /// The sliders moved: the trims are worked out again.
    func retrimPauses() {
        RecordingTrimPreferences().remember(trimSettings)
        if isTrimmingPauses || trimSettings.trimsPauses {
            trimPauses()
        }
    }

    func trimPauses() {
        let next = trimmed(edit.removals)
        apply { try $0.replaceRemovals(next) }
    }

    func setTidyItem(_ item: RecordingTidyItem, on: Bool) {
        applyKeepingPauses(RecordingTidyUp.setting(item, on: on, in: edit.removals, snap: edit.grid.snap))
    }

    /// Takes out every um listed, in one step.
    func removeAllUms() {
        var next = edit.removals
        for item in tidyItems where !item.isOn && item.suggestion != nil {
            next = RecordingTidyUp.setting(item, on: true, in: next, snap: edit.grid.snap)
        }
        applyKeepingPauses(next)
    }

    /// Marks an item's stretch, to see where it is.
    func reveal(_ item: RecordingTidyItem) {
        pause()
        if item.isOn {
            // It is not in the export, so go to the join it left.
            seek(toSource: item.endTime)
        } else {
            seek(toSource: item.startTime)
            selectRange(
                fromOutput: timeMap.nearestOutputTime(forSource: item.startTime),
                toOutput: timeMap.nearestOutputTime(forSource: item.endTime)
            )
        }
    }

    /// Plays a little either side: across where it was if it is taken out, or
    /// through the stretch if it is still there.
    func preview(_ item: RecordingTidyItem) {
        let start = timeMap.nearestOutputTime(forSource: item.startTime)
        // Taken out, it is a join, or the start or end of the export.
        let end = item.isOn ? start : timeMap.nearestOutputTime(forSource: item.endTime)
        play(fromOutput: start - Self.joinPreviewSeconds, toOutput: end + Self.joinPreviewSeconds)
    }

    private func trimmed(_ removals: [RecordingEditRemoval]) -> [RecordingEditRemoval] {
        RecordingTidyUp.trimmingPauses(
            removals,
            cuts: edit.cuts,
            order: edit.order,
            silences: silences,
            settings: trimSettings,
            snap: edit.grid.snap
        )
    }

    /// The pause trims judged again against what a change left, so that it can
    /// be made in the same step.
    func retrimmed(_ operations: RecordingEditOperations) -> [RecordingEditRemoval] {
        RecordingTidyUp.trimmingPauses(
            operations.removals,
            cuts: operations.cuts,
            order: operations.order,
            silences: silences,
            settings: trimSettings,
            snap: operations.grid.snap
        )
    }

    /// An um changes the pauses around it, so they are judged again with it.
    private func applyKeepingPauses(_ removals: [RecordingEditRemoval]) {
        let next = hasPauseTrims ? trimmed(removals) : removals
        apply { try $0.replaceRemovals(next) }
    }

    func fillers(in analysis: RecordingTakeAnalysis) -> [RecordingFillerSuggestion] {
        guard analysis.hasEnglishWords else { return [] }
        let script = RecordingCaptionScript.existingURL(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        )
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map(CaptionText.scriptWords(from:)) ?? []
        return RecordingTidyUp.fillerSuggestions(
            words: analysis.words,
            voice: analysis.voice,
            audioStart: analysis.audioStart,
            duration: duration,
            scriptKeys: Set(script.map(\.key))
        )
    }
}
