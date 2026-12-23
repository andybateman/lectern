//
//  SequenceClipRenderTests.swift
//  Lectern
//
//  What the export needs of clips played in sequence that can be held without
//  rendering: that a clip which cannot be played stops the export and says why,
//  that the logo stays off the clips unless asked, that the name caption waits
//  for the take, and that pictures ride on the take's footage across a clip.
//

import AVFoundation
import CoreImage
import Foundation

private func writeFlatClip(to url: URL, seconds: Int = 6) async throws {
    let width = 160
    let height = 90
    let fps = 10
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
        memset(CVPixelBufferGetBaseAddress(buffer), 90, CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds * fps), timescale: CMTimeScale(fps)))
    await writer.finishWriting()
    try expect(writer.status == .completed, "The test clip should be written")
}

func testSequenceClipsAreCheckedBeforeTheExport() async throws {
    let project = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-sequence-\(UUID().uuidString)")
    let take = project.appendingPathComponent("Project - Intro", isDirectory: true)
    try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: project) }
    let file = "CameraRecord_2026-12-09_21-30-00.mov"
    try await writeFlatClip(to: take.appendingPathComponent(file))

    func clip(_ source: RecordingClipSource) -> RecordingSequenceClip {
        RecordingSequenceClip(source: source, position: .start, clipEnd: 4)
    }
    let good = RecordingClipSource(folder: "Project - Intro", file: file, label: "Intro", length: 6)
    let found = await SequenceClips.check([clip(good)], inProject: project)
    try expect(found.problems.isEmpty && found.found.count == 1, "A clip that is there is ready: \(found.problems)")
    try expect(found.found.first?.clip.source == good, "And is the one asked for")

    let missing = RecordingClipSource(folder: "Project - Gone", file: "CameraRecord_nothing.mov", label: "Outro", length: 6)
    let changed = RecordingClipSource(folder: "Project - Intro", file: file, label: "Old intro", length: 20)
    let several = await SequenceClips.check([clip(good), clip(missing), clip(missing), clip(changed)], inProject: project)
    try expect(several.problems.count == 2, "One line for each clip, however often it is used: \(several.problems)")
    try expect(several.problems[0].contains("Outro") && several.problems[0].contains("missing"), "The missing one is named: \(several.problems[0])")
    try expect(several.problems[1].contains("Old intro") && several.problems[1].contains("not the file that was added"), "The changed one is named")
    try expect(several.found.count == 1, "The good one is still found")

    let refusal = SequenceClips.refusal(for: several.problems)
    try expect(refusal.hasPrefix("The video was not exported"), "It says nothing was made: \(refusal)")
    try expect(refusal.contains("Outro") && refusal.contains("Old intro"), "And names every clip: \(refusal)")
    try expect(!refusal.contains("\u{2014}"), "No em dash")

    let sideways = await SequenceClips.check(
        [clip(good)], inProject: project,
        probe: { _ in RecordingClipSource.Probe(duration: 6, size: CGSize(width: 160, height: 90), isUpright: false) }
    )
    try expect(sideways.found.isEmpty && sideways.problems.count == 1 && sideways.problems[0].contains("Import it again"), "A turned clip stops it")
    let unreadable = await SequenceClips.check([clip(good)], inProject: project, probe: { _ in nil })
    // A probe that finds nothing means the length cannot be checked either, so it counts as changed.
    try expect(unreadable.found.isEmpty && unreadable.problems.count == 1, "An unreadable clip stops it: \(unreadable.problems)")

    // From a decision and the take's own place: the project is the take folder's parent.
    let recording = project.appendingPathComponent("Project - Main/CameraRecord_2026-12-10_09-00-00.mov")
    try FileManager.default.createDirectory(at: recording.deletingLastPathComponent(), withIntermediateDirectories: true)
    let withMissing = RecordingEditDecision(
        cuts: [RecordingEditCut(
            startTime: 0, endTime: 10, layoutMode: .screenFullScreen,
            cameraFrame: .defaultCameraFrame, cameraShape: .circle
        )],
        clips: [clip(missing)]
    )
    let problems = await SequenceClips.problems(in: withMissing, forRecordingAt: recording)
    try expect(problems.count == 1, "Found from the take's own place: \(problems)")
    let none = await SequenceClips.problems(in: RecordingEditDecision(cuts: withMissing.cuts), forRecordingAt: recording)
    try expect(none.isEmpty, "No clips, nothing to check")
}

func testLogoChoiceIsWrittenAsBeforeUnlessTicked() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let plain = try encoder.encode(LogoChoice(presetID: "abc", name: "Mark"))
    try expect(String(bytes: plain, encoding: .utf8) == #"{"name":"Mark","presetID":"abc"}"#, "Unticked, the bytes are build 0.35's")
    let ticked = try encoder.encode(LogoChoice(presetID: "abc", name: "Mark", showsOverClips: true))
    try expect(String(bytes: ticked, encoding: .utf8) == #"{"name":"Mark","presetID":"abc","showsOverClips":true}"#, "Ticked, one key more")
    let old = try JSONDecoder().decode(LogoChoice.self, from: Data(#"{"name":"Mark","presetID":"abc"}"#.utf8))
    try expect(old == LogoChoice(presetID: "abc", name: "Mark") && !old.showsOverClips, "An earlier record reads as unticked")
    let back = try JSONDecoder().decode(LogoChoice.self, from: ticked)
    try expect(back.showsOverClips, "And the tick comes back")
}

func testLogoStaysOffTheClipsUnlessAsked() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-logoclips-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = LogoLibrary(directory: folder)
    let source = folder.appendingPathComponent("source.png")
    try drawnPNG(at: source, width: 64, height: 64, square: CGRect(x: 0, y: 0, width: 64, height: 64))
    let preset = try library.add(name: "Test", from: source)

    let clips = [0.0...4.0, 20.0...24.0]
    func overlays(showsOverClips: Bool) throws -> RecordingFrameOverlays {
        var settings = RecordingExportSettings.default
        settings.logo = LogoChoice(presetID: preset.id, name: preset.name, showsOverClips: showsOverClips)
        var notes: [String] = []
        guard let made = RecordingFrameOverlays.make(
            settings: settings, frameSize: CGSize(width: 640, height: 360), nameCaptionEnabled: false,
            library: library, clipRanges: clips, notes: &notes
        ) else { throw TestFailure.failed("A chosen logo gives overlays") }
        return made
    }

    func opacity(_ made: RecordingFrameOverlays, at time: Double) -> Double? {
        made.layers.first.flatMap { RecordingFrameOverlays.opacity(of: $0, atOutput: time) }
    }
    let off = try overlays(showsOverClips: false)
    try expect(opacity(off, at: 2) == nil && opacity(off, at: 22) == nil, "Off over an intro and an outro")
    try expect(opacity(off, at: 4) == 1 && opacity(off, at: 10) == 1 && opacity(off, at: 19.99) == 1, "On over the take, from the first frame of it")
    try expect(opacity(off, at: 0) == nil, "Off at the very first frame of an intro")
    let on = try overlays(showsOverClips: true)
    try expect(opacity(on, at: 2) == 1 && opacity(on, at: 22) == 1, "Ticked, it stays on over the clips")

    // Nothing asked of it without clips: the layer is as it was.
    var settings = RecordingExportSettings.default
    settings.logo = LogoChoice(presetID: preset.id, name: preset.name)
    var notes: [String] = []
    let plain = RecordingFrameOverlays.make(
        settings: settings, frameSize: CGSize(width: 640, height: 360), nameCaptionEnabled: false, library: library, notes: &notes
    )
    try expect(plain?.layers.first?.hidden.isEmpty == true, "No clips, nothing hidden")
}

func testNameCaptionStartsOnTheTakeAfterAnIntro() throws {
    var configuration = LowerThirdConfiguration(name: "A. Speaker", role: "Role", visibleSeconds: 5, startDelay: 1, themeID: "slate")
    let intro = 8.0
    // The window of a take with no intro, and of the same take after one.
    let alone = try XCTUnwrap(LowerThirdTiming.window(for: configuration, exportDuration: 30), "a window")
    configuration.startDelay += intro
    let after = try XCTUnwrap(LowerThirdTiming.window(for: configuration, exportDuration: 30 + intro), "a window after an intro")
    try expect(alone.lowerBound == 1 && alone.upperBound == 6, "As ever: \(alone)")
    try expect(after.lowerBound == 9 && after.upperBound == 14, "Shifted by the intro, as long: \(after)")
    let state = LowerThirdTiming.state(at: 3, for: configuration, exportDuration: 30 + intro)
    try expect(state.opacity == 0, "Not on screen over the intro")

    // An intro and nothing else: a take too short for the caption keeps none.
    let short = LowerThirdTiming.window(for: configuration, exportDuration: 1.5)
    try expect(short == nil, "Too short is still too short")
}

func testPicturesRideOnTheTakeAcrossAClip() throws {
    let kept = [RecordingEditCut(
        startTime: 0, endTime: 20, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )]
    let intro = RecordingProgramme.Insertion(id: UUID(), position: .start, duration: 4)
    let middle = RecordingProgramme.Insertion(id: UUID(), position: .before(7), duration: 3)
    let map = RecordingEditTimeMap(kept: kept, insertions: [intro, middle])

    // A picture over 5 s to 9 s of the take: it waits for the intro and is
    // split by the clip, and what plays of it is 4 s.
    let runs = OverlayTiming.runs(forSource: 5, to: 9, in: map.overlayPieces)
    try expect(runs.count == 2, "Two runs, one each side of the clip: \(runs)")
    try expect(runs[0].output == 9...11 && runs[1].output == 14...16, "At 9 to 11 s and 14 to 16 s: \(runs.map(\.output))")
    try expect(runs[0].elapsedBefore == 0 && runs[1].elapsedBefore == 2, "And its fades follow the picture's own time")
    try expect(OverlayTiming.total(of: runs) == 4, "Four seconds play")
    // The runs come from the very pieces the render stamps frames with.
    let programme = RecordingProgramme.resolve(kept, totalDuration: 20, hasCamera: true, insertions: [intro, middle])
    let renderPieces = programme.resolvedCuts.map {
        OverlayTimePiece(sourceStart: $0.startSeconds, sourceEnd: $0.endSeconds, outputStart: $0.outputStartSeconds)
    }
    try expect(renderPieces == map.overlayPieces, "The render and the editor agree")
    try expect(programme.takeRanges == [4.0...11.0, 14.0...27.0], "The take's own footage, either side of the clips: \(programme.takeRanges)")
}
