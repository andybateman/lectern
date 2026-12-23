//
//  RecordingController+StraightExport.swift
//  Lectern
//
//  Stop goes straight to the export when "Export straight away" is on.
//

import Foundation

extension RecordingController {
    /// Starts the export of the take that has just stopped, with the choices
    /// stored for the editor and the whole take as recorded, and says whether
    /// it did. When it did not, the take is for Review as before: the switch is
    /// off, the take has a screen or an edit already, or an export is running.
    func exportPendingRecordingStraightAway() -> Bool {
        guard let capturedOutput = pendingCapturedRecording, !isExporting else { return false }
        let hasSavedEdit = RecordingEditDraft.read(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        ) != nil || RecordingExportHistory.read(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        )?.lastExport != nil
        guard RecordingStraightExportPreference.skipsEditor(
            isOn: RecordingStraightExportPreference().isOn,
            isCameraOnly: capturedOutput.isCameraOnlyRecording,
            hasSavedEdit: hasSavedEdit
        ) else { return false }

        // As the editor's Export runs it: the eye contact this take can have, and no cuts.
        let eyeContact = RecordingExportOptionsView.eyeContactAvailability(for: capturedOutput)
        let settings = RecordingExportPreferences().settings.gated(by: eyeContact)
        let decision = RecordingEditDecision(cuts: [RecordingEditSession.wholeTakeCut(for: capturedOutput)])
        renderPendingCapturedRecording(editDecision: decision, exportSettings: settings)
        return isExporting
    }
}
