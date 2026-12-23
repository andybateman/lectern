//
//  SequenceClips.swift
//  Lectern
//
//  Finds and checks the recording of each clip played in sequence, once, before
//  an export begins. Unlike a cutaway, whose picture can fall back to the main
//  one, a clip that is missing would quietly take an intro or an outro out of
//  the video, so any problem stops the export, and says which clip and why.
//

import AVFoundation
import Foundation

/// A clip whose recording has been found and looked at, ready to be read.
nonisolated struct ResolvedSequenceClip {
    var clip: RecordingSequenceClip
    var url: URL
    var asset: AVURLAsset
    var track: AVAssetTrack
    /// The clip's own framing record, read where it is kept: where its real
    /// picture is if it has black bars, and any crop chosen by hand.
    var framing: RecordingTakeFraming?
}

nonisolated enum SequenceClips {
    struct Check {
        /// In the order of the edit's clips. Complete when `problems` is empty.
        var found: [ResolvedSequenceClip] = []
        /// One line for each clip that cannot be played, in words for the person.
        var problems: [String] = []
    }

    /// Why an export was not made, from the problems found.
    static func refusal(for problems: [String]) -> String {
        "The video was not exported, because a clip in it cannot be played. " + problems.joined(separator: " ")
    }

    /// Finds the recording of each clip in the project and checks it is the
    /// file that was added, that it can be read and that it is not turned.
    static func check(
        _ clips: [RecordingSequenceClip],
        inProject projectURL: URL,
        fileManager: FileManager = .default,
        probe: (URL) async -> RecordingClipSource.Probe? = { await RecordingClipSource.probe($0) }
    ) async -> Check {
        var result = Check()
        var told = Set<String>()
        func problem(_ text: String, for source: RecordingClipSource) {
            if told.insert(source.folder + "/" + source.file).inserted { result.problems.append(text) }
        }
        let fix = "Put the take back, or take the clip out of the edit, and export again."
        for clip in clips {
            let source = clip.source
            switch await source.resolve(inProject: projectURL, fileManager: fileManager, durationOf: { await probe($0)?.duration }) {
            case .missing:
                problem("The clip \"\(source.label)\" is missing. \(fix)", for: source)
            case .changed:
                problem("The clip \"\(source.label)\" is not the file that was added, so it may play something else. \(fix)", for: source)
            case .found(let url):
                guard let details = await probe(url) else {
                    problem("The clip \"\(source.label)\" could not be read. \(fix)", for: source)
                    continue
                }
                guard details.isUpright else {
                    problem("The clip \"\(source.label)\" is turned in its file. Import it again to turn it, then add it again.", for: source)
                    continue
                }
                let asset = AVURLAsset(url: url)
                guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
                    problem("The clip \"\(source.label)\" could not be read. \(fix)", for: source)
                    continue
                }
                let session = RecordingTimedImageFiles.sessionDirectory(forRecordingAt: url)
                result.found.append(ResolvedSequenceClip(
                    clip: clip,
                    url: url,
                    asset: asset,
                    track: track,
                    framing: RecordingTakeFraming.read(forRecordingAt: url, sessionDirectory: session)
                ))
            }
        }
        return result
    }

    /// The project's folder, from where the take is.
    static func projectURL(forRecordingAt recordingURL: URL) -> URL {
        RecordingTimedImageFiles.sessionDirectory(forRecordingAt: recordingURL).deletingLastPathComponent()
    }

    /// What is wrong with the clips of a decision, for a place that has to
    /// say so before an export starts. Empty when there are no clips, or all
    /// can be played.
    static func problems(in decision: RecordingEditDecision, forRecordingAt recordingURL: URL) async -> [String] {
        guard !decision.clips.isEmpty else { return [] }
        return await check(decision.clips, inProject: projectURL(forRecordingAt: recordingURL)).problems
    }
}
