//
//  RecordingVideoImporter.swift
//  Lectern
//
//  Brings a video from outside in as a take. The first picture track and the
//  first sound track are written to a new .mov: copied as they are when the
//  export can read them as they are, otherwise converted. Nothing else of the
//  file comes along (subtitles, timecode, extra sound tracks), and the original
//  is only ever read.
//

import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

nonisolated enum RecordingVideoImporter {
    /// A file the importer has looked at.
    struct Inspection: Sendable {
        let plan: RecordingImportPlan
        /// Seconds, for the progress bar.
        let duration: Double
        /// The picture's size as it is shown, whatever the file stores.
        let size: CGSize
        let frameRate: Float
    }

    /// Reads what the file is made of and decides how to bring it in.
    static func inspect(_ sourceURL: URL) async throws -> Inspection {
        guard RecordingImportNaming.isSupported(sourceURL) else {
            throw RecordingImportError.unsupportedType(sourceURL.lastPathComponent)
        }

        let asset = AVURLAsset(url: sourceURL)
        let readable: Bool
        let protected: Bool
        let duration: CMTime
        do {
            (readable, protected, duration) = try await asset.load(.isReadable, .hasProtectedContent, .duration)
        } catch {
            throw RecordingImportError.unreadable(error.localizedDescription)
        }
        guard readable else { throw RecordingImportError.unreadable("It is not a video Lectern can open.") }
        guard !protected else { throw RecordingImportError.protectedContent }

        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else {
            throw RecordingImportError.noPicture
        }
        let videoFormats: [CMFormatDescription]
        let naturalSize: CGSize
        let transform: CGAffineTransform
        let frameRate: Float
        do {
            (videoFormats, naturalSize, transform, frameRate) = try await videoTrack.load(
                .formatDescriptions, .naturalSize, .preferredTransform, .nominalFrameRate
            )
        } catch {
            throw RecordingImportError.unreadable(error.localizedDescription)
        }
        guard let videoFormat = videoFormats.first, duration.seconds.isFinite, duration.seconds > 0 else {
            throw RecordingImportError.unreadable("It has no length.")
        }

        var audioCodec: FourCharCode?
        var audioChannelCount = 2
        if let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first,
           let audioFormats = try? await audioTrack.load(.formatDescriptions),
           let audioFormat = audioFormats.first {
            audioCodec = CMFormatDescriptionGetMediaSubType(audioFormat)
            if let description = CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee {
                audioChannelCount = Int(description.mChannelsPerFrame)
            }
        }

        let source = RecordingImportSource(
            videoCodec: CMFormatDescriptionGetMediaSubType(videoFormat),
            isUpright: transform.isIdentity,
            usesHDR: isHDR(videoFormat),
            audioCodec: audioCodec,
            audioChannelCount: audioChannelCount
        )
        let upright = naturalSize.applying(transform)
        return Inspection(
            plan: RecordingImportPlan.make(for: source),
            duration: duration.seconds,
            size: CGSize(width: abs(upright.width), height: abs(upright.height)),
            frameRate: frameRate
        )
    }

    /// Writes the take to `destinationURL`, which must not exist and must end
    /// in .mov. `progress` is called with 0 to 1 from a background thread. A
    /// file that is cancelled or fails is removed.
    @discardableResult
    static func importVideo(
        from sourceURL: URL,
        to destinationURL: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> RecordingImportPlan {
        let inspection = try await inspect(sourceURL)
        try checkFreeSpace(for: sourceURL, at: destinationURL.deletingLastPathComponent())

        // Written under a name the take list cannot see, then renamed, so that
        // a half written take is never listed or opened.
        let partialURL = destinationURL.appendingPathExtension("partial")
        try? FileManager.default.removeItem(at: partialURL)

        let work = Task.detached(priority: .userInitiated) {
            try await write(from: sourceURL, to: partialURL, inspection: inspection, progress: progress)
        }
        do {
            try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            try FileManager.default.moveItem(at: partialURL, to: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: partialURL)
            throw error
        }
        return inspection.plan
    }

    /// Brings the file in as a new take of a page: a folder of its own in the
    /// project, named as the recorder would name it, with the recording, the
    /// page's script (so captions can follow its wording), the page's title
    /// (which names the copy made for sharing) and a record of where it came
    /// from. Returns the recording. A take that fails or is cancelled leaves
    /// nothing behind.
    static func importTake(
        from sourceURL: URL,
        inProject projectURL: URL,
        sessionName: String,
        pageTitle: String,
        scriptText: String,
        now: Date = Date(),
        fileManager: FileManager = .default,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (recordingURL: URL, plan: RecordingImportPlan) {
        // Looked at first, so that a file that cannot be used makes no folder.
        let inspection = try await inspect(sourceURL)

        let sessionDirectory = RecordingImportNaming.newSessionDirectory(
            inProject: projectURL,
            sessionName: sessionName,
            fileManager: fileManager
        )
        do {
            try fileManager.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        } catch {
            throw RecordingImportError.failed(error.localizedDescription)
        }

        let recordingURL = sessionDirectory.appendingPathComponent(RecordingImportNaming.recordingFileName(at: now))
        do {
            // Before the recording appears, so that a take is never listed without them.
            RecordingCaptionScript.save(scriptText, forRecordingAt: recordingURL)
            RecordingExportNaming.savePageTitle(pageTitle, forRecordingAt: recordingURL)
            try RecordingImportRecord.write(
                RecordingImportRecord(
                    sourceName: sourceURL.lastPathComponent,
                    importedAt: now,
                    summary: inspection.plan.summary
                ),
                forRecordingAt: recordingURL
            )
            let plan = try await importVideo(from: sourceURL, to: recordingURL, progress: progress)
            try Task.checkCancellation()
            // Black bars that are part of the picture are recorded, not cut
            // out of the video. A take with none is recorded as looked at, so
            // that opening it does not search again.
            let content = await BlackBarDetector.analyse(videoURL: recordingURL)
            try? RecordingTakeFraming(contentRect: content).write(
                forRecordingAt: recordingURL,
                sessionDirectory: sessionDirectory
            )
            return (recordingURL, plan)
        } catch {
            // Only what this import made: the folder is new, and holds nothing else.
            try? fileManager.removeItem(at: sessionDirectory)
            throw error
        }
    }

    // MARK: - Writing

    private static func write(
        from sourceURL: URL,
        to partialURL: URL,
        inspection: Inspection,
        progress: @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
              let (videoFormats, transform, naturalSize) = try? await videoTrack.load(
                  .formatDescriptions, .preferredTransform, .naturalSize
              )
        else {
            throw RecordingImportError.noPicture
        }
        var audioTrack: AVAssetTrack?
        var audioFormats: [CMFormatDescription] = []
        if inspection.plan.audio != .none {
            audioTrack = try? await asset.loadTracks(withMediaType: .audio).first
            if let audioTrack {
                audioFormats = (try? await audioTrack.load(.formatDescriptions)) ?? []
            }
        }
        let plan = inspection.plan

        let reader: AVAssetReader
        let writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: asset)
            writer = try AVAssetWriter(outputURL: partialURL, fileType: .mov)
        } catch {
            throw RecordingImportError.failed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = false

        // Picture.
        let videoOutput: AVAssetReaderOutput
        let videoInput: AVAssetWriterInput
        if plan.video == .copy {
            videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
            videoInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: nil,
                sourceFormatHint: videoFormats.first
            )
        } else {
            let size = inspection.size
            let composition = uprightComposition(
                track: videoTrack,
                transform: transform,
                naturalSize: naturalSize,
                duration: inspection.duration,
                size: size,
                frameRate: inspection.frameRate
            )
            let output = AVAssetReaderVideoCompositionOutput(
                videoTracks: [videoTrack],
                videoSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ]
            )
            output.videoComposition = composition
            videoOutput = output
            videoInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: convertedVideoSettings(size: size, frameRate: inspection.frameRate)
            )
        }
        videoOutput.alwaysCopiesSampleData = false
        videoInput.expectsMediaDataInRealTime = false
        guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else {
            throw RecordingImportError.failed("The picture cannot be written to a .mov.")
        }
        reader.add(videoOutput)
        writer.add(videoInput)

        // Sound.
        var audioOutput: AVAssetReaderOutput?
        var audioInput: AVAssetWriterInput?
        if let audioTrack {
            if plan.audio == .copy {
                let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                audioOutput = output
                audioInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: nil,
                    sourceFormatHint: audioFormats.first
                )
            } else {
                audioOutput = AVAssetReaderTrackOutput(
                    track: audioTrack,
                    outputSettings: [
                        AVFormatIDKey: kAudioFormatLinearPCM,
                        AVLinearPCMBitDepthKey: 32,
                        AVLinearPCMIsFloatKey: true,
                        AVLinearPCMIsNonInterleaved: false,
                        AVLinearPCMIsBigEndianKey: false,
                        AVSampleRateKey: 48_000,
                        AVNumberOfChannelsKey: 2
                    ]
                )
                audioInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: 48_000,
                        AVNumberOfChannelsKey: 2,
                        AVEncoderBitRateKey: 192_000
                    ]
                )
            }
            audioInput?.expectsMediaDataInRealTime = false
            if let audioOutput, let audioInput {
                guard reader.canAdd(audioOutput), writer.canAdd(audioInput) else {
                    throw RecordingImportError.failed("The sound cannot be written to a .mov.")
                }
                reader.add(audioOutput)
                writer.add(audioInput)
            }
        }

        try copySamples(
            reader: reader,
            writer: writer,
            video: (videoOutput, videoInput),
            audio: audioOutput.flatMap { output in audioInput.map { (output, $0) } },
            duration: inspection.duration,
            progress: progress
        )
    }

    /// Runs the reader into the writer until the file is done. Blocks, so it
    /// stays off the main thread.
    private static func copySamples(
        reader: AVAssetReader,
        writer: AVAssetWriter,
        video: (output: AVAssetReaderOutput, input: AVAssetWriterInput),
        audio: (output: AVAssetReaderOutput, input: AVAssetWriterInput)?,
        duration: Double,
        progress: @Sendable (Double) -> Void
    ) throws {
        let videoOutput = video.output
        let videoInput = video.input
        let audioOutput = audio?.output
        let audioInput = audio?.input

        guard reader.startReading() else {
            throw RecordingImportError.unreadable(reader.error?.localizedDescription ?? "The picture could not be read.")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw RecordingImportError.failed(writer.error?.localizedDescription ?? "The file could not be written.")
        }

        func abandon(_ error: Error) -> Error {
            reader.cancelReading()
            writer.cancelWriting()
            return error
        }

        var nextVideo = nextSample(from: videoOutput)
        var nextAudio = audioOutput.flatMap { nextSample(from: $0) }
        guard let firstVideo = nextVideo else {
            throw abandon(RecordingImportError.unreadable(reader.error?.localizedDescription ?? "It has no picture frames."))
        }

        // The take starts where the first sample is, so a file that begins a
        // fraction after zero keeps its sound and picture together.
        var start = CMSampleBufferGetPresentationTimeStamp(firstVideo)
        if let nextAudio {
            let audioStart = CMSampleBufferGetPresentationTimeStamp(nextAudio)
            if audioStart.isValid, audioStart < start { start = audioStart }
        }
        writer.startSession(atSourceTime: start.isValid ? start : .zero)
        if nextAudio == nil { audioInput?.markAsFinished() }

        let total = max(duration, 0.001)
        var lastReport = 0.0

        while nextVideo != nil || nextAudio != nil {
            if Task.isCancelled { throw abandon(RecordingImportError.cancelled) }

            let earlierIsVideo: Bool
            switch (nextVideo, nextAudio) {
            case (nil, _): earlierIsVideo = false
            case (_, nil): earlierIsVideo = true
            case (let video?, let audio?): earlierIsVideo = sortTime(video) <= sortTime(audio)
            }

            // The earlier sample goes first. A writer that is not taking that
            // track yet is waiting for the other one, so that goes instead.
            var chosen: Bool?
            while chosen == nil {
                if Task.isCancelled { throw abandon(RecordingImportError.cancelled) }
                if writer.status != .writing {
                    throw abandon(RecordingImportError.failed(writer.error?.localizedDescription ?? "Writing stopped."))
                }
                let videoReady = nextVideo != nil && videoInput.isReadyForMoreMediaData
                let audioReady = nextAudio != nil && audioInput?.isReadyForMoreMediaData == true
                if earlierIsVideo ? videoReady : audioReady {
                    chosen = earlierIsVideo
                } else if earlierIsVideo ? audioReady : videoReady {
                    chosen = !earlierIsVideo
                } else {
                    Thread.sleep(forTimeInterval: 0.002)
                }
            }
            let useVideo = chosen == true
            guard let input = useVideo ? videoInput : audioInput else { break }

            if useVideo, let sample = nextVideo {
                guard input.append(sample) else {
                    throw abandon(RecordingImportError.failed(writer.error?.localizedDescription ?? "The picture could not be written."))
                }
                let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                if seconds.isFinite, seconds - lastReport >= 0.25 {
                    lastReport = seconds
                    progress(min(max(seconds / total, 0), 0.99))
                }
                nextVideo = nextSample(from: videoOutput)
                if nextVideo == nil { videoInput.markAsFinished() }
            } else if let sample = nextAudio {
                guard input.append(sample) else {
                    throw abandon(RecordingImportError.failed(writer.error?.localizedDescription ?? "The sound could not be written."))
                }
                nextAudio = audioOutput.flatMap { nextSample(from: $0) }
                // A track that has ended is finished now, or the writer holds the other back waiting for it.
                if nextAudio == nil { audioInput?.markAsFinished() }
            }
        }

        if reader.status == .failed {
            throw abandon(RecordingImportError.unreadable(reader.error?.localizedDescription ?? "The file stopped being readable."))
        }

        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        guard writer.status == .completed else {
            throw RecordingImportError.failed(writer.error?.localizedDescription ?? "The file could not be finished.")
        }
        progress(1)
    }

    /// The next sample with something in it. A reader also hands back empty
    /// buffers that only mark where an edit list starts or the track ends; a
    /// writer given one stops taking anything more.
    private static func nextSample(from output: AVAssetReaderOutput) -> CMSampleBuffer? {
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { return sample }
        }
        return nil
    }

    /// Where a sample sorts between the two tracks.
    private static func sortTime(_ sample: CMSampleBuffer) -> Double {
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        return time.isValid ? time.seconds : 0
    }

    /// Turns the picture upright and, for HDR, into the SDR the export reads.
    private static func uprightComposition(
        track: AVAssetTrack,
        transform: CGAffineTransform,
        naturalSize: CGSize,
        duration: Double,
        size: CGSize,
        frameRate: Float
    ) -> AVVideoComposition {
        let composition = AVMutableVideoComposition()
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(frameRate, 1).rounded()))

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: duration + 1, preferredTimescale: 600))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        // The turn is about the corner, so it can leave the picture off the
        // canvas (a file from ffmpeg has no shift in it, a phone's does).
        // Moved back so that the turned picture starts at the corner.
        let turned = CGRect(origin: .zero, size: naturalSize).applying(transform)
        layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -turned.minX, y: -turned.minY)), at: .zero)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]

        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return composition
    }

    private static func convertedVideoSettings(size: CGSize, frameRate: Float) -> [String: Any] {
        let fps = Double(max(frameRate, 1))
        let bitRate = min(max(Int(size.width * size.height * fps * 0.2), 6_000_000), 60_000_000)
        return [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: RecordingVideoColor.rec709Properties,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: Int(fps.rounded()) * 2
            ]
        ]
    }

    private static func isHDR(_ format: CMFormatDescription) -> Bool {
        let key = kCMFormatDescriptionExtension_TransferFunction
        guard let transfer = CMFormatDescriptionGetExtension(format, extensionKey: key) as? String else {
            return false
        }
        return transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String
            || transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
    }

    /// A copy needs about the size of the original, a conversion a little
    /// more. Refusing early beats a half written file and a full disk.
    private static func checkFreeSpace(for sourceURL: URL, at folderURL: URL) throws {
        let sourceSize = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        var probe = folderURL
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe.deleteLastPathComponent()
        }
        guard let free = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        else {
            return
        }
        if Int64(sourceSize) * 2 > free { throw RecordingImportError.notEnoughSpace }
    }
}
