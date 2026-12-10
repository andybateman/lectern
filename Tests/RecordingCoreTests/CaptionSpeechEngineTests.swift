import Foundation

func testCaptionSpeechEngineSelector() throws {
    typealias Decision = CaptionSpeechEngineDecision
    func decide(_ choice: CaptionSpeechEngineChoice, chinese: Bool, installed: Bool) -> Decision {
        CaptionSpeechEngineSelector.decide(choice: choice, scriptHasChinese: chinese, englishModelInstalled: installed)
    }

    for installed in [true, false] {
        for choice in CaptionSpeechEngineChoice.allCases {
            let decision = decide(choice, chinese: true, installed: installed)
            try expect(decision.engine == .paraformer && !decision.englishOnly, "A script with Chinese should use the built-in model in both languages")
            try expect((decision.note != nil) == (choice == .english), "Only asking for English should be explained for a Chinese script")
        }
        try expect(
            decide(.builtIn, chinese: false, installed: installed) == Decision(engine: .paraformer, englishOnly: true),
            "Built-in should stay the built-in model, English only"
        )
    }

    for choice in [CaptionSpeechEngineChoice.automatic, .english] {
        try expect(
            decide(choice, chinese: false, installed: true) == Decision(engine: .parakeetV2, englishOnly: true),
            "An English take should use the English model where it is installed"
        )
    }
    try expect(
        decide(.automatic, chinese: false, installed: false) == Decision(engine: .paraformer, englishOnly: true),
        "Automatic without the model should quietly use the built-in one"
    )
    let missing = decide(.english, chinese: false, installed: false)
    try expect(missing.engine == .paraformer && missing.note != nil, "Asking for a missing model should say so")

    func described(_ choice: CaptionSpeechEngineChoice, chinese: Bool, installed: Bool) -> (text: String, offersDownload: Bool) {
        CaptionSpeechEngineSelector.description(choice: choice, scriptHasChinese: chinese, englishModelInstalled: installed)
    }
    try expect(described(.automatic, chinese: false, installed: true).text == "English model: Parakeet v2", "The export options should name the English model")
    try expect(described(.automatic, chinese: false, installed: false).offersDownload, "A missing model should be offered")
    try expect(!described(.builtIn, chinese: false, installed: false).offersDownload, "Choosing Built-in should not be nagged")
    try expect(!described(.automatic, chinese: true, installed: false).offersDownload, "A Chinese script cannot use the English model")

    try expect(CaptionSpeechEngineChoice.stored(nil) == .automatic, "Nothing chosen should be Automatic")
    try expect(CaptionSpeechEngineChoice.stored("builtIn") == .builtIn, "The choice in Settings should be read back")
    try expect(CaptionSpeechEngineChoice.stored("something later") == .automatic, "An unknown choice should be Automatic")
}

func testCaptionSpeechChunker() throws {
    func voice(_ intervals: [ClosedRange<Double>], duration: Double) -> CaptionVoiceActivity {
        CaptionVoiceActivity(intervals: intervals, duration: duration)
    }
    func close(_ chunks: [ClosedRange<Double>], _ expected: [ClosedRange<Double>]) -> Bool {
        chunks.count == expected.count && zip(chunks, expected).allSatisfy {
            abs($0.lowerBound - $1.lowerBound) < 0.001 && abs($0.upperBound - $1.upperBound) < 0.001
        }
    }

    let short = CaptionSpeechChunker.chunks(voice: voice([1...4, 5...9, 12...18], duration: 20))
    try expect(close(short, [0.7...18.3]), "Sound within 20 s should be one piece, got \(short)")

    // The test take: the cuts fall in its longest pauses.
    let take = CaptionSpeechChunker.chunks(
        voice: voice(CaptionTimingFixture.voice, duration: CaptionTimingFixture.duration)
    )
    try expect(close(take, [0...13.86, 14.30...31.99, 35.18...40.81]), "The take should split at its longest pauses, got \(take)")
    try expect(take.allSatisfy { $0.upperBound - $0.lowerBound <= 20.6 }, "No piece should run much past 20 s")

    let crowded = CaptionSpeechChunker.chunks(voice: voice([0...15, 15.2...30], duration: 30))
    try expect(close(crowded, [0...15.1, 15.1...30]), "Padding should stop half way across a pause, got \(crowded)")

    let noise = CaptionSpeechChunker.chunks(voice: voice([1...15, 30...30.2], duration: 40))
    try expect(close(noise, [0.7...15.3]), "A lone blip should not be decoded, got \(noise)")
    try expect(CaptionSpeechChunker.chunks(voice: voice([], duration: 10)).isEmpty, "Silence should give no pieces")

    var asked: [ClosedRange<Double>] = []
    let unbroken = CaptionSpeechChunker.chunks(voice: voice([0...50], duration: 50)) { range in
        asked.append(range)
        return 22
    }
    try expect(asked.count == 1 && abs(asked[0].lowerBound - 50.0 / 3) < 0.001, "The cut should be sought in the middle third")
    try expect(close(unbroken, [0...22, 22...50]), "Sound with no pause should be cut once, where it is quietest, got \(unbroken)")

    var samples = [Float](repeating: 0.5, count: 16_000)
    for index in 8_000..<8_160 { samples[index] = 0 }
    let quiet = CaptionSpeechChunker.quietestTime(in: samples, range: 0.2...0.9)
    try expect(abs(quiet - 0.505) < 0.001, "The quietest 10 ms should be found, got \(quiet)")
}

func testCaptionTokenWords() throws {
    func token(_ text: String, _ start: Double, _ duration: Double = 0.1, _ logProbability: Double = 0) -> CaptionTimedToken {
        CaptionTimedToken(text: text, start: start, duration: duration, logProbability: logProbability)
    }

    let contraction = CaptionTokenWords.words(from: [token(" we", 1), token("'", 1.1), token("re", 1.2)])
    try expect(contraction.map(\.text) == ["we're"] && contraction[0].key == "were", "Tokens without a space should join the word, got \(contraction.map(\.text))")
    try expect(contraction[0].start == 1 && abs(contraction[0].end - 1.3) < 1e-9, "A word should run from its first token to the end of its last")

    let stop = CaptionTokenWords.words(from: [token("▁happen", 2, 0.3), token(".", 2.8, 0.4)])
    try expect(stop.map(\.text) == ["happen."] && abs(stop[0].end - 2.3) < 1e-9, "Punctuation should join the text but not the time, got \(stop)")

    // Digits carry no space of their own: it comes just before them.
    let numbers = CaptionTokenWords.words(from: [
        token(" by", 1), token(" ", 1.2), token("5", 1.2), token("0", 1.3), token("%", 1.4),
        token(" or", 1.6), token(" ", 1.8), token("$", 1.8), token("3", 1.9)
    ])
    try expect(numbers.map(\.text) == ["by", "50%", "or", "$3"], "A number should be a word of its own, got \(numbers.map(\.text))")
    try expect(numbers[1].start == 1.2, "It should start with its first digit")

    let instant = CaptionTokenWords.words(from: [token(" so", 1, 0), token(" on", 1.4, 0)])
    try expect(instant[0].end == 1.4 && abs(instant[1].end - 1.48) < 1e-9, "A token with no length should run to the next one, or briefly")

    let unsure = CaptionTokenWords.words(from: [token(" hel", 0, 0.1, 0), token("lo", 0.1, 0.1, -0.693), token(".", 0.2, 0.1, -9)])
    try expect(abs((unsure[0].confidence ?? 0) - 0.707) < 0.001, "Confidence should come from the letters alone, got \(unsure[0].confidence ?? -1)")

    let sentences = CaptionTokenWords.words(from: [
        token(" Yes", 0), token(".", 0.1), token(" Then", 1), token(",", 1.1), token(" We", 2), token(" went", 3), token("?", 3.1), token(" no", 4)
    ])
    try expect(sentences.map(\.startsSentence) == [true, true, false, false, false], "Only a capital at the start of a sentence should be marked, got \(sentences.map(\.startsSentence))")

    let pieces = CaptionTokenWords.words(fromPieces: [
        [token(" One", 0), token(" two", 0.5)],
        [token(".", 5), token("Three", 5.2)]
    ])
    try expect(pieces.map(\.text) == ["One", "two", "Three"], "A new piece should start a new word, and punctuation there make none, got \(pieces.map(\.text))")
    try expect(!pieces[2].startsSentence, "A piece boundary alone should not start a sentence")

    let money = CaptionTokenWords.words(from: [token(" paid", 0), token(" £", 0.5), token("50", 0.6), token("%", 0.7)])
    try expect(money.map(\.text) == ["paid", "£50%"], "A symbol should stay with its number, got \(money.map(\.text))")
}

private func timed(_ start: Double?, _ end: Double) -> CaptionSpokenWord {
    CaptionSpokenWord(text: "word", key: "word", isCJK: false, end: end, start: start)
}

func testCaptionWordTimingOnTake() throws {
    let fixture = CaptionTimingFixture.words
    var words = fixture.map { timed($0.start, $0.end) }

    func errors(_ words: [CaptionSpokenWord]) -> (starts: [Double], ends: [Double]) {
        var starts: [Double] = []
        var ends: [Double] = []
        for (word, reference) in zip(words, fixture) {
            if let start = reference.referenceStart { starts.append(abs((word.start ?? 0) - start)) }
            if let end = reference.referenceEnd { ends.append(abs(word.end - end)) }
        }
        return (starts, ends)
    }
    func share(within limit: Double, of errors: [Double]) -> Double {
        Double(errors.filter { $0 <= limit }.count) / Double(errors.count)
    }

    try expect((errors(words).ends.max() ?? 0) > 0.3, "As the model timed them, some words run well past the sound")

    CaptionWordTiming.fit(&words, voice: CaptionVoiceActivity(
        intervals: CaptionTimingFixture.voice,
        duration: CaptionTimingFixture.duration
    ))
    let fitted = errors(words)
    try expect(share(within: 0.1, of: fitted.starts) >= 0.88, "Most starts should be within 0.1 s, got \(share(within: 0.1, of: fitted.starts))")
    try expect(share(within: 0.1, of: fitted.ends) >= 0.82, "Most ends should be within 0.1 s, got \(share(within: 0.1, of: fitted.ends))")
    try expect((fitted.starts + fitted.ends).max()! <= 0.25, "No word should be far out, got \((fitted.starts + fitted.ends).max()!)")
    try expect(zip(words, words.dropFirst()).allSatisfy { $0.end <= $1.end }, "Fitted words should stay in order")
}

func testCaptionWordTiming() throws {
    let voice = CaptionVoiceActivity(intervals: [1...2, 4...5], duration: 6)

    var stray = [timed(1.2, 1.5), timed(2.3, 2.6)]
    CaptionWordTiming.fit(&stray, voice: voice)
    try expect(stray[0].start == 1.2 && stray[0].end == 1.5, "A word inside its sound should not move")
    try expect(abs(stray[1].end - 2) < 1e-9 && stray[1].start! >= 1 && stray[1].start! < 2, "A word wholly in the silence after a phrase should be pulled back to it, got \(stray[1])")

    var early = [timed(3.7, 4.2)]
    CaptionWordTiming.fit(&early, voice: voice)
    try expect(early[0].start == 4 && early[0].end >= 4.04, "A word starting before its sound should be moved in")

    var everywhere = [timed(5.5, 7)]
    CaptionWordTiming.fit(&everywhere, voice: .everything(duration: 6))
    try expect(everywhere[0].start == 5.5 && everywhere[0].end == 7, "Sound everywhere should move nothing")

    var untimed = [timed(nil, 3)]
    CaptionWordTiming.fit(&untimed, voice: voice)
    try expect(untimed[0].start == nil && untimed[0].end == 3, "A word with no measured start should be left alone")
}

func testCaptionParakeetModelLookup() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("LecternSpeechModel-\(UUID().uuidString)")
    defer { try? fileManager.removeItem(at: root) }
    let files = [
        CaptionSpeechModelFile(name: "model.onnx", byteCount: 3, sha256: ""),
        CaptionSpeechModelFile(name: "tokens.txt", byteCount: 2, sha256: "")
    ]

    let short = root.appendingPathComponent("short")
    let whole = root.appendingPathComponent("whole")
    let linked = root.appendingPathComponent("linked")
    for directory in [short, whole] {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("ok".utf8).write(to: directory.appendingPathComponent("tokens.txt"))
    }
    try Data("ab".utf8).write(to: short.appendingPathComponent("model.onnx"))
    try Data("abc".utf8).write(to: whole.appendingPathComponent("model.onnx"))
    try fileManager.createSymbolicLink(at: linked, withDestinationURL: whole)

    let absent = root.appendingPathComponent("absent")
    func found(_ directories: [URL]) -> String? {
        CaptionParakeetModel.installedDirectory(in: directories, files: files)?.lastPathComponent
    }
    try expect(found([absent, short]) == nil, "A missing folder or a short file should not count as installed")
    try expect(found([short, whole]) == "whole", "The first complete folder should be used")
    try expect(found([linked]) == "linked", "A folder linked from elsewhere should count")
    try expect(
        CaptionParakeetModel.searchDirectories.first?.path.hasSuffix("Application Support/Lectern/SpeechModels/parakeet-tdt-0.6b-v2-int8") == true,
        "The model should be looked for in Application Support first"
    )
}

func testCaptionMeasuredStarts() throws {
    func spoken(_ text: String, _ start: Double?, _ end: Double) -> CaptionSpokenWord {
        CaptionSpokenWord(text: text, key: CaptionText.key(for: text), isCJK: false, end: end, start: start)
    }
    let voice = CaptionVoiceActivity(intervals: [1...2, 3...4], duration: 5)
    let words = CaptionAligner.captionWords(
        spoken: [spoken("Morning,", 1.1, 1.5), spoken("all.", 1.4, 1.9), spoken("Welcome", 3.2, 3.9)],
        script: [],
        voice: voice,
        options: CaptionAligner.Options(engine: .parakeetV2)
    )
    try expect(words.map(\.start) == [1.1, 1.5, 3.2], "Measured starts should stand, without overlapping, got \(words.map(\.start))")
    try expect(words[0].endsClause && words[1].endsSentence && !words[2].endsClause, "The model's punctuation should shape the captions")

    let options = CaptionAligner.Options(engine: .paraformer)
    try expect(options == CaptionAligner.Options(), "The built-in model should keep the defaults")
}
