//
//  RecordingTimelineClipBlock.swift
//  Lectern
//
//  A clip played in sequence, as the cut track draws it: a block of its own
//  length among the cuts, with its picture's name. Click it to select it and
//  put the playhead in it, drag it along the track to play it somewhere else:
//  it goes to the join or end nearest where it is dropped.
//

import SwiftUI

struct RecordingTimelineClipBlock: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    let block: RecordingClipBlock
    /// The true width, however narrow.
    let width: CGFloat
    let onSelect: () -> Void
    /// How far the pointer has moved, in points.
    let onMove: (CGFloat) -> Void
    let onMoveEnd: (CGFloat) -> Void

    @State private var isDragging = false

    /// A very short clip is drawn as it is but can still be clicked.
    static func hitWidth(_ width: CGFloat) -> CGFloat {
        max(width, 10)
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var tint: Color { block.hasProblem ? .red : .indigo }

    var body: some View {
        let shown = Self.hitWidth(width)
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: min(7, shown / 3), style: .continuous)
                .fill(tint.opacity(block.isSelected ? 0.94 : 0.74))
                .overlay {
                    RoundedRectangle(cornerRadius: min(7, shown / 3), style: .continuous)
                        .strokeBorder(Color.white.opacity(block.isSelected ? 0.94 : 0.22), lineWidth: block.isSelected ? 1.5 : 1)
                }
                .shadow(color: .black.opacity(block.isSelected ? 0.24 : 0.10), radius: block.isSelected ? 8 : 3, y: 3)

            HStack(spacing: 6) {
                if shown > 40 {
                    Image(systemName: block.hasProblem ? "exclamationmark.triangle" : "film")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                if shown > 96 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(t("Clip")) \(block.number)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, shown > 40 ? 10 : 0)
            .allowsHitTesting(false)
        }
        .frame(width: shown, height: 48, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { value in
                    isDragging = true
                    onMove(value.translation.width)
                }
                .onEnded { value in
                    guard isDragging else { return }
                    isDragging = false
                    onMoveEnd(value.translation.width)
                }
        )
        .help(help)
        .accessibilityLabel("\(t("Clip")) \(block.number), \(block.label)")
    }

    private var subtitle: String {
        switch block.state {
        case .missing: return "\(t("Missing")): \(block.label)"
        case .changed: return "\(t("Changed")): \(block.label)"
        default: return block.label
        }
    }

    private var help: String {
        switch block.state {
        case .missing:
            return t("This clip's recording is missing. The video cannot be exported until it is put back or the clip is taken out.")
        case .changed:
            return t("This file has changed since it was added, or cannot be used. The video cannot be exported until it is put back or the clip is taken out.")
        default:
            return t("A clip played in sequence: click to select it, drag it to a join or an end to play it there, Delete removes it.")
        }
    }
}
