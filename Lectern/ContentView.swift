//
//  ContentView.swift
//  Lectern
//
//

import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject private var service = LecternService.shared
    @ObservedObject private var recordingController = RecordingController.shared
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @State private var isRunning = false
    @State private var isDictating = false
    @State private var dictation = DictationManager()
    @State private var dictationHighlightRange: NSRange? = nil
    @State private var dictationCaretPosition: Int? = nil
    @State private var editorCaretPosition: Int = 0
    @State private var showSettings = false
    @State private var settingsInitialTab: SettingsTab = .appearance
    @State private var showAbout = false
    @State private var setupCompleted = AppSetupPreferences.initialSetupCompleted
    @State private var recordingStopBarWindow = RecordingStopBarWindow()
    @StateObject private var recordingReview = RecordingReview()
    @StateObject private var practiceSession = PracticeSession()
    /// The coaching summary for a take that went straight to its export, on the script's screen.
    @StateObject private var stopSummary = StopSummary()
    /// The page a practice run belongs to, while one is under way. Nil otherwise, which is
    /// what keeps every practice hook out of the way of Record.
    @State private var practicePageKey: String?
    @State private var hidesMainUIForRecording = false
    @State private var mainWindowsHiddenForRecording: [NSWindow] = []
    @State private var recordingProblem: String?
    @State private var isShowingPostRecordingOptions = false
    @State private var editingProjectURL: URL?
    @State private var editingProjectTitleText = ""
    @State private var editingPageTitleIndex: Int?
    @State private var editingPageTitleText = ""
    @State private var hoveredProjectURL: URL?
    @State private var hoveredMarkdownURL: URL?
    @State private var isTakesListExpanded = false
    @State private var reExportTake: RecordingTake?
    @State private var takeToDelete: RecordingTake?
    @StateObject private var videoImport = RecordingImportController()
    @FocusState private var isTextFocused: Bool
    @FocusState private var focusedProjectURL: URL?
    @FocusState private var focusedPageTitleIndex: Int?
    @ObservedObject private var fillIns = TeleprompterFillInStore.shared

    private var currentText: Binding<String> {
        Binding(
            get: {
                guard service.currentPageIndex < service.pages.count else { return "" }
                return service.pages[service.currentPageIndex]
            },
            set: { newValue in
                guard service.currentPageIndex < service.pages.count else { return }
                service.updatePageText(at: service.currentPageIndex, to: newValue)
            }
        )
    }

    private var currentPageHasContent: Bool {
        !service.currentPageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var shouldShowVaultPicker: Bool {
        service.vaultURL == nil && !service.launchedExternally
    }

    private var shouldShowSetupWizard: Bool {
        !service.launchedExternally
            && !setupCompleted
    }

    @ViewBuilder
    private var waveformPill: some View {
        let pill = AudioWaveformView(levels: dictation.audioLevels, color: .red)
            .frame(height: 34)
            .frame(maxWidth: 240)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            pill
                .glassEffect(in: .capsule)
        } else {
            pill
                .background(.ultraThinMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        }
        #else
        pill
            .background(.ultraThinMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        #endif
    }

    @State private var highlightClearTimer: Timer?

    // Segment tracking: each recognition session is a "segment"
    @State private var segmentStart: Int = 0
    @State private var segmentLength: Int = 0
    @State private var segmentNeedsSeparator: Bool = false
    // How many chars of the raw recognition result to skip (already committed before cursor move)
    @State private var spokenSkipOffset: Int = 0
    @State private var lastRawSpokenLength: Int = 0

    private func beginNewSegment() {
        let pageIndex = service.currentPageIndex
        guard pageIndex < service.pages.count else { return }
        let text = service.pages[pageIndex]
        let caret = min(editorCaretPosition, text.count)

        // Skip everything already recognized up to this point
        spokenSkipOffset = lastRawSpokenLength

        // Check if we need a space before the new segment
        let charBefore = caret > 0 ? text[text.index(text.startIndex, offsetBy: caret - 1)] : "\n"
        segmentNeedsSeparator = !(charBefore == " " || charBefore == "\n" || caret == 0)
        segmentStart = caret
        segmentLength = 0
    }

    private func startDictation() {
        lastRawSpokenLength = 0
        spokenSkipOffset = 0
        beginNewSegment()

        dictation.onNewSegment = { [self] in
            // Recognition restarted — raw counter resets to 0
            lastRawSpokenLength = 0
            spokenSkipOffset = 0
            beginNewSegment()
        }

        dictation.onTextUpdate = { [self] spokenText in
            lastRawSpokenLength = spokenText.count

            // Only use the portion after the skip offset
            let effectiveText: String
            if spokenSkipOffset < spokenText.count {
                effectiveText = String(spokenText.suffix(spokenText.count - spokenSkipOffset))
            } else {
                effectiveText = ""
            }
            guard !effectiveText.isEmpty else { return }

            let pageIndex = service.currentPageIndex
            guard pageIndex < service.pages.count else { return }
            var text = service.pages[pageIndex]

            // Remove the old segment text
            let safeStart = min(segmentStart, text.count)
            let removeStart = text.index(text.startIndex, offsetBy: safeStart)
            let safeLen = min(segmentLength, text.count - safeStart)
            let removeEnd = text.index(removeStart, offsetBy: safeLen)
            text.removeSubrange(removeStart..<removeEnd)

            // Build the new segment content
            let sep = segmentNeedsSeparator ? " " : ""
            let newSegment = sep + effectiveText
            text.insert(contentsOf: newSegment, at: text.index(text.startIndex, offsetBy: min(segmentStart, text.count)))

            let prevLen = segmentLength
            segmentLength = newSegment.count
            service.updatePageText(at: pageIndex, to: text)

            // Highlight only the newly added characters
            let newChars = segmentLength - prevLen
            if newChars > 0 {
                let highlightStart = segmentStart + prevLen
                dictationHighlightRange = NSRange(location: highlightStart, length: newChars)
            }

            // Move caret to end of segment
            dictationCaretPosition = segmentStart + segmentLength

            // Clear highlight after 1s of silence
            highlightClearTimer?.invalidate()
            highlightClearTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { _ in
                DispatchQueue.main.async {
                    dictationHighlightRange = nil
                }
            }
        }
        dictation.start()
        isDictating = true
    }

    private func stopDictation() {
        highlightClearTimer?.invalidate()
        highlightClearTimer = nil
        dictationHighlightRange = nil
        dictation.stop()
        dictation.onTextUpdate = nil
        dictation.onNewSegment = nil
        isDictating = false
    }

    private var pageTitleHeader: some View {
        let index = service.currentPageIndex
        return HStack(alignment: .top, spacing: 12) {
            if editingPageTitleIndex == index {
                TextField("", text: $editingPageTitleText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                    .focused($focusedPageTitleIndex, equals: index)
                    .onSubmit {
                        finishRenamingPage()
                    }
                    .onExitCommand {
                        cancelRenamingPage()
                    }
            } else {
                Text(service.pageTitle(at: index))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        beginRenamingPage(at: index)
                    }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 32)
        .padding(.bottom, 6)
    }

    /// The script, or Review in its place while a take is being reviewed.
    @ViewBuilder
    private var detailContent: some View {
        if let review = recordingReview.active {
            RecordingEditorView(
                session: review.session,
                controller: recordingController,
                initialSettings: review.initialSettings,
                onBack: { recordingReview.close() },
                onWindow: { recordingReview.attach(to: $0) },
                onDelete: review.onDelete,
                onExport: review.onExport,
                onExportCameraOnly: review.onExportCameraOnly
            )
            // Clear of the title bar, which has no bar of its own in this window.
            .padding(.top, 28)
            .id(ObjectIdentifier(review.session))
        } else if practiceSession.isActive {
            // A practice run's card, in the place of the script.
            PracticeCardView(
                session: practiceSession,
                onBackToScript: { backToScriptFromPractice() },
                onPracticeAgain: {
                    practiceSession.close()
                    startPractice()
                }
            )
            // Clear of the title bar, which has no bar of its own in this window.
            .padding(.top, 28)
        } else {
            mainContent
        }
    }

    /// Leaves the practice card for the script. The run stays kept if its card was ready.
    private func backToScriptFromPractice() {
        practiceSession.close()
        DispatchQueue.main.async { isTextFocused = true }
    }

    /// The coaching summary of a take that went straight to its export. Nothing when there is none.
    @ViewBuilder
    private var stopSummaryPanel: some View {
        if stopSummary.isShowing {
            let report: CoachingReport? = {
                if case .ready(let report) = stopSummary.phase { return report }
                return nil
            }()
            CoachingSummaryPanel(
                report: report,
                isMeasuringEyes: false,
                waitingNote: stopSummary.phase == .waitingForExport
                    ? "The export is running. How the take went follows when it has finished…"
                    : nil,
                onSeeAll: nil,
                onDismiss: { stopSummary.dismiss() }
            )
        }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            pageTitleHeader

            stopSummaryPanel

            ZStack(alignment: .topTrailing) {
                HighlightingTextEditor(
                    text: currentText,
                    font: .systemFont(ofSize: 16, weight: .regular).rounded,
                    highlightRange: dictationHighlightRange,
                    caretPosition: $dictationCaretPosition,
                    editorCaretPosition: $editorCaretPosition
                )
                .onChange(of: editorCaretPosition) { _, newPos in
                    guard isDictating else { return }
                    // If caret moved away from end of current segment, user clicked elsewhere
                    let segmentEnd = segmentStart + segmentLength
                    if newPos != segmentEnd {
                        beginNewSegment()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .white, location: 0.03),
                            .init(color: .white, location: 0.93),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                VStack(spacing: 8) {
                    Spacer()

                    if recordingController.isCheckingCamera {
                        HStack {
                            Spacer()
                            CameraCheckPanel(
                                controller: recordingController,
                                cameraManager: recordingController.cameraManager
                            )
                        }
                    }

                    if isDictating {
                        waveformPill
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .animation(.easeInOut(duration: 0.25), value: isDictating)
            }

            bottomArea
        }
    }

    /// The Fill in strip and the recording bar, as one area under the script.
    private var bottomArea: some View {
        VStack(spacing: 0) {
            Divider()

            let placeholderLabels = TeleprompterFillIns.labels(in: service.currentPageText)
            if !placeholderLabels.isEmpty {
                TeleprompterFillInStrip(labels: placeholderLabels)
                    // The prompter already on screen keeps what it started with.
                    .disabled(isRunning)
            }

            MainWindowRecordingBar(
                controller: recordingController,
                isRunning: isRunning,
                isDictating: isDictating,
                canPractice: currentPageHasContent,
                onRecord: {
                    if isRunning || recordingController.isRecording {
                        stopRecordedTeleprompter()
                    } else {
                        startRecordedTeleprompter()
                    }
                },
                onPractice: { startPractice() },
                onDictate: {
                    if isDictating {
                        stopDictation()
                    } else {
                        startDictation()
                    }
                },
                onChooseWindow: {
                    chooseOnScreen { done in
                        recordingController.selectWindow { _ in done() }
                    }
                },
                onChooseArea: { preset in
                    chooseOnScreen { done in
                        recordingController.selectArea(aspectRatio: preset) { _ in done() }
                    }
                }
            )
        }
        .background(.bar)
    }

    private var vaultPicker: some View {
        VStack(spacing: 16) {
            Spacer()

            VStack(spacing: 8) {
                Text(t("Choose a Lectern Workspace"))
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.primary)

                Text(t("Projects, scripts, and recordings are saved here."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            Button {
                service.chooseVaultFolder()
            } label: {
                Label(t("Choose Folder"), systemImage: "folder")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    var body: some View {
        Group {
            if shouldShowSetupWizard {
                AppSetupView(
                    service: service,
                    controller: recordingController,
                    permissionsManager: recordingController.permissionsManager,
                    audioManager: recordingController.audioManager,
                    cameraManager: recordingController.cameraManager
                ) {
                    setupCompleted = true
                    service.prepareInitialDocument()
                    isTextFocused = true
                }
            } else if shouldShowVaultPicker {
                vaultPicker
            } else {
                GeometryReader { geometry in
                    let sidebarMaxWidth = max(260, geometry.size.width * 0.5)

                    NavigationSplitView {
                        pageSidebar
                            .disabled(recordingReview.isActive || practiceSession.isActive)
                            .navigationSplitViewColumnWidth(min: 210, ideal: 220, max: sidebarMaxWidth)
                    } detail: {
                        detailContent
                            .ignoresSafeArea(.container, edges: .top)
                    }
                }
            }
        }
        .frame(
            minWidth: recordingReview.isActive ? 1160 : (shouldShowSetupWizard ? 620 : 700),
            minHeight: recordingReview.isActive ? 700 : (shouldShowSetupWizard ? 430 : 400)
        )
        .background(.ultraThinMaterial)
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: NotchSettings.shared, initialTab: settingsInitialTab)
        }
        .sheet(isPresented: $showAbout) {
            AboutView()
        }
        .sheet(item: $reExportTake) { take in
            reExportSheet(for: take)
        }
        .alert(
            t("Recording did not start"),
            isPresented: Binding(get: { recordingProblem != nil }, set: { if !$0 { recordingProblem = nil } }),
            presenting: recordingProblem
        ) { _ in
            Button(t("OK"), role: .cancel) {}
        } message: { problem in
            Text(problem)
        }
        .alert(
            t("Video not imported"),
            isPresented: Binding(get: { videoImport.problem != nil }, set: { if !$0 { videoImport.problem = nil } }),
            presenting: videoImport.problem
        ) { _ in
            Button(t("OK"), role: .cancel) {}
        } message: { problem in
            Text(problem)
        }
        .alert(
            "\(t("Delete")) \(takeToDelete?.title ?? "")?",
            isPresented: Binding(get: { takeToDelete != nil }, set: { if !$0 { takeToDelete = nil } }),
            presenting: takeToDelete
        ) { take in
            Button(t("Delete"), role: .destructive) {
                recordingController.deleteCapturedRecording(take.capturedOutput)
            }
            Button(t("Cancel"), role: .cancel) {}
        } message: { take in
            Text(deleteMessage(for: take))
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { notification in
            settingsInitialTab = notification.object as? SettingsTab ?? .appearance
            showSettings = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAbout)) { _ in
            showAbout = true
        }
	        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
	            // Sync button state when app is re-activated (e.g. dock click)
	            isRunning = service.overlayController.isShowing
	        }
	        .onChange(of: focusedPageTitleIndex) { _, newValue in
	            if let editingPageTitleIndex, newValue != editingPageTitleIndex {
	                finishRenamingPage()
	            }
	        }
        .onChange(of: recordingController.hasPendingCapturedRecording) { _, hasPending in
            if hasPending {
                presentPostRecordingRenderOptions()
            } else {
                isShowingPostRecordingOptions = false
            }
        }
	        .onAppear {
            service.prepareInitialDocument()
            // Sync button state with overlay
            if service.overlayController.isShowing {
                isRunning = true
            }
            if LecternService.shared.launchedExternally {
                DispatchQueue.main.async {
                    for window in NSApp.windows where !(window is NSPanel) {
                        window.orderOut(nil)
                    }
                }
            } else {
                isTextFocused = !shouldShowSetupWizard && !shouldShowVaultPicker
            }
        }
        .onDisappear {
            if !hidesMainUIForRecording {
                recordingStopBarWindow.hide()
                recordingController.stopCameraCheck()
            }
        }
    }

    // MARK: - Project Sidebar

    private var pageSidebar: some View {
        VStack(spacing: 0) {
            projectSidebarHeader

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(service.projects.indices, id: \.self) { projectIndex in
                        let project = service.projects[projectIndex]
                        projectSection(project: project, projectIndex: projectIndex)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)

            sidebarFooter
        }
    }

    private var sidebarFooter: some View {
        VStack(spacing: 0) {
            ExportProgressBar(controller: recordingController, progress: recordingController.exportProgress)

            HStack(spacing: 8) {
                Button {
                    finishRenamingPage()
                    finishRenamingProject()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if let projectIndex = service.addProject() {
                            beginRenamingProject(projectIndex: projectIndex)
                        }
                    }
                } label: {
                    Label(t("New Project"), systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 32)
                        .padding(.leading, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    settingsInitialTab = .appearance
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("Settings"))
                .disabled(isRunning || recordingController.isStarting || recordingController.isRecording)
                .opacity(isRunning || recordingController.isStarting || recordingController.isRecording ? 0.4 : 1)
                .padding(.trailing, 12)
            }
            .frame(height: 44)
        }
        .frame(maxWidth: .infinity)
        .layoutPriority(1)
    }

    private var projectSidebarHeader: some View {
        HStack(spacing: 8) {
            Text(service.vaultDisplayName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            Button {
                service.chooseVaultFolder()
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(t("Select Folder as Vault"))
            .help(t("Select Folder as Vault"))

            Button {
                openVaultInFinder()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 13, weight: .medium))

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 7, weight: .bold))
                        .offset(x: 2, y: 1)
                }
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(t("Show Vault in Finder"))
            .help(t("Open Vault in Finder"))
            .disabled(service.vaultURL == nil)
            .opacity(service.vaultURL == nil ? 0.4 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private func projectSection(project: LecternProject, projectIndex: Int) -> some View {
        let isCurrentProject = projectIndex == service.currentProjectIndex
        let isHovered = hoveredProjectURL == project.url

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isCurrentProject ? Color.primary.opacity(0.9) : Color.secondary)
                    .frame(width: 18)

                if editingProjectURL == project.url {
                    TextField("", text: $editingProjectTitleText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .focused($focusedProjectURL, equals: project.url)
                        .onSubmit {
                            finishRenamingProject()
                        }
                        .onExitCommand {
                            cancelRenamingProject()
                        }
                        .onChange(of: focusedProjectURL) { _, focusedURL in
                            if focusedURL != project.url && editingProjectURL == project.url {
                                finishRenamingProject()
                            }
                        }
                } else {
                    Text(project.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isCurrentProject ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                Button {
                    addMarkdown(projectIndex: projectIndex)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .opacity(isHovered ? 1 : 0)
                .allowsHitTesting(isHovered)
                .accessibilityLabel(t("New Markdown"))
                .help(t("New Markdown"))
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onTapGesture {
                guard editingProjectURL != project.url else { return }
                finishRenamingProject()
                withAnimation(.easeInOut(duration: 0.15)) {
                    service.selectProject(at: projectIndex)
                }
            }
            .contextMenu {
                projectContextMenu(projectIndex: projectIndex)
            }
            .onHover { isInside in
                hoveredProjectURL = isInside ? project.url : nil
            }

            VStack(alignment: .leading, spacing: 3) {
                ForEach(project.markdownURLs.indices, id: \.self) { markdownIndex in
                    markdownRow(project: project, projectIndex: projectIndex, markdownIndex: markdownIndex)
                    if projectIndex == service.currentProjectIndex && markdownIndex == service.currentPageIndex {
                        takesList(project: project, markdownIndex: markdownIndex)
                    }
                }
            }
            .padding(.leading, 26)
        }
    }

    @ViewBuilder
    private func projectContextMenu(projectIndex: Int) -> some View {
        Button {
            openProjectInFinder(projectIndex)
        } label: {
            Label(t("Show in Finder"), systemImage: "folder")
        }

        Button {
            beginRenamingProject(projectIndex: projectIndex)
        } label: {
            Label(t("Rename Project"), systemImage: "pencil")
        }

        Divider()

        Button(role: .destructive) {
            removeProject(at: projectIndex)
        } label: {
            Label(t("Delete Project"), systemImage: "trash")
        }
    }

    private func markdownRow(project: LecternProject, projectIndex: Int, markdownIndex: Int) -> some View {
        let isSelected = projectIndex == service.currentProjectIndex && markdownIndex == service.currentPageIndex
        let title = markdownIndex < project.markdownTitles.count ? project.markdownTitles[markdownIndex] : t("Untitled")
        let date = markdownIndex < project.modifiedDates.count ? project.modifiedDates[markdownIndex] : nil
        let markdownURL = markdownIndex < project.markdownURLs.count ? project.markdownURLs[markdownIndex] : nil
        let isHovered = markdownURL != nil && hoveredMarkdownURL == markdownURL
        let isEditingTitle = isSelected && editingPageTitleIndex == markdownIndex

        return HStack(spacing: 8) {
            if isEditingTitle {
                TextField("", text: $editingPageTitleText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .focused($focusedPageTitleIndex, equals: markdownIndex)
                    .onSubmit {
                        finishRenamingPage()
                    }
                    .onExitCommand {
                        cancelRenamingPage()
                    }
            } else {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            if isHovered {
                markdownHoverActions(projectIndex: projectIndex, markdownIndex: markdownIndex)
            } else if let date {
                Text(relativeDateString(from: date))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected || isHovered {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(isSelected ? 0.09 : 0.06))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture {
            selectMarkdown(projectIndex: projectIndex, markdownIndex: markdownIndex)
        }
        .onHover { isInside in
            hoveredMarkdownURL = isInside ? markdownURL : nil
        }
        .contextMenu {
            markdownContextMenu(projectIndex: projectIndex, markdownIndex: markdownIndex)
        }
    }

    @ViewBuilder
    private func takesList(project: LecternProject, markdownIndex: Int) -> some View {
        let found = recordingTakes(project: project, markdownIndex: markdownIndex)
        let takes = found.page
        let isBusy = recordingController.isRecording
            || recordingController.isStarting
            || recordingController.isStopping
        RecordingTakesList(
            takes: takes,
            unmatchedTakes: found.unmatched,
            onAttachUnmatched: { take in
                service.attachTakeFolder(named: take.sessionDirectoryName, toPageAt: markdownIndex)
            },
            libraryChangeID: recordingController.recordingLibraryChangeID,
            isLocked: isBusy || isShowingPostRecordingOptions,
            isDeleteLocked: isBusy || isShowingPostRecordingOptions || recordingController.isExporting,
            isExpanded: $isTakesListExpanded,
            importActivity: videoImport.activity,
            canImport: !isBusy && !recordingController.isExporting,
            onImport: chooseVideosToImport,
            onCancelImport: { videoImport.cancel() },
            onDropVideos: importVideos,
            onReExport: { take in
                isTextFocused = false
                recordingController.stopCameraCheck()
                reExportTake = take
            },
            onEditCuts: { take in
                presentRecordedTakeEditor(
                    for: take.capturedOutput,
                    initialDecision: latestEdit(of: take.capturedOutput)
                )
            },
            onDelete: { take in
                takeToDelete = take
            }
        )
    }

    /// Asks which videos to bring in as takes of the selected page.
    private func chooseVideosToImport() {
        let panel = NSOpenPanel()
        panel.title = t("Import Video")
        panel.message = t("Choose videos to work on as takes of this page. The originals are not changed.")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = RecordingImportNaming.supportedExtensions
            .sorted()
            .compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        _ = importVideos(panel.urls)
    }

    /// Imports each video as a take of the selected page. False if there was
    /// nothing it could take, or the page cannot take one now.
    private func importVideos(_ urls: [URL]) -> Bool {
        guard !recordingController.isRecording, !recordingController.isStarting,
              !recordingController.isStopping, !recordingController.isExporting,
              let projectURL = service.currentProjectDirectoryURL()
        else {
            return false
        }

        let videos = urls.filter { RecordingImportNaming.isSupported($0) }
        guard !videos.isEmpty else {
            videoImport.problem = t("Lectern imports .mov, .mp4 and .m4v files.")
            return false
        }

        let script = TeleprompterFillIns.apply(values: fillIns.values, to: service.currentPageText).text
        videoImport.start(
            videos,
            into: RecordingImportController.Target(
                projectURL: projectURL,
                sessionName: service.currentRecordingSessionName(),
                pageTitle: service.pageTitle(at: service.currentPageIndex),
                scriptText: RecordingCaptionScript.text(pages: [script], startingAt: 0)
            ),
            onChange: {
                recordingController.recordingLibraryDidChange()
                isTakesListExpanded = true
            }
        )
        return true
    }

    /// What deleting a take removes, and any other take that has it as a clip.
    private func deleteMessage(for take: RecordingTake) -> String {
        let removes = t("This removes the recording and every export of it in its folder. Copies saved to your export folder are kept. It cannot be undone.")
        let users = RecordingClipUsage.takesUsing(recordingAt: take.capturedOutput.outputURL)
        guard let warning = RecordingClipUsage.warning(for: users) else { return removes }
        return "\(t(warning))\n\n\(removes)"
    }

    private func reExportSheet(for take: RecordingTake) -> some View {
        ReExportSheet(
            take: take,
            controller: recordingController,
            onExport: { decision, exportSettings in
                recordingController.renderCapturedRecording(
                    take.capturedOutput,
                    editDecision: decision,
                    exportSettings: exportSettings
                )
            },
            onEditCuts: { decision, exportSettings in
                presentRecordedTakeEditor(
                    for: take.capturedOutput,
                    initialDecision: decision,
                    initialSettings: exportSettings
                )
            }
        )
    }

    /// Where editing a take left off: the saved edit or the last export,
    /// whichever is newer. Nil for the whole take.
    private func latestEdit(of capturedOutput: CapturedRecordingOutput) -> RecordingEditDecision? {
        RecordingEditDraft.latest(
            draft: RecordingEditDraft.read(
                forRecordingAt: capturedOutput.outputURL,
                sessionDirectory: capturedOutput.sessionDirectory
            ),
            lastExport: RecordingExportHistory.read(
                forRecordingAt: capturedOutput.outputURL,
                sessionDirectory: capturedOutput.sessionDirectory
            )?.lastExport
        )
    }

    /// The takes of the page, and the ones of the project that no page has.
    private func recordingTakes(
        project: LecternProject,
        markdownIndex: Int
    ) -> (page: [RecordingTake], unmatched: [RecordingTake]) {
        RecordingTakeDiscovery.takes(
            projectURL: project.url,
            projectTitle: project.title,
            pages: service.takeFolderPages(
                projectURL: project.url,
                markdownURLs: project.markdownURLs,
                titles: project.markdownTitles
            ),
            pageIndex: markdownIndex
        )
    }

    @ViewBuilder
    private func markdownHoverActions(projectIndex: Int, markdownIndex: Int) -> some View {
        Menu {
            markdownContextMenu(projectIndex: projectIndex, markdownIndex: markdownIndex)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func markdownContextMenu(projectIndex: Int, markdownIndex: Int) -> some View {
        Button {
            openMarkdownInFinder(projectIndex: projectIndex, markdownIndex: markdownIndex)
        } label: {
            Label(t("Show in Finder"), systemImage: "folder")
        }

        Button {
            beginRenamingMarkdown(projectIndex: projectIndex, markdownIndex: markdownIndex)
        } label: {
            Label(t("Rename File"), systemImage: "pencil")
        }

        if projectIndex == service.currentProjectIndex && service.pages.count > 1 {
            Divider()

            Button(role: .destructive) {
                removePage(at: markdownIndex)
            } label: {
                Label(t("Delete File"), systemImage: "trash")
            }
        }
    }

    // MARK: - Actions

    private func removePage(at index: Int) {
        guard service.pages.count > 1 else { return }
        finishRenamingPage()
        finishRenamingProject()
        withAnimation(.easeInOut(duration: 0.2)) {
            service.removePage(at: index)
        }
    }

    private func removeProject(at index: Int) {
        finishRenamingPage()
        finishRenamingProject()
        withAnimation(.easeInOut(duration: 0.2)) {
            service.removeProject(at: index)
        }
    }

    private func addMarkdown(projectIndex: Int) {
        finishRenamingPage()
        finishRenamingProject()
        withAnimation(.easeInOut(duration: 0.2)) {
            if let markdownIndex = service.addMarkdown(toProjectAt: projectIndex) {
                beginRenamingPage(at: markdownIndex)
            }
        }
    }

    private func openVaultInFinder() {
        guard let vaultURL = service.vaultURL else { return }
        NSWorkspace.shared.open(vaultURL)
    }

    private func openProjectInFinder(_ projectIndex: Int) {
        guard projectIndex >= 0, projectIndex < service.projects.count else { return }
        NSWorkspace.shared.open(service.projects[projectIndex].url)
    }

    private func openMarkdownInFinder(projectIndex: Int, markdownIndex: Int) {
        guard projectIndex >= 0, projectIndex < service.projects.count else { return }
        let project = service.projects[projectIndex]
        guard markdownIndex >= 0, markdownIndex < project.markdownURLs.count else {
            NSWorkspace.shared.open(project.url)
            return
        }

        NSWorkspace.shared.activateFileViewerSelecting([project.markdownURLs[markdownIndex]])
    }

    private func selectMarkdown(projectIndex: Int, markdownIndex: Int) {
        if editingPageTitleIndex != markdownIndex || projectIndex != service.currentProjectIndex {
            finishRenamingPage()
        }
        if projectIndex != service.currentProjectIndex {
            finishRenamingProject()
        }

        withAnimation(.easeInOut(duration: 0.15)) {
            service.selectMarkdown(projectIndex: projectIndex, markdownIndex: markdownIndex)
        }
    }

    private func selectPage(at index: Int) {
        selectMarkdown(projectIndex: service.currentProjectIndex, markdownIndex: index)
    }

    private func beginRenamingProject(projectIndex: Int) {
        guard projectIndex >= 0, projectIndex < service.projects.count else { return }
        finishRenamingPage()
        let project = service.projects[projectIndex]
        editingProjectURL = project.url
        editingProjectTitleText = project.title
        service.selectProject(at: projectIndex)
        DispatchQueue.main.async {
            focusedProjectURL = project.url
        }
    }

    private func beginRenamingMarkdown(projectIndex: Int, markdownIndex: Int) {
        selectMarkdown(projectIndex: projectIndex, markdownIndex: markdownIndex)
        beginRenamingPage(at: markdownIndex)
    }

    private func beginRenamingPage(at index: Int) {
        guard index >= 0, index < service.pages.count else { return }
        selectPage(at: index)
        editingPageTitleIndex = index
        editingPageTitleText = service.pageTitle(at: index)
        DispatchQueue.main.async {
            focusedPageTitleIndex = index
        }
    }

    private func relativeDateString(from date: Date) -> String {
        let interval = max(0, Date().timeIntervalSince(date))
        let minute: TimeInterval = 60
        let hour: TimeInterval = minute * 60
        let day: TimeInterval = hour * 24

        if interval < hour {
            return "\(max(1, Int(interval / minute))) min"
        }
        if interval < day {
            return "\(max(1, Int(interval / hour))) hr"
        }
        return "\(max(1, Int(interval / day))) d"
    }

    private func finishRenamingProject() {
        guard let projectURL = editingProjectURL else { return }
        let title = editingProjectTitleText
        editingProjectURL = nil
        editingProjectTitleText = ""
        focusedProjectURL = nil

        if let projectIndex = service.projects.firstIndex(where: { $0.url.standardizedFileURL == projectURL.standardizedFileURL }) {
            service.renameProject(at: projectIndex, to: title)
        }
    }

    private func cancelRenamingProject() {
        editingProjectURL = nil
        editingProjectTitleText = ""
        focusedProjectURL = nil
    }

    private func finishRenamingPage() {
        guard let index = editingPageTitleIndex else { return }
        service.renamePage(at: index, to: editingPageTitleText)
        editingPageTitleIndex = nil
        editingPageTitleText = ""
        focusedPageTitleIndex = nil
    }

    private func cancelRenamingPage() {
        editingPageTitleIndex = nil
        editingPageTitleText = ""
        focusedPageTitleIndex = nil
    }

    @discardableResult
    private func run() -> Bool {
        guard currentPageHasContent else { return false }
        // Resign text editor focus before showing the overlay to avoid ViewBridge crashes.
        isTextFocused = false
        service.onOverlayDismissed = { [self] in
            service.onOverlayDismissed = nil
            isRunning = false
            service.readPages.removeAll()
            guard !recordingController.isRecording && !recordingController.isStopping else {
                return
            }

            recordingStopBarWindow.hide()
            restoreMainUIAfterRecording(focusEditor: false)
        }
        service.readPages.removeAll()
        service.readCurrentPage(hidesMainWindow: false)
        isRunning = true
        return true
    }

    private func startRecordedTeleprompter() {
        stopSummary.dismiss()
        isTextFocused = false
        prepareRecordingOutputName()
        let shouldShowTeleprompter = currentPageHasContent
        hideMainUIForRecording()

        recordingController.record { started in
            guard started else {
                restoreMainUIAfterRecording()
                // Nothing to say when choosing the area or window was given up.
                recordingProblem = recordingController.lastError
                return
            }

            recordingStopBarWindow.showStopButton(
                controller: recordingController,
                onStop: {
                    stopRecordedTeleprompter()
                }
            )

            recordingController.savePageTitleForExport(service.pageTitle(at: service.currentPageIndex))

            if shouldShowTeleprompter {
                recordingController.saveTeleprompterScriptForCaptions(
                    RecordingCaptionScript.text(
                        pages: service.pages.map { TeleprompterFillIns.apply(values: fillIns.values, to: $0).text },
                        startingAt: service.currentPageIndex
                    )
                )
                recordingController.saveFillInsForCoaching(CoachingFills.make(
                    values: fillIns.values,
                    pages: service.pages,
                    startingAt: service.currentPageIndex
                ))
                if !run() {
                    stopRecordedTeleprompterAndPresentRenderOptions()
                }
            } else {
                closePrompter()
                service.readPages.removeAll()
            }
        }
    }

    /// A run through the page with the camera, judged and put away instead of kept as a take.
    /// It records where Record does not (see `RecordingController.recordPractice`).
    private func startPractice() {
        guard currentPageHasContent, practicePageKey == nil else { return }
        stopSummary.dismiss()
        isTextFocused = false
        let pageKey = currentPracticePageKey()
        practicePageKey = pageKey
        hideMainUIForRecording()

        recordingController.recordPractice(
            into: PracticeStore().pageFolder(for: pageKey),
            sessionName: PracticeStore.newRunName()
        ) { started in
            guard started else {
                practicePageKey = nil
                PracticeStore().removeEmptyFolders()
                restoreMainUIAfterRecording()
                recordingProblem = recordingController.lastError
                return
            }

            recordingStopBarWindow.showStopButton(
                controller: recordingController,
                isPractice: true,
                onStop: {
                    stopRecordedTeleprompter()
                }
            )
            recordingController.saveTeleprompterScriptForCaptions(
                RecordingCaptionScript.text(
                    pages: service.pages.map { TeleprompterFillIns.apply(values: fillIns.values, to: $0).text },
                    startingAt: service.currentPageIndex
                )
            )
            recordingController.saveFillInsForCoaching(CoachingFills.make(
                values: fillIns.values,
                pages: service.pages,
                startingAt: service.currentPageIndex
            ))
            if !run() {
                stopRecordedTeleprompterAndPresentRenderOptions()
            }
        }
    }

    /// The key that keeps a page's practice runs together: the ID its project file gives it.
    private func currentPracticePageKey() -> String {
        let index = service.currentPageIndex
        var pageID: String?
        if let projectURL = service.currentProjectDirectoryURL(), index >= 0, index < service.pageMarkdownURLs.count {
            pageID = service.takeFolderPages(
                projectURL: projectURL,
                markdownURLs: service.pageMarkdownURLs,
                titles: service.pageTitles.indices.map(service.pageTitle)
            )[index].id
        }
        let fileName = index >= 0 && index < service.pageMarkdownURLs.count ? service.pageMarkdownURLs[index].lastPathComponent : nil
        return PracticePageKey.make(pageID: pageID, fileName: fileName, title: service.pageTitle(at: index))
    }

    /// A practice run has stopped: the recorder goes back to Record, and the run is measured.
    private func finishPractice() {
        let pageKey = practicePageKey
        practicePageKey = nil
        let output = recordingController.takePendingPracticeRecording()
        restoreMainUIAfterRecording(focusEditor: false)
        guard let pageKey, let output else {
            PracticeStore().removeEmptyFolders()
            recordingProblem = recordingController.lastError ?? uiText("The practice run was not saved.")
            return
        }
        practiceSession.begin(capturedOutput: output, pageKey: pageKey)
    }

    /// Runs the window or area picker with the main window out of the way.
    private func chooseOnScreen(_ picker: (_ done: @escaping () -> Void) -> Void) {
        isTextFocused = false
        hideMainUIForRecording()
        picker {
            restoreMainUIAfterRecording()
        }
    }

    private func closePrompter() {
        service.closePrompter()
        isRunning = false
    }

    private func hideMainUIForRecording() {
        guard !hidesMainUIForRecording else { return }

        hidesMainUIForRecording = true
        let windowsToHide = NSApp.windows.filter { window in
            !(window is NSPanel) && window.isVisible
        }
        mainWindowsHiddenForRecording = windowsToHide

        windowsToHide.forEach { window in
            window.makeFirstResponder(nil)
            window.orderOut(nil)
        }
    }

    private func restoreMainUIAfterRecording(focusEditor: Bool = true) {
        guard hidesMainUIForRecording else {
            if focusEditor {
                isTextFocused = true
            }
            return
        }

        let windowsToRestore = mainWindowsHiddenForRecording
        mainWindowsHiddenForRecording = []
        hidesMainUIForRecording = false

        NSApp.activate(ignoringOtherApps: true)
        if let window = windowsToRestore.first {
            window.makeKeyAndOrderFront(nil)
        } else if let window = NSApp.windows.first(where: { !($0 is NSPanel) }) {
            window.makeKeyAndOrderFront(nil)
        }

        if focusEditor {
            DispatchQueue.main.async {
                isTextFocused = true
            }
        }
    }

    private func stop() {
        service.onOverlayDismissed = nil
        service.overlayController.dismiss()
        service.readPages.removeAll()
        isRunning = false
    }

    private func stopRecordedTeleprompter() {
        stopRecordedTeleprompterAndPresentRenderOptions()
    }

    private func stopRecordedTeleprompterAndPresentRenderOptions() {
        recordingStopBarWindow.hide()
        closePrompter()
        stop()
        recordingController.stopRecording {
            if practicePageKey != nil {
                finishPractice()
            } else {
                let take = recordingController.pendingCapturedRecording
                if recordingController.exportPendingRecordingStraightAway() {
                    restoreMainUIAfterRecording(focusEditor: false)
                    if let take { beginStopSummary(for: take) }
                } else {
                    presentPostRecordingRenderOptions()
                }
            }
        }
    }

    /// The take went straight to its export, so there is no Review to show the coaching summary on:
    /// it shows on the script's screen from the start of the export, and fills in once the export
    /// is over so that it never delays it (see `StopSummary`). Nothing shows when no card can be made.
    private func beginStopSummary(for take: CapturedRecordingOutput) {
        stopSummary.begin(
            capturedOutput: take,
            settings: CoachingProminenceStore().settings,
            isExporting: { recordingController.isExporting }
        )
    }

    private func presentRecordedTakeEditor(
        for capturedOutput: CapturedRecordingOutput,
        initialDecision: RecordingEditDecision? = nil,
        initialSettings: RecordingExportSettings? = nil
    ) {
        guard !recordingController.isRecording,
              !recordingController.isStopping,
              !recordingController.isStarting,
              !isShowingPostRecordingOptions
        else {
            return
        }

        isTextFocused = false
        recordingController.stopCameraCheck()
        isShowingPostRecordingOptions = true
        DispatchQueue.main.async {
            recordingReview.show(
                capturedOutput: capturedOutput,
                initialDecision: initialDecision,
                initialSettings: initialSettings,
                onDelete: {
                    isShowingPostRecordingOptions = false
                    recordingController.deleteCapturedRecording(capturedOutput)
                },
                onExport: { decision, exportSettings in
                    isShowingPostRecordingOptions = false
                    recordingController.renderCapturedRecording(
                        capturedOutput,
                        editDecision: decision,
                        exportSettings: exportSettings
                    )
                },
                onExportCameraOnly: { output, exportSettings in
                    isShowingPostRecordingOptions = false
                    recordingController.renderCapturedRecording(
                        output,
                        mode: .cameraOnlyTransparent,
                        exportSettings: exportSettings
                    )
                },
                onClose: {
                    isShowingPostRecordingOptions = false
                }
            )
        }
    }

    private func presentPostRecordingRenderOptions(retryIfNeeded: Bool = true) {
        guard let capturedOutput = recordingController.pendingCapturedRecording else {
            if retryIfNeeded {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    presentPostRecordingRenderOptions(retryIfNeeded: false)
                }
            } else {
                restoreMainUIAfterRecording(focusEditor: false)
            }
            return
        }
        guard !isShowingPostRecordingOptions else { return }

        isShowingPostRecordingOptions = true
        restoreMainUIAfterRecording(focusEditor: false)
        DispatchQueue.main.async {
            recordingReview.show(
                capturedOutput: capturedOutput,
                afterRecordStop: true,
                onDelete: {
                    isShowingPostRecordingOptions = false
                    recordingController.deletePendingCapturedRecording()
                },
                onExport: { decision, exportSettings in
                    isShowingPostRecordingOptions = false
                    recordingController.renderPendingCapturedRecording(
                        editDecision: decision,
                        exportSettings: exportSettings
                    )
                },
                onExportCameraOnly: { output, exportSettings in
                    isShowingPostRecordingOptions = false
                    recordingController.renderCapturedRecording(
                        output,
                        mode: .cameraOnlyTransparent,
                        exportSettings: exportSettings
                    )
                },
                onClose: {
                    isShowingPostRecordingOptions = false
                }
            )
        }
    }

    private func prepareRecordingOutputName() {
        recordingController.recordingState.outputSessionName = service.currentRecordingSessionName()
        if let projectDirectoryURL = service.currentProjectDirectoryURL() {
            recordingController.recordingState.outputDirectory = projectDirectoryURL
        }
    }
}

// MARK: - About View

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared

    private var buildSummary: String {
        AppBuildInfo(infoDictionary: Bundle.main.infoDictionary ?? [:]).summary
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(spacing: 16) {
            LecternLogoView(cornerRadius: 18)
                .frame(width: 80, height: 80)

            // App name, version and build time
            // Broken before the date, which would otherwise wrap before the time.
            Text(buildSummary.replacingOccurrences(of: ", built ", with: ",\nbuilt "))
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.center)
                .textSelection(.enabled)

            // Description
            Text(t("Read your script, record yourself, export with captions."))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            Divider().padding(.horizontal, 20)

            Text(t("Copyright 2026 Andy Bateman. Based on CueRecord by Nolan Lai (Apache 2.0)."))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(t("OK")) {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 320)
        .background(.ultraThinMaterial)
    }
}

#Preview {
    ContentView()
}

struct RecordGlyph: View {
    let outerDiameter: CGFloat
    let innerDiameter: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: outerDiameter, height: outerDiameter)

            Circle()
                .fill(Color.red)
                .frame(width: innerDiameter, height: innerDiameter)
        }
        .frame(width: outerDiameter, height: outerDiameter, alignment: .center)
    }
}
