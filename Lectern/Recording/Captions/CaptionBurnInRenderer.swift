//
//  CaptionBurnInRenderer.swift
//  Lectern
//
//  Draws captions onto an already rendered video: centred across the frame, at
//  the place and size chosen, white text on a translucent dark box (or as the
//  caption style says), sized from the video's resolution. It works on any
//  finished export and knows nothing about how the picture was composed.
//

import AppKit
import AVFoundation
import CoreText

nonisolated enum CaptionBurnInError: LocalizedError {
    case noVideoTrack
    case readerFailed(String)
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "The video has no video track"
        case .readerFailed(let reason):
            return "The video could not be read: \(reason)"
        case .writerFailed(let reason):
            return "The captioned video could not be written: \(reason)"
        }
    }
}

nonisolated enum CaptionBurnInRenderer {
    private static let colorSpace = CaptionTextRenderer.colorSpace

    /// Captions laid out for a video of the given size: the same cues are
    /// burned in and written to the .srt.
    ///
    /// The look does not change where the lines break, but the size does, so
    /// the size has to be the one the captions are drawn at.
    static func cues(
        for words: [CaptionWord],
        videoSize: CGSize,
        duration: Double?,
        size: CaptionSize = .medium
    ) -> [CaptionCue] {
        let style = CaptionStyle(videoSize: videoSize, size: size)
        let renderer = CaptionTextRenderer(style: style)
        var builder = CaptionCueBuilder(maxLineWidth: style.maxLineWidth, measure: renderer.width(of:))
        builder.mediaDuration = duration
        return builder.cues(from: words)
    }

    static func videoGeometry(of videoURL: URL) async throws -> (size: CGSize, duration: Double) {
        let asset = AVURLAsset(url: videoURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptionBurnInError.noVideoTrack
        }

        // Lectern stores its exports upright, so the stored frame is the
        // frame the viewer sees and captions are laid out for it directly.
        let naturalSize = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration)
        return (naturalSize, duration.seconds)
    }

    /// Re-encodes `sourceURL` with the cues drawn in, writing the result to
    /// `outputURL`. The audio is not decoded: its packets are copied across as
    /// they are stored.
    static func burn(
        _ cues: [CaptionCue],
        into sourceURL: URL,
        outputURL: URL,
        exportSettings: RecordingExportSettings,
        progress: RecordingExportPassProgress? = nil
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptionBurnInError.noVideoTrack
        }
        let (naturalSize, transform, frameRate, videoRange) = try await videoTrack.load(
            .naturalSize,
            .preferredTransform,
            .nominalFrameRate,
            .timeRange
        )

        var audio: [AudioSource] = []
        var endTime = videoRange.end
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let (formats, range) = try await track.load(.formatDescriptions, .timeRange)
            audio.append(AudioSource(track: track, format: formats.first))
            if range.end.isNumeric {
                endTime = CMTimeMaximum(endTime, range.end)
            }
        }

        try render(
            asset: asset,
            videoTrack: videoTrack,
            naturalSize: naturalSize,
            transform: transform,
            frameRate: frameRate,
            audio: audio,
            endTime: endTime,
            cues: cues,
            outputURL: outputURL,
            exportSettings: exportSettings,
            progress: progress
        )
    }

    private struct AudioSource {
        let track: AVAssetTrack
        let format: CMFormatDescription?
    }

    private struct AudioCopy {
        let reader: AVAssetReader
        let output: AVAssetReaderTrackOutput
        let input: AVAssetWriterInput
        var isFinished = false
    }

    private static func render(
        asset: AVAsset,
        videoTrack: AVAssetTrack,
        naturalSize: CGSize,
        transform: CGAffineTransform,
        frameRate: Float,
        audio: [AudioSource],
        endTime: CMTime,
        cues: [CaptionCue],
        outputURL: URL,
        exportSettings: RecordingExportSettings,
        progress: RecordingExportPassProgress?
    ) throws {
        let width = Int(naturalSize.width.rounded())
        let height = Int(naturalSize.height.rounded())
        let renderer = CaptionTextRenderer(style: CaptionStyle(
            videoSize: naturalSize,
            appearance: exportSettings.captionAppearance,
            placement: exportSettings.captionPlacement,
            size: exportSettings.captionSize
        ))

        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        // The frames are drawn on in place, so they must be our own copies.
        readerOutput.alwaysCopiesSampleData = true
        guard reader.canAdd(readerOutput) else {
            throw CaptionBurnInError.readerFailed("unsupported video track")
        }
        reader.add(readerOutput)

        let expectedFrameRate = frameRate >= 1 ? Int(frameRate.rounded()) : 60
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: exportSettings.videoCompressionProperties(
                for: naturalSize,
                keyFrameInterval: 30,
                expectedFrameRate: expectedFrameRate
            )
        ])
        writerInput.expectsMediaDataInRealTime = false
        writerInput.transform = transform

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
        )
        guard writer.canAdd(writerInput) else {
            throw CaptionBurnInError.writerFailed("unsupported video settings")
        }
        writer.add(writerInput)

        // Each audio track gets a reader of its own, so that it can be read at
        // whatever pace the writer asks for it.
        var audioCopies: [AudioCopy] = []
        for source in audio {
            let audioReader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: source.track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: source.format)
            input.expectsMediaDataInRealTime = false
            guard audioReader.canAdd(output), writer.canAdd(input) else {
                throw CaptionBurnInError.writerFailed("unsupported audio track")
            }
            audioReader.add(output)
            writer.add(input)
            audioCopies.append(AudioCopy(reader: audioReader, output: output, input: input))
        }

        let readers = [reader] + audioCopies.map(\.reader)
        for reader in readers {
            guard reader.startReading() else {
                readers.forEach { $0.cancelReading() }
                throw CaptionBurnInError.readerFailed(reader.error?.localizedDescription ?? "reader failed to start")
            }
        }
        guard writer.startWriting() else {
            readers.forEach { $0.cancelReading() }
            throw CaptionBurnInError.writerFailed(writer.error?.localizedDescription ?? "writer failed to start")
        }
        writer.startSession(atSourceTime: .zero)

        var cueIndex = 0
        // The picture changes when the caption does, and, if the word being
        // said is picked out, when the next word begins.
        var drawnKey: [Int?]?
        var drawnImage: CGImage?
        var videoFinished = false
        var appendFailed = false

        // The writer says which track it wants next, to keep picture and sound
        // interleaved in the file.
        while writer.status == .writing, !appendFailed,
              !videoFinished || audioCopies.contains(where: { !$0.isFinished }) {
            var madeProgress = false

            if !videoFinished, writerInput.isReadyForMoreMediaData {
                madeProgress = true
                if let sampleBuffer = readerOutput.copyNextSampleBuffer() {
                    if let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                        let seconds = time.seconds

                        while cueIndex < cues.count, cues[cueIndex].end <= seconds {
                            cueIndex += 1
                        }
                        if cueIndex < cues.count, cues[cueIndex].start <= seconds {
                            let cue = cues[cueIndex]
                            let activeWord = renderer.style.appearance.highlightsSpokenWord
                                ? cue.activeWordIndex(at: seconds)
                                : nil
                            if drawnKey != [cueIndex, activeWord] {
                                drawnImage = renderer.image(for: cue, activeWord: activeWord)
                                drawnKey = [cueIndex, activeWord]
                            }
                            if let drawnImage {
                                draw(drawnImage, onto: pixelBuffer, style: renderer.style)
                            }
                        }

                        appendFailed = !adaptor.append(pixelBuffer, withPresentationTime: time)
                        if endTime.seconds > 0 {
                            progress?(seconds / endTime.seconds)
                        }
                    }
                } else {
                    writerInput.markAsFinished()
                    videoFinished = true
                }
            }

            for index in audioCopies.indices where !audioCopies[index].isFinished && !appendFailed {
                let copy = audioCopies[index]
                guard copy.input.isReadyForMoreMediaData else { continue }

                madeProgress = true
                if let sampleBuffer = copy.output.copyNextSampleBuffer() {
                    appendFailed = !copy.input.append(sampleBuffer)
                } else {
                    copy.input.markAsFinished()
                    audioCopies[index].isFinished = true
                }
            }

            if !madeProgress {
                Thread.sleep(forTimeInterval: 0.002)
            }
        }

        let readerError = readers.first { $0.status == .failed }?.error
        readers.forEach { $0.cancelReading() }

        guard !appendFailed, readerError == nil, writer.status == .writing else {
            let writerError = writer.error
            writer.cancelWriting()
            if let readerError {
                throw CaptionBurnInError.readerFailed(readerError.localizedDescription)
            }
            throw CaptionBurnInError.writerFailed(writerError?.localizedDescription ?? "writing stopped early")
        }

        // Without this the last frame would be given a duration of its own
        // and the video would no longer end where it did.
        if endTime.isNumeric {
            writer.endSession(atSourceTime: endTime)
        }

        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting {
            finished.signal()
        }
        finished.wait()

        guard writer.status == .completed else {
            throw CaptionBurnInError.writerFailed(writer.error?.localizedDescription ?? "writing stopped early")
        }
    }

    /// Draws the caption straight onto the frame's pixels, centred across the
    /// frame and placed as the style says.
    private static func draw(_ image: CGImage, onto pixelBuffer: CVPixelBuffer, style: CaptionStyle) {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
              let context = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
              ) else {
            return
        }

        // A single word too long for the frame is scaled down rather than cut off.
        let scale = min(1, CGFloat(style.maxBoxWidth) / CGFloat(image.width))
        let drawWidth = (CGFloat(image.width) * scale).rounded()
        let drawHeight = (CGFloat(image.height) * scale).rounded()
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(
            x: ((CGFloat(width) - drawWidth) / 2).rounded(),
            y: CGFloat(style.boxOriginY(forBoxHeight: Double(drawHeight)).rounded()),
            width: drawWidth,
            height: drawHeight
        ))
    }
}
