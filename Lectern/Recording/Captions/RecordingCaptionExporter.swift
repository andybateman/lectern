//
//  RecordingCaptionExporter.swift
//  Lectern
//
//  The captions step of an export: a separate pass over a finished video that
//  burns captions in and saves a matching .srt, a plain transcript (.txt) and,
//  if asked for, WebVTT (.vtt) beside it. Nothing leaves the Mac; timing comes
//  from a speech model run over the video's own audio.
//

import Foundation

nonisolated enum RecordingCaptionOutcome: Equatable, Sendable {
    case captioned(cueCount: Int, subtitleURL: URL, usedScript: Bool)
    case skipped(String)
    case failed(String)
}

nonisolated enum RecordingCaptionExporter {
    /// Adds captions to the video at `videoURL` in place. If anything goes
    /// wrong the video is left exactly as it was.
    ///
    /// - Parameter scriptURL: The teleprompter script the take was read from,
    ///   if there was one. Captions then use its wording wherever the speaker
    ///   followed it.
    /// - Returns: What happened, and why a speech model other than the one
    ///   expected was used, if one was.
    @discardableResult
    static func addCaptions(
        toVideoAt videoURL: URL,
        scriptURL: URL?,
        modelDirectory: URL,
        exportSettings: RecordingExportSettings,
        englishModelDirectory: URL? = CaptionParakeetModel.installedDirectory(),
        progress: RecordingExportProgressReporter? = nil
    ) async -> (outcome: RecordingCaptionOutcome, note: String?) {
        var note: String?
        do {
            let parsed = scriptURL
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
                .map(CaptionText.script(from:)) ?? CaptionScript()
            let script = parsed.words
            // Unless the script has Chinese in it, assume the take is in English.
            let recognition = try await CaptionSpeechService.shared.recognize(
                audioIn: videoURL,
                script: script,
                choice: exportSettings.captionEngine,
                builtInModelDirectory: modelDirectory,
                englishModelDirectory: englishModelDirectory,
                progress: progress?.handler(for: .captionTiming)
            )
            note = recognition.note
            if let note {
                print("ℹ️  \(note)")
            }
            guard let speech = recognition.speech else {
                return (.skipped("the video has no audio"), note)
            }
            guard !speech.words.isEmpty else {
                return (.skipped("no speech was recognised"), note)
            }

            var words = CaptionAligner.captionWords(
                spoken: speech.words,
                script: script,
                voice: speech.voice,
                options: CaptionAligner.Options(engine: speech.engine),
                placeholders: parsed.placeholders
            )
            for index in words.indices {
                words[index].start += speech.audioStart
                words[index].end += speech.audioStart
            }

            let geometry = try await CaptionBurnInRenderer.videoGeometry(of: videoURL)
            let cues = CaptionBurnInRenderer.cues(
                for: words,
                videoSize: geometry.size,
                duration: geometry.duration.isFinite ? geometry.duration : nil,
                size: exportSettings.captionSize
            )
            guard !cues.isEmpty else {
                return (.skipped("no captions could be made"), note)
            }

            // Render beside nothing the app watches, then swap the finished
            // file in, so a failed pass never leaves a half-written export.
            let fileManager = FileManager.default
            let workDirectory = try fileManager.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: videoURL,
                create: true
            )
            defer { try? fileManager.removeItem(at: workDirectory) }

            let captionedURL = workDirectory.appendingPathComponent(videoURL.lastPathComponent)
            try await CaptionBurnInRenderer.burn(
                cues,
                into: videoURL,
                outputURL: captionedURL,
                exportSettings: exportSettings,
                progress: progress?.handler(for: .captionBurnIn)
            )

            // The subtitle file goes first: if it cannot be saved the video
            // has not been touched, and if the swap fails it is taken back.
            let subtitleURL = CaptionSRT.url(forVideoAt: videoURL)
            try CaptionSRT.string(from: cues).write(to: subtitleURL, atomically: true, encoding: .utf8)
            let extraURLs = writeTextFiles(
                words: words,
                cues: cues,
                forVideoAt: videoURL,
                webVTT: exportSettings.webVTTEnabled
            )
            do {
                _ = try fileManager.replaceItemAt(videoURL, withItemAt: captionedURL)
            } catch {
                for url in [subtitleURL] + extraURLs {
                    try? fileManager.removeItem(at: url)
                }
                throw error
            }

            let usedScript = words.contains { $0.isFromScript }
            return (.captioned(cueCount: cues.count, subtitleURL: subtitleURL, usedScript: usedScript), note)
        } catch {
            return (.failed(error.localizedDescription), note)
        }
    }

    /// The transcript and WebVTT that go with the .srt. Neither one failing
    /// is a reason to lose the captions.
    /// - Returns: The files written.
    static func writeTextFiles(
        words: [CaptionWord],
        cues: [CaptionCue],
        forVideoAt videoURL: URL,
        webVTT: Bool
    ) -> [URL] {
        var files = [(CaptionTranscript.url(forVideoAt: videoURL), CaptionTranscript.text(from: words))]
        if webVTT {
            files.append((CaptionVTT.url(forVideoAt: videoURL), CaptionVTT.string(from: cues)))
        }
        return files.compactMap { url, text in
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                return url
            } catch {
                print("⚠️  Failed to save \(url.lastPathComponent): \(error.localizedDescription)")
                return nil
            }
        }
    }
}
