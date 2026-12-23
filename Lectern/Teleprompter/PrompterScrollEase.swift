//
//  PrompterScrollEase.swift
//  Lectern
//
//  The maths under the prompter's scroll, with nothing of the screen in it:
//  an ease that takes a new target at any moment without a jolt, the pace of
//  steady scroll, and where a line of text sits for a place in the script.
//

import Foundation

/// How long the prompter's moves take, in seconds.
nonisolated enum PrompterScrollTiming {
    /// Voice tracking moving on to the next line.
    static let lineStep = 0.2
    /// Steady scroll following the place it is told, which comes every 50 ms.
    static let follow = 0.2
    /// A new page, a tapped word or a resumed scroll, which can be a long way.
    static let jump = 0.4
}

/// A position that eases to a target, and can be given a new target while it moves.
///
/// Each ease is a cubic from where the position is, at the speed it has, to the
/// target, arriving at rest. A new target starts from the position and speed of
/// the moment it is given, so neither jumps. The position never goes past the
/// target: if the speed it carries would take it past, the ease is made longer
/// instead. Time is in seconds from any clock, as long as it is the same one.
nonisolated struct PrompterEase: Equatable {
    private(set) var target: Double
    private var start: Double
    private var startVelocity = 0.0
    private var startTime = 0.0
    private var duration = 0.0

    /// Resting at `position`.
    init(position: Double = 0) {
        target = position
        start = position
    }

    func position(at time: Double) -> Double {
        guard let u = progress(at: time) else { return target }
        let h00 = 2 * u * u * u - 3 * u * u + 1
        let h10 = u * u * u - 2 * u * u + u
        let h01 = -2 * u * u * u + 3 * u * u
        return h00 * start + h10 * duration * startVelocity + h01 * target
    }

    /// Units a second.
    func velocity(at time: Double) -> Double {
        guard let u = progress(at: time) else { return 0 }
        let d00 = (6 * u * u - 6 * u) / duration
        let d10 = 3 * u * u - 4 * u + 1
        let d01 = (-6 * u * u + 6 * u) / duration
        return d00 * start + d10 * startVelocity + d01 * target
    }

    func isSettled(at time: Double) -> Bool {
        progress(at: time) == nil
    }

    /// Goes to `newTarget`, arriving `duration` seconds from `time` (longer if
    /// it is already moving too fast to stop in that time).
    mutating func retarget(to newTarget: Double, at time: Double, duration newDuration: Double) {
        let here = position(at: time)
        let speed = velocity(at: time)
        let distance = newTarget - here
        guard abs(distance) > 1e-9, newDuration > 0 else {
            jump(to: newTarget)
            return
        }
        // A cubic that arrives at rest stays short of the target when the speed
        // it starts with is at most three times the average speed it needs.
        let towards = speed * (distance > 0 ? 1 : -1)
        var length = max(newDuration, 0.001)
        if towards > 3 * abs(distance) / length {
            length = 3 * abs(distance) / towards
        }
        start = here
        startVelocity = speed
        startTime = time
        duration = length
        target = newTarget
    }

    /// Is at `newPosition` at once.
    mutating func jump(to newPosition: Double) {
        target = newPosition
        start = newPosition
        startVelocity = 0
        startTime = 0
        duration = 0
    }

    /// How far through the ease, 0 to 1, or nil once it has arrived.
    private func progress(at time: Double) -> Double? {
        guard duration > 0 else { return nil }
        let elapsed = max(time - startTime, 0)
        return elapsed >= duration ? nil : elapsed / duration
    }
}

/// How fast steady scroll goes: words a second, by the clock rather than by
/// counting ticks, so that a late tick does not slow the text down.
nonisolated enum PrompterSteadyPace {
    /// How often the place is updated, in seconds.
    static let tickInterval = 0.05
    /// The most one tick counts for. A longer wait is a stall, not reading time.
    static let longestStep = 0.1

    /// Seconds this tick counts for, given the time of the last one.
    static func elapsed(since last: Double?, now: Double) -> Double {
        guard let last else { return tickInterval }
        return min(max(now - last, 0), longestStep)
    }

    static func advance(progress: Double, wordsPerSecond: Double, elapsed: Double) -> Double {
        progress + wordsPerSecond * elapsed
    }
}

/// Where the lines of the page are, and so where the text should sit for a
/// place in it (a word number with a fraction).
///
/// A line is at its own height when the place is at its first word and at the
/// next line's height when the place is at that line's first word, and moves
/// evenly in between. Words that are not shown, such as a line break, take their
/// share of the time of the line they end.
nonisolated struct PrompterLineMap {
    struct Line: Equatable {
        let firstWord: Int
        let y: Double
    }

    private(set) var lines: [Line] = []

    /// - Parameters:
    ///   - wordY: The height of each word that is shown, by its number.
    ///   - tolerance: How far apart two words of one line may sit.
    init(wordY: [Int: Double], tolerance: Double = 2) {
        for index in wordY.keys.sorted() {
            guard let y = wordY[index] else { continue }
            if let last = lines.last, abs(y - last.y) <= tolerance { continue }
            lines.append(Line(firstWord: index, y: y))
        }
    }

    /// Nil when there are no lines to go by.
    func y(atProgress progress: Double) -> Double? {
        guard let first = lines.first, let last = lines.last else { return nil }
        guard progress > Double(first.firstWord) else { return first.y }
        guard progress < Double(last.firstWord) else { return last.y }

        var low = 0
        var high = lines.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if Double(lines[middle].firstWord) <= progress { low = middle } else { high = middle }
        }
        let from = lines[low]
        let to = lines[high]
        let fraction = (progress - Double(from.firstWord)) / Double(to.firstWord - from.firstWord)
        return from.y + (to.y - from.y) * fraction
    }
}
