//
//  MainWindowRecordingBar.swift
//  Lectern
//
//  The bar along the bottom of the main window: Record, what it records, and
//  dictation. Laid out like the compose bar of Messages.
//

import SwiftUI

struct MainWindowRecordingBar: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject private var controller: RecordingController
    @ObservedObject private var recordingState: RecordingState
    @ObservedObject private var audioManager: AudioManager
    @ObservedObject private var cameraManager: CameraManager

    /// The prompter is up or a take is recording, so Record is Stop.
    private let isRunning: Bool
    private let isDictating: Bool
    /// The page has words to practise with.
    private let canPractice: Bool
    private let onRecord: () -> Void
    private let onPractice: () -> Void
    private let onDictate: () -> Void
    private let onChooseWindow: () -> Void
    private let onChooseArea: (AreaAspectRatioPreset) -> Void

    private static let controlHeight: CGFloat = 34

    init(
        controller: RecordingController,
        isRunning: Bool,
        isDictating: Bool,
        canPractice: Bool,
        onRecord: @escaping () -> Void,
        onPractice: @escaping () -> Void,
        onDictate: @escaping () -> Void,
        onChooseWindow: @escaping () -> Void,
        onChooseArea: @escaping (AreaAspectRatioPreset) -> Void
    ) {
        self.controller = controller
        recordingState = controller.recordingState
        audioManager = controller.audioManager
        cameraManager = controller.cameraManager
        self.isRunning = isRunning
        self.isDictating = isDictating
        self.canPractice = canPractice
        self.onRecord = onRecord
        self.onPractice = onPractice
        self.onDictate = onDictate
        self.onChooseWindow = onChooseWindow
        self.onChooseArea = onChooseArea
    }

    /// How much of each choice is named, from the widest bar to the narrowest.
    private enum Labels {
        case all, sourceOnly, none
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var isTakingARecording: Bool {
        controller.isStarting || controller.isRecording || controller.isStopping
    }

    private var capturesScreen: Bool {
        recordingState.captureMode != .cameraOnly
    }

    private var usesCamera: Bool {
        !capturesScreen || recordingState.cameraOverlayEnabled
    }

    var body: some View {
        HStack(spacing: 8) {
            recordButton

            practiceButton

            ViewThatFits(in: .horizontal) {
                pill(.all)
                pill(.sourceOnly)
                pill(.none)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private var recordButton: some View {
        let isStop = isRunning || controller.isRecording
        let isOff = isDictating || controller.isStarting || controller.isStopping

        return Button(action: onRecord) {
            Group {
                if isStop {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                } else {
                    RecordGlyph(outerDiameter: 14, innerDiameter: 6)
                }
            }
            .frame(width: Self.controlHeight, height: Self.controlHeight)
            .background(Color.red, in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isOff)
        .opacity(isOff ? 0.4 : 1)
        .help(t(isStop ? "Stop" : "Record"))
        .accessibilityLabel(t(isStop ? "Stop" : "Record"))
    }

    /// A run through the script that is judged and then put away, not kept as a take. As tall and
    /// as bold as Record, beside it; Record stays the red one and the first.
    private var practiceButton: some View {
        let isOff = isRunning || isTakingARecording || isDictating || !canPractice
        let title = t("Practice")

        return Button(action: onPractice) {
            Label(title, systemImage: "stopwatch")
                .font(.system(size: 13, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: Self.controlHeight)
                .background(Color.accentColor, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isOff)
        .opacity(isOff ? 0.4 : 1)
        .help(t("Practice: read the script through the camera and get a coaching card. Nothing is kept as a take."))
        .accessibilityLabel(title)
    }

    private func pill(_ labels: Labels) -> some View {
        HStack(spacing: 4) {
            Group {
                sourceMenu(showsTitle: labels != .none)
                divider
                cameraMenu(showsTitle: labels == .all)
                cameraPreviewButton
                divider
                microphoneMenu(showsTitle: labels == .all)
                if capturesScreen {
                    systemAudioButton
                }
                divider
                AfterRecordingMenu(showsTitle: labels == .all)
            }
            .disabled(isRunning || isTakingARecording)
            .opacity(isRunning || isTakingARecording ? 0.4 : 1)

            Spacer(minLength: 4)

            dictationButton
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .frame(height: Self.controlHeight)
        .background(Color.primary.opacity(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.14))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 2)
    }

    // MARK: - Screen source

    private func sourceMenu(showsTitle: Bool) -> some View {
        Menu {
            choice(t(RecordingCaptureMode.cameraOnly.displayName), isOn: !capturesScreen) {
                controller.selectNoScreenRecording()
            }

            Divider()

            let displays = controller.availableDisplays
            ForEach(displays) { display in
                choice(
                    displays.count > 1 ? "\(display.shortName) · \(display.displayName)" : t("Full screen"),
                    isOn: recordingState.captureMode == .fullScreen && controller.selectedDisplayTarget?.id == display.id
                ) {
                    controller.selectDisplay(display)
                }
            }

            choice(t("Window…"), isOn: recordingState.captureMode == .selectedWindow, action: onChooseWindow)

            Menu(t("Area…")) {
                ForEach(AreaAspectRatioPreset.allCases, id: \.self) { preset in
                    choice(
                        "\(preset.localizedTitle) · \(preset.localizedSubtitle)",
                        isOn: recordingState.captureMode == .selectedArea && recordingState.areaAspectRatioPreset == preset
                    ) {
                        onChooseArea(preset)
                    }
                }
            }
        } label: {
            chip(icon: sourceIcon, title: showsTitle ? sourceTitle : nil)
        }
        .recordingBarMenu()
        .help("\(t("Screen")): \(sourceTitle)")
        .accessibilityLabel("\(t("Screen")): \(sourceTitle)")
    }

    private var sourceIcon: String {
        switch recordingState.captureMode {
        case .fullScreen: return "display"
        case .selectedArea: return "rectangle.dashed"
        case .selectedWindow: return "macwindow"
        case .cameraOnly: return "rectangle.slash"
        }
    }

    private var sourceTitle: String {
        switch recordingState.captureMode {
        case .fullScreen:
            guard controller.availableDisplays.count > 1, let display = controller.selectedDisplayTarget else {
                return t("Full screen")
            }
            return display.shortName
        case .selectedArea:
            let preset = recordingState.areaAspectRatioPreset
            return preset == .custom ? t("Area") : "\(t("Area")) \(preset.localizedTitle)"
        case .selectedWindow:
            return recordingState.selectedWindowTarget.map { shortened($0.ownerName) } ?? t("Window")
        case .cameraOnly:
            return t(RecordingCaptureMode.cameraOnly.displayName)
        }
    }

    // MARK: - Camera

    private func cameraMenu(showsTitle: Bool) -> some View {
        Menu {
            if capturesScreen {
                choice(t("No camera in the recording"), isOn: !recordingState.cameraOverlayEnabled) {
                    recordingState.cameraOverlayEnabled = false
                }
                Divider()
            }

            if cameraManager.availableCameras.isEmpty {
                Text(t("No camera available"))
            } else {
                ForEach(cameraManager.availableCameras) { camera in
                    choice(camera.name, isOn: usesCamera && cameraManager.selectedCameraID == camera.id) {
                        if capturesScreen {
                            recordingState.cameraOverlayEnabled = true
                        }
                        controller.chooseCamera(camera.id)
                    }
                }
            }

            if capturesScreen {
                Divider()
                overlayMenus
            }
        } label: {
            chip(icon: usesCamera ? "video.fill" : "video.slash.fill", title: showsTitle ? cameraTitle : nil)
        }
        .recordingBarMenu()
        .help("\(t("Camera")): \(cameraTitle)")
        .accessibilityLabel("\(t("Camera")): \(cameraTitle)")
    }

    private var cameraTitle: String {
        guard usesCamera else { return t("Camera off") }
        let camera = cameraManager.availableCameras.first { $0.id == cameraManager.selectedCameraID }
        return camera.map { shortened($0.name) } ?? t("No camera")
    }

    /// How the camera bubble of a screen take looks. A new choice replaces
    /// wherever the bubble was last dragged to.
    private var overlayMenus: some View {
        Group {
            Menu(t("Shape")) {
                ForEach(CameraOverlayShape.allCases, id: \.self) { shape in
                    choice(shape.localizedDisplayName, isOn: recordingState.cameraOverlayShape == shape) {
                        recordingState.cameraOverlayShape = shape
                        recordingState.customCameraOverlayFrame = nil
                    }
                }
            }
            Menu(t("Position")) {
                ForEach(CameraOverlayPosition.allCases, id: \.self) { position in
                    choice(position.localizedDisplayName, isOn: recordingState.cameraOverlayPosition == position) {
                        recordingState.cameraOverlayPosition = position
                        recordingState.customCameraOverlayFrame = nil
                    }
                }
            }
            Menu(t("Size")) {
                ForEach(CameraOverlaySize.allCases, id: \.self) { size in
                    choice(size.localizedDisplayName, isOn: recordingState.cameraOverlaySize == size) {
                        recordingState.cameraOverlaySize = size
                        recordingState.customCameraOverlayFrame = nil
                    }
                }
            }
        }
        .disabled(!recordingState.cameraOverlayEnabled)
    }

    private var cameraPreviewButton: some View {
        let title = t(controller.isCheckingCamera ? "Close the camera preview" : "Preview the camera")

        return Button {
            if controller.isCheckingCamera {
                controller.stopCameraCheck()
            } else {
                controller.startCameraCheck()
            }
        } label: {
            toggleIcon(controller.isCheckingCamera ? "eye.fill" : "eye", isOn: controller.isCheckingCamera)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: - Sound

    private func microphoneMenu(showsTitle: Bool) -> some View {
        Menu {
            choice(t("No microphone"), isOn: !recordingState.microphoneEnabled) {
                recordingState.microphoneEnabled = false
            }
            Divider()
            ForEach(audioManager.availableMicrophones) { device in
                choice(
                    device.name,
                    isOn: recordingState.microphoneEnabled && audioManager.selectedMicrophone.id == device.id
                ) {
                    recordingState.microphoneEnabled = true
                    audioManager.selectMicrophone(device)
                    controller.microphoneWasChosen()
                }
            }
        } label: {
            chip(
                icon: recordingState.microphoneEnabled ? "mic.fill" : "mic.slash.fill",
                title: showsTitle ? microphoneTitle : nil
            )
        }
        .recordingBarMenu()
        .help("\(t("Microphone")): \(microphoneTitle)")
        .accessibilityLabel("\(t("Microphone")): \(microphoneTitle)")
    }

    private var microphoneTitle: String {
        recordingState.microphoneEnabled ? shortened(audioManager.selectedMicrophone.name) : t("Mic off")
    }

    private var systemAudioButton: some View {
        let isOn = recordingState.systemAudioEnabled
        let title = t(isOn ? "System audio is recorded" : "System audio is not recorded")

        return Button {
            recordingState.systemAudioEnabled.toggle()
        } label: {
            toggleIcon(isOn ? "speaker.wave.2.fill" : "speaker.slash.fill", isOn: isOn)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: - Dictation

    private var dictationButton: some View {
        let title = t(isDictating ? "Stop dictating" : "Dictate into the script")

        return Button(action: onDictate) {
            Image(systemName: isDictating ? "pause.fill" : "waveform.badge.mic")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color.blue, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isRunning)
        .opacity(isRunning ? 0.4 : 1)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: - Parts

    /// A menu item with a tick when it is the one in use.
    private func choice(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { _ in action() }))
    }

    private func chip(icon: String, title: String?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .frame(height: 26)
        .contentShape(Rectangle())
    }

    private func toggleIcon(_ name: String, isOn: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
            .frame(width: 26, height: 26)
            .background(isOn ? Color.accentColor.opacity(0.14) : Color.clear, in: Circle())
            .contentShape(Circle())
    }

    private func shortened(_ name: String) -> String {
        name.count > 24 ? "\(name.prefix(23))…" : name
    }
}

private extension View {
    /// A menu that looks like its own label, with no bezel or arrow of its own.
    func recordingBarMenu() -> some View {
        menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
    }
}
