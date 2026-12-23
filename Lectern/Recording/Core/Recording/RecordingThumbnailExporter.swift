//
//  RecordingThumbnailExporter.swift
//  Lectern
//
//  Makes the thumbnail of an export: a JPEG the size of the video, taken from
//  the exported file itself, so that eye contact and the crop are in it. It is
//  made before captions are drawn, so it has none.
//

import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import Vision

nonisolated enum RecordingThumbnailExporter {
    /// Where the thumbnail of a video goes: beside it, same name.
    static func url(forVideoAt videoURL: URL) -> URL {
        videoURL.deletingPathExtension().appendingPathExtension("jpg")
    }

    /// A thumbnail over this size is saved again at lower quality.
    static let sizeLimit = 2_000_000
    static let qualities = [0.9, 0.8, 0.7]
    /// The longest side of the pictures that are looked at to choose.
    static let candidateLongSide = 960.0

    /// - Parameters:
    ///   - thumbnail: Where the frame comes from. A chosen frame is a time of
    ///     the recording, and is used as it is, name caption or not.
    ///   - timeMap: How the recording's times land in the export.
    ///   - lowerThird: The name caption, if it is on: the automatic choice keeps
    ///     clear of the moments it shows.
    ///   - alsoAvoiding: Other stretches of the export to keep clear of, where
    ///     pictures lie over the video.
    /// - Returns: The file written, if any, and what to tell the user.
    static func writeThumbnail(
        forVideoAt videoURL: URL,
        thumbnail: RecordingExportThumbnail,
        timeMap: RecordingEditTimeMap,
        lowerThird: LowerThirdConfiguration?,
        alsoAvoiding stretches: [ClosedRange<Double>] = [],
        progress: RecordingExportPassProgress? = nil
    ) async -> (url: URL?, notes: [String]) {
        if thumbnail == .none { return (nil, []) }
        do {
            let asset = AVURLAsset(url: videoURL)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0 else { return (nil, ["The thumbnail could not be made."]) }

            var notes: [String] = []
            var time: Double?
            if case .sourceTime(let source) = thumbnail {
                if let output = timeMap.outputTime(forSource: source) {
                    time = min(max(output, 0), max(duration - 0.05, 0))
                } else {
                    notes.append("The frame chosen for the thumbnail was cut out, so one was picked for you.")
                }
            }
            let chosen: Double
            if let time {
                chosen = time
            } else {
                let caption = lowerThird.flatMap { LowerThirdTiming.window(for: $0, exportDuration: duration) }
                chosen = try await automaticTime(
                    for: asset,
                    duration: duration,
                    avoiding: (caption.map { [$0] } ?? []) + stretches,
                    progress: progress
                )
            }

            let url = Self.url(forVideoAt: videoURL)
            try await writeFrame(of: asset, at: chosen, to: url)
            progress?(1)
            return (url, notes)
        } catch {
            print("⚠️  The thumbnail could not be made: \(error.localizedDescription)")
            return (nil, ["The thumbnail could not be made."])
        }
    }

    private static func generator(for asset: AVAsset, longSide: Double?) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        if let longSide {
            generator.maximumSize = CGSize(width: longSide, height: longSide)
        }
        return generator
    }

    private static func automaticTime(
        for asset: AVAsset,
        duration: Double,
        avoiding: [ClosedRange<Double>],
        progress: RecordingExportPassProgress?
    ) async throws -> Double {
        let generator = generator(for: asset, longSide: candidateLongSide)
        var candidates: [ThumbnailCandidate] = []
        let times = RecordingThumbnailPicker.candidateTimes(duration: duration)
        for (index, time) in times.enumerated() {
            progress?(Double(index) / Double(times.count))
            guard let (image, _) = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) else {
                continue
            }
            candidates.append(candidate(from: image, at: time))
        }
        return RecordingThumbnailPicker.pick(candidates, duration: duration, avoidingAll: avoiding)
    }

    /// The largest face of the picture, how open its eyes are and how good a
    /// picture of it this is.
    private static func candidate(from image: CGImage, at time: Double) -> ThumbnailCandidate {
        let landmarks = VNDetectFaceLandmarksRequest()
        let quality = VNDetectFaceCaptureQualityRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([landmarks, quality])

        let faces = landmarks.results ?? []
        guard let face = faces.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height })
        else {
            return ThumbnailCandidate(time: time, hasFace: false, eyeOpenness: nil, quality: nil)
        }

        let size = CGSize(width: image.width, height: image.height)
        let eyes = [face.landmarks?.leftEye, face.landmarks?.rightEye].compactMap { region in
            region.flatMap { RecordingThumbnailPicker.eyeOpenness(outline: $0.pointsInImage(imageSize: size)) }
        }
        // Of the faces the quality request found, the one that is this one.
        let match = (quality.results ?? []).min { distance($0.boundingBox, face.boundingBox) < distance($1.boundingBox, face.boundingBox) }
        return ThumbnailCandidate(
            time: time,
            hasFace: true,
            eyeOpenness: eyes.isEmpty ? nil : eyes.reduce(0, +) / Double(eyes.count),
            quality: match?.faceCaptureQuality.map(Double.init)
        )
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> Double {
        Double(hypot(a.midX - b.midX, a.midY - b.midY))
    }

    /// The frame at full size, as a JPEG that is not much over 2 MB.
    private static func writeFrame(of asset: AVAsset, at time: Double, to url: URL) async throws {
        let (image, _) = try await generator(for: asset, longSide: nil)
            .image(at: CMTime(seconds: time, preferredTimescale: 600))
        for quality in qualities {
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(
                destination,
                image,
                [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            )
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if bytes <= sizeLimit { return }
        }
    }
}
