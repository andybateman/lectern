//
//  EditPreviewTests.swift
//  Lectern
//
//  What the editor plays: the kept stretches of a movie laid end to end.
//

import AVFoundation
import Foundation

/// A movie of plain frames at 30 a second.
private func writeMovie(seconds: Double, to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: 64,
        AVVideoHeightKey: 64
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    try expect(writer.startWriting(), "The movie can be written")
    writer.startSession(atSourceTime: .zero)

    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
    for frame in 0..<Int(seconds * 30) {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
    await writer.finishWriting()
}

@MainActor
func testEditPreviewComposition() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("LecternPreview-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    // Left out: 1 to 2 s and 4 to 5 s of 6 s. The split at 3 s leaves nothing out.
    let segments = [(0.0, 1.0, 0.0), (2.0, 3.0, 1.0), (3.0, 4.0, 2.0), (5.0, 6.0, 3.0)].map {
        RecordingAudioSegment(sourceStart: $0.0, duration: $0.1 - $0.0, outputStart: $0.2)
    }
    func near(_ time: CMTime, _ seconds: Double) -> Bool {
        abs(time.seconds - seconds) < 0.002
    }

    let full = directory.appendingPathComponent("screen.mov")
    try await writeMovie(seconds: 6, to: full)
    let screen = RecordingEditPreview.item(of: AVURLAsset(url: full), segments: segments, sourceDuration: 6)
    try expect(screen.audioMix == nil, "No sound, no mix")
    let track = screen.composition.tracks(withMediaType: .video)[0]
    try expect(near(track.timeRange.duration, 4), "As long as the export: \(track.timeRange.duration.seconds)")
    let mappings = track.segments.map(\.timeMapping)
    try expect(
        mappings.count == 3 && near(mappings[1].source.start, 2) && near(mappings[1].target.start, 1)
            && near(mappings[1].target.duration, 2) && near(mappings[2].source.start, 5),
        "Three stretches, with the split halves as one"
    )

    // A camera that stops early leaves a gap rather than pulling later footage forward.
    let short = directory.appendingPathComponent("camera.mov")
    try await writeMovie(seconds: 2.5, to: short)
    let camera = AVMutableComposition()
    RecordingEditPreview.addPicture(of: AVURLAsset(url: short), segments: segments, to: camera)
    let cameraTrack = camera.tracks(withMediaType: .video)[0]
    let held = cameraTrack.segments.filter { !$0.isEmpty }.map(\.timeMapping)
    try expect(
        held.count == 2 && near(held[1].target.start, 1) && near(held[1].target.duration, 0.5),
        "What it has is where the screen has it"
    )
}

/// A cut moved to play earlier: the stretches are laid in the order they play.
@MainActor
func testEditPreviewOfMovedCuts() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("LecternPreviewMoved-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    func near(_ time: CMTime, _ seconds: Double) -> Bool {
        abs(time.seconds - seconds) < 0.002
    }

    // Three cuts of a 6 s take, the last first: 4 to 6 s, then 0 to 2 s, then 2 to 4 s.
    let cuts = [(0.0, 2.0), (2.0, 4.0), (4.0, 6.0)].map {
        RecordingEditCut(
            startTime: $0.0, endTime: $0.1, layoutMode: .screenFullScreen,
            cameraFrame: .defaultCameraFrame, cameraShape: .circle
        )
    }
    let decision = RecordingEditDecision(cuts: cuts, order: [cuts[2].id, cuts[0].id, cuts[1].id])
    let pieces = RecordingEditTimeMap(kept: decision.keptPieces()).pieces
    let segments = pieces.map {
        RecordingAudioSegment(sourceStart: $0.cut.startTime, duration: $0.cut.duration, outputStart: $0.outputStart)
    }
    try expect(segments.map(\.sourceStart) == [4, 0, 2], "The stretches come in the order they play")

    let full = directory.appendingPathComponent("screen.mov")
    try await writeMovie(seconds: 6, to: full)
    let screen = RecordingEditPreview.item(of: AVURLAsset(url: full), segments: segments, sourceDuration: 6)
    let track = screen.composition.tracks(withMediaType: .video)[0]
    try expect(near(track.timeRange.duration, 6), "As long as the export: \(track.timeRange.duration.seconds)")
    let mappings = track.segments.map(\.timeMapping)
    // The last two follow on in the recording, so they play as one stretch.
    try expect(
        mappings.count == 2 && near(mappings[0].source.start, 4) && near(mappings[0].target.start, 0)
            && near(mappings[1].source.start, 0) && near(mappings[1].target.start, 2)
            && near(mappings[1].target.duration, 4),
        "Laid in play order: \(mappings.map { [$0.source.start.seconds, $0.target.start.seconds] })"
    )
}

/// A clip played in sequence leaves a gap in the picture, and the export is as
/// long as it with the last of them.
@MainActor
func testEditPreviewLeavesRoomForClips() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("LecternPreviewClips-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    func near(_ time: CMTime, _ seconds: Double) -> Bool {
        abs(time.seconds - seconds) < 0.002
    }

    let cut = RecordingEditCut(
        startTime: 0, endTime: 6, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )
    let source = RecordingClipSource(folder: "Other", file: "other.mov", label: "Other", length: 6)
    let clips = [
        RecordingSequenceClip(source: source, position: .start, clipEnd: 2),
        RecordingSequenceClip(source: source, position: .before(3), clipEnd: 1),
        RecordingSequenceClip(source: source, position: .end, clipEnd: 1.5)
    ]
    let programme = RecordingProgramme.make(kept: [cut], insertions: clips.insertions)
    let segments = programme.soundSegments(clips: clips)
    try expect(near(CMTime(seconds: programme.outputDuration, preferredTimescale: 600), 10.5), "The export is 10.5 s")

    let full = directory.appendingPathComponent("screen.mov")
    try await writeMovie(seconds: 6, to: full)
    let take = AVURLAsset(url: full)

    // Without the length of the export, it ends with the take.
    let short = RecordingEditPreview.item(of: take, segments: segments, sourceDuration: 6)
    try expect(near(short.composition.duration, 9), "Ends with the take: \(short.composition.duration.seconds)")

    let screen = RecordingEditPreview.item(of: take, segments: segments, sourceDuration: 6, outputDuration: programme.outputDuration)
    let track = screen.composition.tracks(withMediaType: .video)[0]
    try expect(near(screen.composition.duration, 10.5), "With the outro as well: \(screen.composition.duration.seconds)")
    let held = track.segments.filter { !$0.isEmpty }.map(\.timeMapping)
    try expect(
        held.count == 3 && near(held[0].source.start, 0) && near(held[0].target.start, 2) && near(held[0].target.duration, 3)
            && near(held[1].source.start, 3) && near(held[1].target.start, 6)
            && near(held[2].target.start, 9) && near(held[2].target.duration, 1.5),
        "The take in two halves, with the clips' places left empty, and the end held for the outro: \(held.map { [$0.source.start.seconds, $0.target.start.seconds, $0.target.duration.seconds] })"
    )

    // The camera lines up with it.
    let camera = AVMutableComposition()
    RecordingEditPreview.addPicture(of: take, segments: segments.filter { $0.source == 0 }, to: camera)
    let cameraHeld = camera.tracks(withMediaType: .video)[0].segments.filter { !$0.isEmpty }.map(\.timeMapping)
    try expect(cameraHeld.count == 2 && near(cameraHeld[1].target.start, 6), "The camera has the same places")
}
