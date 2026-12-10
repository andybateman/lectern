import Combine
import Foundation

/// The interface is English only. Views still ask for their text here, so the
/// call sites stay as they were when there was also a Chinese interface.
final class InterfaceLanguageSettings: ObservableObject {
    static let shared = InterfaceLanguageSettings()

    private init() {}

    func text(_ english: String) -> String {
        english
    }

    func format(_ english: String, _ arguments: CVarArg...) -> String {
        String(format: english, arguments: arguments)
    }
}

func uiText(_ english: String) -> String {
    InterfaceLanguageSettings.shared.text(english)
}

extension SettingsTab {
    var localizedLabel: String { uiText(label) }
}

extension FontFamilyPreset {
    var localizedLabel: String { uiText(label) }
}

extension FontColorPreset {
    var localizedLabel: String { uiText(label) }
}

extension CueBrightness {
    var localizedLabel: String { uiText(label) }
}

extension AudienceFace {
    var localizedLabel: String { uiText(label) }
}

extension OverlayMode {
    var localizedLabel: String { uiText(label) }
    var localizedDescription: String { uiText(description) }
}

extension NotchDisplayMode {
    var localizedLabel: String { uiText(label) }
    var localizedDescription: String { uiText(description) }
}

extension ExternalDisplayMode {
    var localizedLabel: String { uiText(label) }
    var localizedDescription: String { uiText(description) }
}

extension MirrorAxis {
    var localizedLabel: String { uiText(label) }
    var localizedDescription: String { uiText(description) }
}

extension ListeningMode {
    var localizedLabel: String { uiText(label) }
    var localizedDescription: String { uiText(description) }
}

extension CameraOverlayPosition {
    var localizedDisplayName: String { uiText(displayName) }
}

extension CameraOverlaySize {
    var localizedDisplayName: String { uiText(displayName) }
}

extension CameraOverlayShape {
    var localizedDisplayName: String { uiText(displayName) }
}

extension AreaAspectRatioPreset {
    var localizedTitle: String { uiText(title) }
    var localizedSubtitle: String { uiText(subtitle) }
}
