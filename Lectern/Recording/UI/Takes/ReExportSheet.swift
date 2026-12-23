//
//  ReExportSheet.swift
//  Lectern
//
//  Exports an earlier take again, from the raw recording. Each export gets a
//  new name, so the earlier ones stay as they are.
//

import AVFoundation
import SwiftUI

struct ReExportSheet: View {
    enum CutsChoice: Hashable {
        /// The edit as the editor last left it, where that was not exported.
        case savedEdit
        case lastExport
        case wholeTake
    }

    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var controller: RecordingController
    @Environment(\.dismiss) private var dismiss

    let take: RecordingTake
    let onExport: (RecordingEditDecision, RecordingExportSettings) -> Void
    /// With the edit to open, nil for the whole take.
    let onEditCuts: (RecordingEditDecision?, RecordingExportSettings) -> Void

    private let history: RecordingExportHistory?
    private let draft: RecordingEditDraft?
    private let exports: [URL]

    @State private var settings: RecordingExportSettings
    @State private var cutsChoice: CutsChoice
    /// Nil while the recording is being read.
    @State private var sourceSize: CGSize?
    @State private var recordingProblem: String?
    /// Why the last Export did nothing: a clip in the edit that cannot be played.
    @State private var clipProblem: String?

    init(
        take: RecordingTake,
        controller: RecordingController,
        onExport: @escaping (RecordingEditDecision, RecordingExportSettings) -> Void,
        onEditCuts: @escaping (RecordingEditDecision?, RecordingExportSettings) -> Void
    ) {
        self.take = take
        self.controller = controller
        self.onExport = onExport
        self.onEditCuts = onEditCuts

        let output = take.capturedOutput
        let history = RecordingExportHistory.read(
            forRecordingAt: output.outputURL,
            sessionDirectory: output.sessionDirectory
        )
        self.history = history
        exports = RecordingTakeOutputName.existingExports(
            forRecordingAt: output.outputURL,
            sessionDirectory: output.sessionDirectory
        )
        _settings = State(initialValue: history?.lastExport?.settings ?? RecordingExportPreferences().settings)
        let draft = RecordingEditDraft.read(
            forRecordingAt: output.outputURL,
            sessionDirectory: output.sessionDirectory
        )
        self.draft = RecordingEditDraft.differs(draft, from: history?.lastExport) ? draft : nil

        // The newest of the two, as "Edit cuts" in the takes list opens.
        let exported = history?.lastExport?.decision
        let latest = RecordingEditDraft.latest(draft: draft, lastExport: history?.lastExport)
        let choice: CutsChoice = latest == nil ? .wholeTake : (latest == exported ? .lastExport : .savedEdit)
        _cutsChoice = State(initialValue: choice)
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    /// Nil for the whole take.
    private var chosenDecision: RecordingEditDecision? {
        switch cutsChoice {
        case .savedEdit: return draft?.decision
        case .lastExport: return history?.lastExport?.decision
        case .wholeTake: return nil
        }
    }

    private var blockedReason: String? {
        if let recordingProblem { return recordingProblem }
        if controller.isRecording || controller.isStarting || controller.isStopping {
            return "A recording is in progress."
        }
        if controller.isExporting { return "Another export is running." }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(t("Re-export")) \(take.title)")
                    .font(.headline)
                if let dateText = take.dateText {
                    Text(dateText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            previousExports

            Divider()

            if let sourceSize {
                RecordingExportOptionsView(
                    settings: $settings,
                    capturedOutput: take.capturedOutput,
                    sourceSize: sourceSize,
                    hasClipsInSequence: chosenDecision?.clips.isEmpty == false
                )

                cutsSection
            }

            if let blockedReason {
                Label(t(blockedReason), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let clipProblem {
                // Edit cuts is still open, to take the clip out or find it.
                Label(clipProblem, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(t("Cancel"), role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(t("Export")) {
                    export()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(blockedReason != nil || sourceSize == nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .task {
            await readRecording()
        }
        .onChange(of: cutsChoice) { _, _ in
            clipProblem = nil
        }
    }

    private var previousExports: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("Previous exports"))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if exports.isEmpty {
                Text(t("None yet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(exports.reversed(), id: \.self) { exportURL in
                            exportRow(exportURL)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(exports.count) * 52, 160))
            }
        }
    }

    private func exportRow(_ url: URL) -> some View {
        let record = history?.record(forOutputFileName: url.lastPathComponent)
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
        let date = record?.date ?? values?.creationDate
        let size = values?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        let when = [date?.formatted(date: .abbreviated, time: .shortened), size]
            .compactMap { $0 }
            .joined(separator: " · ")

        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(url.lastPathComponent)
                Text(when)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(record.map { summary(of: $0) } ?? t("Settings not recorded"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(t("Reveal")) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .controlSize(.mini)
        }
    }

    private func summary(of record: RecordingExportRecord) -> String {
        let settings = record.settings
        var parts = settings.preset.map { [t($0.displayName)] } ?? [
            t(settings.resolutionPreset.displayName),
            "\(t(settings.bitRatePreset.displayName)) \(t("bitrate"))"
        ]
        if settings.captionsEnabled {
            parts.append(t(settings.webVTTEnabled ? "Captions with .vtt" : "Captions"))
        }
        if settings.eyeContactEnabled { parts.append(t("Eye contact")) }
        if record.madeNamedCopy { parts.append(t("Named copy")) }
        return parts.joined(separator: " · ")
    }

    private var cutsSection: some View {
        HStack(spacing: 8) {
            Text(t("Cuts"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker(t("Cuts"), selection: $cutsChoice) {
                if draft != nil {
                    Text(t("Saved edit")).tag(CutsChoice.savedEdit)
                }
                if history?.lastExport?.decision != nil {
                    Text(t("Same as last export")).tag(CutsChoice.lastExport)
                }
                Text(t("Whole take")).tag(CutsChoice.wholeTake)
            }
            .labelsHidden()

            Button(t("Edit cuts…")) {
                let decision = chosenDecision
                dismiss()
                onEditCuts(decision, settings)
            }
            .disabled(blockedReason != nil)
        }
    }

    private func readRecording() async {
        let url = take.capturedOutput.outputURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            recordingProblem = "The raw recording is missing. It may have been moved or renamed."
            return
        }

        do {
            guard let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first else {
                recordingProblem = "The raw recording has no picture."
                return
            }
            let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
            let size = naturalSize.applying(transform)
            sourceSize = CGSize(width: abs(size.width), height: abs(size.height))
        } catch {
            recordingProblem = "The raw recording cannot be read."
        }
    }

    private func export() {
        guard FileManager.default.fileExists(atPath: take.capturedOutput.outputURL.path) else {
            recordingProblem = "The raw recording is missing. It may have been moved or renamed."
            return
        }

        let decision = chosenDecision
            ?? RecordingReview.wholeTakeDecision(for: take.capturedOutput)
        Task { @MainActor in
            // A clip that cannot be played stops the export, and says which.
            let problems = await SequenceClips.problems(in: decision, forRecordingAt: take.capturedOutput.outputURL)
            guard problems.isEmpty else {
                clipProblem = SequenceClips.refusal(for: problems)
                return
            }
            let eyeContact = RecordingExportOptionsView.eyeContactAvailability(for: take.capturedOutput)
            RecordingExportPreferences().remember(settings, eyeContact: eyeContact)
            dismiss()
            onExport(decision, settings.gated(by: eyeContact))
        }
    }
}
