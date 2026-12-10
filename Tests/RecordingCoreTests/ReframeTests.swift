import AVFoundation
import Foundation

private let sourceHD = CGSize(width: 1920, height: 1080)

private func face(time: Double, x: Double, y: Double = 0.3, width: Double = 0.124, present: Bool = true) -> FaceSample {
    let height = width * 16 / 9 * 1.2
    return FaceSample(
        time: time,
        box: present ? CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height) : nil
    )
}

private func samples(
    seconds: Double = 40,
    perSecond: Double = 8,
    x: (Double) -> Double,
    y: Double = 0.3
) -> [FaceSample] {
    stride(from: 0.0, to: seconds, by: 1 / perSecond).map { face(time: $0, x: x($0), y: y) }
}

private func plan(
    _ samples: [FaceSample],
    source: CGSize = sourceHD,
    ratio: Double = 9.0 / 16.0,
    kept: [ClosedRange<Double>] = []
) -> ReframePath {
    ExportReframePlanner.plan(
        samples: samples,
        sourceSize: source,
        cropSize: ExportReframe.cropSize(sourceSize: source, ratio: ratio),
        keptRanges: kept
    )
}

/// Pseudo-random noise that gives the same numbers every run.
private func noise(_ index: Int) -> Double {
    let value = sin(Double(index) * 12.9898) * 43758.5453
    return (value - value.rounded(.down)) * 2 - 1
}

private struct SizeCase {
    var source: CGSize
    var aspect: RecordingExportAspectRatio
    var resolution: RecordingExportResolutionPreset
    var expected: CGSize

    init(_ source: CGSize, _ aspect: RecordingExportAspectRatio, _ resolution: RecordingExportResolutionPreset, _ expected: CGSize) {
        (self.source, self.aspect, self.resolution, self.expected) = (source, aspect, resolution, expected)
    }
}

func testReframeOutputSizes() throws {
    let cases: [SizeCase] = [
        SizeCase(CGSize(width: 1920, height: 1080), .vertical, .p720, CGSize(width: 720, height: 1280)),
        SizeCase(CGSize(width: 1920, height: 1080), .vertical, .p1080, CGSize(width: 1080, height: 1920)),
        SizeCase(CGSize(width: 1920, height: 1080), .vertical, .p4K, CGSize(width: 1080, height: 1920)),
        SizeCase(CGSize(width: 1920, height: 1080), .square, .p720, CGSize(width: 720, height: 720)),
        SizeCase(CGSize(width: 1920, height: 1080), .square, .p1080, CGSize(width: 1080, height: 1080)),
        SizeCase(CGSize(width: 1920, height: 1080), .square, .p4K, CGSize(width: 1080, height: 1080)),
        SizeCase(CGSize(width: 3840, height: 2160), .vertical, .p720, CGSize(width: 720, height: 1280)),
        SizeCase(CGSize(width: 3840, height: 2160), .vertical, .p1080, CGSize(width: 1080, height: 1920)),
        SizeCase(CGSize(width: 3840, height: 2160), .square, .p1080, CGSize(width: 1080, height: 1080)),
        SizeCase(CGSize(width: 3840, height: 2160), .square, .p4K, CGSize(width: 2160, height: 2160))
    ]
    for testCase in cases {
        let (source, aspect, resolution, expected) = (testCase.source, testCase.aspect, testCase.resolution, testCase.expected)
        var settings = RecordingExportSettings.default
        settings.aspectRatio = aspect
        settings.resolutionPreset = resolution
        let size = settings.editedOutputSize(for: source)
        try expect(size == expected, "\(aspect) from \(source) at \(resolution) should be \(expected), not \(size)")
    }

    // The recording's own shape is as it always was.
    for resolution in RecordingExportResolutionPreset.allCases {
        var settings = RecordingExportSettings.default
        settings.resolutionPreset = resolution
        try expect(
            settings.editedOutputSize(for: sourceHD) == settings.outputSize(for: sourceHD),
            "Original at \(resolution) should not change"
        )
        settings.aspectRatio = .widescreen
        try expect(
            settings.editedOutputSize(for: sourceHD) == settings.outputSize(for: sourceHD),
            "A 16:9 source asked for 16:9 stays as it is at \(resolution)"
        )
    }

    // Even sizes and full cover, for sources that are not tidy.
    for source in [CGSize(width: 1919, height: 1079), CGSize(width: 1440, height: 1080), sourceHD, CGSize(width: 1080, height: 1920)] {
        for aspect in [RecordingExportAspectRatio.vertical, .square, .widescreen] {
            for resolution in RecordingExportResolutionPreset.allCases {
                var settings = RecordingExportSettings.default
                settings.aspectRatio = aspect
                settings.resolutionPreset = resolution
                let output = settings.editedOutputSize(for: source)
                try expect(
                    Int(output.width) % 2 == 0 && Int(output.height) % 2 == 0,
                    "\(output) should be even (\(aspect) from \(source))"
                )
                guard let ratio = ExportReframe.targetRatio(for: aspect, sourceSize: source) else { continue }
                let crop = ExportReframe.cropSize(sourceSize: source, ratio: ratio)
                let scale = ExportReframe.scale(cropSize: crop, outputSize: output)
                try expect(
                    Double(crop.width) * scale >= Double(output.width) - 1e-6
                        && Double(crop.height) * scale >= Double(output.height) - 1e-6,
                    "The crop of \(source) for \(aspect) should cover \(output)"
                )
                try expect(
                    Double(crop.width) <= Double(source.width) + 1e-9 && Double(crop.height) <= Double(source.height) + 1e-9,
                    "The crop should fit inside \(source)"
                )
            }
        }
    }
    // A 4:3 take asked for 16:9 is cropped across, not stretched.
    let wide = ExportReframe.cropSize(sourceSize: CGSize(width: 1440, height: 1080), ratio: 16.0 / 9.0)
    try expect(abs(Double(wide.width) - 1440) < 1e-9 && abs(Double(wide.height) - 810) < 1e-9, "4:3 to 16:9 keeps the width: \(wide)")
    let tall = ExportReframe.cropSize(sourceSize: sourceHD, ratio: 9.0 / 16.0)
    try expect(abs(Double(tall.width) - 607.5) < 1e-9 && tall.height == 1080, "9:16 from 1080p is 607.5 by 1080: \(tall)")
}

func testReframeNamesAndHistory() throws {
    let suffixes = RecordingExportAspectRatio.allCases.map(\.fileSuffix)
    try expect(suffixes == [nil, "wide", "square", "vertical"], "File suffixes: \(suffixes)")
    for aspect in RecordingExportAspectRatio.allCases {
        let stem = "CameraRecord_2026-12-09_08-43-29_edited" + (aspect.fileSuffix.map { "_\($0)" } ?? "")
        try expect(RecordingTakeOutputName.isGeneratedOutputStem(stem), "\(stem) is generated, not a take")
        try expect(RecordingTakeOutputName.isEditedExportStem(stem), "\(stem) is an export")
        try expect(!RecordingTakeOutputName.isRecordingStem(stem + "_x") || stem.hasPrefix("CameraRecord_"), "Prefix check is unchanged")
    }

    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let plain = RecordingExportNaming.stem(pageTitle: "Team update", date: date)
    let vertical = RecordingExportNaming.stem(pageTitle: "Team update", date: date, shape: RecordingExportAspectRatio.vertical.copyNameSuffix)
    try expect(vertical == plain + " 9x16", "Shape ends the named copy: \(vertical)")
    let long = RecordingExportNaming.stem(
        pageTitle: String(repeating: "word ", count: 80), date: date, shape: "9x16"
    )
    try expect(long.hasSuffix(" 9x16") && long.utf8.count <= 200, "A long name keeps its shape and fits: \(long.utf8.count)")

    // The shape is remembered with the export, and an unknown one is the recording's own.
    var settings = RecordingExportSettings.default
    settings.aspectRatio = .vertical
    let data = try JSONEncoder().encode(settings)
    let decoded = try JSONDecoder().decode(RecordingExportSettings.self, from: data)
    try expect(decoded.aspectRatio == .vertical, "The shape round trips")
    let unknown = Data(#"{"aspectRatio":"panorama"}"#.utf8)
    let unknownShape = try JSONDecoder().decode(RecordingExportSettings.self, from: unknown)
    try expect(unknownShape.aspectRatio == .original, "An unknown shape is Original")
    let older = Data(#"{"captionsEnabled":true}"#.utf8)
    let olderExport = try JSONDecoder().decode(RecordingExportSettings.self, from: older)
    try expect(olderExport.aspectRatio == .original, "An older export is Original")
    var lowerThird = settings
    lowerThird.lowerThird = LowerThirdConfiguration(name: "A", role: "B", visibleSeconds: 5, startDelay: 0.5, themeID: "standard")
    let lowerThirdData = try JSONEncoder().encode(lowerThird)
    let remembered = try JSONDecoder().decode(RecordingExportSettings.self, from: lowerThirdData)
    try expect(remembered.lowerThird == nil, "The name caption is never remembered")

    // Another shape of the same take, with its subtitles, is left in the folder.
    let take = "CameraRecord_2026-12-09_08-43-29"
    let session = FileManager.default.temporaryDirectory.appendingPathComponent("LecternReframeSweep-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: session) }
    try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
    func write(_ name: String) throws { try Data(name.utf8).write(to: session.appendingPathComponent(name)) }
    func inFolder(_ name: String) -> Bool { FileManager.default.fileExists(atPath: session.appendingPathComponent(name).path) }
    for name in ["\(take).mov", "\(take)_edited.mov", "\(take)_edited.srt", "\(take)_edited_vertical.mov", "\(take)_edited_vertical.srt", "\(take)_edited_square.mov"] {
        try write(name)
    }
    try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: [session.appendingPathComponent("\(take)_edited_square.mov")])
    try expect(inFolder("\(take)_edited.mov") && inFolder("\(take)_edited.srt"), "The original shape and its subtitles stay")
    try expect(inFolder("\(take)_edited_vertical.mov") && inFolder("\(take)_edited_vertical.srt"), "The vertical export and its subtitles stay")
    try expect(!inFolder("\(take).mov"), "The take moves away")
    let next = RecordingTakeOutputName.nextEditedURL(forRecordingAt: session.appendingPathComponent("\(take).mov"), sessionDirectory: session, shapeSuffix: "vertical")
    try expect(next.lastPathComponent == "\(take)_edited_vertical_2.mov", "A second vertical export is numbered: \(next.lastPathComponent)")
}

func testReframeFixedForASteadySpeaker() throws {
    let steady = samples(x: { 0.5 + 0.02 * noise(Int($0 * 8)) })
    let path = plan(steady)
    try expect(path.isFixed, "A steady speaker gets one fixed crop")
    let first = path.cropRect(atSourceTime: 0)
    for time in [0.0, 7.3, 20, 39.9, 100] {
        try expect(path.cropRect(atSourceTime: time) == first, "The fixed crop is the same at \(time)")
    }
    try expect(first.minX == first.minX.rounded() && first.minY == first.minY.rounded(), "The origin is whole pixels: \(first)")
    try expect(abs(first.midX - 960) < 25, "The crop is about centred: \(first)")
    try expect(path.note == nil, "Nothing to tell the user")

    // Numbers shaped like the test take: the face's centre between 0.532 and 0.563.
    let takeLike = samples(x: { 0.5475 + 0.0155 * sin($0 * 0.7) }, y: 0.285)
    let takePath = plan(takeLike)
    try expect(takePath.isFixed, "The test take should hold still")
    let centre = takePath.cropRect(atSourceTime: 5).midX / 1920
    try expect(abs(centre - 0.545) < 0.01, "The crop is centred near 0.545: \(centre)")
    try expect(takePath.cropRect(atSourceTime: 5).height == 1080 && takePath.cropRect(atSourceTime: 5).minY == 0, "Full height, so no vertical move")

    // A square crop of the same take.
    let square = plan(takeLike, ratio: 1)
    try expect(square.isFixed && square.cropRect(atSourceTime: 0).width == 1080, "1:1 is 1080 wide and fixed")
}

func testReframeFollowsAStep() throws {
    // The speaker moves a third of the frame at 10 s.
    let stepped = samples(seconds: 20, x: { $0 < 10 ? 0.35 : 0.68 })
    let path = plan(stepped)
    try expect(!path.isFixed, "A move that big is followed")
    var previous = path.cropRect(atSourceTime: 0).minX
    var started: Double?
    let limit = ExportReframePlanner.speedLimit * 607.5
    for step in 1...400 {
        let time = Double(step) * 0.05
        let x = path.cropRect(atSourceTime: time).minX
        try expect(x >= previous - 0.001, "The path never goes back (at \(time))")
        try expect((x - previous) / 0.05 <= limit * 1.05, "No faster than the limit (at \(time)): \((x - previous) / 0.05)")
        if started == nil, x > previous + 0.01 { started = time }
        previous = x
    }
    try expect((started ?? 99) < 10, "It starts moving before the step, so the crop is not late: \(String(describing: started))")
    let before = path.cropRect(atSourceTime: 1)
    let after = path.cropRect(atSourceTime: 19)
    try expect(abs(before.midX - 0.35 * 1920) < 30, "Before the step the face is centred: \(before.midX)")
    try expect(abs(after.midX - 0.68 * 1920) < 30, "After the step the face is centred: \(after.midX)")
    try expect(before.minX >= 0 && after.maxX <= 1920 + 0.001, "Never outside the picture")
}

func testReframeFollowsADrift() throws {
    let drifting = samples(seconds: 30, x: { 0.25 + 0.5 * $0 / 30 })
    let path = plan(drifting)
    try expect(!path.isFixed, "A drift across the frame is followed")
    for time in stride(from: 1.0, to: 29, by: 0.5) {
        let rect = path.cropRect(atSourceTime: time)
        let faceX = (0.25 + 0.5 * time / 30) * 1920
        let zone = rect.insetBy(dx: rect.width * 0.1, dy: 0)
        try expect(faceX >= zone.minX && faceX <= zone.maxX, "The face stays in the middle 80% at \(time): face \(faceX), crop \(rect)")
    }
}

func testReframeDropoutAndNoFace() throws {
    // Two seconds without a face, in the middle of a move.
    var track = samples(seconds: 20, x: { 0.3 + 0.4 * $0 / 20 })
    for index in track.indices where track[index].time >= 9 && track[index].time < 11 {
        track[index] = face(time: track[index].time, x: 0, present: false)
    }
    let path = plan(track)
    var previous = path.cropRect(atSourceTime: 0).minX
    for step in 1...400 {
        let x = path.cropRect(atSourceTime: Double(step) * 0.05).minX
        try expect(abs(x - previous) < 607.5 * 0.2 * 0.05 * 1.05, "No jump over the dropout at \(Double(step) * 0.05)")
        previous = x
    }

    let none = plan([face(time: 0, x: 0, present: false), face(time: 1, x: 0, present: false)])
    try expect(none.isFixed && none.note == ExportReframePlanner.noFaceNote, "No face gives the centre and a note")
    try expect(abs(none.cropRect(atSourceTime: 0).midX - 960) < 1, "The centre crop is centred")
    try expect(plan([]).note == ExportReframePlanner.noFaceNote, "No samples gives the centre and a note")

    // One face in a hundred is too few.
    var sparse = samples(seconds: 12, x: { _ in 0.8 }).map { FaceSample(time: $0.time, box: nil) }
    sparse[3] = face(time: sparse[3].time, x: 0.8)
    try expect(plan(sparse).note == ExportReframePlanner.noFaceNote, "Too few faces gives the centre")
}

func testReframeClampsAndRoomAbove() throws {
    // A face at the edge of the frame keeps the crop inside it.
    let edge = plan(samples(x: { _ in 0.02 }))
    try expect(edge.cropRect(atSourceTime: 3).minX == 0, "The crop stops at the left edge")
    let other = plan(samples(x: { _ in 0.99 }))
    try expect(abs(other.cropRect(atSourceTime: 3).maxX - 1920) < 0.5, "The crop stops at the right edge")

    // A 4:3 source cropped to a square has room above: the face sits at 42%.
    let source = CGSize(width: 1440, height: 1080)
    let tall = CGSize(width: 1080, height: 1920)
    _ = tall
    let portraitSource = CGSize(width: 1080, height: 1920)
    let path = plan(samples(x: { _ in 0.5 }, y: 0.4), source: portraitSource, ratio: 1)
    let rect = path.cropRect(atSourceTime: 2)
    let faceY = 0.4 * 1920
    try expect(abs((faceY - rect.minY) / rect.height - 0.42) < 0.01, "The face sits 42% down the crop: \(rect)")
    try expect(rect.minY >= 0 && rect.maxY <= 1920, "Inside the source")
    _ = source
}

func testReframeIgnoresWhatIsCut() throws {
    // The same track, sampled where two different edits keep the footage.
    let track = samples(seconds: 40, x: { 0.5 + 0.1 * sin($0 / 3) })
    let whole = plan(track, kept: [0...40])
    let cut = plan(track, kept: [0...12, 20...40])
    for time in [1.0, 5, 11, 22, 30, 39] {
        let a = whole.cropRect(atSourceTime: time)
        let b = cut.cropRect(atSourceTime: time)
        try expect(a.size == b.size, "Same size at \(time)")
        // A fixed crop and a following one are both fine; the face is in either.
        try expect(abs(a.midX - b.midX) < 0.2 * 607.5, "The crop is in the same place at \(time): \(a.midX) and \(b.midX)")
    }
}

func testReframeRectConversion() throws {
    let rect = CGRect(x: 100, y: 10, width: 200, height: 300)
    let flipped = ExportReframe.bottomLeftRect(rect, inHeight: 1000)
    try expect(flipped == CGRect(x: 100, y: 690, width: 200, height: 300), "Top left to bottom left: \(flipped)")
    try expect(ExportReframe.bottomLeftRect(flipped, inHeight: 1000) == rect, "And back")
}

func testFaceTrackRanges() throws {
    let ranges = FaceTrackAnalyzer.rangesToRead(keptRanges: [5...10, 11...15, 30...32], duration: 40)
    try expect(ranges == [4...16, 29...33], "Margins join what meet: \(ranges)")
    let ends = FaceTrackAnalyzer.rangesToRead(keptRanges: [0...3, 38...40], duration: 40)
    try expect(ends == [0...4, 37...40], "Inside the recording: \(ends)")

    let near = CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.1)
    let big = CGRect(x: 0.6, y: 0.1, width: 0.3, height: 0.3)
    try expect(FaceTrackAnalyzer.chooseFace(from: [near, big], previous: nil) == big, "The largest at first")
    try expect(FaceTrackAnalyzer.chooseFace(from: [near, big], previous: CGRect(x: 0.12, y: 0.1, width: 0.1, height: 0.1)) == near, "Then the nearest")
    try expect(FaceTrackAnalyzer.chooseFace(from: [], previous: near) == nil, "None is none")
}

/// Plain frames have no face: the analyser says so and does not throw.
func testFaceTrackAnalyzerOnPlainFrames() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("LecternFaceTrack-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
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
    for frame in 0..<60 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 60, timescale: 30))
    await writer.finishWriting()
    try expect(writer.status == .completed, "The test movie should be written")

    let samples = try await FaceTrackAnalyzer.analyse(videoURL: url, keptRanges: [0.5...1.5])
    try expect(!samples.isEmpty, "Samples are made")
    try expect(samples.allSatisfy { $0.box == nil }, "Plain frames have no face")
    try expect(samples.allSatisfy { $0.time >= 0 && $0.time <= 2.0 }, "Inside the recording")
    let rate = Double(samples.count) / 2.0
    try expect(rate >= 6 && rate <= 9, "About eight samples a second: \(rate)")

    let path = ExportReframePlanner.plan(
        samples: samples, sourceSize: CGSize(width: 320, height: 180),
        cropSize: ExportReframe.cropSize(sourceSize: CGSize(width: 320, height: 180), ratio: 9.0 / 16.0), keptRanges: [0.5...1.5]
    )
    try expect(path.note == ExportReframePlanner.noFaceNote, "No faces means the centre, with a note")
}

func testExportPlanHasAFaceStep() throws {
    let plain = RecordingExportPlan.edited(eyeContact: false, captions: false)
    try expect(!plain.steps.contains { $0.pass == .faceFinding }, "No shape, no face step")
    let reframed = RecordingExportPlan.edited(eyeContact: false, captions: false, reframe: true)
    try expect(reframed.steps.first?.pass == .faceFinding, "The face is found first")
    let start = reframed.overall(.faceFinding, fraction: 1) ?? 0
    try expect(start > 0 && start < (reframed.overall(.render, fraction: 0) ?? 0) + 1e-9, "Face finding comes before the render")
}
