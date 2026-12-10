//
//  FaceTrackAnalyzer.swift
//  Lectern
//
//  Finds the speaker's face in a recording with Apple's Vision framework, a
//  few times a second, so that a taller or squarer export can be cropped
//  around them. It reads the recording itself, before any eye contact, and
//  needs nothing installed.
//

import AVFoundation
import Vision

nonisolated enum FaceTrackAnalyzer {
    static let samplesPerSecond = 8.0
    /// Footage either side of what is kept is looked at too, for the smoothing.
    static let margin = 1.0
    /// The long side of the pictures Vision looks at.
    static let decodeLongSide = 640.0

    enum AnalysisError: Error {
        case noVideoTrack
        case cannotRead(String)
    }

    /// The stretches to read: each kept range with its margin, joined where
    /// they meet, inside the recording.
    static func rangesToRead(keptRanges: [ClosedRange<Double>], duration: Double) -> [ClosedRange<Double>] {
        let widened = keptRanges
            .map { max(0, $0.lowerBound - margin)...min(duration, $0.upperBound + margin) }
            .filter { $0.lowerBound < $0.upperBound }
            .sorted { $0.lowerBound < $1.lowerBound }
        var merged: [ClosedRange<Double>] = []
        for range in widened {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// Of several faces, the largest at first and afterwards the one nearest
    /// the last choice.
    static func chooseFace(from faces: [CGRect], previous: CGRect?) -> CGRect? {
        guard let largest = faces.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        guard let previous else { return largest }
        return faces.min { distance($0, previous) < distance($1, previous) }
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> Double {
        let dx = Double(a.midX - b.midX)
        let dy = Double(a.midY - b.midY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// One sample for each frame about an eighth of a second after the last
    /// one, with the face as fractions of the picture from the top left.
    static func analyse(
        videoURL: URL,
        keptRanges: [ClosedRange<Double>],
        progress: RecordingExportPassProgress? = nil
    ) async throws -> [FaceSample] {
        let asset = AVURLAsset(url: videoURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw AnalysisError.noVideoTrack }

        let duration = try await CMTimeGetSeconds(asset.load(.duration))
        let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
        let size = naturalSize.applying(transform)
        let scale = min(1, decodeLongSide / Double(max(abs(size.width), abs(size.height), 1)))
        let readerSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: max(2, Int((Double(abs(size.width)) * scale).rounded())),
            kCVPixelBufferHeightKey as String: max(2, Int((Double(abs(size.height)) * scale).rounded()))
        ]

        let ranges = rangesToRead(keptRanges: keptRanges, duration: duration)
        let total = ranges.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
        var done = 0.0
        var samples: [FaceSample] = []
        var previous: CGRect?
        let spacing = 1 / samplesPerSecond - 0.01

        for range in ranges {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                end: CMTime(seconds: range.upperBound, preferredTimescale: 600)
            )
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: readerSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw AnalysisError.cannotRead("unsupported video track") }
            reader.add(output)
            guard reader.startReading() else {
                throw AnalysisError.cannotRead(reader.error?.localizedDescription ?? "reader failed to start")
            }

            var lastSampled = -Double.infinity
            while let buffer = output.copyNextSampleBuffer() {
                let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
                guard time.isFinite, range.contains(time), time - lastSampled >= spacing,
                      let pixels = CMSampleBufferGetImageBuffer(buffer)
                else {
                    continue
                }
                lastSampled = time

                let request = VNDetectFaceRectanglesRequest()
                try? VNImageRequestHandler(cvPixelBuffer: pixels, options: [:]).perform([request])
                // Vision counts from the bottom left; the plan counts from the top.
                let faces = (request.results ?? []).map {
                    CGRect(
                        x: $0.boundingBox.minX,
                        y: 1 - $0.boundingBox.maxY,
                        width: $0.boundingBox.width,
                        height: $0.boundingBox.height
                    )
                }
                let chosen = chooseFace(from: faces, previous: previous)
                previous = chosen ?? previous
                samples.append(FaceSample(time: time, box: chosen))
                if total > 0 {
                    progress?(min(1, (done + time - range.lowerBound) / total))
                }
            }
            reader.cancelReading()
            done += range.upperBound - range.lowerBound
        }
        return samples
    }
}
