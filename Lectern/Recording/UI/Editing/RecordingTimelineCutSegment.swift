import SwiftUI

struct RecordingTimelineCutSegment: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    let block: RecordingEditBlock
    /// A take made without the screen has only the camera to show.
    var isCameraOnlyTake = false
    let isSelected: Bool
    /// The true width, however narrow.
    let width: CGFloat
    let pixelsPerSecond: CGFloat
    let onSelect: () -> Void
    let onTrimBegin: () -> Void
    /// With the new time of the recording for that edge.
    let onTrim: (RecordingEditEdge, Double) -> Void
    let onTrimEnd: () -> Void
    /// The handle of this cut that the arrow keys move, if either.
    let focusedEdge: RecordingEditEdge?
    /// A click on a handle.
    let onFocus: (RecordingEditEdge) -> Void
    /// Dragging the cut itself, along the track: how far the pointer has
    /// moved, in points. The cut is moved when it ends.
    let isMoving: Bool
    let onMoveBegin: () -> Void
    let onMove: (CGFloat) -> Void
    let onMoveEnd: (CGFloat) -> Void
    /// One place earlier (-1) or later (1), from the menu.
    let onMoveBy: (Int) -> Void
    let canMove: Bool

    @State private var trimBase: (start: Double, end: Double)?
    @State private var isHovered = false
    @State private var isDragging = false

    /// A very short cut is drawn as it is but can still be clicked.
    static func hitWidth(_ width: CGFloat) -> CGFloat {
        max(width, 10)
    }

    private var cut: RecordingEditCut { block.cut }
    private var cornerRadius: CGFloat { min(7, width / 3) }
    /// What can be clicked of a handle: 16 points or more where the cut has
    /// room for two, up to 24.
    private var handleWidth: CGFloat {
        let hitWidth = Self.hitWidth(width)
        return min(24, max(hitWidth / 3, min(16, hitWidth / 2)))
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(segmentColor.opacity(isSelected ? 0.94 : (isHovered ? 0.84 : 0.72)))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.white.opacity(0.94) : Color.white.opacity(isHovered ? 0.36 : 0.18),
                            lineWidth: isSelected ? 1.5 : 1
                        )
                }
                .shadow(color: .black.opacity(isSelected ? 0.24 : 0.10), radius: isSelected ? 8 : 3, y: 3)
                .frame(width: width)

            HStack(spacing: 8) {
                if width > 64 {
                    Image(systemName: cut.layoutMode.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                }

                if width > 112 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(t("Cut")) \(block.number)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("\(t(cut.layoutMode.shortLabel(isCameraOnlyTake: isCameraOnlyTake))) · \(timeString(block.duration))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, width > 64 ? 12 : 0)
            .allowsHitTesting(false)

            trimHandle(.start)
                .frame(maxWidth: .infinity, alignment: .leading)
            trimHandle(.end)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(width: Self.hitWidth(width), height: 48, alignment: .leading)
        .opacity(isMoving ? 0.55 : 1)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .gesture(
            // The handles are in front of the ends of the cut and take their own drags.
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        onMoveBegin()
                    }
                    onMove(value.translation.width)
                }
                .onEnded { value in
                    guard isDragging else { return }
                    isDragging = false
                    onMoveEnd(value.translation.width)
                }
        )
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(t("Move Earlier")) { onMoveBy(-1) }
                .disabled(!canMove)
            Button(t("Move Later")) { onMoveBy(1) }
                .disabled(!canMove)
        }
        .help("\(t("Cut")) \(block.number): \(t("click to select it (Delete removes it), drag it to play it somewhere else, or press [ or ]"))")
        .accessibilityLabel("\(t("Cut")) \(block.number), \(t(cut.layoutMode.shortLabel(isCameraOnlyTake: isCameraOnlyTake)))")
        .accessibilityAction(named: t("Move Earlier")) { onMoveBy(-1) }
        .accessibilityAction(named: t("Move Later")) { onMoveBy(1) }
    }

    private var segmentColor: Color {
        switch cut.layoutMode {
        case .cameraFullScreen:
            return Color.purple
        case .screenFullScreen:
            return Color.accentColor
        case .screenWithCamera:
            return Color.teal
        }
    }

    private func trimHandle(_ edge: RecordingEditEdge) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: handleWidth, height: 48)
            .overlay(alignment: edge == .start ? .leading : .trailing) {
                handleGrip(isFocused: focusedEdge == edge)
            }
            .contentShape(Rectangle())
            .gesture(
                // Global, because the cut moves under the pointer as it is
                // trimmed. A press that never moves is a click on the handle.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if trimBase == nil {
                            guard abs(value.translation.width) >= 1 else { return }
                            trimBase = (block.sourceStart, block.sourceEnd)
                            onTrimBegin()
                        }
                        guard let trimBase else { return }
                        let delta = Double(value.translation.width / max(pixelsPerSecond, 0.001))
                        onTrim(edge, (edge == .start ? trimBase.start : trimBase.end) + delta)
                    }
                    .onEnded { _ in
                        guard trimBase != nil else {
                            onFocus(edge)
                            return
                        }
                        trimBase = nil
                        onTrimEnd()
                    }
            )
            .help(t(edge == .start
                ? "Trim start: drag, or click and use Left and Right (a frame). Hold Command to stop snapping."
                : "Trim end: drag, or click and use Left and Right (a frame). Hold Command to stop snapping."))
    }

    private func handleGrip(isFocused: Bool) -> some View {
        let width = min(10, handleWidth)
        let strength = isFocused || isSelected || isHovered ? 0.9 : 0.45

        return RoundedRectangle(cornerRadius: min(3, width / 3), style: .continuous)
            .fill(isFocused ? Color.yellow : Color.white.opacity(strength * 0.55))
            .overlay {
                Capsule()
                    .fill((isFocused ? Color.black : Color.white).opacity(strength))
                    .frame(width: min(2, width / 3), height: 18)
            }
            .frame(width: width, height: 34)
            .padding(.horizontal, min(2, handleWidth - width))
    }

    private func timeString(_ seconds: Double) -> String {
        let safeSeconds = max(0, seconds)
        let minutes = Int(safeSeconds) / 60
        let wholeSeconds = Int(safeSeconds) % 60
        return String(format: "%02d:%02d", minutes, wholeSeconds)
    }
}
