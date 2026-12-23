//
//  CaptionAppearanceTests.swift
//  Lectern
//
//  Caption looks: where each word sits in its caption, that no look changes the
//  layout or the files, and what each look draws.
//

import CoreGraphics
import Foundation

private let hdSize = CGSize(width: 1920, height: 1080)

private func spoken(_ text: String, _ start: Double, _ end: Double, clause: Bool = false) -> CaptionWord {
    CaptionWord(text: text, isCJK: false, start: start, end: end, endsClause: clause)
}

/// Words said at a steady pace, with punctuation kept on the word.
private func sentence(_ text: String, from start: Double = 0, pace: Double = 0.4) -> [CaptionWord] {
    text.split(separator: " ").enumerated().map { index, word in
        let begin = start + Double(index) * pace
        return spoken(String(word), begin, begin + pace * 0.9, clause: word.hasSuffix(",") || word.hasSuffix("."))
    }
}

private func cues(for words: [CaptionWord], size: CGSize = hdSize) -> [CaptionCue] {
    // As CaptionBurnInRenderer.cues makes them.
    let style = CaptionStyle(videoSize: size)
    var builder = CaptionCueBuilder(maxLineWidth: style.maxLineWidth, measure: CaptionTextRenderer(style: style).width(of:))
    builder.mediaDuration = 60
    return builder.cues(from: words)
}

private func text(of word: CaptionCueWord, in cue: CaptionCue) -> String {
    (cue.lines[word.line] as NSString).substring(with: NSRange(location: word.location, length: word.length))
}

/// Straight pixel values of an image, bottom row last, as red, green, blue, alpha.
private struct Pixels {
    var width: Int
    var height: Int
    var data: [UInt8]
}

private func pixels(_ image: CGImage) -> Pixels {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    data.withUnsafeMutableBytes { buffer in
        let context = CGContext(
            data: buffer.baseAddress,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CaptionTextRenderer.colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return Pixels(width: image.width, height: image.height, data: data)
}

func testCaptionCueWordsSitInTheirLines() throws {
    let long = "So here is the thing about captions, which is that every word on screen should be easy to follow, "
        + "and nothing should jump about while somebody is speaking."
    let made = cues(for: sentence(long))
    try expect(made.count >= 2, "Long speech makes several captions: \(made.count)")
    var twoLines = false
    for cue in made {
        try expect(!cue.words.isEmpty, "Every caption has its words")
        twoLines = twoLines || cue.lines.count == 2
        let rebuilt = cue.lines.indices.map { line in
            cue.words.filter { $0.line == line }.map { text(of: $0, in: cue) }.joined(separator: " ")
        }
        try expect(rebuilt == cue.lines, "The words make up the lines: \(rebuilt) and \(cue.lines)")
        try expect(zip(cue.words, cue.words.dropFirst()).allSatisfy { $0.start <= $1.start }, "In the order said")
        try expect(cue.words.first.map { $0.start >= cue.start - 0.001 } ?? false, "Starts with the caption")
    }
    try expect(twoLines, "At least one caption has two lines")

    // Punctuation stays with its word, and a word is where it was said.
    let short = cues(for: sentence("Hello, world."))
    try expect(short.count == 1 && short[0].lines == ["Hello, world."], "One line: \(short)")
    try expect(short[0].words.map { text(of: $0, in: short[0]) } == ["Hello,", "world."], "Whole words")
    try expect(short[0].words.map(\.start) == [0, 0.4], "At their times")

    // No space between Chinese characters, so the places still add up.
    let chinese = [
        CaptionWord(text: "你", isCJK: true, start: 0, end: 0.2),
        CaptionWord(text: "好", isCJK: true, start: 0.2, end: 0.4),
        CaptionWord(text: "Lectern", isCJK: false, start: 0.4, end: 0.9)
    ]
    let mixed = cues(for: chinese)
    try expect(mixed.count == 1 && mixed[0].words.count == 3, "Three words")
    try expect(mixed[0].words.map { text(of: $0, in: mixed[0]) } == ["你", "好", "Lectern"], "Where the spacing rule puts them: \(mixed[0])")

    // A word too long for two lines still has a place.
    let huge = cues(for: [spoken(String(repeating: "m", count: 120), 0, 1)])
    try expect(huge.count == 1 && huge[0].words.count == 1 && text(of: huge[0].words[0], in: huge[0]).count == 120, "A single huge word")
    try expect(cues(for: []).isEmpty, "No words, no captions")
}

func testCaptionActiveWord() throws {
    let cue = cues(for: sentence("one two three four"))[0]
    try expect(cue.activeWordIndex(at: -1) == 0, "The first before any has begun")
    try expect(cue.activeWordIndex(at: 0.0) == 0 && cue.activeWordIndex(at: 0.39) == 0, "The first while it is said")
    try expect(cue.activeWordIndex(at: 0.4) == 1 && cue.activeWordIndex(at: 0.9) == 2, "Then each in turn")
    try expect(cue.activeWordIndex(at: 99) == 3, "The last stays until the caption goes")
    try expect(CaptionCue(start: 0, end: 1, lines: ["no times"]).activeWordIndex(at: 0.5) == nil, "No word times, no word")
}

func testCaptionAppearanceDoesNotChangeTheLayout() throws {
    for size in [hdSize, CGSize(width: 1080, height: 1920), CGSize(width: 1080, height: 1080)] {
        let standard = CaptionStyle(videoSize: size)
        for appearance in CaptionAppearance.allCases {
            let style = CaptionStyle(videoSize: size, appearance: appearance)
            try expect(
                style.fontSize == standard.fontSize && style.maxLineWidth == standard.maxLineWidth
                    && style.bottomMargin == standard.bottomMargin && style.lineSpacing == standard.lineSpacing
                    && style.horizontalPadding == standard.horizontalPadding && style.verticalPadding == standard.verticalPadding
                    && style.maxBoxWidth == standard.maxBoxWidth,
                "\(appearance) keeps the size and place of the standard look at \(size)"
            )
        }
    }
    // The same boxes, to the pixel, so the zone kept for captions holds.
    let cue = cues(for: sentence("A caption that is long enough to take two lines when it is drawn at this size, easily."))[0]
    let sizes = try CaptionAppearance.allCases.map { appearance -> [Int] in
        let renderer = CaptionTextRenderer(style: CaptionStyle(videoSize: hdSize, appearance: appearance))
        let images = try (0..<cue.words.count).map { index -> CGImage in
            guard let image = renderer.image(for: cue, activeWord: index) else { throw TestFailure.failed("Draws") }
            return image
        }
        return images.flatMap { [$0.width, $0.height] }
    }
    try expect(Set(sizes.map { $0 }).count == 1, "Every look and every word makes the same size of box")

    // The files are the same: they come from the cues, which do not know the look.
    let plain = cue
    var withoutWords = cue
    withoutWords.words = []
    try expect(CaptionSRT.string(from: [plain]) == CaptionSRT.string(from: [withoutWords]), "SubRip is the same")
    try expect(CaptionVTT.string(from: [plain]) == CaptionVTT.string(from: [withoutWords]), "WebVTT is the same")
}

func testCaptionAppearanceDrawing() throws {
    let cue = cues(for: sentence("Look at this word, then the next."))[0]
    func draw(_ appearance: CaptionAppearance, word: Int?) throws -> Pixels {
        let renderer = CaptionTextRenderer(style: CaptionStyle(videoSize: hdSize, appearance: appearance))
        guard let image = renderer.image(for: cue, activeWord: word) else { throw TestFailure.failed("Draws") }
        return pixels(image)
    }
    func alpha(_ image: Pixels, x: Int, y: Int) -> Int {
        Int(image.data[(y * image.width + x) * 4 + 3])
    }
    func coralCount(_ image: Pixels) -> Int {
        // The same test as one long expression, in steps: Xcode 26.6 gives up
        // type-checking the long form.
        let data = image.data
        var count = 0
        for index in stride(from: 0, to: data.count, by: 4) {
            let red = Int(data[index])
            let green = Int(data[index + 1])
            let blue = Int(data[index + 2])
            let nearCoral = abs(red - 234) < 40 && abs(green - 104) < 40 && abs(blue - 82) < 40
            if nearCoral, data[index + 3] > 200 { count += 1 }
        }
        return count
    }
    func yellowCount(_ image: Pixels) -> Int {
        stride(from: 0, to: image.data.count, by: 4).filter {
            image.data[$0] > 230 && image.data[$0 + 1] > 190 && image.data[$0 + 2] < 130 && image.data[$0 + 3] > 200
        }.count
    }

    // Standard is as it was: the active word makes no difference.
    let standardA = try draw(.standard, word: 0)
    let standardB = try draw(.standard, word: 2)
    let standardNone = try draw(.standard, word: nil)
    try expect(standardA.data == standardB.data && standardA.data == standardNone.data, "Standard ignores the word")
    try expect(alpha(standardA, x: standardA.width / 2, y: 2) > 100, "Standard has its box (alpha \(alpha(standardA, x: standardA.width / 2, y: 2)))")
    try expect(coralCount(standardA) == 0 && yellowCount(standardA) == 0, "And no colour")

    // Highlight: coral on the word, and it moves with the word.
    let first = try draw(.highlight, word: 0)
    let third = try draw(.highlight, word: 2)
    let none = try draw(.highlight, word: nil)
    try expect(coralCount(first) > 50 && coralCount(third) > 50, "The word is coral: \(coralCount(first)), \(coralCount(third))")
    try expect(first.data != third.data, "A different word, a different picture")
    try expect(coralCount(none) == 0, "Nothing is picked out with no word")
    try expect(first.width == standardA.width && first.height == standardA.height, "The same box")

    // Word chip: a solid patch of coral behind the word.
    let chip = try draw(.chip, word: 1)
    try expect(coralCount(chip) > coralCount(first) * 3 / 2, "A chip is more coral than a coloured word: \(coralCount(chip)) and \(coralCount(first))")
    try expect(alpha(chip, x: chip.width / 2, y: 2) > alpha(standardA, x: standardA.width / 2, y: 2), "A darker box")

    // Outline: no box at all, yellow word, outline in black.
    let outline = try draw(.outline, word: 1)
    try expect(alpha(outline, x: 1, y: 1) == 0 && alpha(outline, x: outline.width - 2, y: outline.height - 2) == 0, "No box at the corners")
    try expect(yellowCount(outline) > 50, "A yellow word: \(yellowCount(outline))")
    let blackInk = stride(from: 0, to: outline.data.count, by: 4).filter { outline.data[$0] < 30 && outline.data[$0 + 3] > 200 }.count
    try expect(blackInk > 100, "With an outline: \(blackInk)")
}

func testCaptionAppearanceIsRemembered() throws {
    func roundTrip(_ appearance: CaptionAppearance) throws -> RecordingExportSettings {
        var settings = RecordingExportSettings.default
        settings.captionAppearance = appearance
        settings.captionsEnabled = true
        return try JSONDecoder().decode(RecordingExportSettings.self, from: JSONEncoder().encode(settings))
    }
    for appearance in CaptionAppearance.allCases {
        let decoded = try roundTrip(appearance)
        try expect(decoded.captionAppearance == appearance && decoded.captionsEnabled, "\(appearance) is remembered")
    }
    let older = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(#"{"captionsEnabled": true}"#.utf8))
    try expect(older.captionAppearance == .standard, "An older record has the standard look")
    let unknown = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(#"{"captionAppearance": "neon"}"#.utf8))
    try expect(unknown.captionAppearance == .standard, "A look this build does not know is the standard one")
    try expect(RecordingExportSettings.default.captionAppearance == .standard, "Standard by default")
    var base = RecordingExportSettings.default
    base.captionAppearance = .chip
    base.presetID = RecordingExportPreset.teamsReady.id
    try expect(base.applyingPreset().captionAppearance == .chip, "A preset leaves the look alone")
}
