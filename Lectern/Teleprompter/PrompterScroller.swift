//
//  PrompterScroller.swift
//  Lectern
//
//  Where the prompter's text sits, moved on the display's own refresh. The
//  maths is `PrompterEase`; this holds one, and the screen's clock that steps it.
//

import AppKit
import Observation
import QuartzCore
import SwiftUI

/// The vertical offset of the prompter's text. Given a new place to be at, it
/// eases there over the next frames of the display, rather than being set from
/// a timer and animated by SwiftUI.
@MainActor @Observable
final class PrompterScroller {
    /// Where the text is now. Only `PrompterScrollOffset` reads this, so that a frame
    /// of movement redraws the one offset and not the page.
    private(set) var offset = 0.0
    /// The offset in whole lines, which changes only as a line goes by. The page uses
    /// it to choose the lines that are drawn.
    private(set) var cullingLine = 0
    /// The height of a line of the page, which sets what a whole line of offset is.
    @ObservationIgnored var lineHeight = 24.0

    @ObservationIgnored private var ease = PrompterEase()
    /// Set while a display link is there to step the ease, and wakes it.
    @ObservationIgnored fileprivate var wake: (() -> Void)?
    /// When the ease was last stepped, by the display or by the check below.
    @ObservationIgnored private var lastStep = 0.0
    @ObservationIgnored private var isChecking = false

    /// Where the text is going, which is where it is when it is not moving.
    var target: Double { ease.target }

    /// Moves the text to `newTarget` over `duration` seconds, carrying on from the
    /// position and speed it has. With no display to step it, it is there at once.
    func retarget(to newTarget: Double, duration: Double) {
        guard let wake else {
            jump(to: newTarget)
            return
        }
        ease.retarget(to: newTarget, at: CACurrentMediaTime(), duration: duration)
        wake()
        checkTheDisplayIsStepping()
    }

    func jump(to newOffset: Double) {
        ease.jump(to: newOffset)
        publish(newOffset)
    }

    /// One frame of the display, for the time it will be shown. True while more are needed.
    fileprivate func step(at time: Double) -> Bool {
        lastStep = CACurrentMediaTime()
        publish(ease.position(at: time))
        return !ease.isSettled(at: time)
    }

    /// A display that does not step the ease, such as one with its window covered, must not
    /// leave the text where it was: if 40 ms go by with no frame while the text is on its way,
    /// the step is taken here, every 50 ms, until the display takes them again.
    private func checkTheDisplayIsStepping() {
        guard !isChecking else { return }
        isChecking = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            self?.finishCheck()
        }
    }

    private func finishCheck() {
        isChecking = false
        let now = CACurrentMediaTime()
        // Also once it has arrived, so that the last step is not left to a display that is not there.
        if now - lastStep > 0.04 {
            _ = step(at: now)
        }
        if !ease.isSettled(at: now) {
            checkTheDisplayIsStepping()
        }
    }

    private func publish(_ position: Double) {
        if position != offset { offset = position }
        let line = Int((position / max(lineHeight, 1)).rounded())
        if line != cullingLine { cullingLine = line }
    }
}

/// The view's offset, in a view of its own that reads the scroller, so that each frame
/// redraws this and not the words inside it.
struct PrompterScrollOffset<Content: View>: View {
    let scroller: PrompterScroller
    /// What the scroll wheel has moved the text by, on top.
    let manualOffset: CGFloat
    let content: Content

    // Not the memberwise one: this takes the content as a builder and makes it once, here.
    // swiftformat:disable redundantMemberwiseInit
    init(scroller: PrompterScroller, manualOffset: CGFloat, @ViewBuilder content: () -> Content) {
        self.scroller = scroller
        self.manualOffset = manualOffset
        self.content = content()
    }

    // swiftformat:enable redundantMemberwiseInit

    var body: some View {
        content.offset(y: CGFloat(scroller.offset) + manualOffset)
    }
}

/// Steps a scroller on the refresh of the screen its window is on, and sleeps when the
/// scroller has arrived. Put in the background of the view that scrolls.
struct PrompterDisplayLink: NSViewRepresentable {
    let scroller: PrompterScroller

    func makeNSView(context: Context) -> PrompterDisplayLinkView {
        PrompterDisplayLinkView(scroller: scroller)
    }

    func updateNSView(_ view: PrompterDisplayLinkView, context: Context) {}
}

final class PrompterDisplayLinkView: NSView {
    private let scroller: PrompterScroller
    private var link: CADisplayLink?

    init(scroller: PrompterScroller) {
        self.scroller = scroller
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Only a clock: it never takes a click or the scroll wheel from the text.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }

        let link = displayLink(target: self, selector: #selector(frame(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        scroller.wake = { [weak link] in link?.isPaused = false }
    }

    /// The link holds this view, so it is let go when the view leaves its window.
    private func stop() {
        link?.invalidate()
        link = nil
        scroller.wake = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        if !scroller.step(at: link.targetTimestamp) {
            link.isPaused = true
        }
    }
}
