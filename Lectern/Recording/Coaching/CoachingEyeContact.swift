//
//  CoachingEyeContact.swift
//  Lectern
//
//  How much of a run the speaker looked at the lens, for the coaching card.
//  Locked Gaze's own estimate of where the eyes point is read from the
//  camera picture five times a second (see GazeShareReader), kept as samples
//  in <take>_gaze.json, and counted here. A frame counts as looking when the
//  eye pitch and yaw are both within a number of degrees of the lens.
//
//  The samples are kept, not a share, so that the card can count them again
//  when the threshold or the judged stretches change. The report keeps only a
//  count of frames by how far off the lens they looked, which is enough to
//  count again for any threshold, and is small enough to keep for each
//  practice run.
//
//  When Locked Gaze cannot run, Vision's head pose stands in (see GazeMethod):
//  the same samples and the same count, but of where the head points. The
//  method is kept with the samples and with the counts, and never mixed.
//
//  Nothing here needs the models, a camera or a movie.
//

import Foundation

/// One look at the camera picture. Angles are degrees from the line to the lens.
nonisolated struct GazeSample: Hashable, Sendable {
    var time: Double
    var pitch: Double
    var yaw: Double
    /// A face was found and tracked in the frame.
    var faceFound: Bool
    /// The eyes were shut. The angles mean nothing then.
    var blink: Bool
    /// A face was found, but the head was turned well away or the eyes could not be read, so the
    /// eyes were not measured. Counted as not looking.
    var outOfRange = false
    /// The measure failed on this frame. Left out of every count.
    var failed = false
}

/// The count of a run's frames by where the eyes pointed. What the report keeps.
nonisolated struct CoachingEyeContact: Codable, Equatable, Sendable {
    /// The last bin holds this many degrees and over.
    static let widestBin = 90

    /// Every frame looked at, whatever came of it.
    var frames = 0
    /// Eyes shut: skipped, and left out of every share.
    var blinkFrames = 0
    /// The measure failed: left out of every share.
    var failedFrames = 0
    var noFaceFrames = 0
    /// A face, with the head turned well away or the eyes unreadable: counted as not looking.
    var outOfRangeFrames = 0
    /// Frames with the eyes measured, by the larger of the eye pitch and yaw in degrees, rounded up:
    /// bin 0 is dead on the lens and bin 10 is up to 10 degrees off.
    var bins = [Int](repeating: 0, count: widestBin + 1)
    var framesPerSecond = GazeShareAnalyser.framesPerSecond
    /// Where the eyes pointed or where the head did. Reports from before the head fallback are Locked Gaze's.
    var method = GazeMethod.lockedGaze

    init() {}

    private enum Keys: String, CodingKey {
        case frames, blinkFrames, failedFrames, noFaceFrames, outOfRangeFrames, bins, framesPerSecond, method
    }

    /// A key that is missing reads as its default, as the rest of the report does.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        frames = (try? container.decodeIfPresent(Int.self, forKey: .frames)) ?? 0
        blinkFrames = (try? container.decodeIfPresent(Int.self, forKey: .blinkFrames)) ?? 0
        failedFrames = (try? container.decodeIfPresent(Int.self, forKey: .failedFrames)) ?? 0
        noFaceFrames = (try? container.decodeIfPresent(Int.self, forKey: .noFaceFrames)) ?? 0
        outOfRangeFrames = (try? container.decodeIfPresent(Int.self, forKey: .outOfRangeFrames)) ?? 0
        framesPerSecond = (try? container.decodeIfPresent(Double.self, forKey: .framesPerSecond)) ?? GazeShareAnalyser.framesPerSecond
        method = (try? container.decodeIfPresent(GazeMethod.self, forKey: .method)) ?? .lockedGaze
        let stored = (try? container.decodeIfPresent([Int].self, forKey: .bins)) ?? []
        for (index, value) in stored.prefix(bins.count).enumerated() {
            bins[index] = max(0, value)
        }
    }

    /// Frames with the eyes measured.
    var measuredFrames: Int { bins.reduce(0, +) }
    /// Frames with a face, measured or not.
    var faceFrames: Int { measuredFrames + outOfRangeFrames }
    /// Frames that count: not a blink and not a failure.
    var judgedFrames: Int { frames - blinkFrames - failedFrames }
    var faceSeconds: Double { framesPerSecond > 0 ? Double(faceFrames) / framesPerSecond : 0 }

    /// Frames looking at the lens: pitch and yaw both within `degrees`, counted in whole degrees.
    func lookingFrames(within degrees: Double) -> Int {
        guard degrees.isFinite, degrees >= 0 else { return 0 }
        let last = min(Self.widestBin, Int((degrees + 1e-6).rounded(.down)))
        return bins[0...last].reduce(0, +)
    }

    /// The share of the frames with a face that looked at the lens. Nil if none had a face.
    func lookingShare(within degrees: Double) -> Double? {
        guard faceFrames > 0 else { return nil }
        return Double(lookingFrames(within: degrees)) / Double(faceFrames)
    }

    /// The share of the frames that count in which no face was found.
    var noFaceShare: Double? {
        judgedFrames > 0 ? Double(noFaceFrames) / Double(judgedFrames) : nil
    }

    /// The share of the frames that count in which the face was there but not measured.
    var outOfRangeShare: Double? {
        judgedFrames > 0 ? Double(outOfRangeFrames) / Double(judgedFrames) : nil
    }
}

nonisolated enum GazeShareAnalyser {
    /// Frames a second that the movie is read at.
    static let framesPerSecond = 5.0

    /// Counts the samples, leaving out any that fall outside the judged stretches.
    /// - Parameters:
    ///   - kept: The stretches to judge, or nil for all of it.
    ///   - method: How the samples were measured, kept with the count.
    static func summarise(
        _ samples: [GazeSample],
        kept: CoachingKept? = nil,
        method: GazeMethod = .lockedGaze
    ) -> CoachingEyeContact {
        var result = CoachingEyeContact()
        result.method = method
        for sample in samples {
            if let kept, kept.index(containing: sample.time) == nil { continue }
            result.frames += 1
            if sample.failed {
                result.failedFrames += 1
            } else if sample.blink {
                result.blinkFrames += 1
            } else if !sample.faceFound {
                result.noFaceFrames += 1
            } else if sample.outOfRange || !sample.pitch.isFinite || !sample.yaw.isFinite {
                result.outOfRangeFrames += 1
            } else {
                let off = max(abs(sample.pitch), abs(sample.yaw))
                let bin = min(CoachingEyeContact.widestBin, max(0, Int((off - 1e-6).rounded(.up))))
                result.bins[bin] += 1
            }
        }
        return result
    }
}

/// The samples of a take, kept in <take>_gaze.json beside the recording. It is made the first
/// time the Coaching section is opened (or a practice run is judged), and reused after that. A
/// take that never has the section opened has no such file, and no export reads it.
///
/// `method` says what made it. A Locked Gaze file is version 1 and has the same layout as at 0.41,
/// so 0.41 can still read it. A Vision file is version 2, so 0.41 sets it aside and measures again
/// rather than counting head angles as eye angles. A Vision file is redone with Locked Gaze when
/// Locked Gaze can run; a Locked Gaze file is never replaced by a Vision one.
nonisolated struct GazeSamples: Codable, Equatable, Sendable {
    static let lockedGazeVersion = 1
    static let visionHeadVersion = 2
    static let fileSuffix = "_gaze.json"

    var version: Int
    var method: GazeMethod
    /// The size and date of the movie read.
    var sourceByteCount: Int
    var sourceModified: Date
    /// Which movie was read: the camera's for a take with a screen, otherwise the recording itself.
    var sourceName: String
    var samples: [GazeSample]

    init(
        method: GazeMethod = .lockedGaze,
        sourceByteCount: Int,
        sourceModified: Date,
        sourceName: String,
        samples: [GazeSample]
    ) {
        self.method = method
        version = Self.version(for: method)
        self.sourceByteCount = sourceByteCount
        self.sourceModified = sourceModified
        self.sourceName = sourceName
        self.samples = samples
    }

    private enum Keys: String, CodingKey {
        case version, method, sourceByteCount, sourceModified, sourceName, times, pitch, yaw, flags
    }

    static func version(for method: GazeMethod) -> Int {
        method == .lockedGaze ? lockedGazeVersion : visionHeadVersion
    }

    private enum Flag {
        static let faceFound = 1
        static let blink = 2
        static let outOfRange = 4
        static let failed = 8
    }

    /// The samples go into the file as four lists of whole numbers (milliseconds, tenths of a degree,
    /// and a few flags), which keeps a ten minute run to about 100 kB.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(version, forKey: .version)
        try container.encode(method, forKey: .method)
        try container.encode(sourceByteCount, forKey: .sourceByteCount)
        try container.encode(sourceModified, forKey: .sourceModified)
        try container.encode(sourceName, forKey: .sourceName)
        try container.encode(samples.map { Int(($0.time * 1000).rounded()) }, forKey: .times)
        try container.encode(samples.map { Self.tenths($0.pitch) }, forKey: .pitch)
        try container.encode(samples.map { Self.tenths($0.yaw) }, forKey: .yaw)
        try container.encode(samples.map { sample -> Int in
            (sample.faceFound ? Flag.faceFound : 0) | (sample.blink ? Flag.blink : 0)
                | (sample.outOfRange ? Flag.outOfRange : 0) | (sample.failed ? Flag.failed : 0)
        }, forKey: .flags)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        version = try container.decode(Int.self, forKey: .version)
        // A file from 0.41 has no method: Locked Gaze made it. A method that is there but not known
        // (from a later build) makes the file unusable rather than guessed.
        method = container.contains(.method) ? try container.decode(GazeMethod.self, forKey: .method) : .lockedGaze
        sourceByteCount = try container.decode(Int.self, forKey: .sourceByteCount)
        sourceModified = try container.decode(Date.self, forKey: .sourceModified)
        sourceName = try container.decode(String.self, forKey: .sourceName)
        let times = try container.decode([Int].self, forKey: .times)
        let pitch = try container.decode([Int].self, forKey: .pitch)
        let yaw = try container.decode([Int].self, forKey: .yaw)
        let flags = try container.decode([Int].self, forKey: .flags)
        guard pitch.count == times.count, yaw.count == times.count, flags.count == times.count else {
            throw DecodingError.dataCorruptedError(forKey: .times, in: container, debugDescription: "Lists differ in length")
        }
        samples = times.indices.map { index in
            GazeSample(
                time: Double(times[index]) / 1000,
                pitch: Double(pitch[index]) / 10,
                yaw: Double(yaw[index]) / 10,
                faceFound: flags[index] & Flag.faceFound != 0,
                blink: flags[index] & Flag.blink != 0,
                outOfRange: flags[index] & Flag.outOfRange != 0,
                failed: flags[index] & Flag.failed != 0
            )
        }
    }

    private static func tenths(_ degrees: Double) -> Int {
        degrees.isFinite ? Int((max(-3600, min(3600, degrees)) * 10).rounded()) : 0
    }

    // MARK: The file beside the take

    static func stamp(of movieURL: URL) -> (byteCount: Int, modified: Date)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: movieURL.path),
              let byteCount = attributes[.size] as? Int,
              let modified = attributes[.modificationDate] as? Date
        else { return nil }
        return (byteCount, modified)
    }

    /// Where the file for a take is, or will be: beside the recording, or in `raw_data` once the
    /// take has been exported. For a practice run it is in the run's own folder.
    static func url(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> URL {
        RecordingTakeSidecar.url(suffix: fileSuffix, forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
    }

    /// Whether a kept file is used or measured again: a Locked Gaze file always, a Vision file only
    /// while Locked Gaze cannot run.
    func isUsable(lockedGazeCanRun: Bool) -> Bool {
        method == .lockedGaze || !lockedGazeCanRun
    }

    /// The samples kept for `movieURL` as it now is. Nil if there are none, or the movie has changed,
    /// or the file is from another version, or it is a Vision file and Locked Gaze can now run.
    static func read(
        movieURL: URL,
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        lockedGazeCanRun: Bool
    ) -> GazeSamples? {
        let url = Self.url(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
        guard let stamp = stamp(of: movieURL),
              let kept = (try? Data(contentsOf: url)).flatMap({ try? JSONDecoder().decode(GazeSamples.self, from: $0) }),
              kept.version == version(for: kept.method),
              kept.isUsable(lockedGazeCanRun: lockedGazeCanRun),
              kept.sourceName == movieURL.lastPathComponent,
              kept.sourceByteCount == stamp.byteCount,
              kept.sourceModified == stamp.modified
        else { return nil }
        return kept
    }

    /// Not written once the recording has gone, so that a take that is being deleted is not left
    /// with a stray file.
    func write(forRecordingAt recordingURL: URL, sessionDirectory: URL) {
        guard Self.stamp(of: recordingURL) != nil else { return }
        let url = Self.url(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
        do {
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
        } catch {
            print("⚠️  Failed to save where the take looked: \(error.localizedDescription)")
        }
    }
}
