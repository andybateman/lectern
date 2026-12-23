//
//  PracticeCardView.swift
//  Lectern
//
//  What the main window shows in the place of the script when a practice run
//  stops: the coaching card for the run, then how it compares with the last runs
//  of the same page, a button to watch the run back, one to go back to the
//  script and one to practise the page again. The card is worked out when it is
//  drawn from the stored numbers and the thresholds in force, so a threshold
//  changed in Settings changes the words at once.
//

import SwiftUI

struct PracticeCardView: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: PracticeSession
    let onBackToScript: () -> Void
    let onPracticeAgain: () -> Void
    /// Watched so that a threshold changed in Settings re-judges the card at once.
    @AppStorage(CoachingThresholdStore.key) private var thresholdData = Data()

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    /// The run has been judged or has failed, so it can be run again. A run still being measured
    /// is deleted if the card is left, so it is not offered another one.
    private var canPracticeAgain: Bool {
        if case .working = session.phase { return false }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    onBackToScript()
                } label: {
                    Label(t("Back to script"), systemImage: "chevron.left")
                }
                .controlSize(.small)
                .help(t(backHelp))
                .accessibilityLabel(t("Close the practice card and go back to the script"))

                Text(t("Practice"))
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            HStack {
                if case .ready(let result) = session.phase, let video = result.videoURL {
                    Button(t("Watch it back")) { session.watch(video) }
                        .help(t("Opens the last run in your video player"))
                }
                Spacer()
                Button(t("Back to script"), action: onBackToScript)
                Button(t("Practise again"), action: onPracticeAgain)
                    .disabled(!canPracticeAgain)
                    .help(t("Read this page through the camera again"))
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var backHelp: String {
        if case .working = session.phase {
            return "Back to the script. The run is deleted if its card is not ready yet."
        }
        return "Back to the script. The run stays kept for this page."
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .idle:
            EmptyView()
        case .working(let message):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(t(message))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .needsModel:
            VStack(alignment: .leading, spacing: 6) {
                note("Practice needs the English speech model to hear the words. Captions settings has it. This run was not kept.")
                Button(t("Open Settings…"), action: RecordingReview.openCaptionSettings)
                    .controlSize(.small)
            }
        case .failed(let reason):
            note("\(reason) This run was not kept.")
        case .ready(let result):
            ready(result)
        }
    }

    private func ready(_ result: PracticeResult) -> some View {
        let thresholds = CoachingThresholdStore.thresholds(from: thresholdData)
        return VStack(alignment: .leading, spacing: 14) {
            Text(t("How the run went"))
                .font(.headline)
            CoachingCardView(content: CoachingCard.make(report: result.report, thresholds: thresholds))
            comparison(result, thresholds: thresholds)
            Text(storedLine(result))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Compared with earlier runs

    @ViewBuilder
    private func comparison(_ result: PracticeResult, thresholds: CoachingThresholds) -> some View {
        let rows = PracticeComparison.rows(
            earlier: result.earlier.map(\.report),
            current: result.report,
            thresholds: thresholds
        )
        VStack(alignment: .leading, spacing: 8) {
            Text(t("Compared with the last runs of this page"))
                .font(.headline)
            if result.earlier.isEmpty {
                note("This is the first run kept for this page. The next one will be set beside it.")
            } else if rows.isEmpty {
                note("There was not enough in common with the earlier runs to compare.")
            } else {
                ForEach(rows) { row in
                    comparisonRow(row)
                }
                if PracticeComparison.pageChanged(since: result.earlier, scriptHash: result.scriptHash) {
                    note("The page has changed since an earlier run, so lines skipped may not compare fairly.")
                }
            }
        }
    }

    private func comparisonRow(_ row: PracticeComparisonRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t(row.title))
                .font(.caption.weight(.semibold))
            HStack(spacing: 8) {
                Text(row.values.joined(separator: ", "))
                    .font(.caption.monospacedDigit())
                Text(t(row.change))
                    .font(.caption)
                    .foregroundStyle(color(row.direction))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func color(_ direction: PracticeComparisonRow.Direction) -> Color {
        switch direction {
        case .better: return .green
        case .worse: return .orange
        case .same, .neutral: return .secondary
        }
    }

    // MARK: Parts

    private func storedLine(_ result: PracticeResult) -> String {
        let settings = PracticeSettingsStore().settings
        let video = result.videoURL == nil
            ? t("The run's video was not kept.")
            : t("The video of this run is kept until your next run of this page.")
        return "\(t("This run is kept for this page: the last")) \(settings.runsPerPage) \(t("runs, for up to")) \(settings.keepDays) \(t("days. It is not in Review or any project.")) \(video)"
    }

    private func note(_ message: String) -> some View {
        Text(t(message))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
