//
//  RecordingTimelineCutawaysRow.swift
//  Lectern
//
//  The Cutaways row under the Pictures row: one block for each stretch of the
//  take that another take's picture covers. Drag a block to move it, drag its
//  ends to trim it, click it to select it. A cutaway cannot overlap another.
//

import AVFoundation
import SwiftUI

struct RecordingTimelineCutawaysRow: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    let width: CGFloat
    let pixelsPerSecond: CGFloat
    let height: CGFloat

    private static let space = "recordingCutawaysRow"
    private static let handle: CGFloat = 8

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        let blocks = session.cutawayBlocks
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.primary.opacity(0.03))
                .frame(width: width, height: height)

            ForEach(blocks) { block in
                ForEach(Array(block.runs.enumerated()), id: \.offset) { index, run in
                    blockView(block, isFirst: index == 0, isLast: index == block.runs.count - 1)
                        .frame(width: max(CGFloat(run.output.upperBound - run.output.lowerBound) * pixelsPerSecond, 6), height: height - 4)
                        .offset(x: CGFloat(run.output.lowerBound) * pixelsPerSecond, y: 2)
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
    }

    private func blockView(_ block: RecordingCutawayBlock, isFirst: Bool, isLast: Bool) -> some View {
        let color: Color = block.hasProblem ? .red : .purple
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(color.opacity(block.isSelected ? 0.9 : 0.62))
                .overlay {
                    if block.hasProblem {
                        Hatching().stroke(Color.white.opacity(0.35), lineWidth: 1).clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.white.opacity(block.isSelected ? 0.95 : 0.25), lineWidth: block.isSelected ? 1.5 : 1)
                }
            Text(label(for: block))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, isFirst ? Self.handle + 2 : 4)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { session.selectCutaway(block.id) }
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { value in
                    session.dragCutaway(block.id, byOutputSeconds: Double(value.translation.width / pixelsPerSecond))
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
            Button(t("Fill the Frame")) { session.setCutawayFit(block.id, to: .fill) }
            Button(t("Fit Inside the Frame")) { session.setCutawayFit(block.id, to: .fit) }
            Divider()
            Button(t("Delete"), role: .destructive) {
                session.selectCutaway(block.id)
                session.deleteSelectedCutaway()
            }
        }
        .help(helpText(for: block))
    }

    private func label(for block: RecordingCutawayBlock) -> String {
        switch block.state {
        case .missing: return "\(t("Missing")): \(block.label)"
        case .changed: return "\(t("Changed")): \(block.label)"
        default: return block.label
        }
    }

    private func helpText(for block: RecordingCutawayBlock) -> String {
        switch block.state {
        case .missing:
            return t("This clip is missing. The export shows the main picture here.")
        case .changed:
            return t("This file has changed since it was added. The export shows the main picture here.")
        default:
            return t("Another take's picture over this one: drag to move, drag an end to trim, Delete removes it.")
        }
    }

    private func edgeHandle(_ block: RecordingCutawayBlock, edge: RecordingEditEdge) -> some View {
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
                        session.trimCutaway(block.id, edge: edge, toOutput: Double(value.location.x / pixelsPerSecond))
                    }
                    .onEnded { _ in session.endInteraction() }
            )
    }

    /// Diagonal lines, for a clip that cannot be used.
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

/// The cutaway showing at the playhead, over the picture in the preview.
struct RecordingEditorCutawayPreview: View {
    @ObservedObject var session: RecordingEditSession

    var body: some View {
        if let shown = session.shownCutaway {
            ZStack {
                if shown.coversPicture { Color.black }
                RecordingPlayerLayerView(
                    player: session.cutawayPreview.player,
                    playbackPlayer: nil,
                    showsPlayback: false,
                    gravity: shown.fit == .fill ? .resizeAspectFill : .resizeAspect
                )
            }
            .allowsHitTesting(false)
        }
    }
}
