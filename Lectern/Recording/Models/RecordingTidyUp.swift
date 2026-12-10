//
//  RecordingTidyUp.swift
//  Lectern
//
//  What could be taken out of a take to tighten it: long pauses and ums. All of
//  it ends up as removals of the edit, so what is trimmed shows on the timeline,
//  can be given back one at a time, and is what an export and a re-export leave
//  out. Times are seconds of the raw recording.
//

import Foundation

/// Pause trimming, as last chosen.
nonisolated struct RecordingTrimSettings: Codable, Equatable, Sendable {
    static let longerThanRange = 0.6...3.0
    static let leaveRange = 0.4...1.0

    var trimsPauses = false
    /// Pauses longer than this are trimmed.
    var longerThan = 1.0
    /// And this much of each is left.
    var leave = 0.6

    /// What is left is a short tail after what was said, and room for the
    /// breath before what comes next.
    var keptAfterSpeech: Double { leave * 5 / 12 }
    var keptBeforeSpeech: Double { leave * 7 / 12 }
}

nonisolated struct RecordingTrimPreferences {
    static let key = "recordingTrimSettings"

    var store: RecordingExportPreferenceStore = UserDefaults.standard

    var settings: RecordingTrimSettings {
        store.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(RecordingTrimSettings.self, from: $0) }
            ?? RecordingTrimSettings()
    }

    func remember(_ settings: RecordingTrimSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        store.set(data, forKey: Self.key)
    }
}

/// Whether retakes are looked for, as last chosen. On until switched off. Kept
/// apart from the pause settings, which older builds saved without it.
nonisolated struct RecordingRetakePreferences {
    static let key = "recordingFindsRetakes"

    var store: RecordingExportPreferenceStore = UserDefaults.standard

    var findsRetakes: Bool {
        guard let data = store.data(forKey: Self.key),
              let value = try? JSONDecoder().decode(Bool.self, from: data)
        else {
            return true
        }
        return value
    }

    func remember(_ findsRetakes: Bool) {
        guard let data = try? JSONEncoder().encode(findsRetakes) else { return }
        store.set(data, forKey: Self.key)
    }
}

/// An um or uh heard on its own, and what taking it out would remove.
nonisolated struct RecordingFillerSuggestion: Equatable, Sendable {
    var startTime: Double
    var endTime: Double
    /// Where the sound itself is.
    var soundStart: Double
    var soundEnd: Double
    var word: String
}

/// One line of the editor's list: something taken out, or that could be.
nonisolated struct RecordingTidyItem: Identifiable, Equatable, Sendable {
    var id: String
    var startTime: Double
    var endTime: Double
    var reason: RecordingEditRemoval.Reason
    var note: String
    var isOn: Bool
    var removalID: UUID?
    var suggestion: RecordingFillerSuggestion?
    /// Offered with less than full confidence, so worth a look before it is on.
    var needsCheck = false

    var length: Double { endTime - startTime }
}

nonisolated enum RecordingTidyUp {
    /// Every cut is a jump in the picture, so each has to save this much.
    static let smallestSaving = 0.3
    /// A longer sound with no word heard in it may be speech that was missed.
    static let longestStraySound = 0.5
    /// And a longer one holding only ums may have more in it than that. The
    /// plan said 0.7 s; the longest um of the test take is 0.65 s, and a drawn
    /// out one can run to a second.
    static let longestUmSound = 1.0
    /// The silence an um needs either side to be cut cleanly.
    static let quietBesideUm = 0.2

    /// A sound no longer than this, alone at either end of a take, is the click
    /// or breath of starting or stopping it.
    static let longestClick = 0.2

    // MARK: Pauses

    /// The removals with the pause trims worked out afresh. Trims the user has
    /// changed are kept as they are, and their pauses are left alone. Nothing
    /// else is touched.
    static func trimmingPauses(
        _ removals: [RecordingEditRemoval],
        cuts: [RecordingEditCut],
        order: [UUID]? = nil,
        silences: [RecordingPause],
        settings: RecordingTrimSettings,
        snap: (Double) -> Double = { $0 }
    ) -> [RecordingEditRemoval] {
        let previous = removals.filter { $0.reason == .pause && !$0.isUserAdjusted }
        let others = removals.filter { !($0.reason == .pause && !$0.isUserAdjusted) }
        // Judged on the edit without them, so that the silence either side of
        // anything else taken out counts as one pause.
        let judged = RecordingEditDecision(cuts: cuts, removals: others, order: order)
        let map = RecordingEditTimeMap(kept: judged.keptPieces())
        let adjusted = others.filter { $0.reason == .pause }
        let quiet = joiningClicks(silences, takeEnd: cuts.map(\.endTime).max() ?? 0)

        let proposals = RecordingPauses.bands(of: quiet, in: map).compactMap { band -> RecordingEditRemoval? in
            var start = band.outputStart
            var end = band.outputEnd
            switch (band.opensExport, band.closesExport) {
            case (true, true):
                return nil
            case (true, false):
                end -= settings.keptBeforeSpeech
            case (false, true):
                start += RecordingPauses.keptAtEnd
            case (false, false):
                guard band.length > settings.longerThan + 0.0005 else { return nil }
                start += settings.keptAfterSpeech
                end -= settings.keptBeforeSpeech
            }
            guard end - start >= smallestSaving - 0.0005 else { return nil }

            let from = snap(map.sourceTime(forOutput: start))
            let to = snap(map.sourceTime(forOutput: end, preferringEarlier: true))
            guard to > from,
                  !adjusted.contains(where: { overlap($0, from, to) >= (to - from) / 2 })
            else {
                return nil
            }
            // The same trim as before stays the same removal.
            if let same = previous.first(where: { abs($0.startTime - from) < 0.001 && abs($0.endTime - to) < 0.001 }) {
                return same
            }
            return RecordingEditRemoval(
                startTime: from,
                endTime: to,
                reason: .pause,
                isUserAdjusted: false,
                note: String(format: "%.1f s pause", band.length)
            )
        }
        return (others + proposals).sorted { $0.startTime < $1.startTime }
    }

    /// The silence at either end of a take carries on past a click.
    private static func joiningClicks(_ silences: [RecordingPause], takeEnd: Double) -> [RecordingPause] {
        var quiet = silences
        while quiet.count > 1, quiet[0].start < 0.001,
              quiet[1].start - quiet[0].end <= longestClick,
              quiet[1].end - quiet[1].start >= 0.5 {
            quiet[0].end = quiet.remove(at: 1).end
        }
        while quiet.count > 1, quiet[quiet.count - 1].end > takeEnd - 0.05,
              quiet[quiet.count - 1].start - quiet[quiet.count - 2].end <= longestClick,
              quiet[quiet.count - 2].end - quiet[quiet.count - 2].start >= 0.5 {
            let last = quiet.removeLast()
            quiet[quiet.count - 1].end = last.end
        }
        return quiet
    }

    /// With no pause trimmed. Pauses the user chose to keep stay chosen.
    static func removingPauseTrims(_ removals: [RecordingEditRemoval]) -> [RecordingEditRemoval] {
        removals.filter { !($0.reason == .pause && $0.isEnabled) }
    }

    // MARK: Ums

    /// The ums and uhs with a pause either side. One inside a phrase is not
    /// offered: neither the word times nor the sound say reliably where it ends.
    ///
    /// - Parameters:
    ///   - words: From the English model, which times each word. Times are
    ///     measured from `audioStart`, as the voice's are.
    ///   - scriptKeys: A filler the script has is meant.
    static func fillerSuggestions(
        words: [CaptionSpokenWord],
        voice: CaptionVoiceActivity,
        audioStart: Double,
        duration: Double,
        scriptKeys: Set<String> = []
    ) -> [RecordingFillerSuggestion] {
        let timed = words.filter { $0.start != nil }
        let fillers = CaptionFiller.removing(from: timed, scriptKeys: scriptKeys).fillers
        let sounds = voice.intervals
        guard !fillers.isEmpty, !sounds.isEmpty else { return [] }

        // Which stretch of sound each word was said in.
        var umsIn: [[CaptionSpokenWord]] = Array(repeating: [], count: sounds.count)
        var hasOtherWords = Array(repeating: false, count: sounds.count)
        for word in timed {
            let middle = ((word.start ?? word.end) + word.end) / 2
            func distance(_ sound: ClosedRange<Double>) -> Double {
                max(0, sound.lowerBound - middle, middle - sound.upperBound)
            }
            let index = sounds.indices.min { distance(sounds[$0]) < distance(sounds[$1]) } ?? 0
            if fillers.contains(where: { $0.start == word.start && $0.end == word.end }) {
                umsIn[index].append(word)
            } else {
                hasOtherWords[index] = true
            }
        }
        func length(_ index: Int) -> Double {
            sounds[index].upperBound - sounds[index].lowerBound
        }
        func isUm(_ index: Int) -> Bool {
            !umsIn[index].isEmpty && !hasOtherWords[index] && length(index) <= longestUmSound
        }
        func isStray(_ index: Int) -> Bool {
            umsIn[index].isEmpty && !hasOtherWords[index] && length(index) <= longestStraySound
        }

        var result: [RecordingFillerSuggestion] = []
        var first = 0
        while first < sounds.count {
            guard isUm(first) else {
                first += 1
                continue
            }
            // Ums with nothing but silence between them go as one.
            var last = first
            var next = first + 1
            while next < sounds.count, isUm(next) || isStray(next) {
                if isUm(next) { last = next }
                next += 1
            }
            defer { first = last + 1 }

            let quietBefore = first == 0 ? nil : sounds[first].lowerBound - sounds[first - 1].upperBound
            let quietAfter = last + 1 == sounds.count ? nil : sounds[last + 1].lowerBound - sounds[last].upperBound
            guard quietBefore ?? .infinity >= quietBesideUm, quietAfter ?? .infinity >= quietBesideUm else { continue }

            // Down to the pause that trimming would leave.
            let from = quietBefore.map {
                sounds[first - 1].upperBound + min(RecordingPauses.keptAfterSpeech, $0 / 2) + audioStart
            } ?? 0
            let to = quietAfter.map {
                sounds[last + 1].lowerBound - min(RecordingPauses.keptBeforeSpeech, $0 / 2) + audioStart
            } ?? duration
            result.append(RecordingFillerSuggestion(
                startTime: min(max(from, 0), duration),
                endTime: min(max(to, 0), duration),
                soundStart: sounds[first].lowerBound + audioStart,
                soundEnd: sounds[last].upperBound + audioStart,
                word: umsIn[first...last].flatMap { $0 }.map(\.key).joined(separator: " ")
            ))
        }
        return result
    }

    // MARK: The list

    /// Everything taken out that was not cut by hand or as a fluffed line,
    /// whatever else proposed it, and the ums that could be.
    static func items(
        removals: [RecordingEditRemoval],
        suggestions: [RecordingFillerSuggestion]
    ) -> [RecordingTidyItem] {
        var listed = Set<UUID>()
        var items: [RecordingTidyItem] = []

        for suggestion in suggestions {
            let middle = (suggestion.soundStart + suggestion.soundEnd) / 2
            func covers(_ removal: RecordingEditRemoval) -> Bool {
                removal.startTime <= middle && removal.endTime >= middle
            }
            let own = removals.first { $0.reason == .filler && covers($0) }
            // Cut out some other way already: nothing to offer.
            if own == nil, removals.contains(where: { $0.isEnabled && covers($0) }) { continue }
            if let own { listed.insert(own.id) }
            items.append(RecordingTidyItem(
                id: "um-\(suggestion.soundStart)",
                startTime: own?.startTime ?? suggestion.startTime,
                endTime: own?.endTime ?? suggestion.endTime,
                reason: .filler,
                note: "“\(suggestion.word)”",
                isOn: own?.isEnabled ?? false,
                removalID: own?.id,
                suggestion: suggestion
            ))
        }

        // Fluffed lines have their own section of the editor.
        for removal in removals where removal.reason != .manual && removal.reason != .fluffedLine
            && !listed.contains(removal.id) {
            items.append(RecordingTidyItem(
                id: removal.id.uuidString,
                startTime: removal.startTime,
                endTime: removal.endTime,
                reason: removal.reason,
                note: removal.reason == .retake ? "Retake: \(removal.note ?? "")" : removal.note ?? removal.reason.rawValue,
                isOn: removal.isEnabled,
                removalID: removal.id,
                needsCheck: removal.reason == .retake && removal.confidence == .low && !removal.isUserAdjusted
            ))
        }
        return items.sorted { $0.startTime < $1.startTime }
    }

    /// The removals with an item switched on or off, which is then the user's
    /// own choice.
    static func setting(
        _ item: RecordingTidyItem,
        on: Bool,
        in removals: [RecordingEditRemoval],
        snap: (Double) -> Double = { $0 }
    ) -> [RecordingEditRemoval] {
        var next = removals
        if let id = item.removalID, let index = next.firstIndex(where: { $0.id == id }) {
            guard next[index].isEnabled != on else { return removals }
            next[index].isEnabled = on
            next[index].isUserAdjusted = true
        } else if on, let suggestion = item.suggestion {
            next.append(RecordingEditRemoval(
                startTime: snap(suggestion.startTime),
                endTime: snap(suggestion.endTime),
                reason: .filler,
                note: item.note
            ))
            next.sort { $0.startTime < $1.startTime }
        }
        return next
    }

    private static func overlap(_ removal: RecordingEditRemoval, _ start: Double, _ end: Double) -> Double {
        max(0, min(removal.endTime, end) - max(removal.startTime, start))
    }
}
