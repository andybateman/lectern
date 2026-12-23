//
//  RecordingCaptionSupport.swift
//  Lectern
//
//  Where the captions pass meets the rest of the app: the model it shares
//  with the teleprompter, and the script snapshot taken when a take starts.
//

import Foundation

nonisolated extension RecordingCaptionExporter {
    /// Captions a freshly rendered export. `recordingURL` is the raw recording
    /// it was rendered from, which is where the take's script was saved.
    /// Returns what the user should be told: that there are no captions, or
    /// that another speech model had to be used.
    static func addCaptions(
        toRenderedVideoAt videoURL: URL,
        recordingURL: URL,
        sessionDirectory: URL,
        exportSettings: RecordingExportSettings,
        progress: RecordingExportProgressReporter? = nil
    ) async -> [String] {
        guard let modelDirectory = await MainActor.run(body: { try? SherpaOnnxModelLocator.modelDirectory() }) else {
            print("⚠️  Captions skipped: speech model not found")
            return ["Captions were not added: the speech model was not found."]
        }

        let scriptURL = RecordingCaptionScript.existingURL(
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory
        )
        print("💬 Adding captions: \(videoURL.lastPathComponent)\(scriptURL == nil ? "" : " (with teleprompter script)")")

        let (outcome, note) = await addCaptions(
            toVideoAt: videoURL,
            scriptURL: scriptURL,
            modelDirectory: modelDirectory,
            exportSettings: exportSettings,
            progress: progress
        )

        var notes = [note].compactMap { $0 }
        switch outcome {
        case .captioned(let cueCount, let subtitleURL, _):
            print("✅ Captions added: \(cueCount) captions, \(subtitleURL.lastPathComponent)")
        case .skipped(let reason):
            print("ℹ️  Captions skipped: \(reason)")
            notes.append("Captions were not added: \(reason).")
        case .failed(let reason):
            print("❌ Captions failed, export left without them: \(reason)")
            notes.append("Captions failed, so the export has none. \(reason)")
        }
        return notes
    }
}

extension RecordingController {
    /// Keeps the script the speaker is about to read beside the raw recording.
    /// Call once the recording has started.
    func saveTeleprompterScriptForCaptions(_ script: String) {
        guard recordingState.isRecording else { return }
        RecordingCaptionScript.save(script, forRecordingAt: recordingState.outputURL)
    }

    /// Keeps where the typed fill-in words sit, which the coaching card reads
    /// for its rows about the name. Nothing is written without one.
    func saveFillInsForCoaching(_ fills: CoachingFills?) {
        guard recordingState.isRecording, let fills else { return }
        fills.write(forRecordingAt: recordingState.outputURL)
    }

    /// Keeps the title of the page being recorded, which names the copy made
    /// when the take is exported. Call once the recording has started.
    func savePageTitleForExport(_ title: String) {
        guard recordingState.isRecording else { return }
        RecordingExportNaming.savePageTitle(title, forRecordingAt: recordingState.outputURL)
    }
}
