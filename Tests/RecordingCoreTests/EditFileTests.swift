//
//  EditFileTests.swift
//  Lectern
//
//  The saved edit of a take, the removals in its export history, and cutting on
//  the frames of a real movie.
//

import AVFoundation
import Foundation

private let take = "CameraRecord_2026-12-09_09-00-00"

private func cut(_ start: Double, _ end: Double) -> RecordingEditCut {
    RecordingEditCut(startTime: start, endTime: end, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
}

private let edited = RecordingEditDecision(
    cuts: [cut(0, 4.033333333333333), cut(6.1, 9.5)],
    removals: [RecordingEditRemoval(startTime: 1.0166666666666666, endTime: 2.5)]
)

private func withTake(_ body: (_ recordingURL: URL, _ session: URL) throws -> Void) throws {
    let fileManager = FileManager.default
    let session = fileManager.temporaryDirectory
        .appendingPathComponent("LecternEdit-\(UUID().uuidString)", isDirectory: true)
    defer { try? fileManager.removeItem(at: session) }
    try fileManager.createDirectory(at: session, withIntermediateDirectories: true)
    let recordingURL = session.appendingPathComponent("\(take).mov")
    try Data("movie".utf8).write(to: recordingURL)
    try body(recordingURL, session)
}

func testEditDraftRoundTrip() throws {
    try withTake { recordingURL, session in
        func read() -> RecordingEditDraft? {
            RecordingEditDraft.read(forRecordingAt: recordingURL, sessionDirectory: session)
        }
        try expect(read() == nil, "A new take has no saved edit")

        let date = Date(timeIntervalSince1970: 1_796_800_000)
        try expect(RecordingEditDraft.write(edited, forRecordingAt: recordingURL, sessionDirectory: session, date: date), "Written")
        try expect(read() == RecordingEditDraft(decision: edited, savedAt: date), "Cuts and removals come back to the digit")

        let fileURL = RecordingEditDraft.url(forRecordingAt: recordingURL, sessionDirectory: session)
        try expect(fileURL.lastPathComponent == "\(take)_edit.json", "Named after the take")

        // It moves into raw_data with the recording, and goes when the take goes.
        let export = session.appendingPathComponent("\(take)_edited.mov")
        try Data("movie".utf8).write(to: export)
        try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: export)
        let movedRecording = session.appendingPathComponent("raw_data/\(take).mov")
        try expect(
            RecordingEditDraft.url(forRecordingAt: movedRecording, sessionDirectory: session).path.hasSuffix("raw_data/\(take)_edit.json"),
            "Found in raw_data"
        )
        try expect(RecordingEditDraft.read(forRecordingAt: movedRecording, sessionDirectory: session)?.decision == edited, "Still readable there")
        try expect(!RecordingTakeOutputName.isEditedExportStem("\(take)_edit"), "Not mistaken for an export")

        let output = CapturedRecordingOutput(outputURL: movedRecording, cameraURL: nil, overlayMetadataURL: nil)
        try RecordingArtifactOrganizer.deleteArtifacts(for: output)
        try expect(!FileManager.default.fileExists(atPath: session.path), "Deleting the take deletes its saved edit")
    }

    try withTake { recordingURL, session in
        let fileURL = RecordingEditDraft.url(forRecordingAt: recordingURL, sessionDirectory: session)
        let newer = Data(#"{"version": 99, "something": true}"#.utf8)
        try newer.write(to: fileURL)
        try expect(RecordingEditDraft.read(forRecordingAt: recordingURL, sessionDirectory: session) == nil, "A newer file is not read")
        try expect(!RecordingEditDraft.write(edited, forRecordingAt: recordingURL, sessionDirectory: session), "Nor rewritten")
        let kept = try Data(contentsOf: fileURL)
        try expect(kept == newer, "It is left as it was")

        try Data("not json".utf8).write(to: fileURL)
        try expect(RecordingEditDraft.write(edited, forRecordingAt: recordingURL, sessionDirectory: session), "A damaged one is replaced")
    }
}

func testEditHistoryRemovalsAndSeeding() throws {
    try withTake { recordingURL, session in
        let record = RecordingExportRecord(
            date: Date(timeIntervalSince1970: 1_796_800_100),
            settings: .default,
            cuts: edited.cuts,
            removals: edited.removals,
            appBuild: "22"
        )
        RecordingExportHistory.begin(record, forRecordingAt: recordingURL, sessionDirectory: session)
        RecordingExportHistory.finish(id: record.id, outputFileName: "\(take)_edited.mov", forRecordingAt: recordingURL, sessionDirectory: session)
        let last = RecordingExportHistory.read(forRecordingAt: recordingURL, sessionDirectory: session)?.lastExport
        try expect(last?.decision == edited, "The export keeps cuts and removals apart")

        // A record from build 21 has no removals.
        let historyURL = RecordingExportHistory.url(forRecordingAt: recordingURL, sessionDirectory: session)
        let old = """
        {"version": 1, "exports": [{"outputFileName": "a.mov", "appBuild": "21", "cuts": [
          {"id": "6F1D0B52-1B1E-4C1B-9C57-8C2C0C1C9A11", "startTime": 1, "endTime": 5, "layoutMode": "screenFullScreen",
           "cameraFrame": {"x": 0.1, "y": 0.1, "width": 0.2, "height": 0.2}, "cameraShape": {"circle": {}}}]}]}
        """
        try Data(old.utf8).write(to: historyURL)
        let earlier = RecordingExportHistory.read(forRecordingAt: recordingURL, sessionDirectory: session)?.lastExport
        try expect(earlier?.cuts.count == 1 && earlier?.removals.isEmpty == true, "An older record still reads")

        let early = RecordingEditDraft(decision: RecordingEditDecision(cuts: [cut(0, 3)]), savedAt: Date(timeIntervalSince1970: 1_796_800_000))
        let late = RecordingEditDraft(decision: early.decision, savedAt: Date(timeIntervalSince1970: 1_796_800_200))
        try expect(RecordingEditDraft.latest(draft: nil, lastExport: nil) == nil, "Nothing saved: the whole take")
        try expect(RecordingEditDraft.latest(draft: nil, lastExport: last) == edited, "Only an export")
        try expect(RecordingEditDraft.latest(draft: early, lastExport: nil) == early.decision, "Only a saved edit")
        try expect(RecordingEditDraft.latest(draft: late, lastExport: last) == late.decision, "Edited since the export")
        try expect(RecordingEditDraft.latest(draft: early, lastExport: last) == edited, "Exported since the edit")
        try expect(RecordingEditDraft.differs(late, from: last) && !RecordingEditDraft.differs(nil, from: last), "A saved edit of its own")
        try expect(!RecordingEditDraft.differs(RecordingEditDraft(decision: edited, savedAt: Date()), from: last), "The same as what was exported")
    }
}

/// A movie with a frame at each of these times, in six hundredths of a second.
private func writeMovie(to url: URL, frames: [Int64]) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: 128,
        AVVideoHeightKey: 72
    ])
    input.expectsMediaDataInRealTime = false
    let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: 128,
        kCVPixelBufferHeightKey as String: 72
    ])
    writer.add(input)
    guard writer.startWriting() else { throw TestFailure.failed("The movie did not start") }
    writer.startSession(atSourceTime: .zero)
    for frame in frames {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adapter.pixelBufferPool!, &buffer)
        guard let buffer, adapter.append(buffer, withPresentationTime: CMTime(value: frame, timescale: 600)) else {
            throw TestFailure.failed("A frame was refused")
        }
    }
    input.markAsFinished()
    await writer.finishWriting()
    try expect(writer.status == .completed, "The movie was written")
}

func testEditFrameGrid() async throws {
    for rate in [25.0, 30000.0 / 1001.0, 30.0, 60.0] {
        let grid = RecordingEditFrameGrid(frameRate: rate, duration: 10)
        let frame = 1 / rate
        for time in [0.001, 1.234, 5.5555, 9.5] {
            let snapped = grid.snap(time)
            try expect(abs(snapped - time) <= frame / 2 + 0.000_001, "\(rate): nearest frame to \(time)")
            try expect(abs(snapped * rate - (snapped * rate).rounded()) < 0.000_001, "\(rate): on the grid")
            try expect(grid.snap(snapped) == snapped, "\(rate): snapping twice changes nothing")
            try expect(grid.step(from: snapped, frames: 1) > snapped && grid.step(from: snapped, frames: -1) < max(snapped, frame / 2), "\(rate): a step moves")
        }
        try expect(grid.snap(-1) == 0 && grid.snap(10.2) == 10 && grid.snap(10 - frame / 3) == 10, "\(rate): the ends")
    }

    // Real frames, unevenly spaced as a still screen leaves them.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("LecternGrid-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    let times: [Int64] = [0, 20, 41, 60, 83, 100, 400, 421, 1200, 1219, 1240]
    try await writeMovie(to: url, frames: times)

    let asset = AVURLAsset(url: url)
    let duration = CMTimeGetSeconds(asset.duration)
    let grid = RecordingEditFrameGrid.load(videoURL: url, isCameraOnly: false, duration: duration)

    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
        track: asset.tracks(withMediaType: .video)[0],
        outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    reader.add(output)
    reader.startReading()
    var read: [Double] = []
    while let sample = output.copyNextSampleBuffer() {
        read.append(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)))
    }
    try expect(grid.frameTimes == read, "The grid's frames are the ones the exporter reads: \(grid.frameTimes) \(read)")

    for frame in read.dropLast() {
        let start = grid.snap(frame + 0.004)
        try expect(start == frame, "Snaps to the real frame at \(frame)")
        try expect(read.first { $0 >= start } == frame, "A cut starting there keeps that frame")
    }
    let still = grid.snap(1.5)
    try expect(abs(still - 1.5) <= grid.frameDuration / 2, "Where nothing moved, a cut can still be made")
}
