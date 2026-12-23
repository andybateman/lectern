//
//  CoachingSummaryPanel.swift
//  Lectern
//
//  The short coaching summary after a Record stop: pace, pauses, eye contact if it
//  could be measured, and the top two things to try. A panel of a fixed height that
//  sits on Review (and, after Export straight away, on the main window), so that
//  it does not move what is under it when it fills in. It reads a report that has
//  been made; it measures nothing and blocks nothing, and it can be dismissed.
//

import SwiftUI

struct CoachingSummaryPanel: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    /// The report to read; nil while it is being measured.
    let report: CoachingReport?
    /// Eye contact is still being measured, so a row for it may follow.
    let isMeasuringEyes: Bool
    /// What to say in place of the report when it is not being measured yet, if anything.
    let waitingNote: String?
    /// Nil where there is no card to go to.
    let onSeeAll: (() -> Void)?
    let onDismiss: () -> Void
    /// Watched so that a threshold changed in Settings re-judges what is said at once.
    @AppStorage(CoachingThresholdStore.key) private var thresholdData = Data()

    static let height: CGFloat = 98

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            if let report {
                content(
                    CoachingSummary.make(report: report, thresholds: CoachingThresholdStore.thresholds(from: thresholdData)),
                    report: report
                )
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(t(waitingNote ?? "Measuring how the take went…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .trailing, spacing: 6) {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .help(t("Dismiss the summary. It does not come back for this take."))
                .accessibilityLabel(t("Dismiss the coaching summary"))
                if let onSeeAll {
                    Button(t("See all"), action: onSeeAll)
                        .controlSize(.small)
                        .help(t("Open the whole coaching card"))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(Color.accentColor.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
    }

    private func content(_ summary: CoachingSummary, report: CoachingReport) -> some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("How the take went"))
                    .font(.caption.weight(.semibold))
                if let reason = summary.notJudgedReason {
                    Text(t(reason))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                } else {
                    ForEach(Array(summary.rows.enumerated()), id: \.offset) { _, row in
                        rowView(row)
                    }
                    if report.eyeContact == nil, isMeasuringEyes {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(t("Eye contact: measuring…"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if summary.notJudgedReason == nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.tryLines.isEmpty ? t("Nothing stood out to try this time.") : t("Try next time"))
                        .font(.caption.weight(.semibold))
                    ForEach(Array(summary.tryLines.enumerated()), id: \.offset) { index, line in
                        Text("\(index + 1). \(line)")
                            .font(.caption)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func rowView(_ row: CoachingSummary.Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol(row.status))
                .foregroundStyle(color(row.status))
                .frame(width: 14)
                .accessibilityHidden(true)
            Text("\(t(row.title)): \(row.text)")
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(row.text)
        }
    }

    private func symbol(_ status: CoachingFinding.Status) -> String {
        switch status {
        case .tryThis: return "lightbulb"
        case .fine: return "checkmark.circle"
        case .notJudged: return "minus.circle"
        }
    }

    private func color(_ status: CoachingFinding.Status) -> Color {
        switch status {
        case .tryThis: return .orange
        case .fine: return .green
        case .notJudged: return .secondary
        }
    }
}
