//
//  EyeContactReader.swift
//  Lectern
//
//  Where the speaker looked, for the coaching card, by whichever method this
//  Mac can run: Locked Gaze when it is available, Vision's head pose when it
//  is not. Review and a practice run both come here.
//
//  The kept file (<take>_gaze.json) is read first. A Locked Gaze file is always
//  used, whatever Locked Gaze is doing now; a Vision file is used only while
//  Locked Gaze still cannot run, and is replaced by a Locked Gaze measure once
//  it can. Nothing is read, measured or written until this is called, and it is
//  only called when the Coaching section is opened or a practice run is judged.
//

import Foundation

nonisolated enum EyeContactReader {
    /// Away from the main thread (the readers are). Throws when it was stopped or could not read the movie.
    static func read(
        movie: URL,
        recording: URL,
        sessionDirectory: URL,
        availability: GazeAvailability
    ) async throws -> GazeOutcome {
        if let kept = GazeSamples.read(
            movieURL: movie,
            forRecordingAt: recording,
            sessionDirectory: sessionDirectory,
            lockedGazeCanRun: availability.isAvailable
        ) {
            return GazeOutcome.outcome(method: kept.method, samples: kept.samples)
        }
        guard let stamp = GazeSamples.stamp(of: movie) else {
            throw GazeError.message("the camera picture could not be found.")
        }
        let method = GazeMethod.chosen(for: availability)
        let samples: [GazeSample]
        switch availability {
        case .available(let modelsDirectory):
            samples = try await GazeShareReader.read(movieURL: movie, modelsDirectory: modelsDirectory)
        case .unavailable:
            samples = try await HeadPoseReader.read(movieURL: movie)
        }
        GazeSamples(
            method: method,
            sourceByteCount: stamp.byteCount,
            sourceModified: stamp.modified,
            sourceName: movie.lastPathComponent,
            samples: samples
        )
        .write(forRecordingAt: recording, sessionDirectory: sessionDirectory)
        return GazeOutcome.outcome(method: method, samples: samples)
    }
}
