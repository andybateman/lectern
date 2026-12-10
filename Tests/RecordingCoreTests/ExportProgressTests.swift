import Foundation

private func close(_ value: Double?, _ expected: Double, within tolerance: Double = 0.0001) -> Bool {
    guard let value else { return false }
    return abs(value - expected) <= tolerance
}

func testExportPlanWeighting() throws {
    // Weights 40, 2, 10, 10.
    let plan = RecordingExportPlan.edited(eyeContact: true, captions: true)
    try expect(close(plan.overall(.render, fraction: 0), 0), "An export starts at nothing")
    try expect(close(plan.overall(.render, fraction: 0.5), 20.0 / 62), "Half the render is half its weight")
    try expect(close(plan.overall(.audio, fraction: 0), 40.0 / 62), "A pass starts where the last one ended")
    try expect(close(plan.overall(.captionTiming, fraction: 1), 52.0 / 62), "Caption timing ends before the burn in")
    try expect(close(plan.overall(.captionBurnIn, fraction: 1), 1), "The last pass ends at one")

    let plain = RecordingExportPlan.edited(eyeContact: false, captions: false)
    try expect(close(plain.overall(.render, fraction: 1), 10.0 / 12), "Without eye contact the render weighs less")
    try expect(close(plain.overall(.audio, fraction: 1), 1), "Without captions the sound is last")
    try expect(plain.overall(.captionBurnIn, fraction: 0.5) == nil, "A pass the export lacks counts for nothing")
    try expect(close(plain.overall(.render, fraction: 7), 10.0 / 12), "A fraction over one is clamped")
    try expect(close(plain.overall(.audio, fraction: -1), 10.0 / 12), "A fraction under nothing is clamped")
    try expect(close(plain.overall(.audio, fraction: .nan), 10.0 / 12), "A fraction that is no number counts as nothing")
    try expect(
        close(RecordingExportPlan.transparentCamera.overall(.render, fraction: 0.25), 0.25),
        "An export with one pass reports it as it is"
    )
}

private final class ProgressLog: @unchecked Sendable {
    var time = 0.0
    var sent: [(RecordingExportPass, Double)] = []
}

func testExportProgressReporterThrottles() throws {
    let log = ProgressLog()
    let reporter = RecordingExportProgressReporter(
        plan: .edited(eyeContact: false, captions: false),
        now: { log.time },
        send: { log.sent.append(($0, $1)) }
    )

    reporter.report(.render, fraction: 0)
    try expect(log.sent.isEmpty, "Nothing is sent before any work is done")

    // 100 frames a second for 2 seconds.
    for frame in 1...200 {
        log.time = Double(frame) / 100
        reporter.report(.render, fraction: Double(frame) / 400)
    }
    try expect((9...11).contains(log.sent.count), "About five a second, got \(log.sent.count) in 2 s")

    let beforePassChange = log.sent.count
    reporter.report(.audio, fraction: 0.1)
    try expect(log.sent.count == beforePassChange + 1, "A new pass is sent at once")

    log.time += 1
    reporter.report(.render, fraction: 0.9)
    reporter.report(.audio, fraction: 0.05)
    reporter.report(.captionTiming, fraction: 0.5)
    try expect(log.sent.count == beforePassChange + 1, "Late, backward and unplanned reports are dropped")

    let values = log.sent.map(\.1)
    try expect(values == values.sorted(), "What is sent never goes backwards")

    let sliced = RecordingExportProgressReporter.slice(reporter.handler(for: .audio), from: 0.5, to: 1)
    sliced?(0.5)
    try expect(close(log.sent.last?.1, (10 + 2 * 0.75) / 12), "A slice maps a step on to its part of the pass")
    try expect(RecordingExportProgressReporter.slice(nil, from: 0, to: 1) == nil, "No progress to slice")
}

/// Feeds an estimator five reports a second at a steady `rate`.
private func feed(
    _ estimator: inout RecordingExportTimeLeftEstimator,
    from start: Double,
    seconds: Double,
    fraction: Double,
    rate: Double,
    pass: RecordingExportPass = .render
) {
    for step in 0...Int((seconds * 5).rounded()) {
        let elapsed = Double(step) / 5
        estimator.add(fraction + rate * elapsed, pass: pass, at: start + elapsed)
    }
}

func testExportTimeLeft() throws {
    var estimator = RecordingExportTimeLeftEstimator()
    try expect(estimator.secondsLeft(at: 0) == nil, "No estimate with no data")

    feed(&estimator, from: 100, seconds: 2.8, fraction: 0, rate: 0.01)
    try expect(estimator.secondsLeft(at: 102.8) == nil, "No estimate before 3 s of data")

    feed(&estimator, from: 103, seconds: 7, fraction: 0.03, rate: 0.01)
    // At 110 s the fraction is 0.1, with 90 s of work left at 1% a second.
    try expect(close(estimator.secondsLeft(at: 110), 90, within: 0.5), "A steady rate gives the true time left")
    try expect(close(estimator.secondsLeft(at: 112), 88, within: 0.5), "The estimate counts down between reports")
    try expect(estimator.secondsLeft(at: 116) == nil, "A stall hides the estimate")

    // Back after the stall: the time it took counts towards the average.
    estimator.add(0.11, pass: .render, at: 130)
    let afterStall = estimator.secondsLeft(at: 130)
    try expect(afterStall == nil || (afterStall ?? 0) > 90, "A stall never makes the estimate shorter")

    estimator.add(0.16, pass: .captionTiming, at: 134.4)
    try expect(estimator.secondsLeft(at: 134.4) == nil, "A new pass is measured afresh")
    feed(&estimator, from: 134.6, seconds: 4, fraction: 0.162, rate: 0.01, pass: .captionTiming)
    try expect(estimator.secondsLeft(at: 138.6) != nil, "The new pass gets its own estimate")

    var sound = RecordingExportTimeLeftEstimator()
    feed(&sound, from: 0, seconds: 10, fraction: 0.6, rate: 0.001, pass: .audio)
    try expect(sound.secondsLeft(at: 10) == nil, "No estimate from the sound pass")

    // Fast for 20 s, then a quarter of the speed for 5 s, as eye contact does
    // when it starts correcting. At 25 s the fraction is 0.425.
    var slowing = RecordingExportTimeLeftEstimator()
    feed(&slowing, from: 0, seconds: 20, fraction: 0, rate: 0.02)
    feed(&slowing, from: 20.2, seconds: 4.8, fraction: 0.401, rate: 0.005)
    let left = slowing.secondsLeft(at: 25) ?? -1
    try expect(left > 28 && left < 36, "A slow patch moves the estimate gently, got \(left)")

    var stuck = RecordingExportTimeLeftEstimator()
    feed(&stuck, from: 0, seconds: 10, fraction: 0.5, rate: 0)
    try expect(stuck.secondsLeft(at: 10) == nil, "No estimate when nothing is moving")
}

func testExportProgressDetail() throws {
    var state = RecordingExportProgressState()
    try expect(state.fraction == nil && state.detail(at: 0) == nil, "Nothing to show before the first report")

    state.add(0.425, pass: .render, at: 0)
    try expect(state.detail(at: 0) == "42%", "A percentage alone until there is an estimate")

    state.add(0.3, pass: .render, at: 0.2)
    try expect(state.fraction == 0.425, "The bar never goes backwards")

    state.add(1, pass: .render, at: 0.4)
    try expect(state.detail(at: 0.4) == "99%", "Never 100% while the export is running")

    var timed = RecordingExportProgressState()
    for step in 0...25 {
        timed.add(Double(step) / 5 * 0.02, pass: .render, at: Double(step) / 5)
    }
    try expect(
        timed.detail(at: 5) == "10% · About 45 seconds left",
        "Percentage and time left, got \(timed.detail(at: 5) ?? "nil")"
    )

    let texts: [(Double, String)] = [
        (0, "A few seconds left"),
        (7.4, "A few seconds left"),
        (7.5, "About 10 seconds left"),
        (57, "About 55 seconds left"),
        (58, "About 1 minute left"),
        (89, "About 1 minute left"),
        (91, "About 2 minutes left"),
        (600, "About 10 minutes left")
    ]
    for (seconds, text) in texts {
        let shown = RecordingExportProgressState.timeLeftText(seconds)
        try expect(shown == text, "\(seconds) s should read \(text), got \(shown)")
    }
}
