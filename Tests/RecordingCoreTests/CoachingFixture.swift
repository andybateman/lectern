import Foundation

// Made-up speech for the coaching tests: words with times, and the sound the
// voice detector would report for them. Nothing here is a real recording or a
// real script.

struct CoachingRun {
    /// Seconds on the clock of the audio.
    var time = 0.0
    var words: [CaptionSpokenWord] = []
    var sounds: [ClosedRange<Double>] = []

    private static let invented = [
        "Thanks", "for", "helping", "us", "move", "to", "the", "new", "filing", "system"
    ]

    /// Ten invented words that end in a full stop, rotated so that sentences differ.
    static func sentence(_ number: Int, words count: Int = 10) -> String {
        let list = (0..<count).map { invented[($0 + number) % invented.count] }
        return list.joined(separator: " ") + "."
    }

    /// Says the words one after another, `perWord` seconds each, as one stretch of
    /// sound, then waits `pause` seconds. The sound is padded as the detector pads
    /// and smooths it, so a gap it reports is 90 ms shorter than `pause`.
    /// - Returns: Where the words were, on the audio clock.
    @discardableResult
    mutating func say(_ text: String, perWord: Double = 0.3, then pause: Double = 0.5, startsSentence: Bool = true) -> ClosedRange<Double> {
        let start = time
        for (index, token) in text.split(separator: " ").enumerated() {
            let begin = time
            time += perWord
            words.append(CaptionSpokenWord(
                text: String(token),
                key: CaptionText.key(for: String(token)),
                isCJK: false,
                end: time,
                start: begin,
                startsSentence: startsSentence && index == 0
            ))
        }
        sounds.append((start - 0.04)...(time + 0.05))
        let spoken = start...time
        time += pause
        return spoken
    }

    var voice: CaptionVoiceActivity {
        CaptionVoiceActivity(intervals: sounds.map { max(0, $0.lowerBound)...$0.upperBound }, duration: time)
    }

    /// The whole run is judged, from the recording's first second.
    func input(
        script: [CaptionScriptWord] = [],
        audioStart: Double = 0,
        kept: [ClosedRange<Double>]? = nil,
        attempts: [CoachingEarlierAttempt] = [],
        wentBack: Int = 0,
        placeholders: [CaptionScriptPlaceholder] = [],
        fills: [CoachingFills.Fill] = []
    ) -> CoachingInput {
        CoachingInput(
            words: words,
            voice: voice,
            audioStart: audioStart,
            duration: time + audioStart,
            script: script,
            kept: kept ?? [0...(time + audioStart)],
            earlierAttempts: attempts,
            wentBackCount: wentBack,
            placeholders: placeholders,
            fills: fills
        )
    }
}

/// A run of invented sentences, each said at `perWord` seconds a word.
func coachingRun(sentences: Int, words: Int = 10, perWord: Double = 0.3, pause: Double = 0.4) -> CoachingRun {
    var run = CoachingRun()
    for number in 0..<sentences {
        run.say(CoachingRun.sentence(number, words: words), perWord: perWord, then: pause)
    }
    return run
}

func coachingNear(_ a: Double, _ b: Double, within tolerance: Double = 0.001) -> Bool {
    abs(a - b) <= tolerance
}
