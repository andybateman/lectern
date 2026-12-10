//
//  TranscriptTests.swift
//  Lectern
//
//  The transcript the editor shows: its words, the stretch that leaving some
//  of them out takes from the recording, and what is struck through afterwards.
//

import Foundation

private let transcriptGrid = RecordingEditFrameGrid(frameRate: 30, duration: 30)

private func spoken(_ text: String, _ start: Double?, _ end: Double) -> CaptionSpokenWord {
    CaptionSpokenWord(text: text, key: text.lowercased(), isCJK: false, end: end, start: start)
}

/// Ten words a second apart, each half a second long, from 1 s of the recording.
private func tenWords(audioStart: Double = 0) -> RecordingTranscript {
    RecordingTranscript(
        words: (0..<10).map { spoken("w\($0)", Double($0) + 1 - audioStart, Double($0) + 1.5 - audioStart) },
        audioStart: audioStart
    )
}

private func transcriptEdit(removals: [RecordingEditRemoval] = []) -> RecordingEditOperations {
    let whole = RecordingEditCut(
        startTime: 0, endTime: 30, layoutMode: .screenFullScreen,
        cameraFrame: .defaultCameraFrame, cameraShape: .circle
    )
    return RecordingEditOperations(
        decision: RecordingEditDecision(cuts: [whole], removals: removals),
        wholeTake: whole,
        hasCamera: false,
        grid: transcriptGrid
    )
}

private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.0005 }

func testTranscriptWords() throws {
    // The audio starts 0.5 s into the recording: every time moves by that.
    let late = RecordingTranscript(
        words: [spoken("Hello", 0.2, 0.6), spoken("  ", 0.7, 0.8), spoken("there", nil, 1.0), spoken("again", 3.0, 3.4)],
        audioStart: 0.5
    )
    try expect(late.words.map(\.text) == ["Hello", "there", "again"], "Blank words are left out")
    try expect(close(late.words[0].start, 0.7) && close(late.words[0].end, 1.1), "Times are of the recording")
    try expect(close(late.words[1].start, 1.1), "A word with no start begins where the last ended")
    try expect(late.words[0].startsLine && !late.words[1].startsLine && late.words[2].startsLine,
               "A long silence starts a line")
    try expect(late.wordIndex(atSource: 0.3) == nil, "Before the first word there is none")
    try expect(late.wordIndex(atSource: 0.9) == 0 && late.wordIndex(atSource: 1.3) == 1, "The word being said")
    try expect(late.wordIndex(atSource: 99) == 2, "After the last, the last")
    try expect(RecordingTranscript(words: [], audioStart: 0).isEmpty, "No words, no transcript")
}

func testTranscriptRemovalRange() throws {
    let transcript = tenWords()
    // Words 3 to 4 are at 4.0 to 5.5.
    let plain = try expectValue(transcript.removalRange(ofWords: 3...4, silences: [], duration: 30), "A range")
    try expect(close(plain.start, 3.97) && close(plain.end, 5.53), "30 ms either side: \(plain)")

    // Words are only 0.5 s apart here, so the padding stays clear of the next.
    let tight = RecordingTranscript(words: [
        RecordingTranscriptWord(id: 0, text: "a", start: 1.0, end: 1.5),
        RecordingTranscriptWord(id: 1, text: "b", start: 1.51, end: 2.0),
        RecordingTranscriptWord(id: 2, text: "c", start: 2.02, end: 2.5)
    ])
    let squeezed = try expectValue(tight.removalRange(ofWords: 1...1, silences: [], duration: 30), "Squeezed")
    try expect(close(squeezed.start, 1.5) && close(squeezed.end, 2.02),
               "Never into the neighbours: \(squeezed)")

    // The first and last words reach the ends of the recording, not past them.
    let first = try expectValue(transcript.removalRange(ofWords: 0...0, silences: [], duration: 30), "First")
    try expect(close(first.start, 0.97), "Before the first word: \(first)")
    let edge = RecordingTranscript(words: [RecordingTranscriptWord(id: 0, text: "a", start: 0.01, end: 0.4)])
    let atStart = try expectValue(edge.removalRange(ofWords: 0...0, silences: [], duration: 0.42), "At the edges")
    try expect(close(atStart.start, 0) && close(atStart.end, 0.42), "Held to the recording: \(atStart)")

    // Silence near an end draws the cut into it: here the voice of word 3 starts
    // 50 ms before the model says, so the cut starts where the silence ends.
    let quiet = [RecordingPause(start: 2.5, end: 3.92)]
    let snapped = try expectValue(transcript.removalRange(ofWords: 3...3, silences: quiet, duration: 30), "Snapped")
    try expect(close(snapped.start, 3.92), "Start moves to where the voice begins: \(snapped)")
    // A silence further than 80 ms away does nothing.
    let far = [RecordingPause(start: 2.5, end: 3.8)]
    let unmoved = try expectValue(transcript.removalRange(ofWords: 3...3, silences: far, duration: 30), "Far")
    try expect(close(unmoved.start, 3.97), "Too far to snap: \(unmoved)")
    // The end into a silence that starts a little after the padded end.
    let after = [RecordingPause(start: 4.56, end: 4.95)]
    let endSnap = try expectValue(transcript.removalRange(ofWords: 3...3, silences: after, duration: 30), "End")
    try expect(close(endSnap.end, 4.56) && endSnap.end >= 4.5, "End moves into the silence: \(endSnap)")
    // But never short of the word itself.
    let early = [RecordingPause(start: 4.2, end: 4.4)]
    let kept = try expectValue(transcript.removalRange(ofWords: 3...3, silences: early, duration: 30), "Short")
    try expect(kept.end >= 4.5, "The whole word goes: \(kept)")

    try expect(transcript.removalRange(ofWords: 4...12, silences: [], duration: 30) == nil, "Words that are not there")
}

func testTranscriptDeleteAndRestore() throws {
    let transcript = tenWords()
    var edit = transcriptEdit()
    func states() -> [Bool] {
        transcript.states(in: edit.timeMap, removals: edit.removals).map(\.isRemoved)
    }
    try expect(states().allSatisfy { !$0 }, "Nothing is struck to begin with")

    // Delete words 3 and 4.
    let range = try expectValue(transcript.removalRange(ofWords: 3...4, silences: [], duration: 30), "Range")
    try edit.delete(from: range.start, to: range.end)
    try expect(states() == [false, false, false, true, true, false, false, false, false, false],
               "Just those two are struck: \(states())")
    try expect(edit.removals.count == 1 && edit.removals[0].reason == .manual, "One manual removal")
    // The cut falls on frames, so the length is that of the stretch to within one.
    try expect(abs(edit.timeMap.outputDuration - (30 - (range.end - range.start))) < 1.0 / 30, "The footage shortens by that much")

    // Another word, with a pause between: a removal of its own.
    let more = try expectValue(transcript.removalRange(ofWords: 5...5, silences: [], duration: 30), "Next")
    try edit.delete(from: more.start, to: more.end)
    try expect(edit.removals.count == 2, "Not touching, so not joined: \(edit.removals.count)")
    try expect(states().filter { $0 }.count == 3, "Three struck")

    // Restore the last of the first two: word 4 is back.
    let back = try expectValue(transcript.restoreRange(ofWords: 4...4, grid: transcriptGrid), "Back")
    edit.restore(from: back.start, to: back.end)
    try expect(states() == [false, false, false, true, false, true, false, false, false, false],
               "Word 4 is kept again: \(states())")
    try expect(edit.removals.count == 2 && edit.removals.allSatisfy { $0.isEnabled }, "Split in two")

    // Restoring what was never struck changes nothing.
    let before = edit
    let nothing = try expectValue(transcript.restoreRange(ofWords: 8...8, grid: transcriptGrid), "Kept")
    edit.restore(from: nothing.start, to: nothing.end)
    try expect(edit == before, "Nothing to give back")

    // Restoring one word leaves the silence beside it out, as it was. Restoring the
    // whole run gives back all of it.
    let whole = try expectValue(transcript.restoreRange(ofWords: 3...5, grid: transcriptGrid), "Run")
    edit.restore(from: whole.start, to: whole.end)
    try expect(edit.removals.isEmpty && states().allSatisfy { !$0 }, "All back, and nothing is left over")
    try expect(close(edit.timeMap.outputDuration, 30), "The footage is whole again")
}

func testTranscriptOtherRemovals() throws {
    let transcript = tenWords()
    // A fluffed line takes words 2 to 6 (3.0 to 7.5); a pause trim sits in the gap of 9.5 to 10.
    let fluff = RecordingEditRemoval(
        startTime: 2.97, endTime: 7.53, reason: .fluffedLine, isUserAdjusted: false, markID: UUID()
    )
    var edit = transcriptEdit(removals: [fluff])
    let states = transcript.states(in: edit.timeMap, removals: edit.removals)
    let fluffed = states[1] == .kept && states[2] == .removed(.fluffedLine)
        && states[6] == .removed(.fluffedLine) && states[7] == .kept
    try expect(fluffed, "The reason is the removal's: \(states)")

    // A partial restore: words 4 and 5 come back, the rest of the line stays out.
    let middle = try expectValue(transcript.restoreRange(ofWords: 4...5, grid: transcriptGrid), "Middle")
    edit.restore(from: middle.start, to: middle.end)
    let after = transcript.states(in: edit.timeMap, removals: edit.removals).map(\.isRemoved)
    try expect(after == [false, false, true, true, false, false, true, false, false, false], "Partly back: \(after)")
    try expect(edit.removals.count == 2, "The line is now two removals")
    try expect(edit.removals.filter { $0.reason == .fluffedLine }.count == 2 && edit.removals.allSatisfy { $0.isEnabled },
               "Both still the fluffed line")
    try expect(edit.removals.compactMap(\.markID).allSatisfy { $0 == fluff.markID }, "Both keep its mark")

    // Switching the line off (its row in the list) keeps all of it, and on again takes out what is left.
    let ids = edit.removals.map(\.id)
    for id in ids { try edit.setRemoval(id, enabled: false) }
    try expect(transcript.states(in: edit.timeMap, removals: edit.removals).allSatisfy { !$0.isRemoved },
               "Switched off, every word is kept")

    // A word outside every cut has no reason.
    var gap = transcriptEdit()
    try gap.delete(from: 0, to: 2.0)
    let cutOff = RecordingTranscript(words: [RecordingTranscriptWord(id: 0, text: "x", start: 0.5, end: 1.0)])
    try expect(cutOff.state(of: 0, in: gap.timeMap, removals: gap.removals) == .removed(.manual), "Struck by a removal")
}

func testTranscriptRestoreUm() throws {
    let transcript = tenWords()
    // An um's cut reaches into the pauses beside the word (word 4 is 5.0 to 5.5).
    let um = RecordingEditRemoval(startTime: 4.6, endTime: 5.9, reason: .filler, isUserAdjusted: false)
    var edit = transcriptEdit(removals: [um])
    try expect(transcript.state(of: 4, in: edit.timeMap, removals: edit.removals) == .removed(.filler), "The um is struck")

    // As the session does: the whole cut off, then the word's own stretch restored.
    try edit.setRemoval(um.id, enabled: false)
    let back = try expectValue(transcript.restoreRange(ofWords: 4...4, grid: transcriptGrid), "Um")
    edit.restore(from: back.start, to: back.end)
    try expect(edit.removals.count == 1 && !edit.removals[0].isEnabled, "One row, off: no slivers on")
    try expect(transcript.state(of: 4, in: edit.timeMap, removals: edit.removals) == .kept, "The um is kept")
    try expect(close(edit.timeMap.outputDuration, 30), "Nothing is left out")
}

private func expectValue<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else { throw TestFailure.failed("\(message): nothing") }
    return value
}
