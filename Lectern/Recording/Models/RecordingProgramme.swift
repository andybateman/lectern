//
//  RecordingProgramme.swift
//  Lectern
//
//  The play order of an edit with clips in it: the kept stretches of the take
//  and the clips added before, between and after them, each with where it lands
//  in the export. The editor's time map, the render, the sound and the preview
//  all take their output times from here, so that they cannot disagree about
//  where anything is.
//
//  With no clips this is the kept stretches laid end to end, as it always was.
//

import Foundation

/// Where an added clip plays, in terms that survive splits and deletes: a point
/// of the take, not a cut.
nonisolated enum RecordingClipPosition: Codable, Equatable, Sendable {
    /// Before everything.
    case start
    /// Just before the footage of the take at or after this time, in seconds of
    /// the take. In the middle of a kept stretch it splits the stretch there.
    case before(Double)
    /// After everything.
    case end

    private enum CodingKeys: String, CodingKey {
        case kind, time
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "start":
            self = .start
        case "before":
            self = try .before(container.decode(Double.self, forKey: .time))
        default:
            self = .end
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .start:
            try container.encode("start", forKey: .kind)
        case .before(let time):
            try container.encode("before", forKey: .kind)
            try container.encode(time, forKey: .time)
        case .end:
            try container.encode("end", forKey: .kind)
        }
    }
}

/// A kept stretch of the take as the export has it. A stretch with a clip in
/// the middle of it is two of these.
nonisolated struct RecordingResolvedCut: Sendable {
    let cut: RecordingEditCut
    let startSeconds: Double
    let endSeconds: Double
    let outputStartSeconds: Double

    var duration: Double {
        max(0, endSeconds - startSeconds)
    }
}

nonisolated struct RecordingProgramme: Equatable, Sendable {
    /// A clip to put in, as far as the play order is concerned.
    struct Insertion: Equatable, Sendable {
        var id: UUID
        var position: RecordingClipPosition
        /// Seconds it plays for.
        var duration: Double
    }

    /// An inserted clip and where it lands.
    struct ClipSlot: Equatable, Sendable {
        var insertion: Insertion
        var outputStart: Double

        var outputEnd: Double { outputStart + insertion.duration }
    }

    /// A kept stretch of the take and where it lands.
    struct Stretch: Equatable, Sendable {
        var cut: RecordingEditCut
        var outputStart: Double

        var outputEnd: Double { outputStart + cut.duration }
    }

    /// In play order, the stretches of the take. A stretch split by a clip is two.
    let stretches: [Stretch]
    /// In play order.
    let clips: [ClipSlot]
    let outputDuration: Double

    /// How close to the edge of a stretch a clip's place has to be to count as
    /// being at the edge, so that it does not leave a sliver.
    static let edgeTolerance = 0.001

    /// - Parameters:
    ///   - kept: The stretches of the take, in the order they play.
    ///   - insertions: The clips, in the order they were added: those that come
    ///     at the same place keep it.
    static func make(kept: [RecordingEditCut], insertions: [Insertion] = []) -> RecordingProgramme {
        guard !insertions.isEmpty else {
            var outputStart = 0.0
            let stretches = kept.map { cut -> Stretch in
                defer { outputStart += cut.duration }
                return Stretch(cut: cut, outputStart: outputStart)
            }
            return RecordingProgramme(stretches: stretches, clips: [], outputDuration: outputStart)
        }

        // Where each clip goes: before a stretch (a piece of it, if the place is
        // inside), or after the last.
        struct Slot {
            var piece: Int
            var offset: Double
            var order: Int
            var insertion: Insertion
        }
        var slots: [Slot] = []
        var trailing: [Insertion] = []
        for insertion in insertions {
            let slot: (piece: Int, offset: Double)?
            switch insertion.position {
            case .start:
                slot = kept.isEmpty ? nil : (0, 0)
            case .end:
                slot = nil
            case .before(let time):
                slot = place(before: time, in: kept)
            }
            if let slot {
                // Clips that start the video go ahead of any that merely sit at the first stretch.
                let order = insertion.position == .start ? 0 : 1
                slots.append(Slot(piece: slot.piece, offset: slot.offset, order: order, insertion: insertion))
            } else {
                trailing.append(insertion)
            }
        }
        // Stable: clips at one place stay in the order they were added.
        let indexed = slots.enumerated().sorted {
            ($0.element.piece, $0.element.offset, $0.element.order, $0.offset)
                < ($1.element.piece, $1.element.offset, $1.element.order, $1.offset)
        }.map(\.element)

        var stretches: [Stretch] = []
        var clips: [ClipSlot] = []
        var outputStart = 0.0
        func addClip(_ insertion: Insertion) {
            clips.append(ClipSlot(insertion: insertion, outputStart: outputStart))
            outputStart += insertion.duration
        }
        func addStretch(_ cut: RecordingEditCut) {
            stretches.append(Stretch(cut: cut, outputStart: outputStart))
            outputStart += cut.duration
        }

        var next = 0
        for (index, cut) in kept.enumerated() {
            var from = cut.startTime
            while next < indexed.count, indexed[next].piece == index {
                let slot = indexed[next]
                let at = cut.startTime + slot.offset
                if at > from + edgeTolerance {
                    var part = cut
                    part.startTime = from
                    part.endTime = at
                    addStretch(part)
                    from = at
                }
                addClip(slot.insertion)
                next += 1
            }
            var rest = cut
            rest.startTime = from
            addStretch(rest)
        }
        trailing.forEach(addClip)
        return RecordingProgramme(stretches: stretches, clips: clips, outputDuration: outputStart)
    }

    /// The stretch a clip placed before `time` goes in front of, and how far
    /// into it. The stretch holding the time is split there; with none, the
    /// stretch that begins soonest at or after it in the take. Nil when no
    /// footage is left after it, which puts the clip at the end.
    private static func place(before time: Double, in kept: [RecordingEditCut]) -> (piece: Int, offset: Double)? {
        if let inside = kept.firstIndex(where: {
            $0.startTime + edgeTolerance < time && time < $0.endTime - edgeTolerance
        }) {
            return (inside, time - kept[inside].startTime)
        }
        var best: (index: Int, start: Double)?
        for (index, cut) in kept.enumerated() where cut.startTime >= time - edgeTolerance {
            if best.map({ cut.startTime < $0.start }) ?? true { best = (index, cut.startTime) }
        }
        return best.map { ($0.index, 0) }
    }

    /// The stretches as the render has them.
    var resolvedCuts: [RecordingResolvedCut] {
        stretches.map {
            RecordingResolvedCut(
                cut: $0.cut,
                startSeconds: $0.cut.startTime,
                endSeconds: $0.cut.endTime,
                outputStartSeconds: $0.outputStart
            )
        }
    }

    /// The sound of the programme: each stretch of the take, as source 0, and each
    /// clip's part of its own recording, as the number that follows its place in
    /// `clips`. In play order.
    ///
    /// - Parameter clips: The clips this programme was made from, in the order
    ///   they were added.
    func soundSegments(clips sequence: [RecordingSequenceClip]) -> [RecordingAudioSegment] {
        let numbers = Dictionary(
            sequence.enumerated().map { ($1.id, $0 + 1) },
            uniquingKeysWith: { first, _ in first }
        )
        let starts = Dictionary(sequence.map { ($0.id, $0.clipStart) }, uniquingKeysWith: { first, _ in first })
        var segments = stretches.map {
            RecordingAudioSegment(sourceStart: $0.cut.startTime, duration: $0.cut.duration, outputStart: $0.outputStart)
        }
        for slot in clips {
            guard let number = numbers[slot.insertion.id], let start = starts[slot.insertion.id] else { continue }
            segments.append(RecordingAudioSegment(
                source: number,
                sourceStart: start,
                duration: slot.insertion.duration,
                outputStart: slot.outputStart
            ))
        }
        return segments.sorted { $0.outputStart < $1.outputStart }
    }

    /// Clips and stretches of the take together, in play order.
    var hasClips: Bool { !clips.isEmpty }

    /// Where the take's own footage runs, in the export: the stretches of the
    /// take, joined where nothing sits between them. What the name caption and
    /// a logo that stays off the clips follow.
    var takeRanges: [ClosedRange<Double>] {
        var ranges: [ClosedRange<Double>] = []
        for stretch in stretches {
            if let last = ranges.last, abs(stretch.outputStart - last.upperBound) < 0.000_5 {
                ranges[ranges.count - 1] = last.lowerBound...stretch.outputEnd
            } else {
                ranges.append(stretch.outputStart...stretch.outputEnd)
            }
        }
        return ranges
    }

    // MARK: - What the render resolves

    /// The cuts as the render plays them, with clips put in. The same rule the
    /// render has always used: cuts inside the take, in order, a camera layout
    /// only where there is a camera, and the whole take if there are none.
    static func resolve(
        _ cuts: [RecordingEditCut],
        order: [UUID]? = nil,
        totalDuration: Double,
        hasCamera: Bool,
        insertions: [Insertion] = []
    ) -> RecordingProgramme {
        let safeDuration = max(totalDuration.isFinite ? totalDuration : 0, 0.1)

        let sanitizedCuts = RecordingEditDecision.sanitisedCuts(cuts, duration: safeDuration)
            .map { cut -> RecordingEditCut in
                var sanitized = cut
                if sanitized.layoutMode.requiresCamera && !hasCamera {
                    sanitized.layoutMode = .screenFullScreen
                }
                sanitized.cameraFrame = sanitized.cameraFrame.clamped()
                return sanitized
            }

        let sourceCuts: [RecordingEditCut]
        if sanitizedCuts.isEmpty {
            sourceCuts = [
                RecordingEditCut(
                    startTime: 0,
                    endTime: safeDuration,
                    layoutMode: hasCamera ? .screenWithCamera : .screenFullScreen,
                    cameraFrame: .defaultCameraFrame,
                    cameraShape: .circle
                )
            ]
        } else {
            sourceCuts = RecordingEditOrder.arranged(sanitizedCuts, by: order, cuts: sanitizedCuts)
        }
        return make(kept: sourceCuts, insertions: insertions)
    }
}
