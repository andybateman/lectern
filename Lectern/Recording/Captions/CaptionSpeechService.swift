//
//  CaptionSpeechService.swift
//  Lectern
//
//  The one way in to speech recognition for finished videos. It picks the
//  model, runs it, and falls back to the built-in one if the English model
//  fails. As an actor it runs one pass at a time, so two never hold the large
//  model at once.
//

import Foundation

actor CaptionSpeechService {
    static let shared = CaptionSpeechService()

    /// Less sound than this and hearing no words is no surprise.
    private static let leastSpeech = 1.0

    /// The English model's words alone, for the editor to snap to. Nil if the
    /// video has no audio track.
    func englishSpeech(audioIn url: URL, modelDirectory: URL) async throws -> CaptionSpeech? {
        guard let audio = try await CaptionAudioReader.open(url) else { return nil }
        // Closing the editor while waiting for another pass must not start one.
        try Task.checkCancellation()
        // No suspension inside, so no second pass can start alongside.
        return try CaptionParakeetEngine.recognize(audio, modelDirectory: modelDirectory)
    }

    /// Returns no speech if the video has no audio track. The note says why a
    /// model other than the one expected was used.
    ///
    /// - Parameters:
    ///   - builtInModelDirectory: The Chinese and English model in the app.
    ///   - englishModelDirectory: The English model, if it is on this Mac.
    func recognize(
        audioIn url: URL,
        script: [CaptionScriptWord],
        choice: CaptionSpeechEngineChoice = .automatic,
        builtInModelDirectory: URL,
        englishModelDirectory: URL? = CaptionParakeetModel.installedDirectory(),
        progress: RecordingExportPassProgress? = nil
    ) async throws -> (speech: CaptionSpeech?, note: String?) {
        let decision = CaptionSpeechEngineSelector.decide(
            choice: choice,
            scriptHasChinese: !CaptionEnglishDecoder.applies(to: script),
            englishModelInstalled: englishModelDirectory != nil
        )
        var note = decision.note

        if decision.engine == .parakeetV2, let englishModelDirectory {
            guard let audio = try await CaptionAudioReader.open(url) else { return (nil, note) }
            do {
                // No suspension inside, so no second pass can start alongside.
                let speech = try CaptionParakeetEngine.recognize(
                    audio,
                    modelDirectory: englishModelDirectory,
                    progress: progress
                )
                let sound = speech.voice.voicedDuration(from: 0, to: speech.voice.duration)
                if !speech.words.isEmpty || sound < Self.leastSpeech {
                    return (speech, note)
                }
                note = "Captions used the built-in speech model: the English model heard no words"
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                note = "Captions used the built-in speech model: \(error.localizedDescription)"
            }
        }

        let speech = try await CaptionSpeechRecognizer.recognize(
            audioIn: url,
            modelDirectory: builtInModelDirectory,
            englishOnly: decision.englishOnly,
            progress: progress
        )
        return (speech, note)
    }
}
