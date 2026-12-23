//
//  RecordingEditSession+Coaching.swift
//  Lectern
//
//  What the coaching card reads from Review. Nothing here changes the edit,
//  the take or any file.
//

import Foundation

/// Where the card reads eye contact from, and whether this Mac can.
struct CoachingGazeLocation {
    var recording: URL
    var movie: URL?
    var session: URL
    var availability: GazeAvailability
}

extension RecordingEditSession {
    /// Where the take and its folder are, for the file of its pitch and loudness.
    func coachingTrackLocation() -> (recording: URL, session: URL) {
        (capturedOutput.outputURL, capturedOutput.sessionDirectory)
    }

    /// Where eye contact is read from: the movie of the speaker, which is the recording itself for a
    /// take made without the screen and the camera's own file otherwise (nil if there is none), and
    /// whether this Mac can read it.
    func coachingGazeLocation() -> CoachingGazeLocation {
        let output = capturedOutput
        return CoachingGazeLocation(
            recording: output.outputURL,
            movie: output.isCameraOnlyRecording ? output.outputURL : output.cameraURL,
            session: output.sessionDirectory,
            availability: RecordingExportOptionsView.eyeContactAvailability(for: output)
        )
    }

    /// What the card needs of the take, or nil until the English words are
    /// known (Review's own listening has not finished, or the model is not
    /// installed). Gathered from values the editor already holds.
    func coachingSource() -> CoachingSource? {
        guard let analysis = heardAnalysis, analysis.hasEnglishWords else { return nil }
        return CoachingSource(
            analysis: analysis,
            script: savedScriptWords,
            marks: fluffMarks,
            removals: edit.removals,
            cuts: edit.cuts.map { $0.startTime...max($0.startTime, $0.endTime) },
            duration: duration,
            placeholders: savedScriptPlaceholders,
            fills: coachingFills
        )
    }
}
