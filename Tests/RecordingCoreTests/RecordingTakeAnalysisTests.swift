import Foundation

func testRecordingTakeAnalysis() throws {
    let modified = Date(timeIntervalSinceReferenceDate: 800_000_000.123456)
    let analysis = RecordingTakeAnalysis(
        level: .speech,
        engine: .parakeetV2,
        modelRevision: RecordingTakeAnalysis.revision(of: .parakeetV2),
        sourceByteCount: 1_234,
        sourceModified: modified,
        words: [
            CaptionSpokenWord(text: "So.", key: "so", isCJK: false, end: 0.4, start: 0.1, confidence: 0.9, startsSentence: true),
            CaptionSpokenWord(text: "好", key: "hao", isCJK: true, end: 0.9)
        ],
        voice: CaptionVoiceActivity(intervals: [0.05...1.0], duration: 2),
        audioStart: 0.02
    )
    let data = try JSONEncoder().encode(analysis)
    try expect(RecordingTakeAnalysis.decode(data) == analysis, "Every field should come back, new word fields included")

    var older = analysis
    older.version = RecordingTakeAnalysis.currentVersion - 1
    let olderData = try JSONEncoder().encode(older)
    try expect(RecordingTakeAnalysis.decode(olderData) == nil, "Another version should not be read")
    try expect(RecordingTakeAnalysis.decode(Data("{}".utf8)) == nil, "A file that is not an analysis should not be read")

    func current(_ analysis: RecordingTakeAnalysis, bytes: Int = 1_234, date: Date? = nil, engine: CaptionSpeechEngineID?) -> Bool {
        analysis.isCurrent(sourceByteCount: bytes, sourceModified: date ?? modified, engine: engine)
    }
    try expect(current(analysis, engine: .parakeetV2), "The same recording and model should stand")
    try expect(current(analysis, engine: nil), "Words include the sound")
    try expect(!current(analysis, engine: .paraformer), "Words from another model should be redone")
    try expect(!current(analysis, bytes: 99, engine: nil), "A changed recording should be redone")
    try expect(!current(analysis, date: modified.addingTimeInterval(1), engine: nil), "A rewritten recording should be redone")

    var revised = analysis
    revised.modelRevision = "an earlier commit"
    try expect(!current(revised, engine: .parakeetV2), "Words from other model files should be redone")

    var sound = analysis
    sound.level = .voice
    sound.engine = nil
    try expect(current(sound, engine: nil) && !current(sound, engine: .parakeetV2), "The sound alone has no words")
}
