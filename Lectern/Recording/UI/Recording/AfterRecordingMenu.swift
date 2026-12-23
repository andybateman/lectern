//
//  AfterRecordingMenu.swift
//  Lectern
//
//  The "After recording" choice in the recording bar: the export choices made
//  before the take, which the editor starts from and which a take exported
//  straight away uses.
//

import SwiftUI

struct AfterRecordingMenu: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    /// Read from the same place as the editor, so a change in either shows in the other.
    @AppStorage(RecordingExportPreferences.key) private var storedSettings = Data()
    @AppStorage(RecordingStraightExportPreference.key) private var exportsStraightAway = false
    @State private var eyeContact: GazeAvailability?

    let showsTitle: Bool

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var settings: RecordingExportSettings {
        _ = storedSettings
        return RecordingExportPreferences().settings
    }

    private var isEyeContactAvailable: Bool {
        eyeContact?.isAvailable == true
    }

    var body: some View {
        Menu {
            Toggle(t("Captions"), isOn: Binding(
                get: { settings.captionsEnabled },
                set: { isOn in RecordingExportPreferences().change { $0.captionsEnabled = isOn } }
            ))

            Toggle(t("Eye contact"), isOn: Binding(
                get: { settings.eyeContactEnabled && isEyeContactAvailable },
                set: { isOn in RecordingExportPreferences().change { $0.eyeContactEnabled = isOn } }
            ))
            .disabled(!isEyeContactAvailable)

            if let reason = eyeContact?.unavailableReason {
                Text(t(reason))
            }

            Divider()

            Toggle(t("Custom"), isOn: presetBinding(id: ""))
            ForEach(RecordingExportPreset.builtIn) { preset in
                Toggle(t(preset.displayName), isOn: presetBinding(id: preset.id))
            }

            Divider()

            Toggle(t("Export straight away"), isOn: $exportsStraightAway)
            Text(t("Camera-only takes only. Skips the editor and exports the whole take, so pauses are not trimmed."))
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .medium))
                if showsTitle {
                    Text(t("After recording"))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(t("After recording: captions, eye contact and the export preset, and whether a camera-only take is exported without opening the editor"))
        .accessibilityLabel(t("After recording"))
        .onAppear {
            eyeContact = GazeAvailability.check()
        }
    }

    /// A tick on the one in use, as the other menus of the bar have.
    private func presetBinding(id: String) -> Binding<Bool> {
        Binding(
            get: { settings.presetID == id },
            set: { _ in RecordingExportPreferences().change { $0.presetID = id } }
        )
    }
}
