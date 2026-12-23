import AVFoundation
import Foundation

// The file of a take's pitch and loudness, and that it goes and stays with the
// take without changing what an export does. The tracks are made up frame by frame.

/// Tracks made frame by frame: `pitch` in semitones (nil for none) and `level` in
/// decibels, each given the time in seconds.
func madeUpTracks(seconds: Double, pitch: (Double) -> Double?, level: (Double) -> Double) -> ProsodyTracks {
    let frames = Int(seconds * 100)
    let times = (0..<frames).map { ProsodyTracks.time(ofFrame: $0) }
    return ProsodyTracks(
        sourceByteCount: 1,
        sourceModified: Date(timeIntervalSince1970: 0),
        audioStart: 0,
        medianHertz: 130,
        pitch: times.map { time in pitch(time).map { Int16(($0 * 10).rounded()) } ?? ProsodyTracks.unvoiced },
        level: times.map { Int16((level($0) * 10).rounded()) }
    )
}

func testProsodyTracksFile() throws {
    let tracks = madeUpTracks(seconds: 3, pitch: { time in time < 1 ? nil : -4 + time }, level: { -60 + $0 * 10 })
    let data = try JSONEncoder().encode(tracks)
    let decoded = try JSONDecoder().decode(ProsodyTracks.self, from: data)
    try expect(decoded == tracks, "Negative values, the unvoiced mark and the levels read back exactly")
    try expect(decoded.pitch.first == ProsodyTracks.unvoiced && decoded.semitones(at: 0) == nil, "Unvoiced stays unvoiced")
    try expect(abs((decoded.semitones(at: 150) ?? 0) - (-4 + 1.505)) < 0.06, "A pitch in tenths of a semitone: \(String(describing: decoded.semitones(at: 150)))")
    try expect(data.count < 5_000, "Three seconds are a small file: \(data.count) bytes")
}

func testProsodyTracksFollowTheTake() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-prosody-\(UUID().uuidString)")
    let raw = folder.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName)
    try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let recording = folder.appendingPathComponent("CameraRecord_take.mov")
    try Data("recording".utf8).write(to: recording)
    let stamp = try FileManager.default.attributesOfItem(atPath: recording.path)
    var tracks = madeUpTracks(seconds: 2, pitch: { _ in 1 }, level: { _ in -30 })
    tracks.sourceByteCount = stamp[.size] as? Int ?? 0
    tracks.sourceModified = stamp[.modificationDate] as? Date ?? Date()

    try expect(ProsodyTracks.read(forRecordingAt: recording, sessionDirectory: folder) == nil, "Nothing is there until it is made")
    tracks.write(forRecordingAt: recording, sessionDirectory: folder)
    let file = folder.appendingPathComponent("CameraRecord_take_prosody.json")
    try expect(FileManager.default.fileExists(atPath: file.path), "It is written beside the recording as <take>_prosody.json")
    try expect(ProsodyTracks.read(forRecordingAt: recording, sessionDirectory: folder) == tracks, "It reads back")

    // It goes into raw_data with the take, and is still found there.
    try FileManager.default.moveItem(at: file, to: raw.appendingPathComponent(file.lastPathComponent))
    try expect(ProsodyTracks.read(forRecordingAt: recording, sessionDirectory: folder) == tracks, "It is found under raw_data")

    // Not trusted once the recording changes, or if it was made by another version.
    try Data("a different recording".utf8).write(to: recording)
    try expect(ProsodyTracks.read(forRecordingAt: recording, sessionDirectory: folder) == nil, "A changed recording makes it stale")
    // Made again for the recording as it now is, it is current once more.
    let changed = try FileManager.default.attributesOfItem(atPath: recording.path)
    var remade = tracks
    remade.sourceByteCount = changed[.size] as? Int ?? 0
    remade.sourceModified = changed[.modificationDate] as? Date ?? Date()
    remade.write(forRecordingAt: recording, sessionDirectory: folder)
    try expect(ProsodyTracks.read(forRecordingAt: recording, sessionDirectory: folder) == remade, "Made again for the new recording, it is current")
    var newer = remade
    newer.version = ProsodyTracks.currentVersion + 1
    try JSONEncoder().encode(newer).write(to: raw.appendingPathComponent(file.lastPathComponent))
    try expect(ProsodyTracks.read(forRecordingAt: recording, sessionDirectory: folder) == nil, "Another version is not read")
    try Data("not json".utf8).write(to: raw.appendingPathComponent(file.lastPathComponent))
    try expect(ProsodyTracks.read(forRecordingAt: recording, sessionDirectory: folder) == nil, "A broken file is not read")

    // Not written for a recording that has gone.
    try FileManager.default.removeItem(at: recording)
    try? FileManager.default.removeItem(at: raw.appendingPathComponent(file.lastPathComponent))
    tracks.write(forRecordingAt: recording, sessionDirectory: folder)
    try expect(!FileManager.default.fileExists(atPath: file.path), "A take that has gone is not given a file")
}

func testCoachingSidecarsDoNotChangeAnExport() throws {
    // The two new files are named after the take. The tidying that follows an
    // export moves them into raw_data as it does the other files of the take, and
    // what stays, and what is delivered with the export, is what it was.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-export-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let take = "CameraRecord_take"
    let kept = ["\(take)_edited.mov", "\(take)_edited.srt", "\(take)_edited.txt", "Reviewed copy.mp4"]
    let own = ["\(take).mov", "\(take)_script.txt", "\(take)_analysis.json", "\(take)_marks.json", "\(take)_edit.json"]
    let new = ["\(take)_fills.json", "\(take)_prosody.json"]

    struct Outcome {
        var stays: Set<String>
        var moved: Set<String>
        var delivered: Set<String>
    }
    func names(in directory: URL) -> Set<String> {
        let found = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(found.filter { $0 != RecordingArtifactOrganizer.rawDataDirectoryName })
    }
    func staying(_ extra: [String]) throws -> Outcome {
        let working = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        for name in kept + own + extra { try Data("x".utf8).write(to: working.appendingPathComponent(name)) }
        // What would be delivered with the export, found by the export's own name.
        let export = working.appendingPathComponent("\(take)_edited.mov")
        let delivered = Set(RecordingDeliveryExporter.sidecars(ofVideoAt: export).map(\.lastPathComponent))
        try RecordingArtifactOrganizer.moveRawArtifacts(in: working, keeping: export)
        return Outcome(
            stays: names(in: working),
            moved: names(in: working.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName)),
            delivered: delivered
        )
    }
    let without = try staying([])
    let with = try staying(new)
    try expect(with.stays == without.stays, "What stays in the folder is the same: \(with.stays) and \(without.stays)")
    try expect(with.moved == without.moved.union(new), "The two files go to raw_data with the others: \(with.moved)")
    let sidecars: Set = ["\(take)_edited.srt", "\(take)_edited.txt"]
    try expect(with.delivered == without.delivered && with.delivered == sidecars, "What is delivered with the export is the same: \(with.delivered)")
}

func testProsodyTracksFromAFile() async throws {
    // The real read: a file of 16 kHz sound, opened and listened to as a take's is.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-prosody-file-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("CameraRecord_tone.wav")
    let samples = SyntheticVoice.quiet(seconds: 0.3) + SyntheticVoice.tone(150, seconds: 1.0)
    do {
        let format = try require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1), "A format")
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), "A buffer")
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let channel = try require(buffer.floatChannelData, "Channel data")
        samples.withUnsafeBufferPointer { channel[0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
    }

    let made = try await ProsodyTracks.listen(to: url)
    let tracks = try require(made, "A file with sound has tracks")
    try expect(abs(12 * log2(tracks.medianHertz / 150)) < 0.3, "Its pitch is found: \(tracks.medianHertz)")
    try expect(abs(tracks.frameCount - 130) <= 2, "One frame for each 10 ms: \(tracks.frameCount)")
    try expect(tracks.pitch[10] == ProsodyTracks.unvoiced && tracks.pitch[80] != ProsodyTracks.unvoiced, "Voice where there was voice")
    let stamp = try FileManager.default.attributesOfItem(atPath: url.path)
    try expect(tracks.sourceByteCount == (stamp[.size] as? Int), "It records which file it was made from")
}

private func require<T>(_ value: T?, _ what: String) throws -> T {
    guard let value else { throw TestFailure.failed("\(what) was not there") }
    return value
}
