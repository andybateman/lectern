//
//  ThumbnailTests.swift
//  Lectern
//
//  Choosing the frame for the thumbnail, remembering the choice, and saving the
//  picture. Whether a real face is found is for a camera to say.
//

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

private func candidate(_ time: Double, face: Bool = true, eyes: Double? = 0.2, quality: Double? = 0.5) -> ThumbnailCandidate {
    ThumbnailCandidate(time: time, hasFace: face, eyeOpenness: eyes, quality: quality)
}

/// An eye as six points, `height` tall and 1 wide.
private func eye(height: Double) -> [CGPoint] {
    [
        CGPoint(x: 0, y: 0), CGPoint(x: 0.25, y: height / 2), CGPoint(x: 0.75, y: height / 2),
        CGPoint(x: 1, y: 0), CGPoint(x: 0.75, y: -height / 2), CGPoint(x: 0.25, y: -height / 2)
    ]
}

func testThumbnailCandidateTimes() throws {
    let normal = RecordingThumbnailPicker.candidateTimes(duration: 10)
    try expect(normal.first == 0.5 && normal.last == 9.5 && normal.count == 19, "Every half second: \(normal)")
    let long = RecordingThumbnailPicker.candidateTimes(duration: 600)
    try expect(long.count == 60 && long.first == 0.5 && abs(long.last! - 599.5) < 0.001, "At most 60 across the whole clip: \(long.count)")
    try expect(zip(long, long.dropFirst()).allSatisfy { $1 > $0 }, "In order")
    try expect(RecordingThumbnailPicker.candidateTimes(duration: 0.8) == [0.4], "A short clip has its middle")
    try expect(RecordingThumbnailPicker.candidateTimes(duration: 0).isEmpty, "Nothing has no moments")
    try expect(RecordingThumbnailPicker.candidateTimes(duration: .nan).isEmpty, "Nor does a bad length")
}

func testThumbnailEyeOpenness() throws {
    let open = try expectValue(RecordingThumbnailPicker.eyeOpenness(outline: eye(height: 0.4)), "An outline has a value")
    let closed = try expectValue(RecordingThumbnailPicker.eyeOpenness(outline: eye(height: 0.05)), "So does a thin one")
    try expect(open > 2 * closed, "A shut eye is much smaller: \(open) and \(closed)")
    // Twice the size and turned over: the same.
    let big = eye(height: 0.4).map { CGPoint(x: $0.x * 2, y: -$0.y * 2) }
    let bigValue = try expectValue(RecordingThumbnailPicker.eyeOpenness(outline: big), "A larger one")
    try expect(abs(bigValue - open) < 0.0001, "Size and direction do not matter")
    try expect(RecordingThumbnailPicker.eyeOpenness(outline: []) == nil, "No points")
    try expect(RecordingThumbnailPicker.eyeOpenness(outline: [.zero, .zero, .zero]) == nil, "No span")
    try expect(RecordingThumbnailPicker.eyeOpenness(outline: [.zero, CGPoint(x: 1, y: 0), CGPoint(x: 2, y: 0)]) == nil, "A line has no area")
}

func testThumbnailPick() throws {
    func pick(_ list: [ThumbnailCandidate], _ duration: Double, _ avoiding: ClosedRange<Double>?) -> Double {
        RecordingThumbnailPicker.pick(list, duration: duration, avoiding: avoiding)
    }
    // The clearest picture wins.
    try expect(pick([candidate(1, quality: 0.4), candidate(2, quality: 0.9), candidate(3, quality: 0.5)], 12, nil) == 2, "Best quality")
    // A blink loses, even with the best score.
    let blink = [candidate(1, eyes: 0.2, quality: 0.5), candidate(2, eyes: 0.03, quality: 0.99), candidate(3, eyes: 0.21, quality: 0.4)]
    try expect(pick(blink, 12, nil) == 1, "Eyes open first")
    // No faces anywhere: a moment a quarter of the way in.
    let none = [candidate(1, face: false, eyes: nil, quality: nil), candidate(2, face: false, eyes: nil, quality: nil)]
    try expect(pick(none, 12, nil) == 3, "Quarter of the way, at least a second")
    try expect(pick(none, 1.5, nil) == 0.75, "The middle of a short clip")
    try expect(pick([], 8, nil) == 2, "No moments at all")
    // A frame with no face is left for one that has.
    try expect(pick([candidate(1, face: false, eyes: nil, quality: nil), candidate(5)], 12, nil) == 5, "A face over none")
    // Faces but no scores: still picks by the quarter point.
    let unscored = [candidate(1, eyes: nil, quality: nil), candidate(3.2, eyes: nil, quality: nil), candidate(8, eyes: nil, quality: nil)]
    try expect(pick(unscored, 12, nil) == 3.2, "Nearest the quarter point")
    // Ties go to the one nearest the quarter point.
    try expect(pick([candidate(1), candidate(2.5), candidate(9)], 12, nil) == 2.5, "Tied scores")
    // A single candidate is its own median.
    try expect(pick([candidate(4, eyes: 0.01)], 12, nil) == 4, "One candidate")
}

func testThumbnailPickAvoidsTheNameCaption() throws {
    let all = [candidate(1, quality: 0.9), candidate(2, quality: 0.9), candidate(6, quality: 0.5), candidate(8, quality: 0.4)]
    try expect(RecordingThumbnailPicker.pick(all, duration: 12, avoiding: 0.5...5.5) == 6, "Clear of the caption, even at lower quality")
    try expect(RecordingThumbnailPicker.pick(all, duration: 12, avoiding: nil) == 2, "Without it the best wins")
    let inside = [candidate(1, quality: 0.9), candidate(2, quality: 0.4)]
    try expect(RecordingThumbnailPicker.pick(inside, duration: 12, avoiding: 0...5) == 1, "If it covers everything it is ignored")
    // No face anywhere and the quarter point is under the caption: after it.
    let faceless = [candidate(1, face: false, eyes: nil, quality: nil)]
    try expect(RecordingThumbnailPicker.pick(faceless, duration: 20, avoiding: 0...6) == 6.1, "After the caption")
    try expect(RecordingThumbnailPicker.pick(faceless, duration: 6.2, avoiding: 0...6) == 1.55, "Unless there is no room after it")
}

private func expectValue<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else { throw TestFailure.failed(message) }
    return value
}

func testThumbnailIsRememberedAsASwitch() throws {
    func roundTrip(_ thumbnail: RecordingExportThumbnail) throws -> RecordingExportSettings {
        var settings = RecordingExportSettings.default
        settings.thumbnail = thumbnail
        settings.aspectRatio = .vertical
        return try JSONDecoder().decode(RecordingExportSettings.self, from: JSONEncoder().encode(settings))
    }
    let on = try roundTrip(.automatic)
    let off = try roundTrip(.none)
    let chosen = try roundTrip(.sourceTime(12))
    try expect(on.thumbnail == .automatic, "On stays on")
    try expect(off.thumbnail == .none, "Off stays off")
    try expect(chosen.thumbnail == .automatic, "A chosen frame is not carried to another edit")
    try expect(off.aspectRatio == .vertical, "The shape is kept beside it")
    let older = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(#"{"captionsEnabled": true}"#.utf8))
    try expect(older.thumbnail == .none && older.captionsEnabled, "An older record has no thumbnail")
    let odd = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(#"{"thumbnailEnabled": "yes"}"#.utf8))
    try expect(odd.thumbnail == .none, "A value that is not a switch is off")
}

func testTeamsReadyMakesAThumbnail() throws {
    var base = RecordingExportSettings.default
    base.presetID = RecordingExportPreset.teamsReady.id
    try expect(base.applyingPreset().thumbnail == .automatic, "The preset asks for one")
    base.thumbnail = .sourceTime(7)
    try expect(base.applyingPreset().thumbnail == .sourceTime(7), "A chosen frame wins")
    base.presetID = ""
    base.thumbnail = .none
    try expect(base.applyingPreset().thumbnail == .none, "No preset, none")
    try expect(RecordingExportPreset.teamsReady.summary.contains("thumbnail"), "The summary says so")
}

func testThumbnailPlanStep() throws {
    let without = RecordingExportPlan.edited(eyeContact: false, captions: true)
    try expect(!without.steps.contains { $0.pass == .thumbnail }, "No step without one")
    let with = RecordingExportPlan.edited(eyeContact: false, captions: true, thumbnail: true)
    let passes = with.steps.map(\.pass)
    try expect(passes == [.render, .audio, .thumbnail, .captionTiming, .captionBurnIn], "Before the captions: \(passes)")
    try expect((with.overall(.captionBurnIn, fraction: 1) ?? 0) > 0.999, "Still ends at one")
}

private func writePlainMovie(seconds: Int) async throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("LecternThumbnail-\(UUID().uuidString).mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    guard writer.startWriting() else { throw TestFailure.failed("Could not write a test movie") }
    writer.startSession(atSourceTime: .zero)
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, 320, 180, kCVPixelFormatType_32BGRA, nil, &buffer)
    guard let buffer else { throw TestFailure.failed("Could not make a test frame") }
    CVPixelBufferLockBaseAddress(buffer, [])
    memset(CVPixelBufferGetBaseAddress(buffer), 100, CVPixelBufferGetDataSize(buffer))
    CVPixelBufferUnlockBaseAddress(buffer, [])
    let frames = seconds * 10
    for frame in 0..<frames {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 10))
    await writer.finishWriting()
    try expect(writer.status == .completed, "The test movie should be written")
    return url
}

func testThumbnailExporterWritesAJPEG() async throws {
    let video = try await writePlainMovie(seconds: 4)
    let jpg = RecordingThumbnailExporter.url(forVideoAt: video)
    defer {
        try? FileManager.default.removeItem(at: video)
        try? FileManager.default.removeItem(at: jpg)
    }
    try expect(jpg.pathExtension == "jpg" && jpg.deletingPathExtension() == video.deletingPathExtension(), "Beside the video, same name")

    let timeMap = RecordingEditTimeMap(kept: [RecordingEditCut(
        startTime: 10, endTime: 14, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )])
    let none = await RecordingThumbnailExporter.writeThumbnail(forVideoAt: video, thumbnail: .none, timeMap: timeMap, lowerThird: nil)
    try expect(none.url == nil && !FileManager.default.fileExists(atPath: jpg.path), "Off writes nothing")

    let automatic = await RecordingThumbnailExporter.writeThumbnail(forVideoAt: video, thumbnail: .automatic, timeMap: timeMap, lowerThird: nil)
    try expect(automatic.url == jpg && automatic.notes.isEmpty, "Automatic writes it: \(automatic)")
    guard let source = CGImageSourceCreateWithURL(jpg as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    else { throw TestFailure.failed("The file should be an image") }
    try expect(CGImageSourceGetType(source) as String? == "public.jpeg", "A JPEG")
    try expect(properties[kCGImagePropertyPixelWidth] as? Int == 320 && properties[kCGImagePropertyPixelHeight] as? Int == 180, "The size of the video: \(properties)")
    let bytes = (try? jpg.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
    try expect(bytes <= RecordingThumbnailExporter.sizeLimit, "Under 2 MB: \(bytes)")

    // A frame chosen from the recording, mapped into the export (12 s is 2 s in).
    try? FileManager.default.removeItem(at: jpg)
    let chosen = await RecordingThumbnailExporter.writeThumbnail(forVideoAt: video, thumbnail: .sourceTime(12), timeMap: timeMap, lowerThird: nil)
    try expect(chosen.url == jpg && chosen.notes.isEmpty, "A chosen frame is written: \(chosen)")

    // A frame that was cut out: one is picked, and the user is told.
    try? FileManager.default.removeItem(at: jpg)
    let cut = await RecordingThumbnailExporter.writeThumbnail(forVideoAt: video, thumbnail: .sourceTime(3), timeMap: timeMap, lowerThird: nil)
    try expect(cut.url == jpg && cut.notes.count == 1, "A cut frame is replaced and said: \(cut)")

    // A video that is not there is a note, not a crash.
    let missing = FileManager.default.temporaryDirectory.appendingPathComponent("LecternNoSuchVideo-\(UUID().uuidString).mov")
    let failed = await RecordingThumbnailExporter.writeThumbnail(forVideoAt: missing, thumbnail: .automatic, timeMap: timeMap, lowerThird: nil)
    try expect(failed.url == nil && failed.notes.count == 1, "Nothing to take it from: \(failed)")
}

private func cut(_ start: Double, _ end: Double) -> RecordingEditCut {
    RecordingEditCut(startTime: start, endTime: end, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
}

/// A chosen frame is a time of the recording. With cuts moved and footage taken
/// out, the export's own time for it is where the edit plays it.
func testThumbnailTimeMapFollowsMovedCutsAndRemovals() throws {
    let a = cut(0, 4), b = cut(4, 8), c = cut(8, 12)
    let moved = RecordingEditDecision(cuts: [a, b, c], order: [c.id, a.id, b.id])
    // The export's map, as the pipeline makes it, and the editor's own.
    let exported = RecordingEditTimeMap(kept: moved.flattened().keptPieces())
    let direct = RecordingEditTimeMap(kept: moved.keptPieces())
    let flatStarts = exported.pieces.map(\.cut.startTime)
    try expect(exported == direct || flatStarts == direct.pieces.map(\.cut.startTime), "Flattening keeps the play order")
    try expect(exported.outputTime(forSource: 9) == 1, "Cut C plays first: 9 s is 1 s in: \(String(describing: exported.outputTime(forSource: 9)))")
    try expect(exported.outputTime(forSource: 2) == 6, "Then A: 2 s is 6 s in")
    try expect(exported.outputTime(forSource: 5) == 9, "Then B: 5 s is 9 s in")
    try expect(exported.outputDuration == 12, "Nothing is lost")

    // Footage taken out of the middle of a moved cut.
    let removal = RecordingEditRemoval(startTime: 1, endTime: 3)
    let trimmed = RecordingEditDecision(cuts: [a, b, c], removals: [removal], order: [c.id, a.id, b.id])
    let map = RecordingEditTimeMap(kept: trimmed.flattened().keptPieces())
    try expect(map.outputTime(forSource: 2) == nil, "A frame inside the removal has no place")
    try expect(map.outputTime(forSource: 3.5) == 4 + 1 + 0.5, "After the removal: C (4 s), then A's first second, then 0.5 s of its second piece")
    try expect(map.outputTime(forSource: 9) == 1, "C is still first")
    try expect(abs(map.outputDuration - 10) < 0.001, "Two seconds shorter: \(map.outputDuration)")
}

/// Frames whose grey level says when they are: 20 in the first second, 70 in the
/// second, 120 in the third and 170 in the fourth.
private func writeLevelMovie() async throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("LecternThumbnailLevels-\(UUID().uuidString).mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    guard writer.startWriting() else { throw TestFailure.failed("Could not write a test movie") }
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<40 {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 320, 180, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { throw TestFailure.failed("Could not make a test frame") }
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(20 + 50 * (frame / 10)), CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 40, timescale: 10))
    await writer.finishWriting()
    try expect(writer.status == .completed, "The test movie should be written")
    return url
}

private func greyLevel(ofImageAt url: URL) throws -> Int {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw TestFailure.failed("The thumbnail should be an image")
    }
    // The middle of the picture, drawn into one pixel.
    var pixel = [UInt8](repeating: 0, count: 4)
    pixel.withUnsafeMutableBytes { buffer in
        let context = CGContext(
            data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
    }
    return Int(pixel[0])
}

/// "Use current frame" on an edit whose cuts were moved: the picture is the one
/// that was under the playhead, found at the place the export plays it.
func testThumbnailOfAChosenFrameInAMovedEdit() async throws {
    let video = try await writeLevelMovie()
    let jpg = RecordingThumbnailExporter.url(forVideoAt: video)
    defer {
        try? FileManager.default.removeItem(at: video)
        try? FileManager.default.removeItem(at: jpg)
    }
    // The export plays 20 s to 22 s of the take first, and 10 s to 12 s after.
    let first = cut(20, 22), second = cut(10, 12)
    let decision = RecordingEditDecision(cuts: [second, first], order: [first.id, second.id])
    let timeMap = RecordingEditTimeMap(kept: decision.flattened().keptPieces())

    func level(at source: Double) async throws -> Int {
        try? FileManager.default.removeItem(at: jpg)
        let result = await RecordingThumbnailExporter.writeThumbnail(forVideoAt: video, thumbnail: .sourceTime(source), timeMap: timeMap, lowerThird: nil)
        try expect(result.url == jpg && result.notes.isEmpty, "Written without a note at \(source) s: \(result)")
        return try greyLevel(ofImageAt: jpg)
    }
    func near(_ value: Int, _ expected: Int) -> Bool { abs(value - expected) <= 15 }

    // 20.5 s is 0.5 s into the export (level 20); 10.5 s is 2.5 s in (level 120).
    let early = try await level(at: 20.5)
    let late = try await level(at: 10.5)
    try expect(near(early, 20), "The frame is from the start of the export: \(early)")
    try expect(near(late, 120), "And this from its third second, not its first: \(late)")
    // Were the map ignored, 10.5 s would be level 20 or off the end.
    try expect(!near(late, early), "The two frames differ")
}

/// "Use current frame" on an edit with an intro: the picture is found after the
/// intro, where the export plays that footage.
func testThumbnailOfAChosenFrameAfterAnIntro() async throws {
    let video = try await writeLevelMovie()
    let jpg = RecordingThumbnailExporter.url(forVideoAt: video)
    defer {
        try? FileManager.default.removeItem(at: video)
        try? FileManager.default.removeItem(at: jpg)
    }
    // The export plays a 1.5 s intro, then 5 s to 7 s of the take.
    let source = RecordingClipSource(folder: "Other", file: "other.mov", label: "Other", length: 10)
    let intro = RecordingSequenceClip(source: source, position: .start, clipEnd: 1.5)
    let decision = RecordingEditDecision(cuts: [cut(5, 7)], clips: [intro])
    let flat = decision.flattened()
    let timeMap = RecordingEditTimeMap(kept: flat.keptPieces(), insertions: flat.clips.insertions)
    try expect(timeMap.outputTime(forSource: 6) == 2.5, "One second into the take is 2.5 s into the export")

    try? FileManager.default.removeItem(at: jpg)
    let result = await RecordingThumbnailExporter.writeThumbnail(
        forVideoAt: video, thumbnail: .sourceTime(6), timeMap: timeMap, lowerThird: nil
    )
    try expect(result.url == jpg && result.notes.isEmpty, "Written without a note: \(result)")
    let level = try greyLevel(ofImageAt: jpg)
    // 2.5 s is in the third second (level 120); 1 s, where the intro is ignored, would be 70.
    try expect(abs(level - 120) <= 15, "The frame is from after the intro: \(level)")
}

func testThumbnailTravelsWithTheNamedCopy() throws {
    try expect(RecordingDeliveryExporter.sidecarExtensions.contains("jpg"), "The picture goes with the copy")
}

/// The thumbnail keeps clear of the name caption and the pictures over the video, and
/// goes ahead if that would leave nothing.
func testThumbnailAvoidsSeveralStretches() throws {
    func candidate(_ time: Double, quality: Double) -> ThumbnailCandidate {
        ThumbnailCandidate(time: time, hasFace: true, eyeOpenness: 0.2, quality: quality)
    }
    let all = [candidate(1, quality: 0.9), candidate(4, quality: 0.8), candidate(8, quality: 0.5)]
    let picked = RecordingThumbnailPicker.pick(all, duration: 12, avoidingAll: [0...2, 3...5])
    try expect(picked == 8, "Clear of both stretches, even at lower quality: \(picked)")
    try expect(RecordingThumbnailPicker.pick(all, duration: 12, avoidingAll: []) == 1, "With none to avoid the best wins")
    try expect(RecordingThumbnailPicker.pick(all, duration: 12, avoidingAll: [0...9]) == 1, "If they cover everything they are ignored")
    try expect(
        RecordingThumbnailPicker.pick(all, duration: 12, avoiding: 0.5...2) == RecordingThumbnailPicker.pick(all, duration: 12, avoidingAll: [0.5...2]),
        "One stretch gives the same answer both ways"
    )
    let faceless = [ThumbnailCandidate(time: 1, hasFace: false, eyeOpenness: nil, quality: nil)]
    let moved = RecordingThumbnailPicker.pick(faceless, duration: 20, avoidingAll: [0...6, 6.05...9])
    try expect(abs(moved - 9.1) < 0.001, "With no face the fallback moves past each stretch: \(moved)")
}
