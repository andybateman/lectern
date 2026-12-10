//
//  RecordingTakeMarks.swift
//  Lectern
//
//  The places marked during a take, kept in <take>_marks.json beside the raw
//  recording. Times are in seconds from the start of the movie.
//

import Foundation

nonisolated struct RecordingTakeMark: Codable, Equatable, Sendable, Identifiable {
    nonisolated enum Kind: String, Codable, Sendable {
        /// A line said wrongly, to be said again.
        case fluff
    }

    nonisolated enum TimeSource: String, Codable, Sendable {
        /// The movie's own clock.
        case media
        /// Counted from when the take was started, which is less exact.
        case wallClock
    }

    var id = UUID()
    var time: Double
    var timeSource: TimeSource
    var kind = Kind.fluff
    /// The first words of the sentence the prompter went back to.
    var sentence: String?
}

nonisolated struct RecordingTakeMarks: Codable, Equatable, Sendable {
    static let currentVersion = 1
    static let sidecarSuffix = "_marks.json"

    var version = currentVersion
    var marks: [RecordingTakeMark] = []

    /// The movie's time if it can be believed, else the time since the take was
    /// started. The movie starts a little after that, so it is never ahead.
    static func timing(media: Double?, elapsed: Double) -> (time: Double, source: RecordingTakeMark.TimeSource) {
        if let media, media >= 0, media <= elapsed + 1, elapsed - media <= 10 {
            return (media, .media)
        }
        return (max(0, elapsed), .wallClock)
    }

    /// The marks of a take, earliest first, wherever its raw files are now.
    static func read(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> [RecordingTakeMark] {
        let url = RecordingTakeSidecar.url(
            suffix: sidecarSuffix,
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory
        )
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let saved = decode(data) else {
            print("⚠️  Marks left as they are, this build cannot read them: \(url.lastPathComponent)")
            return []
        }
        return saved.marks.sorted { $0.time < $1.time }
    }

    static func decode(_ data: Data) -> RecordingTakeMarks? {
        guard let marks = try? JSONDecoder().decode(RecordingTakeMarks.self, from: data),
              marks.version == currentVersion
        else { return nil }
        return marks
    }

    func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
