import Foundation

// Coaching made prominent: the two settings, what the Things to try strip and the summary say from a fixed
// report, and that nothing is shown when no card can be made. Made-up speech and made-up face angles only.

private let prominenceRadians = Double.pi / 180

/// A fast run with short pauses, so that the card has several things to try. 12 sentences of 10 words at 0.2 s a word.
private func fastReport(eyes: CoachingEyeContact? = nil, problem: String? = nil) -> CoachingReport {
    var report = CoachingAnalyser.report(for: coachingRun(sentences: 12, perWord: 0.2, pause: 0.1).input())
    report.eyeContact = eyes
    report.eyeContactProblem = problem
    return report
}

/// `count` frames a fifth of a second apart, the head the same way, as the head pose reader reports them.
private func prominenceFrames(_ count: Int, yaw: Double, pitch: Double, faceFound: Bool = true) -> [GazeSample] {
    (0..<count).map { index in
        HeadPoseObservation(
            time: Double(index) * 0.2, faceFound: faceFound,
            yaw: faceFound ? yaw * prominenceRadians : nil, pitch: faceFound ? pitch * prominenceRadians : nil
        ).sample
    }
}

private func findingFor(
    _ id: String, _ status: CoachingFinding.Status, strength: Double, next: String? = "Try \(UUID().uuidString.prefix(4))"
) -> CoachingFinding {
    CoachingFinding(
        id: id, group: .pace, status: status, title: id, said: "said \(id)", next: next, strength: strength
    )
}

// MARK: Settings

func testCoachingProminenceSettingsAreOnToStartWith() throws {
    let defaults = CoachingProminence()
    try expect(defaults.opensReviewOnCoaching, "Open Review on Coaching is on by default")
    try expect(defaults.showsSummaryAfterEachTake, "Show a coaching summary after each take is on by default")
    let memory = MemoryPreferenceStore()
    let store = CoachingProminenceStore(store: memory)
    try expect(store.settings == CoachingProminence(), "An empty store reads as both on")
    try expect(CoachingProminenceStore.settings(from: Data("not json".utf8)) == CoachingProminence(), "Data that cannot be read is the defaults")
    // A stored file that lacks a key reads that key as on.
    let partial = Data(#"{"opensReviewOnCoaching":false}"#.utf8)
    let read = CoachingProminenceStore.settings(from: partial)
    try expect(!read.opensReviewOnCoaching && read.showsSummaryAfterEachTake, "A missing key reads as its default")
}

func testCoachingProminenceSettingsAreKeptAndResetPutsThemBack() throws {
    let memory = MemoryPreferenceStore()
    let store = CoachingProminenceStore(store: memory)
    store.remember(CoachingProminence(opensReviewOnCoaching: false, showsSummaryAfterEachTake: true))
    try expect(!store.settings.opensReviewOnCoaching && store.settings.showsSummaryAfterEachTake, "Each switch is kept on its own")
    store.remember(.off)
    try expect(store.settings == .off, "Both can be off")
    try expect(memory.data(forKey: CoachingProminenceStore.key) != nil, "A change from the defaults is written")

    store.reset()
    try expect(store.settings == CoachingProminence(), "Reset to defaults puts both back on")
    try expect(memory.data(forKey: CoachingProminenceStore.key) == nil, "Reset leaves no trace")

    store.remember(CoachingProminence())
    try expect(memory.data(forKey: CoachingProminenceStore.key) == nil, "The defaults are not written")
}

func testCoachingProminenceDoesNotTouchTheThresholdsOrPracticeSettings() throws {
    let memory = MemoryPreferenceStore()
    CoachingProminenceStore(store: memory).remember(.off)
    try expect(memory.data(forKey: CoachingThresholdStore.key) == nil, "The thresholds are not written")
    try expect(memory.data(forKey: PracticeSettingsStore.key) == nil, "The practice settings are not written")
    CoachingProminenceStore(store: memory).reset()
    try expect(CoachingThresholdStore(store: memory).thresholds == CoachingThresholds(), "The thresholds are as they were")
}

// MARK: Whether a card can be made

func testCoachingReadinessNeedsSoundAndWords() throws {
    try expect(
        CoachingReadiness.of(hasSound: true, hasWords: true, isFindingWords: false) == .ready,
        "Words known: a card can be made"
    )
    try expect(
        CoachingReadiness.of(hasSound: true, hasWords: false, isFindingWords: true) == .listening,
        "Words being listened for: a card may follow"
    )
    try expect(
        CoachingReadiness.of(hasSound: true, hasWords: false, isFindingWords: false) == .unavailable,
        "No model, or a take with no words: no card"
    )
    try expect(
        CoachingReadiness.of(hasSound: false, hasWords: true, isFindingWords: true) == .unavailable,
        "A take with no sound: no card, whatever else is said"
    )
    try expect(!CoachingReadiness.unavailable.canMakeACard && CoachingReadiness.listening.canMakeACard, "Only unavailable says no")
}

func testNothingIsShownWhenNoCardCanBeMade() throws {
    for settings in [CoachingProminence(), CoachingProminence(opensReviewOnCoaching: true, showsSummaryAfterEachTake: true), .off] {
        for due in [true, false] {
            let plan = CoachingReviewPlan.make(settings: settings, readiness: .unavailable, summaryDue: due)
            try expect(plan == .nothing && !plan.showsAnything, "No card, nothing new: \(settings), due \(due)")
        }
    }
}

func testBothSettingsOffShowNothingEvenWithACard() throws {
    for readiness in [CoachingReadiness.ready, .listening] {
        let plan = CoachingReviewPlan.make(settings: .off, readiness: readiness, summaryDue: true)
        try expect(plan == .nothing, "Both off: Review as before, \(readiness)")
    }
}

func testReviewOpensOnCoachingWithTheStripWhenACardCanBeMade() throws {
    for readiness in [CoachingReadiness.ready, .listening] {
        let plan = CoachingReviewPlan.make(settings: CoachingProminence(), readiness: readiness, summaryDue: false)
        try expect(plan.leadsInspector && plan.showsStrip, "Coaching first and the strip: \(readiness)")
        try expect(!plan.showsSummary, "No summary for a take opened from the list")
    }
    let switchedOff = CoachingReviewPlan.make(
        settings: CoachingProminence(opensReviewOnCoaching: false, showsSummaryAfterEachTake: true),
        readiness: .ready, summaryDue: false
    )
    try expect(switchedOff == .nothing, "Open Review on Coaching off: no strip and no first place")
}

func testTheSummaryShowsOnlyAfterAStopUntilItIsDismissed() throws {
    let settings = CoachingProminence()
    try expect(
        CoachingReviewPlan.make(settings: settings, readiness: .ready, summaryDue: true).showsSummary,
        "After a stop, with a card, the summary shows"
    )
    try expect(
        !CoachingReviewPlan.make(settings: settings, readiness: .ready, summaryDue: false).showsSummary,
        "Dismissed, or not opened by a stop: it does not"
    )
    let summaryOnly = CoachingReviewPlan.make(
        settings: CoachingProminence(opensReviewOnCoaching: false, showsSummaryAfterEachTake: true),
        readiness: .ready, summaryDue: true
    )
    try expect(summaryOnly.showsSummary && !summaryOnly.showsStrip && !summaryOnly.leadsInspector, "The summary needs only its own setting")
    let off = CoachingReviewPlan.make(
        settings: CoachingProminence(opensReviewOnCoaching: true, showsSummaryAfterEachTake: false),
        readiness: .ready, summaryDue: true
    )
    try expect(!off.showsSummary && off.showsStrip, "Summary off: the strip still shows")
}

func testTheSummaryAfterAStraightExportNeedsItsSettingAndTheEnglishModel() throws {
    let on = CoachingProminence()
    try expect(on.summaryAfterStraightExport(usesEnglishModel: true), "On, with the English model: shown from the start of the export")
    try expect(!on.summaryAfterStraightExport(usesEnglishModel: false), "No English model for this take, no card: nothing appears")
    let off = CoachingProminence(opensReviewOnCoaching: true, showsSummaryAfterEachTake: false)
    try expect(!off.summaryAfterStraightExport(usesEnglishModel: true), "Summary off: Stop and the export are as they were")
    try expect(!CoachingProminence.off.summaryAfterStraightExport(usesEnglishModel: true), "Both off: as they were")
}

func testATakeIsFoundWhereTheExportLeftItForTheSummary() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LecternProminence-\(UUID().uuidString)", isDirectory: true)
    let rawData = folder.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
    try FileManager.default.createDirectory(at: rawData, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let before = folder.appendingPathComponent("CameraRecord_1.mov")
    let take = CapturedRecordingOutput(outputURL: before, cameraURL: nil, overlayMetadataURL: nil)

    try expect(take.foundAfterExport() == nil, "A take that is nowhere is not found")
    try Data("x".utf8).write(to: before)
    try expect(take.foundAfterExport()?.outputURL == before, "Before the export tidies it, it is where it was recorded")
    try FileManager.default.moveItem(at: before, to: rawData.appendingPathComponent("CameraRecord_1.mov"))
    let after = try unwrap(take.foundAfterExport())
    try expect(after.outputURL.deletingLastPathComponent().lastPathComponent == RecordingArtifactOrganizer.rawDataDirectoryName, "After it, in raw_data")
    try expect(after.sessionDirectory.standardizedFileURL == folder.standardizedFileURL, "Its folder is still the take's folder")
}

// MARK: The strip

func testTheStripChoosesTheThreeThingsFurthestPastTheirThresholds() throws {
    var content = CoachingCardContent()
    content.findings = [
        findingFor("fine", .fine, strength: 9, next: "Never shown"),
        findingFor("small", .tryThis, strength: 0.1, next: "Fourth"),
        findingFor("big", .tryThis, strength: 2.0, next: "First"),
        findingFor("notJudged", .notJudged, strength: 5, next: "Not shown either"),
        findingFor("middle", .tryThis, strength: 0.5, next: "Second"),
        findingFor("low", .tryThis, strength: 0.3, next: "Third")
    ]
    let strip = CoachingStrip.make(content: content)
    try expect(strip == .lines(["First", "Second", "Third"]), "The three furthest past, most first, and no fine or unjudged row: \(strip)")
    try expect(CoachingStrip.tryLines(content, limit: 2) == ["First", "Second"], "A smaller limit takes the top of the same list")
}

func testTheStripUsesWhatWasMeasuredWhenARowHasNoTryLine() throws {
    var content = CoachingCardContent()
    content.findings = [findingFor("odd", .tryThis, strength: 1, next: nil)]
    try expect(CoachingStrip.make(content: content) == .lines(["said odd"]), "Without a Try line the finding's own sentence stands in")
}

func testTheStripFromAFixedReportMatchesTheCard() throws {
    let report = fastReport()
    let thresholds = CoachingThresholds()
    let content = CoachingCard.make(report: report, thresholds: thresholds)
    let expected = content.topThree.map { $0.next ?? $0.said }
    try expect(!expected.isEmpty && expected.count <= 3, "A fast run with short pauses has something to try, and no more than three: \(expected)")
    guard case .lines(let lines) = CoachingStrip.make(content: content) else {
        throw TestFailure.failed("The strip should have lines")
    }
    try expect(lines == expected, "The strip says what the card's first things to try say")
    try expect(lines.allSatisfy { !$0.contains("\n") && !$0.isEmpty }, "Each is one line of text")
}

func testTheStripSaysSoWhenNothingStoodOutOrTheTakeCannotBeJudged() throws {
    var calm = CoachingCardContent()
    calm.findings = [findingFor("fine", .fine, strength: 0)]
    try expect(CoachingStrip.make(content: calm) == .nothingToTry, "All fine: nothing to try")

    var empty = CoachingReport()
    empty.wordCount = 1
    let content = CoachingCard.make(report: empty, thresholds: CoachingThresholds())
    guard case .notJudged(let reason) = CoachingStrip.make(content: content) else {
        throw TestFailure.failed("A take with no words cannot be judged")
    }
    try expect(!reason.isEmpty, "It says why")
}

// MARK: The summary

func testTheSummaryHasPaceAndPausesAndTheTopTwoThingsToTry() throws {
    let report = fastReport()
    let thresholds = CoachingThresholds()
    let content = CoachingCard.make(report: report, thresholds: thresholds)
    let summary = CoachingSummary.make(report: report, thresholds: thresholds)

    try expect(summary.notJudgedReason == nil, "A run with words is judged")
    try expect(summary.rows.map(\.title) == ["Pace", "Pauses"], "Pace, then pauses, and no eye row with no eyes measured: \(summary.rows.map(\.title))")
    let pace = try unwrap(content.findings.first { $0.id == "pace" })
    let pauses = try unwrap(content.findings.first { $0.id == "pauses" })
    try expect(summary.rows[0].text == pace.said && summary.rows[0].status == pace.status, "The pace row is the card's pace line")
    try expect(summary.rows[1].text == pauses.said && summary.rows[1].status == pauses.status, "The pauses row is the card's pauses line")
    try expect(summary.rows[0].status == .tryThis, "These made-up words are fast: \(summary.rows[0])")
    try expect(summary.tryLines == Array(content.topThree.prefix(2).map { $0.next ?? $0.said }), "The top two things to try: \(summary.tryLines)")
    try expect(summary.tryLines.count == 2, "Two lines of it")
}

func testTheSummaryAddsEyeContactOnlyWhenItWasMeasuredAndJudged() throws {
    let thresholds = CoachingThresholds()
    // 100 of 120 frames within the head angle: 83% of the time the face was found.
    let samples = prominenceFrames(100, yaw: 3, pitch: 2) + prominenceFrames(20, yaw: 40, pitch: 0)
    let eyes = GazeShareAnalyser.summarise(samples, method: .visionHead)
    let with = CoachingSummary.make(report: fastReport(eyes: eyes), thresholds: thresholds)
    try expect(with.rows.map(\.title) == ["Pace", "Pauses", "Facing the lens"], "The head row follows pauses: \(with.rows.map(\.title))")
    let row = try unwrap(with.rows.last)
    try expect(row.text.contains("83%") && row.text.contains("head, not the eyes"), "It gives the share and says it is the head: \(row.text)")
    try expect(row.status == .fine, "83% is past the share the row should reach")

    var lockedGaze = GazeShareAnalyser.summarise(samples, method: .lockedGaze)
    lockedGaze.method = .lockedGaze
    let gaze = CoachingSummary.make(report: fastReport(eyes: lockedGaze), thresholds: thresholds)
    try expect(gaze.rows.last?.title == "Eye contact", "Locked Gaze's row is Eye contact")

    // Not measured, and measured with no face to judge: no row.
    try expect(
        CoachingSummary.make(report: fastReport(problem: "No camera."), thresholds: thresholds).rows.map(\.title) == ["Pace", "Pauses"],
        "Eye contact that could not be measured has no row"
    )
    let nobody = GazeShareAnalyser.summarise(prominenceFrames(100, yaw: 0, pitch: 0, faceFound: false), method: .visionHead)
    try expect(
        CoachingSummary.make(report: fastReport(eyes: nobody), thresholds: thresholds).rows.map(\.title) == ["Pace", "Pauses"],
        "No face in the picture: not judged, so no row"
    )
}

func testTheSummaryOfATakeThatCannotBeJudgedSaysWhy() throws {
    var report = CoachingReport()
    report.wordCount = 1
    let summary = CoachingSummary.make(report: report, thresholds: CoachingThresholds())
    try expect(summary.notJudgedReason != nil && summary.rows.isEmpty && summary.tryLines.isEmpty, "A reason and nothing else")
}

func testTheSummaryAndStripFollowAChangedThreshold() throws {
    let report = fastReport()
    var strict = CoachingThresholds()
    strict.paceTooFast = CoachingThresholds.paceTooFastRange.upperBound
    strict.sentenceRushedAt = CoachingThresholds.sentenceRushedRange.upperBound
    let usual = CoachingSummary.make(report: report, thresholds: CoachingThresholds())
    let lenient = CoachingSummary.make(report: report, thresholds: strict)
    try expect(usual.rows.first?.status == .tryThis, "Fast at the usual limit")
    try expect(lenient.rows.first?.status != .tryThis, "Not flagged at the highest limit: the numbers are judged again, not remeasured")
}

func testTheStripAndSummaryWriteNothing() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LecternProminence-\(UUID().uuidString)", isDirectory: true)
    let report = fastReport()
    _ = CoachingStrip.make(content: CoachingCard.make(report: report, thresholds: CoachingThresholds()))
    _ = CoachingSummary.make(report: report, thresholds: CoachingThresholds())
    _ = CoachingReviewPlan.make(settings: CoachingProminence(), readiness: .ready, summaryDue: true)
    try expect(!FileManager.default.fileExists(atPath: folder.path), "Choosing what to show makes no file")
}

private func unwrap<T>(_ value: T?) throws -> T {
    guard let value else { throw TestFailure.failed("A value was missing") }
    return value
}
