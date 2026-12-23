//
//  main.swift
//  ProsodyProbe
//
//  A developer tool: runs the pitch tracker, the loudness track and the voice
//  measures of the Coaching card on one audio or movie file, from the command
//  line, without launching Lectern. Run it through scripts/prosody-probe.sh.
//
//      prosody-probe <file> [--words words.json] [--json out.json]
//                           [--tracks out.csv] [--band semitones]
//
//  --words   Word times as Whisper writes them (segments, each with words that
//            have start, end and word). Sentences end at a word that ends in a
//            full stop, question mark or exclamation mark. Without it, a
//            sentence is a stretch of sound with a pause of 0.6 s or more after
//            it, and its words are made up evenly, so only the endings and the
//            take figures mean anything.
//  --json    Writes everything it measured, for another tool to read.
//  --tracks  Writes one row for each 10 ms: time, hertz (0 if none), decibels
//            and whether the voice detector hears sound.
//  --band    How many semitones an ending may move and still be called level
//            (the card's setting, 1.0 unless given).
//
//  It prints nothing about who is speaking or what is said beyond the first
//  words of each sentence, which it takes from the words file it is given.
//

import Foundation

struct ProbeOptions {
    var file = ""
    var words: String?
    var json: String?
    var tracks: String?
    var band = CoachingThresholds().endingLevelBand
}

struct ProbeWord {
    var start: Double
    var end: Double
    var text: String
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("prosody-probe: \(message)\n".utf8))
    exit(2)
}

func parse(_ arguments: [String]) -> ProbeOptions {
    var options = ProbeOptions()
    var rest = arguments.dropFirst()
    while let argument = rest.popFirst() {
        switch argument {
        case "--words", "--json", "--tracks", "--band":
            guard let value = rest.popFirst() else { fail("\(argument) needs a value") }
            switch argument {
            case "--words": options.words = value
            case "--json": options.json = value
            case "--tracks": options.tracks = value
            default:
                guard let band = Double(value), band > 0 else { fail("--band needs a number above 0") }
                options.band = band
            }
        default:
            guard options.file.isEmpty else { fail("one file only") }
            options.file = argument
        }
    }
    guard !options.file.isEmpty else {
        fail("usage: prosody-probe <file> [--words words.json] [--json out.json] [--tracks out.csv] [--band semitones]")
    }
    return options
}

/// Whisper's word list: start, end and word, in order.
func readWords(_ path: String) -> [ProbeWord] {
    guard let data = FileManager.default.contents(atPath: path),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let segments = root["segments"] as? [[String: Any]]
    else { fail("cannot read words from \(path)") }
    var words: [ProbeWord] = []
    for segment in segments {
        for word in segment["words"] as? [[String: Any]] ?? [] {
            guard let start = word["start"] as? Double, let end = word["end"] as? Double, let text = word["word"] as? String
            else { continue }
            words.append(ProbeWord(start: start, end: end, text: text.trimmingCharacters(in: .whitespaces)))
        }
    }
    return words
}

/// Words made up for a file with no words list: each stretch of sound with a
/// pause of 0.6 s or more after it is one sentence of four evenly spaced words.
func inventedWords(_ voice: CaptionVoiceActivity) -> [ProbeWord] {
    var groups: [ClosedRange<Double>] = []
    for interval in voice.intervals {
        if let last = groups.last, interval.lowerBound - last.upperBound < CoachingMeasures.guessedSentenceGap {
            groups[groups.count - 1] = last.lowerBound...interval.upperBound
        } else {
            groups.append(interval)
        }
    }
    var words: [ProbeWord] = []
    for group in groups {
        let step = (group.upperBound - group.lowerBound) / 4
        for index in 0..<4 {
            let start = group.lowerBound + Double(index) * step
            words.append(ProbeWord(start: start, end: start + step, text: index == 3 ? "w." : "w"))
        }
    }
    return words
}

extension Optional where Wrapped == Double {
    /// A number, or JSON null.
    var jsonValue: Any { map { $0 as Any } ?? NSNull() }
}

func number(_ value: Double?, _ digits: Int = 1) -> String {
    value.map { String(format: "%.\(digits)f", $0) } ?? "-"
}

func ending(_ change: Double?, question: Bool, band: Double) -> String {
    if question { return "question" }
    guard let change else { return "unclear" }
    return change < -band ? "fall" : change > band ? "rise" : "level"
}

func run(_ options: ProbeOptions) async throws {
    let url = URL(fileURLWithPath: options.file)
    guard FileManager.default.fileExists(atPath: options.file) else { fail("no such file") }
    guard let audio = try await CaptionAudioReader.open(url) else { fail("no sound in the file") }

    // One pass over the sound, as the app does it: the tracks and the voice detector together.
    var builder = ProsodyBuilder()
    var detector = CaptionVoiceActivityDetector()
    let audioStart = try audio.read { samples in
        builder.append(samples)
        detector.append(samples)
    }
    let voice = detector.activity()
    let tracks = builder.finish(sourceByteCount: 0, sourceModified: Date(timeIntervalSince1970: 0), audioStart: audioStart)

    let given = options.words.map(readWords)
    let spoken = given ?? inventedWords(voice)
    guard !spoken.isEmpty else { fail("no words to find sentences from, and no sound either") }
    let words = spoken.map {
        CoachingHeardWord(text: $0.text, key: $0.text.lowercased(), start: $0.start + audioStart, end: $0.end + audioStart, startsSentence: false)
    }
    var runs: [Range<Int>] = []
    var first = 0
    for index in words.indices where words[index].text.last.map({ ".!?".contains($0) }) ?? false {
        runs.append(first..<(index + 1))
        first = index + 1
    }
    if first < words.count { runs.append(first..<words.count) }

    let kept = CoachingKept([0...(voice.duration + audioStart)])
    let sentences = runs.map { run in
        CoachingProsodyMeasures.Sentence(words: run, start: words[run.lowerBound].start, opening: CoachingMeasures.opening(of: words[run]))
    }
    let prosody = CoachingProsodyMeasures.measure(tracks: tracks, words: words, sentences: sentences, voice: voice, kept: kept)
    let limits = CoachingThresholds()

    print("File length \(number(voice.duration)) s, \(given == nil ? "sentences from pauses" : "\(words.count) words, \(runs.count) sentences")")
    print("Median pitch \(number(tracks.medianHertz, 0)) Hz, voiced \(number(prosody.voicedSeconds)) s, sounding \(number(prosody.soundingSeconds)) s")
    print("Pitch spread \(number(prosody.pitchSpread)) st (trimmed SD), range \(number(prosody.pitchRange)) st (10th to 90th)")
    print("Level spread \(number(prosody.loudnessSpread)) dB")
    let trailing = prosody.trailing.filter { $0.drop >= limits.trailOffDrop }.count
    print("Trailing off \(trailing) of \(prosody.trailingJudged) sentences judged (drop of \(number(limits.trailOffDrop, 0)) dB or more)")
    print("Drift \(number(prosody.drift)) dB (first third minus last third)")
    print("\nSentence ends (level within \(number(options.band)) st):")
    print("  time   end         change   drop  opening")
    for item in prosody.endings {
        let drop = prosody.trailing.first { $0.start == item.start }?.drop
        let label = ending(item.change, question: item.isQuestion, band: options.band)
        print("  \(String(format: "%6.1f", item.start - audioStart))  \(label.padding(toLength: 8, withPad: " ", startingAt: 0))  "
            + "\(number(item.change).padding(toLength: 7, withPad: " ", startingAt: 0))  \(number(drop).padding(toLength: 5, withPad: " ", startingAt: 0))  \(item.opening)")
    }

    if let path = options.json {
        let report: [String: Any] = [
            "durationSeconds": voice.duration,
            "audioStart": audioStart,
            "medianHertz": tracks.medianHertz,
            "voicedSeconds": prosody.voicedSeconds,
            "soundingSeconds": prosody.soundingSeconds,
            "pitchSpread": prosody.pitchSpread.jsonValue,
            "pitchRange": prosody.pitchRange.jsonValue,
            "loudnessSpread": prosody.loudnessSpread.jsonValue,
            "trailingJudged": prosody.trailingJudged,
            "trailingOff": trailing,
            "drift": prosody.drift.jsonValue,
            "endingBand": options.band,
            "voiceIntervals": voice.intervals.map { [$0.lowerBound, $0.upperBound] },
            "endings": prosody.endings.map { item in
                [
                    "start": item.start - audioStart,
                    "opening": item.opening,
                    "isQuestion": item.isQuestion,
                    "change": item.change.jsonValue,
                    "class": ending(item.change, question: item.isQuestion, band: options.band),
                    "drop": (prosody.trailing.first { $0.start == item.start }?.drop).jsonValue
                ] as [String: Any]
            }
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: path))
    }

    if let path = options.tracks {
        var rows = "time,hertz,decibels,sounding\n"
        for frame in 0..<tracks.frameCount {
            let time = ProsodyTracks.time(ofFrame: frame)
            let hertz = tracks.semitones(at: frame).map { tracks.medianHertz * pow(2, $0 / 12) } ?? 0
            rows += String(format: "%.3f,%.2f,%.1f,%d\n", time, hertz, tracks.decibels(at: frame) ?? -100, voice.isVoiced(at: time) ? 1 : 0)
        }
        try rows.write(toFile: path, atomically: true, encoding: .utf8)
    }
}

let options = parse(CommandLine.arguments)
do {
    try await run(options)
} catch {
    fail("\(error.localizedDescription)")
}
