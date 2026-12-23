//
//  RecordingEditorCoachingSection.swift
//  Lectern
//
//  The Coaching card in Review: how the take went, in plain words, with one
//  thing to try for each. It judges the raw delivery (earlier attempts and
//  fluffed lines left out, before Tidy Up's trims). It changes neither the take,
//  its edit nor an export. It is worked out the first time the section is
//  opened (or when Review opens on it, see ReviewCoaching), and again only if
//  what it reads changes.
//
//  The two things it writes are <take>_prosody.json, the pitch and loudness of
//  the take, and <take>_gaze.json, where the eyes pointed (Locked Gaze, on a Mac with an
//  M2 or newer and Locked Gaze installed) or, failing that, the head (Vision). Each is made the first time the section
//  is opened with the words known and reused after that. They are made away from
//  the main thread, stop if the editor is closed, and are not written for a take
//  that has been deleted. No export reads either.
//

import AppKit
import Combine
import SwiftUI

/// Measures the take away from the main thread, and keeps the numbers.
@MainActor
final class CoachingCardModel: ObservableObject {
    enum State {
        case idle
        case working
        case ready(CoachingReport)
    }

    @Published private(set) var state = State.idle
    /// The report in `state` was worked out with the pitch and loudness known (or known to be unavailable).
    @Published private(set) var reportHasTracks = false
    private var task: Task<Void, Never>?
    private var measured: Int?

    /// Measures again only if what is read has changed.
    /// - Parameter includesTracks: The pitch and loudness are in `source`, or are not coming.
    func refresh(_ source: CoachingSource, includesTracks: Bool = false) {
        let fingerprint = source.fingerprint()
        guard fingerprint != measured else { return }
        measured = fingerprint
        task?.cancel()
        if case .idle = state { state = .working }
        task = Task { [weak self] in
            let report = await Task.detached(priority: .utility) {
                CoachingAnalyser.report(for: source.input())
            }.value
            guard !Task.isCancelled else { return }
            self?.reportHasTracks = includesTracks
            self?.state = .ready(report)
        }
    }

    /// Stops measuring. The report that is there stays.
    func cancel() {
        task?.cancel()
    }
}

/// Reads the take's pitch and loudness from its file beside it, or makes and
/// keeps them. Away from the main thread.
@MainActor
final class CoachingTracksModel: ObservableObject {
    enum State {
        case idle
        case working
        case ready(ProsodyTracks)
        case failed(String)
    }

    @Published private(set) var state = State.idle
    private var task: Task<Void, Never>?

    /// The pitch and loudness are in, or will not come.
    var isSettled: Bool {
        switch state {
        case .ready, .failed: return true
        case .idle, .working: return false
        }
    }

    func load(recording: URL, sessionDirectory: URL) {
        guard case .idle = state else { return }
        state = .working
        task = Task(priority: .utility) { [weak self] in
            let outcome = await Self.measure(recording: recording, sessionDirectory: sessionDirectory)
            guard !Task.isCancelled, let outcome else { return }
            self?.state = outcome
        }
    }

    /// Off the main thread. Nil when it was stopped.
    private nonisolated static func measure(recording: URL, sessionDirectory: URL) async -> State? {
        if let kept = ProsodyTracks.read(forRecordingAt: recording, sessionDirectory: sessionDirectory) {
            return .ready(kept)
        }
        do {
            guard let made = try await ProsodyTracks.listen(to: recording) else {
                return .failed("this take has no sound.")
            }
            made.write(forRecordingAt: recording, sessionDirectory: sessionDirectory)
            return .ready(made)
        } catch is CancellationError {
            return nil
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Stops measuring.
    func cancel() {
        task?.cancel()
    }

    deinit {
        task?.cancel()
    }
}

/// Reads where the speaker looked from the take's file beside it, or measures it from the movie and
/// keeps it. Away from the main thread. By Locked Gaze when this Mac can run it (an M2 or newer with
/// Locked Gaze installed), otherwise by Vision's head pose, which says where the head points and
/// not the eyes. With no camera picture, or no face at all for Vision, it says why instead.
@MainActor
final class CoachingGazeModel: ObservableObject {
    enum State {
        case idle
        case working
        case ready(method: GazeMethod, samples: [GazeSample])
        /// Eye contact is not on the card, and this is why.
        case unavailable(String)
        case failed(String)
    }

    @Published private(set) var state = State.idle
    private var task: Task<Void, Never>?

    func load(recording: URL, movie: URL?, sessionDirectory: URL, availability: GazeAvailability) {
        guard case .idle = state else { return }
        guard let movie else {
            state = .unavailable(GazeAvailability.noCameraReason)
            return
        }
        state = .working
        // Detached: the project's default isolation and "nonisolated async runs where it was called"
        // would otherwise keep this long read on the main thread.
        task = Task.detached(priority: .utility) { [weak self] in
            let outcome = await Self.measure(
                recording: recording,
                movie: movie,
                sessionDirectory: sessionDirectory,
                availability: availability
            )
            guard !Task.isCancelled, let outcome else { return }
            await self?.finish(outcome)
        }
    }

    private func finish(_ outcome: State) {
        state = outcome
    }

    /// Off the main thread. Nil when it was stopped.
    private nonisolated static func measure(
        recording: URL,
        movie: URL,
        sessionDirectory: URL,
        availability: GazeAvailability
    ) async -> State? {
        do {
            switch try await EyeContactReader.read(
                movie: movie,
                recording: recording,
                sessionDirectory: sessionDirectory,
                availability: availability
            ) {
            case .measured(let method, let samples):
                return .ready(method: method, samples: samples)
            case .unavailable(let reason):
                return .unavailable(reason)
            }
        } catch is CancellationError {
            return nil
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Stops the read, which can take a while with Locked Gaze.
    func cancel() {
        task?.cancel()
    }

    deinit {
        task?.cancel()
    }
}

struct RecordingEditorCoachingSection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    /// What the strip and the summary share: the card's measuring, and whether the section is open.
    @ObservedObject var coaching: ReviewCoaching
    /// Watched so that a threshold changed in Settings re-judges the card at once.
    @AppStorage(CoachingThresholdStore.key) private var thresholdData = Data()

    /// The anchor "See all" scrolls to.
    static let anchor = "coachingSection"

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        DisclosureGroup(isExpanded: Binding(
            get: { coaching.sectionIsOpen },
            set: { coaching.sectionIsOpen = $0 }
        )) {
            if coaching.sectionIsOpen {
                content
                    .padding(.top, 6)
            }
        } label: {
            Text(t("Coaching"))
                .font(.headline)
        }
        .id(Self.anchor)
    }

    @ViewBuilder
    private var content: some View {
        if session.isFindingWords {
            waiting("Listening for the words…")
        } else if case .none = session.sound {
            note("This take has no sound to go by.")
        } else if session.coachingSource() != nil {
            result
        } else {
            VStack(alignment: .leading, spacing: 6) {
                note("Coaching needs the English speech model. Captions settings has it.")
                Button(t("Open Settings…"), action: RecordingReview.openCaptionSettings)
                    .controlSize(.small)
            }
        }
    }

    /// What the card says, which `ReviewCoaching` measures once for the section, the strip and the summary.
    private var result: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch coaching.card.state {
            case .idle, .working:
                waiting("Measuring the take…")
            case .ready(let report):
                CoachingCardView(
                    content: CoachingCard.make(report: report, thresholds: CoachingThresholdStore.thresholds(from: thresholdData))
                )
            }
            if case .working = coaching.tracks.state {
                waiting("Measuring pitch and loudness…")
            }
            if case .working = coaching.gaze.state {
                waiting("Measuring where you looked…")
            }
        }
    }

    private func waiting(_ message: String) -> some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
            note(message)
        }
    }

    private func note(_ message: String) -> some View {
        Text(t(message))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
