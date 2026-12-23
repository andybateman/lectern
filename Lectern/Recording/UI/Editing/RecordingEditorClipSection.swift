//
//  RecordingEditorClipSection.swift
//  Lectern
//
//  The inspector for clips played in sequence: an intro, an outro, or another
//  take between two parts of this one. Unlike a cutaway, a clip has its own
//  picture and its own sound, and the take waits for it. It plays the other
//  take's raw recording, not the edit saved for it.
//

import SwiftUI

struct RecordingEditorClipSection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    /// Called when a video was brought in as a take, so the takes list reads again.
    let onLibraryChange: () -> Void

    @State private var isChoosingClip = false
    @State private var isChangingClip = false
    @State private var placement = RecordingClipPlacement.start

    private static let pickerNote = "A clip plays the other take's raw recording, as it was recorded, "
        + "not the edit saved for it. Its pauses and retakes are still in it."

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("Clips in Sequence"))
                    .font(.headline)
                Spacer()
                Button(t("Add Clip…")) { isChoosingClip = true }
                    .controlSize(.small)
                    .popover(isPresented: $isChoosingClip, arrowEdge: .bottom) {
                        RecordingCutawayClipPicker(
                            session: session,
                            onLibraryChange: onLibraryChange,
                            note: Self.pickerNote
                        ) { source in
                            isChoosingClip = false
                            session.addClip(source, at: placement)
                        }
                    }
                    .help(t("Play another take or an imported video in full, before, inside or after this one."))
            }

            Picker(t("Put it"), selection: $placement) {
                Text(t("At the start")).tag(RecordingClipPlacement.start)
                Text(t("At the playhead")).tag(RecordingClipPlacement.playhead)
                Text(t("At the end")).tag(RecordingClipPlacement.end)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .help(t("Where the next clip goes. At the playhead puts it in front of the footage the playhead is on."))

            if session.edit.clips.isEmpty {
                Text(t("A clip is an intro, an outro or another take played in full, with its own picture and sound. The take waits for it."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                list
            }

            if let clip = session.selectedClip {
                controls(for: clip)
            }
        }
    }

    private var list: some View {
        let blocks = Dictionary(uniqueKeysWithValues: session.clipBlocks.map { ($0.id, $0) })
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(session.edit.clips) { clip in
                let block = blocks[clip.id]
                Button {
                    session.selectClip(clip.id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: block?.hasProblem == true ? "exclamationmark.triangle" : "film")
                            .foregroundStyle(block?.hasProblem == true ? .red : .indigo)
                        Text(clip.source.label).lineLimit(1)
                        Spacer(minLength: 4)
                        if let block {
                            Text(Self.time(block.outputStart)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(clip.id == session.selectedClipID ? Color.accentColor.opacity(0.22) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func controls(for clip: RecordingSequenceClip) -> some View {
        let id = clip.id
        let state = session.sequenceClipFiles[id]
        return VStack(alignment: .leading, spacing: 8) {
            Text(clip.source.label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)

            switch state {
            case .missing:
                Label(
                    t("This clip's recording is missing, so the video cannot be exported. Put the take back, change the clip, or delete it."),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            case .changed:
                Label(
                    t("This file has changed since it was added, or cannot be used, so the video cannot be exported. Change the clip, or delete it."),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            default:
                EmptyView()
            }

            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text(t("Starts in clip")).font(.caption).foregroundStyle(.secondary)
                    field(clip.clipStart) { session.setClipSpan(id, start: $0) }
                    Text(t("seconds in")).font(.caption2).foregroundStyle(.tertiary)
                }
                GridRow {
                    Text(t("Lasts")).font(.caption).foregroundStyle(.secondary)
                    field(clip.duration) { session.setClipSpan(id, end: clip.clipStart + $0) }
                    Text(t("seconds")).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .controlSize(.small)

            Picker(t("Picture"), selection: Binding(
                get: { clip.fit },
                set: { session.setClipFit(id, to: $0) }
            )) {
                Text(t("Fill the frame")).tag(RecordingClipFit.fill)
                Text(t("Fit inside")).tag(RecordingClipFit.fit)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .help(t("Fill covers the frame and crops what overhangs. Fit shows all of the clip, with black bars."))

            Toggle(t("Leave sound as recorded"), isOn: Binding(
                get: { clip.keepsOwnSound },
                set: { session.setClipKeepsOwnSound(id, to: $0) }
            ))
            .controlSize(.small)
            .help(t("The clip's sound is not evened out or cleaned, so that music in an intro stays as it is."))

            HStack(spacing: 8) {
                Button(t("To the Start")) { session.moveSelectedClip(to: .start) }
                    .help(t("Play this clip before everything else"))
                Button(t("To the Playhead")) { session.moveSelectedClip(to: .playhead) }
                    .help(t("Play this clip in front of the footage the playhead is on"))
                Button(t("To the End")) { session.moveSelectedClip(to: .end) }
                    .help(t("Play this clip after everything else"))
            }
            .controlSize(.small)

            HStack(spacing: 8) {
                Button(t("Change Clip…")) { isChangingClip = true }
                    .popover(isPresented: $isChangingClip, arrowEdge: .bottom) {
                        RecordingCutawayClipPicker(
                            session: session,
                            onLibraryChange: onLibraryChange,
                            note: Self.pickerNote
                        ) { source in
                            isChangingClip = false
                            session.changeSelectedClipSource(to: source)
                        }
                    }
                Button(t("Delete"), role: .destructive) { session.deleteSelectedClip() }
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

    private static func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }
}
