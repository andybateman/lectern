//
//  RecordingEditorTidyUpSection.swift
//  Lectern
//
//  Trim pauses, and the list of what has been or could be taken out of a take.
//

import SwiftUI

struct RecordingEditorTidyUpSection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession

    private static let rowHeight: CGFloat = 36
    private static let listHeight: CGFloat = 180

    private static func height(of item: RecordingTidyItem) -> CGFloat {
        item.needsCheck ? rowHeight + 12 : rowHeight
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("Tidy Up"))
                .font(.headline)

            switch session.sound {
            case .listening:
                caption("Listening to the take…")
            case .none:
                caption("This take has no sound to go by.")
            case .heard:
                pauses
                retakes
                let items = session.tidyItems
                ums(items)
                list(items)
            }
        }
    }

    // MARK: Pauses

    @ViewBuilder
    private var pauses: some View {
        HStack(spacing: 8) {
            Label(t("Trim pauses"), systemImage: "scissors")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Toggle(t("Trim pauses"), isOn: trimsPauses)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .help(t("Trim pauses: shorten long silences, each of which can be given back"))

        if session.silences.isEmpty {
            caption("No pauses can be told apart in this take.")
        } else if session.isTrimmingPauses {
            slider("Longer than", value: $session.trimSettings.longerThan, in: RecordingTrimSettings.longerThanRange)
            slider("Leave", value: $session.trimSettings.leave, in: RecordingTrimSettings.leaveRange)
            if !session.capturedOutput.isCameraOnlyRecording {
                caption("Pauses may contain on-screen action.")
            }
        }

        if session.tidyUpSaving >= 0.05 {
            Text(String(format: t("%.1f s shorter"), session.tidyUpSaving))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var trimsPauses: Binding<Bool> {
        Binding(
            get: { session.isTrimmingPauses },
            set: { session.setTrimsPauses($0) }
        )
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        HStack(spacing: 6) {
            Text(t(title))
                .frame(width: 68, alignment: .leading)
            // To the nearest tenth, and one step to undo for each drag.
            Slider(
                value: Binding(
                    get: { value.wrappedValue },
                    set: { value.wrappedValue = ($0 * 10).rounded() / 10 }
                ),
                in: range
            ) { isDragging in
                if !isDragging { session.retrimPauses() }
            }
            .controlSize(.mini)
            .accessibilityLabel(t(title))
            Text(String(format: "%.1f s", value.wrappedValue))
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    // MARK: Retakes

    @ViewBuilder
    private var retakes: some View {
        HStack(spacing: 8) {
            Label(t("Remove retakes"), systemImage: "arrow.counterclockwise")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Toggle(t("Remove retakes"), isOn: Binding(
                get: { session.retakeSwitchIsOn },
                set: { session.setFindsRetakes($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
        }
        .help(t("Remove retakes: where a line of the script was read more than once, keep the last good reading"))

        if session.retakeSwitchIsOn {
            switch session.retakeStatus {
            case .listening:
                caption("Listening for retakes…")
            case .needsModel:
                caption("Finding retakes needs the English caption model, in Caption Settings.")
            case .needsScript:
                caption("Finding retakes needs the script this take was read from.")
            case .none:
                caption("No line was read twice.")
            case .found(let count, let seconds):
                Text(String(format: t(count == 1 ? "%d retake, %.1f s" : "%d retakes, %.1f s"), count, seconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Ums

    @ViewBuilder
    private func ums(_ items: [RecordingTidyItem]) -> some View {
        let suggestions = items.filter { $0.suggestion != nil }
        if session.isFindingWords {
            caption("Listening for ums…")
        } else if !session.hasWords {
            caption("Finding ums needs the English caption model, in Caption Settings.")
        } else if suggestions.isEmpty {
            caption("No ums with a pause either side.")
        } else if suggestions.contains(where: { !$0.isOn }) {
            Button(t("Remove All Ums")) {
                session.removeAllUms()
            }
            .controlSize(.small)
            .help(t("Takes out every um listed. One inside a phrase is not listed."))
        }
    }

    // MARK: The list

    @ViewBuilder
    private func list(_ items: [RecordingTidyItem]) -> some View {
        if !items.isEmpty {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        row(item)
                    }
                }
            }
            .frame(height: min(items.reduce(0) { $0 + Self.height(of: $1) }, Self.listHeight))
        }
    }

    private func row(_ item: RecordingTidyItem) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding(get: { item.isOn }, set: { session.setTidyItem(item, on: $0) })) {
                Text("\(t("Take out")) \(item.note) \(timeString(item.startTime))")
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help(item.isOn ? t("Taken out. Untick to keep it.") : t("Tick to take it out."))

            Button {
                session.reveal(item)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(timeString(item.startTime))  ·  \(String(format: "%.1f s", item.length))")
                        .font(.caption.monospacedDigit())
                    Text(item.note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if item.needsCheck {
                        Text(t("Check this one before switching it on"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(t("Show it on the timeline"))

            Button {
                session.preview(item)
            } label: {
                Image(systemName: "play.circle")
            }
            .buttonStyle(.borderless)
            .help(item.isOn ? t("Play across the cut") : t("Play this part"))
            .accessibilityLabel(item.isOn ? t("Play across the cut") : t("Play this part"))
        }
        .frame(height: Self.height(of: item))
    }

    private func caption(_ message: String) -> some View {
        Text(t(message))
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func timeString(_ seconds: Double) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        return String(format: "%02d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }
}
