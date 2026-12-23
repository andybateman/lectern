//
//  RecordingEditorCutawaySection.swift
//  Lectern
//
//  The inspector for cutaways, and the list of takes to choose a clip from.
//  A cutaway shows another take's picture in place of this one for a stretch,
//  while this take's own sound carries on.
//

import AVFoundation
import SwiftUI

struct RecordingEditorCutawaySection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    /// Called when a video was brought in as a take, so the takes list reads again.
    let onLibraryChange: () -> Void

    @State private var isChoosingClip = false
    @State private var isChangingClip = false

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("Cutaways"))
                    .font(.headline)
                Spacer()
                Button(t("Add Cutaway…")) { isChoosingClip = true }
                    .controlSize(.small)
                    .popover(isPresented: $isChoosingClip, arrowEdge: .bottom) {
                        RecordingCutawayClipPicker(session: session, onLibraryChange: onLibraryChange) { source in
                            isChoosingClip = false
                            session.addCutaway(source)
                        }
                    }
                    .help(t("Show another take's picture over this one from the playhead. The sound carries on."))
            }

            if session.edit.cutaways.isEmpty {
                Text(t("A cutaway shows another take or an imported video in place of this picture for a few seconds. The sound is this take's own."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                list
            }

            if let cutaway = session.selectedCutaway {
                controls(for: cutaway)
            }
        }
    }

    private var list: some View {
        let blocks = Dictionary(uniqueKeysWithValues: session.cutawayBlocks.map { ($0.id, $0) })
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(session.edit.cutaways) { cutaway in
                let block = blocks[cutaway.id]
                Button {
                    session.selectCutaway(cutaway.id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: block?.hasProblem == true ? "exclamationmark.triangle" : "film")
                            .foregroundStyle(block?.hasProblem == true ? .red : .purple)
                        Text(cutaway.source.label).lineLimit(1)
                        Spacer(minLength: 4)
                        if block?.runs.isEmpty == true {
                            Text(t("Not shown")).font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text(Self.time(cutaway.span.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(cutaway.id == session.selectedCutawayID ? Color.accentColor.opacity(0.22) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func controls(for cutaway: RecordingCutaway) -> some View {
        let id = cutaway.id
        let state = session.cutawayClips[id]
        let block = session.cutawayBlocks.first { $0.id == id }
        return VStack(alignment: .leading, spacing: 8) {
            Text(cutaway.source.label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)

            switch state {
            case .missing:
                Label(
                    t("The clip is missing. The export shows the main picture here. Change the clip, or delete the cutaway."),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            case .changed:
                Label(
                    t("This file has changed since it was added, or cannot be used. The export shows the main picture here."),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            default:
                EmptyView()
            }
            if block?.runs.isEmpty == true {
                Text(t("Not shown: its footage is cut. It returns when the footage does."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text(t("Starts")).font(.caption).foregroundStyle(.secondary)
                    field(cutaway.span.start) { session.setCutawaySpan(id, start: $0) }
                    Text(t("seconds in the take")).font(.caption2).foregroundStyle(.tertiary)
                }
                GridRow {
                    Text(t("Lasts")).font(.caption).foregroundStyle(.secondary)
                    field(cutaway.span.duration) { session.setCutawaySpan(id, end: cutaway.span.start + $0) }
                    Text(t("seconds")).font(.caption2).foregroundStyle(.tertiary)
                }
                GridRow {
                    Text(t("Start in clip")).font(.caption).foregroundStyle(.secondary)
                    field(cutaway.clipStart) { session.setCutawayClipStart(id, to: $0) }
                    Text(t("seconds in")).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .controlSize(.small)

            Picker(t("Picture"), selection: Binding(
                get: { cutaway.fit },
                set: { session.setCutawayFit(id, to: $0) }
            )) {
                Text(t("Fill the frame")).tag(RecordingClipFit.fill)
                Text(t("Fit inside")).tag(RecordingClipFit.fit)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .help(t("Fill covers the frame and crops what overhangs. Fit shows all of the clip, with black bars."))

            if let note = shapeNote(for: cutaway, state: state) {
                Label(note, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button(t("Change Clip…")) { isChangingClip = true }
                    .popover(isPresented: $isChangingClip, arrowEdge: .bottom) {
                        RecordingCutawayClipPicker(session: session, onLibraryChange: onLibraryChange) { source in
                            isChangingClip = false
                            session.changeSelectedCutawayClip(to: source)
                        }
                    }
                Button(t("Delete"), role: .destructive) { session.deleteSelectedCutaway() }
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
    }

    private func field(_ value: Double, set: @escaping (Double) -> Void) -> some View {
        TextField("", value: Binding(get: { value }, set: set), format: .number.precision(.fractionLength(0...1)))
            .textFieldStyle(.roundedBorder)
            .frame(width: 70)
    }

    /// Said when the clip is smaller than the video, or another shape, which
    /// the export enlarges, crops or puts bars around.
    private func shapeNote(for cutaway: RecordingCutaway, state: CutawayClipState?) -> String? {
        guard case .ready(_, let size)? = state, size.width > 0, size.height > 0 else { return nil }
        let shown = session.supportsFraming ? session.shownRect.size : session.videoSize
        guard shown.width > 0, shown.height > 0 else { return nil }
        var notes: [String] = []
        if size.height < shown.height / 2 {
            notes.append(t("The clip is smaller than the video, so it is enlarged and looks soft."))
        }
        let clipShape = size.width / size.height
        let videoShape = shown.width / shown.height
        if abs(clipShape / videoShape - 1) > 0.03 {
            notes.append(cutaway.fit == .fill
                ? t("The clip is another shape, so Fill crops it.")
                : t("The clip is another shape, so Fit leaves black bars."))
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    private static func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }
}

/// The takes of the project to choose a clip from, by page, and a way to bring
/// in a video that is not one of them yet.
struct RecordingCutawayClipPicker: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    @ObservedObject private var importer: RecordingImportController
    let onLibraryChange: () -> Void
    let onPick: (RecordingClipSource) -> Void
    /// Said under the title, where the choice needs a word of explanation.
    var note: String?

    @State private var items: [Item] = []
    @State private var isLoading = true

    struct Item: Identifiable {
        let id: String
        let page: String
        let source: RecordingClipSource
        let size: CGSize
        let url: URL
    }

    init(
        session: RecordingEditSession,
        onLibraryChange: @escaping () -> Void,
        note: String? = nil,
        onPick: @escaping (RecordingClipSource) -> Void
    ) {
        self.session = session
        self.importer = session.clipImport
        self.onLibraryChange = onLibraryChange
        self.note = note
        self.onPick = onPick
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("Choose a clip"))
                .font(.headline)

            if let note {
                Text(t(note))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 320, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isLoading && items.isEmpty {
                ProgressView().controlSize(.small)
            } else if items.isEmpty {
                Text(t("There are no other takes in this project yet. Import a video to use as a clip."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(pages, id: \.page) { group in
                            Text(group.page)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(group.items) { item in
                                row(item)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: 320, height: min(CGFloat(items.count) * 48 + CGFloat(pages.count) * 22, 280))
            }

            Divider()

            if let activity = importer.activity {
                HStack(spacing: 8) {
                    ProgressView(value: activity.fraction).frame(width: 140)
                    Text(activity.fileName).font(.caption).lineLimit(1)
                    Spacer(minLength: 0)
                    Button(t("Cancel")) { importer.cancel() }.controlSize(.small)
                }
            } else {
                Button(t("Import video…")) {
                    session.chooseVideoToImport(onChange: onLibraryChange) { source in
                        onPick(source)
                    }
                }
                .controlSize(.small)
                .help(t("Bring in a .mov, .mp4 or .m4v as a take of this page, and use it as the clip."))
            }
            if let problem = importer.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(width: 320, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .task { await load() }
    }

    private var pages: [(page: String, items: [Item])] {
        var order: [String] = []
        for item in items where !order.contains(item.page) {
            order.append(item.page)
        }
        return order.map { page in (page, items.filter { $0.page == page }) }
    }

    private func row(_ item: Item) -> some View {
        Button {
            onPick(item.source)
        } label: {
            HStack(spacing: 8) {
                RecordingClipThumbnail(url: item.url)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.source.label).font(.caption).lineLimit(1)
                    Text(Self.length(item.source.length ?? 0)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static func length(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    private func load() async {
        isLoading = true
        var found: [Item] = []
        for take in session.clipCandidates() {
            guard let probe = await RecordingClipSource.probe(take.capturedOutput.outputURL), probe.isUpright else { continue }
            found.append(Item(
                id: take.id,
                page: RecordingClipSource.pageName(ofFolder: take.sessionDirectoryName),
                source: RecordingClipSource.source(of: take, length: probe.duration),
                size: probe.size,
                url: take.capturedOutput.outputURL
            ))
        }
        items = found
        isLoading = false
    }
}

/// The first picture of a clip, small.
private struct RecordingClipThumbnail: View {
    let url: URL

    @State private var picture: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.black)
            if let picture {
                Image(decorative: picture, scale: 1).resizable().scaledToFit()
            }
        }
        .frame(width: 64, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .task {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 192, height: 108)
            picture = try? await generator.image(at: .zero).image
        }
    }
}
