//
//  RecordingTakesList.swift
//  Lectern
//
//  The takes of the selected page, listed under it in the sidebar, each with
//  its exports.
//

import AVFoundation
import SwiftUI

struct RecordingTakesList: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared

    let takes: [RecordingTake]
    /// Takes of the project that belong to no page that can be told, shown so
    /// that none is hidden.
    var unmatchedTakes: [RecordingTake] = []
    /// Called to give an unmatched take to the selected page.
    var onAttachUnmatched: (RecordingTake) -> Void = { _ in }
    /// Changes when files come or go, so that the list is read again.
    let libraryChangeID: UUID
    /// True while a take cannot be opened, such as during a recording.
    let isLocked: Bool
    /// True while a take cannot be deleted.
    let isDeleteLocked: Bool
    @Binding var isExpanded: Bool
    /// The video being imported for the page, if one is.
    let importActivity: RecordingImportController.Activity?
    /// False while something else is using the disk or the camera.
    let canImport: Bool
    let onImport: () -> Void
    let onCancelImport: () -> Void
    /// Called with video files dropped on the list. True if it took them.
    let onDropVideos: ([URL]) -> Bool
    let onReExport: (RecordingTake) -> Void
    let onEditCuts: (RecordingTake) -> Void
    let onDelete: (RecordingTake) -> Void

    @State private var isDropTargeted = false

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 10)
                        Text("\(t("Takes")) (\(takes.count))")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .frame(height: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Labelled, because an arrow pointing down into a tray reads as Export.
                Button(action: onImport) {
                    Label(t("Import Video…"), systemImage: "plus")
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(!canImport || importActivity != nil)
                .accessibilityLabel(t("Import Video…"))
                .help(t("Import Video…: work on a video from elsewhere as a take of this page. You can also drop a video file here."))
            }
            .foregroundStyle(.secondary)

            if let importActivity {
                ImportProgressRow(activity: importActivity, onCancel: onCancelImport)
            }

            if isExpanded {
                ForEach(takes) { take in
                    RecordingTakeRow(
                        take: take,
                        exports: RecordingTakeOutputName.existingExports(
                            forRecordingAt: take.capturedOutput.outputURL,
                            sessionDirectory: take.capturedOutput.sessionDirectory
                        ),
                        isLocked: isLocked,
                        isDeleteLocked: isDeleteLocked,
                        onReExport: { onReExport(take) },
                        onEditCuts: { onEditCuts(take) },
                        onDelete: { onDelete(take) }
                    )
                    .id("\(take.id)-\(libraryChangeID)")
                }

                if !unmatchedTakes.isEmpty {
                    Text("\(t("Unmatched takes")) (\(unmatchedTakes.count))")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.top, 6)
                    Text(t("These takes were made for a page that has since been renamed or removed. Right-click one to give it to this page."))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(unmatchedTakes) { take in
                        RecordingTakeRow(
                            take: take,
                            exports: RecordingTakeOutputName.existingExports(
                                forRecordingAt: take.capturedOutput.outputURL,
                                sessionDirectory: take.capturedOutput.sessionDirectory
                            ),
                            isLocked: isLocked,
                            isDeleteLocked: isDeleteLocked,
                            onReExport: { onReExport(take) },
                            onEditCuts: { onEditCuts(take) },
                            onDelete: { onDelete(take) },
                            onAttach: { onAttachUnmatched(take) }
                        )
                        .id("\(take.id)-\(libraryChangeID)")
                    }
                }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.bottom, 4)
        .background {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 2)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard canImport, importActivity == nil else { return false }
            return onDropVideos(urls.filter(\.isFileURL))
        } isTargeted: { isDropTargeted = $0 }
    }
}

/// The video that is being imported, with a way to stop it.
private struct ImportProgressRow: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared

    let activity: RecordingImportController.Activity
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button(interfaceLanguage.text("Cancel"), action: onCancel)
                    .controlSize(.mini)
            }
            ProgressView(value: activity.fraction)
                .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var label: String {
        let name = "\(interfaceLanguage.text("Importing")) \(activity.fileName)"
        return activity.count > 1 ? "\(name) (\(activity.position)/\(activity.count))" : name
    }
}

extension RecordingTake {
    var title: String {
        "\(uiText("Take")) \(takeNumber)"
    }

    var dateText: String? {
        createdAt.map { $0.formatted(date: .abbreviated, time: .shortened) }
    }
}

private struct RecordingTakeRow: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared

    let take: RecordingTake
    let exports: [URL]
    let isLocked: Bool
    let isDeleteLocked: Bool
    let onReExport: () -> Void
    let onEditCuts: () -> Void
    let onDelete: () -> Void
    /// Set for a take that no page has: gives it to the selected page.
    var onAttach: (() -> Void)?

    @State private var lengthText: String?

    /// The file an imported take came from, or nil for one recorded here.
    private var importedFrom: String? {
        RecordingImportRecord.read(
            forRecordingAt: take.capturedOutput.outputURL,
            sessionDirectory: take.capturedOutput.sessionDirectory
        )?.sourceName
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(take.title)
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                if let lengthText {
                    Text(lengthText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let dateText = take.dateText {
                Text(dateText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let importedFrom {
                Text("\(t("Imported from")) \(importedFrom)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(importedFrom)
            }

            // The end of the name is what tells exports apart.
            ForEach(exports, id: \.self) { exportURL in
                Text(exportURL.lastPathComponent)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(exportURL.lastPathComponent)
            }

            HStack(spacing: 6) {
                Button(t("Re-export"), action: onReExport)
                Button(t("Review"), action: onEditCuts)
                    .help(t("Review the take: edit the cuts and words, and export"))
            }
            .controlSize(.mini)
            .disabled(isLocked)
            .padding(.top, 2)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                let files = exports.isEmpty ? [take.capturedOutput.outputURL] : exports
                NSWorkspace.shared.activateFileViewerSelecting(files)
            } label: {
                Label(t("Show in Finder"), systemImage: "folder")
            }

            if let onAttach {
                Button(action: onAttach) {
                    Label(t("Give to This Page"), systemImage: "arrow.turn.down.right")
                }
            }

            Divider()

            Button(role: .destructive, action: onDelete) {
                Label(t("Delete Take"), systemImage: "trash")
            }
            .disabled(isDeleteLocked)
        }
        .task {
            let asset = AVURLAsset(url: take.capturedOutput.outputURL)
            guard let duration = try? await asset.load(.duration), duration.seconds.isFinite else { return }
            lengthText = Self.timeText(duration.seconds)
        }
    }

    private static func timeText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
