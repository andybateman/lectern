import Foundation

func testFluffRewindSentence() throws {
    let words = splitTextIntoWords(
        "Boil the water first. Then warm the pot (twice!) and wait.\n[smile] Pour it \"slowly.\" Serve"
    )
    let joined = words.joined(separator: " ")
    func offset(of text: String) -> Int {
        joined.distance(from: joined.startIndex, to: joined.range(of: text)!.lowerBound)
    }
    func start(readingUpTo charOffset: Int) -> Int {
        TeleprompterSentence.lastRead(in: words, charOffset: charOffset).charOffset
    }

    try expect(start(readingUpTo: 0) == 0, "Nothing read should rewind to the top")
    try expect(start(readingUpTo: offset(of: "water")) == 0, "Part way through the first sentence rewinds to the top")
    try expect(
        start(readingUpTo: offset(of: "pot")) == offset(of: "Then"),
        "Part way through a sentence rewinds to its start"
    )
    try expect(
        start(readingUpTo: offset(of: "Then")) == 0,
        "With nothing of a sentence read, the one before is gone back to"
    )
    try expect(
        start(readingUpTo: offset(of: "wait.")) == offset(of: "and wait"),
        "A sentence ends at its mark, even inside brackets"
    )
    try expect(start(readingUpTo: offset(of: "it \"")) == offset(of: "[smile]"), "A new line starts a sentence")
    try expect(start(readingUpTo: joined.count) == offset(of: "Serve"), "A closing quote does not hide the full stop")

    let opening = TeleprompterSentence.lastRead(in: words, charOffset: offset(of: "it \"")).opening
    try expect(opening == "Pour it \"slowly.\" Serve", "The opening words leave out cues, got \(opening ?? "nil")")
    try expect(
        TeleprompterSentence.lastRead(in: [], charOffset: 12).charOffset == 0,
        "An empty page has nowhere to go back to"
    )
}

func testFluffMarkTiming() throws {
    let good = RecordingTakeMarks.timing(media: 20.5, elapsed: 21.8)
    try expect(good.time == 20.5 && good.source == .media, "A movie time a little behind the clock is used")

    for media: Double? in [nil, -1, 400, 3, .nan] {
        let fallback = RecordingTakeMarks.timing(media: media, elapsed: 21.8)
        try expect(
            fallback.time == 21.8 && fallback.source == .wallClock,
            "A movie time of \(String(describing: media)) is not believed"
        )
    }

    let marks = RecordingTakeMarks(marks: [
        RecordingTakeMark(time: 4, timeSource: .media, sentence: "Then warm the pot")
    ])
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("marks-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try marks.write(to: url)
    let written = try Data(contentsOf: url)
    try expect(RecordingTakeMarks.decode(written) == marks, "Marks should read back as written")
    try expect(
        RecordingTakeMarks.decode(Data(#"{"version":2,"marks":[]}"#.utf8)) == nil,
        "Marks written by another version are left alone"
    )
}
