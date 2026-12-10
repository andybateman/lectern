//
//  CaptionSpeechEngine.swift
//  Lectern
//
//  Which speech model times the captions of a take. The built-in streaming
//  model knows Chinese and English; the Parakeet model knows English only and
//  is used where it is installed and the script has no Chinese in it.
//

import Foundation

nonisolated enum CaptionSpeechEngineID: String, Codable, Sendable {
    case paraformer = "paraformer-zh-en"
    case parakeetV2 = "parakeet-tdt-0.6b-v2-int8"
}

/// What was asked for in Settings.
nonisolated enum CaptionSpeechEngineChoice: String, Codable, Sendable, CaseIterable {
    case automatic
    case builtIn
    case english

    static let preferenceKey = "captionSpeechEngine"

    static func stored(
        _ value: String? = UserDefaults.standard.string(forKey: preferenceKey)
    ) -> CaptionSpeechEngineChoice {
        value.flatMap(Self.init(rawValue:)) ?? .automatic
    }

    var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .builtIn: return "Built-in (Chinese and English)"
        case .english: return "English (Parakeet v2)"
        }
    }
}

nonisolated struct CaptionSpeechEngineDecision: Equatable, Sendable {
    var engine: CaptionSpeechEngineID
    /// Keep the model to English words.
    var englishOnly: Bool
    /// Why the engine asked for was not used.
    var note: String?
}

nonisolated enum CaptionSpeechEngineSelector {
    static func decide(
        choice: CaptionSpeechEngineChoice,
        scriptHasChinese: Bool,
        englishModelInstalled: Bool
    ) -> CaptionSpeechEngineDecision {
        if scriptHasChinese {
            return CaptionSpeechEngineDecision(
                engine: .paraformer,
                englishOnly: false,
                note: choice == .english ? "The script has Chinese in it, so the built-in model was used" : nil
            )
        }
        if choice != .builtIn, englishModelInstalled {
            return CaptionSpeechEngineDecision(engine: .parakeetV2, englishOnly: true)
        }
        return CaptionSpeechEngineDecision(
            engine: .paraformer,
            englishOnly: true,
            note: choice == .english ? "The English model is not downloaded, so the built-in model was used" : nil
        )
    }

    /// What the export options say about the captions of a take.
    static func description(
        choice: CaptionSpeechEngineChoice,
        scriptHasChinese: Bool,
        englishModelInstalled: Bool
    ) -> (text: String, offersDownload: Bool) {
        let decision = decide(
            choice: choice,
            scriptHasChinese: scriptHasChinese,
            englishModelInstalled: englishModelInstalled
        )
        if decision.engine == .parakeetV2 {
            return ("English model: Parakeet v2", false)
        }
        if scriptHasChinese {
            return ("Built-in speech model, as the script has Chinese in it", false)
        }
        if choice == .builtIn {
            return ("Built-in speech model, as chosen in Settings", false)
        }
        return ("Built-in speech model. A better English model can be downloaded in Settings (661 MB).", true)
    }
}
