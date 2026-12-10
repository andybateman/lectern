//
//  FluffMarkButton.swift
//  Lectern
//

import SwiftUI

/// The stop bar's button for marking a fluffed line, with how many so far.
struct FluffMarkButton: View {
    static let width: CGFloat = 40

    @ObservedObject var marker: RecordingFluffMarker

    var body: some View {
        Button {
            marker.mark()
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 14, weight: .semibold))
                if marker.count > 0 {
                    Text("\(marker.count)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
            }
            .foregroundStyle(.primary.opacity(0.74))
            .frame(width: Self.width, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(uiText("Mark a fluffed line (Control-Option-Z)"))
        .accessibilityLabel(uiText("Mark a fluffed line (Control-Option-Z)"))
    }
}
