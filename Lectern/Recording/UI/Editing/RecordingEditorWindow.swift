import AppKit
import AVFoundation
import Combine
import SwiftUI

/// Review, the step after a take is recorded, inside the main window: its
/// preview, transcript, timeline and export choices take the place of the script
/// until it is closed. The window grows for it, and goes back to its size after.
@MainActor
final class RecordingReview: ObservableObject {
    /// What is being reviewed, and what to do when it is left.
    struct Active {
        let session: RecordingEditSession
        let initialSettings: RecordingExportSettings
        let onDelete: () -> Void
        let onExport: (RecordingEditDecision, RecordingExportSettings) -> Void
        let onExportCameraOnly: (CapturedRecordingOutput, RecordingExportSettings) -> Void
    }

    /// The review that is showing, for the Edit menu's Undo and Redo.
    weak static var current: RecordingReview?

    @Published private(set) var active: Active?

    var isActive: Bool { active != nil }

    private var onClose: (() -> Void)?
    private var keyMonitor: Any?
    private weak var window: NSWindow?
    /// The window that has been given room, so that it is only once.
    private weak var grownWindow: NSWindow?
    /// The window as it was before the review made room for itself.
    private var frameBeforeReview: NSRect?

    /// One cut covering the whole take, as the editor first shows it.
    static func wholeTakeDecision(for capturedOutput: CapturedRecordingOutput) -> RecordingEditDecision {
        RecordingEditDecision(cuts: [RecordingEditSession.wholeTakeCut(for: capturedOutput)])
    }

    /// Settings is a sheet of the main window, which the review is in.
    static func openCaptionSettings() {
        NotificationCenter.default.post(name: .openSettings, object: SettingsTab.captions)
    }

    /// - Parameters:
    ///   - initialDecision: The edit to start from, such as the saved one. Nil
    ///     for the whole take.
    ///   - initialSettings: Export choices to start from; by default the ones last used.
    ///   - afterRecordStop: Review is opening because a Record has just stopped, so the coaching
    ///     summary is due (when its setting is on and a card can be made).
    func show(
        capturedOutput: CapturedRecordingOutput,
        initialDecision: RecordingEditDecision? = nil,
        initialSettings: RecordingExportSettings? = nil,
        afterRecordStop: Bool = false,
        in window: NSWindow? = nil,
        onDelete: @escaping () -> Void,
        onExport: @escaping (RecordingEditDecision, RecordingExportSettings) -> Void,
        onExportCameraOnly: @escaping (CapturedRecordingOutput, RecordingExportSettings) -> Void,
        onClose: @escaping () -> Void
    ) {
        guard active == nil else { return }

        // The size of the window as it is now, before the review's own least
        // size makes it bigger. By default the window of the app that is showing.
        if let host = window ?? NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible && $0.canBecomeMain }) {
            self.window = host
            frameBeforeReview = host.frame
        }

        self.onClose = onClose
        let session = RecordingEditSession(capturedOutput: capturedOutput, initialDecision: initialDecision)
        session.coaching.configure(settings: CoachingProminenceStore().settings, afterRecordStop: afterRecordStop)
        active = Active(
            session: session,
            initialSettings: initialSettings ?? RecordingExportPreferences().settings,
            onDelete: { [weak self] in
                self?.hide()
                onDelete()
            },
            onExport: { [weak self] decision, exportSettings in
                self?.hide()
                onExport(decision, exportSettings)
            },
            onExportCameraOnly: { [weak self] output, exportSettings in
                self?.hide()
                onExportCameraOnly(output, exportSettings)
            }
        )
        Self.current = self
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            var passedOn: NSEvent? = event
            MainActor.assumeIsolated {
                passedOn = self?.take(event) ?? (self == nil ? event : nil)
            }
            return passedOn
        }
    }

    /// Goes back to the script, keeping the edit as it was saved.
    func close() {
        hide()
        let close = onClose
        onClose = nil
        close?()
    }

    private func hide() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let session = active?.session {
            session.endInteraction()
            session.pause()
            session.stopListening()
            session.coaching.stop()
        }
        active = nil
        if Self.current === self { Self.current = nil }

        // Once the script is back and its smaller least size is in force, which
        // takes a moment: a window cannot be made smaller than its content allows.
        if let window, let frame = frameBeforeReview {
            Self.restore(window, to: frame, attempt: 0)
        }
        frameBeforeReview = nil
        window = nil
        grownWindow = nil
    }

    /// Told which window the review is in, which then makes room for it.
    func attach(to window: NSWindow) {
        guard active != nil, grownWindow !== window else { return }
        self.window = window
        grownWindow = window
        if frameBeforeReview == nil { frameBeforeReview = window.frame }
        let room = Self.frame(of: window.frame, growingWithin: window.screen?.visibleFrame)
        if room != window.frame {
            window.setFrame(room, display: true, animate: true)
        }
    }

    private static func restore(_ window: NSWindow, to frame: NSRect, attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.05 : 0.15)) { [weak window] in
            guard let window, window.frame.size != frame.size else { return }
            window.setFrame(frame, display: true, animate: attempt == 0)
            if attempt < 8 { restore(window, to: frame, attempt: attempt + 1) }
        }
    }

    /// A frame big enough for the review, from the top left of the window as it
    /// is and kept on the screen.
    static func frame(of current: NSRect, growingWithin screen: NSRect?) -> NSRect {
        let wanted = NSSize(width: 1280, height: 820)
        guard let screen else { return current }
        let width = min(max(current.width, wanted.width), screen.width)
        let height = min(max(current.height, wanted.height), screen.height)
        let x = min(max(current.minX, screen.minX), screen.maxX - width)
        let y = max(screen.minY, min(current.maxY - height, screen.maxY - height))
        return NSRect(x: x, y: y, width: width, height: height)
    }

    // MARK: Keys

    /// The editing keys, taken before any control does, as the editor's own
    /// window used to. Text being typed and a sheet keep theirs.
    private func take(_ event: NSEvent) -> NSEvent? {
        guard let session = active?.session,
              let window, event.window === window,
              window.attachedSheet == nil,
              !(window.firstResponder is NSText) else {
            return event
        }
        let flags = event.modifierFlags
        guard let command = RecordingEditorCommand.forKey(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers ?? "",
            command: flags.contains(.command),
            shift: flags.contains(.shift),
            option: flags.contains(.option),
            control: flags.contains(.control)
        ) else {
            return event
        }
        if !event.isARepeat || command.repeats {
            session.perform(command)
        }
        return nil
    }

    // MARK: Edit menu

    var canUndo: Bool { active?.session.canUndo == true }
    var canRedo: Bool { active?.session.canRedo == true }

    func undo() { active?.session.undo() }
    func redo() { active?.session.redo() }
}

/// Reports the window a view is in.
struct RecordingReviewWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { onWindow(window) }
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { onWindow(window) }
        }
    }
}

struct RecordingEditorView: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    @ObservedObject var controller: RecordingController
    /// The coaching card's measuring and what is shown of it, shared by the strip, the summary and the section.
    @ObservedObject private var coaching: ReviewCoaching

    /// Back to the script.
    let onBack: () -> Void
    let onWindow: (NSWindow) -> Void
    let onDelete: () -> Void
    let onExport: (RecordingEditDecision, RecordingExportSettings) -> Void
    let onExportCameraOnly: (CapturedRecordingOutput, RecordingExportSettings) -> Void

    @State private var timelineHeight: CGFloat = 332
    @State private var timelineResizeStartHeight: CGFloat?
    @State private var exportSettings: RecordingExportSettings
    /// Why the export was not started, when a clip in the edit cannot be played.
    @State private var clipProblem: String?
    /// What the delete confirmation says, nil while it is not showing.
    @State private var deleteMessage: String?

    private let minimumTimelineHeight: CGFloat = 298
    private let maximumTimelineHeight: CGFloat = 380

    init(
        session: RecordingEditSession,
        controller: RecordingController,
        initialSettings: RecordingExportSettings,
        onBack: @escaping () -> Void,
        onWindow: @escaping (NSWindow) -> Void,
        onDelete: @escaping () -> Void,
        onExport: @escaping (RecordingEditDecision, RecordingExportSettings) -> Void,
        onExportCameraOnly: @escaping (CapturedRecordingOutput, RecordingExportSettings) -> Void
    ) {
        self.session = session
        coaching = session.coaching
        self.controller = controller
        self.onBack = onBack
        self.onWindow = onWindow
        self.onDelete = onDelete
        self.onExport = onExport
        self.onExportCameraOnly = onExportCameraOnly
        _exportSettings = State(initialValue: initialSettings)
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    /// Remembers what was chosen and returns what this take can run.
    private func confirmedExportSettings() -> RecordingExportSettings {
        let eyeContact = RecordingExportOptionsView.eyeContactAvailability(for: session.capturedOutput)
        RecordingExportPreferences().remember(exportSettings, eyeContact: eyeContact)
        return exportSettings.gated(by: eyeContact)
    }

    var body: some View {
        VStack(spacing: 0) {
            ReviewCoachingBand(plan: coaching.plan(for: session), coaching: coaching)

            HSplitView {
                previewPane
                    .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity)

                inspector
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 400, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)

            Divider()

            timelineResizeHandle

            RecordingEditorTimeline(session: session, onLibraryChange: { controller.recordingLibraryDidChange() })
                .frame(height: timelineHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(RecordingReviewWindowReader(onWindow: onWindow))
        .background(ReviewCoachingDriver(session: session, coaching: coaching))
        .onAppear {
            session.setPreviewAspect(exportSettings.aspectRatio)
            session.previewSettings = exportSettings
        }
        .onChange(of: exportSettings.aspectRatio) { _, shape in
            session.setPreviewAspect(shape)
        }
        .onChange(of: exportSettings) { _, settings in
            session.previewSettings = settings
        }
        .onDisappear {
            session.pause()
        }
        .alert(
            t("A clip cannot be played"),
            isPresented: Binding(get: { clipProblem != nil }, set: { if !$0 { clipProblem = nil } })
        ) {
            Button(t("OK"), role: .cancel) { clipProblem = nil }
        } message: {
            Text(clipProblem ?? "")
        }
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    session.pause()
                    onBack()
                } label: {
                    Label(t("Script"), systemImage: "chevron.left")
                }
                .controlSize(.small)
                .help(t("Back to the script. The edit is kept with the take."))
                .accessibilityLabel(t("Close the review and go back to the script"))

                Text(t("Review"))
                    .font(.headline)
                if let block = session.blocks.first(where: { $0.id == session.shownCut?.id }) {
                    Text("\(timeString(block.sourceStart)) - \(timeString(block.sourceEnd))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)

            RecordingEditorPreviewCanvas(session: session)
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
        }
    }

    /// The same words as the take list's confirmation: what is removed, and first
    /// the takes that use this recording as a clip.
    private func confirmationOfDelete() -> String {
        let removes = t("This removes the recording and every export of it in its folder. Copies saved to your export folder are kept. It cannot be undone.")
        let users = RecordingClipUsage.takesUsing(recordingAt: session.capturedOutput.outputURL)
        guard let warning = RecordingClipUsage.warning(for: users) else { return removes }
        return "\(t(warning))\n\n\(removes)"
    }

    private var topRightActions: some View {
        HStack(spacing: 8) {
            Button(role: .destructive) {
                session.pause()
                deleteMessage = confirmationOfDelete()
            } label: {
                Label(t("Delete Recording"), systemImage: "trash")
            }
            .controlSize(.small)
            .disabled(controller.isExporting)
            .help(t("Delete recording: removes this take"))
            .alert(
                t("Delete this recording?"),
                isPresented: Binding(get: { deleteMessage != nil }, set: { if !$0 { deleteMessage = nil } })
            ) {
                Button(t("Delete"), role: .destructive) {
                    deleteMessage = nil
                    onDelete()
                }
                Button(t("Cancel"), role: .cancel) { deleteMessage = nil }
            } message: {
                Text(deleteMessage ?? "")
            }

            Button {
                session.pause()
                let decision = session.exportDecision
                let recordingURL = session.capturedOutput.outputURL
                Task { @MainActor in
                    // A clip that cannot be played would take an intro or an
                    // outro out of the video without a word, so say so here,
                    // with the editor still open to fix it.
                    let problems = await SequenceClips.problems(in: decision, forRecordingAt: recordingURL)
                    guard problems.isEmpty else {
                        clipProblem = SequenceClips.refusal(for: problems)
                        return
                    }
                    onExport(decision, confirmedExportSettings())
                }
            } label: {
                Label(t("Export"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .keyboardShortcut(.defaultAction)
            .disabled(controller.isExporting || session.isFindingFluffs)
            .help(t(session.isFindingFluffs ? "Still looking for fluffed lines" : "Export the edit (Return)"))

            Button {
                session.pause()
                onExportCameraOnly(session.capturedOutput, confirmedExportSettings())
            } label: {
                Label(t("Transparent Camera"), systemImage: "person.crop.rectangle")
            }
            .controlSize(.small)
            .disabled(!session.capturedOutput.canRenderCameraOnly || controller.isExporting)
            .help(t("Transparent camera: renders the camera alone on a transparent background"))
            .accessibilityLabel(t("Render camera only with transparent background"))
        }
    }

    private var inspector: some View {
        // Coaching first, under the export buttons, when Review opens on it and a card can be made.
        let coachingFirst = coaching.plan(for: session).leadsInspector
        return ScrollViewReader { proxy in
            inspectorList(coachingFirst: coachingFirst)
                .onChange(of: coaching.seeAllRequests) {
                    withAnimation { proxy.scrollTo(RecordingEditorCoachingSection.anchor, anchor: .top) }
                }
        }
    }

    private func inspectorList(coachingFirst: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                topRightActions
                    .frame(maxWidth: .infinity, alignment: .trailing)

                if coachingFirst {
                    RecordingEditorCoachingSection(session: session, coaching: coaching)
                }

                currentCutSummary

                RecordingEditorTidyUpSection(session: session)

                RecordingEditorTranscriptSection(session: session)

                RecordingEditorFluffSection(session: session)

                if !coachingFirst {
                    RecordingEditorCoachingSection(session: session, coaching: coaching)
                }

                RecordingEditorOverlaySection(session: session)

                RecordingEditorCutawaySection(session: session, onLibraryChange: { controller.recordingLibraryDidChange() })

                RecordingEditorClipSection(session: session, onLibraryChange: { controller.recordingLibraryDidChange() })

                RecordingExportOptionsView(
                    settings: $exportSettings,
                    capturedOutput: session.capturedOutput,
                    sourceSize: session.framedSourceSize,
                    openCaptionSettings: RecordingReview.openCaptionSettings,
                    currentFrameTime: { session.playheadTime },
                    hasClipsInSequence: !session.edit.clips.isEmpty
                )

                RecordingEditorFramingSection(session: session)

                // A camera only take has one picture, so there is no layout to choose
                // and no separate camera track to report as missing.
                if !session.capturedOutput.isCameraOnlyRecording {
                    modeSection
                    cameraSection
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var currentCutSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("Current Cut"))
                .font(.headline)

            if let block = session.blocks.first(where: { $0.id == session.selectedCut?.id }) {
                HStack(spacing: 6) {
                    Image(systemName: block.cut.layoutMode.systemImage)
                        .foregroundStyle(.secondary)
                    Text("\(t("Cut")) \(block.number)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }
                // Where it comes from in the recording.
                Text("\(timeString(block.sourceStart)) - \(timeString(block.sourceEnd))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("Display Mode"))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Picker(t("Display Mode"), selection: layoutModeBinding) {
                ForEach(RecordingEditLayoutMode.allCases, id: \.self) { mode in
                    Label(t(mode.shortLabel), systemImage: mode.systemImage)
                        .tag(mode)
                        .disabled(mode.requiresCamera && !session.hasCamera)
                }
            }
            .pickerStyle(.segmented)
            .help(t("Display mode of the current cut: person, screen, or both"))
        }
    }

    @ViewBuilder
    private var cameraSection: some View {
        if session.hasCamera {
            VStack(alignment: .leading, spacing: 12) {
                Text(t("Camera Shape"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Picker(t("Shape"), selection: cameraShapeBinding) {
                    ForEach(CameraOverlayShape.allCases, id: \.self) { shape in
                        Text(shape.localizedDisplayName)
                            .tag(shape)
                    }
                }
                .pickerStyle(.menu)
                .help(t("Camera shape of the current cut"))
            }
            .disabled(session.selectedCut?.layoutMode == .screenFullScreen)
        } else {
            Text(t("No camera track was recorded."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var timelineResizeHandle: some View {
        RoundedRectangle(cornerRadius: 999, style: .continuous)
            .fill(Color.secondary.opacity(timelineResizeStartHeight == nil ? 0.24 : 0.48))
            .frame(width: 58, height: 3)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if timelineResizeStartHeight == nil {
                            timelineResizeStartHeight = timelineHeight
                        }
                        let startHeight = timelineResizeStartHeight ?? timelineHeight
                        timelineHeight = min(
                            max(startHeight - value.translation.height, minimumTimelineHeight),
                            maximumTimelineHeight
                        )
                    }
                    .onEnded { _ in
                        timelineResizeStartHeight = nil
                    }
            )
            .help(t("Resize timeline: drag up or down"))
            .background(Color(nsColor: .windowBackgroundColor))
    }

    private var layoutModeBinding: Binding<RecordingEditLayoutMode> {
        Binding {
            session.selectedCut?.layoutMode ?? .screenFullScreen
        } set: { mode in
            session.updateSelectedCut { cut in
                cut.layoutMode = mode
            }
        }
    }

    private var cameraShapeBinding: Binding<CameraOverlayShape> {
        Binding {
            session.selectedCut?.cameraShape ?? .circle
        } set: { shape in
            session.updateSelectedCut { cut in
                cut.cameraShape = shape
            }
        }
    }

    private func timeString(_ seconds: Double) -> String {
        let safeSeconds = max(0, seconds)
        let minutes = Int(safeSeconds) / 60
        let wholeSeconds = Int(safeSeconds) % 60
        let tenths = Int((safeSeconds.truncatingRemainder(dividingBy: 1) * 10).rounded(.down))
        return String(format: "%02d:%02d.%01d", minutes, wholeSeconds, tenths)
    }
}
