//
//  CoachingProsody.swift
//  Lectern
//
//  What the pitch and loudness tracks say about a take: how much the voice
//  moved, how each sentence ended, how even the volume was, whether sentences
//  trailed off and whether the run got quieter. Pure: it takes the tracks, the
//  words and where the voice is, and reads no file.
//
//  Everything is measured inside the judged footage only, as the other
//  measures are. Results are numbers (semitones, decibels, counts). Whether a
//  number is flat, level or too quiet is the card's job, against the
//  thresholds in force when it is shown.
//

import Foundation

/// How one sentence ended.
nonisolated struct CoachingEnding: Codable, Equatable, Sendable {
    var start = 0.0
    /// The first words, to say which one it was.
    var opening = ""
    /// Said as a question, which is not judged.
    var isQuestion = false
    /// Semitones the pitch changed over the end of the sentence: below 0 it fell.
    /// Nil where the end was not clear enough to say.
    var change: Double?

    init() {}

    init(start: Double, opening: String, isQuestion: Bool, change: Double?) {
        self.start = start
        self.opening = opening
        self.isQuestion = isQuestion
        self.change = change
    }

    private enum Keys: String, CodingKey { case start, opening, isQuestion, change }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        func value<T: Decodable>(_ key: Keys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        start = value(.start, 0.0)
        opening = value(.opening, "")
        isQuestion = value(.isQuestion, false)
        change = (try? container.decodeIfPresent(Double.self, forKey: .change))
    }
}

/// How much quieter the last word of a sentence was than the rest of it.
nonisolated struct CoachingTrailing: Codable, Equatable, Sendable {
    var start = 0.0
    var opening = ""
    /// Decibels: above 0 the last word was quieter.
    var drop = 0.0

    init() {}

    init(start: Double, opening: String, drop: Double) {
        self.start = start
        self.opening = opening
        self.drop = drop
    }

    private enum Keys: String, CodingKey { case start, opening, drop }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        start = (try? container.decodeIfPresent(Double.self, forKey: .start)) ?? 0
        opening = (try? container.decodeIfPresent(String.self, forKey: .opening)) ?? ""
        drop = (try? container.decodeIfPresent(Double.self, forKey: .drop)) ?? 0
    }
}

nonisolated struct CoachingProsody: Codable, Equatable, Sendable {
    /// Seconds of the judged footage that had a pitch.
    var voicedSeconds = 0.0
    /// Seconds of the judged footage that had voice in it, which loudness is measured over.
    var soundingSeconds = 0.0
    /// The standard deviation of the pitch in semitones, leaving out the highest
    /// and lowest twentieth, which are where tracker glitches are. Nil if there was no pitch.
    var pitchSpread: Double?
    /// The semitones from the tenth to the ninetieth percentile.
    var pitchRange: Double?
    var endings: [CoachingEnding] = []
    /// The standard deviation of the loudness in decibels, over the sounding frames above the 30th percentile.
    var loudnessSpread: Double?
    var trailing: [CoachingTrailing] = []
    /// How many sentences were long enough to compare their last word.
    var trailingJudged = 0
    /// Decibels quieter the last third of the run was than the first. Nil if it was too short to say.
    var drift: Double?

    init() {}

    private enum Keys: String, CodingKey {
        case voicedSeconds, soundingSeconds, pitchSpread, pitchRange, endings, loudnessSpread, trailing, trailingJudged, drift
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        func value<T: Decodable>(_ key: Keys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        voicedSeconds = value(.voicedSeconds, 0.0)
        soundingSeconds = value(.soundingSeconds, 0.0)
        pitchSpread = (try? container.decodeIfPresent(Double.self, forKey: .pitchSpread))
        pitchRange = (try? container.decodeIfPresent(Double.self, forKey: .pitchRange))
        endings = value(.endings, [CoachingEnding]())
        loudnessSpread = (try? container.decodeIfPresent(Double.self, forKey: .loudnessSpread))
        trailing = value(.trailing, [CoachingTrailing]())
        trailingJudged = value(.trailingJudged, 0)
        drift = (try? container.decodeIfPresent(Double.self, forKey: .drift))
    }
}

nonisolated enum CoachingProsodyMeasures {
    // MARK: What counts

    /// The end of a sentence is taken over this long, and at least this long must have a pitch.
    static let endingLength = 0.4
    static let shortestEnding = 0.15
    /// Over this many semitones in a word is a tracker glitch, not a rise.
    static let largestEnding = 12.0
    /// Sentences shorter than this are not judged for how they end or trail off.
    static let shortestSentence = 3
    static let shortestTrailingSentence = 4
    /// Frames of sound needed on each side of a comparison of loudness.
    static let fewestFrames = 8
    /// The first and last third of the run are compared with at least this many frames each.
    static let fewestDriftFrames = 100

    /// A sentence of the run: its words as places among the words heard.
    struct Sentence {
        var words: Range<Int>
        var start: Double
        var opening: String
    }

    static func measure(
        tracks: ProsodyTracks,
        words: [CoachingHeardWord],
        sentences: [Sentence],
        voice: CaptionVoiceActivity,
        kept: CoachingKept
    ) -> CoachingProsody {
        var prosody = CoachingProsody()
        let frames = frames(tracks, voice: voice, kept: kept)

        // Pitch spread over the voiced frames of the judged footage.
        let pitches = frames.filter { $0.semitones != nil }.compactMap(\.semitones).sorted()
        prosody.voicedSeconds = Double(pitches.count) / ProsodyTracks.framesPerSecond
        if pitches.count >= 20 {
            prosody.pitchSpread = trimmedDeviation(pitches)
            prosody.pitchRange = percentile(pitches, 0.9) - percentile(pitches, 0.1)
        }

        // Loudness spread: the frames above the 30th percentile of those with sound in them.
        let levels = frames.filter(\.sounding).map(\.decibels).sorted()
        prosody.soundingSeconds = Double(levels.count) / ProsodyTracks.framesPerSecond
        if levels.count >= 20 {
            let floor = percentile(levels, 0.3)
            prosody.loudnessSpread = deviation(levels.filter { $0 >= floor })
        }

        for sentence in sentences where sentence.words.count >= 1 {
            let first = words[sentence.words.lowerBound]
            let last = words[sentence.words.upperBound - 1]
            if sentence.words.count >= shortestSentence {
                prosody.endings.append(CoachingEnding(
                    start: first.start,
                    opening: sentence.opening,
                    isQuestion: last.text.trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "?"))).hasSuffix("?"),
                    change: endingChange(frames: frames, lastWord: last, sentenceStart: first.start, tracks: tracks, voice: voice)
                ))
            }
            if sentence.words.count >= shortestTrailingSentence,
               let drop = trailingDrop(frames: frames, first: first, last: last) {
                prosody.trailing.append(CoachingTrailing(start: first.start, opening: sentence.opening, drop: drop))
                prosody.trailingJudged += 1
            }
        }

        if let firstWord = words.first, let lastWord = words.last {
            prosody.drift = drift(frames: frames, from: firstWord.start, to: lastWord.end, kept: kept)
        }
        return prosody
    }

    // MARK: Frames

    /// One frame of the tracks, on the clock of the recording, if it is in the judged footage.
    struct Frame {
        var time: Double
        var semitones: Double?
        var decibels: Double
        /// There is voice in it, by the voice detector.
        var sounding: Bool
    }

    static func frames(_ tracks: ProsodyTracks, voice: CaptionVoiceActivity, kept: CoachingKept) -> [Frame] {
        var frames: [Frame] = []
        frames.reserveCapacity(tracks.frameCount)
        for index in 0..<tracks.frameCount {
            let audioTime = ProsodyTracks.time(ofFrame: index)
            let time = audioTime + tracks.audioStart
            guard kept.index(containing: time) != nil else { continue }
            frames.append(Frame(
                time: time,
                semitones: tracks.semitones(at: index),
                decibels: tracks.decibels(at: index) ?? -100,
                sounding: voice.isVoiced(at: audioTime)
            ))
        }
        return frames
    }

    // MARK: Statistics

    static func percentile(_ sorted: [Double], _ share: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let position = share * Double(sorted.count - 1)
        let low = Int(position.rounded(.down))
        let high = min(sorted.count - 1, low + 1)
        return sorted[low] + (sorted[high] - sorted[low]) * (position - Double(low))
    }

    static func deviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot()
    }

    /// The deviation of the values between the 5th and the 95th percentile.
    static func trimmedDeviation(_ sorted: [Double]) -> Double {
        let low = percentile(sorted, 0.05)
        let high = percentile(sorted, 0.95)
        return deviation(sorted.filter { $0 >= low && $0 <= high })
    }

    // MARK: Endings

    /// How the pitch changed over the end of a sentence, in semitones. The end is
    /// the last 0.4 s of sound before the pause or the next sentence, not the last
    /// word's own span, which the model times too coarsely. Nil when fewer than
    /// half of its frames have a pitch, when under 0.15 s of it does, or when the
    /// change is over an octave (a glitch, not a rise).
    static func endingChange(
        frames: [Frame],
        lastWord: CoachingHeardWord,
        sentenceStart: Double,
        tracks: ProsodyTracks,
        voice: CaptionVoiceActivity
    ) -> Double? {
        let wordEnd = lastWord.end - tracks.audioStart
        // The sound the last word is in ends the sentence; the detector pads it by 40 ms.
        let sound = voice.intervals.last { $0.lowerBound < wordEnd + 0.05 && $0.upperBound > wordEnd - 0.25 }
        let end = (sound.map { min($0.upperBound - 0.04, wordEnd + 0.1) } ?? wordEnd) + tracks.audioStart
        let start = max(end - endingLength, sentenceStart)
        let inside = frames.filter { $0.time >= start && $0.time <= end }
        let pitched = inside.filter { $0.semitones != nil }
        guard !inside.isEmpty, pitched.count * 2 >= inside.count,
              let first = pitched.first, let last = pitched.last,
              last.time - first.time >= shortestEnding
        else { return nil }

        // A straight line through the pitch, read as the change over the stretch.
        let times = pitched.map(\.time)
        let values = pitched.compactMap(\.semitones)
        let meanTime = times.reduce(0, +) / Double(times.count)
        let meanValue = values.reduce(0, +) / Double(values.count)
        var along = 0.0
        var across = 0.0
        for (time, value) in zip(times, values) {
            along += (time - meanTime) * (value - meanValue)
            across += (time - meanTime) * (time - meanTime)
        }
        guard across > 0 else { return nil }
        let change = along / across * (last.time - first.time)
        return abs(change) > largestEnding ? nil : change
    }

    // MARK: Loudness

    /// Decibels the last word of a sentence was quieter than the rest of it,
    /// over the frames that have voice in them. Nil if either has too little.
    static func trailingDrop(frames: [Frame], first: CoachingHeardWord, last: CoachingHeardWord) -> Double? {
        let wordStart = max(last.start, last.end - 0.4)
        let sentence = frames.filter { $0.sounding && $0.time >= first.start && $0.time <= last.end }
        let lastWord = sentence.filter { $0.time >= wordStart }.map(\.decibels)
        let rest = sentence.filter { $0.time < wordStart }.map(\.decibels)
        guard lastWord.count >= fewestFrames, rest.count >= fewestFrames else { return nil }
        return rest.reduce(0, +) / Double(rest.count) - lastWord.reduce(0, +) / Double(lastWord.count)
    }

    /// Decibels the last third of the run was quieter than the first, by the time
    /// it took on the judged footage.
    static func drift(frames: [Frame], from start: Double, to end: Double, kept: CoachingKept) -> Double? {
        let begin = kept.keptTime(start)
        let length = kept.keptTime(end) - begin
        guard length > 3 else { return nil }
        var firstThird: [Double] = []
        var lastThird: [Double] = []
        for frame in frames where frame.sounding && frame.time >= start && frame.time <= end {
            let place = (kept.keptTime(frame.time) - begin) / length
            if place < 1.0 / 3 {
                firstThird.append(frame.decibels)
            } else if place >= 2.0 / 3 {
                lastThird.append(frame.decibels)
            }
        }
        guard firstThird.count >= fewestDriftFrames, lastThird.count >= fewestDriftFrames else { return nil }
        return firstThird.reduce(0, +) / Double(firstThird.count) - lastThird.reduce(0, +) / Double(lastThird.count)
    }
}
