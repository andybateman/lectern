//
//  PracticeSession.swift
//  Lectern
//
//  What happens to a practice run after Stop: the recording is listened to (the
//  same calls the editor makes: the sound, then the English words, then the
//  pitch and loudness), judged as a whole take with the same rows as Review,
//  put beside the earlier runs of the page, and kept in the Practice store.
//  The run never reaches Review or the project. Its card is shown by the main
//  window in the place of the script (ContentView), not in a window of its own.
//
//  A run closed before its card is ready is deleted, not kept half measured.
//  The run is also read for where the eyes pointed (Locked Gaze) or, on a Mac
//  that cannot run it, where the head did (Vision), and the result is kept in
//  the run folder as <run>_gaze.json.
//

import AppKit
import AVFoundation
import Combine
import Foundation
import SwiftUI

/// Everything the card shows once a run has been measured.
struct PracticeResult: Equatable {
    var report: CoachingReport
    /// The earlier runs of the page, oldest first, not including this one.
    var earlier: [PracticeRunRecord]
    var scriptHash: String
    /// The movie of this run, if it is being kept.
    var videoURL: URL?
}

@MainActor
final class PracticeSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// Measuring, with what is being done now.
        case working(String)
        case ready(PracticeResult)
        /// The English model is not installed, so there are no words to judge.
        case needsModel
        case failed(String)
    }

    @Published private(set) var phase = Phase.idle

    private var task: Task<Void, Never>?
    private var runFolder: URL?
    private var isKept = false
    private let makeStore: () -> PracticeStore

    init(store: @escaping () -> PracticeStore = { PracticeStore() }) {
        makeStore = store
    }

    var isActive: Bool {
        if case .idle = phase { return false }
        return true
    }

    /// Starts measuring a run that has just stopped. The main window shows its card as it comes.
    func begin(capturedOutput: CapturedRecordingOutput, pageKey: String) {
        task?.cancel()
        let runFolder = capturedOutput.sessionDirectory
        self.runFolder = runFolder
        isKept = false
        phase = .working("Listening to the run…")
        let store = makeStore()
        let settings = PracticeSettingsStore().settings
        let progress: @MainActor @Sendable (String) -> Void = { [weak self] text in
            self?.noteProgress(text)
        }

        task = Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                await PracticeRunAnalysis.measure(
                    capturedOutput: capturedOutput,
                    pageKey: pageKey,
                    store: store,
                    settings: settings,
                    progress: progress
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            switch outcome {
            case .done(let result):
                isKept = true
                phase = .ready(result)
            case .needsModel:
                // Nothing to judge, so nothing is kept.
                store.discardRun(at: runFolder)
                store.removeEmptyFolders()
                phase = .needsModel
            case .failed(let reason):
                store.discardRun(at: runFolder)
                store.removeEmptyFolders()
                phase = .failed(reason)
            case .stopped:
                break
            }
        }
    }

    private func noteProgress(_ text: String) {
        guard case .working = phase else { return }
        phase = .working(text)
    }

    /// Closes the card, and the main window shows the script again.
    func close() {
        finish()
    }

    /// The card was closed, or is no longer wanted. A run still being measured
    /// is deleted; one that was kept stays, as the settings say.
    private func finish() {
        task?.cancel()
        task = nil
        if !isKept, let runFolder {
            let store = makeStore()
            store.discardRun(at: runFolder)
            store.removeEmptyFolders()
        }
        runFolder = nil
        isKept = false
        phase = .idle
    }

    func watch(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}

/// The measuring, away from the main thread.
nonisolated enum PracticeRunAnalysis {
    enum Outcome: Sendable {
        case done(PracticeResult)
        case needsModel
        case failed(String)
        /// The run was closed while it was being measured.
        case stopped
    }

    /// A recording that has been listened to and judged as one whole take.
    struct Judged: Sendable {
        var report: CoachingReport
        /// The script that was read, as saved beside the recording; empty if there is none.
        var scriptText: String
    }

    enum Judgement: Sendable {
        case judged(Judged)
        case needsModel
        case failed(String)
        case stopped
    }

    static func measure(
        capturedOutput: CapturedRecordingOutput,
        pageKey: String,
        store: PracticeStore,
        settings: PracticeSettings,
        progress: @MainActor @Sendable (String) -> Void
    ) async -> Outcome {
        let recordingURL = capturedOutput.outputURL
        let sessionDirectory = capturedOutput.sessionDirectory
        switch await judge(capturedOutput: capturedOutput, progress: progress) {
        case .needsModel:
            return .needsModel
        case .failed(let reason):
            return .failed(reason)
        case .stopped:
            return .stopped
        case .judged(let judged):
            do {
                // Kept: the report, and the run's folder if its movie is to be kept.
                let scriptHash = PracticeScript.hash(judged.scriptText)
                let record = PracticeRunRecord(
                    id: sessionDirectory.lastPathComponent,
                    date: store.now(),
                    scriptHash: scriptHash,
                    report: judged.report
                )
                let kept = try store.save(
                    record,
                    page: pageKey,
                    videoName: recordingURL.lastPathComponent,
                    settings: settings
                )
                let saved = kept.first { $0.id == record.id }
                return .done(PracticeResult(
                    report: judged.report,
                    earlier: kept.filter { $0.id != record.id },
                    scriptHash: scriptHash,
                    videoURL: saved.flatMap { store.videoURL(for: $0, page: pageKey) }
                ))
            } catch is CancellationError {
                return .stopped
            } catch {
                return .failed(error.localizedDescription)
            }
        }
    }

    /// Listens to a recording (the sound, the English words, the pitch and loudness, where the eyes
    /// or the head pointed) and judges it as one whole take with no edit. Writes only the files
    /// Review's Coaching section writes beside a take. Used for a practice run and, after Export
    /// straight away, for the summary.
    static func judge(
        capturedOutput: CapturedRecordingOutput,
        progress: @MainActor @Sendable (String) -> Void
    ) async -> Judgement {
        let recordingURL = capturedOutput.outputURL
        let sessionDirectory = capturedOutput.sessionDirectory
        do {
            // The sound: where the voice is, and the waveform. A file kept beside the recording is used
            // as Review uses it (a practice run has none yet, so it is listened to).
            var analysis: RecordingTakeAnalysis
            if let kept = RecordingTakeAnalysis.read(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory) {
                analysis = kept
            } else {
                guard let heard = try await RecordingTakeAnalysis.listen(to: recordingURL) else {
                    return .failed("This run has no sound to go by.")
                }
                analysis = heard
            }
            try Task.checkCancellation()

            // The words, which need the English model, as Review's Coaching section does.
            if !analysis.hasEnglishWords {
                guard let modelDirectory = CaptionParakeetModel.installedDirectory() else { return .needsModel }
                await progress("Finding the words…")
                guard let speech = try await CaptionSpeechService.shared.englishSpeech(
                    audioIn: recordingURL,
                    modelDirectory: modelDirectory
                ) else {
                    return .failed("This run has no sound to go by.")
                }
                try Task.checkCancellation()
                analysis.add(words: speech.words, voice: speech.voice, audioStart: speech.audioStart, engine: speech.engine)
                analysis.write(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
            }
            guard analysis.hasEnglishWords else { return .needsModel }

            // The pitch and loudness.
            await progress("Measuring pitch and loudness…")
            var tracks: ProsodyTracks?
            var tracksProblem: String?
            do {
                tracks = try await ProsodyTracks.listen(to: recordingURL)
                tracks?.write(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
                if tracks == nil { tracksProblem = "this run has no sound." }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                tracksProblem = error.localizedDescription
            }
            try Task.checkCancellation()

            // Where the eyes pointed (Locked Gaze) or, where that cannot run, the head (Vision).
            // Before the run is saved: saving can delete the movie. Its file stays in the run's own folder.
            var gaze: [GazeSample]?
            var gazeProblem: String?
            var gazeMethod = GazeMethod.lockedGaze
            await progress("Measuring where you looked…")
            do {
                switch try await EyeContactReader.read(
                    movie: recordingURL,
                    recording: recordingURL,
                    sessionDirectory: sessionDirectory,
                    availability: GazeAvailability.check()
                ) {
                case .measured(let method, let samples):
                    gaze = samples
                    gazeMethod = method
                case .unavailable(let reason):
                    gazeProblem = reason
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                gazeProblem = "Where you looked could not be measured: \(error.localizedDescription)"
            }
            try Task.checkCancellation()

            // The script that was read, the marks pressed and the names typed in.
            await progress("Judging the run…")
            let scriptText = RecordingCaptionScript.existingURL(
                forRecordingAt: recordingURL,
                sessionDirectory: sessionDirectory
            )
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            let script = CaptionText.scriptWords(from: scriptText)
            let marks = RecordingTakeMarks.read(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
            let fluffs = marks.isEmpty
                ? []
                : FluffedLineLocator.proposals(marks: marks, analysis: analysis, script: script).compactMap(\.removal)
            let duration = try await AVURLAsset(url: recordingURL).load(.duration).seconds
            guard duration.isFinite, duration > 0 else { return .failed("This run could not be read.") }

            // The whole run is one cut: a practice run has no edit.
            let source = CoachingSource(
                analysis: analysis,
                script: script,
                marks: marks,
                removals: fluffs,
                cuts: [0...duration],
                duration: duration,
                placeholders: scriptText.isEmpty ? [] : CaptionText.script(from: scriptText).placeholders,
                fills: CoachingFills.read(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory),
                tracks: tracks,
                tracksProblem: tracksProblem,
                gaze: gaze,
                gazeProblem: gazeProblem,
                gazeMethod: gazeMethod
            )
            let report = CoachingAnalyser.report(for: source.input())
            try Task.checkCancellation()

            return .judged(Judged(report: report, scriptText: scriptText))
        } catch is CancellationError {
            return .stopped
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
