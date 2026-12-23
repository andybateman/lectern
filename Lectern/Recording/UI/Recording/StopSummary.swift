//
//  StopSummary.swift
//  Lectern
//
//  The coaching summary for a take that goes from Stop straight to its export, with
//  no Review to show it on: a panel on the main window while the export runs. Once
//  the export has finished it listens to the take, judges it as one whole take (the
//  steps a practice run takes, using the sound analysis kept beside the take if there
//  is one) and shows pace, pauses, eye contact and the top two things to try.
//
//  It must not slow the export, so it never starts until the export is over: the one
//  speech pass and the Locked Gaze read are the export's while it runs. By then the
//  export has tidied the take's raw files into raw_data, so the recording is looked
//  for there too. The listening is away from the main thread at utility priority.
//
//  When no card can be made (the English model is not what Review would use for this
//  take, so it has no English words to judge, or no words were heard) nothing is shown,
//  and nothing is written beside the take that Review would not write.
//

import Combine
import Foundation

@MainActor
final class StopSummary: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// The export is running, so the take is not listened to yet.
        case waitingForExport
        case measuring
        case ready(CoachingReport)
    }

    @Published private(set) var phase = Phase.idle
    private var task: Task<Void, Never>?

    /// A panel is showing, or is about to.
    var isShowing: Bool { phase != .idle }

    /// - Parameters:
    ///   - settings: What Settings > Practice says.
    ///   - isExporting: True while the export runs, asked on the main actor.
    func begin(
        capturedOutput: CapturedRecordingOutput,
        settings: CoachingProminence,
        isExporting: @escaping @MainActor () -> Bool
    ) {
        dismiss()
        // Only where Review would find the English words with the model: the same gate as its listening.
        let engine = CaptionSpeechEngineSelector.decide(
            choice: .stored(),
            scriptHasChinese: RecordingExportOptionsView.scriptHasChinese(for: capturedOutput),
            englishModelInstalled: CaptionParakeetModel.installedDirectory() != nil
        ).engine
        guard settings.summaryAfterStraightExport(usesEnglishModel: engine == .parakeetV2) else { return }
        phase = .waitingForExport
        task = Task { [weak self] in
            while isExporting() {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
            }
            guard let take = capturedOutput.foundAfterExport() else {
                self?.dismiss()
                return
            }
            self?.phase = .measuring
            let judgement = await Task.detached(priority: .utility) {
                await PracticeRunAnalysis.judge(capturedOutput: take, progress: { _ in })
            }.value
            guard !Task.isCancelled, let self else { return }
            switch judgement {
            case .judged(let judged):
                phase = .ready(judged.report)
            case .needsModel, .failed, .stopped:
                // Nothing to say about this take.
                phase = .idle
            }
        }
    }

    /// Takes the panel away. It does not come back for this take.
    func dismiss() {
        task?.cancel()
        task = nil
        phase = .idle
    }
}
