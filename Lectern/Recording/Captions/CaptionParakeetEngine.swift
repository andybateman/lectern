//
//  CaptionParakeetEngine.swift
//  Lectern
//
//  Runs the English speech model over the audio of a finished video, on the
//  Mac. The model hears a piece at a time and gives each token a start and a
//  length, so the audio is cut at its pauses first.
//

import Foundation

nonisolated enum CaptionParakeetError: LocalizedError {
    case audioTooLong
    case recognizerUnavailable
    case noTimings

    var errorDescription: String? {
        switch self {
        case .audioTooLong:
            return "The recording is too long for the English speech model"
        case .recognizerUnavailable:
            return "The English speech model could not be loaded"
        case .noTimings:
            return "The English speech model gave no word timings"
        }
    }
}

nonisolated enum CaptionParakeetEngine {
    private static let sampleRate = CaptionAudioReader.sampleRate
    /// All of the audio is held in memory, so there is a limit to it.
    private static let longestAudio = 3_600.0
    private static let threadCount: Int32 = 4
    /// Quieter than this at its loudest (-20 dBFS) and the model is known to
    /// mishear, so the audio is turned up to -3 dBFS.
    private static let quietPeak: Float = 0.1
    private static let raisedPeak: Float = 0.708
    /// How close the fitted word times come to the truth.
    private static let timingUncertainty = 0.2
    /// Shares of the progress for reading the audio and loading the model.
    private static let readShare = 0.1
    private static let loadShare = 0.2

    static func recognize(
        _ audio: CaptionAudioReader,
        modelDirectory: URL,
        progress: RecordingExportPassProgress? = nil
    ) throws -> CaptionSpeech {
        guard !(audio.duration > longestAudio) else { throw CaptionParakeetError.audioTooLong }

        var detector = CaptionVoiceActivityDetector()
        var samples: [Float] = []
        let audioStart = try audio.read(
            progress: RecordingExportProgressReporter.slice(progress, from: 0, to: readShare)
        ) { piece in
            detector.append(piece)
            samples += piece
        }

        let voice = detector.activity()
        var speech = CaptionSpeech(
            words: [],
            voice: voice,
            audioStart: audioStart,
            engine: .parakeetV2,
            timingUncertainty: timingUncertainty
        )
        let chunks = CaptionSpeechChunker.chunks(voice: voice) {
            CaptionSpeechChunker.quietestTime(in: samples, range: $0)
        }
        guard !chunks.isEmpty else { return speech }

        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        if peak > 0, peak < quietPeak {
            let gain = raisedPeak / peak
            for index in samples.indices {
                samples[index] *= gain
            }
        }

        try Task.checkCancellation()
        // This is the one place the model is loaded, and the speech library
        // takes the app down on a damaged file, so every file is checked first.
        let loadStarted = Date()
        try CaptionSpeechModelStore.verify(CaptionParakeetModel.files, in: modelDirectory)
        let session = try Session(modelDirectory: modelDirectory)
        let loadTime = Date().timeIntervalSince(loadStarted)
        progress?(loadShare)

        let decodeStarted = Date()
        let total = chunks.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        var decoded = 0.0
        var pieces: [[CaptionTimedToken]] = []
        for chunk in chunks {
            try Task.checkCancellation()
            let first = max(0, Int(chunk.lowerBound * Double(sampleRate)))
            let end = min(samples.count, Int(chunk.upperBound * Double(sampleRate)))
            if end > first {
                pieces.append(try session.decode(samples[first..<end], offset: Double(first) / Double(sampleRate)))
            }
            decoded += chunk.upperBound - chunk.lowerBound
            progress?(loadShare + (1 - loadShare) * decoded / total)
        }

        speech.words = CaptionTokenWords.words(fromPieces: pieces)
        CaptionWordTiming.fit(&speech.words, voice: voice)
        print(String(
            format: "💬 English speech model: loaded in %.1f s, %d pieces decoded in %.1f s, %d words",
            loadTime, chunks.count, Date().timeIntervalSince(decodeStarted), speech.words.count
        ))
        return speech
    }

    /// The offline recogniser, driven through the C API. The model takes about
    /// 1.2 GB, so it is kept only for one pass.
    private nonisolated final class Session {
        private let recognizer: OpaquePointer

        init(modelDirectory: URL) throws {
            // The C API copies the configuration, so the strings only have to
            // outlive the call that creates the recogniser.
            var strings: [UnsafeMutablePointer<CChar>] = []
            defer { strings.forEach { free($0) } }
            func cString(_ value: String) -> UnsafePointer<CChar>? {
                guard let pointer = strdup(value) else { return nil }
                strings.append(pointer)
                return UnsafePointer(pointer)
            }
            func path(_ name: String) -> UnsafePointer<CChar>? {
                cString(modelDirectory.appendingPathComponent(name).path)
            }

            var config = SherpaOnnxOfflineRecognizerConfig()
            config.feat_config.sample_rate = Int32(CaptionParakeetEngine.sampleRate)
            config.feat_config.feature_dim = 80
            config.model_config.transducer.encoder = path("encoder.int8.onnx")
            config.model_config.transducer.decoder = path("decoder.int8.onnx")
            config.model_config.transducer.joiner = path("joiner.int8.onnx")
            config.model_config.tokens = path("tokens.txt")
            config.model_config.model_type = cString("nemo_transducer")
            config.model_config.num_threads = CaptionParakeetEngine.threadCount
            config.model_config.provider = cString("cpu")
            config.model_config.debug = 0
            config.decoding_method = cString("greedy_search")

            guard let recognizer = SherpaOnnxCreateOfflineRecognizer(&config) else {
                throw CaptionParakeetError.recognizerUnavailable
            }
            self.recognizer = recognizer
        }

        deinit {
            SherpaOnnxDestroyOfflineRecognizer(recognizer)
        }

        /// - Parameter offset: Where `samples` begin, added to every time.
        func decode(_ samples: ArraySlice<Float>, offset: Double) throws -> [CaptionTimedToken] {
            guard let stream = SherpaOnnxCreateOfflineStream(recognizer) else {
                throw CaptionParakeetError.recognizerUnavailable
            }
            defer { SherpaOnnxDestroyOfflineStream(stream) }

            samples.withUnsafeBufferPointer { buffer in
                SherpaOnnxAcceptWaveformOffline(
                    stream,
                    Int32(CaptionParakeetEngine.sampleRate),
                    buffer.baseAddress,
                    Int32(buffer.count)
                )
            }
            SherpaOnnxDecodeOfflineStream(recognizer, stream)

            guard let result = SherpaOnnxGetOfflineStreamResult(stream) else {
                throw CaptionParakeetError.recognizerUnavailable
            }
            defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }

            let count = Int(result.pointee.count)
            guard count > 0 else { return [] }
            guard let texts = result.pointee.tokens_arr,
                  let starts = result.pointee.timestamps,
                  let durations = result.pointee.durations,
                  let logProbabilities = result.pointee.ys_log_probs
            else { throw CaptionParakeetError.noTimings }

            return (0..<count).compactMap { index in
                guard let text = texts[index] else { return nil }
                return CaptionTimedToken(
                    text: String(cString: text),
                    start: offset + Double(starts[index]),
                    duration: Double(durations[index]),
                    logProbability: Double(logProbabilities[index])
                )
            }
        }
    }
}
