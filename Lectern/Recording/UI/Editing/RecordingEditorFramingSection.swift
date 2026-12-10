//
//  RecordingEditorFramingSection.swift
//  Lectern
//
//  Review's Framing section for a take made without the screen: the black bars
//  of an imported take, and a crop chosen by hand for the shape being exported.
//

import SwiftUI

struct RecordingEditorFramingSection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        if session.supportsFraming {
            VStack(alignment: .leading, spacing: 8) {
                Text(t("Framing"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                barsRow

                reframeRow
            }
        }
    }

    @ViewBuilder
    private var barsRow: some View {
        if session.isLookingForBars {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(t("Looking for black bars…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let bars = session.foundBars {
            Toggle(isOn: Binding(
                get: { session.removesBars },
                set: { session.setRemovesBars($0) }
            )) {
                Text(t("Remove black bars"))
                    .font(.caption)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help(t("The video has black bars built into its picture. Turning this on frames the real picture. The video is not changed."))

            Text(barsSummary(bars))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func barsSummary(_ bars: FramingRect) -> String {
        let frame = session.videoSize
        let picture = TakeFraming.contentRect(
            sourceSize: frame,
            framing: RecordingTakeFraming(contentRect: bars)
        ).size
        return "\(t("The picture is")) \(Int(picture.width)) x \(Int(picture.height)) \(t("inside a frame of")) "
            + "\(Int(frame.width)) x \(Int(frame.height))."
    }

    private var reframeRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $session.isReframing) {
                Text("\(t("Reframe")) (\(t(session.previewAspect.displayName)))")
                    .font(.caption)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help(t("Drag and zoom the picture in the preview to choose the crop for this shape. It is saved with the take and used by every export."))

            if session.isReframing {
                HStack(spacing: 8) {
                    Text(t("Zoom"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { session.manualFrame?.zoom ?? 1 },
                            set: { session.setManualZoom($0) }
                        ),
                        in: TakeFraming.minimumZoom...TakeFraming.maxZoom
                    ) { editing in
                        if !editing { session.finishManualFrame() }
                    }
                    .controlSize(.small)
                    Button(t("Reset")) { session.resetManualFrame() }
                        .controlSize(.small)
                        .disabled(session.manualFrame == nil)
                        .help(t("Back to the crop around the speaker"))
                }
                Text(session.manualFrame == nil ? t("Following the speaker.") : t("Set by hand."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
