import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

// Checks for importing a video as a take. The clips are made here, a few
// frames of two flat colours, so nothing of anyone's face or voice is needed.

// MARK: - Clips

private struct TestClip {
    var width = 160
    var height = 90
    var frames = 24
    var framesPerSecond = 12
    /// What the file asks the player to do, such as turn a phone's picture upright.
    var transform = CGAffineTransform.identity
    var audioChannels: Int? = 2
    var hasPicture = true
    var fileType = AVFileType.mp4
    /// Shorter than the picture when set, as a clip whose sound stops early.
    var audioSeconds: Double?
}

private func makeTestDirectory(_ name: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("lectern-import-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

/// The left half red and the right half blue, so that a turned picture is told from an upright one.
private func makeTwoColourFrame(width: Int, height: Int) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    guard CVPixelBufferCreate(
        kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pixelBuffer
    ) == kCVReturnSuccess, let pixelBuffer else {
        throw TestFailure.failed("Could not make a test frame")
    }
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
    guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
        throw TestFailure.failed("Test frame has no pixels")
    }
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
    for y in 0..<height {
        for x in 0..<width {
            let isLeft = x < width / 2
            let offset = y * rowBytes + x * 4
            bytes[offset] = isLeft ? 0 : 255
            bytes[offset + 1] = 0
            bytes[offset + 2] = isLeft ? 255 : 0
            bytes[offset + 3] = 255
        }
    }
    return pixelBuffer
}

private func makeTestTone(startFrame: Int64, frameCount: Int, channels: Int) throws -> CMSampleBuffer {
    var description = AudioStreamBasicDescription(
        mSampleRate: 48_000,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: UInt32(4 * channels),
        mFramesPerPacket: 1,
        mBytesPerFrame: UInt32(4 * channels),
        mChannelsPerFrame: UInt32(channels),
        mBitsPerChannel: 32,
        mReserved: 0
    )
    var format: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(
        allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil,
        magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
    ) == noErr, let format else {
        throw TestFailure.failed("Could not describe the test sound")
    }

    var samples = [Float](repeating: 0, count: frameCount * channels)
    for frame in 0..<frameCount {
        let value = Float(0.3 * sin(2 * Double.pi * 440 * Double(startFrame + Int64(frame)) / 48_000))
        for channel in 0..<channels { samples[frame * channels + channel] = value }
    }
    let data = samples.withUnsafeBytes { Data($0) }
    var block: CMBlockBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(
              allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: data.count,
              blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
              dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
          ) == kCMBlockBufferNoErr, let block,
          data.withUnsafeBytes({
              CMBlockBufferReplaceDataBytes(
                  with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count
              )
          }) == kCMBlockBufferNoErr
    else {
        throw TestFailure.failed("Could not fill the test sound")
    }

    var sample: CMSampleBuffer?
    guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: frameCount,
        presentationTimeStamp: CMTime(value: startFrame, timescale: 48_000), packetDescriptions: nil,
        sampleBufferOut: &sample
    ) == noErr, let sample else {
        throw TestFailure.failed("Could not make a test sound buffer")
    }
    return sample
}

private func writeTestClip(_ clip: TestClip, to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: clip.fileType)
    var videoInput: AVAssetWriterInput?
    var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    if clip.hasPicture {
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: clip.width,
            AVVideoHeightKey: clip.height
        ])
        input.transform = clip.transform
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        writer.add(input)
        videoInput = input
    }
    var audioInput: AVAssetWriterInput?
    if let channels = clip.audioChannels {
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: 128_000
        ])
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        audioInput = input
    }

    guard writer.startWriting() else { throw TestFailure.failed("Test clip: \(writer.error?.localizedDescription ?? "?")") }
    writer.startSession(atSourceTime: .zero)

    let frame = try makeTwoColourFrame(width: clip.width, height: clip.height)
    var audioFrames: Int64 = 0
    var audioIsFinished = false
    let totalAudioFrames = Int64(clip.audioSeconds.map { 48_000 * $0 } ?? Double(48_000 * clip.frames / clip.framesPerSecond))
    for index in 0..<clip.frames {
        if let videoInput, let adaptor {
            var waits = 0
            while !videoInput.isReadyForMoreMediaData {
                waits += 1
                if waits > 2000 { throw TestFailure.failed("The test clip stalled at frame \(index), audio \(audioFrames), status \(writer.status.rawValue)") }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(clip.framesPerSecond))
            guard adaptor.append(frame, withPresentationTime: time) else {
                throw TestFailure.failed("Test clip picture: \(writer.error?.localizedDescription ?? "?")")
            }
        }
        if let audioInput, let channels = clip.audioChannels {
            // A second ahead of the picture, or the writer holds the pictures back waiting for it.
            let wanted = min(totalAudioFrames, Int64(48_000 * (index + 1) / clip.framesPerSecond) + 48_000)
            while audioFrames < wanted {
                var audioWaits = 0
                while !audioInput.isReadyForMoreMediaData {
                    audioWaits += 1
                    if audioWaits > 2000 { throw TestFailure.failed("The test clip stalled at frame \(index), audio \(audioFrames), status \(writer.status.rawValue)") }
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                let count = Int(min(1024, wanted - audioFrames))
                guard try audioInput.append(makeTestTone(startFrame: audioFrames, frameCount: count, channels: channels)) else {
                    throw TestFailure.failed("Test clip sound: \(writer.error?.localizedDescription ?? "?")")
                }
                audioFrames += Int64(count)
            }
            // Once the sound is all in, so that the writer does not wait for more before releasing pictures.
            if audioFrames >= totalAudioFrames, !audioIsFinished {
                audioInput.markAsFinished()
                audioIsFinished = true
            }
        }
    }
    videoInput?.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else {
        throw TestFailure.failed("Test clip: \(writer.error?.localizedDescription ?? "not finished")")
    }
}

// MARK: - Looking at the result

private struct ClipFacts {
    var videoCount: Int
    var audioCount: Int
    var size: CGSize
    var transformIsIdentity: Bool
    var duration: Double
    var videoCodec: FourCharCode
    var audioChannels: Int
    var audioSampleRate: Double
    var colourPrimaries: String?
}

private func facts(of url: URL) async throws -> ClipFacts {
    let asset = AVURLAsset(url: url)
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    var facts = try ClipFacts(
        videoCount: videoTracks.count, audioCount: audioTracks.count, size: .zero, transformIsIdentity: true,
        duration: await asset.load(.duration).seconds, videoCodec: 0, audioChannels: 0, audioSampleRate: 0,
        colourPrimaries: nil
    )
    if let video = videoTracks.first {
        let (size, transform, formats) = try await video.load(.naturalSize, .preferredTransform, .formatDescriptions)
        facts.size = size
        facts.transformIsIdentity = transform.isIdentity
        if let format = formats.first {
            facts.videoCodec = CMFormatDescriptionGetMediaSubType(format)
            facts.colourPrimaries = CMFormatDescriptionGetExtension(
                format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries
            ) as? String
        }
    }
    if let audio = audioTracks.first, let format = try await audio.load(.formatDescriptions).first,
       let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
        facts.audioChannels = Int(description.mChannelsPerFrame)
        facts.audioSampleRate = description.mSampleRate
    }
    return facts
}

/// A pixel of the picture as it is shown (turned upright by the file's own request), 0 to 1 across and down.
private func shownPixel(of url: URL, atX fractionX: Double, y fractionY: Double) async throws -> [Int] {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let (image, _) = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))

    var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
    guard let context = CGContext(
        data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw TestFailure.failed("Could not read the picture")
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let x = min(image.width - 1, Int(fractionX * Double(image.width)))
    let y = min(image.height - 1, Int(fractionY * Double(image.height)))
    let offset = (y * image.width + x) * 4
    return [Int(pixels[offset]), Int(pixels[offset + 1]), Int(pixels[offset + 2])]
}

private func isClose(_ lhs: [Int], _ rhs: [Int]) -> Bool {
    // 720p measured 0 to 6 apart; the room is for the encoder.
    zip(lhs, rhs).allSatisfy { abs($0 - $1) <= 12 }
}

private func importTestTake(
    _ source: URL,
    into project: URL,
    pageTitle: String = "Team update",
    script: String = "Hello there"
) async throws -> (recordingURL: URL, plan: RecordingImportPlan) {
    try await RecordingVideoImporter.importTake(
        from: source,
        inProject: project,
        sessionName: "Project - \(pageTitle)",
        pageTitle: pageTitle,
        scriptText: script,
        progress: { _ in }
    )
}

// MARK: - Plans and names

func testImportPlanRules() throws {
    func plan(
        video: FourCharCode = kCMVideoCodecType_H264,
        upright: Bool = true,
        hdr: Bool = false,
        audio: FourCharCode? = kAudioFormatMPEG4AAC,
        channels: Int = 2
    ) -> RecordingImportPlan {
        RecordingImportPlan.make(for: RecordingImportSource(
            videoCodec: video, isUpright: upright, usesHDR: hdr, audioCodec: audio, audioChannelCount: channels
        ))
    }

    let phone = plan()
    try expect(phone.isCopy && phone.video == .copy && phone.audio == .copy, "An upright H.264 file with AAC is copied")
    try expect(phone.reasons.isEmpty, "A copy has nothing to explain")
    try expect(plan(video: kCMVideoCodecType_HEVC).isCopy, "HEVC is copied")
    try expect(plan(audio: kAudioFormatLinearPCM).isCopy, "PCM sound is copied")
    try expect(plan(audio: nil).audio == .none && plan(audio: nil).isCopy, "A file with no sound is copied without any")

    let turned = plan(upright: false)
    try expect(turned.video == .convert && !turned.isCopy, "A rotated picture is converted so that the pixels are upright")
    try expect(turned.reasons.count == 1, "One reason is given for it")
    try expect(plan(hdr: true).video == .convert, "HDR is converted to SDR")
    try expect(plan(video: kCMVideoCodecType_MPEG4Video).video == .convert, "Other codecs are converted")
    try expect(plan(video: kCMVideoCodecType_AppleProRes422).video == .convert, "ProRes is converted")

    let mp3 = plan(audio: kAudioFormatMPEGLayer3)
    try expect(mp3.audio == .convert && mp3.video == .copy && !mp3.isCopy, "Sound that is not AAC is converted on its own")
    try expect(plan(upright: false, hdr: true).reasons.count == 2, "Every reason is listed")
    try expect(plan(channels: 1).isCopy, "Mono sound is copied")
    let surround = plan(channels: 6)
    try expect(surround.audio == .convert && surround.video == .copy, "Surround sound is converted to stereo on its own")
}

func testImportNamesAndFolders() throws {
    try expect(RecordingImportNaming.isSupported(URL(fileURLWithPath: "/a/Phone.MOV")), ".mov is accepted in any case")
    try expect(RecordingImportNaming.isSupported(URL(fileURLWithPath: "/a/zoom.mp4")), ".mp4 is accepted")
    try expect(RecordingImportNaming.isSupported(URL(fileURLWithPath: "/a/clip.m4v")), ".m4v is accepted")
    try expect(!RecordingImportNaming.isSupported(URL(fileURLWithPath: "/a/clip.mkv")), ".mkv is not")
    try expect(!RecordingImportNaming.isSupported(URL(fileURLWithPath: "/a/clip.mov.txt")), "The last extension counts")

    var parts = DateComponents()
    parts.year = 2026
    parts.month = 12
    parts.day = 9
    parts.hour = 21
    parts.minute = 5
    parts.second = 7
    let date = Calendar.current.date(from: parts) ?? Date()
    let name = RecordingImportNaming.recordingFileName(at: date)
    try expect(name == "CameraRecord_2026-12-09_21-05-07.mov", "An import is named as a camera take: \(name)")
    try expect(RecordingTakeOutputName.isRecordingStem("CameraRecord_2026-12-09_21-05-07"), "The take list reads the name as a take")

    let project = try makeTestDirectory("names")
    defer { try? FileManager.default.removeItem(at: project) }
    let first = RecordingImportNaming.newSessionDirectory(inProject: project, sessionName: "Project - Page: one")
    try expect(first.lastPathComponent == "Project - Page- one", "The folder name is made safe: \(first.lastPathComponent)")
    try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
    let second = RecordingImportNaming.newSessionDirectory(inProject: project, sessionName: "Project - Page: one")
    try expect(second.lastPathComponent == "Project - Page- one 2", "A later take of the page is numbered from 2")
}

// MARK: - Importing

@MainActor
func testImportCopiesAnUprightClip() async throws {
    let work = try makeTestDirectory("copy")
    defer { try? FileManager.default.removeItem(at: work) }
    let source = work.appendingPathComponent("Zoom call.mp4")
    try await writeTestClip(TestClip(), to: source)
    let project = work.appendingPathComponent("Project", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    let sourceBytes = try Data(contentsOf: source)

    let (recordingURL, plan) = try await importTestTake(source, into: project)
    try expect(plan.isCopy, "An upright H.264 file with AAC is copied: \(plan.summary)")
    let sourceAfter = try Data(contentsOf: source)
    try expect(sourceAfter == sourceBytes, "The original is not changed")

    let imported = try await facts(of: recordingURL)
    let original = try await facts(of: source)
    try expect(imported.videoCount == 1 && imported.audioCount == 1, "One picture and one sound track")
    try expect(imported.size == original.size && imported.transformIsIdentity, "The picture is as it was")
    try expect(imported.videoCodec == original.videoCodec, "The picture was not encoded again")
    try expect(imported.audioChannels == 2 && imported.audioSampleRate == 48_000, "48 kHz stereo sound is kept")
    try expect(abs(imported.duration - original.duration) < 0.1, "The length is kept: \(imported.duration) and \(original.duration)")
    try expect(recordingURL.pathExtension == "mov", "The take is a .mov")

    // It is a take the app lists and opens like any other.
    let takes = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Project", markdownTitle: "Team update")
    try expect(takes.count == 1, "The take list shows it: \(takes.count)")
    try expect(
        takes.first?.capturedOutput.outputURL.resolvingSymlinksInPath() == recordingURL.resolvingSymlinksInPath(),
        "It is the imported recording"
    )
    try expect(takes.first?.capturedOutput.isCameraOnlyRecording == true, "It is a camera take, so eye contact and shapes apply")

    let session = recordingURL.deletingLastPathComponent()
    try expect(session.lastPathComponent == "Project - Team update", "In a folder of the page: \(session.lastPathComponent)")
    try expect(
        RecordingCaptionScript.existingURL(forRecordingAt: recordingURL, sessionDirectory: session) != nil,
        "The page's script is kept for the captions"
    )
    try expect(
        RecordingExportNaming.pageTitle(forRecordingAt: recordingURL, sessionDirectory: session) == "Team update",
        "The page's title is kept for the copy's name"
    )
    let record = RecordingImportRecord.read(forRecordingAt: recordingURL, sessionDirectory: session)
    try expect(record?.sourceName == "Zoom call.mp4", "Where it came from is recorded")
    let names = try FileManager.default.contentsOfDirectory(atPath: session.path)
    try expect(names.allSatisfy { !$0.hasSuffix(".partial") }, "No half written file is left: \(names)")

    // A second import of the same page is a second take, in a folder of its own.
    let (again, _) = try await importTestTake(source, into: project)
    try expect(again.deletingLastPathComponent().lastPathComponent == "Project - Team update 2", "A later take is numbered")
    let both = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Project", markdownTitle: "Team update")
    try expect(both.count == 2, "Both are listed")
}

@MainActor
func testImportedTakeSurvivesTheSweepAndIsDeleted() async throws {
    let work = try makeTestDirectory("sweep")
    defer { try? FileManager.default.removeItem(at: work) }
    let source = work.appendingPathComponent("clip.mp4")
    try await writeTestClip(TestClip(), to: source)
    let project = work.appendingPathComponent("Project", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

    let (recordingURL, _) = try await importTestTake(source, into: project)
    let session = recordingURL.deletingLastPathComponent()
    let stem = recordingURL.deletingPathExtension().lastPathComponent

    // An export tidies the folder: the take and what goes with it move into raw_data.
    let exported = session.appendingPathComponent("\(stem)_edited.mov")
    try Data("export".utf8).write(to: exported)
    try RecordingArtifactOrganizer.moveRawArtifacts(in: session, keeping: [exported])
    let rawRecording = session.appendingPathComponent("raw_data").appendingPathComponent(recordingURL.lastPathComponent)
    try expect(FileManager.default.fileExists(atPath: rawRecording.path), "The recording moved into raw_data")

    let takes = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Project", markdownTitle: "Team update")
    try expect(takes.count == 1, "The take is still listed once: \(takes.count)")
    guard let take = takes.first else { return }
    let record = RecordingImportRecord.read(
        forRecordingAt: take.capturedOutput.outputURL, sessionDirectory: take.capturedOutput.sessionDirectory
    )
    try expect(record?.sourceName == "clip.mp4", "Where it came from is still found")
    try expect(
        RecordingCaptionScript.existingURL(
            forRecordingAt: take.capturedOutput.outputURL, sessionDirectory: take.capturedOutput.sessionDirectory
        ) != nil,
        "The script is still found for the captions"
    )

    try RecordingArtifactOrganizer.deleteArtifacts(for: take.capturedOutput)
    // The folder goes too once it is empty.
    let left = (try? FileManager.default.contentsOfDirectory(atPath: session.path)) ?? []
    try expect(left.isEmpty, "Delete Take leaves nothing of the take, its sidecars or its export: \(left)")
}

@MainActor
func testImportKeepsAClipWithNoSound() async throws {
    let work = try makeTestDirectory("silent")
    defer { try? FileManager.default.removeItem(at: work) }
    let source = work.appendingPathComponent("silent.mov")
    try await writeTestClip(TestClip(audioChannels: nil, fileType: .mov), to: source)

    let (recordingURL, plan) = try await importTestTake(source, into: work, script: "")
    try expect(plan.audio == .none, "No sound is added")
    let imported = try await facts(of: recordingURL)
    try expect(imported.videoCount == 1 && imported.audioCount == 0, "Picture only")
    try expect(
        RecordingCaptionScript.existingURL(
            forRecordingAt: recordingURL, sessionDirectory: recordingURL.deletingLastPathComponent()
        ) == nil,
        "A page with no script saves none, so captions come from speech alone"
    )
}

@MainActor
func testImportKeepsThePictureWhenTheSoundStopsEarly() async throws {
    let work = try makeTestDirectory("short-sound")
    defer { try? FileManager.default.removeItem(at: work) }
    let source = work.appendingPathComponent("short.mp4")
    try await writeTestClip(TestClip(frames: 48, audioSeconds: 2), to: source)

    let (recordingURL, plan) = try await importTestTake(source, into: work)
    try expect(plan.isCopy, "The clip is copied: \(plan.summary)")
    let imported = try await facts(of: recordingURL)
    try expect(imported.videoCount == 1 && imported.audioCount == 1, "Both tracks come across")
    try expect(abs(imported.duration - 4) < 0.2, "The picture runs to its end: \(imported.duration)")
}

@MainActor
func testImportTurnsAPhonePictureUpright() async throws {
    let work = try makeTestDirectory("portrait")
    defer { try? FileManager.default.removeItem(at: work) }

    // Stored 1280 x 720, which AVFoundation reads untagged colour as Rec. 709 for,
    // as it does a phone's. A phone's file shifts the turned picture back onto the
    // canvas; one from ffmpeg turns about the corner and has no shift.
    struct Case {
        let name: String
        let transform: CGAffineTransform
        let shown: CGSize
    }
    let portrait = CGSize(width: 720, height: 1280)
    let landscape = CGSize(width: 1280, height: 720)
    let cases = [
        Case(name: "a phone held upright", transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 720, ty: 0), shown: portrait),
        Case(name: "a quarter turn with no shift", transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0), shown: portrait),
        Case(name: "a quarter turn the other way", transform: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0), shown: portrait),
        Case(name: "upside down", transform: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0), shown: landscape),
        Case(name: "a mirrored picture", transform: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 1280, ty: 0), shown: landscape)
    ]

    for (index, item) in cases.enumerated() {
        let source = work.appendingPathComponent("IMG_000\(index).mov")
        try await writeTestClip(TestClip(width: 1280, height: 720, transform: item.transform, fileType: .mov), to: source)

        let (recordingURL, plan) = try await importTestTake(source, into: work)
        try expect(plan.video == .convert && plan.audio == .copy, "\(item.name): converted, sound copied: \(plan.summary)")

        let imported = try await facts(of: recordingURL)
        try expect(imported.transformIsIdentity, "\(item.name): the file no longer asks for a turn")
        try expect(imported.size == item.shown, "\(item.name): the stored picture is the upright one: \(imported.size)")
        try expect(imported.audioChannels == 2 && imported.audioSampleRate == 48_000, "\(item.name): the sound is kept")
        try expect(abs(imported.duration - 2) < 0.2, "\(item.name): the length is kept: \(imported.duration)")
        try expect(
            imported.colourPrimaries == AVVideoColorPrimaries_ITU_R_709_2,
            "\(item.name): the converted picture is tagged Rec. 709"
        )

        // The same picture as the original shows, at the same places. The two
        // colours meet at x = 0.5, so a pixel there is a blend that a turn moves
        // by one column: the two middle points are 16 pixels (at 1280 wide) to
        // either side of the join instead.
        for point in [(0.2, 0.2), (0.8, 0.2), (0.2, 0.8), (0.8, 0.8), (0.4875, 0.1), (0.5125, 0.9)] {
            let before = try await shownPixel(of: source, atX: point.0, y: point.1)
            let after = try await shownPixel(of: recordingURL, atX: point.0, y: point.1)
            try expect(isClose(before, after), "\(item.name): the picture matches at \(point): \(before) and \(after)")
        }
    }
}

@MainActor
func testImportRefusesWhatItCannotUse() async throws {
    let work = try makeTestDirectory("refuse")
    defer { try? FileManager.default.removeItem(at: work) }
    let project = work.appendingPathComponent("Project", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

    func expectRefused(_ source: URL, _ matches: (RecordingImportError) -> Bool, _ message: String) async throws {
        do {
            _ = try await importTestTake(source, into: project)
        } catch let error as RecordingImportError {
            try expect(matches(error), "\(message): \(error)")
            try expect(!error.localizedDescription.isEmpty, "\(message): says why")
            let left = try FileManager.default.contentsOfDirectory(atPath: project.path)
            try expect(left.isEmpty, "\(message): leaves no folder behind: \(left)")
            return
        }
        throw TestFailure.failed("\(message): was imported")
    }

    let garbage = work.appendingPathComponent("broken.mp4")
    try Data((0..<4096).map { UInt8($0 % 251) }).write(to: garbage)
    try await expectRefused(garbage, { if case .unreadable = $0 { true } else { false } }, "Bytes that are not a video")

    let empty = work.appendingPathComponent("empty.mov")
    try Data().write(to: empty)
    try await expectRefused(empty, { if case .unreadable = $0 { true } else { false } }, "An empty file")

    let text = work.appendingPathComponent("notes.txt")
    try Data("not a video".utf8).write(to: text)
    try await expectRefused(text, { if case .unsupportedType = $0 { true } else { false } }, "A text file")

    let missing = work.appendingPathComponent("gone.mov")
    try await expectRefused(missing, { if case .unreadable = $0 { true } else { false } }, "A file that is not there")

    let soundOnly = work.appendingPathComponent("voice.mov")
    try await writeTestClip(TestClip(hasPicture: false, fileType: .mov), to: soundOnly)
    try await expectRefused(soundOnly, { $0 == .noPicture }, "A file with no picture")
}

@MainActor
func testImportCancelLeavesNothing() async throws {
    let work = try makeTestDirectory("cancel")
    defer { try? FileManager.default.removeItem(at: work) }
    let source = work.appendingPathComponent("long.mov")
    let turned = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 90, ty: 0)
    try await writeTestClip(TestClip(frames: 120, transform: turned, fileType: .mov), to: source)
    let project = work.appendingPathComponent("Project", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

    let task = Task {
        try await importTestTake(source, into: project)
    }
    task.cancel()
    do {
        _ = try await task.value
        throw TestFailure.failed("A cancelled import finished")
    } catch is TestFailure {
        throw TestFailure.failed("A cancelled import finished")
    } catch {
        // Either way it stopped.
    }
    let left = try FileManager.default.contentsOfDirectory(atPath: project.path)
    try expect(left.isEmpty, "A cancelled import leaves no folder or file: \(left)")
}

/// Holds the task so that the import can cancel itself part way, which is the one moment a person cancels.
private final class CancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storedTask: Task<(recordingURL: URL, plan: RecordingImportPlan), Error>?
    private var reports = 0

    var task: Task<(recordingURL: URL, plan: RecordingImportPlan), Error>? {
        get { lock.withLock { storedTask } }
        set { lock.withLock { storedTask = newValue } }
    }

    var reportCount: Int {
        lock.withLock { reports }
    }

    func reported() {
        lock.withLock { reports += 1 }
        task?.cancel()
    }
}

@MainActor
func testImportCancelPartWayLeavesNothing() async throws {
    let work = try makeTestDirectory("cancel-part-way")
    defer { try? FileManager.default.removeItem(at: work) }
    let source = work.appendingPathComponent("long.mov")
    let turned = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 90, ty: 0)
    try await writeTestClip(TestClip(frames: 240, transform: turned, fileType: .mov), to: source)
    let project = work.appendingPathComponent("Project", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

    let box = CancelBox()
    box.task = Task {
        try await RecordingVideoImporter.importTake(
            from: source, inProject: project, sessionName: "Project - Page", pageTitle: "Page", scriptText: "",
            progress: { _ in box.reported() }
        )
    }
    var cancelled = false
    do {
        _ = try await box.task?.value
    } catch RecordingImportError.cancelled {
        cancelled = true
    } catch is CancellationError {
        cancelled = true
    }
    try expect(box.reportCount > 0, "The import had started before it was cancelled")
    try expect(cancelled, "Cancelling part way stops the import")
    let left = try FileManager.default.contentsOfDirectory(atPath: project.path)
    try expect(left.isEmpty, "Nothing is left of it: \(left)")
}

@MainActor
func testImportControllerReportsAProblemAndKeepsTheRest() async throws {
    let work = try makeTestDirectory("controller")
    defer { try? FileManager.default.removeItem(at: work) }
    let good = work.appendingPathComponent("good.mp4")
    try await writeTestClip(TestClip(), to: good)
    let bad = work.appendingPathComponent("bad.mp4")
    try Data(repeating: 7, count: 2048).write(to: bad)
    let project = work.appendingPathComponent("Project", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

    let controller = RecordingImportController()
    var changes = 0
    controller.start(
        [bad, good],
        into: RecordingImportController.Target(
            projectURL: project, sessionName: "Project - Page", pageTitle: "Page", scriptText: "Words"
        ),
        onChange: { changes += 1 }
    )
    try expect(controller.isImporting, "It is importing once started")
    for _ in 0..<2000 where controller.isImporting {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    try expect(!controller.isImporting && controller.activity == nil, "It finishes")
    try expect(changes == 1, "The list is told once, for the file that worked")
    try expect(controller.problem?.contains("bad.mp4") == true, "The problem names the file: \(controller.problem ?? "none")")
    let takes = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Project", markdownTitle: "Page")
    try expect(takes.count == 1, "The good file is a take")
}
