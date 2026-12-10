//
//  RecordingExportProgress.swift
//  Lectern
//
//  How far an export has got. Each measurable pass reports its own fraction;
//  here they are weighted into one value from 0 to 1, throttled, and turned
//  into a percentage and an estimate of the time left. Times are passed in, in
//  seconds from any fixed point, so none of this reads a clock of its own.
//

import Foundation

/// A part of an export that can say how far it has got.
nonisolated enum RecordingExportPass: Equatable, Sendable {
    /// Finding where the speaker is, to crop around them.
    case faceFinding
    /// The picture, eye contact included.
    case render
    /// The sound, and joining it to the picture.
    case audio
    /// Choosing a frame for the thumbnail and saving it.
    case thumbnail
    /// Listening to the video to time the captions.
    case captionTiming
    /// Drawing the captions on.
    case captionBurnIn
}

/// How far one pass has got, from 0 to 1.
typealias RecordingExportPassProgress = @Sendable (Double) -> Void

/// The passes of one export, each weighted by roughly how long it takes for
/// the same length of take.
nonisolated struct RecordingExportPlan: Sendable {
    struct Step: Equatable, Sendable {
        let pass: RecordingExportPass
        let weight: Double
    }

    let steps: [Step]

    static func edited(
        eyeContact: Bool,
        captions: Bool,
        reframe: Bool = false,
        thumbnail: Bool = false
    ) -> RecordingExportPlan {
        RecordingExportPlan(steps: (reframe ? [Step(pass: .faceFinding, weight: 1)] : []) + [
            Step(pass: .render, weight: eyeContact ? 40 : 10),
            Step(pass: .audio, weight: 2)
        ] + (thumbnail ? [Step(pass: .thumbnail, weight: 2)] : []) + (captions ? captionSteps : []))
    }

    static func composited(captions: Bool) -> RecordingExportPlan {
        edited(eyeContact: false, captions: captions)
    }

    static let transparentCamera = RecordingExportPlan(steps: [Step(pass: .render, weight: 1)])

    private static let captionSteps = [
        Step(pass: .captionTiming, weight: 10),
        Step(pass: .captionBurnIn, weight: 10)
    ]

    /// The whole export's fraction when `pass` is `fraction` of the way
    /// through. Nil for a pass this export does not have.
    func overall(_ pass: RecordingExportPass, fraction: Double) -> Double? {
        guard let index = steps.firstIndex(where: { $0.pass == pass }) else { return nil }
        let total = steps.reduce(0) { $0 + $1.weight }
        let before = steps[..<index].reduce(0) { $0 + $1.weight }
        let within = fraction.isFinite ? min(1, max(0, fraction)) : 0
        return (before + steps[index].weight * within) / total
    }
}

/// Takes the passes' reports on the export's own threads and sends on at most
/// five a second, never going backwards.
nonisolated final class RecordingExportProgressReporter: @unchecked Sendable {
    static let minimumInterval = 0.2

    private let plan: RecordingExportPlan
    private let now: @Sendable () -> TimeInterval
    private let send: @Sendable (RecordingExportPass, Double) -> Void
    private let lock = NSLock()
    private var highest = 0.0
    private var lastSent: (pass: RecordingExportPass, time: TimeInterval)?

    init(
        plan: RecordingExportPlan,
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        send: @escaping @Sendable (RecordingExportPass, Double) -> Void
    ) {
        self.plan = plan
        self.now = now
        self.send = send
    }

    func report(_ pass: RecordingExportPass, fraction: Double) {
        guard let overall = plan.overall(pass, fraction: fraction) else { return }

        lock.lock()
        defer { lock.unlock() }
        // Nothing is sent until something has been done, so the bar sweeps
        // while the first pass is still starting up.
        guard overall > highest else { return }
        highest = overall

        let time = now()
        if let lastSent, lastSent.pass == pass, time - lastSent.time < Self.minimumInterval { return }
        lastSent = (pass, time)
        // Sent while locked, so that two threads cannot swap their reports.
        send(pass, overall)
    }

    func handler(for pass: RecordingExportPass) -> RecordingExportPassProgress {
        { fraction in self.report(pass, fraction: fraction) }
    }

    /// The part of a pass's progress that one of its steps covers.
    static func slice(
        _ progress: RecordingExportPassProgress?,
        from start: Double,
        to end: Double
    ) -> RecordingExportPassProgress? {
        progress.map { progress in
            { @Sendable fraction in progress(start + (end - start) * fraction) }
        }
    }
}

/// Seconds left, from the average speed since the current pass began. A
/// shorter view swings wildly: eye contact is several times slower on the
/// frames it corrects than on the ones it leaves alone.
nonisolated struct RecordingExportTimeLeftEstimator: Sendable {
    /// No estimate until this much of the current pass has been watched.
    static let minimumSpan = 3.0
    /// A silence this long means the estimate can no longer be trusted.
    static let stallLimit = 5.0
    private static let smoothingTime = 4.0

    private struct Sample: Sendable {
        let time: TimeInterval
        let fraction: Double
    }

    private var pass: RecordingExportPass?
    private var first: Sample?
    private var last: Sample?
    private var finishTime: TimeInterval?
    private var isSteady = false

    mutating func add(_ fraction: Double, pass: RecordingExportPass, at time: TimeInterval) {
        let sample = Sample(time: time, fraction: fraction)
        // One pass says little about how fast the next one will run.
        guard pass == self.pass, let first, let last else {
            self.pass = pass
            first = sample
            last = sample
            finishTime = nil
            return
        }
        self.last = sample

        guard time - first.time >= Self.minimumSpan, fraction > first.fraction else { return }
        let measured = time + (1 - fraction) * (time - first.time) / (fraction - first.fraction)
        let smoothed: TimeInterval
        if let finishTime {
            let weight = 1 - exp(-(time - last.time) / Self.smoothingTime)
            smoothed = finishTime + weight * (measured - finishTime)
        } else {
            smoothed = measured
        }
        finishTime = smoothed
        // Hidden while the latest figure and the smoothed one disagree badly.
        isSteady = abs(measured - smoothed) <= max(5, (smoothed - time) / 2)
    }

    /// Nil when there is no estimate worth showing.
    func secondsLeft(at time: TimeInterval) -> TimeInterval? {
        // The sound pass reports in jumps, too coarse to time anything from.
        guard pass != .audio,
              isSteady,
              let finishTime,
              let last,
              time - last.time <= Self.stallLimit,
              // Well past the predicted end, so the prediction was wrong.
              finishTime - time > -Self.stallLimit
        else { return nil }
        return max(0, finishTime - time)
    }
}

/// What the progress bar shows for the export in hand.
nonisolated struct RecordingExportProgressState: Sendable {
    /// Nil until a pass has reported, which is when the bar sweeps instead.
    private(set) var fraction: Double?
    private var estimator = RecordingExportTimeLeftEstimator()

    mutating func add(_ fraction: Double, pass: RecordingExportPass, at time: TimeInterval) {
        let fraction = max(self.fraction ?? 0, min(1, fraction))
        self.fraction = fraction
        estimator.add(fraction, pass: pass, at: time)
    }

    /// "42%", with the time left once there is a fair estimate of it.
    func detail(at time: TimeInterval) -> String? {
        guard let fraction else { return nil }
        // 100% would claim the export has finished while the bar is still up.
        let percentage = "\(min(99, Int(fraction * 100)))%"
        guard let secondsLeft = estimator.secondsLeft(at: time) else { return percentage }
        return "\(percentage) · \(Self.timeLeftText(secondsLeft))"
    }

    static func timeLeftText(_ seconds: TimeInterval) -> String {
        if seconds < 7.5 {
            return "A few seconds left"
        }
        if seconds < 57.5 {
            return "About \(Int((seconds / 5).rounded()) * 5) seconds left"
        }
        let minutes = max(1, Int((seconds / 60).rounded()))
        return minutes == 1 ? "About 1 minute left" : "About \(minutes) minutes left"
    }
}
