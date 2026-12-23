import AVFoundation
import CoreImage
import Foundation

// MARK: - A clip made for the tests

/// A clip whose grey level says when it is: `level(second)` for every frame of
/// that second, so that a picture says which part of the clip it came from.
private func writeLevelClip(
    to url: URL, width: Int = 160, height: Int = 90, seconds: Int = 6, fps: Int = 10,
    level: (Int) -> UInt8 = { UInt8(30 + 40 * $0) }
) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    guard writer.startWriting() else { throw TestFailure.failed("Could not write a test clip") }
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<(seconds * fps) {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { throw TestFailure.failed("Could not make a test frame") }
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(level(frame / fps)), CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds * fps), timescale: CMTimeScale(fps)))
    await writer.finishWriting()
    try expect(writer.status == .completed, "The test clip should be written")
}

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-feeder-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func resolved(
    _ url: URL, span: RecordingTimeSpan, clipStart: Double = 0, fit: RecordingClipFit = .fill, framing: RecordingTakeFraming? = nil
) async throws -> ResolvedCutaway {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw TestFailure.failed("No picture track") }
    let source = RecordingClipSource(folder: "Project - Intro", file: url.lastPathComponent, label: "Intro", length: 6)
    let cutaway = RecordingCutaway(source: source, span: span, clipStart: clipStart, fit: fit)
    return ResolvedCutaway(cutaway: cutaway, url: url, asset: asset, track: track, framing: framing)
}

/// The grey level of one pixel of an image, read as an export is: Core Image
/// coordinates, from the bottom left.
private func level(of image: CIImage, x: Int, y: Int) -> Int {
    var pixel = [UInt8](repeating: 0, count: 4)
    CIContext().render(
        image, toBitmap: &pixel, rowBytes: 4,
        bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
        colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
    )
    return Int(pixel[1])
}

private func closeTo(_ a: Int, _ b: Int, by tolerance: Int = 14) -> Bool {
    abs(a - b) <= tolerance
}

private let wholeTake = [OverlayTimePiece(sourceStart: 0, sourceEnd: 20, outputStart: 0)]
private let feederSize = CGSize(width: 160, height: 90)

// MARK: - Tests

/// Fill covers the frame and crops, Fit shows all of it with bars, and a clip with
/// bars of its own is cut to its real picture first.
func testCutawayFramingFillsAndFits() throws {
    let output = CGSize(width: 1920, height: 1080)
    let clip43 = CGSize(width: 640, height: 480)

    let fill = try XCTUnwrap(CutawayFraming.placement(sourceSize: clip43, output: output, fit: .fill), "fill")
    try expect(fill.destination == CGRect(origin: .zero, size: output), "Fill covers the frame")
    try expect(fill.crop == CGRect(x: 0, y: 60, width: 640, height: 360), "A 4:3 clip is cropped to 16:9, from the middle: \(fill.crop)")

    let fit = try XCTUnwrap(CutawayFraming.placement(sourceSize: clip43, output: output, fit: .fit), "fit")
    try expect(fit.crop == CGRect(origin: .zero, size: clip43), "Fit shows all of it")
    try expect(fit.destination == CGRect(x: 240, y: 0, width: 1440, height: 1080), "A 4:3 clip fitted into 16:9 has bars at the sides: \(fit.destination)")

    let phone = try XCTUnwrap(CutawayFraming.placement(sourceSize: CGSize(width: 1080, height: 1920), output: output, fit: .fit), "phone")
    try expect(abs(phone.destination.width - 607.5) < 0.001 && phone.destination.height == 1080, "A vertical clip fitted: \(phone.destination)")
    let tall = CGSize(width: 1080, height: 1920)
    let upright = try XCTUnwrap(CutawayFraming.placement(sourceSize: tall, output: tall, fit: .fill), "same shape")
    try expect(
        upright.crop.origin == .zero && upright.crop.width == 1080 && abs(upright.crop.height - 1920) < 0.001,
        "The same shape needs no crop: \(upright.crop)"
    )

    // Bars built into the clip's picture: only the real picture is used.
    let bars = CGRect(x: 0, y: 60, width: 640, height: 360)
    let barred = try XCTUnwrap(CutawayFraming.placement(sourceSize: clip43, content: bars, output: output, fit: .fit), "barred")
    try expect(barred.crop == bars && barred.destination == CGRect(origin: .zero, size: output), "Bars of the clip's own are left out: \(barred)")

    // A crop chosen by hand: twice as close, left of centre, kept inside the picture.
    let manual = ManualFrame(zoom: 2, centreX: 0, centreY: 0.5)
    let zoomed = try XCTUnwrap(CutawayFraming.placement(sourceSize: clip43, output: output, fit: .fill, manual: manual), "manual")
    try expect(zoomed.crop == CGRect(x: 0, y: 150, width: 320, height: 180), "Zoomed, and held inside the picture: \(zoomed.crop)")

    try expect(CutawayFraming.placement(sourceSize: .zero, output: output, fit: .fill) == nil, "Nothing to place")
    try expect(
        CutawayFraming.coreImageRect(CGRect(x: 10, y: 20, width: 30, height: 40), inHeight: 100) == CGRect(x: 10, y: 40, width: 30, height: 40),
        "From the top left to the bottom left"
    )
}

/// The picture is the clip's frame at `clipStart` plus how far through the
/// stretch the export is, holds at the end of the clip, and reads again after a
/// stretch that was moved.
func testCutawayFeederGivesTheRightFrame() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("clip.mov")
    try await writeLevelClip(to: url)

    // The clip's seconds are grey 30, 70, 110, 150, 190, 230. It starts 1 s in.
    let item = try await resolved(url, span: RecordingTimeSpan(start: 2, end: 5), clipStart: 1)
    let feeder = CutawayFeeder(items: [item], pieces: wholeTake, outputSize: feederSize, aspect: .original)
    defer { feeder.finish() }
    try expect(feeder.activeRanges == [2...5], "It shows from 2 s to 5 s: \(feeder.activeRanges)")
    try expect(feeder.picture(atOutput: 1.0) == nil, "Not before it")
    let first = try XCTUnwrap(feeder.picture(atOutput: 2.05), "first")
    try expect(first.extent == CGRect(origin: .zero, size: feederSize), "It is the size of the export: \(first.extent)")
    try expect(closeTo(level(of: first, x: 80, y: 45), 70), "A second in: \(level(of: first, x: 80, y: 45))")
    let second = try XCTUnwrap(feeder.picture(atOutput: 3.5), "second")
    try expect(closeTo(level(of: second, x: 80, y: 45), 110), "2.5 s in: \(level(of: second, x: 80, y: 45))")
    let third = try XCTUnwrap(feeder.picture(atOutput: 4.9), "third")
    try expect(closeTo(level(of: third, x: 80, y: 45), 150), "3.9 s in: \(level(of: third, x: 80, y: 45))")
    try expect(feeder.picture(atOutput: 5.0) == nil, "Not after it")

    // The clip is only 6 s long, so a stretch that runs past it holds the last picture.
    let long = try await resolved(url, span: RecordingTimeSpan(start: 8, end: 14), clipStart: 4)
    let holding = CutawayFeeder(items: [long], pieces: wholeTake, outputSize: feederSize, aspect: .original)
    defer { holding.finish() }
    let last = try XCTUnwrap(holding.picture(atOutput: 8.5), "4.5 s in")
    try expect(closeTo(level(of: last, x: 80, y: 45), 190), "4.5 s in: \(level(of: last, x: 80, y: 45))")
    let held = try XCTUnwrap(holding.picture(atOutput: 13.5), "held")
    try expect(closeTo(level(of: held, x: 80, y: 45), 230), "The last picture holds: \(level(of: held, x: 80, y: 45))")
}

/// Where a cut was moved, the same cutaway plays in two places, and carries on
/// where it left off.
func testCutawayFeederCarriesOnAfterAMovedCut() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("clip.mov")
    try await writeLevelClip(to: url)

    // The take plays 10 s to 20 s first, then 0 s to 10 s.
    let pieces = [
        OverlayTimePiece(sourceStart: 10, sourceEnd: 20, outputStart: 0),
        OverlayTimePiece(sourceStart: 0, sourceEnd: 10, outputStart: 10)
    ]
    let item = try await resolved(url, span: RecordingTimeSpan(start: 8, end: 12))
    let feeder = CutawayFeeder(items: [item], pieces: pieces, outputSize: feederSize, aspect: .original)
    defer { feeder.finish() }
    try expect(feeder.activeRanges == [0...2, 18...20], "Two places, in play order: \(feeder.activeRanges)")
    let early = try XCTUnwrap(feeder.picture(atOutput: 0.5), "early")
    try expect(closeTo(level(of: early, x: 80, y: 45), 30), "The part after the join plays first, from the clip's start: \(level(of: early, x: 80, y: 45))")
    let later = try XCTUnwrap(feeder.picture(atOutput: 18.5), "later")
    try expect(closeTo(level(of: later, x: 80, y: 45), 110), "Then it carries on from 2 s in: \(level(of: later, x: 80, y: 45))")
    try expect(feeder.picture(atOutput: 10) == nil, "Nothing between")

    // A still screen sends no frame inside the first run: the clock fills it.
    let fills = RecordingFrameClock.fillTimes(after: 0, before: 4, rate: 30, active: feeder.activeRanges)
    try expect(!fills.isEmpty && fills.allSatisfy { $0 <= 2 }, "Fill frames are inside the cutaway only: \(fills.count)")
}

/// Fit leaves black bars, Fill does not, in the real pixels of a picture.
func testCutawayFeederFitAndFillInPixels() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("square.mov")
    try await writeLevelClip(to: url, width: 90, height: 90, seconds: 2) { _ in 200 }
    let size = CGSize(width: 160, height: 90)

    let fitted = try await resolved(url, span: RecordingTimeSpan(start: 0, end: 2), fit: .fit)
    let fitFeeder = CutawayFeeder(items: [fitted], pieces: wholeTake, outputSize: size, aspect: .original)
    defer { fitFeeder.finish() }
    let bars = try XCTUnwrap(fitFeeder.picture(atOutput: 0.5), "fit")
    try expect(level(of: bars, x: 10, y: 45) < 10, "Black at the side: \(level(of: bars, x: 10, y: 45))")
    try expect(closeTo(level(of: bars, x: 80, y: 45), 200), "The picture in the middle: \(level(of: bars, x: 80, y: 45))")

    let filled = try await resolved(url, span: RecordingTimeSpan(start: 0, end: 2), fit: .fill)
    let fillFeeder = CutawayFeeder(items: [filled], pieces: wholeTake, outputSize: size, aspect: .original)
    defer { fillFeeder.finish() }
    let covered = try XCTUnwrap(fillFeeder.picture(atOutput: 0.5), "fill")
    try expect(closeTo(level(of: covered, x: 10, y: 45), 200) && closeTo(level(of: covered, x: 150, y: 5), 200), "The picture to every edge")
}

/// The clips are looked for before the export: a missing one, a changed one and one
/// that would need turning are left out with a note, the rest are ready.
func testCutawayClipsAreCheckedBeforeTheExport() async throws {
    let project = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: project) }
    let take = project.appendingPathComponent("Project - Intro", isDirectory: true)
    try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
    let file = "CameraRecord_2026-12-09_21-30-00.mov"
    try await writeLevelClip(to: take.appendingPathComponent(file))

    func cutaway(_ source: RecordingClipSource) -> RecordingCutaway {
        RecordingCutaway(source: source, span: RecordingTimeSpan(start: 1, end: 3))
    }
    let good = RecordingClipSource(folder: "Project - Intro", file: file, label: "Intro", length: 6)
    let framing = RecordingTakeFraming(contentRect: FramingRect(x: 0, y: 0.1, width: 1, height: 0.8))
    try framing.write(forRecordingAt: take.appendingPathComponent(file), sessionDirectory: take)

    var notes: [String] = []
    let found = await CutawayClips.resolve([cutaway(good)], inProject: project, notes: &notes)
    try expect(found.count == 1 && notes.isEmpty, "A clip that is there is ready: \(notes)")
    try expect(found.first?.framing?.contentRect == framing.contentRect, "Its own framing is read")

    let missing = RecordingClipSource(folder: "Project - Gone", file: "CameraRecord_nothing.mov", label: "Outro", length: 6)
    let changed = RecordingClipSource(folder: "Project - Intro", file: file, label: "Old intro", length: 20)
    let several = await CutawayClips.resolve(
        [cutaway(good), cutaway(missing), cutaway(missing), cutaway(changed)], inProject: project, notes: &notes
    )
    try expect(several.count == 1, "Only the one that is there is used: \(several.count)")
    try expect(notes.count == 2, "One note for each clip, however often it is used: \(notes)")
    try expect(notes[0].contains("Outro") && notes[0].contains("missing"), "The missing one is named: \(notes[0])")
    try expect(notes[1].contains("Old intro") && notes[1].contains("not the file that was added"), "The changed one is named: \(notes[1])")

    var turned: [String] = []
    let sideways = await CutawayClips.resolve(
        [cutaway(good)], inProject: project, notes: &turned,
        probe: { _ in RecordingClipSource.Probe(duration: 6, size: CGSize(width: 160, height: 90), isUpright: false) }
    )
    try expect(sideways.isEmpty && turned.count == 1 && turned[0].contains("Import it again"), "A turned clip is refused: \(turned)")
}

/// With no cutaway there is nothing to ask a clip for, and the clock draws nothing.
func testNoCutawaysMeansNoFeeder() throws {
    let feeder = CutawayFeeder(items: [], pieces: wholeTake, outputSize: feederSize, aspect: .original)
    try expect(feeder.isEmpty && feeder.activeRanges.isEmpty && feeder.picture(atOutput: 3) == nil, "An empty feeder gives nothing")
    try expect(RecordingFrameClock.fillTimes(after: 0, before: 10, rate: 30, active: feeder.activeRanges).isEmpty, "No fill frames")
}
