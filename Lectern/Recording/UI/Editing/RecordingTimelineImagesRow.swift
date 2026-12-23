//
//  RecordingTimelineImagesRow.swift
//  Lectern
//
//  The Images row under the sound lane: one block for each stretch a picture
//  shows. Drag a block to move it, drag its ends to trim it, click it to select
//  it. Presses here are ordinary gestures, since the scrub tracking above only
//  takes presses inside the ruler, the cuts and the sound.
//

import SwiftUI

struct RecordingTimelineImagesRow: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    let width: CGFloat
    let pixelsPerSecond: CGFloat
    let height: CGFloat

    private static let space = "recordingImagesRow"
    private static let handle: CGFloat = 8

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    /// Pictures that overlap in time go on lines of their own.
    private func lines(of blocks: [RecordingImageBlock]) -> [UUID: (line: Int, of: Int)] {
        var ends: [Double] = []
        var lineOf: [UUID: Int] = [:]
        for block in blocks.sorted(by: { ($0.outputStart ?? 0) < ($1.outputStart ?? 0) }) {
            guard let start = block.outputStart, let end = block.outputEnd else { continue }
            let line = ends.firstIndex { $0 <= start + 0.001 } ?? ends.count
            if line == ends.count { ends.append(end) } else { ends[line] = end }
            lineOf[block.id] = line
        }
        let count = max(ends.count, 1)
        return lineOf.mapValues { ($0, min(count, 2)) }
    }

    var body: some View {
        let blocks = session.imageBlocks
        let lines = lines(of: blocks)
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.primary.opacity(0.03))
                .frame(width: width, height: height)

            ForEach(blocks) { block in
                ForEach(Array(block.runs.enumerated()), id: \.offset) { index, run in
                    let place = lines[block.id] ?? (0, 1)
                    blockView(block, run: run, isFirst: index == 0, isLast: index == block.runs.count - 1)
                        .frame(width: max(CGFloat(run.output.upperBound - run.output.lowerBound) * pixelsPerSecond, 6),
                               height: lineHeight(place.of))
                        .offset(x: CGFloat(run.output.lowerBound) * pixelsPerSecond,
                                y: 2 + CGFloat(min(place.line, 1)) * lineHeight(place.of))
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
    }

    private func lineHeight(_ lines: Int) -> CGFloat {
        lines > 1 ? (height - 4) / 2 : height - 4
    }

    private func blockView(_ block: RecordingImageBlock, run: OverlayRun, isFirst: Bool, isLast: Bool) -> some View {
        let color: Color = block.isMissing ? .red : .orange
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(color.opacity(block.isSelected ? 0.9 : 0.62))
                .overlay {
                    if block.isMissing { Hatching().stroke(Color.white.opacity(0.35), lineWidth: 1).clipShape(RoundedRectangle(cornerRadius: 5)) }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.white.opacity(block.isSelected ? 0.95 : 0.25), lineWidth: block.isSelected ? 1.5 : 1)
                }
            Text(block.isMissing ? "\(t("Missing")): \(block.label)" : block.label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, isFirst ? Self.handle + 2 : 4)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { session.selectImage(block.id) }
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { value in
                    session.dragImage(block.id, byOutputSeconds: Double(value.translation.width / pixelsPerSecond))
                }
                .onEnded { _ in session.endInteraction() }
        )
        .overlay(alignment: .leading) {
            if isFirst { edgeHandle(block, edge: .start) }
        }
        .overlay(alignment: .trailing) {
            if isLast { edgeHandle(block, edge: .end) }
        }
        .contextMenu {
            Button(t("Duplicate")) {
                session.selectImage(block.id)
                session.duplicateSelectedImage()
            }
            Button(t("Replace Picture…")) {
                session.selectImage(block.id)
                session.replaceSelectedImagePicture()
            }
            Divider()
            Button(t("Delete"), role: .destructive) {
                session.selectImage(block.id)
                session.deleteSelectedImage()
            }
        }
        .help(t("Picture over the video: drag to move, drag an end to trim, Delete removes it."))
    }

    private func edgeHandle(_ block: RecordingImageBlock, edge: RecordingEditEdge) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.001))
            .frame(width: Self.handle)
            .overlay {
                Capsule().fill(Color.white.opacity(0.7)).frame(width: 2, height: 10)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        session.trimImage(block.id, edge: edge, toOutput: Double(value.location.x / pixelsPerSecond))
                    }
                    .onEnded { _ in session.endInteraction() }
            )
    }

    /// Diagonal lines, for a picture whose file is not there.
    private struct Hatching: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            var x = -rect.height
            while x < rect.width {
                path.move(to: CGPoint(x: x, y: rect.height))
                path.addLine(to: CGPoint(x: x + rect.height, y: 0))
                x += 7
            }
            return path
        }
    }
}
