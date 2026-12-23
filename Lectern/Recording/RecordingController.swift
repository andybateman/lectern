import AppKit
import Combine
import Foundation

@MainActor
final class RecordingController: ObservableObject {
    static let shared = RecordingController()
    private static let selectedDisplayIDDefaultsKey = "recording.selectedDisplayID"

    let recordingState = RecordingState(preferences: RecordingCapturePreferences())
    let permissionsManager = PermissionsManager()
    let audioManager = AudioManager()

    private let screenRecorder = ScreenRecorder()
    private let areaSelector = AreaSelector()
    private let windowSelector = WindowSelector()
    private let recordingIndicator = RecordingIndicatorWindow()

    private var circularCameraWindow: CircularCameraWindow?
    private var recordingTimer: Timer?
    private var selectedWindowTrackingTimer: Timer?
    private var pendingStopCompletions: [() -> Void] = []
    private var preparedDisplayID: CGDirectDisplayID?
    /// Where the self view sits with the "No screen recording" source. Kept apart from the camera overlay
    /// frame of the screen modes, so moving one never moves the other.
    private var cameraOnlySelfViewFrame: CGRect?

    @Published var isStarting = false
    @Published private(set) var isStopping = false
    @Published private(set) var isRecording = false {
        didSet {
            if isRecording {
                fluffMarker.start(recordingAt: recordingState.outputURL) { [weak self] in
                    self?.screenRecorder.currentMediaTime
                }
            } else {
                fluffMarker.stop()
            }
        }
    }

    let fluffMarker = RecordingFluffMarker()
    /// The live picture in the main window, for checking framing and light before Record.
    @Published private(set) var isCheckingCamera = false
    @Published private(set) var cameraCheckProblem: String?
    @Published private(set) var isExporting = false
    @Published private(set) var exportStatusText: String?
    /// Kept apart from the controller, so that five updates a second redraw
    /// only the progress bar.
    let exportProgress = RecordingExportProgressModel()
    private var activeExportID: UUID?
    @Published private(set) var pendingCapturedRecording: CapturedRecordingOutput?
    @Published private(set) var recordingLibraryChangeID = UUID()
    @Published private(set) var lastOutputURL: URL?
    @Published var lastError: String?
    /// A practice run's recording once it has stopped. Kept apart from
    /// `pendingCapturedRecording`, so that Review never opens for a run and
    /// nothing that deletes a pending take can reach it. Not published.
    private(set) var pendingPracticeRecording: CapturedRecordingOutput?
    /// What Record had before a practice run, while one is under way.
    private var practiceOutput = PracticeOutputGuard<RecordingMode>()

    var cameraManager: CameraManager {
        screenRecorder.getCameraManager()
    }

    var availableDisplays: [ScreenRecordingDisplayTarget] {
        NSScreen.screens.enumerated().map { index, screen in
            let displayID = CGDirectDisplayID(screen.displayID)
            return ScreenRecordingDisplayTarget(
                id: displayID,
                frame: screen.frame,
                name: screen.localizedName,
                index: index
            )
        }
    }

    var selectedDisplayTarget: ScreenRecordingDisplayTarget? {
        let displays = availableDisplays
        if let selectedDisplayID = recordingState.selectedDisplayID,
           let display = displays.first(where: { $0.id == selectedDisplayID }) {
            return display
        }

        return displays.first { display in
            NSScreen.main?.displayID == display.id
        } ?? displays.first
    }

    var currentRecordingInterfaceFrame: CGRect? {
        resolvedRecordingTarget()?.interfaceFrame ?? selectedDisplayTarget?.frame
    }

    var hasPendingCapturedRecording: Bool {
        pendingCapturedRecording != nil
    }

    private init() {
        configureOutputDirectory()
        restoreSelectedDisplay()

        screenRecorder.setCameraOverlaySnapshotProvider { [weak self] in
            guard let self else { return nil }
            if let snapshot = self.circularCameraWindow?.metadataSnapshot() {
                return snapshot
            }
            guard let frame = self.recordingState.customCameraOverlayFrame else { return nil }
            return CameraOverlaySnapshot(
                frame: frame,
                shape: self.recordingState.cameraOverlayShape,
                size: self.recordingState.cameraOverlaySize
            )
        }

        screenRecorder.setPostProcessingHandler { [weak self] event in
            self?.handleRecordingPostProcessingEvent(event)
        }
    }

    /// Choosing a microphone is when macOS is asked for it, not before.
    func microphoneWasChosen() {
        Task {
            await permissionsManager.requestMicrophonePermissionIfNeverAsked()
        }
    }

    func chooseCamera(_ id: String) {
        cameraManager.chooseCamera(id)
        cameraWasChosen()
    }

    /// Choosing a camera is when macOS is asked for it, not before.
    func cameraWasChosen() {
        // The preview asks for itself, and moves to the chosen camera.
        if isCheckingCamera {
            runCameraCheck()
            return
        }

        Task {
            await permissionsManager.requestCameraPermissionIfNeverAsked()
            cameraManager.refreshCameraDevices()
        }
    }

    func startCameraCheck() {
        guard !isStarting, !recordingState.isRecording, !screenRecorder.isRecording else { return }
        isCheckingCamera = true
        runCameraCheck()
    }

    func stopCameraCheck() {
        guard isCheckingCamera else { return }
        leaveCameraCheck()
        if !isStarting && !recordingState.isRecording && !screenRecorder.isRecording {
            cameraManager.stopCapture()
        }
    }

    func openCameraPrivacySettings() {
        openPrivacySettings(anchor: "Privacy_Camera")
    }

    /// Closes the panel and leaves the camera to whoever is taking it over.
    private func leaveCameraCheck() {
        isCheckingCamera = false
        cameraCheckProblem = nil
    }

    private func runCameraCheck() {
        cameraCheckProblem = nil
        Task { @MainActor [weak self] in
            guard let self, self.isCheckingCamera else { return }
            await self.permissionsManager.requestCameraPermissionIfNeverAsked()
            // The panel may have been closed while the macOS prompt was up.
            guard self.isCheckingCamera else { return }
            guard self.permissionsManager.cameraAuthorized else {
                self.cameraCheckProblem = uiText("Camera access is off for Lectern.")
                return
            }

            self.cameraManager.refreshCameraDevices()
            guard !self.cameraManager.availableCameras.isEmpty else {
                self.cameraCheckProblem = uiText("No camera available")
                return
            }

            do {
                try await self.cameraManager.startCapture()
            } catch {
                // Closing or switching cameras while one is starting also ends up here.
                guard self.isCheckingCamera, !self.cameraManager.isCapturing else { return }
                self.cameraCheckProblem = error.localizedDescription
            }
        }
    }

    /// "No screen recording": the camera is the picture, so it is chosen too.
    func selectNoScreenRecording() {
        recordingState.captureMode = .cameraOnly
        cameraWasChosen()
    }

    func selectDisplay(_ display: ScreenRecordingDisplayTarget) {
        recordingState.captureMode = .fullScreen
        recordingState.selectedDisplayID = display.id
        preparedDisplayID = display.id
        UserDefaults.standard.set(Int(display.id), forKey: Self.selectedDisplayIDDefaultsKey)
        recordingState.selectedWindowTarget = nil
        recordingState.recordingMode = .fullScreen
        // A camera bubble dragged over another source does not belong on this one.
        recordingState.customCameraOverlayFrame = nil
    }

    private func restoreSelectedDisplay() {
        let savedDisplayID = UserDefaults.standard.integer(forKey: Self.selectedDisplayIDDefaultsKey)
        guard savedDisplayID > 0 else { return }
        let displayID = CGDirectDisplayID(savedDisplayID)
        recordingState.selectedDisplayID = displayID
        preparedDisplayID = displayID
    }

    /// Records with the source chosen in the main window, first asking for the
    /// area or the window if there is none yet.
    func record(completion: @escaping (Bool) -> Void) {
        lastError = nil
        switch recordingState.captureMode {
        case .fullScreen:
            recordingState.recordingMode = .fullScreen
            let displayID = selectedDisplayTarget?.id
            preparedDisplayID = displayID
            beginPreparedRecording(displayID: displayID, completion: completion)
        case .selectedArea:
            let area = recordingState.selectedArea
            guard !area.isEmpty else {
                selectArea(aspectRatio: recordingState.areaAspectRatioPreset) { [weak self] drawn in
                    guard let self, drawn else {
                        completion(false)
                        return
                    }
                    self.record(completion: completion)
                }
                return
            }

            recordingState.recordingMode = .selectedArea(area)
            beginPreparedRecording(completion: completion)
        case .selectedWindow:
            guard let target = recordingState.selectedWindowTarget else {
                selectWindow { [weak self] chosen in
                    guard let self, chosen else {
                        completion(false)
                        return
                    }
                    self.record(completion: completion)
                }
                return
            }

            setSelectedWindowTarget(refreshedWindowTarget(target) ?? target)
            beginPreparedRecording(completion: completion)
        case .cameraOnly:
            recordingState.recordingMode = .cameraOnly
            beginPreparedRecording(completion: completion)
        }
    }

    /// Draws the area to record. Giving up leaves the source as it was.
    func selectArea(aspectRatio: AreaAspectRatioPreset, completion: @escaping (Bool) -> Void) {
        areaSelector.selectArea(aspectRatioPreset: aspectRatio) { [weak self] rect in
            guard let self, let rect else {
                completion(false)
                return
            }

            self.recordingState.captureMode = .selectedArea
            self.recordingState.areaAspectRatioPreset = aspectRatio
            self.recordingState.selectedArea = rect
            self.recordingState.recordingMode = .selectedArea(rect)
            self.recordingState.customCameraOverlayFrame = nil
            completion(true)
        }
    }

    /// Picks the window to record. Giving up leaves the source as it was.
    func selectWindow(completion: @escaping (Bool) -> Void) {
        windowSelector.selectWindow { [weak self] target in
            guard let self, let target else {
                completion(false)
                return
            }

            self.recordingState.captureMode = .selectedWindow
            self.setSelectedWindowTarget(target)
            self.recordingState.customCameraOverlayFrame = nil
            completion(true)
        }
    }

    func stopRecording(completion: (() -> Void)? = nil) {
        if let completion {
            pendingStopCompletions.append(completion)
        }

        guard !isStopping else { return }
        guard recordingState.isRecording || screenRecorder.isRecording else {
            runPendingStopCompletions()
            return
        }

        isStopping = true
        stopRecordingTimer()
        stopSelectedWindowTracking()
        recordingIndicator.hideIndicator()
        let expectedOutputURL = recordingState.outputURL
        if let snapshot = circularCameraWindow?.metadataSnapshot() {
            if case .cameraOnly = recordingState.recordingMode {
                cameraOnlySelfViewFrame = snapshot.frame
            } else {
                recordingState.customCameraOverlayFrame = snapshot.frame
            }
        }
        circularCameraWindow?.hide()
        circularCameraWindow = nil

        Task { [self] in
            var didRunStopCompletions = false
            let runStopCompletionsIfNeeded = { [weak self] in
                guard !didRunStopCompletions else { return }
                didRunStopCompletions = true
                self?.runPendingStopCompletions()
            }

            do {
                let stopped = try await screenRecorder.stopRecording()
                keepStoppedRecording(stopped ?? capturedRecordingOutput(for: expectedOutputURL))
            } catch {
                lastError = error.localizedDescription
                keepStoppedRecording(capturedRecordingOutput(for: expectedOutputURL))
            }

            recordingState.stopRecording()
            isRecording = false
            isStopping = false
            // A practice run gives the recorder back to Record before anything else hears it stopped.
            endPracticeRun()
            runStopCompletionsIfNeeded()
        }
    }

    private func capturedRecordingOutput(for outputURL: URL) -> CapturedRecordingOutput? {
        CapturedRecordingOutput(discovering: outputURL)
    }

    /// Where a recording that has just stopped waits: for Review, or, for a practice run, apart from it.
    private func keepStoppedRecording(_ output: CapturedRecordingOutput?) {
        if practiceOutput.isActive {
            pendingPracticeRecording = output
        } else {
            pendingCapturedRecording = output
        }
    }

    // MARK: - Practice

    var isPracticeRun: Bool {
        practiceOutput.isActive
    }

    /// Records the camera for a practice run into `directory`, in a folder named
    /// `sessionName`, whatever the screen source is. Nothing of Record is changed
    /// for good: the output folder, the session name and the mode it had are kept
    /// and put back when the run stops, fails to start or is given up.
    func recordPractice(into directory: URL, sessionName: String, completion: @escaping (Bool) -> Void) {
        guard !practiceOutput.isActive, !isRecording, !isStarting, !isStopping,
              !recordingState.isRecording, !screenRecorder.isRecording
        else {
            completion(false)
            return
        }
        lastError = nil
        pendingPracticeRecording = nil
        _ = practiceOutput.begin(
            directory: recordingState.outputDirectory,
            sessionName: recordingState.outputSessionName,
            mode: recordingState.recordingMode
        )
        recordingState.outputDirectory = directory
        recordingState.outputSessionName = sessionName
        recordingState.recordingMode = .cameraOnly
        beginPreparedRecording { [weak self] started in
            // A run that never started gives the recorder back at once.
            if !started { self?.endPracticeRun() }
            completion(started)
        }
    }

    /// The practice run's recording, once it has stopped, and none after that.
    /// Also gives the recorder back to Record if the run has not yet (a run
    /// given up before it stopped cleanly). Never touches `pendingCapturedRecording`.
    func takePendingPracticeRecording() -> CapturedRecordingOutput? {
        endPracticeRun()
        defer { pendingPracticeRecording = nil }
        return pendingPracticeRecording
    }

    /// Puts back what Record had. Harmless if no run is active, and if called twice.
    private func endPracticeRun() {
        guard let saved = practiceOutput.end() else { return }
        recordingState.outputDirectory = saved.directory
        recordingState.outputSessionName = saved.sessionName
        recordingState.recordingMode = saved.mode
    }

    func renderPendingCapturedRecording(
        mode: RecordingRenderMode,
        exportSettings: RecordingExportSettings = .default
    ) {
        guard let capturedOutput = pendingCapturedRecording, !isExporting else { return }
        renderCapturedRecording(capturedOutput, mode: mode, exportSettings: exportSettings)
    }

    func renderPendingCapturedRecording(
        editDecision: RecordingEditDecision,
        exportSettings: RecordingExportSettings = .default
    ) {
        renderPendingCapturedRecording(mode: .edited(editDecision), exportSettings: exportSettings)
    }

    func renderCapturedRecording(
        _ capturedOutput: CapturedRecordingOutput,
        editDecision: RecordingEditDecision,
        exportSettings: RecordingExportSettings = .default
    ) {
        renderCapturedRecording(capturedOutput, mode: .edited(editDecision), exportSettings: exportSettings)
    }

    func renderCapturedRecording(
        _ capturedOutput: CapturedRecordingOutput,
        mode: RecordingRenderMode,
        exportSettings: RecordingExportSettings = .default
    ) {
        guard !isExporting else { return }
        if pendingCapturedRecording?.outputURL.standardizedFileURL == capturedOutput.outputURL.standardizedFileURL {
            pendingCapturedRecording = nil
        }
        if case .edited = mode { lastError = nil }
        if exportSettings.eyeContactEnabled || exportSettings.captionsEnabled { lastError = nil }
        var exportSettings = exportSettings
        exportSettings.captionEngine = CaptionSpeechEngineChoice.stored()
        exportSettings.delivery.folder = RecordingExportFolderStore().folder
        screenRecorder.renderCapturedRecording(capturedOutput, mode: mode, exportSettings: exportSettings)
        // The export's start event has just set the mode's own status text, so this comes after it.
        if exportSettings.eyeContactEnabled, case .edited = mode, isExporting {
            exportStatusText = uiText("Rendering edit with eye contact")
        }
    }

    func deletePendingCapturedRecording() {
        guard let capturedOutput = pendingCapturedRecording else { return }
        pendingCapturedRecording = nil
        deleteCapturedRecording(capturedOutput)
    }

    /// Tells the take lists that takes have come or gone outside a recording or an export.
    func recordingLibraryDidChange() {
        recordingLibraryChangeID = UUID()
    }

    func deleteCapturedRecording(_ capturedOutput: CapturedRecordingOutput) {
        do {
            _ = try screenRecorder.deleteCapturedRecording(capturedOutput)
            lastOutputURL = nil
            recordingLibraryChangeID = UUID()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func handleRecordingPostProcessingEvent(_ event: RecordingPostProcessingEvent) {
        switch event {
        case .started(let exportID, _, let mode):
            activeExportID = exportID
            exportProgress.state = RecordingExportProgressState()
            isExporting = true
            exportStatusText = uiText(mode.statusText)
        case .progress(let exportID, let pass, let fraction):
            // A report can arrive after its export has finished.
            guard exportID == activeExportID else { return }
            exportProgress.state.add(fraction, pass: pass, at: ProcessInfo.processInfo.systemUptime)
        case .completed(let result):
            activeExportID = nil
            exportProgress.state = RecordingExportProgressState()
            isExporting = false
            exportStatusText = nil
            // A clip that cannot be played stops the export before anything is made.
            if let refusal = result.refusal {
                lastError = refusal
                return
            }
            lastOutputURL = result.finalOutputURL
            recordingLibraryChangeID = UUID()
            revealRecordingInFinder(result.namedCopyURL ?? result.finalOutputURL)
            let notes = [result.gazeSummary?.problemMessage].compactMap { $0 } + result.notes
            if !notes.isEmpty {
                lastError = notes.joined(separator: "\n")
            }
            if case .edited = result.mode, !result.didExportCompositedVideo {
                lastError = uiText("The export failed. The take and any earlier exports are unchanged.")
            }
        }
    }

    private func startRecording(
        displayID requestedDisplayID: CGDirectDisplayID? = nil,
        completion: ((Bool) -> Void)? = nil
    ) {
        guard !recordingState.isRecording && !screenRecorder.isRecording && !isStarting else {
            completion?(false)
            return
        }

        isStarting = true
        lastError = nil
        let displayIDForRecording = requestedDisplayID ?? preparedDisplayID ?? selectedDisplayTarget?.id

        Task {
            await permissionsManager.checkAllPermissions()

            if case .cameraOnly = recordingState.recordingMode {
                await startCameraOnlyRecording(completion: completion)
                isStarting = false
                return
            }

            if !permissionsManager.screenRecordingAuthorized {
                await permissionsManager.requestScreenRecordingPermission()
            }

            guard permissionsManager.screenRecordingAuthorized else {
                isStarting = false
                lastError = "Screen recording permission is required."
                completion?(false)
                return
            }

            if recordingState.microphoneEnabled && !permissionsManager.microphoneAuthorized {
                await permissionsManager.requestMicrophonePermission()
            }

            if recordingState.cameraOverlayEnabled && !permissionsManager.cameraAuthorized {
                await permissionsManager.requestCameraPermission()
            }

            if recordingState.cameraOverlayEnabled && !permissionsManager.cameraAuthorized {
                recordingState.switchCameraOverlayOffForNow()
            }

            if case .selectedWindow = recordingState.recordingMode {
                _ = refreshSelectedWindowTarget()
            }

            // The main window has only just been put away, and must not be in the first frames.
            try? await Task.sleep(nanoseconds: 300_000_000)

            recordingState.startRecording()
            isRecording = true
            startRecordingTimer()

            do {
                try await screenRecorder.startRecording(
                    mode: recordingState.recordingMode,
                    outputURL: recordingState.outputURL,
                    cameraOverlay: recordingState.cameraOverlayEnabled,
                    cameraPosition: recordingState.cameraOverlayPosition,
                    cameraSize: recordingState.cameraOverlaySize,
                    systemAudioEnabled: recordingState.systemAudioEnabled,
                    microphoneEnabled: recordingState.microphoneEnabled,
                    microphoneDeviceID: audioManager.getMicrophoneDeviceIDForSCK(),
                    microphoneAudioDeviceID: audioManager.selectedMicrophone.deviceID,
                    displayID: displayIDForRecording
                )

                showRecordingOverlays()
                completion?(true)
            } catch {
                recordingState.stopRecording()
                isRecording = false
                stopRecordingTimer()
                lastError = error.localizedDescription
                completion?(false)
            }

            isStarting = false
        }
    }

    private func beginPreparedRecording(
        displayID requestedDisplayID: CGDirectDisplayID? = nil,
        completion: @escaping (Bool) -> Void
    ) {
        // A camera only take records the camera that the preview already shows. Leaving it running
        // means the take starts on a settled picture instead of the first frames after a restart.
        if case .cameraOnly = recordingState.recordingMode {
            leaveCameraCheck()
        } else {
            stopCameraCheck()
        }

        startRecording(displayID: requestedDisplayID) { [weak self] started in
            // A take that never started leaves no camera running behind it.
            if let self, !started, !self.recordingState.isRecording, !self.screenRecorder.isRecording {
                self.cameraManager.stopCapture()
            }
            completion(started)
        }
    }

    /// "No screen recording" source: the camera and the microphone are recorded and the screen is not,
    /// so Screen Recording permission is neither checked nor requested here.
    private func startCameraOnlyRecording(completion: ((Bool) -> Void)?) async {
        if !permissionsManager.cameraAuthorized {
            await permissionsManager.requestCameraPermission()
        }

        guard permissionsManager.cameraAuthorized else {
            lastError = "Camera permission is required."
            openPrivacySettings(anchor: "Privacy_Camera")
            completion?(false)
            return
        }

        if recordingState.microphoneEnabled && !permissionsManager.microphoneAuthorized {
            await permissionsManager.requestMicrophonePermission()
        }

        // Sound is half of this recording. If the microphone is switched on but may not be used,
        // stop here instead of quietly producing a silent take.
        guard !recordingState.microphoneEnabled || permissionsManager.microphoneAuthorized else {
            lastError = "Microphone permission is required."
            openPrivacySettings(anchor: "Privacy_Microphone")
            completion?(false)
            return
        }

        recordingState.startRecording()
        isRecording = true
        startRecordingTimer()

        do {
            try await screenRecorder.startRecording(
                mode: .cameraOnly,
                outputURL: recordingState.outputURL,
                microphoneEnabled: recordingState.microphoneEnabled,
                microphoneDeviceID: audioManager.getMicrophoneDeviceIDForSCK()
            )

            showRecordingOverlays()
            completion?(true)
        } catch {
            recordingState.stopRecording()
            isRecording = false
            stopRecordingTimer()
            lastError = error.localizedDescription
            completion?(false)
        }
    }

    private func openPrivacySettings(anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func showRecordingOverlays() {
        if case .cameraOnly = recordingState.recordingMode {
            let window = circularCameraWindow ?? CircularCameraWindow(cameraManager: cameraManager)
            circularCameraWindow = window
            showCameraOnlySelfView(in: window)
            return
        }

        if case .selectedArea(let rect) = recordingState.recordingMode {
            recordingIndicator.showIndicator(for: rect)
        }

        if case .selectedWindow = recordingState.recordingMode {
            startSelectedWindowTracking()
        }

        guard recordingState.cameraOverlayEnabled else { return }

        if circularCameraWindow == nil {
            circularCameraWindow = CircularCameraWindow(cameraManager: cameraManager)
        }

        circularCameraWindow?.show(
            at: recordingState.cameraOverlayPosition,
            size: recordingState.cameraOverlaySize,
            shape: recordingState.cameraOverlayShape,
            recordingRect: currentRecordingFrame(),
            customFrame: recordingState.customCameraOverlayFrame
        ) { [weak self] frame in
            self?.recordingState.customCameraOverlayFrame = frame
        }
    }

    private func currentRecordingFrame() -> CGRect? {
        resolvedRecordingTarget()?.overlayFrame
    }

    private var displayGeometries: [RecordingDisplayGeometry] {
        availableDisplays.map { display in
            RecordingDisplayGeometry(
                id: display.id,
                frame: display.frame,
                name: display.name,
                index: display.index
            )
        }
    }

    private func resolvedRecordingTarget(
        mode: RecordingMode? = nil,
        selectedDisplayID: CGDirectDisplayID? = nil
    ) -> ResolvedRecordingTarget? {
        let activeMode = mode ?? recordingState.recordingMode
        let activeDisplayID = selectedDisplayID
            ?? preparedDisplayID
            ?? recordingState.selectedDisplayID
            ?? selectedDisplayTarget?.id

        return ResolvedRecordingTarget.resolve(
            mode: activeMode,
            selectedDisplayID: activeDisplayID,
            displays: displayGeometries
        )
    }

    private func setSelectedWindowTarget(_ target: WindowRecordingTarget) {
        recordingState.selectedWindowTarget = target
        recordingState.selectedArea = target.frame
        recordingState.recordingMode = .selectedWindow(target)
    }

    private func refreshedWindowTarget(_ target: WindowRecordingTarget) -> WindowRecordingTarget? {
        windowSelector.refreshedTarget(target)
    }

    @discardableResult
    private func refreshSelectedWindowTarget() -> (target: WindowRecordingTarget, frameChanged: Bool)? {
        guard let currentTarget = activeSelectedWindowTarget(),
              let refreshedTarget = refreshedWindowTarget(currentTarget)
        else {
            return nil
        }

        let frameChanged = !rectsApproximatelyEqual(currentTarget.frame, refreshedTarget.frame)
        if frameChanged
            || recordingState.selectedWindowTarget?.windowID != refreshedTarget.windowID
            || recordingState.selectedWindowTarget?.title != refreshedTarget.title
            || recordingState.selectedWindowTarget?.ownerName != refreshedTarget.ownerName {
            setSelectedWindowTarget(refreshedTarget)
        }

        return (refreshedTarget, frameChanged)
    }

    private func activeSelectedWindowTarget() -> WindowRecordingTarget? {
        if let target = recordingState.selectedWindowTarget {
            return target
        }

        if case .selectedWindow(let target) = recordingState.recordingMode {
            return target
        }

        return nil
    }

    private func rectsApproximatelyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) < 0.5
            && abs(lhs.origin.y - rhs.origin.y) < 0.5
            && abs(lhs.width - rhs.width) < 0.5
            && abs(lhs.height - rhs.height) < 0.5
    }

    private func startSelectedWindowTracking() {
        guard selectedWindowTrackingTimer == nil else { return }

        selectedWindowTrackingTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [self] _ in
            Task { @MainActor [weak self] in
                self?.updateSelectedWindowTracking()
            }
        }
    }

    private func stopSelectedWindowTracking() {
        selectedWindowTrackingTimer?.invalidate()
        selectedWindowTrackingTimer = nil
    }

    private func updateSelectedWindowTracking() {
        guard case .selectedWindow = recordingState.recordingMode,
              recordingState.isRecording || screenRecorder.isRecording
        else {
            stopSelectedWindowTracking()
            return
        }

        guard let refresh = refreshSelectedWindowTarget(), refresh.frameChanged else { return }
        updateRecordingCameraWindow(recordingRect: refresh.target.frame)
    }

    private func updateRecordingCameraWindow(recordingRect: CGRect?) {
        guard recordingState.cameraOverlayEnabled else { return }

        circularCameraWindow?.show(
            at: recordingState.cameraOverlayPosition,
            size: recordingState.cameraOverlaySize,
            shape: recordingState.cameraOverlayShape,
            recordingRect: recordingRect,
            customFrame: recordingState.customCameraOverlayFrame
        ) { [weak self] frame in
            self?.recordingState.customCameraOverlayFrame = frame
        }
    }

    /// Self view for the "No screen recording" source. It always shows the whole camera frame, because
    /// that is what gets recorded, and it does not depend on the camera overlay switch.
    private func showCameraOnlySelfView(in window: CircularCameraWindow) {
        window.show(
            at: recordingState.cameraOverlayPosition,
            size: recordingState.cameraOverlaySize,
            shape: .roundedSquare,
            recordingRect: nil,
            customFrame: cameraOnlySelfViewFrame
        ) { [weak self] frame in
            self?.cameraOnlySelfViewFrame = frame
        }
    }

    private func startRecordingTimer() {
        stopRecordingTimer()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [self] _ in
            Task { @MainActor [weak self] in
                self?.recordingState.updateRecordingDuration()
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
    }

    private func runPendingStopCompletions() {
        let completions = pendingStopCompletions
        pendingStopCompletions.removeAll()
        completions.forEach { $0() }
    }

    private func revealRecordingInFinder(_ url: URL) {
        NSWorkspace.shared.open(url.deletingLastPathComponent())
    }

    private func configureOutputDirectory() {
        let outputDirectory = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        recordingState.outputDirectory = outputDirectory
    }
}

/// How far the running export has got, for its progress bar.
@MainActor
final class RecordingExportProgressModel: ObservableObject {
    @Published var state = RecordingExportProgressState()
}
