import Foundation

/// A still screen take: one frame every 2 s, with a picture fading in across a gap.
/// Frames are drawn at the rate, only inside the fade.
func testFrameClockFillsAStillScreen() throws {
    let runs = [OverlayRun(output: 5...9, elapsedBefore: 0)]
    let windows = RecordingFrameClock.fadeWindows(of: runs, fadeIn: 1, fadeOut: 1)
    try expect(windows == [5...6, 8...9], "The two fades: \(windows)")

    let times = RecordingFrameClock.fillTimes(after: 4, before: 10, rate: 10, active: windows)
    try expect(!times.isEmpty, "A long gap over a fade is filled")
    for time in times {
        try expect(windows.contains { $0.contains(time) }, "Frames are drawn only inside a fade: \(time)")
    }
    try expect(abs(times[0] - 5.0) < 0.11, "The first frame is where the fade begins: \(times[0])")
    try expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 > 0 }, "Times increase")
    let first = times.filter { $0 <= 6 }
    try expect(first.count >= 9 && first.count <= 11, "About ten frames in a one second fade at 10 a second: \(first.count)")
}

/// A camera take has frames at the rate, so nothing is filled; nor is an export
/// with no picture fading, however long the gap.
func testFrameClockIsQuietWhenNothingChanges() throws {
    let windows = [5.0...6.0]
    try expect(
        RecordingFrameClock.fillTimes(after: 5.0, before: 5.0 + 1 / 30, rate: 30, active: windows).isEmpty,
        "A frame on time leaves nothing to fill"
    )
    try expect(
        RecordingFrameClock.fillTimes(after: 5.0, before: 5.0 + 1.4 / 30, rate: 30, active: windows).isEmpty,
        "A slightly late frame leaves nothing to fill"
    )
    try expect(
        RecordingFrameClock.fillTimes(after: 0, before: 20, rate: 30, active: []).isEmpty,
        "With nothing fading a still screen is left alone"
    )
    try expect(
        RecordingFrameClock.fillTimes(after: 0, before: 4, rate: 30, active: windows).isEmpty,
        "A gap outside every fade is left alone"
    )
    try expect(RecordingFrameClock.fillTimes(after: 0, before: 4, rate: 0, active: windows).isEmpty, "A rate of 0 fills nothing")
    try expect(RecordingFrameClock.fadeWindows(of: [], fadeIn: 1, fadeOut: 1).isEmpty, "No runs, no windows")
    try expect(
        RecordingFrameClock.fadeWindows(of: [OverlayRun(output: 0...4, elapsedBefore: 0)], fadeIn: 0, fadeOut: 0).isEmpty,
        "No fades, no windows"
    )
}
