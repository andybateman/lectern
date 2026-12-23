//
//  LogosSettingsSection.swift
//  Lectern
//
//  The logos in Settings > Export: add one from a picture, an SVG or a PDF,
//  choose its corner, size, margin and opacity, and see where it lands in a
//  wide, a square and a tall frame with the captions and the name caption on.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LogosSettingsSection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @State private var presets: [LogoPreset] = []
    @State private var message: String?
    private let library = LogoLibrary()

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("Logos"))
                .font(.system(size: 13, weight: .medium))

            if presets.isEmpty {
                Text(t("None yet. Add your own picture: a PNG with a transparent background works best."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            ForEach(presets) { preset in
                LogoPresetRow(
                    preset: preset,
                    library: library,
                    onChange: { change in
                        do { try library.update(change) } catch { message = error.localizedDescription }
                        reload()
                    },
                    onDelete: {
                        do { try library.delete(id: preset.id) } catch { message = error.localizedDescription }
                        reload()
                    }
                )
            }

            HStack(spacing: 8) {
                Button(t("Add logo…")) { addLogo() }
                    .controlSize(.small)
                if let message {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(t(
                "The editor's export settings have a Logo choice. It is remembered, and a re-export repeats it. "
                    + "It keeps clear of the captions and the name caption in every shape. Logos are kept on this Mac only."
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        let loaded = library.load()
        presets = loaded.presets
        if loaded.setAsideFile != nil {
            message = t("The list of logos could not be read, so it was set aside and a new one started.")
        }
    }

    private func addLogo() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .svg, .pdf, .image]
        panel.prompt = t("Add")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try library.add(name: url.deletingPathExtension().lastPathComponent, from: url)
            message = nil
        } catch {
            message = error.localizedDescription
        }
        reload()
    }
}

private struct LogoPresetRow: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @State var preset: LogoPreset
    let library: LogoLibrary
    let onChange: (LogoPreset) -> Void
    let onDelete: () -> Void

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var picture: CGImage? {
        library.imageURL(for: preset).flatMap(OverlayImageLoader.cgImage(fromPNGAt:))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(t("Name"), text: $preset.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                    .onSubmit { onChange(preset) }
                Picker(t("Corner"), selection: $preset.corner) {
                    ForEach(LogoCorner.allCases, id: \.self) { corner in
                        Text(t(corner.label)).tag(corner)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 130)
                Spacer(minLength: 8)
                Button(t("Delete"), role: .destructive, action: onDelete)
            }
            if picture == nil {
                Label(t("The picture is missing. Delete this logo and add it again."), systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                slider(t("Size"), value: $preset.width, range: LogoPlacementSettings.widthRange)
                slider(t("Margin"), value: $preset.margin, range: LogoPlacementSettings.marginRange)
                slider(t("Opacity"), value: $preset.opacity, range: 0.1...1)
            }
            HStack(spacing: 8) {
                ForEach(Self.shapes, id: \.name) { shape in
                    LogoShapePreview(preset: preset, picture: picture, frame: shape.size)
                }
            }
        }
        .controlSize(.small)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        .onChange(of: preset) { _, next in onChange(next) }
    }

    private static let shapes: [(name: String, size: CGSize)] = [
        ("16:9", CGSize(width: 1280, height: 720)),
        ("1:1", CGSize(width: 1080, height: 1080)),
        ("9:16", CGSize(width: 720, height: 1280))
    ]

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        GridRow {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Slider(value: value, in: range)
                .frame(maxWidth: 200)
            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

/// The logo over a grey tile of one shape, with the captions at the bottom and
/// the name caption's box drawn faintly.
private struct LogoShapePreview: View {
    let preset: LogoPreset
    let picture: CGImage?
    let frame: CGSize

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / frame.width
            let layout = ExportOverlayLayout(frameSize: frame, captionsEnabled: true)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.gray.opacity(0.35))
                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: layout.captionZone.width * scale, height: layout.captionZone.height * scale)
                    .offset(y: proxy.size.height - layout.captionZone.maxY * scale)
                if let picture {
                    let placement = ExportOverlayPlacement.logo(
                        aspect: Double(picture.width) / Double(max(picture.height, 1)),
                        settings: preset.placement,
                        layout: layout,
                        captionsEnabled: true,
                        nameCaptionEnabled: true
                    )
                    Image(decorative: picture, scale: 1)
                        .resizable()
                        .opacity(preset.placement.opacity)
                        .frame(width: placement.rect.width * scale, height: placement.rect.height * scale)
                        .offset(
                            x: placement.rect.minX * scale,
                            y: proxy.size.height - placement.rect.maxY * scale
                        )
                }
            }
        }
        .aspectRatio(frame.width / frame.height, contentMode: .fit)
        .frame(maxHeight: 90)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
