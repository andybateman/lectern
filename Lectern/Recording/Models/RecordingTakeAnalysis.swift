//
//  RecordingTakeAnalysis.swift
//  Lectern
//
//  What was heard in a take, kept in <take>_analysis.json beside the raw
//  recording so that it is not listened to twice. Times are in seconds from the
//  start of the audio, which begins `audioStart` into the recording.
//
//  The editor writes it, for the waveform, the pauses and snapping to words.
//

import Foundation

nonisolated struct RecordingTakeAnalysis: Codable, Equatable, Sendable {
    /// Raised when the meaning of a field changes, so older files are redone.
    static let currentVersion = 1

    nonisolated enum Level: String, Codable, Sendable {
        /// Where the sound is, which needs no speech model.
        case voice
        /// The words as well.
        case speech
    }

    var version = currentVersion
    var level: Level
    /// The model that heard the words; nil at voice level.
    var engine: CaptionSpeechEngineID?
    /// Which files of a downloaded model; nil for the built-in one.
    var modelRevision: String?
    /// The size and date of the recording listened to.
    var sourceByteCount: Int
    var sourceModified: Date
    var words: [CaptionSpokenWord] = []
    var voice: CaptionVoiceActivity
    var audioStart: Double
    /// The waveform: see `RecordingWaveform`.
    var levels = Data()

    static func revision(of engine: CaptionSpeechEngineID) -> String? {
        engine == .parakeetV2 ? CaptionParakeetModel.revision : nil
    }

    /// The analysis in `data`, unless it was written by another version.
    static func decode(_ data: Data) -> RecordingTakeAnalysis? {
        guard let analysis = try? JSONDecoder().decode(RecordingTakeAnalysis.self, from: data),
              analysis.version == currentVersion
        else { return nil }
        return analysis
    }

    /// Whether it still stands for the recording. Words also have to have come
    /// from the model that would be used now.
    ///
    /// - Parameter engine: The model that would hear the words, or nil if only
    ///   the sound is wanted.
    func isCurrent(sourceByteCount: Int, sourceModified: Date, engine wanted: CaptionSpeechEngineID?) -> Bool {
        guard version == Self.currentVersion,
              self.sourceByteCount == sourceByteCount,
              self.sourceModified == sourceModified
        else { return false }

        guard let wanted else { return true }
        return level == .speech && engine == wanted && modelRevision == Self.revision(of: wanted)
    }

    var hasEnglishWords: Bool {
        level == .speech && engine == .parakeetV2 && modelRevision == Self.revision(of: .parakeetV2)
    }

    /// Takes on the words of a speech pass. The waveform stays.
    mutating func add(
        words: [CaptionSpokenWord],
        voice: CaptionVoiceActivity,
        audioStart: Double,
        engine: CaptionSpeechEngineID
    ) {
        level = .speech
        self.engine = engine
        modelRevision = Self.revision(of: engine)
        self.words = words
        self.voice = voice
        self.audioStart = audioStart
    }

    // MARK: The file beside the take

    static let fileSuffix = "_analysis.json"

    private static func stamp(of recordingURL: URL) -> (byteCount: Int, modified: Date)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: recordingURL.path),
              let byteCount = attributes[.size] as? Int,
              let modified = attributes[.modificationDate] as? Date
        else {
            return nil
        }
        return (byteCount, modified)
    }

    /// The saved analysis, if it was made of the recording as it now is.
    static func read(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> RecordingTakeAnalysis? {
        let fileURL = RecordingTakeSidecar.url(
            suffix: fileSuffix,
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory
        )
        guard let stamp = stamp(of: recordingURL),
              let analysis = (try? Data(contentsOf: fileURL)).flatMap(decode),
              analysis.isCurrent(sourceByteCount: stamp.byteCount, sourceModified: stamp.modified, engine: nil)
        else {
            return nil
        }
        return analysis
    }

    /// Not written once the recording has gone, so that a take being deleted or
    /// tidied away is not left with a stray file.
    func write(forRecordingAt recordingURL: URL, sessionDirectory: URL) {
        guard Self.stamp(of: recordingURL) != nil else { return }
        let fileURL = RecordingTakeSidecar.url(
            suffix: Self.fileSuffix,
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory
        )
        do {
            try JSONEncoder().encode(self).write(to: fileURL, options: .atomic)
        } catch {
            print("⚠️  Failed to save the sound analysis: \(error.localizedDescription)")
        }
    }

    /// Reads the take's sound for its waveform and where the voice is, which
    /// needs no speech model. Nil if it has no sound.
    static func listen(to recordingURL: URL) async throws -> RecordingTakeAnalysis? {
        guard let stamp = stamp(of: recordingURL),
              let audio = try await CaptionAudioReader.open(recordingURL)
        else {
            return nil
        }
        var detector = CaptionVoiceActivityDetector()
        var waveform = RecordingWaveform.Builder(sampleRate: CaptionAudioReader.sampleRate)
        let audioStart = try audio.read { samples in
            detector.append(samples)
            waveform.append(samples)
        }
        return RecordingTakeAnalysis(
            level: .voice,
            sourceByteCount: stamp.byteCount,
            sourceModified: stamp.modified,
            voice: detector.activity(),
            audioStart: audioStart,
            levels: waveform.finish()
        )
    }
}
