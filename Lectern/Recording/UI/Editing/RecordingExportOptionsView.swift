//
//  RecordingExportOptionsView.swift
//  Lectern
//
//  The export choices, shared by the editor and the Re-export sheet.
//

import AppKit
import SwiftUI

struct RecordingExportOptionsView: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @Binding var settings: RecordingExportSettings
    let capturedOutput: CapturedRecordingOutput
    /// The size of the recorded picture.
    let sourceSize: CGSize
    /// Nil where Settings cannot be opened, as from inside another sheet.
    var openCaptionSettings: (() -> Void)? = nil
    /// The time of the recording the playhead is at, where there is a playhead
    /// to take the thumbnail from. Nil in the Re-export sheet.
    var currentFrameTime: (() -> Double)?
    /// The edit has clips played in sequence, so the logo can be asked to show over them.
    var hasClipsInSequence = false

    /// Watched so that a name chosen in Settings shows here straight away.
    @AppStorage(LowerThirdPreferences.nameKey) private var captionName = ""
    @State private var eyeContact: GazeAvailability?
    @State private var logoPresets: [LogoPreset] = []
    @State private var scriptHasChinese = false
    @ObservedObject private var speechModel = CaptionSpeechModelDownloader.shared
    @AppStorage(CaptionSpeechEngineChoice.preferenceKey) private var captionEngine = CaptionSpeechEngineChoice.automatic
    /// Watched so that a folder chosen in Settings shows here straight away.
    @AppStorage(RecordingExportFolderStore.key) private var deliveryFolderData = Data()

    /// Whether this take can have eye contact on this Mac.
    static func eyeContactAvailability(for capturedOutput: CapturedRecordingOutput) -> GazeAvailability {
        capturedOutput.cameraURL != nil || capturedOutput.isCameraOnlyRecording
            ? GazeAvailability.check()
            : .unavailable(reason: GazeAvailability.noCameraReason)
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("Export Settings"))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            presetRow

            if let preset = settings.preset {
                Text(t(preset.summary))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                qualityRows
            }

            aspectRow

            captionsRow

            eyeContactRow

            nameCaptionRow

            logoRow

            thumbnailRow

            ExportAudioRows(settings: $settings, capturedOutput: capturedOutput)

            namedCopyRow

            HStack(spacing: 8) {
                Label(t("Expected Video Size"), systemImage: "rectangle.dashed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(settings.applyingPreset().outputDimensionsText(for: sourceSize))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            if let note = settings.notEnlargedNote(for: sourceSize) {
                Text(t(note))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var presetRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(t("Preset"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker(t("Preset"), selection: $settings.presetID) {
                Text(t("Custom")).tag("")
                ForEach(RecordingExportPreset.builtIn) { preset in
                    Text(t(preset.displayName)).tag(preset.id)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help(t("Preset: Custom, or settings chosen for where the video goes"))
        }
    }

    @ViewBuilder
    private var qualityRows: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(t("Resolution"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker(t("Resolution"), selection: $settings.resolutionPreset) {
                ForEach(RecordingExportResolutionPreset.allCases) { preset in
                    Text(t(preset.displayName)).tag(preset)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help(t("Resolution of the exported video"))
        }

        VStack(alignment: .leading, spacing: 5) {
            Text(t("Bitrate"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker(t("Bitrate"), selection: $settings.bitRatePreset) {
                ForEach(RecordingExportBitRatePreset.allCases) { preset in
                    Text(t(preset.displayName)).tag(preset)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help(t("Bitrate of the exported video: higher is sharper and larger"))
        }
    }

    private var aspectRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(t("Shape"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker(t("Shape"), selection: $settings.aspectRatio) {
                ForEach(RecordingExportAspectRatio.allCases) { aspect in
                    Text(t(aspect.displayName)).tag(aspect)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help(t("Shape of the exported video: its own, 16:9, square or tall for a phone"))

            if settings.aspectRatio != .original {
                Text(t(aspectHint))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var aspectHint: String {
        capturedOutput.isCameraOnlyRecording
            ? "Cropped around your face."
            : "A screen is fitted whole inside the frame; the camera is cropped to fill it."
    }

    private var captionsRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(t("Captions"), systemImage: "captions.bubble")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Toggle(t("Captions"), isOn: $settings.captionsEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }

            if settings.captionsEnabled {
                speechModelLine

                Toggle(t("Also save WebVTT (.vtt)"), isOn: $settings.webVTTEnabled)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.caption)
                    .help(t("Also save WebVTT: a caption file for Microsoft Stream"))

                captionStyleRow
                captionPlacementRow
                captionSizeRow
            }
        }
        .help(t("Captions: burnt into the exported video, with a matching .srt and transcript (.txt)"))
        .onAppear {
            scriptHasChinese = Self.scriptHasChinese(for: capturedOutput)
        }
    }

    private var captionStyleRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(t("Caption style"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Picker(t("Caption style"), selection: $settings.captionAppearance) {
                    ForEach(CaptionAppearance.allCases) { appearance in
                        Text(t(appearance.displayName)).tag(appearance)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            Text(t(settings.captionAppearance.detail))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .help(t("Caption style: how the captions look in the video. The .srt and .vtt files are the same for every style."))
    }

    private var captionPlacementRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(t("Caption position"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Picker(t("Caption position"), selection: $settings.captionPlacement) {
                    ForEach(CaptionPlacement.allCases) { placement in
                        Text(t(placement.displayName)).tag(placement)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            if settings.captionPlacement != .lower {
                Text(t(settings.captionPlacement.detail))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help(t("Caption position: where the captions sit in the picture. The name caption keeps clear of them in every shape."))
    }

    private var captionSizeRow: some View {
        HStack(spacing: 8) {
            Text(t("Caption size"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Picker(t("Caption size"), selection: $settings.captionSize) {
                ForEach(CaptionSize.allCases) { size in
                    Text(t(size.displayName)).tag(size)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
        .help(t("Caption size: the size of the caption text. Larger text breaks into shorter lines, in the .srt as well."))
    }

    @ViewBuilder
    private var speechModelLine: some View {
        // The downloader's state changes when the model comes or goes.
        let isInstalled = !speechModel.state.isBusy && CaptionParakeetModel.installedDirectory() != nil
        let line = CaptionSpeechEngineSelector.description(
            choice: captionEngine,
            scriptHasChinese: scriptHasChinese,
            englishModelInstalled: isInstalled
        )
        Text(t(line.text))
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
        if line.offersDownload, let openCaptionSettings {
            Button(t("Open Settings…"), action: openCaptionSettings)
                .buttonStyle(.link)
                .font(.caption2)
                .help(t("Open Settings, to download the English speech model"))
        }
    }

    static func scriptHasChinese(for capturedOutput: CapturedRecordingOutput) -> Bool {
        let script = RecordingCaptionScript.existingURL(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        )
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map(CaptionText.scriptWords(from:)) ?? []
        return !CaptionEnglishDecoder.applies(to: script)
    }

    private var namedCopyRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(t("Named MP4 copy"), systemImage: "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Toggle(t("Named MP4 copy"), isOn: namedCopyBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(settings.preset?.savesNamedCopy != nil)
            }

            if namedCopyBinding.wrappedValue {
                Text(namedCopyDestination)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help(t("Named MP4 copy: also saved with the recording date and page title, with its caption and transcript files"))
    }

    /// What the preset decides, without forgetting what was chosen.
    private var namedCopyBinding: Binding<Bool> {
        Binding(
            get: { settings.applyingPreset().delivery.savesNamedCopy },
            set: { settings.delivery.savesNamedCopy = $0 }
        )
    }

    private var namedCopyDestination: String {
        guard !deliveryFolderData.isEmpty, let folder = RecordingExportFolderStore().folder else {
            return t("Saved in the take's folder. Settings > Export chooses another.")
        }
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return t("\(folder.lastPathComponent) is not there, so the copy goes in the take's folder.")
        }
        return t("Saved to \(folder.lastPathComponent)")
    }

    private var nameCaptionRow: some View {
        let configuration = LowerThirdPreferences.configuration()
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(t("Name caption"), systemImage: "person.text.rectangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Toggle(t("Name caption"), isOn: nameCaptionBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(configuration == nil)
            }

            if configuration == nil {
                Text(t("Set your name in Settings > Export."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        // Read so that the row follows the name in Settings.
        .id(captionName)
        .help(t("Name caption: your name and role in a panel for the first few seconds. Off until you switch it on for an export."))
    }

    /// On means the name and role as Settings has them now. Never remembered.
    private var nameCaptionBinding: Binding<Bool> {
        Binding(
            get: { settings.lowerThird != nil },
            set: { settings.lowerThird = $0 ? LowerThirdPreferences.configuration() : nil }
        )
    }

    private var logoRow: some View {
        let choice = settings.logo
        let isMissing = choice.map { choice in !logoPresets.contains { $0.id == choice.presetID } } ?? false
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(t("Logo"), systemImage: "photo.badge.plus")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Picker(t("Logo"), selection: logoBinding) {
                    Text(t("None")).tag("")
                    ForEach(logoPresets) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                    if let choice, isMissing {
                        Text(t("\(choice.name) (missing)")).tag(choice.presetID)
                    }
                }
                .labelsHidden()
                .controlSize(.mini)
                .frame(maxWidth: 140)
            }

            if choice != nil, hasClipsInSequence {
                Toggle(t("Show over added clips"), isOn: showsOverClipsBinding)
                    .font(.caption2)
                    .toggleStyle(.checkbox)
                    .controlSize(.mini)
                    .help(t("An intro or an outro usually has its own mark, so the logo is left off them unless you tick this."))
            }

            if logoPresets.isEmpty && choice == nil {
                Text(t("Add a logo in Settings > Export."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else if isMissing {
                Text(t("This logo is no longer in Settings, so the export has none."))
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
        .onAppear { logoPresets = LogoLibrary().presets }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            logoPresets = LogoLibrary().presets
        }
        .help(t("Logo: a picture in a corner of the whole video, clear of the captions and the name caption. Remembered between exports."))
    }

    private var showsOverClipsBinding: Binding<Bool> {
        Binding(
            get: { settings.logo?.showsOverClips ?? false },
            set: { settings.logo?.showsOverClips = $0 }
        )
    }

    private var logoBinding: Binding<String> {
        Binding(
            get: { settings.logo?.presetID ?? "" },
            set: { id in
                if let preset = logoPresets.first(where: { $0.id == id }) {
                    // Another logo keeps the choice about the clips.
                    settings.logo = LogoChoice(
                        presetID: preset.id,
                        name: preset.name,
                        showsOverClips: settings.logo?.showsOverClips ?? false
                    )
                } else if id.isEmpty {
                    settings.logo = nil
                }
            }
        )
    }

    private var thumbnailRow: some View {
        let presetMakesOne = settings.preset?.thumbnail != nil
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(t("Thumbnail"), systemImage: "photo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Toggle(t("Thumbnail"), isOn: thumbnailBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(presetMakesOne)
            }

            if presetMakesOne {
                Text(t("This preset always saves a thumbnail."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else if settings.thumbnail != .none {
                HStack(spacing: 8) {
                    Text(t(thumbnailChoiceText))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if let currentFrameTime {
                        Button(t("Use current frame")) {
                            settings.thumbnail = .sourceTime(currentFrameTime())
                        }
                        .controlSize(.mini)
                    }
                    if case .sourceTime = settings.thumbnail {
                        Button(t("Automatic")) { settings.thumbnail = .automatic }
                            .controlSize(.mini)
                    }
                }
            }
        }
        .help(t("Thumbnail: a picture from the export, saved beside it as a JPEG, with no captions on it."))
    }

    private var thumbnailChoiceText: String {
        if case .sourceTime(let seconds) = settings.thumbnail {
            let whole = Int(seconds.rounded())
            return "The frame at \(whole / 60):" + String(format: "%02d", whole % 60) + "."
        }
        return "A frame with your eyes open and your face clear."
    }

    /// On is the automatic choice, unless a frame has been picked.
    private var thumbnailBinding: Binding<Bool> {
        Binding(
            get: { settings.thumbnail != .none || settings.preset?.thumbnail != nil },
            set: { settings.thumbnail = $0 ? .automatic : .none }
        )
    }

    private var eyeContactRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(t("Eye contact"), systemImage: "eye")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Toggle(t("Eye contact"), isOn: eyeContactBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(eyeContact?.isAvailable != true)
            }

            if let reason = eyeContact?.unavailableReason {
                Text(t(reason))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help(t(eyeContact?.unavailableReason.map { "Eye contact: \($0)" }
            ?? "Eye contact: redirect the speaker's gaze to the camera when you press Export. Uses the models in the installed Locked Gaze app. Export takes longer."))
        .onAppear {
            eyeContact = Self.eyeContactAvailability(for: capturedOutput)
        }
    }

    /// Off while unavailable, without forgetting what was chosen.
    private var eyeContactBinding: Binding<Bool> {
        Binding(
            get: { settings.eyeContactEnabled && eyeContact?.isAvailable == true },
            set: { settings.eyeContactEnabled = $0 }
        )
    }
}
