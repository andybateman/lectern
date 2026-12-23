import AppKit
import SwiftUI

/// The floating Stop button and timer shown while a take records.
final class RecordingStopBarWindow: NSObject {
    private var barWindow: NSWindow?
    private static let windowLevel: NSWindow.Level = .screenSaver + 2
    /// The bar draws its own shadow in a clear window, so the window is this much larger
    /// than the bar on every side. With less, the shadow is cut off square at the edge.
    private static let shadowInset: CGFloat = 24
    /// The room the word "Practice" takes in the bar of a practice run.
    fileprivate static let practiceLabelWidth: CGFloat = 66

    func showStopButton(
        controller: RecordingController,
        isPractice: Bool = false,
        onStop: @escaping () -> Void
    ) {
        hide()

        let visibleFrame = targetVisibleFrame(for: controller.currentRecordingInterfaceFrame)
        let barSize = NSSize(width: 154 + FluffMarkButton.width + (isPractice ? Self.practiceLabelWidth : 0), height: 62)
        let margin: CGFloat = 24
        let frame = NSRect(
            x: visibleFrame.maxX - barSize.width - margin,
            y: visibleFrame.minY + margin,
            width: barSize.width,
            height: barSize.height
        ).insetBy(dx: -Self.shadowInset, dy: -Self.shadowInset)

        let window = configuredWindow(frame: frame)
        let rootView = RecordingStopBarView(
            controller: controller,
            isPractice: isPractice,
            onStop: { [weak self] in
                self?.hide()
                onStop()
            }
        )
        .frame(width: barSize.width, height: barSize.height)
        .padding(Self.shadowInset)

        let contentView = NSHostingView(rootView: rootView)
        contentView.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = contentView
        window.orderFrontRegardless()
    }

    func hide() {
        barWindow?.contentView = nil
        barWindow?.orderOut(nil)
        barWindow?.close()
        barWindow = nil
    }

    private func configuredWindow(frame: NSRect) -> NSWindow {
        let window = RecordingStopBarPanel(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = Self.windowLevel
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        // Moved by its handle alone.
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        // Do not let the floating controls appear in screen recordings.
        window.sharingType = .none
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.worksWhenModal = true
        barWindow = window
        return window
    }

    private func targetVisibleFrame(for targetFrame: CGRect?) -> NSRect {
        if let targetFrame,
           let screen = NSScreen.screens.max(by: { first, second in
               first.frame.intersection(targetFrame).area < second.frame.intersection(targetFrame).area
           }),
           !screen.frame.intersection(targetFrame).isNull {
            return screen.visibleFrame
        }

        return (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 960, height: 640)
    }
}

private extension CGRect {
    var area: CGFloat {
        guard !isNull else { return 0 }
        return max(0, width) * max(0, height)
    }
}

private extension View {
    /// Nearly solid, so that the controls read the same over a light or a dark screen, with a
    /// hairline edge to separate the bar from either. The shadow is the shape's alone: on the
    /// whole view it would also fall from every button and label.
    func recordingBarBackground(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return background {
            shape
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.94))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
        .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
    }
}

private final class RecordingStopBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct RecordingStopBarView: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject private var controller: RecordingController
    @ObservedObject private var recordingState: RecordingState
    let isPractice: Bool
    let onStop: () -> Void

    init(
        controller: RecordingController,
        isPractice: Bool,
        onStop: @escaping () -> Void
    ) {
        self.controller = controller
        self.recordingState = controller.recordingState
        self.isPractice = isPractice
        self.onStop = onStop
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        HStack(spacing: 0) {
            StopWindowDragHandle()
                .frame(width: 18, height: 46)
                .padding(.leading, 7)
                .padding(.trailing, 3)

            Button(action: onStop) {
                ZStack {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.red)
                        .clipShape(Circle())

                    if controller.isStopping {
                        Circle()
                            .fill(Color.black.opacity(0.24))
                            .frame(width: 44, height: 44)
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                }
                .frame(width: 48, height: 46)
            }
            .buttonStyle(.plain)
            .disabled(controller.isStopping)
            .opacity(controller.isStopping ? 0.75 : 1)
            .help(t(isPractice ? "Stop practice" : "Stop recording"))
            .accessibilityLabel(t(isPractice ? "Stop practice" : "Stop recording"))

            Text(timeString(from: recordingState.recordingDuration))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.74))
                .lineLimit(1)
                .frame(width: 50, alignment: .leading)
                .padding(.leading, 6)
                .padding(.trailing, 6)

            if isPractice {
                Text(t("Practice"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: RecordingStopBarWindow.practiceLabelWidth - 6, alignment: .leading)
            }

            FluffMarkButton(marker: controller.fluffMarker)
        }
        .padding(8)
        .recordingBarBackground(cornerRadius: 20)
    }

    private func timeString(from duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

private struct StopWindowDragHandle: View {
    var body: some View {
        WindowDragHandleRepresentable()
            .overlay {
                VStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { _ in
                        Capsule()
                            .fill(Color.primary.opacity(0.34))
                            .frame(width: 4, height: 4)
                    }
                }
            }
            .contentShape(Rectangle())
            .help(uiText("Drag"))
    }
}

private struct WindowDragHandleRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        StopWindowDragHandleView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class StopWindowDragHandleView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}
