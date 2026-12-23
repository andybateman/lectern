import Foundation

// The name rows of the coaching card: the fills file written when a take
// starts, finding the name in what was said, the pauses round it and the pace
// of the line it is in. Every name and sentence here is invented.

private func card(_ report: CoachingReport, _ thresholds: CoachingThresholds = CoachingThresholds()) -> CoachingCardContent {
    CoachingCard.make(report: report, thresholds: thresholds)
}

private func finding(_ id: String, in content: CoachingCardContent) -> CoachingFinding? {
    content.findings.first { $0.id == id }
}

private let casey = [CoachingFills.Fill(label: "NAME", value: "Casey")]

/// Four ordinary sentences of eight words and the one with the name in them.
private let opening = [CoachingRun.sentence(0, words: 8), CoachingRun.sentence(1, words: 8)]
private let named = "We thank Casey for the whole easy move."
private let closing = [CoachingRun.sentence(2, words: 8), CoachingRun.sentence(3, words: 8)]

private func scriptText(name: String = "Casey") -> String {
    (opening + [named.replacingOccurrences(of: "Casey", with: name)] + closing).joined(separator: " ")
}

/// The run with the name said in one go, so the pace of the line is the pace asked for.
private func run(
    namedPerWord: Double = 0.35,
    pauseBefore: Double = 0.6,
    pauseAfter: Double = 0.5,
    saysName: Bool = true,
    split: Bool = true
) -> CoachingRun {
    var run = CoachingRun()
    for sentence in opening { run.say(sentence, perWord: 0.35, then: 0.6) }
    if !saysName {
        run.say("We thank for the whole easy move.", perWord: namedPerWord, then: 0.6)
    } else if split {
        run.say("We thank", perWord: namedPerWord, then: pauseBefore)
        run.say("Casey", perWord: namedPerWord, then: pauseAfter, startsSentence: false)
        run.say("for the whole easy move.", perWord: namedPerWord, then: 0.6, startsSentence: false)
    } else {
        run.say(named, perWord: namedPerWord, then: 0.6)
    }
    for sentence in closing { run.say(sentence, perWord: 0.35, then: 0.6) }
    return run
}

func testCoachingFillsFile() throws {
    let pages = [
        "First page. Thank [NAME] and [TEAM] now.",
        "Second page, [NAME] again, and [CITY] once.",
        "Third page for [NAME]."
    ]
    let values = ["NAME": "Casey", "TEAM": "  ", "CITY": "Port [Town]", "OTHER": "unused"]

    // From the page being read onwards, one entry for each place, in reading order.
    let fromStart = CoachingFills.make(values: values, pages: pages, startingAt: 0)
    try expect(
        fromStart?.fills.map(\.label) == ["NAME", "NAME", "CITY", "NAME"],
        "One for each place, in order: \(fromStart?.fills.map(\.label) ?? [])"
    )
    try expect(fromStart?.fills[2].value == "Port Town", "A value is kept as the script holds it: \(fromStart?.fills[2].value ?? "")")
    try expect(fromStart?.fills.contains { $0.label == "TEAM" || $0.label == "OTHER" } == false, "A blank value, and a label the pages lack, are left out")
    let fromSecond = CoachingFills.make(values: values, pages: pages, startingAt: 1)
    try expect(fromSecond?.fills.map(\.label) == ["NAME", "CITY", "NAME"], "A page before the one read is not saved: \(fromSecond?.fills.map(\.label) ?? [])")

    // Nothing to keep, nothing written.
    try expect(CoachingFills.make(values: [:], pages: pages, startingAt: 0) == nil, "No values, no file")
    try expect(CoachingFills.make(values: ["NAME": "Casey"], pages: ["No gaps here."], startingAt: 0) == nil, "No placeholder, no file")
    try expect(CoachingFills.make(values: values, pages: pages, startingAt: 9) == nil, "A page that is not there, no file")

    // The file beside the take, and where it is read from.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-fills-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let recording = folder.appendingPathComponent("CameraRecord_2026-12-11.mov")
    try expect(CoachingFills.read(forRecordingAt: recording, sessionDirectory: folder).isEmpty, "A take with no file has no fills")

    fromStart?.write(forRecordingAt: recording)
    let file = folder.appendingPathComponent("CameraRecord_2026-12-11_fills.json")
    try expect(FileManager.default.fileExists(atPath: file.path), "It is written beside the recording as <take>_fills.json")
    try expect(CoachingFills.read(forRecordingAt: recording, sessionDirectory: folder) == fromStart?.fills, "It reads back as written")

    let raw = folder.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName)
    try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: file, to: raw.appendingPathComponent(file.lastPathComponent))
    try expect(CoachingFills.read(forRecordingAt: recording, sessionDirectory: folder) == fromStart?.fills, "It is found under raw_data too")

    // A file from a newer build, or one that is not a file of ours, is not trusted.
    let stored = raw.appendingPathComponent(file.lastPathComponent)
    try Data(#"{"version":2,"fills":[{"label":"NAME","value":"Casey"}]}"#.utf8).write(to: stored)
    try expect(CoachingFills.read(forRecordingAt: recording, sessionDirectory: folder).isEmpty, "Another version is not read")
    try Data("not json".utf8).write(to: stored)
    try expect(CoachingFills.read(forRecordingAt: recording, sessionDirectory: folder).isEmpty, "A broken file is not read")
    try Data(#"{"version":1,"later":true}"#.utf8).write(to: stored)
    try expect(CoachingFills.read(forRecordingAt: recording, sessionDirectory: folder).isEmpty, "A file with no fills has none")
}

func testCoachingSidecarsGoWithTheTake() throws {
    // The fills file is named after the take, so the take's own tidying and
    // deleting reach it without a change to either.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-sidecars-\(UUID().uuidString)")
    let raw = folder.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName)
    try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let recording = folder.appendingPathComponent("CameraRecord_take.mov")
    let output = CapturedRecordingOutput(outputURL: recording, cameraURL: nil, overlayMetadataURL: nil)
    let names = ["CameraRecord_take.mov", "CameraRecord_take_fills.json", "CameraRecord_take_script.txt", "CameraRecord_take_edited.mov"]
    for name in names { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }

    try RecordingArtifactOrganizer.moveRawArtifacts(in: folder, keeping: folder.appendingPathComponent("CameraRecord_take_edited.mov"))
    func present(_ directory: URL) -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0 != RecordingArtifactOrganizer.rawDataDirectoryName })
    }
    try expect(present(raw).contains("CameraRecord_take_fills.json"), "The fills file moves into raw_data with the take: \(present(raw))")
    try expect(present(folder) == ["CameraRecord_take_edited.mov"], "The export stays: \(present(folder))")

    try RecordingArtifactOrganizer.deleteArtifacts(for: output)
    try expect(!present(raw).contains("CameraRecord_take_fills.json"), "Deleting the take removes the fills file: \(present(raw))")
}

func testCoachingNamePauses() throws {
    let script = CaptionText.scriptWords(from: scriptText())

    // A pause either side of the name is fine and says how long.
    let good = CoachingAnalyser.report(for: run().input(script: script, fills: casey))
    try expect(good.names.count == 1 && good.names[0].wasHeard && !good.names[0].isBlank, "The name is found: \(good.names)")
    try expect(coachingNear(good.names[0].pauseBefore ?? -1, 0.6, within: 0.011), "A 0.6 s pause before: \(good.names[0].pauseBefore ?? -1)")
    try expect(coachingNear(good.names[0].pauseAfter ?? -1, 0.5, within: 0.011), "A 0.5 s pause after: \(good.names[0].pauseAfter ?? -1)")
    let fine = finding("namePauses", in: card(good))
    try expect(fine?.status == .fine && fine?.said == "0.6 s before the name, 0.5 s after.", "Said so: \(fine?.said ?? "")")
    try expect(fine?.title == "Pauses round the name", "Titled by what it is: \(fine?.title ?? "")")

    // No pause at all: said so, and what to try.
    let rushed = CoachingAnalyser.report(for: run(split: false).input(script: script, fills: casey))
    try expect(rushed.names.first?.pauseBefore == 0 && rushed.names.first?.pauseAfter == 0, "Said in one breath: \(rushed.names)")
    let none = finding("namePauses", in: card(rushed))
    try expect(none?.status == .tryThis && none?.said == "No pause before the name, no pause after.", "No pause: \(none?.said ?? "")")
    try expect(none?.next == "Pause, say the name, pause.", "Something to try: \(none?.next ?? "")")

    // A short one on one side only.
    let brief = CoachingAnalyser.report(for: run(pauseBefore: 0.6, pauseAfter: 0.3).input(script: script, fills: casey))
    var hurried = CoachingThresholds()
    hurried.namePauseAfter = 0.5
    try expect(finding("namePauses", in: card(brief))?.status == .fine, "0.3 s after is enough by default (0.3 s wanted)")
    try expect(finding("namePauses", in: card(brief, hurried))?.status == .tryThis, "It is not when 0.5 s is wanted")

    // The name left out.
    let missing = CoachingAnalyser.report(for: run(saysName: false).input(script: script, fills: casey))
    try expect(missing.names.first?.wasHeard == false, "A name not said is not found")
    let skipped = finding("namePauses", in: card(missing))
    try expect(skipped?.status == .notJudged && skipped?.said.contains("not found") == true, "Not judged, with its reason: \(skipped?.said ?? "")")

    // Without the sound to go by, no pause is judged.
    var flat = run().input(script: script, fills: casey)
    flat.voice = .everything(duration: flat.duration)
    try expect(finding("namePauses", in: card(CoachingAnalyser.report(for: flat))) == nil, "No contrast between voice and room, no row")
}

func testCoachingNameRowsDoNotKeepTheName() throws {
    // The sentences keep their first words and the pauses the words beside
    // them, as in build 0.37, so the name can sit there. The name rows add
    // nothing of their own: only what the placeholder was called.
    let script = CaptionText.scriptWords(from: scriptText())
    let report = CoachingAnalyser.report(for: run().input(script: script, fills: casey))
    let names = try String(data: JSONEncoder().encode(report.names), encoding: .utf8) ?? ""
    try expect(!names.contains("Casey"), "The name rows hold no name: \(names)")
    let decoded = try JSONDecoder().decode(CoachingReport.self, from: JSONEncoder().encode(report))
    try expect(decoded == report, "The report reads back as it was")
    let rows = card(report).findings.filter { $0.id == "namePauses" || $0.id == "keyLine" }
    try expect(rows.count == 2, "Both name rows are there: \(rows.map(\.id))")
    try expect(!rows.map { $0.said + ($0.next ?? "") }.joined().contains("Casey"), "And neither says the name")
}

func testCoachingNameInAGapLeftBlank() throws {
    // The script keeps its brackets; the name was said in the gap.
    let source = scriptText(name: "[NAME]")
    let parsed = CaptionText.script(from: source)
    try expect(parsed.placeholders.count == 1, "One gap in the script")
    let report = CoachingAnalyser.report(for: run().input(script: parsed.words, placeholders: parsed.placeholders))
    try expect(report.names.count == 1 && report.names[0].isBlank && report.names[0].wasHeard, "The gap is found: \(report.names)")
    try expect(coachingNear(report.names[0].pauseBefore ?? -1, 0.6, within: 0.011), "Its pause before: \(report.names[0].pauseBefore ?? -1)")
    let said = finding("namePauses", in: card(report))
    try expect(said?.said == "0.6 s before the fill-in, 0.5 s after." && said?.title == "Pauses round the fill-in", "Called a fill-in, not a name: \(said?.said ?? "")")

    // Left blank and not said: nothing to judge, and nothing said about it.
    let silent = CoachingAnalyser.report(for: run(saysName: false).input(script: parsed.words, placeholders: parsed.placeholders))
    try expect(finding("namePauses", in: card(silent)) == nil, "A gap that was skipped gets no row")
}

func testCoachingNameFoundInOrder() throws {
    // The same word typed twice is found at each place in turn, and a word
    // typed for the name that is also an ordinary word is not mistaken for it.
    let script = CaptionText.scriptWords(from: "Casey opened the door. Later we thanked Casey for the key.")
    let fills = [CoachingFills.Fill(label: "NAME", value: "Casey"), CoachingFills.Fill(label: "NAME", value: "Casey")]
    var run = CoachingRun()
    run.say("Casey opened the door.", perWord: 0.4, then: 0.8)
    run.say("Later we thanked", perWord: 0.4, then: 0.7)
    run.say("Casey for the key.", perWord: 0.4, then: 0.5)
    let report = CoachingAnalyser.report(for: run.input(script: script, fills: fills))
    try expect(report.names.count == 2 && report.names.allSatisfy(\.wasHeard), "Both places are found: \(report.names)")
    try expect(report.names[0].pauseBefore == nil, "The first begins the run, so there is nothing before it: \(String(describing: report.names[0].pauseBefore))")
    try expect(coachingNear(report.names[0].pauseAfter ?? -1, 0, within: 0.001), "No pause after the first, it runs into the sentence: \(report.names[0].pauseAfter ?? -1)")
    try expect(coachingNear(report.names[1].pauseBefore ?? -1, 0.7, within: 0.011), "The second has the 0.7 s before it: \(report.names[1].pauseBefore ?? -1)")
}

func testCoachingKeyLinePace() throws {
    let script = CaptionText.scriptWords(from: scriptText())

    // The line with the name read faster than the rest.
    let fast = CoachingAnalyser.report(for: run(namedPerWord: 0.22, split: false).input(script: script, fills: casey))
    let flagged = finding("keyLine", in: card(fast))
    try expect(fast.sentences.filter { $0.keyLine == CoachingSentence.KeyLine.fill }.count == 1, "One sentence is the line with the name")
    try expect(fast.sentences.filter { $0.keyLine == CoachingSentence.KeyLine.closing }.count == 1, "And the last one is the closing line")
    try expect(
        flagged?.status == .tryThis && flagged?.said == "You sped up on the line with the name: 273 against 171 for the rest.",
        "A faster line is named: \(flagged?.said ?? "")"
    )
    try expect(flagged?.next == "Slow down for the name, and say it in full.", "With one thing to try: \(flagged?.next ?? "")")
    try expect(card(fast).topThree.contains { $0.id == "keyLine" }, "It can be one of the first things to try")

    // Slower: praised, and not a thing to try.
    let slow = CoachingAnalyser.report(for: run(namedPerWord: 0.5, split: false).input(script: script, fills: casey))
    let praised = finding("keyLine", in: card(slow))
    try expect(praised?.status == .fine && praised?.said.hasSuffix("Good.") == true, "A slower line is good: \(praised?.said ?? "")")

    // A little faster is within the line.
    let near = CoachingAnalyser.report(for: run(namedPerWord: 0.33, split: false).input(script: script, fills: casey))
    try expect(finding("keyLine", in: card(near))?.status == .fine, "6 percent faster is not flagged at 1.1 times")
    var strict = CoachingThresholds()
    strict.keyLineOverOwnPace = 1.0
    try expect(finding("keyLine", in: card(near, strict))?.status == .tryThis, "It is when the line is 1.0 times")

    // The closing line is flagged with the name's, and judged by itself.
    var rushedEnd = CoachingRun()
    for sentence in opening { rushedEnd.say(sentence, perWord: 0.35, then: 0.6) }
    rushedEnd.say(named, perWord: 0.35, then: 0.6)
    rushedEnd.say(closing[0], perWord: 0.35, then: 0.6)
    rushedEnd.say(closing[1], perWord: 0.2, then: 0.6)
    let ending = finding("keyLine", in: card(CoachingAnalyser.report(for: rushedEnd.input(script: script, fills: casey))))
    try expect(ending?.said.hasPrefix("You sped up on the closing line") == true, "The closing line: \(ending?.said ?? "")")

    // Too short to judge on its own.
    let shortScript = CaptionText.scriptWords(from: (opening + ["Thank Casey now.", closing[0], "See you all."]).joined(separator: " "))
    var brief = CoachingRun()
    for sentence in opening { brief.say(sentence, perWord: 0.35, then: 0.6) }
    brief.say("Thank Casey now.", perWord: 0.2, then: 0.6)
    brief.say(closing[0], perWord: 0.35, then: 0.6)
    brief.say("See you all.", perWord: 0.2, then: 0.6)
    let briefReport = CoachingAnalyser.report(for: brief.input(script: shortScript, fills: casey))
    var eager = CoachingThresholds()
    eager.shortestRun = 5
    let unjudged = finding("keyLine", in: card(briefReport, eager))
    try expect(unjudged?.status == .notJudged, "A line under the shortest sentence is not judged: \(unjudged?.said ?? "")")
}

func testCoachingTakesWithoutANameAreUnchanged() throws {
    // No fills file and no gap in the script: the report and the card are what
    // build 0.37 made, apart from the numbers it never had.
    let script = CaptionText.scriptWords(from: scriptText())
    let report = CoachingAnalyser.report(for: run().input(script: script))
    try expect(report.names.isEmpty, "No names")
    try expect(report.sentences.contains { $0.keyLine == CoachingSentence.KeyLine.closing }, "The closing line is marked")
    let ids = card(report).findings.map(\.id)
    try expect(
        ids == ["pace", "rushed", "pauses", "hesitation", "fillers", "skipped", "changed", "readTwice"],
        "The same rows as before, no key line and no name row: \(ids)"
    )

    // With no script there is nothing to find a name in.
    let guessed = CoachingAnalyser.report(for: run().input(fills: casey))
    try expect(guessed.names.isEmpty && guessed.sentences.allSatisfy { $0.keyLine == nil }, "No script, no name and no key line")

    // A report kept before these fields existed still loads.
    let old = #"{"version":1,"wordCount":3,"pauses":[{"start":1,"length":0.5}],"sentences":[{"wordCount":3}]}"#
    let loaded = try JSONDecoder().decode(CoachingReport.self, from: Data(old.utf8))
    try expect(loaded.names.isEmpty && loaded.pauses[0].wordIndex == -1 && loaded.sentences[0].keyLine == nil, "Missing keys read as defaults")
}

func testCoachingNameThresholds() throws {
    let defaults = CoachingThresholds()
    try expect(defaults.namePauseBefore == 0.4 && defaults.namePauseAfter == 0.3 && defaults.keyLineOverOwnPace == 1.1, "The defaults")
    var wild = CoachingThresholds()
    wild.namePauseBefore = 9
    wild.namePauseAfter = -1
    wild.keyLineOverOwnPace = .nan
    let fixed = wild.clamped()
    try expect(fixed.namePauseBefore == CoachingThresholds.namePauseRange.upperBound, "A long pause is pulled in: \(fixed.namePauseBefore)")
    try expect(fixed.namePauseAfter == CoachingThresholds.namePauseRange.lowerBound, "A negative one is pulled up: \(fixed.namePauseAfter)")
    try expect(fixed.keyLineOverOwnPace == defaults.keyLineOverOwnPace, "Not a number takes the default")

    // A file kept by build 0.37 has none of the three: they take their defaults.
    let old = #"{"paceTooFast":240}"#
    let read = try JSONDecoder().decode(CoachingThresholds.self, from: Data(old.utf8))
    try expect(read.paceTooFast == 240 && read.namePauseBefore == 0.4 && read.keyLineOverOwnPace == 1.1, "An older file reads with the defaults for new keys")
    var stored = CoachingThresholds()
    stored.namePauseBefore = 0.6
    let again = try JSONDecoder().decode(CoachingThresholds.self, from: JSONEncoder().encode(stored))
    try expect(again == stored, "A changed one reads back")
}
