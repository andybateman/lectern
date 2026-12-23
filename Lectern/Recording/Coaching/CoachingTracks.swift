//
//  CoachingTracks.swift
//  Lectern
//
//  The pitch and the loudness of a take, a value every 10 ms, kept in
//  <take>_prosody.json beside the recording. It is made the first time the
//  Coaching section is opened and reused after that: a take that never has
//  the section opened has no such file. It is a file of its own, not a part of
//  <take>_analysis.json, which refuses another version and would have every
//  older file listened to again.
//
//  Pitch is kept as tenths of a semitone from the speaker's own median (which
//  is kept in hertz), with a value for "no pitch here". Loudness is tenths of a
//  decibel, smoothed over 30 ms as the voice detector does. Both are read from
//  the raw recording, before Even volume and Reduce noise, which belong to the
//  export and would hide what the card is for. Absolute loudness is never
//  judged: it is the microphone gain.
//

import Foundation

nonisolated struct ProsodyTracks: Codable, Equatable, Sendable {
    /// Raised when the meaning of a field changes, so older files are made again.
    static let currentVersion = 1
    static let fileSuffix = "_prosody.json"
    static let framesPerSecond = 100.0
    /// Kept in place of a pitch where the frame has none.
    static let unvoiced = Int16.min

    var version = currentVersion
    /// The size and date of the recording listened to.
    var sourceByteCount: Int
    var sourceModified: Date
    /// Where the audio begins in the recording, as for `RecordingTakeAnalysis`.
    var audioStart: Double
    /// The speaker's own middle pitch in hertz, 0 where there was too little voice to tell.
    var medianHertz: Double
    /// Tenths of a semitone from `medianHertz`, or `unvoiced`, for each 10 ms of the audio.
    var pitch: [Int16]
    /// Tenths of a decibel, for each 10 ms of the audio.
    var level: [Int16]

    var frameCount: Int { level.count }

    /// The time on the audio's clock of the middle of a frame.
    static func time(ofFrame frame: Int) -> Double {
        (Double(frame) + 0.5) / framesPerSecond
    }

    /// Semitones from the median at a frame, nil if it has no pitch.
    func semitones(at frame: Int) -> Double? {
        guard pitch.indices.contains(frame), pitch[frame] != Self.unvoiced else { return nil }
        return Double(pitch[frame]) / 10
    }

    /// Decibels at a frame.
    func decibels(at frame: Int) -> Double? {
        level.indices.contains(frame) ? Double(level[frame]) / 10 : nil
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey {
        case version, sourceByteCount, sourceModified, audioStart, medianHertz, pitch, level
    }

    init(sourceByteCount: Int, sourceModified: Date, audioStart: Double, medianHertz: Double, pitch: [Int16], level: [Int16]) {
        self.sourceByteCount = sourceByteCount
        self.sourceModified = sourceModified
        self.audioStart = audioStart
        self.medianHertz = medianHertz
        self.pitch = pitch
        self.level = level
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        sourceByteCount = try container.decode(Int.self, forKey: .sourceByteCount)
        sourceModified = try container.decode(Date.self, forKey: .sourceModified)
        audioStart = try container.decode(Double.self, forKey: .audioStart)
        medianHertz = try container.decode(Double.self, forKey: .medianHertz)
        pitch = try Self.values(container.decode(Data.self, forKey: .pitch))
        level = try Self.values(container.decode(Data.self, forKey: .level))
    }

    /// The arrays go into the file as bytes (base64 in the JSON), two for each frame.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(sourceByteCount, forKey: .sourceByteCount)
        try container.encode(sourceModified, forKey: .sourceModified)
        try container.encode(audioStart, forKey: .audioStart)
        try container.encode(medianHertz, forKey: .medianHertz)
        try container.encode(Self.bytes(pitch), forKey: .pitch)
        try container.encode(Self.bytes(level), forKey: .level)
    }

    private static func bytes(_ values: [Int16]) -> Data {
        var data = Data(capacity: values.count * 2)
        for value in values {
            let little = value.littleEndian
            withUnsafeBytes(of: little) { data.append(contentsOf: $0) }
        }
        return data
    }

    private static func values(_ data: Data) -> [Int16] {
        let bytes = [UInt8](data)
        return stride(from: 0, to: bytes.count - 1, by: 2).map { index in
            Int16(littleEndian: Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8))
        }
    }

    // MARK: The file beside the take

    private static func stamp(of recordingURL: URL) -> (byteCount: Int, modified: Date)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: recordingURL.path),
              let byteCount = attributes[.size] as? Int,
              let modified = attributes[.modificationDate] as? Date
        else { return nil }
        return (byteCount, modified)
    }

    /// The tracks kept for the recording as it now is. Nil if there are none, or
    /// the recording has changed or the file is from another version.
    static func read(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> ProsodyTracks? {
        let url = RecordingTakeSidecar.url(suffix: fileSuffix, forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
        guard let stamp = stamp(of: recordingURL),
              let tracks = (try? Data(contentsOf: url)).flatMap({ try? JSONDecoder().decode(ProsodyTracks.self, from: $0) }),
              tracks.version == currentVersion,
              tracks.sourceByteCount == stamp.byteCount,
              tracks.sourceModified == stamp.modified
        else { return nil }
        return tracks
    }

    /// Not written once the recording has gone, so that a take that is being
    /// deleted is not left with a stray file.
    func write(forRecordingAt recordingURL: URL, sessionDirectory: URL) {
        guard Self.stamp(of: recordingURL) != nil else { return }
        let url = RecordingTakeSidecar.url(suffix: Self.fileSuffix, forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
        do {
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
        } catch {
            print("⚠️  Failed to save the pitch and loudness of the take: \(error.localizedDescription)")
        }
    }

    /// Listens to the recording and makes its tracks. Nil if it has no sound.
    /// Cancelling the task stops it between pieces of sound.
    static func listen(to recordingURL: URL) async throws -> ProsodyTracks? {
        guard let stamp = stamp(of: recordingURL),
              let audio = try await CaptionAudioReader.open(recordingURL)
        else { return nil }
        var builder = ProsodyBuilder()
        let audioStart = try audio.read { builder.append($0) }
        return builder.finish(sourceByteCount: stamp.byteCount, sourceModified: stamp.modified, audioStart: audioStart)
    }
}

/// Takes 16 kHz mono sound in pieces of any size and makes the tracks.
nonisolated struct ProsodyBuilder: Sendable {
    /// Samples not yet used, from `bufferStart`.
    private var buffer: [Float] = []
    private var bufferStart = 0
    private var nextFrame = 0
    private var candidates: [[PitchCandidate]] = []
    /// Mean square of each 10 ms.
    private var energies: [Float] = []
    private var partialEnergy: Float = 0
    private var partialCount = 0

    mutating func append(_ samples: [Float]) {
        for sample in samples {
            partialEnergy += sample * sample
            partialCount += 1
            if partialCount == PitchTracker.hop {
                energies.append(partialEnergy / Float(PitchTracker.hop))
                partialEnergy = 0
                partialCount = 0
            }
        }
        buffer += samples

        // Each frame's window is centred on the middle of its 10 ms.
        let before = (PitchTracker.window - PitchTracker.hop) / 2
        while true {
            let start = nextFrame * PitchTracker.hop - before
            let end = start + PitchTracker.frameSampleCount
            guard end <= bufferStart + buffer.count else { break }
            if start < 0 {
                candidates.append([])
            } else {
                let found = buffer.withUnsafeBufferPointer { samples in
                    samples.baseAddress.map { PitchTracker.candidates(in: $0 + (start - bufferStart)) } ?? []
                }
                candidates.append(found)
            }
            nextFrame += 1
        }
        let needed = max(0, nextFrame * PitchTracker.hop - before)
        if needed > bufferStart {
            buffer.removeFirst(needed - bufferStart)
            bufferStart = needed
        }
    }

    func finish(sourceByteCount: Int, sourceModified: Date, audioStart: Double) -> ProsodyTracks {
        let frames = energies.count
        // Loudness over 30 ms in decibels, as the voice detector has it.
        var decibels = [Double](repeating: -100, count: frames)
        for index in 0..<frames {
            let lower = max(0, index - 1)
            let upper = min(frames - 1, index + 1)
            var sum: Float = 0
            for neighbour in lower...upper { sum += energies[neighbour] }
            decibels[index] = 10 * Double(log10(max(sum / Float(upper - lower + 1), 1e-10)))
        }
        // Frames at the end whose window ran out of sound have no pitch.
        var padded = candidates
        while padded.count < frames { padded.append([]) }
        let track = ProsodyPitch.track(candidates: Array(padded.prefix(frames)), decibels: decibels)
        return ProsodyTracks(
            sourceByteCount: sourceByteCount,
            sourceModified: sourceModified,
            audioStart: audioStart,
            medianHertz: track.medianHertz,
            pitch: track.semitones.map { $0.map { Int16(max(-1200, min(1200, ($0 * 10).rounded()))) } ?? ProsodyTracks.unvoiced },
            level: decibels.map { Int16(max(-1000, min(0, ($0 * 10).rounded()))) }
        )
    }
}

/// From what each frame found to a clean pitch track.
nonisolated enum ProsodyPitch {
    /// A voice is looked for between these.
    static let widestRange = 70.0...450.0
    /// Then within these multiples of the speaker's own median.
    static let ownRange = 0.6...1.7
    /// A frame this much quieter than the loud ones is not voice.
    static let quietBelowLoud = 30.0
    /// Fewest frames of pitch to take a median of.
    static let fewestFrames = 30
    /// A jump of more than this many semitones between neighbours has to hold.
    static let jump = 7.0
    /// It holds if it lasts this many frames, and so does any stretch kept.
    static let shortestRun = 5

    /// - Returns: The median pitch in hertz (0 if there is too little to tell) and semitones from it for each frame.
    static func track(candidates: [[PitchCandidate]], decibels: [Double]) -> (medianHertz: Double, semitones: [Double?]) {
        // First pass over the whole range of a voice.
        let widest = PitchTracker.lagRange(hertz: widestRange)
        let first = candidates.map { PitchTracker.choose(from: $0, within: widest) }

        // Frames far quieter than the loud ones are the room.
        let sounding = zip(first, decibels).filter { $0.0 != nil }.map(\.1).sorted()
        guard sounding.count >= fewestFrames else { return (0, [Double?](repeating: nil, count: candidates.count)) }
        let loud = sounding[Int(Double(sounding.count - 1) * 0.9)]
        let loudEnough = decibels.map { $0 >= loud - quietBelowLoud }

        let hertz = first.indices.compactMap { index in first[index].flatMap { loudEnough[index] ? PitchTracker.hertz(forLag: $0) : nil } }
        guard hertz.count >= fewestFrames else { return (0, [Double?](repeating: nil, count: candidates.count)) }
        let middle = hertz.sorted()[hertz.count / 2]

        // Second pass within what this voice does, which drops most octave errors.
        let low = max(widestRange.lowerBound, middle * ownRange.lowerBound)
        let high = min(widestRange.upperBound, middle * ownRange.upperBound)
        let narrow = PitchTracker.lagRange(hertz: low...high)
        var values: [Double?] = candidates.indices.map { index in
            guard loudEnough[index], let lag = PitchTracker.choose(from: candidates[index], within: narrow) else { return nil }
            return 12 * log2(PitchTracker.hertz(forLag: lag) / middle)
        }
        values = clean(values)
        return (middle, values)
    }

    /// A median over 5 frames, then the jumps that do not hold and the stretches
    /// too short to be a voice taken out.
    static func clean(_ values: [Double?]) -> [Double?] {
        var smoothed = values
        for index in values.indices where values[index] != nil {
            let near = ((index - 2)...(index + 2)).compactMap { values.indices.contains($0) ? values[$0] : nil }.sorted()
            if near.count >= 3 { smoothed[index] = near[near.count / 2] }
        }

        // Cut each stretch of pitch where it jumps, and keep the parts that last.
        var result = smoothed
        var start = 0
        while start < smoothed.count {
            guard smoothed[start] != nil else { start += 1; continue }
            var end = start + 1
            while end < smoothed.count, let now = smoothed[end], let before = smoothed[end - 1], abs(now - before) <= jump {
                end += 1
            }
            if end - start < shortestRun {
                for index in start..<end { result[index] = nil }
            }
            start = end
        }
        return result
    }
}
