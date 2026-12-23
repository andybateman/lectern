//
//  ProgrammeTimeMapTests.swift
//  Lectern
//
//  Clips in the play order: where each lands, what follows them, and the time
//  map and the sound that follow from it.
//

import AVFoundation
import Foundation

private func cut(_ start: Double, _ end: Double) -> RecordingEditCut {
    RecordingEditCut(startTime: start, endTime: end, layoutMode: .screenFullScreen, cameraFrame: .defaultCameraFrame, cameraShape: .circle)
}

private func clip(_ position: RecordingClipPosition, _ duration: Double) -> RecordingProgramme.Insertion {
    RecordingProgramme.Insertion(id: UUID(), position: position, duration: duration)
}

private func near(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.000_001
}

/// Pieces as "start-end@output", clips as "clip@output", in play order.
private func describe(_ programme: RecordingProgramme) -> [String] {
    var entries: [(Double, String)] = []
    for stretch in programme.stretches {
        entries.append((stretch.outputStart, String(format: "%g-%g@%g", stretch.cut.startTime, stretch.cut.endTime, stretch.outputStart)))
    }
    for slot in programme.clips {
        entries.append((slot.outputStart, String(format: "clip %g@%g", slot.insertion.duration, slot.outputStart)))
    }
    return entries.sorted { $0.0 < $1.0 }.map(\.1)
}

func testProgrammePlacesClips() throws {
    let kept = [cut(0, 10), cut(10, 20)]

    let none = RecordingProgramme.make(kept: kept)
    try expect(none.clips.isEmpty && none.outputDuration == 20, "No clips, the pieces end to end")
    try expect(describe(none) == ["0-10@0", "10-20@10"], "Unchanged: \(describe(none))")

    let start = RecordingProgramme.make(kept: kept, insertions: [clip(.start, 4)])
    try expect(describe(start) == ["clip 4@0", "0-10@4", "10-20@14"], "A clip at the start pushes everything on: \(describe(start))")

    let end = RecordingProgramme.make(kept: kept, insertions: [clip(.end, 3)])
    try expect(describe(end) == ["0-10@0", "10-20@10", "clip 3@20"], "A clip at the end follows: \(describe(end))")
    try expect(end.outputDuration == 23, "And counts in the length")

    // At a join of the take, which is also the edge of two pieces that follow on.
    let join = RecordingProgramme.make(kept: kept, insertions: [clip(.before(10), 2)])
    try expect(describe(join) == ["0-10@0", "clip 2@10", "10-20@12"], "Before the footage at 10 s: \(describe(join))")

    // In the middle of a piece: the piece is split there.
    let inside = RecordingProgramme.make(kept: kept, insertions: [clip(.before(4), 2)])
    try expect(describe(inside) == ["0-4@0", "clip 2@4", "4-10@6", "10-20@12"], "Inside a piece it splits: \(describe(inside))")
    try expect(inside.stretches[0].cut.id == inside.stretches[1].cut.id, "Both halves are the same cut")
    try expect(near(inside.outputDuration, 22), "Length is the take and the clip")

    // In footage that has been removed: before the next that is kept.
    let gap = RecordingProgramme.make(kept: [cut(0, 5), cut(8, 12)], insertions: [clip(.before(6), 1)])
    try expect(describe(gap) == ["0-5@0", "clip 1@5", "8-12@6"], "In a gap, before what follows it: \(describe(gap))")

    // After all the footage: at the end.
    let past = RecordingProgramme.make(kept: [cut(0, 5)], insertions: [clip(.before(9), 1)])
    try expect(describe(past) == ["0-5@0", "clip 1@5"], "Past the last footage it goes to the end: \(describe(past))")

    // Several at one place keep the order they were added, and the start ones go first.
    let first = clip(.before(10), 1)
    let second = clip(.before(10), 2)
    let atStart = clip(.start, 0.5)
    let atZero = clip(.before(0), 0.25)
    let many = RecordingProgramme.make(kept: kept, insertions: [first, second, atZero, atStart])
    try expect(
        many.clips.map(\.insertion.id) == [atStart.id, atZero.id, first.id, second.id],
        "Start first, then in the order added"
    )
    try expect(
        many.stretches.map(\.outputStart) == [0.75, 13.75],
        "And what follows is later by all of them: \(many.stretches.map(\.outputStart))"
    )
    try expect(
        many.stretches.count == 2 && near(many.outputDuration, 20 + 3.75),
        "Nothing is split or lost"
    )

    // A moved cut: the place is a point of the take, not of the play order.
    let a = cut(0, 10)
    let b = cut(10, 20)
    let moved = RecordingProgramme.make(kept: [b, a], insertions: [clip(.before(0), 1)])
    try expect(describe(moved) == ["10-20@0", "clip 1@10", "0-10@11"], "A moved cut: the clip stays with its footage: \(describe(moved))")

    // Nothing kept: the clips play on their own.
    let alone = RecordingProgramme.make(kept: [], insertions: [clip(.start, 2), clip(.end, 3)])
    try expect(alone.clips.count == 2 && alone.outputDuration == 5, "Clips alone: \(alone.outputDuration)")

    // A place a hair inside a piece's edge is that edge, not a sliver.
    let hair = RecordingProgramme.make(kept: kept, insertions: [clip(.before(10.000_4), 1)])
    try expect(hair.stretches.count == 2, "No sliver of footage at a join")

    let doubled = RecordingProgramme.make(kept: kept, insertions: [clip(.start, 4), clip(.end, 3)])
    let twice = RecordingProgramme.make(kept: doubled.stretches.map(\.cut), insertions: [])
    try expect(twice.stretches.count == 2, "Flattening the pieces again changes nothing")
}

func testProgrammeTimeMapWithClips() throws {
    let kept = [cut(0, 10), cut(12, 20)]
    let intro = clip(.start, 4)
    let middle = clip(.before(5), 2)
    let outro = clip(.end, 3)
    let map = RecordingEditTimeMap(kept: kept, insertions: [intro, middle, outro])

    // 4 (intro) + 5 + 2 (middle) + 5 + 8 + 3 (outro)
    try expect(near(map.outputDuration, 27), "Length: \(map.outputDuration)")
    try expect(map.pieces.count == 3, "The piece with a clip in it is two")
    try expect(map.clipBlocks.count == 3, "Three clip blocks")
    try expect(near(map.pieces[0].outputStart, 4) && near(map.pieces[1].outputStart, 11) && near(map.pieces[2].outputStart, 16), "Pieces: \(map.pieces.map(\.outputStart))")

    // Both ways.
    try expect(near(map.outputTime(forSource: 0) ?? -1, 4), "Source 0 is at 4 s of the export")
    try expect(near(map.outputTime(forSource: 7) ?? -1, 13), "Source 7 is after the middle clip: \(String(describing: map.outputTime(forSource: 7)))")
    try expect(near(map.outputTime(forSource: 13) ?? -1, 17), "And 13 after the removed footage")
    try expect(near(map.sourceTime(forOutput: 13), 7), "Back again")
    try expect(near(map.sourceTime(forOutput: 17), 13), "Back again after the gap")
    try expect(map.outputTime(forSource: 11) == nil, "Footage that is removed has no place")

    // Inside a clip there is no footage of the take: the nearest is held.
    try expect(near(map.sourceTime(forOutput: 2), 0), "Inside the intro it is the start of the take")
    try expect(near(map.sourceTime(forOutput: 10), 5), "Inside the middle clip it is where it came in")
    try expect(near(map.sourceTime(forOutput: 25), 20), "Inside the outro it is the end of the take")
    try expect(map.clipBlock(atOutput: 2)?.id == intro.id, "The intro plays at 2 s")
    try expect(map.clipBlock(atOutput: 4)?.id != intro.id, "And not at 4 s, where the take begins")
    try expect(map.clipBlock(atOutput: 10)?.id == middle.id, "The middle clip at 10 s")
    try expect(map.clipBlock(atOutput: 26)?.id == outro.id, "The outro at 26 s")
    try expect(map.clipBlock(atOutput: 13) == nil, "Nothing at 13 s")

    // Edges include the clips'.
    let expected = [0.0, 4, 9, 11, 16, 24, 27]
    try expect(zip(map.edges, expected).allSatisfy { near($0, $1) } && map.edges.count == expected.count, "Edges: \(map.edges)")

    // The pictures and cutaways ride on the pieces, so they follow.
    try expect(map.overlayPieces.count == 3 && near(map.overlayPieces[2].outputStart, 16), "Overlay pieces follow the clips")

    // The same without clips is what it always was.
    let plain = RecordingEditTimeMap(kept: kept)
    try expect(plain.clipBlocks.isEmpty && near(plain.outputDuration, 18), "No clips, as before")
    try expect(plain.edges == [0, 10, 18], "Edges as before: \(plain.edges)")
}

func testProgrammeSoundSegmentsAndFades() throws {
    func segment(_ source: Int, _ start: Double, _ end: Double, at output: Double) -> RecordingAudioSegment {
        RecordingAudioSegment(source: source, sourceStart: start, duration: end - start, outputStart: output)
    }

    // A clip between two stretches that follow on in the take: they are not one.
    let across = RecordingAudioSegment.joiningContiguous([
        segment(0, 0, 5, at: 0), segment(1, 0, 2, at: 5), segment(0, 5, 10, at: 7)
    ])
    try expect(across.count == 3, "A clip between two halves of the take keeps them apart: \(across.count)")

    let apart = RecordingAudioSegment.joiningContiguous([segment(0, 0, 5, at: 0), segment(0, 5, 10, at: 5)])
    try expect(apart.count == 1 && near(apart[0].duration, 10), "Without a clip they are one")

    // Another recording, whatever its times, is a skip.
    try expect(
        segment(0, 0, 5, at: 0).isFollowedByASkip(to: segment(1, 5, 7, at: 5)),
        "A clip's sound is never the take's continuing"
    )

    // Fades at both sides of a clip, and at its ends.
    let segments = [segment(1, 0, 4, at: 0), segment(0, 0, 5, at: 4), segment(1, 0, 3, at: 9)]
    let ramps = RecordingJoinFades.ramps(for: segments, sourceDuration: 20, clipDurations: [1: 10])
    func text(_ ramp: RecordingJoinFades.Ramp) -> String {
        String(format: "%@ %.3f-%.3f", ramp.rises ? "in" : "out", ramp.range.start.seconds, ramp.range.end.seconds)
    }
    let described = ramps.map(text)
    try expect(
        described.contains("out 3.975-4.000") && described.contains("in 4.000-4.025"),
        "Out of the intro and into the take: \(described)"
    )
    try expect(
        described.contains("out 8.975-9.000") && described.contains("in 9.000-9.025"),
        "And out of the take into the outro: \(described)"
    )
    try expect(described.contains("out 11.975-12.000"), "The outro stops short of its recording, so it fades out: \(described)")
    try expect(
        zip(ramps, ramps.dropFirst()).allSatisfy { $0.range.end <= $1.range.start },
        "None overlap"
    )

    // One recording, no clips: the same fades as ever.
    let plain = RecordingJoinFades.ramps(for: [segment(0, 0, 5, at: 0), segment(0, 8, 20, at: 5)], sourceDuration: 20)
    try expect(plain.map(text) == ["out 4.975-5.000", "in 5.000-5.025"], "Unchanged: \(plain.map(text))")
}

func testClipPositionIsSaved() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    for position in [RecordingClipPosition.start, .before(12.5), .end] {
        let data = try encoder.encode(position)
        let back = try JSONDecoder().decode(RecordingClipPosition.self, from: data)
        try expect(back == position, "A place comes back as it went: \(String(data: data, encoding: .utf8) ?? "")")
    }
    let unknown = try JSONDecoder().decode(RecordingClipPosition.self, from: Data(#"{"kind":"somewhere"}"#.utf8))
    try expect(unknown == .end, "A place this build does not know goes to the end")
}
