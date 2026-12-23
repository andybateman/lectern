//
//  CoachingReport.swift
//  Lectern
//
//  What was measured in a take, as numbers: no thresholds and no wording. The
//  card judges these against the thresholds in force when it is shown, so
//  changing a threshold re-judges a report without measuring again.
//
//  Times are seconds of the recording. Every type reads a missing key as its
//  default, so a report kept by an older build still loads.
//

import Foundation

/// Reads a key that may be missing, or of another kind, as a fallback.
private nonisolated struct Keyed<Key: CodingKey> {
    let container: KeyedDecodingContainer<Key>

    init(_ decoder: Decoder, _: Key.Type) throws {
        container = try decoder.container(keyedBy: Key.self)
    }

    func callAsFunction<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        optional(key) ?? fallback
    }

    func optional<T: Decodable>(_ key: Key) -> T? {
        try? container.decodeIfPresent(T.self, forKey: key)
    }
}

/// One sentence as it was said.
nonisolated struct CoachingSentence: Codable, Equatable, Sendable {
    var start = 0.0
    var end = 0.0
    /// Words said, ums and uhs not counted.
    var wordCount = 0
    /// The first words, to say which one it was.
    var opening = ""
    /// Words a minute over its first word to its last. Nil if it is too short to measure.
    var wordsPerMinute: Double?
    /// Why it is a key line, if it is: `KeyLine.fill`, `.blank` or `.closing`.
    var keyLine: String?

    /// The kinds of key line, as they are kept in the report.
    nonisolated enum KeyLine {
        /// It holds a word the speaker typed in before the take.
        static let fill = "fill"
        /// It holds a gap the speaker filled in as they spoke.
        static let blank = "blank"
        /// It is the last sentence of the script.
        static let closing = "closing"
    }

    init() {}

    init(start: Double, end: Double, wordCount: Int, opening: String, wordsPerMinute: Double?, keyLine: String? = nil) {
        self.start = start
        self.end = end
        self.wordCount = wordCount
        self.opening = opening
        self.wordsPerMinute = wordsPerMinute
        self.keyLine = keyLine
    }

    private enum Keys: String, CodingKey { case start, end, wordCount, opening, wordsPerMinute, keyLine }

    init(from decoder: Decoder) throws {
        let value = try Keyed(decoder, Keys.self)
        start = value(.start, 0.0)
        end = value(.end, 0.0)
        wordCount = value(.wordCount, 0)
        opening = value(.opening, "")
        wordsPerMinute = value.optional(.wordsPerMinute)
        keyLine = value.optional(.keyLine)
    }
}

/// A silence between two sounds.
nonisolated struct CoachingPause: Codable, Equatable, Sendable {
    var start = 0.0
    /// The length, with the 90 ms that the voice detector takes off a silence put back.
    var length = 0.0
    /// The sentence ended just before it.
    var atSentenceEnd = false
    /// A cut or an earlier attempt that was left out touches it, so its length is not the speaker's.
    var touchesLeftOut = false
    /// The word before and the word after, for saying where it was.
    var before = ""
    var after = ""
    /// The place of the word before it among the words judged, from 0; -1 if not known.
    var wordIndex = -1

    init() {}

    init(
        start: Double,
        length: Double,
        atSentenceEnd: Bool,
        touchesLeftOut: Bool,
        before: String,
        after: String,
        wordIndex: Int = -1
    ) {
        self.start = start
        self.length = length
        self.atSentenceEnd = atSentenceEnd
        self.touchesLeftOut = touchesLeftOut
        self.before = before
        self.after = after
        self.wordIndex = wordIndex
    }

    private enum Keys: String, CodingKey { case start, length, atSentenceEnd, touchesLeftOut, before, after, wordIndex }

    init(from decoder: Decoder) throws {
        let value = try Keyed(decoder, Keys.self)
        start = value(.start, 0.0)
        length = value(.length, 0.0)
        atSentenceEnd = value(.atSentenceEnd, false)
        touchesLeftOut = value(.touchesLeftOut, false)
        before = value(.before, "")
        after = value(.after, "")
        wordIndex = value(.wordIndex, -1)
    }
}

/// An um or uh that was heard.
nonisolated struct CoachingFiller: Codable, Equatable, Sendable {
    var time = 0.0
    var text = ""
    /// The word before it, if there was one.
    var after = ""

    init() {}

    init(time: Double, text: String, after: String) {
        self.time = time
        self.text = text
        self.after = after
    }

    private enum Keys: String, CodingKey { case time, text, after }

    init(from decoder: Decoder) throws {
        let value = try Keyed(decoder, Keys.self)
        time = value(.time, 0.0)
        text = value(.text, "")
        after = value(.after, "")
    }
}

/// A sentence of the script, and how much of it was said.
nonisolated struct CoachingLine: Codable, Equatable, Sendable {
    /// Its place among the script's sentences, from 0.
    var index = 0
    /// The first words of it.
    var opening = ""
    var wordCount = 0
    /// The share of its words that were said, from 0 to 1.
    var share = 0.0
    /// What was said in its place, when it was said differently. Short.
    var saidInstead = ""
    /// Earlier attempts at it that were left out.
    var earlierAttempts = 0

    init() {}

    init(index: Int, opening: String, wordCount: Int, share: Double, saidInstead: String, earlierAttempts: Int) {
        self.index = index
        self.opening = opening
        self.wordCount = wordCount
        self.share = share
        self.saidInstead = saidInstead
        self.earlierAttempts = earlierAttempts
    }

    private enum Keys: String, CodingKey { case index, opening, wordCount, share, saidInstead, earlierAttempts }

    init(from decoder: Decoder) throws {
        let value = try Keyed(decoder, Keys.self)
        index = value(.index, 0)
        opening = value(.opening, "")
        wordCount = value(.wordCount, 0)
        share = value(.share, 0.0)
        saidInstead = value(.saidInstead, "")
        earlierAttempts = value(.earlierAttempts, 0)
    }
}

/// A name, or another word the speaker typed in before the take or filled in
/// as they spoke, and the pauses round it. The words themselves are not kept:
/// only what the placeholder was called.
nonisolated struct CoachingName: Codable, Equatable, Sendable {
    /// What stood between the brackets, such as NAME. Empty for a gap left blank.
    var label = ""
    /// Left blank in the script and spoken, not typed in before the take.
    var isBlank = false
    /// It was found in what was said.
    var wasHeard = false
    /// Seconds of silence before it and after it, with the detector's padding put
    /// back. Zero if no pause was heard there; nil where that cannot be told (it
    /// begins or ends the run, a left-out stretch touches it, or the sound gives
    /// no way to tell speech from the room).
    var pauseBefore: Double?
    var pauseAfter: Double?

    init() {}

    init(label: String, isBlank: Bool, wasHeard: Bool, pauseBefore: Double? = nil, pauseAfter: Double? = nil) {
        self.label = label
        self.isBlank = isBlank
        self.wasHeard = wasHeard
        self.pauseBefore = pauseBefore
        self.pauseAfter = pauseAfter
    }

    private enum Keys: String, CodingKey { case label, isBlank, wasHeard, pauseBefore, pauseAfter }

    init(from decoder: Decoder) throws {
        let value = try Keyed(decoder, Keys.self)
        label = value(.label, "")
        isBlank = value(.isBlank, false)
        wasHeard = value(.wasHeard, false)
        pauseBefore = value.optional(.pauseBefore)
        pauseAfter = value.optional(.pauseAfter)
    }
}

nonisolated struct CoachingReport: Codable, Equatable, Sendable {
    /// Raised when the meaning of a field changes.
    static let currentVersion = 1

    var version = currentVersion
    /// Words said, ums and uhs not counted.
    var wordCount = 0
    var firstWordTime = 0.0
    var lastWordTime = 0.0
    /// Seconds from the first word to the last, with what was left out taken away.
    var spokenSeconds = 0.0
    /// Seconds of the take that were judged, and seconds left out of it.
    var judgedSeconds = 0.0
    var leftOutSeconds = 0.0
    /// Fluffed lines and retakes that were left out.
    var earlierAttemptCount = 0
    /// Times the speaker went back, from the marks pressed while recording.
    var wentBackCount = 0
    /// The voice detector could tell speech from the room, so pauses mean something.
    var soundTellsPauses = false
    /// The script this was read from was there to go by.
    var hasScript = false
    /// Sentences were guessed from the words, not taken from a script.
    var sentencesAreGuessed = false
    var sentences: [CoachingSentence] = []
    var pauses: [CoachingPause] = []
    var fillers: [CoachingFiller] = []
    var lines: [CoachingLine] = []
    /// Names and other fill-ins, where the take has any to find.
    var names: [CoachingName] = []
    /// What the pitch and loudness tracks say. Nil if they were not asked for.
    var prosody: CoachingProsody?
    /// Why the tracks could not be made, if they could not.
    var prosodyProblem: String?
    /// Where the eyes pointed, counted by frame. Nil where eye contact was not measured.
    var eyeContact: CoachingEyeContact?
    /// Why eye contact was not measured, if that is known: no M2 or newer, no Locked Gaze, no camera picture.
    var eyeContactProblem: String?

    init() {}

    private enum Keys: String, CodingKey {
        case version, wordCount, firstWordTime, lastWordTime, spokenSeconds, judgedSeconds, leftOutSeconds
        case earlierAttemptCount, wentBackCount, soundTellsPauses, hasScript, sentencesAreGuessed
        case sentences, pauses, fillers, lines, names, prosody, prosodyProblem, eyeContact, eyeContactProblem
    }

    init(from decoder: Decoder) throws {
        let value = try Keyed(decoder, Keys.self)
        version = value(.version, Self.currentVersion)
        wordCount = value(.wordCount, 0)
        firstWordTime = value(.firstWordTime, 0.0)
        lastWordTime = value(.lastWordTime, 0.0)
        spokenSeconds = value(.spokenSeconds, 0.0)
        judgedSeconds = value(.judgedSeconds, 0.0)
        leftOutSeconds = value(.leftOutSeconds, 0.0)
        earlierAttemptCount = value(.earlierAttemptCount, 0)
        wentBackCount = value(.wentBackCount, 0)
        soundTellsPauses = value(.soundTellsPauses, false)
        hasScript = value(.hasScript, false)
        sentencesAreGuessed = value(.sentencesAreGuessed, false)
        sentences = value(.sentences, [CoachingSentence]())
        pauses = value(.pauses, [CoachingPause]())
        fillers = value(.fillers, [CoachingFiller]())
        lines = value(.lines, [CoachingLine]())
        names = value(.names, [CoachingName]())
        prosody = value.optional(.prosody)
        prosodyProblem = value.optional(.prosodyProblem)
        eyeContact = value.optional(.eyeContact)
        eyeContactProblem = value.optional(.eyeContactProblem)
    }

    /// Words a minute over the whole run, nil if there is too little to say.
    var wordsPerMinute: Double? {
        guard spokenSeconds > 1, wordCount > 1 else { return nil }
        return Double(wordCount) * 60 / spokenSeconds
    }
}
