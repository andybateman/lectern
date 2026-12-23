//
//  ReviewCoaching.swift
//  Lectern
//
//  What Review shares between the Coaching section, the Things to try strip and
//  the summary after a Record stop: one measuring of the card, so that the three
//  read the same report and the take is measured once. It measures only when one
//  of them is showing or the section has been opened, and then in the background,
//  as the section always did (the pitch and eye files are made away from the main
//  thread and kept beside the take). The strip and the summary only read the
//  report. With both settings off and the section never opened, nothing is read
//  or written, as before.
//

import Combine
import Foundation

@MainActor
final class ReviewCoaching: ObservableObject {
    let card = CoachingCardModel()
    let tracks = CoachingTracksModel()
    let gaze = CoachingGazeModel()

    /// The Coaching section in the inspector is open.
    @Published private(set) var isSectionOpen = false
    /// The summary was dismissed, and does not come back for this take.
    @Published private(set) var summaryIsDismissed = false
    /// Counts the times "See all" was pressed, for the inspector to scroll to the card.
    @Published private(set) var seeAllRequests = 0

    /// The choices made when Review opened. Off until `configure` is called, so a
    /// Review that is never configured behaves as it did before.
    private(set) var settings = CoachingProminence.off
    /// Review was opened by a Record stop, so the summary is due.
    private(set) var followsARecordStop = false

    /// The section was opened by Review and not yet touched by hand.
    private var openedByReview = false
    private var cancellables: Set<AnyCancellable> = []

    init() {
        // One object to watch for the three that measure.
        for change in [card.objectWillChange, tracks.objectWillChange, gaze.objectWillChange] {
            change
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
        }
    }

    /// - Parameters:
    ///   - settings: What Settings > Practice says, read when Review opens.
    ///   - afterRecordStop: Review was opened by a Record stop (not from the list of takes).
    func configure(settings: CoachingProminence, afterRecordStop: Bool) {
        self.settings = settings
        followsARecordStop = afterRecordStop
    }

    // MARK: What is showing

    func readiness(of session: RecordingEditSession) -> CoachingReadiness {
        let hasSound: Bool
        if case .none = session.sound { hasSound = false } else { hasSound = true }
        return CoachingReadiness.of(
            hasSound: hasSound,
            hasWords: session.hasWords,
            isFindingWords: session.isFindingWords
        )
    }

    /// Review is being left: stop any measuring now, so that none of it runs on beside an export.
    func stop() {
        card.cancel()
        tracks.cancel()
        gaze.cancel()
    }

    func plan(for session: RecordingEditSession) -> CoachingReviewPlan {
        CoachingReviewPlan.make(
            settings: settings,
            readiness: readiness(of: session),
            summaryDue: followsARecordStop && !summaryIsDismissed
        )
    }

    // MARK: The section

    /// The section's disclosure, which the person can also move by hand.
    var sectionIsOpen: Bool {
        get { isSectionOpen }
        set {
            openedByReview = false
            isSectionOpen = newValue
        }
    }

    /// "See all": opens the section and has the inspector scroll to it.
    func seeAll() {
        sectionIsOpen = true
        seeAllRequests += 1
    }

    func dismissSummary() {
        summaryIsDismissed = true
    }

    // MARK: Measuring

    /// The card's source with the pitch and loudness and the eyes, once they are known.
    func merged(_ source: CoachingSource) -> CoachingSource {
        var merged = source
        switch tracks.state {
        case .ready(let made):
            merged.tracks = made
        case .failed(let reason):
            merged.tracksProblem = reason
        case .idle, .working:
            break
        }
        switch gaze.state {
        case .ready(let method, let samples):
            merged.gaze = samples
            merged.gazeMethod = method
        case .unavailable(let reason):
            merged.gazeProblem = reason
        case .failed(let reason):
            merged.gazeProblem = "Where you looked could not be measured: \(reason)"
        case .idle, .working:
            break
        }
        return merged
    }

    /// Measuring is wanted: the section is open, or the strip or the summary is showing.
    func wantsMeasuring(_ plan: CoachingReviewPlan) -> Bool {
        isSectionOpen || plan.showsStrip || plan.showsSummary
    }

    /// A number that changes when the card has to be worked out again, or nil while nothing is wanted.
    func measuringKey(for session: RecordingEditSession) -> Int? {
        guard wantsMeasuring(plan(for: session)), let source = session.coachingSource() else { return nil }
        return merged(source).fingerprint()
    }

    /// Opens the section when Review should open on it (and closes it again if no card could be made),
    /// and starts the measuring when something wants it. Called when the view appears and when what
    /// it reads changes. Starting twice does nothing: each part measures once.
    func step(_ session: RecordingEditSession) {
        let plan = plan(for: session)
        if plan.leadsInspector, !isSectionOpen, !openedByReview, !hasOpenedOnce {
            isSectionOpen = true
            openedByReview = true
            hasOpenedOnce = true
        } else if openedByReview, isSectionOpen, !readiness(of: session).canMakeACard {
            // The words never came: put the section back as it was.
            isSectionOpen = false
            openedByReview = false
        }
        guard wantsMeasuring(plan), let source = session.coachingSource() else { return }
        let place = session.coachingTrackLocation()
        tracks.load(recording: place.recording, sessionDirectory: place.session)
        let eyes = session.coachingGazeLocation()
        gaze.load(recording: eyes.recording, movie: eyes.movie, sessionDirectory: eyes.session, availability: eyes.availability)
        card.refresh(merged(source), includesTracks: tracks.isSettled)
    }

    /// Review has opened the section once, so closing it by hand is not undone.
    private var hasOpenedOnce = false

    // MARK: What the strip and the summary read

    /// The report to read, once the words and the pitch and loudness are in it. The eyes
    /// come later and a report that has them replaces this one. Nil while measuring.
    var glance: CoachingReport? {
        guard card.reportHasTracks, case .ready(let report) = card.state else { return nil }
        return report
    }

    /// Eye contact is still being measured, so a row for it may follow.
    var isMeasuringEyes: Bool {
        switch gaze.state {
        case .idle, .working: return true
        case .ready, .unavailable, .failed: return false
        }
    }
}
