//
//  RecordingEditorFluffSection.swift
//  Lectern
//
//  The lines marked as fluffed while recording, each with the cut offered for
//  it. Nothing is cut without being listed here, and each can be switched off.
//

import SwiftUI

struct RecordingEditorFluffSection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        if !session.fluffMarks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(t("Fluffed Lines"))
                        .font(.headline)
                    if session.isFindingFluffs {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                ForEach(session.fluffMarks) { mark in
                    let removals = session.edit.removals.filter { $0.markID == mark.id }
                    if removals.isEmpty {
                        unplaced(mark)
                    } else {
                        ForEach(removals) { removal in
                            row(removal)
                        }
                    }
                }
            }
        }
    }

    private func row(_ removal: RecordingEditRemoval) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Toggle(t("Cut it"), isOn: Binding(
                    get: { removal.isEnabled },
                    set: { session.setRemoval(removal.id, enabled: $0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .help(t("On leaves this out of the export"))

                Text("\(timeString(removal.startTime)) · \(String(format: "%.1f", removal.endTime - removal.startTime)) s")
                    .font(.caption.monospacedDigit())

                Spacer()

                Button {
                    session.play(removal: removal)
                } label: {
                    Image(systemName: "play.circle")
                }
                .buttonStyle(.borderless)
                .help(t("Play it"))
                .accessibilityLabel(t("Play it"))
            }

            if removal.confidence == .low {
                Text(t("Check this one before switching it on"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let note = removal.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(note)
            }
        }
    }

    /// A mark with no cut: where it is and why.
    private func unplaced(_ mark: RecordingTakeMark) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(timeString(mark.time))
                    .font(.caption.monospacedDigit())
                Spacer()
                Button(t("Go to")) {
                    session.pause()
                    session.seek(toSource: max(0, mark.time - 2))
                }
                .controlSize(.mini)
            }

            if let problem = session.fluffProblems[mark.id] {
                Text(t(problem))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func timeString(_ seconds: Double) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
}
