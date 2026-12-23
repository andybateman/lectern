//
//  CoachingAnalyser.swift
//  Lectern
//
//  Measures a take for the coaching card. It is a pure function of what the
//  editor already has (the words that were heard, where the voice is, the
//  script, which stretches to judge), so it reads no file, starts no model and
//  can be tested with made-up timings.
//
//  What is judged is the raw delivery: the footage with the earlier attempts
//  at a line and the pieces cut by hand left out, and none of what Tidy Up
//  trims. Trimming the pauses would otherwise hide how the speaker paused.
//

import Foundation

nonisolated struct CoachingInput: Sendable {
    /// What the speech model heard, on the clock of the audio.
    var words: [CaptionSpokenWord]
    var voice: CaptionVoiceActivity
    /// Where the audio begins in the recording.
    var audioStart: Double
    /// The length of the recording.
    var duration: Double
    /// The script the take was read from: empty if there is none.
    var script: [CaptionScriptWord] = []
    /// The stretches of the recording that are judged, in its seconds.
    var kept: [ClosedRange<Double>]
    /// What was said and then said again, which is left out of the judged footage.
    var earlierAttempts: [CoachingEarlierAttempt] = []
    /// How many times the speaker marked going back, while recording.
    var wentBackCount = 0
    /// Gaps the script left blank, to be filled in as the speaker spoke.
    var placeholders: [CaptionScriptPlaceholder] = []
    /// Words typed in for placeholders before the take, from the take's fills file.
    var fills: [CoachingFills.Fill] = []
    /// The pitch and loudness of the take, once they have been measured.
    var tracks: ProsodyTracks?
    /// Why there are none, if they could not be made.
    var tracksProblem: String?
    /// Where the eyes pointed, five frames a second, once it has been read.
    var gaze: [GazeSample]?
    /// Why eye contact was not read, if it could not be: it is left off the card and this is said.
    var gazeProblem: String?
    /// What measured `gaze`: the eyes, or only the head.
    var gazeMethod = GazeMethod.lockedGaze
}

nonisolated enum CoachingAnalyser {
    static func report(for input: CoachingInput) -> CoachingReport {
        let kept = CoachingKept(input.kept)
        var report = CoachingReport()
        report.judgedSeconds = kept.length
        report.leftOutSeconds = max(0, input.duration - kept.length)
        report.earlierAttemptCount = input.earlierAttempts.count
        report.wentBackCount = input.wentBackCount
        report.hasScript = !input.script.isEmpty
        report.soundTellsPauses = CoachingMeasures.soundTellsPauses(input.voice)

        let scriptKeys = Set(input.script.map(\.key))
        let withoutFillers = CoachingMeasures.fillers(
            in: input.words,
            audioStart: input.audioStart,
            kept: kept,
            scriptKeys: scriptKeys
        )
        report.fillers = withoutFillers.fillers

        let said = CoachingMeasures.heardWords(withoutFillers.words, audioStart: input.audioStart, kept: kept)
        let words = said.heard
        guard let first = words.first, let last = words.last else { return report }

        report.wordCount = words.count
        report.firstWordTime = first.start
        report.lastWordTime = last.end
        report.spokenSeconds = max(0, kept.keptTime(last.end) - kept.keptTime(first.start))

        var runs = CoachingMeasures.guessedSentences(words)
        var runSentences: [Int] = []
        var keyLines: [Int: String] = [:]
        var nameSpans: [CoachingScriptMatch.NameSpan] = []
        if report.hasScript {
            let match = CoachingScriptMatch.match(
                spoken: said.spoken,
                heard: words,
                script: input.script,
                attempts: input.earlierAttempts,
                placeholders: input.placeholders,
                fills: input.fills
            )
            report.lines = match.lines
            if !match.runs.isEmpty {
                runs = match.runs
                runSentences = match.runSentences
                keyLines = match.keyLines
            }
            nameSpans = match.names
        }
        report.sentencesAreGuessed = !report.hasScript
        report.sentences = CoachingMeasures.sentences(runs, of: words, kept: kept)
        for index in report.sentences.indices where runSentences.indices.contains(index) {
            report.sentences[index].keyLine = keyLines[runSentences[index]]
        }

        if report.soundTellsPauses {
            report.pauses = CoachingMeasures.pauses(
                sounds: CoachingMeasures.sounds(input.voice, audioStart: input.audioStart, kept: kept),
                words: words,
                sentenceEnds: Set(runs.map { $0.upperBound - 1 }),
                kept: kept
            )
        }
        report.names = nameSpans.map { names(for: $0, in: report) }
        if let tracks = input.tracks {
            report.prosody = CoachingProsodyMeasures.measure(
                tracks: tracks,
                words: words,
                sentences: zip(runs, report.sentences).map {
                    CoachingProsodyMeasures.Sentence(words: $0, start: $1.start, opening: $1.opening)
                },
                voice: input.voice,
                kept: kept
            )
        } else {
            report.prosodyProblem = input.tracksProblem
        }
        if let gaze = input.gaze {
            report.eyeContact = GazeShareAnalyser.summarise(gaze, kept: kept, method: input.gazeMethod)
        } else {
            report.eyeContactProblem = input.gazeProblem
        }
        return report
    }

    /// The silence before and after a name, from the pauses already measured.
    private static func names(for span: CoachingScriptMatch.NameSpan, in report: CoachingReport) -> CoachingName {
        var name = CoachingName(label: span.label, isBlank: span.isBlank, wasHeard: span.words != nil)
        guard let words = span.words, report.soundTellsPauses else { return name }
        name.pauseBefore = gap(afterWord: words.lowerBound - 1, in: report)
        name.pauseAfter = gap(afterWord: words.upperBound - 1, in: report)
        return name
    }

    /// How long the silence after a word was: zero if none was heard, nil if
    /// there is no word on one side of it or a left-out stretch touches it.
    private static func gap(afterWord index: Int, in report: CoachingReport) -> Double? {
        guard index >= 0, index + 1 < report.wordCount else { return nil }
        guard let pause = report.pauses.first(where: { $0.wordIndex == index }) else { return 0 }
        return pause.touchesLeftOut ? nil : pause.length
    }
}
