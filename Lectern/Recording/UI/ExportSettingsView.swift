//
//  ExportSettingsView.swift
//  Lectern
//
//  The Export tab of Settings: where named copies are saved, the name and
//  role for the name caption, and the logos.
//

import AppKit
import SwiftUI

struct ExportSettingsView: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    /// Watched so that the view follows the choice.
    @AppStorage(RecordingExportFolderStore.key) private var folderData = Data()
    @AppStorage(LowerThirdPreferences.nameKey) private var captionName = ""
    @AppStorage(LowerThirdPreferences.roleKey) private var captionRole = ""
    @AppStorage(LowerThirdPreferences.secondsKey) private var captionSeconds = LowerThirdConfiguration.defaultVisibleSeconds
    @AppStorage(LowerThirdPreferences.themeKey) private var captionThemeID = ""

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var folder: URL? {
        folderData.isEmpty ? nil : RecordingExportFolderStore().folder
    }

    var body: some View {
        ScrollView { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(t("Folder for named copies"))
                    .font(.system(size: 13, weight: .medium))

                if let folder {
                    Text((folder.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !FileManager.default.fileExists(atPath: folder.path) {
                        Label(t("This folder is not there at the moment."), systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text(t("None chosen: copies stay in each take's folder."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button(t("Choose folder…")) {
                        chooseFolder()
                    }
                    if folder != nil {
                        Button(t("Use the take's folder")) {
                            RecordingExportFolderStore().clear()
                        }
                    }
                }
                .controlSize(.small)

                Text(t("An export with Named MP4 copy on saves a copy called by the recording date and page title, such as 2026-12-09 Team update.mp4, with its captions and transcript. Nothing already there is replaced."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            nameCaptionSection

            Divider()

            LogosSettingsSection()

            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var nameCaptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("Name caption"))
                .font(.system(size: 13, weight: .medium))

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text(t("Name")).font(.system(size: 12)).foregroundStyle(.secondary)
                    TextField(t("Name"), text: $captionName)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text(t("Role")).font(.system(size: 12)).foregroundStyle(.secondary)
                    TextField(t("Role"), text: $captionRole)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text(t("Show for")).font(.system(size: 12)).foregroundStyle(.secondary)
                    Stepper(
                        t("\(Int(captionSeconds)) seconds"),
                        value: $captionSeconds,
                        in: LowerThirdConfiguration.visibleSecondsRange,
                        step: 1
                    )
                    .font(.system(size: 12))
                }
                GridRow {
                    Text(t("Style")).font(.system(size: 12)).foregroundStyle(.secondary)
                    Picker(t("Style"), selection: $captionThemeID) {
                        ForEach(LowerThirdTheme.all, id: \.id) { theme in
                            Text(t(theme.displayName)).tag(theme.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200, alignment: .leading)
                }
            }
            .controlSize(.small)

            LowerThirdPreview(configuration: LowerThirdPreferences.configuration())
                .frame(maxWidth: 360)

            Text(t(LowerThirdFonts.nameFontDescription(for: LowerThirdTheme.theme(id: captionThemeID))))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Text(t("The editor has a Name caption switch for each export. It starts off every time."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = t("Choose")
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        RecordingExportFolderStore().choose(url)
    }
}

/// The name caption over a grey 16:9 tile, as it sits in the frame with
/// captions on.
private struct LowerThirdPreview: View {
    let configuration: LowerThirdConfiguration?

    private static let frame = CGSize(width: 1280, height: 720)

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / Self.frame.width
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.gray.opacity(0.35))
                if let configuration {
                    let layout = ExportOverlayLayout(frameSize: Self.frame, captionsEnabled: true)
                    if let image = LowerThirdRenderer.image(for: configuration, layout: layout) {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .frame(width: Double(image.width) * scale, height: Double(image.height) * scale)
                            .offset(
                                x: layout.lowerThirdOrigin.x * scale,
                                y: proxy.size.height - (layout.lowerThirdOrigin.y + Double(image.height)) * scale
                            )
                    }
                } else {
                    Text("Type a name to see it")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .aspectRatio(Self.frame.width / Self.frame.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
