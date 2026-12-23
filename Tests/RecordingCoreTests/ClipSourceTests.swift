import Foundation

private func makeProject() throws -> URL {
    let project = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-clips-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    return project
}

@discardableResult
private func addTake(
    _ project: URL, folder: String, file: String, inRawData: Bool = false
) throws -> URL {
    var directory = project.appendingPathComponent(folder, isDirectory: true)
    if inRawData { directory = directory.appendingPathComponent("raw_data", isDirectory: true) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent(file)
    FileManager.default.createFile(atPath: url.path, contents: Data([0]))
    return url
}

private let introFile = "CameraRecord_2026-12-09_21-30-00.mov"

private func lengths(_ table: [String: Double]) -> (URL) async -> Double? {
    { table[$0.deletingLastPathComponent().lastPathComponent + "/" + $0.lastPathComponent] }
}

/// The folder and file name find a take again wherever it has gone.
func testClipSourceIsFoundAgain() async throws {
    let project = try makeProject()
    defer { try? FileManager.default.removeItem(at: project) }
    let source = RecordingClipSource(folder: "Team update - Intro", file: introFile, label: "Intro", length: 12)
    let anyLength: (URL) async -> Double? = { _ in 12.2 }

    let nothing = await source.resolve(inProject: project, durationOf: anyLength)
    try expect(nothing == .missing, "Nothing there is missing")

    let besides = try addTake(project, folder: "Team update - Intro", file: introFile)
    let beside = await source.resolve(inProject: project, durationOf: anyLength)
    try expect(beside == .found(besides), "Beside the folder's other files")
    let inRaw = try addTake(project, folder: "Team update - Intro", file: introFile, inRawData: true)
    let raw = await source.resolve(inProject: project, durationOf: anyLength)
    try expect(raw == .found(inRaw), "raw_data first")

    // A folder renamed in Finder: found by file name in another take folder.
    try FileManager.default.removeItem(at: project.appendingPathComponent("Team update - Intro"))
    let renamed = try addTake(project, folder: "Team update - Intro (old)", file: introFile, inRawData: true)
    let elsewhere = await source.resolve(inProject: project, durationOf: anyLength)
    try expect(elsewhere == .found(renamed), "Found under another folder name")

    // The project moved, as a whole, to somewhere else.
    let moved = project.deletingLastPathComponent().appendingPathComponent("Moved \(UUID().uuidString)")
    try FileManager.default.moveItem(at: project, to: moved)
    defer { try? FileManager.default.removeItem(at: moved) }
    let result = await source.resolve(inProject: moved, durationOf: anyLength)
    try expect(result.url?.path.hasPrefix(moved.path) == true, "A moved project still resolves: \(result)")
}

/// A file of the same name that is another length is not the file that was added.
func testClipSourceNoticesAChangedFile() async throws {
    let project = try makeProject()
    defer { try? FileManager.default.removeItem(at: project) }
    let url = try addTake(project, folder: "Team update - Intro", file: introFile)
    let source = RecordingClipSource(folder: "Team update - Intro", file: introFile, label: "Intro", length: 12)

    let within = await source.resolve(inProject: project, durationOf: { _ in 12.4 })
    try expect(within == .found(url), "Within half a second is the same file: \(within)")
    let different = await source.resolve(inProject: project, durationOf: { _ in 14 })
    try expect(different == .changed(url) && different.url == nil, "Another length is changed, and is not used: \(different)")
    let unreadable = await source.resolve(inProject: project, durationOf: { _ in nil })
    try expect(unreadable == .changed(url), "A file that cannot be read is not used: \(unreadable)")

    var unknown = source
    unknown.length = nil
    let noLength = await unknown.resolve(inProject: project, durationOf: { _ in nil })
    try expect(noLength == .found(url), "With no length noted, the file is taken as it is")

    // A match in another folder is used, if the first place has the wrong one.
    try addTake(project, folder: "Spare - Intro", file: introFile)
    let spare = await source.resolve(inProject: project, durationOf: { url in
        url.deletingLastPathComponent().lastPathComponent == "Spare - Intro" ? 12 : 30
    })
    try expect(spare.url?.deletingLastPathComponent().lastPathComponent == "Spare - Intro", "The right length wins over the wrong file: \(spare)")
}

/// The pieces of a source round-trip and read with what is missing.
func testClipSourceCoding() throws {
    let source = RecordingClipSource(folder: "Team update - Intro", file: introFile, length: 12)
    try expect(source.label == "Intro", "The page is the label when none is given: \(source.label)")
    let data = try JSONEncoder().encode(source)
    let back = try JSONDecoder().decode(RecordingClipSource.self, from: data)
    try expect(back == source, "Round-trips")
    let bare = #"{"folder":"A - B","file":"x.mov"}"#
    let read = try JSONDecoder().decode(RecordingClipSource.self, from: Data(bare.utf8))
    try expect(read.label == "B" && read.length == nil, "An older or hand-written one reads: \(read)")
    try expect(RecordingClipSource.pageName(ofFolder: "My Project - The Page - Two") == "The Page - Two", "The page follows the first separator")
}

/// Which takes use a take as a cutaway, for the warning before it is deleted.
func testClipUsageFindsTheTakesThatUseATake() async throws {
    let project = try makeProject()
    defer { try? FileManager.default.removeItem(at: project) }
    let intro = try addTake(project, folder: "Team update - Intro", file: introFile)
    let user = try addTake(project, folder: "Team update - Main", file: "CameraRecord_2026-12-09_22-00-00.mov")
    let exported = try addTake(project, folder: "Team update - Outro", file: "CameraRecord_2026-12-09_23-00-00.mov", inRawData: true)
    let oldExport = try addTake(project, folder: "Team update - Old", file: "CameraRecord_2026-12-08_10-00-00.mov")
    try addTake(project, folder: "Team update - Unrelated", file: "CameraRecord_2026-12-07_10-00-00.mov")

    let source = RecordingClipSource(folder: "Team update - Intro", file: introFile, label: "Intro", length: 12)
    let cutaway = RecordingCutaway(source: source, span: RecordingTimeSpan(start: 1, end: 4))
    let cut = RecordingEditCut(
        startTime: 0, endTime: 10, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )
    let decision = RecordingEditDecision(cuts: [cut], cutaways: [cutaway])

    // One saved edit, one last export, one older export that no longer says so.
    let userSession = user.deletingLastPathComponent()
    RecordingEditDraft.write(decision, forRecordingAt: user, sessionDirectory: userSession)
    let exportedSession = exported.deletingLastPathComponent().deletingLastPathComponent()
    let oldSession = oldExport.deletingLastPathComponent()
    let withIt = RecordingExportRecord(outputFileName: "a.mp4", settings: .default, cuts: [cut], cutaways: [cutaway], appBuild: "35")
    let without = RecordingExportRecord(outputFileName: "b.mp4", settings: .default, cuts: [cut], appBuild: "35")
    RecordingExportHistory.begin(withIt, forRecordingAt: exported, sessionDirectory: exportedSession)
    RecordingExportHistory.begin(withIt, forRecordingAt: oldExport, sessionDirectory: oldSession)
    RecordingExportHistory.begin(without, forRecordingAt: oldExport, sessionDirectory: oldSession)

    let users = RecordingClipUsage.takesUsing(file: introFile, inProject: project)
    try expect(
        users.map(\.folder) == ["Team update - Main", "Team update - Outro"],
        "The saved edit and the last export count, an older export does not: \(users)"
    )
    try expect(users.map(\.page) == ["Main", "Outro"], "Named by page: \(users.map(\.page))")
    try expect(
        RecordingClipUsage.takesUsing(recordingAt: intro).map(\.page) == ["Main", "Outro"],
        "Found from the recording itself"
    )
    try expect(RecordingClipUsage.takesUsing(file: "CameraRecord_nothing.mov", inProject: project).isEmpty, "Nothing uses another file")
    try expect(
        RecordingClipUsage.warning(for: users) == "Used as a clip in: Main, Outro.",
        "The warning: \(RecordingClipUsage.warning(for: users) ?? "nil")"
    )
    try expect(RecordingClipUsage.warning(for: []) == nil, "No warning when nothing uses it")
    let twice = [users[0], RecordingClipUsage.User(folder: "Other - Main", page: "Main")]
    try expect(RecordingClipUsage.warning(for: twice) == "Used as a clip in: Main.", "A page is named once")
}
