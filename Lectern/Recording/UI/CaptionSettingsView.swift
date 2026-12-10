//
//  CaptionSettingsView.swift
//  Lectern
//
//  The Captions tab of Settings: which speech model words the captions, and the
//  download of the English one.
//

import AppKit
import SwiftUI

struct CaptionSettingsView: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject private var model = CaptionSpeechModelDownloader.shared
    @AppStorage(CaptionSpeechEngineChoice.preferenceKey) private var choice = CaptionSpeechEngineChoice.automatic
    @State private var isConfirmingRemoval = false

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(CaptionParakeetModel.byteCount), countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(t("Speech model for captions"))
                    .font(.system(size: 13, weight: .medium))
                Picker(t("Speech model for captions"), selection: $choice) {
                    ForEach(CaptionSpeechEngineChoice.allCases, id: \.self) { choice in
                        Text(t(choice.displayName)).tag(choice)
                    }
                }
                .labelsHidden()
                .fixedSize()
                note("Automatic uses the English model where it is installed and the script has no Chinese in it.")
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(t(CaptionParakeetModel.displayName))
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text(sizeText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                status
                HStack(spacing: 8) {
                    buttons
                }
                .controlSize(.small)
                note(CaptionParakeetModel.credit)
            }

            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { model.refresh() }
        .confirmationDialog(t("Remove the English speech model?"), isPresented: $isConfirmingRemoval) {
            Button(t("Remove"), role: .destructive) { model.remove() }
            Button(t("Cancel"), role: .cancel) {}
        } message: {
            Text(t("Captions will use the built-in model until it is downloaded again."))
        }
    }

    private func note(_ text: String) -> some View {
        Text(t(text))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var status: some View {
        switch model.state {
        case .checking:
            note("Checking the files…")
        case .notInstalled:
            note("Not downloaded.")
        case .downloading(let fraction):
            HStack(spacing: 8) {
                ProgressView(value: fraction)
                Text("\(Int(fraction * 100))%")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        case .installing:
            note("Checking and copying the files…")
        case .installed:
            note("Installed.")
        case .damaged(let message), .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch model.state {
        case .checking, .installing:
            EmptyView()
        case .downloading:
            Button(t("Cancel")) { model.cancel() }
        case .installed:
            Button(t("Remove")) { isConfirmingRemoval = true }
        case .notInstalled:
            Button(t("Download")) { model.download() }
            chooseFolderButton
        case .failed:
            Button(t("Try again")) { model.download() }
            chooseFolderButton
        case .damaged:
            Button(t("Download again")) { model.download() }
            chooseFolderButton
            Button(t("Remove")) { isConfirmingRemoval = true }
        }
    }

    private var chooseFolderButton: some View {
        Button(t("Choose folder…")) {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.message = t("Choose a folder holding the model's four files.")
            if panel.runModal() == .OK, let folder = panel.url {
                model.importFolder(folder)
            }
        }
    }
}
