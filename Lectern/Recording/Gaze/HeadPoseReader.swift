//
//  HeadPoseReader.swift
//  Lectern
//
//  The fallback for the eye contact row when Locked Gaze cannot run: it reads
//  a movie of the speaker five times a second and asks Vision where the head
//  points in each frame. That says whether the face turns to the camera, not
//  where the eyes look, so a share made from it is labelled as the head's.
//
//  Vision's face rectangles request, revision 3, gives the yaw and the pitch
//  as continuous angles in radians (revisions before it give coarse yaw and
//  no pitch). Pitch is declared for macOS 12 and later in the SDK header;
//  the app's minimum is macOS 14.1, so it is always there to ask for.
//
//  It needs no model, no Locked Gaze and no particular chip. It runs away from
//  the main thread, stops when its task is cancelled, and never changes the
//  movie it reads. What is counted from the samples is in CoachingEyeContact.swift.
//

import AVFoundation
import CoreVideo
import Foundation
import Vision

nonisolated enum HeadPoseReader {
    /// A run of failures this long means something is wrong with Vision, not with a frame.
    static let maximumConsecutiveErrors = 30

    /// What Vision found in one frame: the largest face, which is the speaker's, with its angles.
    /// - Parameter faces: The observations of the request. Empty means no face.
    static func observation(from faces: [VNFaceObservation], at time: Double) -> HeadPoseObservation {
        guard let face = faces.max(by: { area($0) < area($1) }) else {
            return HeadPoseObservation(time: time, faceFound: false, yaw: nil, pitch: nil)
        }
        return HeadPoseObservation(
            time: time,
            faceFound: true,
            yaw: face.yaw?.doubleValue,
            pitch: face.pitch?.doubleValue
        )
    }

    private static func area(_ face: VNFaceObservation) -> CGFloat {
        face.boundingBox.width * face.boundingBox.height
    }

    /// Asks Vision about one frame.
    static func measure(_ pixels: CVPixelBuffer, at time: Double) throws -> HeadPoseObservation {
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3
        try VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up, options: [:]).perform([request])
        return observation(from: request.results ?? [], at: time)
    }

    /// Reads `movieURL` and measures a frame about every fifth of a second.
    /// - Parameter progress: Called with a fraction from 0 to 1.
    static func read(
        movieURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [GazeSample] {
        let asset = AVURLAsset(url: movieURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw GazeError.message("This take has no camera picture.")
        }
        let duration = try await CMTimeGetSeconds(asset.load(.duration))
        let reader = try AVAssetReader(asset: asset)
        // The frames as they were recorded, as the Locked Gaze reader and the export see them.
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw GazeError.message("This camera picture cannot be read.") }
        reader.add(output)
        guard reader.startReading() else {
            throw GazeError.message(reader.error?.localizedDescription ?? "The camera picture could not be opened.")
        }
        defer { reader.cancelReading() }

        var samples: [GazeSample] = []
        let spacing = 1 / GazeShareAnalyser.framesPerSecond - 0.01
        var lastSampled = -Double.infinity
        var consecutiveErrors = 0
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
            guard time.isFinite, time - lastSampled >= spacing, let pixels = CMSampleBufferGetImageBuffer(buffer) else {
                continue
            }
            lastSampled = time

            let outcome: GazeSample? = autoreleasepool {
                (try? measure(pixels, at: time))?.sample
            }
            if let outcome {
                consecutiveErrors = 0
                samples.append(outcome)
            } else {
                consecutiveErrors += 1
                samples.append(GazeSample(time: time, pitch: 0, yaw: 0, faceFound: false, blink: false, failed: true))
                if consecutiveErrors >= maximumConsecutiveErrors {
                    throw GazeError.message("Facing the lens stopped after repeated errors.")
                }
            }
            if duration > 0 { progress?(min(1, time / duration)) }
        }
        if reader.status == .failed {
            throw GazeError.message(reader.error?.localizedDescription ?? "The camera picture could not be read.")
        }
        return samples
    }
}
