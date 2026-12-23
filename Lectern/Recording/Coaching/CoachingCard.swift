//
//  CoachingCard.swift
//  Lectern
//
//  Turns a report's numbers into the card: for each thing measured, what
//  happened and one thing to try next time, in plain words. No score, and
//  "try", not "wrong". A row that is fine says so.
//
//  Findings are worked out when the card is shown, from the stored numbers and
//  the thresholds in force, so a changed threshold changes the card without
//  measuring again.
//

import Foundation

nonisolated struct CoachingFinding: Equatable, Sendable, Identifiable {
    nonisolated enum Group: String, CaseIterable, Sendable {
        case pace = "Pace"
        case pauses = "Pauses"
        case voice = "Voice"
        case words = "Words"
        case eyes = "Eyes"
    }

    nonisolated enum Status: Equatable, Sendable {
        case fine
        case tryThis
        case notJudged
    }

    var id: String
    var group: Group
    var status: Status
    var title: String
    /// What was measured, in a sentence.
    var said: String
    /// One thing to try next time, without the word "Try".
    var next: String?
    /// How far past its threshold it is, for choosing the three to show first.
    var strength = 0.0
}

/// One sentence of the run, as a line of the pace list.
nonisolated struct CoachingSentenceRow: Equatable, Sendable, Identifiable {
    var id: Int
    var opening: String
    var start: Double
    /// Nil where the sentence is too short to measure.
    var wordsPerMinute: Double?
    /// Long enough to be judged for pace.
    var isJudged: Bool
    /// Listed as the fastest.
    var isRushed: Bool
}

nonisolated struct CoachingCardContent: Equatable, Sendable {
    /// Set when the whole run cannot be judged, and why. No findings then.
    var notJudgedReason: String?
    var findings: [CoachingFinding] = []
    var sentenceRows: [CoachingSentenceRow] = []
    var notes: [String] = []

    /// The findings furthest past their thresholds, up to three. None if all is fine.
    var topThree: [CoachingFinding] {
        findings.filter { $0.status == .tryThis }
            .sorted { $0.strength > $1.strength }
            .prefix(3)
            .map { $0 }
    }

    static let footer = "This card measures pace, pauses, ums, the script, pitch and loudness. It cannot tell whether you sounded warm or sincere."
}

nonisolated enum CoachingCard {
    static func make(report: CoachingReport, thresholds: CoachingThresholds) -> CoachingCardContent {
        let thresholds = thresholds.clamped()
        var content = CoachingCardContent()
        content.notes = notes(for: report)

        if report.wordCount < 2 || report.spokenSeconds <= 0 {
            content.notJudgedReason = "No words were heard in the part of the take that is judged, so there is nothing to look at yet."
            return content
        }
        if report.spokenSeconds < thresholds.shortestRun {
            content.notJudgedReason = "This run is too short to judge: it needs at least \(seconds(thresholds.shortestRun, digits: 0)) of speech "
                + "and this has \(seconds(report.spokenSeconds, digits: 0))."
            return content
        }

        let reliable = report.pauses.filter { !$0.touchesLeftOut && $0.length >= thresholds.pauseCountsFrom }
        content.findings = [paceFinding(report, thresholds, reliable)]
            + rushedFinding(report, thresholds)
            + keyLineFinding(report, thresholds)
            + pauseFindings(report, thresholds, reliable)
            + nameFindings(report, thresholds)
            + voiceFindings(report, thresholds)
            + [fillerFinding(report, thresholds)]
            + lineFindings(report, thresholds)
            + eyeFindings(report, thresholds)
        content.sentenceRows = sentenceRows(report, thresholds)
        return content
    }

    // MARK: Pace

    private static func paceFinding(_ report: CoachingReport, _ limits: CoachingThresholds, _ pauses: [CoachingPause]) -> CoachingFinding {
        var finding = CoachingFinding(id: "pace", group: .pace, status: .fine, title: "Pace", said: "")
        guard let pace = report.wordsPerMinute else {
            finding.status = .notJudged
            finding.said = "Pace is not judged: too few words were heard."
            return finding
        }
        let band = "A calm pace is \(whole(limits.paceTargetLow)) to \(whole(limits.paceTargetHigh))."
        let stopped = pauses.reduce(0) { $0 + $1.length }
        let speakingSeconds = report.spokenSeconds - stopped
        let speaking = speakingSeconds > 1 ? Double(report.wordCount) * 60 / speakingSeconds : nil

        if pace > limits.paceTooFast {
            finding.status = .tryThis
            finding.said = "You read at \(whole(pace)) words a minute, \(pace <= limits.paceTooFast * 1.15 ? "a little fast" : "fast"). \(band)"
            finding.next = "Breathe in at each full stop and let the last word land."
            finding.strength = (pace - limits.paceTooFast) / limits.paceTooFast
        } else if pace < limits.paceTooSlow {
            finding.status = .tryThis
            finding.strength = (limits.paceTooSlow - pace) / limits.paceTooSlow
            if let speaking, speaking >= limits.paceTooSlow {
                finding.said = "Your pace over the run was \(whole(pace)) words a minute, but \(whole(speaking)) while you were speaking: "
                    + "the stops slowed it. \(band)"
                finding.next = "Keep the stops for the ends of sentences."
            } else {
                finding.said = "You read at \(whole(pace)) words a minute, \(pace >= limits.paceTooSlow * 0.85 ? "a little slow" : "slow"). \(band)"
                finding.next = "Let the words run on a little, and stop only at the ends of sentences."
            }
        } else if pace >= limits.paceTargetLow && pace <= limits.paceTargetHigh {
            finding.said = "A steady \(whole(pace)) words a minute."
        } else {
            let side = pace > limits.paceTargetHigh ? "above" : "below"
            finding.said = "\(whole(pace)) words a minute, a little \(side) the calm range of "
                + "\(whole(limits.paceTargetLow)) to \(whole(limits.paceTargetHigh)), but fine."
        }
        return finding
    }

    /// The sentences that ran ahead of the rest. A short sentence is not
    /// judged: the word times are too coarse to say how fast it went.
    private static func rushedSentences(_ report: CoachingReport, _ limits: CoachingThresholds) -> [CoachingSentence] {
        let overall = report.wordsPerMinute ?? 0
        return report.sentences
            .filter { sentence in
                guard let pace = sentence.wordsPerMinute, sentence.wordCount >= limits.shortestJudgedSentence else { return false }
                return pace >= limits.sentenceRushedAt && pace >= overall * limits.sentenceOverOwnPace
            }
            .sorted { ($0.wordsPerMinute ?? 0) > ($1.wordsPerMinute ?? 0) }
    }

    private static func rushedFinding(_ report: CoachingReport, _ limits: CoachingThresholds) -> [CoachingFinding] {
        var finding = CoachingFinding(id: "rushed", group: .pace, status: .fine, title: "Fastest line", said: "")
        let judged = report.sentences.filter { $0.wordsPerMinute != nil && $0.wordCount >= limits.shortestJudgedSentence }
        guard !judged.isEmpty else {
            finding.status = .notJudged
            finding.said = "No sentence had \(limits.shortestJudgedSentence) words or more, so none was judged for pace on its own."
            return [finding]
        }
        let rushed = rushedSentences(report, limits)
        guard let fastest = rushed.first, let pace = fastest.wordsPerMinute else {
            finding.said = "No line ran ahead of the rest."
            return [finding]
        }
        finding.status = .tryThis
        finding.said = "Fastest: \(quote(fastest.opening, longer: fastest.wordCount > CoachingMeasures.openingWords)) at \(whole(pace))."
            + (rushed.count > 1 ? " \(rushed.count - 1) more ran fast too." : "")
        finding.next = "Read that one again at half the speed it feels like."
        finding.strength = (pace - limits.sentenceRushedAt) / limits.sentenceRushedAt
        return [finding]
    }

    // MARK: Key lines

    /// The line with the name, and the closing line, against the other sentences.
    /// Only for a take where a name was filled in, typed before it or spoken into
    /// a gap, and found in the script: no name, no row.
    private static func keyLineFinding(_ report: CoachingReport, _ limits: CoachingThresholds) -> [CoachingFinding] {
        let keys = report.sentences.filter { $0.keyLine != nil }
        guard keys.contains(where: { $0.keyLine != CoachingSentence.KeyLine.closing }) else { return [] }

        var finding = CoachingFinding(id: "keyLine", group: .pace, status: .fine, title: "Key lines", said: "")
        func isJudged(_ sentence: CoachingSentence) -> Bool {
            sentence.wordsPerMinute != nil && sentence.wordCount >= limits.shortestJudgedSentence
        }
        // The other sentences together: words over the time they took, with no gaps between.
        let others = report.sentences.filter { $0.keyLine == nil && isJudged($0) }
        let otherWords = others.reduce(0) { $0 + $1.wordCount }
        let otherSeconds = others.reduce(0.0) { $0 + Double($1.wordCount) * 60 / ($1.wordsPerMinute ?? 1) }
        let judged = keys.filter(isJudged)
        guard otherWords >= 2 * limits.shortestJudgedSentence, otherSeconds > 1, !judged.isEmpty else {
            finding.status = .notJudged
            finding.said = "The line with the name was too short, or too little else was said, to judge its pace against the rest."
            return [finding]
        }
        let rest = Double(otherWords) * 60 / otherSeconds
        let ratio: (CoachingSentence) -> Double = { ($0.wordsPerMinute ?? 0) / rest }
        // A line that ran ahead is what the row is about; failing that, the line with the name.
        let ahead = judged.filter { ratio($0) > limits.keyLineOverOwnPace }.max { ratio($0) < ratio($1) }
        let named = judged.first { $0.keyLine != CoachingSentence.KeyLine.closing }
        guard let subject = ahead ?? named ?? judged.first, let pace = subject.wordsPerMinute else { return [finding] }

        let which = keyLineName(subject, report)
        if ratio(subject) > limits.keyLineOverOwnPace {
            finding.status = .tryThis
            finding.said = "You sped up on \(which): \(whole(pace)) against \(whole(rest)) for the rest."
            finding.next = "Slow down for the name, and say it in full."
            finding.strength = (ratio(subject) - limits.keyLineOverOwnPace) / limits.keyLineOverOwnPace
        } else if ratio(subject) <= 0.95 {
            finding.said = "You slowed down for \(which): \(whole(pace)) against \(whole(rest)) for the rest. Good."
        } else {
            finding.said = "\(which.prefix(1).uppercased() + which.dropFirst()) ran at \(whole(pace)), against \(whole(rest)) for the rest."
        }
        return [finding]
    }

    private static func keyLineName(_ sentence: CoachingSentence, _ report: CoachingReport) -> String {
        sentence.keyLine == CoachingSentence.KeyLine.closing ? "the closing line" : "the line with the \(nounForNames(report))"
    }

    /// What to call the fill-ins: the label if they all have one, else "fill-in".
    private static func nounForNames(_ report: CoachingReport) -> String {
        let labels = Set(report.names.filter { !$0.isBlank }.map(\.label))
        return labels.count == 1 ? (labels.first ?? "").lowercased() : "fill-in"
    }

    private static func sentenceRows(_ report: CoachingReport, _ limits: CoachingThresholds) -> [CoachingSentenceRow] {
        let rushed = rushedSentences(report, limits).map(\.start)
        return report.sentences.enumerated().map { index, sentence in
            CoachingSentenceRow(
                id: index,
                opening: ellipsis(sentence.opening, longer: sentence.wordCount > CoachingMeasures.openingWords),
                start: sentence.start,
                wordsPerMinute: sentence.wordsPerMinute,
                isJudged: sentence.wordsPerMinute != nil && sentence.wordCount >= limits.shortestJudgedSentence,
                isRushed: rushed.contains(sentence.start)
            )
        }
    }

    // MARK: Pauses

    private static func pauseFindings(_ report: CoachingReport, _ limits: CoachingThresholds, _ counted: [CoachingPause]) -> [CoachingFinding] {
        guard report.soundTellsPauses else {
            return [CoachingFinding(
                id: "pauses",
                group: .pauses,
                status: .notJudged,
                title: "Pauses",
                said: "The sound of this take gives no way to tell speech from the room, so pauses are not judged."
            )]
        }
        return [pauseCount(report, limits, counted), hesitation(limits, counted)]
    }

    private static func pauseCount(_ report: CoachingReport, _ limits: CoachingThresholds, _ counted: [CoachingPause]) -> CoachingFinding {
        var finding = CoachingFinding(id: "pauses", group: .pauses, status: .fine, title: "Pauses", said: "")
        let total = counted.reduce(0) { $0 + $1.length }
        let atEnds = counted.filter(\.atSentenceEnd).count
        // A sentence end whose pause touches a left-out stretch cannot be judged either way.
        let unjudged = report.pauses.filter { $0.atSentenceEnd && $0.touchesLeftOut }.count
        let ends = max(0, report.sentences.count - 1 - unjudged)
        let guess = report.sentencesAreGuessed ? " (sentences guessed from the words)" : ""

        if ends >= 2 && Double(atEnds) / Double(ends) < limits.sentenceEndPauseShare {
            finding.status = .tryThis
            finding.said = "Only \(atEnds) of \(ends) sentence ends had a pause\(guess)."
                + (counted.isEmpty ? "" : " \(count(counted.count, "pause")), \(seconds(total)) in all.")
            finding.next = "Leave a beat after each sentence, long enough to count one."
            finding.strength = (limits.sentenceEndPauseShare - Double(atEnds) / Double(ends)) / max(limits.sentenceEndPauseShare, 0.1)
        } else if counted.isEmpty {
            finding.said = "No pause of \(seconds(limits.pauseCountsFrom, digits: 2)) or more, in a short run."
        } else {
            finding.said = "\(count(counted.count, "pause")), \(seconds(total)) in all, \(atEnds) of them at the end of a sentence\(guess)."
        }
        return finding
    }

    private static func hesitation(_ limits: CoachingThresholds, _ counted: [CoachingPause]) -> CoachingFinding {
        var finding = CoachingFinding(id: "hesitation", group: .pauses, status: .fine, title: "Stops inside a sentence", said: "")
        let long = counted.filter { !$0.atSentenceEnd && $0.length >= limits.hesitationFrom }.sorted { $0.length > $1.length }
        guard let longest = long.first else {
            finding.said = "No stop inside a sentence ran past \(seconds(limits.hesitationFrom))."
            return finding
        }
        finding.status = .tryThis
        let place = "between \(quote(longest.before)) and \(quote(longest.after))"
        finding.said = long.count == 1
            ? "A \(seconds(longest.length)) stop in the middle of a sentence, \(place)."
            : "\(long.count) stops of \(seconds(limits.hesitationFrom)) or more inside sentences; the longest, \(seconds(longest.length)), was \(place)."
        finding.next = "If you lose your place, finish the line, then pause at the end."
        finding.strength = (longest.length - limits.hesitationFrom) / limits.hesitationFrom
        return finding
    }

    // MARK: Round the name

    /// The pauses before and after each name or fill-in that was found.
    private static func nameFindings(_ report: CoachingReport, _ limits: CoachingThresholds) -> [CoachingFinding] {
        guard report.soundTellsPauses, !report.names.isEmpty else { return [] }
        let heard = report.names.filter(\.wasHeard)
        let typed = report.names.filter { !$0.isBlank }
        guard !heard.isEmpty else {
            guard !typed.isEmpty else { return [] }
            return [CoachingFinding(
                id: "namePauses",
                group: .pauses,
                status: .notJudged,
                title: "Pauses round the name",
                said: "The name was not found in what was said, so the pauses round it are not judged."
            )]
        }

        let noun = nounForNames(report)
        var finding = CoachingFinding(
            id: "namePauses",
            group: .pauses,
            status: .fine,
            title: "Pauses round the \(noun)",
            said: ""
        )
        var sentences: [String] = []
        var worst = 0.0
        for name in heard.prefix(3) {
            let thing = name.isBlank ? "fill-in" : name.label.lowercased()
            let before = name.pauseBefore.map { $0 < 0.05 ? "No pause before" : "\(seconds($0)) before" }
            let after = name.pauseAfter.map { $0 < 0.05 ? "no pause after" : "\(seconds($0)) after" }
            if let before, let after {
                sentences.append("\(before) the \(thing), \(after).")
            } else if let before {
                sentences.append("\(before) the \(thing).")
            } else if let after {
                sentences.append("\(after.prefix(1).uppercased() + after.dropFirst()) the \(thing).")
            }
            if let seconds = name.pauseBefore, seconds < limits.namePauseBefore {
                worst = max(worst, (limits.namePauseBefore - seconds) / limits.namePauseBefore)
            }
            if let seconds = name.pauseAfter, seconds < limits.namePauseAfter {
                worst = max(worst, (limits.namePauseAfter - seconds) / limits.namePauseAfter)
            }
        }
        guard !sentences.isEmpty else {
            finding.status = .notJudged
            finding.said = "The pauses round the \(noun) cannot be told: it begins or ends what was judged, or a left-out stretch is next to it."
            return [finding]
        }
        finding.said = sentences.joined(separator: " ")
        if worst > 0 {
            finding.status = .tryThis
            finding.next = "Pause, say the \(noun), pause."
            finding.strength = worst
        }
        return [finding]
    }

    // MARK: Voice

    /// Pitch, how sentences end and loudness, from the tracks. None of the rows
    /// is there until the tracks have been measured; if they could not be, one
    /// row says why.
    private static func voiceFindings(_ report: CoachingReport, _ limits: CoachingThresholds) -> [CoachingFinding] {
        guard let prosody = report.prosody else {
            guard let problem = report.prosodyProblem else { return [] }
            return [CoachingFinding(
                id: "voice",
                group: .voice,
                status: .notJudged,
                title: "Pitch and loudness",
                said: "The pitch and loudness could not be measured: \(problem)"
            )]
        }
        return [
            pitchFinding(prosody, limits),
            endingFinding(prosody, limits),
            loudnessFinding(prosody, limits),
            trailingFinding(prosody, limits),
            driftFinding(prosody, limits)
        ]
    }

    private static func pitchFinding(_ prosody: CoachingProsody, _ limits: CoachingThresholds) -> CoachingFinding {
        var finding = CoachingFinding(id: "pitch", group: .voice, status: .fine, title: "Pitch", said: "")
        guard prosody.voicedSeconds >= limits.shortestPitchSample, let spread = prosody.pitchSpread else {
            finding.status = .notJudged
            finding.said = "Not enough sound to judge the pitch: it needs \(seconds(limits.shortestPitchSample, digits: 0)) "
                + "with a clear pitch and this has \(seconds(prosody.voicedSeconds, digits: 0))."
            return finding
        }
        let figure = String(format: "%.1f semitones", spread)
        if spread < limits.pitchFlatBelow {
            finding.status = .tryThis
            finding.said = "Your voice stayed on nearly one note (\(figure))."
            finding.next = "Lift the words that matter most and drop at the ends."
            finding.strength = (limits.pitchFlatBelow - spread) / limits.pitchFlatBelow
        } else if spread >= limits.pitchLivelyFrom {
            finding.said = "Your voice moved well (\(figure))."
        } else {
            finding.said = "Your voice moved a little, between flat and lively (\(figure))."
        }
        return finding
    }

    private static func endingFinding(_ prosody: CoachingProsody, _ limits: CoachingThresholds) -> CoachingFinding {
        var finding = CoachingFinding(id: "endings", group: .voice, status: .fine, title: "Sentence endings", said: "")
        let statements = prosody.endings.filter { !$0.isQuestion }
        let clear = statements.compactMap(\.change)
        guard clear.count >= 3 else {
            finding.status = .notJudged
            finding.said = "Too few sentence ends were clear enough to judge how they ended "
                + "(\(clear.count) of \(statements.count) statements)."
            return finding
        }
        let falls = clear.filter { $0 < -limits.endingLevelBand }.count
        let rises = clear.filter { $0 > limits.endingLevelBand }.count
        let level = clear.count - falls - rises
        let counts = "\(falls) fell, \(level) level, \(rises) rose"
        let notClear = statements.count - clear.count
        let questions = prosody.endings.count - statements.count
        var tail = ""
        if notClear > 0 {
            tail += notClear == 1 ? " 1 was not clear enough to count." : " \(notClear) were not clear enough to count."
        }
        if questions > 0 {
            tail += questions == 1 ? " 1 question was not judged." : " \(questions) questions were not judged."
        }

        let share = Double(rises) / Double(clear.count)
        if rises >= limits.risingEndingsCount && share >= limits.risingEndingsShare {
            finding.status = .tryThis
            finding.said = "\(rises) of \(clear.count) statements ended going up (\(counts)), which can sound unsure.\(tail)"
            finding.next = "End the key line on a downward note."
            finding.strength = 0.3 + (share - limits.risingEndingsShare) / max(limits.risingEndingsShare, 0.1)
        } else if falls * 2 > clear.count {
            finding.said = "Your statements settled downwards: \(counts).\(tail)"
        } else {
            finding.said = "Your statements ended \(counts).\(tail)"
        }
        return finding
    }

    private static func loudnessFinding(_ prosody: CoachingProsody, _ limits: CoachingThresholds) -> CoachingFinding {
        var finding = CoachingFinding(id: "loudness", group: .voice, status: .fine, title: "Volume", said: "")
        guard prosody.soundingSeconds >= limits.shortestPitchSample, let spread = prosody.loudnessSpread else {
            finding.status = .notJudged
            finding.said = "Not enough sound to judge the volume: it needs \(seconds(limits.shortestPitchSample, digits: 0)) "
                + "of voice and this has \(seconds(prosody.soundingSeconds, digits: 0))."
            return finding
        }
        if spread < limits.loudnessSteadyBelow {
            finding.status = .tryThis
            finding.said = "Your volume was very even."
            finding.next = "Give the line that matters a little more weight."
            finding.strength = (limits.loudnessSteadyBelow - spread) / limits.loudnessSteadyBelow
        } else {
            finding.said = "Your volume moved with the meaning."
        }
        return finding
    }

    private static func trailingFinding(_ prosody: CoachingProsody, _ limits: CoachingThresholds) -> CoachingFinding {
        var finding = CoachingFinding(id: "trailing", group: .voice, status: .fine, title: "Last words", said: "")
        let judged = prosody.trailingJudged
        guard judged >= 3 else {
            finding.status = .notJudged
            finding.said = "Too few sentences were long enough to compare their last word with the rest."
            return finding
        }
        let trailed = prosody.trailing.filter { $0.drop >= limits.trailOffDrop }.count
        let share = Double(trailed) / Double(judged)
        if trailed > 0 && share >= limits.trailOffShare {
            finding.status = .tryThis
            finding.said = "\(trailed) of \(judged) sentences got quieter at the last word."
            finding.next = "Keep the same breath behind the last word."
            finding.strength = (share - limits.trailOffShare) / max(limits.trailOffShare, 0.1) + 0.2
        } else {
            finding.said = trailed > 0
                ? "Sentences mostly held their volume to the last word: \(trailed) of \(judged) got quieter at the end."
                : "Sentences held their volume to the last word."
        }
        return finding
    }

    private static func driftFinding(_ prosody: CoachingProsody, _ limits: CoachingThresholds) -> CoachingFinding {
        var finding = CoachingFinding(id: "drift", group: .voice, status: .fine, title: "Volume over the run", said: "")
        guard let drift = prosody.drift else {
            finding.status = .notJudged
            finding.said = "The run was too short to compare how loud the start was with the end."
            return finding
        }
        if drift >= limits.loudnessDrift {
            finding.status = .tryThis
            finding.said = "You got quieter as you went: about \(whole(drift)) dB down by the end."
            finding.next = "Take a breath before each line and start it as strongly as the first."
            finding.strength = (drift - limits.loudnessDrift) / limits.loudnessDrift + 0.2
        } else {
            finding.said = "Your volume stayed steady from start to end."
        }
        return finding
    }

    // MARK: Ums and uhs

    private static func fillerFinding(_ report: CoachingReport, _ limits: CoachingThresholds) -> CoachingFinding {
        var finding = CoachingFinding(id: "fillers", group: .words, status: .fine, title: "Ums and uhs", said: "")
        let found = report.fillers.count
        guard found > 0 else {
            finding.said = "No ums or uhs heard. The speech model can miss a few, so that is the least there were."
            return finding
        }
        let minutes = report.spokenSeconds / 60
        let rate = minutes > 0 ? Double(found) / minutes : 0
        var places: [String] = []
        for filler in report.fillers where !filler.after.isEmpty && !places.contains(filler.after) && places.count < 3 {
            places.append(filler.after)
        }
        let after = places.isEmpty ? "" : ", after " + places.map { quote($0) }.joined(separator: ", ")
        finding.said = "\(count(found, "um or uh", plural: "ums and uhs")) in \(seconds(report.spokenSeconds, digits: 0))\(after). "
            + "At least this many: the model leaves some out."
        if rate > limits.fillersPerMinute {
            finding.status = .tryThis
            finding.next = "Replace an um with a short pause."
            finding.strength = (rate - limits.fillersPerMinute) / max(limits.fillersPerMinute, 1)
        }
        return finding
    }

    // MARK: Lines of the script

    private static func lineFindings(_ report: CoachingReport, _ limits: CoachingThresholds) -> [CoachingFinding] {
        guard report.hasScript, !report.lines.isEmpty else {
            return [CoachingFinding(
                id: "lines",
                group: .words,
                status: .notJudged,
                title: "Lines of the script",
                said: "Lines skipped, changed or read twice need the script the take was read from, and this take has none."
            )]
        }
        // The saved script goes on past the page that was read, so only the
        // sentences between the first and the last that were said count.
        let said = report.lines.filter { $0.share >= limits.skippedBelow }
        guard let first = said.first?.index, let last = said.last?.index else {
            return [CoachingFinding(
                id: "lines",
                group: .words,
                status: .notJudged,
                title: "Lines of the script",
                said: "What was said did not match the script closely enough to tell which lines were read."
            )]
        }
        let reached = report.lines.filter { $0.index >= first && $0.index <= last }
        return [
            skipped(reached.filter { $0.share < limits.skippedBelow }),
            changed(reached.filter { $0.share >= limits.skippedBelow && $0.share < limits.changedBelow }),
            readTwice(report)
        ]
    }

    private static func skipped(_ lines: [CoachingLine]) -> CoachingFinding {
        var finding = CoachingFinding(id: "skipped", group: .words, status: .fine, title: "Lines skipped", said: "Every line you reached was read.")
        guard !lines.isEmpty else { return finding }
        finding.status = .tryThis
        finding.said = "Skipped: " + listed(lines, as: { quote($0.opening, longer: $0.wordCount > CoachingMeasures.openingWords) })
        finding.next = "Mark that line in the script or shorten it."
        finding.strength = 0.5 + 0.1 * Double(lines.count)
        return finding
    }

    private static func changed(_ lines: [CoachingLine]) -> CoachingFinding {
        var finding = CoachingFinding(id: "changed", group: .words, status: .fine, title: "Lines changed", said: "No line was changed.")
        guard !lines.isEmpty else { return finding }
        finding.status = .tryThis
        finding.said = "Changed: " + listed(lines, as: { line in
            let opening = quote(line.opening, longer: line.wordCount > CoachingMeasures.openingWords)
            return line.saidInstead.isEmpty ? opening : "\(opening) became \(quote(line.saidInstead))"
        })
        finding.next = "Fine if meant; otherwise reread the line before the run."
        finding.strength = 0.3 + 0.1 * Double(lines.count)
        return finding
    }

    private static func readTwice(_ report: CoachingReport) -> CoachingFinding {
        var finding = CoachingFinding(id: "readTwice", group: .words, status: .fine, title: "Lines read twice", said: "")
        let again = report.lines.filter { $0.earlierAttempts > 0 }
        let wentBack = report.wentBackCount > 0 ? " You went back \(times(report.wentBackCount))." : ""
        if again.isEmpty {
            finding.said = report.earlierAttemptCount > 0
                ? "\(count(report.earlierAttemptCount, "earlier attempt")) were left out, and none could be matched to a line.\(wentBack)"
                : "No line needed a second go.\(wentBack)"
            return finding
        }
        finding.said = listed(again, as: { quote($0.opening, longer: $0.wordCount > CoachingMeasures.openingWords) }) + " read twice or more.\(wentBack)"
        finding.next = "Going back is fine: say the line again from its start."
        return finding
    }

    // MARK: Eyes

    /// The least seconds with a face in view that the share is judged on.
    private static let shortestFaceSeconds = 5.0
    /// With no face in more than this share of the run, where the speaker looked is not judged.
    private static let mostFaceless = 0.5

    /// Where the eyes pointed, or with Vision's head pose where the head did, from the count of frames.
    /// None unless it was measured: with no camera picture, or no face at all for Vision, there is no
    /// row, and the notes say why.
    private static func eyeFindings(_ report: CoachingReport, _ limits: CoachingThresholds) -> [CoachingFinding] {
        guard let eyes = report.eyeContact else { return [] }
        let head = eyes.method == .visionHead
        var finding = CoachingFinding(
            id: head ? "head" : "eyes", group: .eyes, status: .fine,
            title: head ? "Facing the lens" : "Eye contact", said: ""
        )
        let within = limits.degrees(for: eyes.method)
        let degrees = whole(within)
        let subject = head ? "where your head pointed" : "where you looked"
        let faceless = eyes.noFaceShare ?? 0
        let noFace = faceless >= 0.01 ? "No face was found in \(percent(faceless)) of the run." : nil
        guard eyes.faceSeconds >= shortestFaceSeconds, faceless <= mostFaceless, let share = eyes.lookingShare(within: within) else {
            finding.status = .notJudged
            if faceless > mostFaceless {
                finding.said = "No face was found in \(percent(faceless)) of the run, so \(subject) is not judged."
            } else {
                finding.said = "Your face was in view for too little of the run to judge \(subject): it needs "
                    + "\(seconds(shortestFaceSeconds, digits: 0)) and this has \(seconds(eyes.faceSeconds, digits: 0))."
            }
            return [finding]
        }
        let looked = head
            ? "Your head faced the lens for \(percent(share)) of the time your face was found (within \(degrees) degrees). "
            + "This is where your head points, not where your eyes look: the Eye contact row, which needs Locked Gaze, is better."
            : "You looked at the lens for \(percent(share)) of the time your face was found (within \(degrees) degrees)."
        finding.said = [looked, noFace].compactMap { $0 }.joined(separator: " ")
        if share < limits.lookingShareFrom {
            finding.status = .tryThis
            finding.next = head
                ? "Face the lens for the name and the last line."
                : "Look up at the lens for the name and the last line."
            finding.strength = (limits.lookingShareFrom - share) / limits.lookingShareFrom
        }
        return [finding]
    }

    // MARK: Notes

    private static func notes(for report: CoachingReport) -> [String] {
        var notes: [String] = []
        if report.leftOutSeconds >= 0.5 || report.earlierAttemptCount > 0 {
            let attempts = report.earlierAttemptCount > 0 ? "\(count(report.earlierAttemptCount, "earlier attempt")) at a line, " : ""
            notes.append(
                "Left out of what was measured: \(attempts)anything cut by hand or trimmed from either end, "
                    + "\(seconds(report.leftOutSeconds)) in all. Pauses that Tidy Up shortens are still counted in full."
            )
        }
        if report.sentencesAreGuessed && report.wordCount > 0 {
            notes.append("There is no script, so sentences are a guess from the words and pauses.")
        }
        if report.prosody != nil {
            notes.append(
                "Pitch and volume are read from the sound alone. They are a guide: "
                    + "a noisy room or a creaky voice can hide how a sentence ended."
            )
        }
        if let eyes = report.eyeContact {
            if eyes.method == .visionHead {
                var line = "Facing the lens is read from the camera picture with the Mac's own face detection (Vision). "
                    + "It measures where your head points, not where your eyes look, so it cannot see a glance at your notes "
                    + "with the head still. Eye contact read with Locked Gaze is better: it needs an Apple M2 or newer and Locked Gaze installed."
                if eyes.outOfRangeFrames > 0 {
                    line += " A frame with your face in view but its angle unreadable counts as not facing."
                }
                notes.append(line)
            } else {
                var line = "Eye contact is read from the camera picture, where Locked Gaze says the eyes point. Blinks are skipped."
                if eyes.outOfRangeFrames > 0 {
                    line += " A frame with your face in view but your head turned well away, or your eyes unreadable, counts as not looking."
                }
                notes.append(line)
            }
        } else if let problem = report.eyeContactProblem {
            notes.append("Eye contact is not on this card. \(problem)")
        }
        return notes
    }

    // MARK: Words

    private static func whole(_ value: Double) -> String {
        String(Int(value.rounded()))
    }

    private static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded()))%"
    }

    private static func seconds(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f s", value)
    }

    private static func count(_ number: Int, _ noun: String, plural: String? = nil) -> String {
        number == 1 ? "1 \(noun)" : "\(number) \(plural ?? noun + "s")"
    }

    private static func times(_ number: Int) -> String {
        number == 1 ? "once" : "\(number) times"
    }

    private static func quote(_ text: String, longer: Bool = false) -> String {
        "\u{2018}\(ellipsis(text, longer: longer))\u{2019}"
    }

    private static func ellipsis(_ text: String, longer: Bool) -> String {
        longer ? text + "\u{2026}" : text
    }

    /// The first three, then how many more.
    private static func listed(_ lines: [CoachingLine], as describe: (CoachingLine) -> String) -> String {
        let shown = lines.prefix(3).map(describe).joined(separator: "; ")
        return lines.count > 3 ? "\(shown); and \(lines.count - 3) more" : shown
    }
}
