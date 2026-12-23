//
//  CoachingEyeMethod.swift
//  Lectern
//
//  Which way the eye contact row was measured, and the rules for choosing it.
//
//  Locked Gaze says where the eyes point. When it cannot run (no M2 or newer,
//  no installed Locked Gaze, or a version this build does not support) the
//  row falls back to Vision's head pose, which says only where the head
//  points. The two are never counted as one: the card names the method, the
//  sidecar records it and the practice comparison sets a run beside only the
//  runs measured the same way.
//
//  Nothing here needs a model, Vision, a camera or a movie.
//

import Foundation

/// How a run's eye contact was measured.
nonisolated enum GazeMethod: String, Codable, Equatable, Sendable {
    /// Locked Gaze's estimate of where the eyes point.
    case lockedGaze
    /// Vision's estimate of where the head points. Weaker: it cannot see the eyes.
    case visionHead

    /// Locked Gaze when this Mac can run it, Vision otherwise.
    static func chosen(for availability: GazeAvailability) -> GazeMethod {
        availability.isAvailable ? .lockedGaze : .visionHead
    }
}

/// What Vision said about one frame, before it becomes a `GazeSample`. Angles are in radians,
/// as Vision gives them: yaw to the side, pitch up and down, both nil when Vision did not say.
nonisolated struct HeadPoseObservation: Equatable, Sendable {
    var time: Double
    var faceFound: Bool
    var yaw: Double?
    var pitch: Double?

    /// Counted the way the card counts eye angles: degrees from the line to the lens. A face
    /// with an angle Vision did not give is found but not read, which counts as not facing.
    var sample: GazeSample {
        guard faceFound else {
            return GazeSample(time: time, pitch: 0, yaw: 0, faceFound: false, blink: false)
        }
        let degrees = 180 / Double.pi
        guard let yaw, let pitch, yaw.isFinite, pitch.isFinite else {
            return GazeSample(time: time, pitch: 0, yaw: 0, faceFound: true, blink: false, outOfRange: true)
        }
        return GazeSample(time: time, pitch: pitch * degrees, yaw: yaw * degrees, faceFound: true, blink: false)
    }
}

/// What reading a take's eye contact comes to.
nonisolated enum GazeOutcome: Equatable, Sendable {
    case measured(method: GazeMethod, samples: [GazeSample])
    /// Eye contact is not on the card, and this is why.
    case unavailable(String)

    static let noFaceReason = "No face was found in the camera picture."

    /// What a set of samples comes to. A Vision run that found no face in any frame leaves the row
    /// out with its reason: there is no head to count. A Locked Gaze run with none keeps the row, as
    /// it did before, and the card says that no face was found.
    static func outcome(method: GazeMethod, samples: [GazeSample]) -> GazeOutcome {
        if method == .visionHead, !samples.contains(where: \.faceFound) {
            return .unavailable(noFaceReason)
        }
        return .measured(method: method, samples: samples)
    }
}
