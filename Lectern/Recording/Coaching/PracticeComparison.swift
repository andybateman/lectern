//
//  PracticeComparison.swift
//  Lectern
//
//  Puts a practice run beside the last few runs of the same page. It reads the
//  numbers stored in each report and judges them with the thresholds in force
//  now, so changing a threshold changes the comparison of old runs too. Only
//  measures of the whole run are compared; a line-by-line comparison would need
//  the page to be unchanged, which is not asked of it here.
//
//  The words say which way a number moved and, where one way is plainly the
//  easier one to listen to, whether that is closer to what the card asks for.
//  They never score.
//

import Foundation

nonisolated struct PracticeComparisonRow: Equatable, Sendable, Identifiable {
    nonisolated enum Direction: Equatable, Sendable {
        case better
        case worse
        case same
        /// Moved, but neither way is better; or one side was not measured.
        case neutral
    }

    var id: String
    var title: String
    /// The earlier runs, oldest first, then this run, as they read on the card: "211", "203", "196".
    var values: [String]
    /// Plain words for how this run differs from the one before it.
    var change: String
    var direction: Direction
}

nonisolated enum PracticeComparison {
    /// How many earlier runs sit beside the new one.
    static let earlierRuns = 3

    private enum Kind {
        /// Better the nearer it is to a band.
        case nearBand(low: Double, high: Double)
        case lowerIsBetter
        case higherIsBetter
        /// Either way is as good: only said which way it moved.
        case neutral
    }

    private struct Measure {
        var id: String
        var title: String
        var value: (CoachingReport, CoachingThresholds) -> Double?
        var digits: Int
        /// Smaller moves than this are "about the same".
        var tolerance: Double
        var kind: (CoachingThresholds) -> Kind
        var better: String
        var worse: String
    }

    private static let measures: [Measure] = [
        Measure(
            id: "pace", title: "Pace (words a minute)",
            value: { report, _ in report.wordsPerMinute },
            digits: 0, tolerance: 3,
            kind: { .nearBand(low: $0.paceTargetLow, high: $0.paceTargetHigh) },
            better: "closer to a calm pace", worse: "further from a calm pace"
        ),
        Measure(
            id: "pauses", title: "Pauses a minute",
            value: { report, _ in perMinute(report.pauses.count, in: report) },
            digits: 1, tolerance: 1,
            kind: { _ in .neutral },
            better: "more pauses", worse: "fewer pauses"
        ),
        Measure(
            id: "pitch", title: "Pitch movement (semitones)",
            value: { report, _ in report.prosody?.pitchSpread },
            digits: 1, tolerance: 0.3,
            kind: { _ in .higherIsBetter },
            better: "more movement", worse: "less movement"
        ),
        Measure(
            id: "rising", title: "Statements ending up",
            value: { report, thresholds in
                guard let prosody = report.prosody, !prosody.endings.isEmpty else { return nil }
                return Double(prosody.endings.filter { !$0.isQuestion && ($0.change ?? 0) > thresholds.endingLevelBand }.count)
            },
            digits: 0, tolerance: 0.5,
            kind: { _ in .lowerIsBetter },
            better: "fewer going up", worse: "more going up"
        ),
        Measure(
            id: "loudness", title: "Volume movement (dB)",
            value: { report, _ in report.prosody?.loudnessSpread },
            digits: 1, tolerance: 0.5,
            kind: { _ in .neutral },
            better: "the volume moved more", worse: "the volume moved less"
        ),
        Measure(
            id: "trailing", title: "Sentences trailing off",
            value: { report, thresholds in
                guard let prosody = report.prosody, prosody.trailingJudged > 0 else { return nil }
                return Double(prosody.trailing.filter { $0.drop >= thresholds.trailOffDrop }.count)
            },
            digits: 0, tolerance: 0.5,
            kind: { _ in .lowerIsBetter },
            better: "fewer tailing off", worse: "more tailing off"
        ),
        Measure(
            id: "fillers", title: "Ums and uhs a minute",
            value: { report, _ in perMinute(report.fillers.count, in: report) },
            digits: 1, tolerance: 0.5,
            kind: { _ in .lowerIsBetter },
            better: "fewer ums", worse: "more ums"
        ),
        // The eyes and the head are two measures, and each takes only runs measured its own way, so a
        // run is never set beside one made the other way: its row has no number for those runs.
        Measure(
            id: "eyes", title: "Eyes on the lens (% of the time your face was found)",
            value: { report, thresholds in
                guard let eyes = report.eyeContact, eyes.method == .lockedGaze, eyes.faceSeconds >= 5 else { return nil }
                return eyes.lookingShare(within: thresholds.lookingWithinDegrees).map { $0 * 100 }
            },
            digits: 0, tolerance: 3,
            kind: { _ in .higherIsBetter },
            better: "more time looking at the lens", worse: "less time looking at the lens"
        ),
        Measure(
            id: "head", title: "Head facing the lens, not the eyes (% of the time your face was found)",
            value: { report, thresholds in
                guard let eyes = report.eyeContact, eyes.method == .visionHead, eyes.faceSeconds >= 5 else { return nil }
                return eyes.lookingShare(within: thresholds.facingWithinDegrees).map { $0 * 100 }
            },
            digits: 0, tolerance: 3,
            kind: { _ in .higherIsBetter },
            better: "more time facing the lens", worse: "less time facing the lens"
        ),
        Measure(
            id: "skipped", title: "Lines skipped",
            value: { report, thresholds in
                report.hasScript ? Double(report.lines.filter { $0.share < thresholds.skippedBelow }.count) : nil
            },
            digits: 0, tolerance: 0.5,
            kind: { _ in .lowerIsBetter },
            better: "fewer lines skipped", worse: "more lines skipped"
        )
    ]

    private static func perMinute(_ count: Int, in report: CoachingReport) -> Double? {
        guard report.spokenSeconds >= 10 else { return nil }
        return Double(count) * 60 / report.spokenSeconds
    }

    /// One row for each measure that this run and at least one earlier run have.
    /// Nothing at all for a first run.
    ///
    /// - Parameters:
    ///   - earlier: The reports of earlier runs of the page, oldest first. Only the last few are shown.
    ///   - current: The run just made.
    static func rows(earlier: [CoachingReport], current: CoachingReport, thresholds: CoachingThresholds) -> [PracticeComparisonRow] {
        let thresholds = thresholds.clamped()
        let shown = Array(earlier.suffix(earlierRuns))
        guard !shown.isEmpty else { return [] }

        var rows: [PracticeComparisonRow] = []
        for measure in measures {
            let now = measure.value(current, thresholds)
            let before = shown.map { measure.value($0, thresholds) }
            guard now != nil, before.contains(where: { $0 != nil }) else { continue }
            let (direction, words) = judge(now: now, last: before.last.flatMap { $0 }, measure: measure, thresholds: thresholds)
            rows.append(PracticeComparisonRow(
                id: measure.id,
                title: measure.title,
                values: (before + [now]).map { format($0, digits: measure.digits) },
                change: words,
                direction: direction
            ))
        }
        return rows
    }

    private static func judge(
        now: Double?,
        last: Double?,
        measure: Measure,
        thresholds: CoachingThresholds
    ) -> (PracticeComparisonRow.Direction, String) {
        guard let now, let last else { return (.neutral, "no run to compare with") }
        let same = (PracticeComparisonRow.Direction.same, "about the same")

        switch measure.kind(thresholds) {
        case .nearBand(let low, let high):
            let before = max(0, low - last, last - high)
            let after = max(0, low - now, now - high)
            guard abs(after - before) > measure.tolerance else { return same }
            return after < before ? (.better, measure.better) : (.worse, measure.worse)
        case .lowerIsBetter:
            guard abs(now - last) > measure.tolerance else { return same }
            return now < last ? (.better, measure.better) : (.worse, measure.worse)
        case .higherIsBetter:
            guard abs(now - last) > measure.tolerance else { return same }
            return now > last ? (.better, measure.better) : (.worse, measure.worse)
        case .neutral:
            guard abs(now - last) > measure.tolerance else { return same }
            // Said as what happened, with no judgement in it.
            return now > last ? (.neutral, measure.better) : (.neutral, measure.worse)
        }
    }

    private static func format(_ value: Double?, digits: Int) -> String {
        guard let value else { return "–" }
        return String(format: "%.\(digits)f", value)
    }

    /// The page's words have changed since an earlier run, so a measure that
    /// depends on the words (lines skipped) is not a fair comparison.
    static func pageChanged(since earlier: [PracticeRunRecord], scriptHash: String) -> Bool {
        earlier.suffix(earlierRuns).contains { !$0.scriptHash.isEmpty && !scriptHash.isEmpty && $0.scriptHash != scriptHash }
    }
}
