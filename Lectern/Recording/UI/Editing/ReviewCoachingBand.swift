//
//  ReviewCoachingBand.swift
//  Lectern
//
//  The coaching card made prominent in Review: a slim strip of up to three things
//  to try across the top, and, after a Record stop, a short summary in its place
//  (CoachingSummaryPanel) until it is dismissed. Both read the report that the Coaching section's
//  measuring has made (see ReviewCoaching); neither measures. Each has a fixed
//  height, so it does not move Review when it fills in. When no card can be made
//  neither is drawn.
//

import SwiftUI

/// Starts the measuring when something wants it, and opens the Coaching section when Review should
/// open on it. Draws nothing.
struct ReviewCoachingDriver: View {
    @ObservedObject var session: RecordingEditSession
    @ObservedObject var coaching: ReviewCoaching

    var body: some View {
        let key = coaching.measuringKey(for: session)
        let plan = coaching.plan(for: session)
        return Color.clear
            .frame(width: 0, height: 0)
            .onAppear { coaching.step(session) }
            .onChange(of: key) { coaching.step(session) }
            .onChange(of: plan) { coaching.step(session) }
    }
}

struct ReviewCoachingBand: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    /// What to show, decided by Review from the take. The band does not watch the take itself, so
    /// that the playhead moving does not draw it again.
    let plan: CoachingReviewPlan
    @ObservedObject var coaching: ReviewCoaching
    /// Watched so that a threshold changed in Settings re-judges what is said at once.
    @AppStorage(CoachingThresholdStore.key) private var thresholdData = Data()

    static let stripHeight: CGFloat = 34

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var thresholds: CoachingThresholds {
        CoachingThresholdStore.thresholds(from: thresholdData)
    }

    var body: some View {
        if plan.showsSummary {
            CoachingSummaryPanel(
                report: coaching.glance,
                isMeasuringEyes: coaching.isMeasuringEyes,
                waitingNote: nil,
                onSeeAll: { coaching.seeAll() },
                onDismiss: { coaching.dismissSummary() }
            )
        } else if plan.showsStrip {
            strip
                .frame(height: Self.stripHeight)
        }
    }

    // MARK: Strip

    private var strip: some View {
        HStack(spacing: 12) {
            Image(systemName: "lightbulb")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(t("Things to try"))
                .font(.caption.weight(.semibold))
                .fixedSize()

            if let report = coaching.glance {
                stripContent(CoachingStrip.make(content: CoachingCard.make(report: report, thresholds: thresholds)))
            } else {
                ProgressView()
                    .controlSize(.mini)
                Text(t("Coaching…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            seeAllButton
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(Color.accentColor.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func stripContent(_ strip: CoachingStrip) -> some View {
        switch strip {
        case .lines(let lines):
            HStack(spacing: 14) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    Text("\(index + 1). \(line)")
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(line)
                }
                // Fewer than three lines leave the rest of the strip empty, not stretched.
                ForEach(lines.count..<CoachingStrip.lineCount, id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
        case .nothingToTry:
            oneLine(t("Nothing stood out to try this time."))
        case .notJudged(let reason):
            oneLine(t(reason))
        }
    }

    private func oneLine(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var seeAllButton: some View {
        Button(t("See all")) { coaching.seeAll() }
            .controlSize(.small)
            .help(t("Open the whole coaching card"))
    }
}
