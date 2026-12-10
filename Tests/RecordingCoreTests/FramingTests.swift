import CoreGraphics
import Foundation

// MARK: - Synthetic pictures

/// A small deterministic noise, so that a "dark scene" is not flat.
private struct FramingNoise {
    var state: UInt64

    mutating func next(_ range: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(max(range, 1)))
    }
}

private enum FramingScene {
    /// A picture with texture everywhere: brighter towards the middle, with noise.
    case lit
    /// Dark all over, with noise: a dark room, not black bars.
    case dark
    /// Nothing at all: black.
    case black
}

/// A frame with the picture inside a rectangle of video black. `seed` changes
/// the noise from one frame to the next.
private func framingFrame(
    width: Int = 640,
    height: Int = 360,
    picture: CGRect? = nil,
    scene: FramingScene = .lit,
    seed: UInt64 = 1,
    barLevel: UInt8 = 16
) -> LumaFrame {
    var noise = FramingNoise(state: seed)
    var pixels = [UInt8](repeating: barLevel, count: width * height)
    let area = picture ?? CGRect(x: 0, y: 0, width: width, height: height)
    for y in 0..<height {
        for x in 0..<width where area.contains(CGPoint(x: x, y: y)) {
            let value: Int
            switch scene {
            case .lit:
                let across = Int(120 * (1 - abs(Double(x - width / 2)) / Double(width / 2)))
                value = 70 + across + (y * 40 / height) + noise.next(20)
            case .dark:
                value = 6 + noise.next(26)
            case .black:
                value = Int(barLevel)
            }
            pixels[y * width + x] = UInt8(min(255, max(0, value)))
        }
    }
    return LumaFrame(width: width, height: height, pixels: pixels)
}

private func framingFrames(count: Int = 10, _ make: (UInt64) -> LumaFrame) -> [LumaFrame] {
    (0..<count).map { make(UInt64($0 + 1)) }
}

private func expectNear(_ value: Double, _ expected: Double, _ tolerance: Double, _ message: String) throws {
    try expect(abs(value - expected) <= tolerance, "\(message): \(value) is not near \(expected)")
}

// MARK: - Bar detection

func testBlackBarsPillarbox() throws {
    // A 4:3 picture in a 16:9 frame: 80 black pixels each side of 640.
    let frames = framingFrames { framingFrame(picture: CGRect(x: 80, y: 0, width: 480, height: 360), seed: $0) }
    guard let found = BlackBarDetector.detect(frames: frames) else {
        throw TestFailure.failed("A pillarbox was not found")
    }
    try expectNear(found.x * 640, 81, 0.5, "The left edge is just inside the bar")
    try expectNear((found.x + found.width) * 640, 559, 0.5, "The right edge is just inside the bar")
    try expect(found.y == 0 && found.height == 1, "Nothing is cut above or below: \(found)")
    try expect(found.x * 640 >= 80, "The crop never keeps a line of bar")
}

func testBlackBarsLetterbox() throws {
    let frames = framingFrames { framingFrame(picture: CGRect(x: 0, y: 45, width: 640, height: 270), seed: $0) }
    guard let found = BlackBarDetector.detect(frames: frames) else {
        throw TestFailure.failed("A letterbox was not found")
    }
    try expectNear(found.y * 360, 46, 0.5, "The top edge is just inside the bar")
    try expectNear((found.y + found.height) * 360, 314, 0.5, "The bottom edge is just inside the bar")
    try expect(found.x == 0 && found.width == 1, "Nothing is cut from the sides: \(found)")
}

func testBlackBarsAllRound() throws {
    let frames = framingFrames { framingFrame(picture: CGRect(x: 60, y: 30, width: 520, height: 300), seed: $0) }
    guard let found = BlackBarDetector.detect(frames: frames) else {
        throw TestFailure.failed("A window box was not found")
    }
    try expect(found.x * 640 >= 60 && found.y * 360 >= 30, "The crop starts inside the picture's corner: \(found)")
    try expect((found.x + found.width) * 640 <= 580 && (found.y + found.height) * 360 <= 330, "and ends inside it: \(found)")
}

func testBlackBarsLeaveADarkSceneAlone() throws {
    // Dark all over, with noise: the edges are dark but not flat.
    let room = framingFrames { framingFrame(scene: .dark, seed: $0) }
    try expect(BlackBarDetector.detect(frames: room) == nil, "A dark room is not black bars")

    // A dark room with a lit speaker in the middle and noisy dark sides.
    let speaker = framingFrames { seed -> LumaFrame in
        var frame = framingFrame(scene: .dark, seed: seed)
        let lit = framingFrame(picture: CGRect(x: 200, y: 40, width: 240, height: 280), seed: seed)
        for y in 40..<320 {
            for x in 200..<440 { frame.pixels[y * 640 + x] = lit.pixels[y * 640 + x] }
        }
        return frame
    }
    try expect(BlackBarDetector.detect(frames: speaker) == nil, "Dark sides with noise are not bars")

    // Black all through, as a fade or a lens cap: nothing to frame.
    let black = framingFrames { framingFrame(scene: .black, seed: $0) }
    try expect(BlackBarDetector.detect(frames: black) == nil, "A black screen is not a picture with bars")

    // A picture with no bars at all.
    let plain = framingFrames { framingFrame(seed: $0) }
    try expect(BlackBarDetector.detect(frames: plain) == nil, "A picture that fills the frame has none")
}

func testBlackBarsNeedEveryFrameToAgree() throws {
    // One frame has picture at the edge, as when a scene cuts to a wider shot.
    var frames = framingFrames { framingFrame(picture: CGRect(x: 80, y: 0, width: 480, height: 360), seed: $0) }
    frames[3] = framingFrame(seed: 99)
    try expect(BlackBarDetector.detect(frames: frames) == nil, "A frame with picture at the edge cancels the bar")

    // Too few frames to tell a bar from a dark moment.
    let few = framingFrames(count: 3) { framingFrame(picture: CGRect(x: 80, y: 0, width: 480, height: 360), seed: $0) }
    try expect(BlackBarDetector.detect(frames: few) == nil, "Three frames are too few")
}

func testBlackBarsIgnoreThinEdgesAndTinyPictures() throws {
    // 4 pixels of 640 is under 2%: left alone.
    let thin = framingFrames { framingFrame(picture: CGRect(x: 4, y: 0, width: 632, height: 360), seed: $0) }
    try expect(BlackBarDetector.detect(frames: thin) == nil, "A thin dark edge is not worth cropping")

    // Only a sliver of picture is left: more likely a dark scene.
    let sliver = framingFrames { framingFrame(picture: CGRect(x: 280, y: 0, width: 80, height: 360), seed: $0) }
    try expect(BlackBarDetector.detect(frames: sliver) == nil, "A picture a eighth of the frame is not trusted")

    // A bar from a different black level, as converted video has (0 not 16).
    let zero = framingFrames {
        framingFrame(picture: CGRect(x: 80, y: 0, width: 480, height: 360), seed: $0, barLevel: 0)
    }
    try expect(BlackBarDetector.detect(frames: zero) != nil, "Black at 0 is found too")
}

func testBlackBarsReadFromAPicture() throws {
    // A real image, drawn and read back as grey: the path a file's frames take.
    let width = 320
    let height = 180
    let context = try unwrapFramingContext(width: width, height: height)
    context.setFillColor(CGColor(gray: 0.06, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(gray: 0.6, alpha: 1))
    context.fill(CGRect(x: 40, y: 0, width: 240, height: height))
    guard let image = context.makeImage(), let frame = BlackBarDetector.lumaFrame(from: image) else {
        throw TestFailure.failed("The picture could not be read as grey")
    }
    try expect(frame.width == width && frame.height == height, "The size is kept")
    try expect(frame.pixels[0] < 30 && frame.pixels[width / 2] > 100, "Black stays black and grey stays grey")

    let times = BlackBarDetector.sampleTimes(duration: 41)
    try expect(times.count == BlackBarDetector.frameCount, "A fixed number of frames is looked at: \(times.count)")
    try expect(times.first ?? 0 > 1 && times.last ?? 41 < 40, "None is at the very start or end: \(times)")
    try expect(times == times.sorted(), "In order")
    try expect(BlackBarDetector.sampleTimes(duration: 0).isEmpty, "A take with no length has none")
}

private func unwrapFramingContext(width: Int, height: Int) throws -> CGContext {
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw TestFailure.failed("No drawing context")
    }
    return context
}

// MARK: - The crop

private func barFraming(_ x: Double = 0.125, width: Double = 0.75) -> RecordingTakeFraming {
    // A 4:3 picture in a 16:9 frame.
    RecordingTakeFraming(contentRect: FramingRect(x: x, y: 0, width: width, height: 1))
}

func testFramingContentRect() throws {
    let frame = CGSize(width: 1920, height: 1080)
    try expect(
        TakeFraming.contentRect(sourceSize: frame, framing: nil) == CGRect(origin: .zero, size: frame),
        "No framing is the whole frame"
    )
    let content = TakeFraming.contentRect(sourceSize: frame, framing: barFraming())
    try expect(content == CGRect(x: 240, y: 0, width: 1440, height: 1080), "The 4:3 picture: \(content)")

    // Edges go inwards to even pixels, never out into the bar.
    let odd = TakeFraming.contentRect(
        sourceSize: frame,
        framing: RecordingTakeFraming(contentRect: FramingRect(x: 0.1251, y: 0.0021, width: 0.7498, height: 0.9958))
    )
    try expect(Int(odd.minX) % 2 == 0 && Int(odd.minY) % 2 == 0, "The corner is on an even pixel: \(odd)")
    try expect(Int(odd.width) % 2 == 0 && Int(odd.height) % 2 == 0, "and the size is even: \(odd)")
    try expect(odd.minX >= 0.1251 * 1920 && odd.maxX <= 0.8749 * 1920, "Inside the bars sideways: \(odd)")
    try expect(odd.minY >= 0.0021 * 1080 && odd.maxY <= 0.9979 * 1080, "and up and down: \(odd)")

    var off = barFraming()
    off.removesBars = false
    try expect(
        TakeFraming.contentRect(sourceSize: frame, framing: off) == CGRect(origin: .zero, size: frame),
        "With the bars put back, the frame is whole again"
    )
    try expect(off.activeContent == nil, "and there is no active content")
    try expect(
        TakeFraming.framedSourceSize(sourceSize: frame, framing: barFraming()) == CGSize(width: 1440, height: 1080),
        "The size an export starts from is the picture's"
    )
}

func testFramingManualCropNeverShowsBlack() throws {
    let content = CGRect(x: 240, y: 0, width: 1440, height: 1080)
    let aspect = RecordingExportAspectRatio.vertical

    let whole = TakeFraming.manualCrop(content: content, aspect: aspect, frame: ManualFrame())
    try expect(whole.height == 1080 && abs(whole.width - 607.5) < 0.01, "9:16 at zoom 1 is the tallest crop: \(whole)")
    try expect(abs(whole.midX - content.midX) < 0.01, "centred by default: \(whole)")

    // Every position and zoom, including nonsense, stays inside the content.
    for zoom in [-3.0, 0, 0.5, 1, 1.7, 4, 9, .nan, .infinity] {
        for centre in [-2.0, 0, 0.3, 0.5, 1, 7, .nan] {
            let crop = TakeFraming.manualCrop(
                content: content,
                aspect: aspect,
                frame: ManualFrame(zoom: zoom, centreX: centre, centreY: centre)
            )
            try expect(
                crop.minX >= content.minX - 1e-9 && crop.maxX <= content.maxX + 1e-9
                    && crop.minY >= content.minY - 1e-9 && crop.maxY <= content.maxY + 1e-9,
                "The crop stays in the content for zoom \(zoom) and centre \(centre): \(crop)"
            )
            try expect(crop.width <= whole.width + 1e-9, "and is never larger than the shape allows: \(crop)")
            try expect(crop.width >= whole.width / TakeFraming.maxZoom - 1e-9, "or closer than the zoom limit: \(crop)")
            let ratio = Double(crop.width / crop.height)
            try expect(abs(ratio - 9.0 / 16.0) < 1e-6, "and keeps the shape: \(ratio)")
        }
    }

    // Zoomed in, the centre can reach the edge and no further.
    let corner = TakeFraming.manualCrop(
        content: content,
        aspect: .original,
        frame: ManualFrame(zoom: 2, centreX: 0, centreY: 0)
    )
    try expect(corner.origin == content.origin && corner.size == CGSize(width: 720, height: 540), "At the corner: \(corner)")
}

func testFramingDragAndClamp() throws {
    let content = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let start = ManualFrame(zoom: 2, centreX: 0.5, centreY: 0.5)

    // The picture follows the pointer: dragging right shows what is to the left.
    let right = TakeFraming.moved(start, byDragFractionX: 0.1, y: 0, content: content, aspect: .original)
    try expect(right.centreX < start.centreX && right.centreY == start.centreY, "Dragging right moves the crop left: \(right)")

    // Dragged beyond the edge, it stops where the crop meets the edge.
    let far = TakeFraming.moved(start, byDragFractionX: -5, y: 5, content: content, aspect: .original)
    try expect(abs(far.centreX - 0.75) < 1e-9, "Stops at the right edge (centre 0.75 at zoom 2): \(far)")
    try expect(abs(far.centreY - 0.25) < 1e-9, "and at the top: \(far)")

    // Zooming out with the crop at an edge pulls it back in.
    let nearEdge = ManualFrame(zoom: 4, centreX: 0.875, centreY: 0.5)
    var zoomedOut = nearEdge
    zoomedOut.zoom = 1
    let clamped = TakeFraming.clamped(zoomedOut, content: content, aspect: .original)
    try expect(clamped.zoom == 1 && abs(clamped.centreX - 0.5) < 1e-9, "At zoom 1 the crop is the whole content: \(clamped)")
    try expect(TakeFraming.clampedZoom(0.2) == 1 && TakeFraming.clampedZoom(40) == TakeFraming.maxZoom, "Zoom is held to 1 to 4")
}

func testFramingPathPriority() throws {
    let frame = CGSize(width: 1920, height: 1080)
    let bars = barFraming()
    let content = TakeFraming.contentRect(sourceSize: frame, framing: bars)

    // Nothing to do: the export is as it was.
    try expect(
        TakeFraming.path(sourceSize: frame, framing: nil, aspect: .original, samples: [], keptRanges: []) == nil,
        "No bars, no crop, Original: no path"
    )
    try expect(
        TakeFraming.path(sourceSize: frame, framing: RecordingTakeFraming(), aspect: .widescreen, samples: [], keptRanges: []) == nil,
        "A 16:9 export of a 16:9 take is left as it is"
    )

    // Original with bars removed is the content.
    let original = TakeFraming.path(sourceSize: frame, framing: bars, aspect: .original, samples: [], keptRanges: [])
    try expect(original?.cropRect(atSourceTime: 0) == content, "Original is the real picture: \(String(describing: original))")

    // 16:9 of a 4:3 picture is cut from the picture, inside it.
    let wide = TakeFraming.path(sourceSize: frame, framing: bars, aspect: .widescreen, samples: [], keptRanges: [])
    guard let wideRect = wide?.cropRect(atSourceTime: 0) else { throw TestFailure.failed("No 16:9 crop") }
    try expect(abs(Double(wideRect.width / wideRect.height) - 16.0 / 9.0) < 1e-6, "16:9 shape: \(wideRect)")
    try expect(wideRect.width == 1440 && content.contains(wideRect), "across the whole picture, inside it: \(wideRect)")

    // 9:16 and 1:1 of the picture, never into the bars.
    for aspect in [RecordingExportAspectRatio.vertical, .square] {
        let path = TakeFraming.path(sourceSize: frame, framing: bars, aspect: aspect, samples: [], keptRanges: [])
        guard let rect = path?.cropRect(atSourceTime: 0) else { throw TestFailure.failed("No \(aspect) crop") }
        try expect(content.contains(rect) && rect.height == 1080, "\(aspect) is inside the picture, full height: \(rect)")
    }

    // A speaker at the right of the picture pulls the 9:16 crop right, within the picture.
    let right = FaceSample(time: 0, box: CGRect(x: 0.72, y: 0.3, width: 0.08, height: 0.14))
    let samples = (0..<20).map { FaceSample(time: Double($0) / 8, box: right.box) }
    let followed = TakeFraming.path(sourceSize: frame, framing: bars, aspect: .vertical, samples: samples, keptRanges: [])
    guard let followedRect = followed?.cropRect(atSourceTime: 1) else { throw TestFailure.failed("No followed crop") }
    try expect(content.contains(followedRect), "Following stays inside the picture: \(followedRect)")
    let faceCentre = (0.72 + 0.04) * 1920.0
    try expect(abs(Double(followedRect.midX) - faceCentre) < 1 || followedRect.maxX == content.maxX, "The crop is on the speaker: \(followedRect)")

    // A manual crop for the shape wins over the speaker.
    var manual = bars
    manual.frames["vertical"] = ManualFrame(zoom: 2, centreX: 0.1, centreY: 0.5)
    let chosen = TakeFraming.path(sourceSize: frame, framing: manual, aspect: .vertical, samples: samples, keptRanges: [])
    guard let chosenRect = chosen?.cropRect(atSourceTime: 1) else { throw TestFailure.failed("No manual crop") }
    try expect(chosen?.isFixed == true && content.contains(chosenRect), "The manual crop is fixed and inside: \(chosenRect)")
    try expect(chosenRect.midX < followedRect.midX, "and is where it was put, not on the speaker: \(chosenRect)")
    try expect(abs(chosenRect.width - 607.5 / 2) < 0.01, "at twice the zoom: \(chosenRect)")

    // Another shape is not touched by it.
    let other = TakeFraming.path(sourceSize: frame, framing: manual, aspect: .square, samples: [], keptRanges: [])
    try expect(other?.cropRect(atSourceTime: 0).width == 1080, "A manual crop is for one shape: \(String(describing: other))")

    // Zoom in Original keeps the picture's shape.
    var zoomed = RecordingTakeFraming()
    zoomed.frames["original"] = ManualFrame(zoom: 2, centreX: 0.5, centreY: 0.5)
    let zoomedPath = TakeFraming.path(sourceSize: frame, framing: zoomed, aspect: .original, samples: [], keptRanges: [])
    try expect(zoomedPath?.cropRect(atSourceTime: 0) == CGRect(x: 480, y: 270, width: 960, height: 540), "Zoom 2 in Original: \(String(describing: zoomedPath))")
}

func testFramingFaceBoxesInTheContent() throws {
    let frame = CGSize(width: 1920, height: 1080)
    let content = CGRect(x: 240, y: 0, width: 1440, height: 1080)
    let sample = FaceSample(time: 2, box: CGRect(x: 0.5 - 0.05, y: 0.2, width: 0.1, height: 0.2))
    let moved = TakeFraming.samples([sample], inContent: content, sourceSize: frame)
    guard let box = moved.first?.box else { throw TestFailure.failed("The face went missing") }
    // The middle of the frame is the middle of the picture.
    try expectNear(Double(box.midX), 0.5, 1e-9, "The centre stays at the centre")
    try expectNear(Double(box.width), 0.1 * 1920 / 1440, 1e-9, "The face is a larger share of the narrower picture")
    try expect(moved.first?.time == 2, "The time is kept")
    try expect(
        TakeFraming.samples([FaceSample(time: 0, box: nil)], inContent: content, sourceSize: frame).first?.box == nil,
        "No face stays no face"
    )
    try expect(
        TakeFraming.samples([sample], inContent: CGRect(origin: .zero, size: frame), sourceSize: frame) == [sample],
        "A whole frame changes nothing"
    )

    // A path planned in the picture is moved to where the picture is.
    let planned = ReframePath(
        sourceSize: content.size,
        cropSize: CGSize(width: 600, height: 1080),
        fixedOrigin: CGPoint(x: 100, y: 0)
    )
    let placed = planned.placed(in: content, sourceSize: frame)
    try expect(placed.sourceSize == frame && placed.cropRect(atSourceTime: 0).origin == CGPoint(x: 340, y: 0), "Placed: \(placed.cropRect(atSourceTime: 0))")
    let moving = ReframePath(
        sourceSize: content.size,
        cropSize: CGSize(width: 600, height: 1080),
        keyframes: [
            ReframePath.Keyframe(time: 0, origin: CGPoint(x: 0, y: 0)),
            ReframePath.Keyframe(time: 2, origin: CGPoint(x: 200, y: 0))
        ]
    )
    try expect(moving.placed(in: content, sourceSize: frame).cropRect(atSourceTime: 1).origin == CGPoint(x: 340, y: 0), "A following path is moved too")
}

func testFramingSizesAndLabels() throws {
    // Bars gone, a 1920 x 1080 file with a 4:3 picture exports as 1440 x 1080.
    let picture = CGSize(width: 1440, height: 1080)
    var settings = RecordingExportSettings.default
    settings.resolutionPreset = .p1080
    try expect(settings.editedOutputSize(for: picture) == picture, "Original is the picture's own size")
    settings.aspectRatio = .widescreen
    try expect(settings.editedOutputSize(for: picture) == CGSize(width: 1920, height: 1080), "16:9 of it is 1920 x 1080")
    settings.aspectRatio = .vertical
    try expect(settings.editedOutputSize(for: picture) == CGSize(width: 1080, height: 1920), "9:16 of it is 1080 x 1920")

    // A take is not enlarged, and the screen says so.
    var big = RecordingExportSettings.default
    big.resolutionPreset = .p4K
    let note = big.notEnlargedNote(for: CGSize(width: 1920, height: 1080))
    try expect(note?.contains("1920 x 1080") == true && note?.hasPrefix("Not enlarged") == true, "4K of a 1080p take: \(String(describing: note))")
    big.resolutionPreset = .p1080
    try expect(big.notEnlargedNote(for: CGSize(width: 1920, height: 1080)) == nil, "1080p of a 1080p take needs no note")
    big.resolutionPreset = .p720
    try expect(big.notEnlargedNote(for: CGSize(width: 1920, height: 1080)) == nil, "Nor does 720p")
    big.resolutionPreset = .p4K
    try expect(big.notEnlargedNote(for: CGSize(width: 3840, height: 2160)) == nil, "A 4K take at 4K is as large as chosen")

    try expect(RecordingEditLayoutMode.screenFullScreen.shortLabel(isCameraOnlyTake: true) == "Camera", "A camera take says Camera")
    try expect(RecordingEditLayoutMode.screenFullScreen.shortLabel(isCameraOnlyTake: false) == "Screen", "A screen take says Screen")
    try expect(RecordingEditLayoutMode.screenWithCamera.shortLabel(isCameraOnlyTake: true) == "Combo", "Other layouts are as they were")
}

func testFramingIsKeptBesideTheTake() throws {
    let session = FileManager.default.temporaryDirectory
        .appendingPathComponent("lectern-framing-\(UUID().uuidString)", isDirectory: true)
    let rawData = session.appendingPathComponent("raw_data", isDirectory: true)
    try FileManager.default.createDirectory(at: rawData, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: session) }
    let recording = rawData.appendingPathComponent("CameraRecord_2026-12-10_08-00-00.mov")
    try Data([0]).write(to: recording)

    try expect(RecordingTakeFraming.read(forRecordingAt: recording, sessionDirectory: session) == nil, "None to begin with")
    var framing = barFraming()
    framing.frames["vertical"] = ManualFrame(zoom: 1.5, centreX: 0.4, centreY: 0.5)
    try framing.write(forRecordingAt: recording, sessionDirectory: session)
    try expect(
        FileManager.default.fileExists(atPath: rawData.appendingPathComponent("CameraRecord_2026-12-10_08-00-00_framing.json").path),
        "It is beside the recording, named after it"
    )
    try expect(RecordingTakeFraming.read(forRecordingAt: recording, sessionDirectory: session) == framing, "It reads back as written")

    // A take that was looked at and has no bars is kept as that.
    try RecordingTakeFraming().write(forRecordingAt: recording, sessionDirectory: session)
    let plain = RecordingTakeFraming.read(forRecordingAt: recording, sessionDirectory: session)
    try expect(plain != nil && plain?.activeContent == nil && plain?.frames.isEmpty == true, "No bars is a record too")

    // It goes when the take is deleted.
    let output = CapturedRecordingOutput(outputURL: recording, cameraURL: nil, overlayMetadataURL: nil)
    _ = try RecordingArtifactOrganizer.deleteArtifacts(for: output)
    try expect(!FileManager.default.fileExists(atPath: rawData.path), "Deleting the take deletes its framing: nothing is left")
}
