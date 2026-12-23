import Foundation

// Eye contact share, from made-up samples only: time, pitch, yaw, whether a face was found and whether
// the eyes were shut. No camera, no face, no model and no movie of anyone's.

private func needed<T>(_ value: T?) throws -> T {
    guard let value else { throw TestFailure.failed("A value was missing") }
    return value
}

/// `count` frames a fifth of a second apart from `start`, all looking the same way.
private func frames(
    _ count: Int, from start: Double, pitch: Double = 0, yaw: Double = 0,
    faceFound: Bool = true, blink: Bool = false, outOfRange: Bool = false, failed: Bool = false
) -> [GazeSample] {
    (0..<count).map { index in
        GazeSample(
            time: start + Double(index) * 0.2, pitch: pitch, yaw: yaw, faceFound: faceFound,
            blink: blink, outOfRange: outOfRange, failed: failed
        )
    }
}

/// 50 looking, 20 looking down, 10 with no face, 10 blinks and 10 with the head turned away: 20 seconds.
private func mixedRun() -> [GazeSample] {
    var samples = frames(50, from: 0, pitch: 3, yaw: -4)
    samples += frames(20, from: 10, pitch: -25, yaw: 2)
    samples += frames(10, from: 14, faceFound: false)
    samples += frames(10, from: 16, pitch: 40, yaw: 40, blink: true)
    samples += frames(10, from: 18, outOfRange: true)
    return samples
}

func testGazeShareCountsLookingAndNoFaceApart() throws {
    let eyes = GazeShareAnalyser.summarise(mixedRun())
    try expect(eyes.frames == 100, "Every frame is counted: \(eyes.frames)")
    try expect(eyes.noFaceFrames == 10 && eyes.blinkFrames == 10 && eyes.outOfRangeFrames == 10, "Frames are told apart: \(eyes)")
    try expect(eyes.measuredFrames == 70 && eyes.faceFrames == 80, "70 measured, 80 with a face")
    try expect(eyes.lookingFrames(within: 10) == 50, "50 looked within 10 degrees")
    let share = try needed(eyes.lookingShare(within: 10))
    try expect(abs(share - 50.0 / 80.0) < 1e-9, "The share is of the frames with a face: \(share)")
    let noFace = try needed(eyes.noFaceShare)
    try expect(abs(noFace - 10.0 / 90.0) < 1e-9, "No face is a share of the frames that count, blinks left out: \(noFace)")
    try expect(abs(eyes.faceSeconds - 16) < 1e-9, "80 frames at 5 a second is 16 seconds")
}

func testGazeShareSkipsBlinksAndFailures() throws {
    let plain = frames(40, from: 0, pitch: 2) + frames(10, from: 8, pitch: 30)
    let base = GazeShareAnalyser.summarise(plain)
    // Blinks (with angles that would count either way) and failed frames change no share.
    let withBlinks = plain + frames(30, from: 10, pitch: 1, blink: true) + frames(30, from: 16, pitch: 50, blink: true)
        + frames(20, from: 22, failed: true)
    let eyes = GazeShareAnalyser.summarise(withBlinks)
    try expect(eyes.blinkFrames == 60 && eyes.failedFrames == 20, "Blinks and failures are counted apart: \(eyes)")
    try expect(eyes.lookingShare(within: 10) == base.lookingShare(within: 10), "A blink is skipped, not counted either way")
    try expect(eyes.noFaceShare == base.noFaceShare, "A blink or a failure is not a frame with no face")
    try expect(eyes.judgedFrames == 50, "Only the frames that count are judged: \(eyes.judgedFrames)")
    let baseShare = try needed(base.lookingShare(within: 10))
    try expect(abs(baseShare - 0.8) < 1e-9, "40 of 50 looked")
}

func testGazeShareNeedsBothAnglesWithinTheThreshold() throws {
    let samples = frames(10, from: 0, pitch: 3, yaw: 3) + frames(10, from: 2, pitch: 12, yaw: 2)
        + frames(10, from: 4, pitch: 2, yaw: -12) + frames(10, from: 6, pitch: 9, yaw: -9)
    let eyes = GazeShareAnalyser.summarise(samples)
    try expect(eyes.lookingFrames(within: 10) == 20, "Pitch and yaw both have to be within: \(eyes.lookingFrames(within: 10))")
    // Exactly on the line counts as within.
    let edge = GazeShareAnalyser.summarise(frames(4, from: 0, pitch: 10, yaw: -10) + frames(4, from: 1, pitch: 10.5))
    try expect(edge.lookingFrames(within: 10) == 4, "10 degrees exactly is within 10, 10.5 is not")
    try expect(GazeShareAnalyser.summarise([]).lookingShare(within: 10) == nil, "No frames, no share")
}

func testATighterLookingWithinLowersTheShare() throws {
    var samples: [GazeSample] = []
    for (index, angle) in [1.0, 2, 4, 4, 6, 8, 9, 12, 15, 20].enumerated() {
        samples.append(GazeSample(time: Double(index) * 0.2, pitch: angle, yaw: 0, faceFound: true, blink: false))
    }
    let eyes = GazeShareAnalyser.summarise(samples)
    let shares = [20.0, 10, 8, 5, 3].compactMap { eyes.lookingShare(within: $0) }
    try expect(shares == [1.0, 0.7, 0.6, 0.4, 0.2], "The tighter, the lower: \(shares)")
    try expect(zip(shares, shares.dropFirst()).allSatisfy { $0 >= $1 }, "The share never rises as the threshold tightens")
}

func testGazeShareLeavesOutStretchesThatAreNotJudged() throws {
    let samples = frames(50, from: 0, pitch: 2) + frames(50, from: 10, pitch: 40)
    let all = GazeShareAnalyser.summarise(samples)
    let first = GazeShareAnalyser.summarise(samples, kept: CoachingKept([0...9.9]))
    try expect(all.lookingShare(within: 10) == 0.5, "Half looked over the whole run")
    try expect(first.lookingShare(within: 10) == 1 && first.frames == 50, "The part left out is not counted")
}

/// What is kept for the movie, with Locked Gaze able to run.
private func keptFile(_ movie: URL, _ folder: URL) -> GazeSamples? {
    GazeSamples.read(movieURL: movie, forRecordingAt: movie, sessionDirectory: folder, lockedGazeCanRun: true)
}

func testGazeSamplesAreKeptBesideTheMovieAndFollowIt() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LecternGazeTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let movie = folder.appendingPathComponent("CameraRecord_x.mov")
    try Data("a made-up movie".utf8).write(to: movie)
    let stamp = try needed(GazeSamples.stamp(of: movie))

    let kept = GazeSamples(
        sourceByteCount: stamp.byteCount, sourceModified: stamp.modified, sourceName: movie.lastPathComponent,
        samples: mixedRun()
    )
    try expect(keptFile(movie, folder) == nil, "Nothing is kept until it is written")
    kept.write(forRecordingAt: movie, sessionDirectory: folder)
    let url = GazeSamples.url(forRecordingAt: movie, sessionDirectory: folder)
    try expect(url.lastPathComponent == "CameraRecord_x_gaze.json", "It is named after the take: \(url.lastPathComponent)")
    let read = try needed(keptFile(movie, folder))
    try expect(read.samples.count == kept.samples.count, "Every sample comes back")
    try expect(
        GazeShareAnalyser.summarise(read.samples) == GazeShareAnalyser.summarise(kept.samples),
        "What is counted is the same after a round trip"
    )

    // Moved to raw_data with the take, it is found there; the movie changing makes it stale.
    let raw = folder.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
    try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: url, to: raw.appendingPathComponent(url.lastPathComponent))
    try expect(keptFile(movie, folder) != nil, "Found in raw_data")
    try Data("a longer made-up movie".utf8).write(to: movie)
    try expect(keptFile(movie, folder) == nil, "A changed movie is measured again")

    // A file made from another movie is not used, even with the right size and date.
    let fresh = try needed(GazeSamples.stamp(of: movie))
    GazeSamples(sourceByteCount: fresh.byteCount, sourceModified: fresh.modified, sourceName: "camera.mov", samples: [])
        .write(forRecordingAt: movie, sessionDirectory: folder)
    try expect(keptFile(movie, folder) == nil, "The movie read is named in the file")
    GazeSamples(sourceByteCount: fresh.byteCount, sourceModified: fresh.modified, sourceName: movie.lastPathComponent, samples: [])
        .write(forRecordingAt: movie, sessionDirectory: folder)
    try expect(keptFile(movie, folder) != nil, "The same movie is used")

    let empty = try JSONDecoder().decode(CoachingEyeContact.self, from: Data("{}".utf8))
    try expect(empty == CoachingEyeContact(), "A report with no eye keys reads as none")
}

private func eyeReport(_ eyes: CoachingEyeContact?, problem: String? = nil) -> CoachingReport {
    var report = CoachingReport()
    report.wordCount = 190
    report.spokenSeconds = 60
    report.eyeContact = eyes
    report.eyeContactProblem = problem
    return report
}

private func eyeFinding(_ report: CoachingReport, _ thresholds: CoachingThresholds = CoachingThresholds()) -> CoachingFinding? {
    CoachingCard.make(report: report, thresholds: thresholds).findings.first { $0.id == "eyes" }
}

func testTheEyeContactRowIsOnlyThereWhenItWasMeasured() throws {
    try expect(eyeFinding(eyeReport(nil)) == nil, "No measure, no row")
    let content = CoachingCard.make(report: eyeReport(nil), thresholds: CoachingThresholds())
    try expect(!content.notes.contains { $0.lowercased().contains("eye contact") }, "A report with nothing about eyes has no eye note")

    let reason = "Eye contact needs an Apple M2 or newer chip."
    let without = CoachingCard.make(report: eyeReport(nil, problem: reason), thresholds: CoachingThresholds())
    try expect(!without.findings.contains { $0.group == .eyes }, "With no Locked Gaze the row is left out")
    try expect(without.notes.contains { $0.contains(reason) }, "The card says why: \(without.notes)")

    let measured = CoachingCard.make(report: eyeReport(GazeShareAnalyser.summarise(mixedRun())), thresholds: CoachingThresholds())
    try expect(measured.notes.contains { $0.contains("turned well away") }, "The note says a turned head counts as not looking")
    try expect(!measured.notes.contains { $0.contains("is not on this card") }, "No reason when it was measured")
}

func testTheEyeContactRowSaysTryOrFineAndIsRejudged() throws {
    let eyes = GazeShareAnalyser.summarise(mixedRun())
    // 50 of 80 frames with a face looked: 62.5 percent, no face in 11 percent of what counts.
    let fine = try needed(eyeFinding(eyeReport(eyes)))
    try expect(fine.status == .fine && fine.next == nil, "63 percent is fine against 60: \(fine)")
    try expect(fine.said.contains("63%") && fine.said.contains("No face was found in 11%"), "It says the share and the no face share: \(fine.said)")

    var stricter = CoachingThresholds()
    stricter.lookingShareFrom = 0.8
    let tryThis = try needed(eyeFinding(eyeReport(eyes), stricter))
    try expect(tryThis.status == .tryThis && tryThis.next != nil && tryThis.strength > 0, "A higher bar makes it a thing to try")
    try expect(CoachingCard.make(report: eyeReport(eyes), thresholds: stricter).topThree.contains { $0.id == "eyes" }, "It joins the things to try")

    var tighter = CoachingThresholds()
    tighter.lookingWithinDegrees = 3
    let tight = try needed(eyeFinding(eyeReport(eyes), tighter))
    try expect(tight.status == .tryThis && tight.said.contains("within 3 degrees"), "A tighter angle re-judges the same report: \(tight.said)")
}

func testTheEyeContactRowIsNotJudgedWithTooLittleFace() throws {
    let faceless = GazeShareAnalyser.summarise(frames(30, from: 0, pitch: 1) + frames(70, from: 6, faceFound: false))
    let row = try needed(eyeFinding(eyeReport(faceless)))
    try expect(row.status == .notJudged && row.said.contains("70%"), "No face in most of the run is not judged: \(row.said)")
    let brief = GazeShareAnalyser.summarise(frames(10, from: 0, pitch: 1))
    let short = try needed(eyeFinding(eyeReport(brief)))
    try expect(short.status == .notJudged, "Two seconds of face is too little: \(short.said)")
}

func testEyeContactIsCompared() throws {
    let thresholds = CoachingThresholds()
    let before = eyeReport(GazeShareAnalyser.summarise(frames(40, from: 0, pitch: 2) + frames(60, from: 8, pitch: 30)))
    let now = eyeReport(GazeShareAnalyser.summarise(frames(70, from: 0, pitch: 2) + frames(30, from: 14, pitch: 30)))
    let rows = PracticeComparison.rows(earlier: [before], current: now, thresholds: thresholds)
    let row = try needed(rows.first { $0.id == "eyes" })
    try expect(row.values == ["40", "70"] && row.direction == .better, "40 percent up to 70 percent is better: \(row.values) \(row.direction)")
    let none = PracticeComparison.rows(earlier: [eyeReport(nil)], current: now, thresholds: thresholds)
    try expect(!none.contains { $0.id == "eyes" }, "A run that was not measured has no eye row")
}

func testTheLookingThresholdsHaveRangesAndDefaults() throws {
    let defaults = CoachingThresholds()
    try expect(defaults.lookingWithinDegrees == 10 && defaults.lookingShareFrom == 0.6, "Defaults: 10 degrees and 60 percent")
    var wild = defaults
    wild.lookingWithinDegrees = 400
    wild.lookingShareFrom = -2
    var fixed = wild.clamped()
    try expect(fixed.lookingWithinDegrees == 30 && fixed.lookingShareFrom == 0.2, "Pulled into range: \(fixed)")
    wild.lookingWithinDegrees = 0
    wild.lookingShareFrom = 7
    fixed = wild.clamped()
    try expect(fixed.lookingWithinDegrees == 3 && fixed.lookingShareFrom == 0.95, "Pulled into range at the other end: \(fixed)")
    wild.lookingWithinDegrees = 7.4
    try expect(wild.clamped().lookingWithinDegrees == 7, "Counted in whole degrees")
    wild.lookingWithinDegrees = .nan
    try expect(wild.clamped().lookingWithinDegrees == 10, "Not a number takes the default")

    // A file from before the keys existed reads with the defaults, and Reset takes the key away.
    let old = try JSONDecoder().decode(CoachingThresholds.self, from: Data(#"{"paceTooFast":240}"#.utf8))
    try expect(old.lookingWithinDegrees == 10 && old.lookingShareFrom == 0.6, "Missing keys take the defaults")
    let memory = MemoryPreferenceStore()
    var changed = CoachingThresholds()
    changed.lookingWithinDegrees = 6
    CoachingThresholdStore(store: memory).remember(changed)
    try expect(CoachingThresholdStore(store: memory).thresholds.lookingWithinDegrees == 6, "A changed value is kept")
    CoachingThresholdStore(store: memory).reset()
    try expect(CoachingThresholdStore(store: memory).thresholds == defaults, "Reset puts the defaults back")
    try expect(memory.data(forKey: CoachingThresholdStore.key) == nil, "Reset takes the key away")
}

func testEyeContactLeavesNoTraceWhenUnused() throws {
    // A report with no eye contact encodes with no eye keys, and no file is made by counting.
    let encoder = JSONEncoder()
    let data = try encoder.encode(CoachingReport())
    let json = String(data: data, encoding: .utf8) ?? ""
    try expect(!json.contains("eyeContact"), "A report that was never measured says nothing about eyes: \(json)")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LecternGazeTests-\(UUID().uuidString)", isDirectory: true)
    _ = GazeShareAnalyser.summarise(mixedRun())
    _ = CoachingCard.make(report: eyeReport(nil), thresholds: CoachingThresholds())
    try expect(!FileManager.default.fileExists(atPath: folder.path), "Counting and judging write nothing")
    // Nothing is written for a recording that has gone.
    let gone = folder.appendingPathComponent("gone.mov")
    GazeSamples(sourceByteCount: 1, sourceModified: Date(), sourceName: "gone.mov", samples: []).write(forRecordingAt: gone, sessionDirectory: folder)
    try expect(!FileManager.default.fileExists(atPath: folder.path), "A missing recording gets no file")
}
