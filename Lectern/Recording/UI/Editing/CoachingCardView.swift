//
//  CoachingCardView.swift
//  Lectern
//
//  Draws a coaching card: the things to try first, then a row for each thing
//  measured, each with what happened and one thing to try next time. No score.
//

import SwiftUI

struct CoachingCardView: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    let content: CoachingCardContent

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let reason = content.notJudgedReason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                firstThings
                ForEach(CoachingFinding.Group.allCases, id: \.self) { group in
                    section(group)
                }
            }

            ForEach(content.notes, id: \.self) { note in
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 8) {
                Text(CoachingCardContent.footer)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(t("Change thresholds…")) {
                    NotificationCenter.default.post(name: .openSettings, object: SettingsTab.practice)
                }
                .controlSize(.small)
                .help(t("Settings > Practice sets what counts as fast, a pause or too many ums"))
            }
        }
    }

    // MARK: First things to try

    @ViewBuilder
    private var firstThings: some View {
        let top = content.topThree
        VStack(alignment: .leading, spacing: 4) {
            Text(top.isEmpty ? t("Nothing stood out to try this time.") : t("Things to try"))
                .font(.subheadline.weight(.semibold))
            ForEach(Array(top.enumerated()), id: \.element.id) { index, finding in
                Text("\(index + 1). \(finding.next ?? finding.said)")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    // MARK: Rows

    @ViewBuilder
    private func section(_ group: CoachingFinding.Group) -> some View {
        let rows = content.findings.filter { $0.group == group }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(t(group.rawValue))
                    .font(.subheadline.weight(.semibold))
                ForEach(rows) { finding in
                    row(finding)
                }
                if group == .pace, content.sentenceRows.contains(where: { $0.wordsPerMinute != nil }) {
                    sentences
                }
            }
        }
    }

    private func row(_ finding: CoachingFinding) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol(finding.status))
                .foregroundStyle(color(finding.status))
                .frame(width: 16)
                .accessibilityLabel(label(finding.status))
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.title)
                    .font(.caption.weight(.semibold))
                Text(finding.said)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if finding.status == .tryThis, let next = finding.next {
                    Text("\(t("Try")): \(next)")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func symbol(_ status: CoachingFinding.Status) -> String {
        switch status {
        case .fine: return "checkmark.circle"
        case .tryThis: return "lightbulb"
        case .notJudged: return "minus.circle"
        }
    }

    private func color(_ status: CoachingFinding.Status) -> Color {
        switch status {
        case .fine: return .green
        case .tryThis: return .orange
        case .notJudged: return .secondary
        }
    }

    private func label(_ status: CoachingFinding.Status) -> String {
        switch status {
        case .fine: return t("Fine")
        case .tryThis: return t("Something to try")
        case .notJudged: return t("Not judged")
        }
    }

    // MARK: Pace by sentence

    private static let barFullAt = 360.0

    private var sentences: some View {
        DisclosureGroup(t("Pace by sentence")) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(content.sentenceRows) { row in
                    HStack(spacing: 6) {
                        Text(row.opening)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        GeometryReader { box in
                            Capsule()
                                .fill(row.isRushed ? Color.orange : Color.secondary.opacity(row.isJudged ? 0.5 : 0.25))
                                .frame(width: box.size.width * min(1, (row.wordsPerMinute ?? 0) / Self.barFullAt))
                        }
                        .frame(width: 60, height: 5)
                        Text(row.wordsPerMinute.map { String(Int($0.rounded())) } ?? "–")
                            .monospacedDigit()
                            .frame(width: 30, alignment: .trailing)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 4)
        }
        .font(.caption)
    }
}
