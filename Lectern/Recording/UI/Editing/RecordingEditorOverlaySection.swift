//
//  RecordingEditorOverlaySection.swift
//  Lectern
//
//  The inspector for pictures over the video: add one, pick one, and set its
//  stretch, place, size, opacity and fades. A switch draws guides over the
//  preview, so the place can be judged without captions or the name caption.
//

import SwiftUI

struct RecordingEditorOverlaySection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("Pictures"))
                    .font(.headline)
                Spacer()
                Button(t("Add Picture…")) { session.chooseImageToAdd() }
                    .controlSize(.small)
                    .help(t("Show a picture over the video from the playhead: a PNG, JPEG, SVG or PDF."))
            }

            if session.edit.images.isEmpty {
                Text(t("A picture shows over the video for a few seconds, with a fade. It stays with the words it sits on."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                list
            }

            if let image = session.selectedImage {
                controls(for: image)
            }

            Toggle(t("Guides"), isOn: $session.showsOverlayGuides)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.caption)
                .help(t("Draw the safe area, the caption zone and the name caption's box over the preview."))
        }
    }

    private var list: some View {
        let blocks = Dictionary(uniqueKeysWithValues: session.imageBlocks.map { ($0.id, $0) })
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(session.edit.images) { image in
                let block = blocks[image.id]
                Button {
                    session.selectImage(image.id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: block?.isMissing == true ? "exclamationmark.triangle" : "photo")
                            .foregroundStyle(block?.isMissing == true ? .red : .orange)
                        Text(image.label).lineLimit(1)
                        Spacer(minLength: 4)
                        if block?.runs.isEmpty == true {
                            Text(t("Not shown")).font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text(Self.time(image.span.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(image.id == session.selectedImageID ? Color.accentColor.opacity(0.22) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .help(block?.runs.isEmpty == true ? t("Its footage has been cut. It comes back if the footage does.") : "")
            }
        }
    }

    private func controls(for image: RecordingTimedImage) -> some View {
        let id = image.id
        let blocked = session.imageBlocks.first { $0.id == id }
        return VStack(alignment: .leading, spacing: 8) {
            if blocked?.isMissing == true {
                Label(t("The picture file is missing. Replace it, or delete the picture."), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if blocked?.runs.isEmpty == true {
                Text(t("Not shown: its footage is cut. It returns when the footage does."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text(t("Starts")).font(.caption).foregroundStyle(.secondary)
                    TextField("", value: Binding(
                        get: { image.span.start },
                        set: { session.setImageSpan(id, start: $0) }
                    ), format: .number.precision(.fractionLength(0...1)))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                    Text(t("seconds in the take")).font(.caption2).foregroundStyle(.tertiary)
                }
                GridRow {
                    Text(t("Lasts")).font(.caption).foregroundStyle(.secondary)
                    TextField("", value: Binding(
                        get: { image.span.duration },
                        set: { session.setImageSpan(id, end: image.span.start + $0) }
                    ), format: .number.precision(.fractionLength(0...1)))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                    Text(t("seconds")).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .controlSize(.small)

            anchorGrid(for: image)

            slider(t("Across"), id: id, value: image.offsetX, range: -0.5...0.5) { $0.offsetX = $1 }
            slider(t("Down"), id: id, value: image.offsetY, range: -0.5...0.5) { $0.offsetY = $1 }
            slider(t("Size"), id: id, value: image.width, range: RecordingTimedImage.widthRange) { $0.width = $1 }
            slider(t("Opacity"), id: id, value: image.opacity, range: 0...1) { $0.opacity = $1 }
            slider(t("Fade in"), id: id, value: image.fadeIn, range: 0...2, seconds: true) { $0.fadeIn = $1 }
            slider(t("Fade out"), id: id, value: image.fadeOut, range: 0...2, seconds: true) { $0.fadeOut = $1 }

            if let clash = clashMessage(for: image) {
                Label(t(clash), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button(t("Duplicate")) { session.duplicateSelectedImage() }
                Button(t("Replace…")) { session.replaceSelectedImagePicture() }
                Button(t("Delete"), role: .destructive) { session.deleteSelectedImage() }
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
    }

    private func anchorGrid(for image: RecordingTimedImage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(t("Place")).font(.caption).foregroundStyle(.secondary)
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        ForEach(0..<3, id: \.self) { column in
                            let anchor = OverlayAnchor.allCases[row * 3 + column]
                            Button {
                                session.updateImage(image.id) { $0.anchor = anchor }
                            } label: {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(anchor == image.anchor ? Color.accentColor : Color.secondary.opacity(0.35))
                                    .frame(width: 18, height: 14)
                            }
                            .buttonStyle(.plain)
                            .help(t(Self.anchorName(anchor)))
                        }
                    }
                }
            }
        }
    }

    private func slider(
        _ title: String,
        id: UUID,
        value: Double,
        range: ClosedRange<Double>,
        seconds: Bool = false,
        set: @escaping (inout RecordingTimedImage, Double) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            Slider(
                value: Binding(get: { value }, set: { next in session.updateImage(id) { set(&$0, next) } }),
                in: range,
                onEditingChanged: { editing in
                    if editing { session.beginInteraction() } else { session.endInteraction() }
                }
            )
            .controlSize(.small)
            Text(seconds ? String(format: "%.1f s", value) : "\(Int((value * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    /// A warning, not a move: the picture is where it was put.
    private func clashMessage(for image: RecordingTimedImage) -> String? {
        let shape = session.supportsFraming ? session.shownRect.size : session.videoSize
        let settings = session.previewSettings
        let layout = ExportOverlayLayout(
            frameSize: RecordingEditorOverlayPreview.nominalFrame(for: shape),
            captionsEnabled: settings.captionsEnabled,
            captionPlacement: settings.captionPlacement,
            captionSize: settings.captionSize
        )
        guard let url = session.imageURL(for: image),
              let picture = OverlayImageLoader.cgImage(fromPNGAt: url)
        else { return nil }
        let placement = ExportOverlayPlacement.image(
            aspect: Double(picture.width) / Double(max(picture.height, 1)),
            anchor: image.anchor,
            offsetX: image.offsetX,
            offsetY: image.offsetY,
            width: image.width,
            layout: layout
        )
        let nameCaption = settings.lowerThird != nil
        guard ExportOverlayPlacement.clashes(
            placement.rect, layout: layout, captionsEnabled: settings.captionsEnabled, nameCaptionEnabled: nameCaption
        ) else { return nil }
        return nameCaption && placement.rect.intersects(layout.lowerThirdMaxBox)
            ? "In this shape it sits over the name caption."
            : "In this shape it sits over the captions."
    }

    private static func anchorName(_ anchor: OverlayAnchor) -> String {
        switch anchor {
        case .topLeft: return "Top left"
        case .top: return "Top"
        case .topRight: return "Top right"
        case .left: return "Left"
        case .center: return "Centre"
        case .right: return "Right"
        case .bottomLeft: return "Bottom left"
        case .bottom: return "Bottom"
        case .bottomRight: return "Bottom right"
        }
    }

    private static func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }
}
