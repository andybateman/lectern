//
//  CaptionPlacementTests.swift
//  Lectern
//
//  Caption position and size: that the defaults are what build 0.30 made, that
//  captions and the name caption never meet in any shape, place or size, and
//  that the choice is remembered with the export.
//

import CoreGraphics
import Foundation

private let shapes: [CGSize] = [
    CGSize(width: 1920, height: 1080), CGSize(width: 1280, height: 720), CGSize(width: 3840, height: 2160),
    CGSize(width: 1080, height: 1080), CGSize(width: 720, height: 720),
    CGSize(width: 1080, height: 1920), CGSize(width: 720, height: 1280)
]

/// What build 0.30 gave for the default place and size, read from that build.
private struct Build30 {
    var size: CGSize
    /// The bottom and height of the caption zone.
    var bottom: Double
    var zoneHeight: Double
    /// The name caption's panel: its left edge, its bottom with captions and
    /// without, and its tallest height.
    var panelX: Double
    var panelWith: Double
    var panelWithout: Double
    var panelHeight: Double
    var font: Double
    var line: Double
    var boxLimit: Double
}

private let build30: [Build30] = [
    Build30(size: CGSize(width: 1920, height: 1080), bottom: 54, zoneHeight: 164, panelX: 96, panelWith: 240, panelWithout: 86,
            panelHeight: 182, font: 48, line: 1008, boxLimit: 1805),
    Build30(size: CGSize(width: 1280, height: 720), bottom: 36, zoneHeight: 109, panelX: 64, panelWith: 159, panelWithout: 58,
            panelHeight: 121, font: 32, line: 672, boxLimit: 1203),
    Build30(size: CGSize(width: 3840, height: 2160), bottom: 108, zoneHeight: 323, panelX: 192, panelWith: 474, panelWithout: 173,
            panelHeight: 363, font: 95, line: 1995, boxLimit: 3610),
    Build30(size: CGSize(width: 1080, height: 1080), bottom: 65, zoneHeight: 164, panelX: 65, panelWith: 251, panelWithout: 86,
            panelHeight: 190, font: 48, line: 870.8, boxLimit: 1015),
    Build30(size: CGSize(width: 1080, height: 1920), bottom: 269, zoneHeight: 164, panelX: 76, panelWith: 471, panelWithout: 307,
            panelHeight: 202, font: 48, line: 849.2, boxLimit: 1015),
    Build30(size: CGSize(width: 720, height: 1280), bottom: 179, zoneHeight: 109, panelX: 50, panelWith: 314, panelWithout: 205,
            panelHeight: 135, font: 32, line: 566.8, boxLimit: 677)
]

func testCaptionDefaultsAreBuild30() throws {
    for old in build30 {
        let (size, bottom) = (old.size, old.bottom)
        let with = ExportOverlayLayout(frameSize: size, captionsEnabled: true)
        let without = ExportOverlayLayout(frameSize: size, captionsEnabled: false)
        try expect(
            with.captionBottomMargin == bottom
                && with.captionZone == CGRect(x: 0, y: bottom, width: size.width, height: old.zoneHeight),
            "The caption zone is as it was for \(size)"
        )
        try expect(
            with.lowerThirdOrigin == CGPoint(x: old.panelX, y: old.panelWith)
                && without.lowerThirdOrigin == CGPoint(x: old.panelX, y: old.panelWithout),
            "The name caption is where it was for \(size)"
        )
        try expect(with.lowerThirdMaxHeight == old.panelHeight, "The panel is as tall as it was for \(size)")
        let style = CaptionStyle(videoSize: size)
        try expect(
            style.fontSize == old.font && abs(style.maxLineWidth - old.line) < 0.001 && style.maxBoxWidth == old.boxLimit
                && style.bottomMargin == bottom && style.placement == .lower,
            "The caption style is as it was for \(size)"
        )
        // A box drawn lower hangs from the bottom of the zone whatever its height.
        try expect(
            style.boxOriginY(forBoxHeight: 60) == bottom && style.boxOriginY(forBoxHeight: 120) == bottom,
            "A lower caption sits on the same line whatever its height"
        )
        // The choices spelt out give the same as leaving them out.
        let spelt = ExportOverlayLayout(frameSize: size, captionsEnabled: true, captionPlacement: .lower, captionSize: .medium)
        try expect(spelt == with, "Lower and medium are the defaults")
    }
    let defaults = RecordingExportSettings.default
    try expect(defaults.captionPlacement == .lower && defaults.captionSize == .medium, "The settings default to lower and medium")
}

/// In every shape, place and size the captions and the name caption stay inside
/// the frame and never overlap, with and without captions switched on.
func testCaptionPlacementNeverMeetsTheNameCaption() throws {
    for size in shapes {
        let frame = CGRect(origin: .zero, size: size)
        for placement in CaptionPlacement.allCases {
            for captionSize in CaptionSize.allCases {
                let layout = ExportOverlayLayout(
                    frameSize: size,
                    captionsEnabled: true,
                    captionPlacement: placement,
                    captionSize: captionSize
                )
                let label = "\(Int(size.width))x\(Int(size.height)) \(placement) \(captionSize)"
                try expect(frame.contains(layout.captionZone), "The caption zone is inside the frame at \(label)")
                try expect(frame.contains(layout.lowerThirdMaxBox), "The name caption is inside the frame at \(label): \(layout.lowerThirdMaxBox)")
                try expect(
                    !layout.lowerThirdMaxBox.intersects(layout.captionZone),
                    "The name caption clears the captions at \(label): \(layout.lowerThirdMaxBox) and \(layout.captionZone)"
                )
                // Not only clear: with a little room between them.
                let gap = layout.lowerThirdMaxBox.minY >= layout.captionZone.maxY || layout.lowerThirdMaxBox.maxY <= layout.captionZone.minY
                try expect(gap, "The name caption is wholly above or below the captions at \(label)")

                // Where captions are not shown the place is not looked at.
                let bare = ExportOverlayLayout(frameSize: size, captionsEnabled: false, captionPlacement: placement, captionSize: captionSize)
                let plain = ExportOverlayLayout(frameSize: size, captionsEnabled: false)
                try expect(bare.lowerThirdOrigin == plain.lowerThirdOrigin, "Without captions the name caption does not move at \(label)")
            }
        }
    }
}

/// The caption box the renderer draws, for two of the longest lines allowed,
/// lies inside the zone the layout keeps for it, at every place and size.
func testCaptionBoxStaysInItsZone() throws {
    for size in shapes {
        for placement in CaptionPlacement.allCases {
            for captionSize in CaptionSize.allCases {
                let label = "\(Int(size.width))x\(Int(size.height)) \(placement) \(captionSize)"
                let layout = ExportOverlayLayout(frameSize: size, captionsEnabled: true, captionPlacement: placement, captionSize: captionSize)
                let style = CaptionStyle(videoSize: size, placement: placement, size: captionSize)
                let renderer = CaptionTextRenderer(style: style)
                var line = ""
                while renderer.width(of: line + "m") <= style.maxLineWidth { line += "m" }
                for lines in [[line], [line, line]] {
                    guard let image = renderer.image(for: CaptionCue(start: 0, end: 1, lines: lines)) else {
                        throw TestFailure.failed("The caption box should draw at \(label)")
                    }
                    let scale = min(1, style.maxBoxWidth / Double(image.width))
                    let height = (Double(image.height) * scale).rounded()
                    let y = style.boxOriginY(forBoxHeight: height).rounded()
                    try expect(
                        y >= layout.captionZone.minY - 0.5 && y + height <= layout.captionZone.maxY + 0.5,
                        "A \(lines.count) line caption is inside the zone at \(label): \(y) to \(y + height) in \(layout.captionZone)"
                    )
                }
            }
        }
    }
}

func testCaptionPlacementPutsCaptionsWhereChosen() throws {
    for size in shapes {
        let height = Double(size.height)
        let lower = ExportOverlayLayout(frameSize: size, captionsEnabled: true, captionPlacement: .lower)
        let middle = ExportOverlayLayout(frameSize: size, captionsEnabled: true, captionPlacement: .middle)
        let upper = ExportOverlayLayout(frameSize: size, captionsEnabled: true, captionPlacement: .upper)
        try expect(lower.captionZone.midY < middle.captionZone.midY, "Middle is above lower at \(size)")
        try expect(middle.captionZone.midY < upper.captionZone.midY, "Upper is above middle at \(size)")
        try expect(abs(middle.captionZone.midY - height / 2) <= 1, "Middle is in the middle at \(size)")
        try expect(upper.captionZone.midY > height / 2, "Upper is in the top half at \(size)")
    }
    // A tall frame keeps captions off the top, where a phone draws its own controls.
    let tall = ExportOverlayLayout(frameSize: CGSize(width: 1080, height: 1920), captionsEnabled: true, captionPlacement: .upper)
    try expect(1920 - tall.captionZone.maxY >= 1920 * 0.12 - 1, "Upper captions in a tall frame leave room at the top")

    // Larger text takes a taller zone and a bigger font; the middle size is the old one.
    let hd = CGSize(width: 1920, height: 1080)
    let small = CaptionStyle(videoSize: hd, size: .small)
    let medium = CaptionStyle(videoSize: hd, size: .medium)
    let large = CaptionStyle(videoSize: hd, size: .large)
    try expect(small.fontSize < medium.fontSize && medium.fontSize < large.fontSize, "Sizes run small, medium, large")
    try expect(small.zoneHeight < medium.zoneHeight && medium.zoneHeight < large.zoneHeight, "The zone follows the size")
    try expect(medium.fontSize == 48, "Medium is the font size it was")
}

/// A larger size breaks lines in fewer characters, so the captions drawn and
/// the .srt are made at the same size.
func testCaptionSizeChangesTheLineBreaks() throws {
    let words = "This is a longer caption that has quite a few words in it, so that it needs more than one line to hold it at a large size."
        .split(separator: " ").enumerated().map { index, word in
            CaptionWord(text: String(word), isCJK: false, start: Double(index) * 0.3, end: Double(index) * 0.3 + 0.25, endsClause: false)
        }
    let size = CGSize(width: 1080, height: 1920)
    // As CaptionBurnInRenderer.cues makes them.
    func cues(_ captionSize: CaptionSize?) -> [CaptionCue] {
        let style = captionSize.map { CaptionStyle(videoSize: size, size: $0) } ?? CaptionStyle(videoSize: size)
        var builder = CaptionCueBuilder(maxLineWidth: style.maxLineWidth, measure: CaptionTextRenderer(style: style).width(of:))
        builder.mediaDuration = 60
        return builder.cues(from: words)
    }
    try expect(cues(nil) == cues(.medium), "Leaving the size out is medium")
    try expect(cues(.large).count >= cues(.small).count, "Larger text does not make fewer captions")
    for captionSize in CaptionSize.allCases {
        let style = CaptionStyle(videoSize: size, size: captionSize)
        let renderer = CaptionTextRenderer(style: style)
        for cue in cues(captionSize) {
            try expect(cue.lines.count <= 2, "At most two lines at \(captionSize)")
            for line in cue.lines {
                try expect(renderer.width(of: line) <= style.maxLineWidth + 0.5, "A line fits at \(captionSize): \(line)")
            }
        }
    }
}

func testCaptionPlacementIsRemembered() throws {
    for placement in CaptionPlacement.allCases {
        for size in CaptionSize.allCases {
            var settings = RecordingExportSettings.default
            settings.captionsEnabled = true
            settings.captionPlacement = placement
            settings.captionSize = size
            let decoded = try JSONDecoder().decode(RecordingExportSettings.self, from: JSONEncoder().encode(settings))
            try expect(decoded.captionPlacement == placement && decoded.captionSize == size, "\(placement) \(size) is remembered")
        }
    }
    let older = try JSONDecoder().decode(RecordingExportSettings.self, from: Data(#"{"captionsEnabled": true, "captionAppearance": "chip"}"#.utf8))
    try expect(older.captionPlacement == .lower && older.captionSize == .medium, "An older record has the old place and size")
    try expect(older.captionAppearance == .chip, "And keeps its look")
    let unknown = try JSONDecoder().decode(
        RecordingExportSettings.self,
        from: Data(#"{"captionPlacement": "diagonal", "captionSize": "huge"}"#.utf8)
    )
    try expect(unknown.captionPlacement == .lower && unknown.captionSize == .medium, "Choices this build does not know are the usual ones")

    var base = RecordingExportSettings.default
    base.captionPlacement = .upper
    base.captionSize = .large
    base.presetID = RecordingExportPreset.teamsReady.id
    let applied = base.applyingPreset()
    try expect(applied.captionPlacement == .upper && applied.captionSize == .large, "A preset leaves the place and size alone")

    // They travel in the export history record, so Re-export repeats them.
    var record = RecordingExportRecord(settings: base, cuts: [], appBuild: "31")
    record.settings.captionPlacement = .middle
    let decoded = try JSONDecoder().decode(RecordingExportRecord.self, from: JSONEncoder().encode(record))
    try expect(decoded.settings.captionPlacement == .middle && decoded.settings.captionSize == .large, "The history keeps them")
}
