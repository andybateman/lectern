import Foundation
import Vision

// The head pose fallback for the eye contact row, from made-up observations only: time, yaw, pitch and whether a
// face was found. No camera, no face, no Vision request and no movie of anyone's.

private func needed<T>(_ value: T?) throws -> T {
    guard let value else { throw TestFailure.failed("A value was missing") }
    return value
}

private let radians = Double.pi / 180

/// `count` observations a fifth of a second apart from `start`, the head turned the same way. Angles are in degrees here.
private func looks(
    _ count: Int, from start: Double, yaw: Double = 0, pitch: Double = 0, faceFound: Bool = true
) -> [HeadPoseObservation] {
    (0..<count).map { index in
        HeadPoseObservation(
            time: start + Double(index) * 0.2, faceFound: faceFound,
            yaw: faceFound ? yaw * radians : nil, pitch: faceFound ? pitch * radians : nil
        )
    }
}

private func headSamples(_ observations: [HeadPoseObservation]) -> [GazeSample] {
    observations.map(\.sample)
}

/// 50 facing, 20 with the head down, 10 with no face and 10 with the head turned to the side: 18 seconds.
private func headRun() -> [HeadPoseObservation] {
    looks(50, from: 0, yaw: 7, pitch: -6)
        + looks(20, from: 10, yaw: 2, pitch: 28)
        + looks(10, from: 14, faceFound: false)
        + looks(10, from: 16, yaw: 55, pitch: 0)
}

private func headReport(_ eyes: CoachingEyeContact?, problem: String? = nil) -> CoachingReport {
    var report = CoachingReport()
    report.wordCount = 190
    report.spokenSeconds = 60
    report.eyeContact = eyes
    report.eyeContactProblem = problem
    return report
}

private func headEyes(_ observations: [HeadPoseObservation], method: GazeMethod = .visionHead) -> CoachingEyeContact {
    GazeShareAnalyser.summarise(headSamples(observations), method: method)
}

func testHeadPoseShareCountsFacingAndNoFaceApart() throws {
    let eyes = headEyes(headRun())
    try expect(eyes.method == .visionHead, "The count says how it was measured")
    try expect(eyes.frames == 90 && eyes.noFaceFrames == 10, "Every frame is counted and the no face frames apart: \(eyes)")
    try expect(eyes.blinkFrames == 0, "Vision reports no blinks")
    try expect(eyes.faceFrames == 80, "80 frames had a face")
    try expect(eyes.lookingFrames(within: 15) == 50, "50 faced the lens within 15 degrees: \(eyes.lookingFrames(within: 15))")
    let share = try needed(eyes.lookingShare(within: 15))
    try expect(abs(share - 50.0 / 80.0) < 1e-9, "The share is of the frames with a face: \(share)")
    let noFace = try needed(eyes.noFaceShare)
    try expect(abs(noFace - 10.0 / 90.0) < 1e-9, "No face is a share of the frames: \(noFace)")
}

func testHeadPoseTurnsRadiansIntoDegreesAndUnreadableAnglesIntoNotFacing() throws {
    let sample = HeadPoseObservation(time: 1.2, faceFound: true, yaw: 20 * radians, pitch: -10 * radians).sample
    try expect(abs(sample.yaw - 20) < 1e-9 && abs(sample.pitch + 10) < 1e-9, "Radians in, degrees out: \(sample)")
    try expect(sample.faceFound && !sample.blink && !sample.outOfRange && !sample.failed, "A plain measured frame")
    try expect(sample.time == 1.2, "The time is kept")

    let none = HeadPoseObservation(time: 2, faceFound: false, yaw: 0.3, pitch: 0.3).sample
    try expect(!none.faceFound && !none.outOfRange, "No face is no face, whatever angles came with it")

    // A face with an angle Vision did not give is found but not read, which counts as not facing.
    for broken in [
        HeadPoseObservation(time: 3, faceFound: true, yaw: 0.1, pitch: nil),
        HeadPoseObservation(time: 3, faceFound: true, yaw: nil, pitch: 0.1),
        HeadPoseObservation(time: 3, faceFound: true, yaw: .nan, pitch: 0)
    ] {
        let unread = broken.sample
        try expect(unread.faceFound && unread.outOfRange, "A missing angle is a face not read: \(broken)")
    }
    let eyes = headEyes([HeadPoseObservation(time: 3, faceFound: true, yaw: nil, pitch: 0.1)] + looks(9, from: 4))
    try expect(eyes.outOfRangeFrames == 1 && eyes.lookingShare(within: 15) == 0.9, "It counts as not facing: \(eyes)")
}

func testHeadPoseNeedsBothAnglesWithinTheThreshold() throws {
    let observations = looks(10, from: 0, yaw: 5, pitch: 5) + looks(10, from: 2, yaw: 5, pitch: 20)
        + looks(10, from: 4, yaw: -20, pitch: 5) + looks(10, from: 6, yaw: -14, pitch: 14)
    let eyes = headEyes(observations)
    try expect(eyes.lookingFrames(within: 15) == 20, "Pitch and yaw both have to be within: \(eyes.lookingFrames(within: 15))")
    // A tighter angle lowers the share, and never raises it.
    let shares = [45.0, 20, 15, 10, 5].compactMap { eyes.lookingShare(within: $0) }
    try expect(shares == [1.0, 1.0, 0.5, 0.25, 0.25], "The tighter, the lower: \(shares)")
}

func testHeadPoseThresholdChoosesTheAngleForTheMethod() throws {
    let thresholds = CoachingThresholds()
    try expect(thresholds.degrees(for: .lockedGaze) == thresholds.lookingWithinDegrees, "The eyes use the eye angle")
    try expect(thresholds.degrees(for: .visionHead) == thresholds.facingWithinDegrees, "The head uses the head angle")
    try expect(thresholds.facingWithinDegrees == 15, "The head defaults to 15 degrees")
    var wild = thresholds
    wild.facingWithinDegrees = 400
    try expect(wild.clamped().facingWithinDegrees == 45, "Pulled into range at the top: \(wild.clamped().facingWithinDegrees)")
    wild.facingWithinDegrees = 0
    try expect(wild.clamped().facingWithinDegrees == 5, "Pulled into range at the bottom")
    wild.facingWithinDegrees = 12.4
    try expect(wild.clamped().facingWithinDegrees == 12, "Counted in whole degrees")
    wild.facingWithinDegrees = .nan
    try expect(wild.clamped().facingWithinDegrees == 15, "Not a number takes the default")
    wild.lookingWithinDegrees = 4
    try expect(wild.clamped().facingWithinDegrees == 15, "The two angles are separate settings")

    // A file from before the key reads with the default, a changed value is kept, and Reset takes it away.
    let old = try JSONDecoder().decode(CoachingThresholds.self, from: Data(#"{"lookingWithinDegrees":8}"#.utf8))
    try expect(old.facingWithinDegrees == 15 && old.lookingWithinDegrees == 8, "A missing key takes the default")
    let memory = MemoryPreferenceStore()
    var changed = CoachingThresholds()
    changed.facingWithinDegrees = 25
    CoachingThresholdStore(store: memory).remember(changed)
    try expect(CoachingThresholdStore(store: memory).thresholds.facingWithinDegrees == 25, "A changed value is kept")
    CoachingThresholdStore(store: memory).reset()
    try expect(CoachingThresholdStore(store: memory).thresholds == CoachingThresholds(), "Reset puts the default back")
    try expect(memory.data(forKey: CoachingThresholdStore.key) == nil, "Reset takes the key away")
}

func testVisionPicksTheLargestFace() throws {
    let small = VNFaceObservation(
        requestRevision: VNDetectFaceRectanglesRequestRevision3, boundingBox: CGRect(x: 0.7, y: 0.1, width: 0.1, height: 0.1),
        roll: 0, yaw: NSNumber(value: 40 * radians), pitch: NSNumber(value: 0)
    )
    let large = VNFaceObservation(
        requestRevision: VNDetectFaceRectanglesRequestRevision3, boundingBox: CGRect(x: 0.3, y: 0.2, width: 0.3, height: 0.4),
        roll: 0, yaw: NSNumber(value: 6 * radians), pitch: NSNumber(value: -4 * radians)
    )
    let seen = HeadPoseReader.observation(from: [small, large], at: 3.4)
    try expect(seen.faceFound && seen.time == 3.4, "A face was found")
    try expect(abs((seen.yaw ?? 0) - 6 * radians) < 1e-9 && abs((seen.pitch ?? 0) + 4 * radians) < 1e-9, "The largest face is the speaker's: \(seen)")
    let nobody = HeadPoseReader.observation(from: [], at: 5)
    try expect(!nobody.faceFound && nobody.yaw == nil, "No observation is no face")
    let unsure = VNFaceObservation(
        requestRevision: VNDetectFaceRectanglesRequestRevision3, boundingBox: CGRect(x: 0.3, y: 0.2, width: 0.3, height: 0.4),
        roll: nil, yaw: nil, pitch: nil
    )
    let unread = HeadPoseReader.observation(from: [unsure], at: 6)
    try expect(unread.faceFound && unread.sample.outOfRange, "A face with no angles is found but not read")
}

private struct MovieFolder {
    var folder: URL
    var movie: URL
    var byteCount: Int
    var modified: Date
}

private func folderWithMovie() throws -> MovieFolder {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LecternHeadTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let movie = folder.appendingPathComponent("Take.mov")
    try Data("a made-up movie".utf8).write(to: movie)
    let stamp = try needed(GazeSamples.stamp(of: movie))
    return MovieFolder(folder: folder, movie: movie, byteCount: stamp.byteCount, modified: stamp.modified)
}

func testTheMethodIsRecordedInTheSidecarAndReadBack() throws {
    let made = try folderWithMovie()
    let (folder, movie) = (made.folder, made.movie)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = GazeSamples.url(forRecordingAt: movie, sessionDirectory: folder)
    let samples = headSamples(headRun())

    GazeSamples(method: .visionHead, sourceByteCount: made.byteCount, sourceModified: made.modified, sourceName: movie.lastPathComponent, samples: samples)
        .write(forRecordingAt: movie, sessionDirectory: folder)
    let text = try String(data: Data(contentsOf: url), encoding: .utf8) ?? ""
    try expect(text.contains(#""method":"visionHead""#), "The file says which method made it: \(text.prefix(120))")
    let vision = try needed(GazeSamples.read(movieURL: movie, forRecordingAt: movie, sessionDirectory: folder, lockedGazeCanRun: false))
    try expect(vision.method == .visionHead && vision.samples.count == samples.count, "The method comes back with the samples")
    try expect(
        GazeShareAnalyser.summarise(vision.samples, method: vision.method) == GazeShareAnalyser.summarise(samples, method: .visionHead),
        "What is counted is the same after a round trip"
    )

    GazeSamples(method: .lockedGaze, sourceByteCount: made.byteCount, sourceModified: made.modified, sourceName: movie.lastPathComponent, samples: samples)
        .write(forRecordingAt: movie, sessionDirectory: folder)
    let eyes = try needed(GazeSamples.read(movieURL: movie, forRecordingAt: movie, sessionDirectory: folder, lockedGazeCanRun: true))
    try expect(eyes.method == .lockedGaze, "A Locked Gaze file says so")

    // A Locked Gaze file keeps the layout of 0.41 (version 1), so 0.41 reads it; a Vision file is version 2, which 0.41 sets aside.
    try expect(GazeSamples.version(for: .lockedGaze) == 1 && GazeSamples.version(for: .visionHead) == 2, "Versions by method")

    // A file written by 0.41 has no method key: Locked Gaze made it.
    var object = try needed(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    object["method"] = nil
    try JSONSerialization.data(withJSONObject: object).write(to: url)
    let old = try needed(GazeSamples.read(movieURL: movie, forRecordingAt: movie, sessionDirectory: folder, lockedGazeCanRun: true))
    try expect(old.method == .lockedGaze, "No method key reads as Locked Gaze")
    // A method this build does not know, or one that does not fit the version, is not used.
    object["method"] = "somethingNew"
    try JSONSerialization.data(withJSONObject: object).write(to: url)
    try expect(GazeSamples.read(movieURL: movie, forRecordingAt: movie, sessionDirectory: folder, lockedGazeCanRun: true) == nil,
               "An unknown method is measured again")
    object["method"] = "visionHead"
    try JSONSerialization.data(withJSONObject: object).write(to: url)
    try expect(GazeSamples.read(movieURL: movie, forRecordingAt: movie, sessionDirectory: folder, lockedGazeCanRun: false) == nil,
               "Head angles in a version 1 file are not used")

    // The report keeps the method too, and a report from 0.41 reads as Locked Gaze.
    let encoded = try JSONEncoder().encode(headEyes(headRun()))
    let kept = try JSONDecoder().decode(CoachingEyeContact.self, from: encoded)
    try expect(kept.method == .visionHead, "The report keeps the method")
    let older = try JSONDecoder().decode(CoachingEyeContact.self, from: Data(#"{"frames":3}"#.utf8))
    try expect(older.method == .lockedGaze, "A report with no method is Locked Gaze's")
}

func testAVisionFileIsRedoneWithLockedGazeWhenItCanRun() throws {
    let made = try folderWithMovie()
    let (folder, movie) = (made.folder, made.movie)
    defer { try? FileManager.default.removeItem(at: folder) }
    let samples = headSamples(headRun())
    func keep(_ method: GazeMethod) {
        GazeSamples(method: method, sourceByteCount: made.byteCount, sourceModified: made.modified, sourceName: movie.lastPathComponent, samples: samples)
            .write(forRecordingAt: movie, sessionDirectory: folder)
    }
    func read(canRun: Bool) -> GazeSamples? {
        GazeSamples.read(movieURL: movie, forRecordingAt: movie, sessionDirectory: folder, lockedGazeCanRun: canRun)
    }

    keep(.visionHead)
    try expect(read(canRun: false) != nil, "A Vision file is used while Locked Gaze cannot run")
    try expect(read(canRun: true) == nil, "A Vision file is measured again once Locked Gaze can run")
    keep(.lockedGaze)
    try expect(read(canRun: true) != nil, "A Locked Gaze file is used")
    try expect(read(canRun: false) != nil, "A Locked Gaze file is not replaced by a Vision one when Locked Gaze goes away")
}

func testTheMethodFollowsWhetherLockedGazeCanRun() throws {
    let models = URL(fileURLWithPath: "/nowhere/Models", isDirectory: true)
    try expect(GazeMethod.chosen(for: .available(modelsDirectory: models)) == .lockedGaze, "Locked Gaze when it is available")
    for reason in [GazeAvailability.unsupportedChipReason, GazeAvailability.notInstalledReason, GazeAvailability.unsupportedVersionReason] {
        try expect(GazeMethod.chosen(for: .unavailable(reason: reason)) == .visionHead, "Vision otherwise: \(reason)")
    }
    // The same checks the card runs on, with no chip and no folder: nothing needs the real Mac.
    try expect(GazeMethod.chosen(for: GazeAvailability.check(modelsDirectory: models, chipName: "Apple M1")) == .visionHead, "An M1 falls back")
    let m3 = GazeAvailability.check(modelsDirectory: models, chipName: "Apple M3")
    try expect(GazeMethod.chosen(for: m3) == .visionHead, "An M3 with no Locked Gaze falls back")
}

func testNoFaceAtAllLeavesTheHeadRowOutWithItsReason() throws {
    let empty = headSamples(looks(100, from: 0, faceFound: false))
    guard case .unavailable(let reason) = GazeOutcome.outcome(method: .visionHead, samples: empty) else {
        throw TestFailure.failed("A Vision run with no face is left out")
    }
    try expect(reason == GazeOutcome.noFaceReason, "It says why: \(reason)")
    try expect(!GazeOutcome.outcome(method: .visionHead, samples: []).isMeasured, "No samples is no face")

    let some = headSamples(looks(100, from: 0, faceFound: false) + looks(1, from: 20))
    try expect(GazeOutcome.outcome(method: .visionHead, samples: some).isMeasured, "One frame with a face is enough to keep the row")
    // The Locked Gaze path is as it was: a run with no face keeps its row and the card says it is not judged.
    try expect(GazeOutcome.outcome(method: .lockedGaze, samples: empty).isMeasured, "Locked Gaze with no face is unchanged")
    let row = try needed(headFinding(headReport(headEyes(looks(100, from: 0, faceFound: false), method: .lockedGaze))))
    try expect(row.status == .notJudged, "...and the card says it is not judged: \(row)")

    // With no row, the card says why.
    let content = CoachingCard.make(report: headReport(nil, problem: GazeOutcome.noFaceReason), thresholds: CoachingThresholds())
    try expect(!content.findings.contains { $0.group == .eyes }, "No row")
    try expect(content.notes.contains { $0.contains(GazeOutcome.noFaceReason) }, "The reason is on the card: \(content.notes)")
}

private extension GazeOutcome {
    var isMeasured: Bool {
        if case .measured = self { return true }
        return false
    }
}

private func headFinding(_ report: CoachingReport, _ thresholds: CoachingThresholds = CoachingThresholds()) -> CoachingFinding? {
    CoachingCard.make(report: report, thresholds: thresholds).findings.first { $0.group == .eyes }
}

func testTheHeadRowSaysItIsTheHeadAndThatLockedGazeIsBetter() throws {
    let report = headReport(headEyes(headRun()))
    let row = try needed(headFinding(report))
    try expect(row.id == "head" && row.title == "Facing the lens", "A row of its own, not the Eye contact row: \(row.id) \(row.title)")
    try expect(row.said.contains("63%") && row.said.contains("within 15 degrees"), "It says the share and the head angle: \(row.said)")
    try expect(row.said.contains("where your head points, not where your eyes look"), "It says plainly what it measures: \(row.said)")
    try expect(row.said.contains("Locked Gaze") && row.said.contains("better"), "It says the Locked Gaze row is better: \(row.said)")
    try expect(row.said.contains("No face was found in 11%"), "It says the no face share: \(row.said)")
    let content = CoachingCard.make(report: report, thresholds: CoachingThresholds())
    try expect(content.notes.contains { $0.contains("not where your eyes look") && $0.contains("Locked Gaze") }, "The note says it too: \(content.notes)")
    try expect(!content.notes.contains { $0.contains("Locked Gaze says the eyes point") }, "The eye note is not on a head card")
    try expect(!content.findings.contains { $0.id == "eyes" }, "No row claims to be eye contact")

    // The Locked Gaze row of the same samples is the one it always was.
    let eyes = try needed(headFinding(headReport(headEyes(headRun(), method: .lockedGaze))))
    try expect(eyes.id == "eyes" && eyes.title == "Eye contact", "Locked Gaze keeps its row: \(eyes.id) \(eyes.title)")
    try expect(eyes.said.hasPrefix("You looked at the lens") && !eyes.said.contains("head"), "...and its words: \(eyes.said)")

    // Re-judged by the head angle alone: 15 degrees counts 50 of 80, 5 degrees counts none and turns it to a thing to try.
    var tighter = CoachingThresholds()
    tighter.facingWithinDegrees = 5
    tighter.lookingWithinDegrees = 30
    let tight = try needed(headFinding(report, tighter))
    try expect(tight.status == .tryThis && tight.next?.contains("Face the lens") == true && tight.said.contains("within 5 degrees"), "The head angle re-judges the head row: \(tight)")
    var eyesOnly = CoachingThresholds()
    eyesOnly.lookingWithinDegrees = 5
    let unmoved = try needed(headFinding(report, eyesOnly))
    try expect(unmoved.status == .fine, "The eye angle does not move the head row: \(unmoved.said)")
}

func testTheComparisonNeverMixesTheTwoMethods() throws {
    let thresholds = CoachingThresholds()
    let eyesLow = headReport(headEyes(looks(40, from: 0) + looks(60, from: 8, yaw: 40), method: .lockedGaze))
    let eyesHigh = headReport(headEyes(looks(80, from: 0) + looks(20, from: 16, yaw: 40), method: .lockedGaze))
    let headLow = headReport(headEyes(looks(30, from: 0) + looks(70, from: 6, yaw: 40)))
    let headHigh = headReport(headEyes(looks(90, from: 0) + looks(10, from: 18, yaw: 40)))
    func ids(_ rows: [PracticeComparisonRow]) -> [String] { rows.map(\.id).filter { $0 == "eyes" || $0 == "head" } }

    // Two runs the same way are compared, each on its own row.
    let eyesRows = PracticeComparison.rows(earlier: [eyesLow], current: eyesHigh, thresholds: thresholds)
    let eyesRow = try needed(eyesRows.first { $0.id == "eyes" })
    try expect(ids(eyesRows) == ["eyes"] && eyesRow.values == ["40", "80"] && eyesRow.direction == .better, "Eyes with eyes: \(eyesRow.values)")
    let headRows = PracticeComparison.rows(earlier: [headLow], current: headHigh, thresholds: thresholds)
    let headRow = try needed(headRows.first { $0.id == "head" })
    try expect(ids(headRows) == ["head"] && headRow.values == ["30", "90"] && headRow.direction == .better, "Head with head: \(headRow.values)")
    try expect(headRow.title.contains("Head") && headRow.title.contains("not the eyes"), "The row says it is the head: \(headRow.title)")

    // A run against runs the other way has no row at all, in both directions, however many there are.
    try expect(ids(PracticeComparison.rows(earlier: [eyesLow], current: headHigh, thresholds: thresholds)).isEmpty, "A head run is not set beside an eye run")
    try expect(ids(PracticeComparison.rows(earlier: [headLow], current: eyesHigh, thresholds: thresholds)).isEmpty, "An eye run is not set beside a head run")
    let several = PracticeComparison.rows(earlier: [eyesLow, headLow, eyesLow], current: headHigh, thresholds: thresholds)
    try expect(ids(several) == ["head"], "Only the same way: one row")

    // Mixed in the middle: the other method's runs show a dash, never a number, and are not what it is judged against.
    let mixed = try needed(PracticeComparison.rows(earlier: [headLow, eyesLow], current: headHigh, thresholds: thresholds).first { $0.id == "head" })
    try expect(mixed.values == ["30", "–", "90"], "The eye run shows a dash on the head row: \(mixed.values)")
    try expect(mixed.change == "no run to compare with", "It is not judged against the eye run: \(mixed.change)")
    try expect(mixed.values.contains("40") == false, "The eye run's number is not on the head row")

    // A run from 0.41, which has no method, is an eye run.
    var oldJSON = try needed(JSONSerialization.jsonObject(with: JSONEncoder().encode(eyesLow.eyeContact)) as? [String: Any])
    oldJSON["method"] = nil
    var old = eyesLow
    old.eyeContact = try JSONDecoder().decode(CoachingEyeContact.self, from: JSONSerialization.data(withJSONObject: oldJSON))
    try expect(old.eyeContact?.method == .lockedGaze, "No method key reads as Locked Gaze")
    try expect(ids(PracticeComparison.rows(earlier: [old], current: eyesHigh, thresholds: thresholds)) == ["eyes"], "An older run is compared as eyes")
}

func testHeadPoseLeavesNoTraceWhenUnused() throws {
    // Counting, judging and choosing write nothing; a report that never measured says nothing about eyes.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LecternHeadTests-\(UUID().uuidString)", isDirectory: true)
    _ = headEyes(headRun())
    _ = GazeOutcome.outcome(method: .visionHead, samples: headSamples(headRun()))
    _ = CoachingCard.make(report: headReport(nil), thresholds: CoachingThresholds())
    _ = PracticeComparison.rows(earlier: [headReport(nil)], current: headReport(headEyes(headRun())), thresholds: CoachingThresholds())
    try expect(!FileManager.default.fileExists(atPath: folder.path), "Nothing is written")
    let json = try String(data: JSONEncoder().encode(CoachingReport()), encoding: .utf8) ?? ""
    try expect(!json.contains("eyeContact") && !json.contains("visionHead"), "A report never measured has no eye keys: \(json)")
    // Nothing is written for a recording that has gone.
    let gone = folder.appendingPathComponent("gone.mov")
    GazeSamples(method: .visionHead, sourceByteCount: 1, sourceModified: Date(), sourceName: "gone.mov", samples: [])
        .write(forRecordingAt: gone, sessionDirectory: folder)
    try expect(!FileManager.default.fileExists(atPath: folder.path), "A missing recording gets no file")
    // The settings: the new key is not written until it is changed.
    let memory = MemoryPreferenceStore()
    CoachingThresholdStore(store: memory).remember(CoachingThresholds())
    try expect(memory.data(forKey: CoachingThresholdStore.key) == nil, "The defaults are not written")
}
