//
//  PrompterScrollTests.swift
//  Lectern
//
//  The maths under the prompter's scroll: the ease, the pace of steady scroll
//  and where the text sits for a place in the script.
//

import Foundation

private func samples(from start: Double, to end: Double, every step: Double = 0.001) -> [Double] {
    var times: [Double] = []
    var time = start
    while time <= end + 1e-12 {
        times.append(time)
        time += step
    }
    return times
}

/// From its start to its target, arriving at rest, never past it.
func testPrompterEaseArrivesAtRestWithoutOvershoot() throws {
    var ease = PrompterEase(position: -100)
    ease.retarget(to: -130, at: 10, duration: 0.2)
    try expect(abs(ease.position(at: 10) - -100) < 1e-9, "Starts where it was")
    try expect(abs(ease.velocity(at: 10)) < 1e-9, "From rest")
    try expect(!ease.isSettled(at: 10.1), "Under way")
    try expect(ease.isSettled(at: 10.21) && ease.position(at: 10.21) == -130, "Reaches the target at the end")
    try expect(ease.position(at: 99) == -130 && ease.velocity(at: 99) == 0, "And stays")

    var last = -100.0
    for time in samples(from: 10, to: 10.25) {
        let position = ease.position(at: time)
        try expect(position <= last + 1e-9, "Moves one way only: \(time)")
        try expect(position >= -130 - 1e-9, "Never past the target: \(time)")
        last = position
    }
    // The same going the other way.
    var up = PrompterEase(position: 5)
    up.retarget(to: 80, at: 0, duration: 0.25)
    last = 5
    for time in samples(from: 0, to: 0.3) {
        let position = up.position(at: time)
        try expect(position >= last - 1e-9 && position <= 80 + 1e-9, "Up and not past: \(time)")
        last = position
    }
}

/// Nothing moves before the ease starts, and a target that is where it is does nothing.
func testPrompterEaseHoldsBeforeItStartsAndWithNowhereToGo() throws {
    var ease = PrompterEase(position: 40)
    ease.retarget(to: 90, at: 5, duration: 0.2)
    try expect(ease.position(at: 4.9) == 40 && ease.velocity(at: 4.9) == 0, "A time before the start holds the start")

    var still = PrompterEase(position: 12)
    still.retarget(to: 12, at: 1, duration: 0.2)
    try expect(still.isSettled(at: 1) && still.position(at: 1.05) == 12, "Nowhere to go")

    var moving = PrompterEase(position: 0)
    moving.retarget(to: 100, at: 0, duration: 0.2)
    moving.retarget(to: moving.position(at: 0.1), at: 0.1, duration: 0.2)
    try expect(moving.isSettled(at: 0.1) && abs(moving.velocity(at: 0.1)) < 1e-9, "A target where it already is stops it")

    var jumped = PrompterEase(position: 0)
    jumped.retarget(to: 50, at: 0, duration: 0.2)
    jumped.jump(to: 7)
    try expect(jumped.isSettled(at: 0.05) && jumped.position(at: 0.05) == 7 && jumped.target == 7, "A jump is at once")
}

/// A new target in the middle of a move carries on from the position and speed it was at.
func testPrompterEaseTakesANewTargetWithoutAJolt() throws {
    // Further the same way.
    var ease = PrompterEase(position: 0)
    ease.retarget(to: -30, at: 0, duration: 0.2)
    let positionBefore = ease.position(at: 0.08)
    let velocityBefore = ease.velocity(at: 0.08)
    ease.retarget(to: -70, at: 0.08, duration: 0.2)
    try expect(abs(ease.position(at: 0.08) - positionBefore) < 1e-9, "The position does not jump")
    try expect(abs(ease.velocity(at: 0.08) - velocityBefore) < 1e-9, "Nor does the speed")
    try expect(ease.isSettled(at: 0.5) && ease.position(at: 0.5) == -70, "It reaches the new target")
    var last = positionBefore
    for time in samples(from: 0.08, to: 0.5) {
        let position = ease.position(at: time)
        try expect(position <= last + 1e-9 && position >= -70 - 1e-9, "On, and not past it: \(time)")
        last = position
    }
}

/// A target nearer than the speed allows is reached late, not overshot.
func testPrompterEaseDoesNotOvershootANearerTarget() throws {
    var ease = PrompterEase(position: 0)
    ease.retarget(to: 100, at: 0, duration: 0.2)
    let at = 0.1
    let here = ease.position(at: at)
    let speed = ease.velocity(at: at)
    try expect(speed > 400, "Moving fast: \(speed)")
    ease.retarget(to: here + 2, at: at, duration: 0.2)
    try expect(abs(ease.velocity(at: at) - speed) < 1e-9, "The speed is carried")
    for time in samples(from: at, to: at + 1) {
        try expect(ease.position(at: time) <= here + 2 + 1e-9, "Not past the target: \(time)")
        try expect(ease.position(at: time) >= here - 1e-9, "Not back: \(time)")
    }
    try expect(ease.isSettled(at: at + 1) && ease.position(at: at + 1) == here + 2, "It gets there")
}

/// Going back while moving forward slows, turns and does not pass the target.
func testPrompterEaseTurnsRoundWithoutAJolt() throws {
    var ease = PrompterEase(position: 0)
    ease.retarget(to: 100, at: 0, duration: 0.2)
    let here = ease.position(at: 0.1)
    let speed = ease.velocity(at: 0.1)
    ease.retarget(to: 20, at: 0.1, duration: 0.2)
    try expect(abs(ease.position(at: 0.1) - here) < 1e-9 && abs(ease.velocity(at: 0.1) - speed) < 1e-9, "No jump on turning")
    for time in samples(from: 0.1, to: 1) {
        try expect(ease.position(at: time) >= 20 - 1e-9, "Never past the target going back: \(time)")
    }
    try expect(ease.position(at: 1) == 20, "Arrives")
}

/// A target that moves on every tick, as steady scroll gives it, is followed at the speed it has.
func testPrompterEaseFollowsASteadyRampAtItsSpeed() throws {
    let speed = 30.0
    var ease = PrompterEase(position: 0)
    var nextTick = 0.0
    var speeds: [Double] = []
    var lags: [Double] = []
    var last: Double?
    for time in samples(from: 0, to: 6, every: 1.0 / 60) {
        if time >= nextTick - 1e-9 {
            ease.retarget(to: speed * time, at: time, duration: PrompterScrollTiming.follow)
            nextTick += PrompterSteadyPace.tickInterval
        }
        let position = ease.position(at: time)
        if time > 2 {
            speeds.append(ease.velocity(at: time))
            lags.append(speed * time - position)
            if let last { try expect(position >= last, "Never backwards at \(time)") }
        }
        last = position
    }
    try expect(speeds.min()! > speed * 0.97 && speeds.max()! < speed * 1.03, "Within 3% of the speed: \(speeds.min()!) to \(speeds.max()!)")
    try expect(lags.min()! > 0 && lags.max()! < speed * 0.2, "Behind by a fraction of a second at most: \(lags.max()!)")
}

/// Steady scroll goes by the clock: the speed set is the speed it has, however the ticks come.
func testSteadyScrollKeepsItsSpeed() throws {
    let wordsPerMinute = 180.0
    let wordsPerSecond = wordsPerMinute / 60
    // What every tick of 0.05 s added before, and still adds.
    let oldStep = wordsPerSecond * 0.05
    var progress = 0.0
    var clock = 0.0
    var last: Double?
    for _ in 0..<200 {
        clock += PrompterSteadyPace.tickInterval
        let elapsed = PrompterSteadyPace.elapsed(since: last, now: clock)
        last = clock
        let before = progress
        progress = PrompterSteadyPace.advance(progress: progress, wordsPerSecond: wordsPerSecond, elapsed: elapsed)
        try expect(abs((progress - before) - oldStep) < 1e-9, "A tick on time is the step it always was")
    }
    try expect(abs(progress - 30) < 1e-6, "180 words a minute is 30 words in 10 s: \(progress)")

    // The same 10 s at 60 ticks a second, and with ticks that come late.
    for interval in [1.0 / 60, 0.05, 0.07, 0.09] {
        var progress = 0.0
        var clock = 0.0
        var last: Double? = 0
        while clock < 10 - 1e-9 {
            clock += interval
            let elapsed = PrompterSteadyPace.elapsed(since: last, now: clock)
            last = clock
            progress = PrompterSteadyPace.advance(progress: progress, wordsPerSecond: wordsPerSecond, elapsed: elapsed)
        }
        try expect(abs(progress - wordsPerSecond * clock) < 0.01, "Ticks every \(interval) s still give the pace: \(progress)")
    }

    // A stall is not reading time, and the first tick counts as a normal one.
    try expect(PrompterSteadyPace.elapsed(since: 1, now: 3) == PrompterSteadyPace.longestStep, "A stall is cut short")
    try expect(PrompterSteadyPace.elapsed(since: nil, now: 3) == PrompterSteadyPace.tickInterval, "The first tick")
    try expect(PrompterSteadyPace.elapsed(since: 5, now: 4) == 0, "A clock that went back counts nothing")
}

/// The page used below: lines of six words, with a paragraph break (a word that is not shown) after every third.
private func pageHeights(lineCount: Int = 12, wordsPerLine: Int = 6, lineHeight: Double = 30) -> [Int: Double] {
    var heights: [Int: Double] = [:]
    var index = 0
    for line in 0..<lineCount {
        for _ in 0..<wordsPerLine {
            heights[index] = 100 + Double(line) * lineHeight
            index += 1
        }
        if line % 3 == 2 { index += 1 }
    }
    return heights
}

/// Each line is at its own height when the place is at its first word: what the old arithmetic gave there.
func testLineMapPutsEachLineWhereItWasAtItsFirstWord() throws {
    let heights = pageHeights()
    let map = PrompterLineMap(wordY: heights)
    try expect(map.lines.count == 12, "A line for each: \(map.lines.count)")
    for line in map.lines {
        let old = heights[line.firstWord]!
        try expect(abs(map.y(atProgress: Double(line.firstWord))! - old) < 1e-9, "The line at word \(line.firstWord)")
    }
    try expect(PrompterLineMap(wordY: [:]).y(atProgress: 3) == nil, "No lines, no place")
    try expect(map.y(atProgress: -4) == 100, "Before the first word")
    try expect(map.y(atProgress: 9999) == 100 + 11 * 30, "After the last line")
    try expect(map.lines.first?.firstWord == 0 && map.lines[3].firstWord == 19, "A break takes a number, and the line after it starts after it")
}

/// Steady scroll is a glide, not a wait and a step: in the old arithmetic the text held for five words of six and
/// then moved a whole line in one.
func testSteadyScrollMovesEvenlyWhereItUsedToStopAndStep() throws {
    let heights = pageHeights()
    let map = PrompterLineMap(wordY: heights)

    // What the page did before: between this word's height and the next one's.
    func old(_ progress: Double) -> Double {
        let word = Int(progress)
        let wordY = heights[word] ?? heights.filter { $0.key > word }.min { $0.key < $1.key }?.value ?? 0
        let nextY = heights[word + 1] ?? wordY
        return wordY + (nextY - wordY) * (progress - Double(word))
    }

    let wordsPerSecond = 3.0
    var oldSteps: [Double] = []
    var newSteps: [Double] = []
    var previousOld = old(2)
    var previousNew = map.y(atProgress: 2)!
    var progress = 2.0
    while progress < 60 {
        progress += wordsPerSecond / 60
        let oldY = old(progress)
        let newY = map.y(atProgress: progress)!
        oldSteps.append(oldY - previousOld)
        newSteps.append(newY - previousNew)
        previousOld = oldY
        previousNew = newY
    }
    let newMean = newSteps.reduce(0, +) / Double(newSteps.count)
    try expect(newSteps.allSatisfy { $0 >= -1e-9 }, "Never back")
    // A short line moves faster than a long one, but each line moves at one speed.
    let fastest = newSteps.max()!
    let slowest = newSteps.min()!
    try expect(fastest < newMean * 1.6 && slowest > newMean * 0.6, "Each frame moves about the same: \(slowest) to \(fastest), mean \(newMean)")
    try expect(oldSteps.max()! > newMean * 4, "Before, one frame moved far more than the mean: \(oldSteps.max()!) against \(newMean)")
    try expect(oldSteps.filter { $0 < 1e-9 }.count > oldSteps.count / 2, "Before, the text held still for most frames")
    try expect(newSteps.filter { $0 < 1e-9 }.isEmpty, "Now it never holds")
}

/// Words that are not shown, and lines that are not near, do not stop the text.
func testLineMapGoesOnPastWordsThatAreNotShown() throws {
    // Word 5 is a line break: it has no height. The line it ends takes its time.
    let map = PrompterLineMap(wordY: [0: 100, 1: 100, 2: 100, 3: 100, 4: 100, 6: 130, 7: 130, 8: 130, 9: 130, 10: 160])
    try expect(map.lines.map(\.firstWord) == [0, 6, 10], "Lines start at a word that is shown")
    try expect(abs(map.y(atProgress: 3)! - 115) < 1e-9, "Half way along the first line")
    try expect(abs(map.y(atProgress: 5)! - 125) < 1e-9, "The break counts as a word of the line it ends")
    try expect(abs(map.y(atProgress: 6)! - 130) < 1e-9, "The next line is at its height at its first word")
    // Words of one line a point or two apart are one line.
    let uneven = PrompterLineMap(wordY: [0: 100, 1: 100.8, 2: 99.5, 3: 130, 4: 130.4])
    try expect(uneven.lines.map(\.firstWord) == [0, 3], "A line is words at one height, give or take: \(uneven.lines)")
}

/// With no display to step it, such as before the window is up, the text goes to its place at once.
@MainActor
func testPrompterScrollerGoesStraightToItsPlaceWithNoDisplay() async throws {
    let scroller = PrompterScroller()
    scroller.lineHeight = 30
    try expect(scroller.offset == 0 && scroller.target == 0 && scroller.cullingLine == 0, "Starts at the top")

    scroller.retarget(to: -95, duration: PrompterScrollTiming.lineStep)
    try expect(scroller.offset == -95 && scroller.target == -95, "At its place, not on its way: \(scroller.offset)")
    try expect(scroller.cullingLine == -3, "Three lines by: \(scroller.cullingLine)")

    scroller.retarget(to: -96.5, duration: PrompterScrollTiming.follow)
    try expect(scroller.offset == -96.5, "Keeps the fraction of a point")
    try expect(scroller.cullingLine == -3, "The page is not drawn again for a fraction")

    scroller.jump(to: 12)
    try expect(scroller.offset == 12 && scroller.target == 12 && scroller.cullingLine == 0, "A jump")
}
