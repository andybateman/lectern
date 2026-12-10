import Foundation

// Checks that the capture choices come back in the next session.

@MainActor
func testCapturePreferencesRestoreNextSession() throws {
    let preferences = RecordingCapturePreferences(store: MemoryPreferenceStore())

    let first = RecordingState(preferences: preferences)
    try expect(first.captureMode == .fullScreen && first.microphoneEnabled, "Nothing chosen yet should mean the defaults")
    try expect(preferences.settings == RecordingCaptureSettings(), "Starting up should not count as a choice")

    first.captureMode = .cameraOnly
    first.microphoneEnabled = false
    first.systemAudioEnabled = false
    first.areaAspectRatioPreset = .nineBySixteen
    first.cameraOverlayEnabled = false
    first.cameraOverlayPosition = .bottomLeft
    first.cameraOverlaySize = .large
    first.cameraOverlayShape = .roundedBox

    let second = RecordingState(preferences: preferences)
    try expect(second.captureMode == .cameraOnly, "The source should come back")
    try expect(!second.microphoneEnabled, "The microphone switch should come back")
    try expect(!second.systemAudioEnabled, "The system audio switch should come back")
    try expect(second.areaAspectRatioPreset == .nineBySixteen, "The area ratio should come back")
    try expect(!second.cameraOverlayEnabled, "The camera switch should come back")
    try expect(second.cameraOverlayPosition == .bottomLeft, "The camera position should come back")
    try expect(second.cameraOverlaySize == .large, "The camera size should come back")
    try expect(second.cameraOverlayShape == .roundedBox, "The camera shape should come back")

    second.cameraOverlayEnabled = true
    second.switchCameraOverlayOffForNow()
    try expect(!second.cameraOverlayEnabled, "The overlay should be off for this take")
    try expect(preferences.settings.cameraOverlayEnabled == true, "A refused camera should not switch the overlay off for good")
    second.cameraOverlaySize = .small
    try expect(preferences.settings.cameraOverlaySize == "small", "Later choices should still be remembered")

    let unsaved = RecordingState()
    unsaved.captureMode = .selectedArea
    try expect(preferences.settings.captureMode == "cameraOnly", "A state without preferences should save nothing")
}

@MainActor
func testCapturePreferencesIgnoreUnknownValues() throws {
    let store = MemoryPreferenceStore()
    let preferences = RecordingCapturePreferences(store: store)

    store.set(
        Data(#"{"captureMode":"hologram","microphoneEnabled":false,"cameraOverlayShape":"star","later":1}"#.utf8),
        forKey: RecordingCapturePreferences.key
    )
    let state = RecordingState(preferences: preferences)
    try expect(state.captureMode == .fullScreen && state.cameraOverlayShape == .circle, "Unknown names should mean the defaults")
    try expect(!state.microphoneEnabled, "Known choices beside them should still be read")

    store.set(Data("not json".utf8), forKey: RecordingCapturePreferences.key)
    try expect(preferences.settings == RecordingCaptureSettings(), "A damaged record should mean nothing was chosen")
}

/// These names are what is on disk, so changing one loses people's choices.
@MainActor
func testCapturePreferencesStoredNames() throws {
    try expect(
        RecordingCaptureMode.allCases.map(\.storedName) == ["fullScreen", "selectedArea", "selectedWindow", "cameraOnly"],
        "Source names on disk should not follow the labels"
    )
    try expect(
        AreaAspectRatioPreset.allCases.map(\.storedName) == ["16:9", "4:3", "3:4", "9:16", "1:1", "custom"],
        "Area ratio names on disk"
    )
    try expect(
        CameraOverlayPosition.allCases.map(\.storedName) == ["topLeft", "topRight", "bottomLeft", "bottomRight"],
        "Camera position names on disk"
    )
    try expect(CameraOverlaySize.allCases.map(\.storedName) == ["small", "medium", "large"], "Camera size names on disk")
    try expect(
        CameraOverlayShape.allCases.map(\.storedName) == ["circle", "roundedSquare", "roundedBox"],
        "Camera shape names on disk"
    )
}

func testCapturePreferencesRememberDevices() throws {
    let preferences = RecordingCapturePreferences(store: MemoryPreferenceStore())
    preferences.remember { $0.cameraID = "webcam" }
    preferences.remember { $0.microphoneID = "usb-mic" }
    try expect(
        preferences.settings.cameraID == "webcam" && preferences.settings.microphoneID == "usb-mic",
        "Choosing one device should not forget the other"
    )

    func selected(chosen: String?, current: String, connected: [String], isInUse: Bool = false) -> String {
        RecordingCapturePreferences.deviceID(
            chosen: chosen, current: current, connected: connected, isInUse: isInUse, fallback: connected.first ?? ""
        )
    }

    try expect(selected(chosen: "webcam", current: "", connected: ["built-in", "webcam"]) == "webcam", "The chosen camera should be selected")
    try expect(selected(chosen: "webcam", current: "", connected: ["built-in"]) == "built-in", "Another should stand in while it is unplugged")
    try expect(selected(chosen: "webcam", current: "built-in", connected: ["built-in", "webcam"]) == "webcam", "It should come back when plugged in")
    try expect(
        selected(chosen: "webcam", current: "built-in", connected: ["built-in", "webcam"], isInUse: true) == "built-in",
        "A camera in use should not be swapped away"
    )
    try expect(selected(chosen: nil, current: "second", connected: ["first", "second"]) == "second", "With no choice the selection stays")
    try expect(selected(chosen: nil, current: "", connected: []) == "", "No cameras means none selected")
}
