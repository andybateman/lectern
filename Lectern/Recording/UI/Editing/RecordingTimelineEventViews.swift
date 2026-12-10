import AppKit
import SwiftUI

struct RecordingTimelineMagnifyView: NSViewRepresentable {
    let onMagnify: (CGFloat) -> Void

    func makeNSView(context: Context) -> RecordingTimelineMagnifyHostView {
        let view = RecordingTimelineMagnifyHostView()
        view.onMagnify = onMagnify
        return view
    }

    func updateNSView(_ nsView: RecordingTimelineMagnifyHostView, context: Context) {
        nsView.onMagnify = onMagnify
    }
}

/// Mouse handling for the ruler, the empty parts of the track and the sound.
struct RecordingTimelineScrubTrackingView: NSViewRepresentable {
    /// Left edge and clickable width of each cut.
    let clipFrames: [(x: CGFloat, width: CGFloat)]
    let notchPositions: [CGFloat]
    /// Left edge and width of each pause.
    let pauseFrames: [(x: CGFloat, width: CGFloat)]
    let playheadX: CGFloat
    let rulerHeight: CGFloat
    let trackHeight: CGFloat
    let soundHeight: CGFloat
    let onDragBegan: () -> Void
    /// Where a drag along the ruler began and where it is now. The last value is
    /// false while Command is held, which turns snapping off.
    let onRulerDrag: (CGFloat, CGFloat, Bool) -> Void
    let onScrub: (CGFloat, Bool) -> Void
    let onDragEnded: () -> Void
    /// A click on a pause, by its place in `pauseFrames`.
    let onSelectPause: (Int) -> Void

    func makeNSView(context: Context) -> RecordingTimelineScrubTrackingHostView {
        let view = RecordingTimelineScrubTrackingHostView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: RecordingTimelineScrubTrackingHostView, context: Context) {
        nsView.clipFrames = clipFrames
        nsView.notchPositions = notchPositions
        nsView.pauseFrames = pauseFrames
        nsView.soundHeight = soundHeight
        nsView.onSelectPause = onSelectPause
        nsView.playheadX = playheadX
        nsView.rulerHeight = rulerHeight
        nsView.trackHeight = trackHeight
        nsView.onDragBegan = onDragBegan
        nsView.onRulerDrag = onRulerDrag
        nsView.onScrub = onScrub
        nsView.onDragEnded = onDragEnded
    }
}

final class RecordingTimelineScrubTrackingHostView: NSView {
    var clipFrames: [(x: CGFloat, width: CGFloat)] = []
    var notchPositions: [CGFloat] = []
    var pauseFrames: [(x: CGFloat, width: CGFloat)] = []
    var soundHeight: CGFloat = 0
    var onSelectPause: ((Int) -> Void)?
    var playheadX: CGFloat = 0
    var rulerHeight: CGFloat = 0
    var trackHeight: CGFloat = 0
    var onDragBegan: (() -> Void)?
    var onRulerDrag: ((CGFloat, CGFloat, Bool) -> Void)?
    var onScrub: ((CGFloat, Bool) -> Void)?
    var onDragEnded: (() -> Void)?

    private enum Drag {
        case ruler(startX: CGFloat)
        case scrub
        /// Pressed on a pause: a click selects it, a drag scrubs.
        case pause(index: Int, startX: CGFloat)
    }

    private var eventMonitor: Any?
    private var drag: Drag?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resetEventMonitor()
    }

    deinit {
        removeEventMonitor()
    }

    private func resetEventMonitor() {
        removeEventMonitor()
        guard window != nil else { return }

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self,
                  let window = self.window,
                  event.window === window
            else {
                return event
            }

            let location = self.convert(event.locationInWindow, from: nil)

            switch event.type {
            case .leftMouseDown:
                guard self.visibleRect.contains(location),
                      let drag = self.drag(startingAt: location)
                else {
                    return event
                }
                self.drag = drag
                self.onDragBegan?()
                self.report(location, event)
                return nil

            case .leftMouseDragged:
                guard self.drag != nil else { return event }
                if case .pause(_, let startX) = self.drag, abs(location.x - startX) > 3 {
                    self.drag = .scrub
                }
                self.report(location, event)
                return nil

            case .leftMouseUp:
                guard self.drag != nil else { return event }
                if case .pause(let index, _) = self.drag {
                    self.onSelectPause?(index)
                }
                self.report(location, event)
                self.drag = nil
                self.onDragEnded?()
                return nil

            default:
                return event
            }
        }
    }

    private func removeEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        drag = nil
    }

    /// Nil leaves the click to the playhead, a cut or a join.
    private func drag(startingAt location: CGPoint) -> Drag? {
        let yFromTop = bounds.height - location.y
        guard yFromTop >= 0, yFromTop <= rulerHeight + trackHeight + soundHeight else { return nil }

        if yFromTop > rulerHeight + trackHeight {
            if let index = pauseFrames.firstIndex(where: { location.x >= $0.x && location.x <= $0.x + $0.width }) {
                return .pause(index: index, startX: location.x)
            }
            return .scrub
        }

        if yFromTop < rulerHeight {
            // The head of the playhead.
            if yFromTop <= 16, abs(location.x - playheadX) <= 12 { return nil }
            return .ruler(startX: location.x)
        }

        let clipTop = rulerHeight + 17
        if yFromTop < clipTop, notchPositions.contains(where: { abs(location.x - $0) <= 7 }) {
            return nil
        }
        if yFromTop >= clipTop, yFromTop <= clipTop + 48,
           clipFrames.contains(where: { location.x >= $0.x && location.x <= $0.x + $0.width }) {
            return nil
        }
        return .scrub
    }

    private func report(_ location: CGPoint, _ event: NSEvent) {
        let x = min(max(location.x, 0), bounds.width)
        let snaps = !event.modifierFlags.contains(.command)
        switch drag {
        case .ruler(let startX): onRulerDrag?(startX, x, snaps)
        case .scrub: onScrub?(x, snaps)
        case .pause, nil: break
        }
    }
}

final class RecordingTimelineMagnifyHostView: NSView {
    var onMagnify: ((CGFloat) -> Void)?
    private var eventMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resetEventMonitor()
    }

    deinit {
        removeEventMonitor()
    }

    private func resetEventMonitor() {
        removeEventMonitor()
        guard window != nil else { return }

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify]) { [weak self] event in
            guard let self,
                  let window = self.window,
                  event.window === window
            else {
                return event
            }

            let location = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(location) else {
                return event
            }

            guard event.magnification != 0 else {
                return event
            }

            self.onMagnify?(event.magnification)
            return nil
        }
    }

    private func removeEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}
