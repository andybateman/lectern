//
//  GazeShareReader.swift
//  Lectern
//
//  Reads a movie of the speaker five times a second and asks Locked Gaze's
//  pipeline where the eyes point in each frame, with nothing corrected. It
//  is the measuring half of the eye contact share: what is counted from the
//  samples is in CoachingEyeContact.swift, which needs no models.
//
//  It runs away from the main thread and stops when its task is cancelled.
//  It has a pipeline of its own, so it shares no state with an export. It
//  needs the installed Locked Gaze, as an export does, and never changes the
//  movie it reads.
//

import AVFoundation
import CoreVideo
import Foundation

nonisolated enum GazeShareReader {
    /// A run of failures this long means something is wrong with the models, not with a frame.
    static let maximumConsecutiveErrors = 30
    /// A pause in the frames longer than this is a jump, and tracking starts again.
    static let maximumGapSeconds = 0.5

    /// What the model angles say, in the form the card counts: degrees, and which kind of frame.
    static func sample(from measurement: LGGazeMeasurement, at time: Double) -> GazeSample {
        let degrees = 180 / Double.pi
        if measurement.status == "measured" {
            return GazeSample(
                time: time,
                pitch: measurement.eyePitch * degrees,
                yaw: measurement.eyeYaw * degrees,
                faceFound: true,
                blink: measurement.blink
            )
        }
        // Found, but not read: the head is turned well away or too far off, or the eyelids cannot be told.
        return GazeSample(
            time: time,
            pitch: 0,
            yaw: 0,
            faceFound: measurement.faceFound,
            blink: false,
            outOfRange: measurement.faceFound
        )
    }

    /// Reads `movieURL` and measures a frame about every fifth of a second.
    /// - Parameter progress: Called with a fraction from 0 to 1.
    static func read(
        movieURL: URL,
        modelsDirectory: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [GazeSample] {
        let models = try ModelStore(directory: modelsDirectory)
        let pipeline = LGFramePipeline(models: models)

        let asset = AVURLAsset(url: movieURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw GazeError.message("This take has no camera picture.")
        }
        let duration = try await CMTimeGetSeconds(asset.load(.duration))
        let reader = try AVAssetReader(asset: asset)
        // The frames as they were recorded, the size the export gives the pipeline.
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
            if time - lastSampled > maximumGapSeconds { pipeline.reset() }
            lastSampled = time

            let outcome: GazeSample? = autoreleasepool {
                do {
                    return sample(from: try pipeline.measureGaze(for: pixels), at: time)
                } catch {
                    return nil
                }
            }
            if let outcome {
                consecutiveErrors = 0
                samples.append(outcome)
            } else {
                consecutiveErrors += 1
                samples.append(GazeSample(time: time, pitch: 0, yaw: 0, faceFound: false, blink: false, failed: true))
                if consecutiveErrors >= maximumConsecutiveErrors {
                    throw GazeError.message("Eye contact stopped after repeated errors.")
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
