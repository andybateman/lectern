//
//  RecordingCapturePreferences.swift
//  Lectern
//
//  The capture choices last made, which the next session starts from.
//

import Foundation

/// Choices are kept as fixed names, never as labels, so that rewording the
/// interface cannot lose them. A choice that was never made is nil.
nonisolated struct RecordingCaptureSettings: Codable, Equatable {
    var captureMode: String?
    var microphoneEnabled: Bool?
    var systemAudioEnabled: Bool?
    var areaAspectRatio: String?
    var cameraOverlayEnabled: Bool?
    var cameraOverlayPosition: String?
    var cameraOverlaySize: String?
    var cameraOverlayShape: String?
    var microphoneID: String?
    var cameraID: String?
}

nonisolated struct RecordingCapturePreferences {
    static let key = "recordingCaptureSettings"

    var store: RecordingExportPreferenceStore = UserDefaults.standard

    var settings: RecordingCaptureSettings {
        guard let data = store.data(forKey: Self.key),
              let settings = try? JSONDecoder().decode(RecordingCaptureSettings.self, from: data)
        else {
            return RecordingCaptureSettings()
        }
        return settings
    }

    func remember(_ change: (inout RecordingCaptureSettings) -> Void) {
        var settings = settings
        change(&settings)
        guard let data = try? JSONEncoder().encode(settings) else { return }
        store.set(data, forKey: Self.key)
    }

    /// Which of the connected devices to select. The chosen one wins whenever it
    /// is connected, except while another is in use. A chosen device that is
    /// unplugged stays chosen, so that it comes back when it does.
    static func deviceID(
        chosen: String?,
        current: String,
        connected: [String],
        isInUse: Bool,
        fallback: String
    ) -> String {
        if isInUse, connected.contains(current) { return current }
        if let chosen, connected.contains(chosen) { return chosen }
        return connected.contains(current) ? current : fallback
    }
}

extension RecordingCaptureMode {
    var storedName: String {
        switch self {
        case .fullScreen: return "fullScreen"
        case .selectedArea: return "selectedArea"
        case .selectedWindow: return "selectedWindow"
        case .cameraOnly: return "cameraOnly"
        }
    }
}

extension AreaAspectRatioPreset {
    var storedName: String {
        switch self {
        case .sixteenByNine: return "16:9"
        case .fourByThree: return "4:3"
        case .threeByFour: return "3:4"
        case .nineBySixteen: return "9:16"
        case .square: return "1:1"
        case .custom: return "custom"
        }
    }
}

extension CameraOverlayPosition {
    var storedName: String {
        switch self {
        case .topLeft: return "topLeft"
        case .topRight: return "topRight"
        case .bottomLeft: return "bottomLeft"
        case .bottomRight: return "bottomRight"
        }
    }
}

extension CameraOverlaySize {
    var storedName: String {
        switch self {
        case .small: return "small"
        case .medium: return "medium"
        case .large: return "large"
        }
    }
}

extension CameraOverlayShape {
    var storedName: String {
        switch self {
        case .circle: return "circle"
        case .roundedSquare: return "roundedSquare"
        case .roundedBox: return "roundedBox"
        }
    }
}
