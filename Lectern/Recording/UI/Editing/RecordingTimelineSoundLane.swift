import SwiftUI

/// The waveform of what the edit keeps, with its pauses shaded, under the cut
/// track. It is drawn in tiles so that only what can be seen is worked out, and
/// is left alone while the playhead moves. Clicks are taken by
/// `RecordingTimelineScrubTrackingView`.
struct RecordingTimelineSoundLane: View, Equatable {
    /// Nil until the take has been listened to, or if it has no sound.
    let levels: RecordingEditSound.Levels?
    let pieces: [RecordingEditTimeMap.Piece]
    let bands: [RecordingPauseBand]
    let width: CGFloat
    let pixelsPerSecond: CGFloat
    let height: CGFloat

    private static let tileWidth: CGFloat = 512
    private static let barPitch: CGFloat = 2

    var body: some View {
        LazyHStack(spacing: 0) {
            ForEach(0..<max(1, Int((width / Self.tileWidth).rounded(.up))), id: \.self) { index in
                let start = CGFloat(index) * Self.tileWidth
                tile(from: start)
                    .frame(width: max(0, min(Self.tileWidth, width - start)), height: height)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .background(Color.primary.opacity(0.02))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.secondary.opacity(0.14))
                .frame(height: 1)
        }
    }

    private func tile(from tileX: CGFloat) -> some View {
        Canvas { context, size in
            let from = Double(tileX / pixelsPerSecond)
            let to = Double((tileX + size.width) / pixelsPerSecond)

            for band in bands where band.outputEnd > from && band.outputStart < to {
                let x = CGFloat(band.outputStart) * pixelsPerSecond - tileX
                let rect = CGRect(x: x, y: 2, width: CGFloat(band.length) * pixelsPerSecond, height: size.height - 4)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 3),
                    with: .color(Color.teal.opacity(0.24))
                )
                context.stroke(
                    Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3),
                    with: .color(Color.teal.opacity(0.65)),
                    lineWidth: 1
                )
            }

            guard let levels else { return }
            var bars = Path()
            let middle = size.height / 2
            var index = pieces.firstIndex { $0.outputEnd > from } ?? pieces.count
            // Bars sit on a grid of the whole lane, so tiles meet cleanly.
            var x = (tileX / Self.barPitch).rounded(.up) * Self.barPitch - tileX

            while x < size.width {
                let start = Double((x + tileX) / pixelsPerSecond)
                let end = Double((x + tileX + Self.barPitch) / pixelsPerSecond)
                while index < pieces.count, pieces[index].outputEnd <= start {
                    index += 1
                }
                guard index < pieces.count else { break }

                let piece = pieces[index]
                let source = piece.sourceStart + max(0, start - piece.outputStart) - levels.audioStart
                let sourceEnd = piece.sourceStart + min(end, piece.outputEnd) - piece.outputStart - levels.audioStart
                let level = RecordingWaveform.level(in: levels.values, from: source, to: sourceEnd)
                let barHeight = max(1, CGFloat(level) / 255 * (size.height - 6))
                bars.addRect(CGRect(x: x, y: middle - barHeight / 2, width: 1.4, height: barHeight))
                x += Self.barPitch
            }
            context.fill(bars, with: .color(Color.primary.opacity(0.45)))
        }
    }
}
