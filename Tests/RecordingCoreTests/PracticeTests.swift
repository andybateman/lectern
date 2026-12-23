import Foundation

// Practice mode: where Record's output goes back to, what the store keeps and
// deletes, and the comparison. Everything uses made-up reports and a temporary
// folder; nothing opens a camera, a permission or the real Library.

// MARK: - Putting Record's output back

/// A stand-in for the recorder's three settings, moved by a practice run the way
/// `RecordingController.recordPractice` moves them.
private struct RecorderSettings: Equatable {
    var directory: URL
    var sessionName: String
    var mode: String
}

private struct PracticeHarness {
    var recorder: RecorderSettings
    var guarding = PracticeOutputGuard<String>()

    /// What `recordPractice` does before the recording starts.
    mutating func startPractice(into folder: URL, named name: String) {
        _ = guarding.begin(directory: recorder.directory, sessionName: recorder.sessionName, mode: recorder.mode)
        recorder.directory = folder
        recorder.sessionName = name
        recorder.mode = "cameraOnly"
    }

    /// What `endPracticeRun` does.
    mutating func end() {
        guard let saved = guarding.end() else { return }
        recorder.directory = saved.directory
        recorder.sessionName = saved.sessionName
        recorder.mode = saved.mode
    }
}

private func practiceFolder() -> URL {
    URL(fileURLWithPath: "/tmp/practice-test/Practice/page-1")
}

private func recordHasItsOwn() -> RecorderSettings {
    RecorderSettings(
        directory: URL(fileURLWithPath: "/tmp/practice-test/Project"),
        sessionName: "Project - Page",
        mode: "fullScreen"
    )
}

func testPracticeRestoresRecordsOutputWhenARunFinishes() throws {
    var harness = PracticeHarness(recorder: recordHasItsOwn())
    harness.startPractice(into: practiceFolder(), named: "run-1")
    try expect(harness.recorder.directory == practiceFolder(), "The run writes to the practice folder while it lasts")
    try expect(harness.recorder.mode == "cameraOnly", "The run is camera only whatever Record had")
    harness.end()
    try expect(harness.recorder == recordHasItsOwn(), "After the run Record has the folder, name and mode it had")
}

func testPracticeRestoresRecordsOutputWhenARunFailsToStart() throws {
    // A start that fails (no camera permission, say) ends the run at once.
    var harness = PracticeHarness(recorder: recordHasItsOwn())
    harness.startPractice(into: practiceFolder(), named: "run-1")
    harness.end()
    try expect(harness.recorder == recordHasItsOwn(), "A run that never started leaves Record as it was")
    try expect(!harness.guarding.isActive, "No run is left active")
}

func testPracticeRestoresRecordsOutputWhenARunIsGivenUp() throws {
    // Given up before it stopped cleanly: taking the recording ends the run, and the stop path may have too.
    var harness = PracticeHarness(recorder: recordHasItsOwn())
    harness.startPractice(into: practiceFolder(), named: "run-1")
    harness.end()
    harness.end()
    try expect(harness.recorder == recordHasItsOwn(), "Ending twice restores once and changes nothing the second time")
}

func testPracticeGuardKeepsTheFirstSavedValuesWhenBegunTwice() throws {
    var guarding = PracticeOutputGuard<String>()
    let record = recordHasItsOwn()
    try expect(guarding.begin(directory: record.directory, sessionName: record.sessionName, mode: record.mode), "The first begin is taken")
    // A second begin while the run is active sees the practice folder as "current"; it must not keep it.
    let second = guarding.begin(directory: practiceFolder(), sessionName: "run-1", mode: "cameraOnly")
    try expect(!second, "A second begin is refused")
    let saved = guarding.end()
    try expect(saved?.directory == record.directory, "What is put back is what Record had, not the practice folder")
    try expect(saved?.sessionName == record.sessionName, "The session name put back is Record's")
    try expect(saved?.mode == record.mode, "The mode put back is Record's")
}

func testPracticeGuardEndWithoutBeginDoesNothing() throws {
    var guarding = PracticeOutputGuard<String>()
    try expect(guarding.end() == nil, "Ending a run that never began gives nothing to restore")
    try expect(!guarding.isActive, "It is not active")

    var harness = PracticeHarness(recorder: recordHasItsOwn())
    harness.end()
    try expect(harness.recorder == recordHasItsOwn(), "An end with no begin leaves Record untouched")
}

func testPracticeLeavesRecordUsableForTheNextRun() throws {
    // Practice, record, practice: each practice run puts back what the recording before it left.
    var harness = PracticeHarness(recorder: recordHasItsOwn())
    harness.startPractice(into: practiceFolder(), named: "run-1")
    harness.end()
    harness.recorder.directory = URL(fileURLWithPath: "/tmp/practice-test/Other")
    harness.recorder.sessionName = "Other - Page"
    let afterRecord = harness.recorder
    harness.startPractice(into: practiceFolder(), named: "run-2")
    harness.end()
    try expect(harness.recorder == afterRecord, "The second run restores what Record had after the first take")
}

// MARK: - The store

private func temporaryPracticeFolder() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("LecternPracticeTests-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("Practice", isDirectory: true)
}

private func removeTemporary(_ base: URL) {
    try? FileManager.default.removeItem(at: base.deletingLastPathComponent())
}

private func reportWith(words: Int, seconds: Double) -> CoachingReport {
    var report = CoachingReport()
    report.wordCount = words
    report.spokenSeconds = seconds
    return report
}

/// Makes a run folder with a movie in it, as the recorder would have.
@discardableResult
private func makeRun(_ store: PracticeStore, page: String, run: String) throws -> URL {
    let folder = store.runFolder(page: page, run: run)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("movie".utf8).write(to: folder.appendingPathComponent("CameraRecord_x.mov"))
    try Data("{}".utf8).write(to: folder.appendingPathComponent("CameraRecord_x_analysis.json"))
    return folder
}

private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
}

private func saveRun(
    _ store: PracticeStore,
    page: String = "page-1",
    run: String,
    date: Date,
    settings: PracticeSettings = PracticeSettings(),
    words: Int = 180
) throws -> [PracticeRunRecord] {
    try makeRun(store, page: page, run: run)
    let record = PracticeRunRecord(id: run, date: date, scriptHash: "abc", report: reportWith(words: words, seconds: 60))
    return try store.save(record, page: page, videoName: "CameraRecord_x.mov", settings: settings)
}

func testPracticeStoreMakesNoFolderUntilARunIsSaved() throws {
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    var store = PracticeStore(baseURL: base)
    store.now = { Date(timeIntervalSince1970: 1_800_000_000) }

    try expect(!exists(base), "A store that has not saved anything has no folder")
    try expect(store.runs(forPage: "page-1").isEmpty, "Reading a page with no runs gives none")
    store.cleanUp(settings: PracticeSettings())
    store.removeEmptyFolders()
    store.deleteAll()
    _ = store.pageFolder(for: "page-1")
    _ = store.videoURL(for: PracticeRunRecord(id: "a", date: Date(), scriptHash: "", report: CoachingReport()), page: "page-1")
    try expect(!exists(base), "Reading, cleaning up, deleting and working out paths make no folder")
    try expect(!exists(base.deletingLastPathComponent()), "Nor does anything above it")

    _ = try saveRun(store, run: "run-1", date: store.now())
    try expect(exists(base), "Saving a run makes the folder")
    try expect(exists(store.pageFolder(for: "page-1").appendingPathComponent("runs.json")), "And the page's list")
}

func testPracticeStoreKeepsTheLastFiveRunsAndOnlyTheNewestVideo() throws {
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var store = PracticeStore(baseURL: base)

    var kept: [PracticeRunRecord] = []
    for index in 1...7 {
        store.now = { start.addingTimeInterval(Double(index) * 3600) }
        kept = try saveRun(store, run: "run-\(index)", date: store.now(), words: 170 + index)
    }
    try expect(kept.map(\.id) == ["run-3", "run-4", "run-5", "run-6", "run-7"], "The last five reports stay, oldest first")
    try expect(store.runs(forPage: "page-1").map(\.id) == kept.map(\.id), "They read back the same")
    try expect(kept.filter(\.hasVideo).map(\.id) == ["run-7"], "Only the newest run still has its video")
    for index in 1...6 {
        try expect(!exists(store.runFolder(page: "page-1", run: "run-\(index)")), "The folder of run \(index) is gone")
    }
    try expect(exists(store.runFolder(page: "page-1", run: "run-7")), "The newest run's folder is kept")
    try expect(store.videoURL(for: kept[4], page: "page-1") != nil, "Its video can be found to watch")
    try expect(store.videoURL(for: kept[3], page: "page-1") == nil, "An older run has no video to watch")
}

func testPracticeStoreSettingsChangeWhatIsKept() throws {
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var store = PracticeStore(baseURL: base)
    var settings = PracticeSettings()
    settings.runsPerPage = 2

    var kept: [PracticeRunRecord] = []
    for index in 1...4 {
        store.now = { start.addingTimeInterval(Double(index) * 3600) }
        kept = try saveRun(store, run: "run-\(index)", date: store.now(), settings: settings)
    }
    try expect(kept.map(\.id) == ["run-3", "run-4"], "Two runs per page keeps two")

    // Video off: the run's folder goes as soon as its report is kept.
    settings.keepLastVideo = false
    store.now = { start.addingTimeInterval(5 * 3600) }
    kept = try saveRun(store, run: "run-5", date: store.now(), settings: settings)
    try expect(kept.map(\.id) == ["run-4", "run-5"], "The report is kept")
    try expect(kept.allSatisfy { !$0.hasVideo }, "No run has a video")
    try expect(!exists(store.runFolder(page: "page-1", run: "run-5")), "The run's folder is deleted at once")
    try expect(!exists(store.runFolder(page: "page-1", run: "run-4")), "The earlier video goes too")
}

func testPracticeStorePrunesByAge() throws {
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    let day = 24.0 * 3600
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var store = PracticeStore(baseURL: base)

    store.now = { start }
    _ = try saveRun(store, run: "old", date: start)
    store.now = { start.addingTimeInterval(50 * day) }
    _ = try saveRun(store, run: "middle", date: store.now())
    store.now = { start.addingTimeInterval(100 * day) }
    let kept = try saveRun(store, run: "new", date: store.now())
    try expect(kept.map(\.id) == ["middle", "new"], "A report over 90 days old is deleted when the next is saved")

    // Clean-up does the same with no new run, and never deletes the newest.
    store.now = { start.addingTimeInterval(400 * day) }
    store.cleanUp(settings: PracticeSettings())
    try expect(store.runs(forPage: "page-1").map(\.id) == ["new"], "Clean-up keeps the newest report whatever its age")
}

func testPracticeStoreCleanUpRemovesOrphansButNotNewRuns() throws {
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var store = PracticeStore(baseURL: base)
    store.now = { start }
    _ = try saveRun(store, run: "kept", date: start)

    // A run the app quit in the middle of, and one made a moment ago.
    let orphan = try makeRun(store, page: "page-1", run: "orphan")
    let fresh = try makeRun(store, page: "page-1", run: "fresh")
    let old = start.addingTimeInterval(-3 * 86400)
    try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: orphan.path)
    store.now = { start.addingTimeInterval(60) }
    try FileManager.default.setAttributes([.modificationDate: store.now()], ofItemAtPath: fresh.path)

    store.cleanUp(settings: PracticeSettings())
    try expect(!exists(orphan), "A run folder with no report, over a day old, is deleted")
    try expect(exists(fresh), "A run folder made a moment ago is left alone")
    try expect(exists(store.runFolder(page: "page-1", run: "kept")), "The kept run is untouched")
}

func testPracticeStoreRemovesEmptyFoldersOnly() throws {
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    let store = PracticeStore(baseURL: base)

    // A run that never started: its folders exist and hold nothing.
    let empty = store.runFolder(page: "page-1", run: "run-1")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    store.removeEmptyFolders()
    try expect(!exists(base), "Empty run, page and Practice folders all go")

    // One with a file in it stays.
    try makeRun(store, page: "page-1", run: "run-1")
    store.removeEmptyFolders()
    try expect(exists(store.runFolder(page: "page-1", run: "run-1")), "A folder with a recording in it stays")
}

func testPracticeStoreDeletesNothingOutsideItsFolder() throws {
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    let store = PracticeStore(baseURL: base)
    try makeRun(store, page: "page-1", run: "run-1")

    // A real take beside the Practice folder, and one in a project.
    let takes = base.deletingLastPathComponent().appendingPathComponent("Project", isDirectory: true)
    let take = takes.appendingPathComponent("Take", isDirectory: true)
    try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
    try Data("take".utf8).write(to: take.appendingPathComponent("CameraRecord_real.mov"))

    store.discardRun(at: take)
    store.discardRun(at: takes)
    store.discardRun(at: base.deletingLastPathComponent())
    store.discardRun(at: URL(fileURLWithPath: "/"))
    store.discardRun(at: base.appendingPathComponent("../Project/Take"))
    try expect(exists(take.appendingPathComponent("CameraRecord_real.mov")), "A take outside the Practice folder is never deleted")
    try expect(exists(store.runFolder(page: "page-1", run: "run-1")), "Nor is a run by asking for the folder above it")

    // Names that try to leave a folder are held to one component.
    let record = PracticeRunRecord(id: "../../Project", date: Date(), scriptHash: "", report: CoachingReport())
    _ = try store.save(record, page: "../Project", videoName: nil, settings: PracticeSettings())
    try expect(exists(take.appendingPathComponent("CameraRecord_real.mov")), "A run or page name with dots does not reach outside")

    // Delete all takes away the Practice folder, and only that.
    store.deleteAll()
    try expect(!exists(base), "Delete all removes the Practice folder")
    try expect(exists(take.appendingPathComponent("CameraRecord_real.mov")), "And leaves the take beside it")

    // A base that is shallow is never deleted, whatever it is set to. The rule is
    // tested on paths, not by asking the store to delete a real folder.
    for shallow in ["/", "/tmp", "/home", "/home/someone", "/Volumes/Disk"] {
        try expect(!PracticeStore.isDeepEnough(URL(fileURLWithPath: shallow)), "\(shallow) is too shallow to be a Practice folder")
    }
    try expect(PracticeStore.isDeepEnough(PracticeStore.defaultBaseURL), "The real Practice folder is deep enough")
    try expect(PracticeStore.isDeepEnough(base), "So is a temporary one")
}

func testPracticeStoreReadsReportsWithNewerOrMissingKeys() throws {
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    let store = PracticeStore(baseURL: base)
    let folder = store.pageFolder(for: "page-1")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let json = """
    {"version": 9, "futureKey": [1, 2],
     "runs": [
       {"id": "a", "date": "2026-12-11T01:00:00Z", "report": {"wordCount": 10, "somethingNew": true}, "extra": 1},
       {"id": "b", "date": "2026-12-11T02:00:00Z"},
       {"nonsense": true}
     ]}
    """
    try Data(json.utf8).write(to: folder.appendingPathComponent("runs.json"))
    let runs = store.runs(forPage: "page-1")
    try expect(runs.map(\.id) == ["a", "b"], "Runs with unknown keys load, and one that cannot be read is left out")
    try expect(runs[0].report.wordCount == 10, "The report loads what it knows")
    try expect(runs[1].report == CoachingReport(), "A run with no report reads as an empty one")
    try expect(runs[1].scriptHash.isEmpty && !runs[1].hasVideo, "Missing keys read as their defaults")
}

func testPracticeSettingsAreWrittenOnlyWhenChanged() throws {
    let memory = MemoryPreferenceStore()
    let store = PracticeSettingsStore(store: memory)
    try expect(store.settings == PracticeSettings(), "Nothing stored reads as the defaults")
    try expect(store.settings.keepLastVideo && store.settings.runsPerPage == 5 && store.settings.keepDays == 90, "Defaults: keep the video, 5 runs, 90 days")

    store.remember(PracticeSettings())
    try expect(memory.data(forKey: PracticeSettingsStore.key) == nil, "The defaults are not written")

    var changed = PracticeSettings()
    changed.keepLastVideo = false
    changed.runsPerPage = 99
    store.remember(changed)
    try expect(memory.data(forKey: PracticeSettingsStore.key) != nil, "A changed setting is written")
    try expect(store.settings.runsPerPage == PracticeSettings.runsPerPageRange.upperBound, "It is kept inside its range")
    try expect(!store.settings.keepLastVideo, "The video switch reads back")

    store.remember(PracticeSettings())
    try expect(memory.data(forKey: PracticeSettingsStore.key) == nil, "Back at the defaults the key is gone")

    let old = Data(#"{"keepLastVideo": false}"#.utf8)
    try expect(PracticeSettingsStore.settings(from: old).runsPerPage == 5, "A stored file with a missing key reads the default for it")
}

func testPracticePageKeysAndScriptHash() throws {
    try expect(PracticePageKey.make(pageID: "AB12-cd", fileName: "x.md", title: "T") == "AB12-cd", "The page's own ID is the key")
    let odd = PracticePageKey.make(pageID: "../../etc", fileName: nil, title: "T")
    try expect(!odd.contains("/") && !odd.contains("."), "A key is one safe folder name")
    let byFileA = PracticePageKey.make(pageID: nil, fileName: "Page One.md", title: "A")
    let byFileB = PracticePageKey.make(pageID: nil, fileName: "Page One.md", title: "B")
    try expect(byFileA == byFileB, "Without an ID the file name decides")
    let byTitleA = PracticePageKey.make(pageID: nil, fileName: nil, title: "A")
    let byTitleB = PracticePageKey.make(pageID: nil, fileName: nil, title: "B")
    try expect(byTitleA != byTitleB, "Without a file the title decides")
    try expect(PracticePageKey.make(pageID: "///", fileName: nil, title: "A").hasPrefix("title-"), "An ID with nothing usable falls back")

    let spaced = PracticeScript.hash("Thanks for  helping us.\n")
    let plain = PracticeScript.hash("thanks for helping us.")
    try expect(spaced == plain, "The hash ignores spacing and capitals")
    try expect(plain != PracticeScript.hash("Thanks for helping."), "A changed word changes it")
    let again = PracticeScript.hash("thanks for helping us.")
    try expect(plain == again, "It is the same every time")
}

func testPracticeRunNamesDoNotRepeat() throws {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let first = PracticeStore.newRunName(at: date)
    let second = PracticeStore.newRunName(at: date)
    try expect(first != second, "Two runs in one second still get different folders")
    try expect(first.hasPrefix("run-") && !first.contains("/") && first.count < 40, "A run name is one short folder name")
}

// MARK: - Comparison

private func runReport(
    words: Int, seconds: Double, rising: Int? = nil, trailing: Int? = nil, pitch: Double? = nil, fillers: Int = 0, skipped: Int = 0
) -> CoachingReport {
    var report = reportWith(words: words, seconds: seconds)
    report.fillers = (0..<fillers).map { CoachingFiller(time: Double($0), text: "um", after: "so") }
    report.hasScript = true
    report.lines = (0..<4).map { index in
        CoachingLine(index: index, opening: "x", wordCount: 6, share: index < skipped ? 0 : 1, saidInstead: "", earlierAttempts: 0)
    }
    if rising != nil || trailing != nil || pitch != nil {
        var prosody = CoachingProsody()
        prosody.pitchSpread = pitch
        prosody.endings = (0..<4).map { index in
            CoachingEnding(start: Double(index), opening: "x", isQuestion: false, change: index < (rising ?? 0) ? 2.0 : -2.0)
        }
        prosody.trailingJudged = 4
        prosody.trailing = (0..<(trailing ?? 0)).map { CoachingTrailing(start: Double($0), opening: "x", drop: 8) }
        report.prosody = prosody
    }
    return report
}

func testPracticeComparisonSaysWhichWayEachMeasureMoved() throws {
    let thresholds = CoachingThresholds()
    let earlier = [
        runReport(words: 230, seconds: 60, rising: 3, trailing: 3, pitch: 1.5, fillers: 5, skipped: 2),
        runReport(words: 215, seconds: 60, rising: 2, trailing: 2, pitch: 2.0, fillers: 4, skipped: 1)
    ]
    let now = runReport(words: 185, seconds: 60, rising: 1, trailing: 1, pitch: 3.5, fillers: 1, skipped: 0)
    let rows = PracticeComparison.rows(earlier: earlier, current: now, thresholds: thresholds)
    func row(_ id: String) -> PracticeComparisonRow? { rows.first { $0.id == id } }

    try expect(row("pace")?.values == ["230", "215", "185"], "The strip reads oldest first, then this run")
    try expect(row("pace")?.direction == .better, "Pace moved into the calm band")
    try expect(row("pace")?.change == "closer to a calm pace", "And says so in plain words")
    try expect(row("rising")?.direction == .better && row("rising")?.change == "fewer going up", "Fewer statements going up")
    try expect(row("trailing")?.direction == .better, "Fewer sentences tailing off")
    try expect(row("pitch")?.direction == .better && row("pitch")?.change == "more movement", "More pitch movement")
    try expect(row("fillers")?.direction == .better, "Fewer ums")
    try expect(row("skipped")?.direction == .better, "Fewer lines skipped")

    let worse = runReport(words: 260, seconds: 60, rising: 4, trailing: 4, pitch: 1.0, fillers: 8, skipped: 3)
    let back = PracticeComparison.rows(earlier: earlier, current: worse, thresholds: thresholds)
    try expect(back.first { $0.id == "pace" }?.direction == .worse, "Further from the band is worse")
    try expect(back.first { $0.id == "pitch" }?.change == "less movement", "Less movement is said as it is")
}

func testPracticeComparisonShowsOnlyTheLastThreeAndNothingForAFirstRun() throws {
    let thresholds = CoachingThresholds()
    let now = runReport(words: 180, seconds: 60)
    try expect(PracticeComparison.rows(earlier: [], current: now, thresholds: thresholds).isEmpty, "A first run has nothing to compare with")

    let earlier = (0..<5).map { runReport(words: 200 + $0, seconds: 60) }
    let pace = PracticeComparison.rows(earlier: earlier, current: now, thresholds: thresholds).first { $0.id == "pace" }
    try expect(pace?.values == ["202", "203", "204", "180"], "Three earlier runs and this one")
}

func testPracticeComparisonRejudgesWithTheThresholdsNow() throws {
    let earlier = [runReport(words: 200, seconds: 60)]
    let now = runReport(words: 185, seconds: 60)
    var wide = CoachingThresholds()
    wide.paceTargetLow = 150
    wide.paceTargetHigh = 210
    let normal = PracticeComparison.rows(earlier: earlier, current: now, thresholds: CoachingThresholds()).first { $0.id == "pace" }
    let loose = PracticeComparison.rows(earlier: earlier, current: now, thresholds: wide).first { $0.id == "pace" }
    try expect(normal?.direction == .better, "Against the default band, 185 is nearer than 200")
    try expect(loose?.direction == .same, "Against a wider band both are inside it, so it is about the same")
}

func testPracticeComparisonLeavesOutWhatWasNotMeasured() throws {
    let thresholds = CoachingThresholds()
    var noScript = runReport(words: 190, seconds: 60)
    noScript.hasScript = false
    let rows = PracticeComparison.rows(earlier: [noScript], current: noScript, thresholds: thresholds)
    try expect(rows.contains { $0.id == "pace" }, "Pace is compared")
    try expect(!rows.contains { $0.id == "skipped" }, "Lines skipped need a script on both")
    try expect(!rows.contains { $0.id == "pitch" }, "No pitch means no pitch row")

    let short = reportWith(words: 5, seconds: 4)
    let shortRows = PracticeComparison.rows(earlier: [short], current: short, thresholds: thresholds)
    try expect(!shortRows.contains { $0.id == "pauses" || $0.id == "fillers" }, "A run too short for a rate has no rate row")

    try expect(
        PracticeComparison.pageChanged(since: [PracticeRunRecord(id: "a", date: Date(), scriptHash: "one", report: CoachingReport())], scriptHash: "two"),
        "A changed script is noticed"
    )
    try expect(
        !PracticeComparison.pageChanged(since: [PracticeRunRecord(id: "a", date: Date(), scriptHash: "", report: CoachingReport())], scriptHash: "two"),
        "A run with no hash is not taken for a change"
    )
}

// MARK: - Unused means unchanged

func testPracticeLeavesNoTraceWhenUnused() throws {
    // Settings: nothing is written until one is changed.
    let memory = MemoryPreferenceStore()
    PracticeSettingsStore(store: memory).remember(PracticeSettings())
    try expect(memory.data(forKey: PracticeSettingsStore.key) == nil, "No practice key without a change")

    // The files that exist already encode with no mention of practice.
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let exportData = try encoder.encode(RecordingExportSettings.default)
    let exportSettings = (String(data: exportData, encoding: .utf8) ?? "").lowercased()
    try expect(!exportSettings.contains("practice"), "Export settings gain no practice field")
    let cut = RecordingEditCut(startTime: 0, endTime: 5, layoutMode: .cameraFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle, number: 1)
    let decision = RecordingEditDecision(cuts: [cut])
    let editData = try encoder.encode(decision)
    let edit = (String(data: editData, encoding: .utf8) ?? "").lowercased()
    try expect(!edit.contains("practice"), "The edit gains no practice field")
    let analysis = RecordingTakeAnalysis(
        level: .voice, sourceByteCount: 1, sourceModified: Date(timeIntervalSince1970: 0),
        voice: CaptionVoiceActivity(intervals: [], duration: 1), audioStart: 0
    )
    let analysisData = try encoder.encode(analysis)
    let analysisJSON = (String(data: analysisData, encoding: .utf8) ?? "").lowercased()
    try expect(!analysisJSON.contains("practice"), "The analysis file gains no practice field")

    // A store that is only asked questions makes nothing, whatever it is asked.
    let base = temporaryPracticeFolder()
    defer { removeTemporary(base) }
    let store = PracticeStore(baseURL: base)
    _ = store.runs(forPage: "page-1")
    store.cleanUp(settings: PracticeSettingsStore(store: memory).settings)
    try expect(!exists(base) && !exists(base.deletingLastPathComponent()), "Nothing is made in Application Support or anywhere else")
}
