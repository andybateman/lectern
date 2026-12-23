//
//  CoachingProminence.swift
//  Lectern
//
//  How much Review makes of the coaching card: whether it opens on Coaching with
//  a Things to try strip, and whether a short summary shows after a Record stop.
//  Two settings, both on to start with, and the plain choices that follow from
//  them and from what the take can give. Nothing here measures anything: the
//  strip and the summary read a report that the card has already made.
//
//  When no card can be made (no English speech model, a take with no words or no
//  sound) every choice is "show nothing", whatever the settings say, so Review
//  looks as it did before.
//

import Foundation

// MARK: - Settings

/// The two switches in Settings > Practice. Written to the preferences only once one
/// differs from its default, so an app that never changes them has no trace.
nonisolated struct CoachingProminence: Codable, Equatable, Sendable {
    /// Review opens with the Coaching section open and first, and a strip of things to try.
    var opensReviewOnCoaching = true
    /// A short summary shows on Review after a Record stop.
    var showsSummaryAfterEachTake = true

    init() {}

    init(opensReviewOnCoaching: Bool, showsSummaryAfterEachTake: Bool) {
        self.opensReviewOnCoaching = opensReviewOnCoaching
        self.showsSummaryAfterEachTake = showsSummaryAfterEachTake
    }

    /// Whether a take that goes straight to its export, with no Review, gets the summary on the main
    /// window: the switch is on and the English speech model is what Review would use to find this
    /// take's words (it is installed and the script is not Chinese), which is what a card needs.
    /// (Whether the take has words is only known once it has been listened to.)
    func summaryAfterStraightExport(usesEnglishModel: Bool) -> Bool {
        showsSummaryAfterEachTake && usesEnglishModel
    }

    /// Both switches off: Review and Stop as they were before the strip and the summary.
    static let off = CoachingProminence(opensReviewOnCoaching: false, showsSummaryAfterEachTake: false)

    private enum Keys: String, CodingKey { case opensReviewOnCoaching, showsSummaryAfterEachTake }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        opensReviewOnCoaching = (try? container.decodeIfPresent(Bool.self, forKey: .opensReviewOnCoaching)) ?? true
        showsSummaryAfterEachTake = (try? container.decodeIfPresent(Bool.self, forKey: .showsSummaryAfterEachTake)) ?? true
    }
}

nonisolated struct CoachingProminenceStore {
    static let key = "coachingProminence"

    var store: RecordingExportPreferenceStore = UserDefaults.standard

    var settings: CoachingProminence {
        Self.settings(from: store.data(forKey: Self.key))
    }

    /// The settings in stored data, for a view that watches the key itself.
    /// Nothing, or data that cannot be read, is the defaults.
    static func settings(from data: Data?) -> CoachingProminence {
        data.flatMap { try? JSONDecoder().decode(CoachingProminence.self, from: $0) } ?? CoachingProminence()
    }

    /// Nothing is written while the settings are the defaults.
    func remember(_ settings: CoachingProminence) {
        guard settings != CoachingProminence() else {
            reset()
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        store.set(data, forKey: Self.key)
    }

    func reset() {
        store.set(nil, forKey: Self.key)
    }
}

// MARK: - Can a card be made

/// Whether Review can have a coaching card for the take it shows.
nonisolated enum CoachingReadiness: Equatable, Sendable {
    /// No card can be made: no English speech model, no words in the take, or no sound.
    case unavailable
    /// The words are still being listened for, so a card may follow.
    case listening
    /// The words are known.
    case ready

    /// - Parameters:
    ///   - hasSound: False when the take has no sound or it could not be read.
    ///   - hasWords: The English words of the take are known.
    ///   - isFindingWords: They are still being listened for (only when the model is installed).
    static func of(hasSound: Bool, hasWords: Bool, isFindingWords: Bool) -> CoachingReadiness {
        guard hasSound else { return .unavailable }
        if hasWords { return .ready }
        return isFindingWords ? .listening : .unavailable
    }

    var canMakeACard: Bool { self != .unavailable }
}

// MARK: - What Review shows

/// What Review adds for a take: the Coaching section first and open, a strip of
/// things to try, and the summary after a stop.
nonisolated struct CoachingReviewPlan: Equatable, Sendable {
    /// The Coaching section is open, and first in the inspector.
    var leadsInspector = false
    /// The Things to try strip, across the top of Review.
    var showsStrip = false
    /// The summary, for a take that has just been recorded, until it is dismissed.
    var showsSummary = false

    static let nothing = CoachingReviewPlan()

    var showsAnything: Bool { leadsInspector || showsStrip || showsSummary }

    /// - Parameters:
    ///   - summaryDue: Review was opened by a Record stop and the summary has not been dismissed.
    static func make(settings: CoachingProminence, readiness: CoachingReadiness, summaryDue: Bool) -> CoachingReviewPlan {
        guard readiness.canMakeACard else { return .nothing }
        return CoachingReviewPlan(
            leadsInspector: settings.opensReviewOnCoaching,
            showsStrip: settings.opensReviewOnCoaching,
            showsSummary: settings.showsSummaryAfterEachTake && summaryDue
        )
    }
}

// MARK: - The strip and the summary

/// What the strip says, from a card already made.
nonisolated enum CoachingStrip: Equatable, Sendable {
    /// Up to three Try lines, the findings furthest past their thresholds first.
    case lines([String])
    /// The card was made and nothing stood out.
    case nothingToTry
    /// The card cannot judge this take, and says why.
    case notJudged(String)

    static let lineCount = 3

    static func make(content: CoachingCardContent) -> CoachingStrip {
        if let reason = content.notJudgedReason { return .notJudged(reason) }
        let lines = tryLines(content, limit: lineCount)
        return lines.isEmpty ? .nothingToTry : .lines(lines)
    }

    /// One line for each of the findings furthest past their thresholds, up to `limit`.
    static func tryLines(_ content: CoachingCardContent, limit: Int) -> [String] {
        content.topThree.prefix(limit).map { $0.next ?? $0.said }
    }
}

/// The short summary after a Record stop: pace, pauses, eye contact if it can be
/// measured, and the top two things to try.
nonisolated struct CoachingSummary: Equatable, Sendable {
    nonisolated struct Row: Equatable, Sendable {
        var title: String
        var text: String
        var status: CoachingFinding.Status
    }

    /// Set when the take cannot be judged, and why. No rows then.
    var notJudgedReason: String?
    /// Pace, then pauses, then eye contact when there is a row for it.
    var rows: [Row] = []
    /// Up to two.
    var tryLines: [String] = []

    static let tryLineCount = 2

    static func make(report: CoachingReport, thresholds: CoachingThresholds) -> CoachingSummary {
        let content = CoachingCard.make(report: report, thresholds: thresholds)
        var summary = CoachingSummary()
        if let reason = content.notJudgedReason {
            summary.notJudgedReason = reason
            return summary
        }
        for (id, title) in [("pace", "Pace"), ("pauses", "Pauses")] {
            if let finding = content.findings.first(where: { $0.id == id }) {
                summary.rows.append(Row(title: title, text: finding.said, status: finding.status))
            }
        }
        if let eyes = eyeRow(report: report, content: content, thresholds: thresholds) {
            summary.rows.append(eyes)
        }
        summary.tryLines = CoachingStrip.tryLines(content, limit: tryLineCount)
        return summary
    }

    /// The share of the time the face was found that it was at the lens, as one line.
    /// Nothing when eye contact was not measured or not judged.
    private static func eyeRow(report: CoachingReport, content: CoachingCardContent, thresholds: CoachingThresholds) -> Row? {
        guard let eyes = report.eyeContact,
              let finding = content.findings.first(where: { $0.group == .eyes }),
              finding.status != .notJudged,
              let share = eyes.lookingShare(within: thresholds.clamped().degrees(for: eyes.method))
        else { return nil }
        let percent = Int((share * 100).rounded())
        if eyes.method == .visionHead {
            return Row(
                title: "Facing the lens",
                text: "Your head faced the lens for \(percent)% of the time your face was found. It measures the head, not the eyes.",
                status: finding.status
            )
        }
        return Row(
            title: "Eye contact",
            text: "You looked at the lens for \(percent)% of the time your face was found.",
            status: finding.status
        )
    }
}

// MARK: - After an export

nonisolated extension CapturedRecordingOutput {
    /// The take where it is now: an export tidies the take's raw files into `raw_data`, so a take
    /// that has been exported is looked for there. Nil if it is in neither place.
    func foundAfterExport(fileManager: FileManager = .default) -> CapturedRecordingOutput? {
        if fileManager.fileExists(atPath: outputURL.path) { return self }
        let moved = sessionDirectory
            .appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
            .appendingPathComponent(outputURL.lastPathComponent)
        guard fileManager.fileExists(atPath: moved.path) else { return nil }
        return CapturedRecordingOutput(outputURL: moved, cameraURL: nil, overlayMetadataURL: nil)
    }
}
