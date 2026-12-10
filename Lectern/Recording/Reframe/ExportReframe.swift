//
//  ExportReframe.swift
//  Lectern
//
//  Taller and squarer exports: how big they are, and where in the picture the
//  crop sits so that the speaker stays in it. Pure geometry, so that it can be
//  checked without a camera. Positions are in source pixels from the top left.
//

import CoreGraphics
import Foundation

nonisolated extension RecordingExportAspectRatio {
    /// Width over height, or nil to keep the recording's own shape.
    var ratio: Double? {
        switch self {
        case .original: return nil
        case .widescreen: return 16.0 / 9.0
        case .square: return 1
        case .vertical: return 9.0 / 16.0
        }
    }
}

nonisolated enum ExportReframe {
    /// A source this close to the wanted shape is left as it is.
    static let matchTolerance = 0.01

    /// The shape the export has, or nil where it keeps the recording's own:
    /// asked for, or already what was asked for.
    static func targetRatio(for aspect: RecordingExportAspectRatio, sourceSize: CGSize) -> Double? {
        guard let ratio = aspect.ratio, sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        let sourceRatio = Double(sourceSize.width / sourceSize.height)
        return abs(sourceRatio / ratio - 1) <= matchTolerance ? nil : ratio
    }

    /// The largest rectangle of exactly this shape that fits in the source.
    /// Fractions stay: rounding a crop would leave a blank strip after it is
    /// scaled up.
    static func cropSize(sourceSize: CGSize, ratio: Double) -> CGSize {
        let width = Double(sourceSize.width)
        let height = Double(sourceSize.height)
        if width / height > ratio {
            return CGSize(width: height * ratio, height: height)
        }
        return CGSize(width: width, height: width / ratio)
    }

    /// The size of the export. Short side up to the resolution chosen, never
    /// more than 1080 and never more than twice what the crop holds, so that a
    /// 1080p take gives 1080 by 1920 and nothing worse than a doubling of
    /// pixels.
    static func outputSize(
        sourceSize: CGSize,
        aspect: RecordingExportAspectRatio,
        resolution: RecordingExportResolutionPreset
    ) -> CGSize {
        guard let ratio = targetRatio(for: aspect, sourceSize: sourceSize) else {
            return resolution.outputSize(for: sourceSize)
        }
        let crop = cropSize(sourceSize: sourceSize, ratio: ratio)
        let cropShort = Double(min(crop.width, crop.height))
        let allowed = [2160.0, 1080, 720].filter {
            $0 <= resolution.shortSide && $0 <= max(cropShort, min(1080, 2 * cropShort))
        }
        guard let short = allowed.first else {
            return CGSize(width: evenPixels(Double(crop.width)), height: evenPixels(Double(crop.height)))
        }
        let long = short * max(ratio, 1 / ratio)
        return ratio >= 1
            ? CGSize(width: evenPixels(long), height: evenPixels(short))
            : CGSize(width: evenPixels(short), height: evenPixels(long))
    }

    private static func evenPixels(_ value: Double) -> Double {
        Double(max(2, Int(value.rounded()) / 2 * 2))
    }

    /// How much the source is scaled to fill the output after cropping: the
    /// larger of the two, so that the crop always covers it.
    static func scale(cropSize: CGSize, outputSize: CGSize) -> Double {
        max(Double(outputSize.width / cropSize.width), Double(outputSize.height / cropSize.height))
    }

    /// A rectangle given from the top left, as Core Image has it from the bottom.
    static func bottomLeftRect(_ rect: CGRect, inHeight height: Double) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}

nonisolated extension RecordingExportResolutionPreset {
    /// The short side of an export at this setting.
    var shortSide: Double {
        switch self {
        case .p720: return 720
        case .p1080: return 1080
        case .p4K: return 2160
        }
    }
}

nonisolated extension RecordingExportSettings {
    /// What to say where the export is smaller than the resolution chosen: a
    /// take is never enlarged, so 4K of a 1080p take is 1080p. Nil where the
    /// export is as large as chosen.
    func notEnlargedNote(for sourceSize: CGSize) -> String? {
        let settings = applyingPreset()
        let size = settings.editedOutputSize(for: sourceSize)
        let short = Double(min(size.width, size.height))
        guard short + 1 < settings.resolutionPreset.shortSide else { return nil }
        return "Not enlarged: \(Int(size.width)) x \(Int(size.height)) is as large as this take allows."
    }
}

/// Where the speaker's face was at one moment, as fractions of the picture
/// from the top left. `box` is nil where no face was found.
nonisolated struct FaceSample: Equatable, Sendable {
    var time: Double
    var box: CGRect?
}

/// Where the crop sits at each moment of the recording.
nonisolated struct ReframePath: Equatable, Sendable {
    nonisolated struct Keyframe: Equatable, Sendable {
        var time: Double
        var origin: CGPoint
    }

    let sourceSize: CGSize
    let cropSize: CGSize
    private let fixedOrigin: CGPoint?
    private let keyframes: [Keyframe]
    /// What to tell the user, if anything: no face was found.
    let note: String?

    init(sourceSize: CGSize, cropSize: CGSize, fixedOrigin: CGPoint, note: String? = nil) {
        self.sourceSize = sourceSize
        self.cropSize = cropSize
        self.fixedOrigin = fixedOrigin
        keyframes = []
        self.note = note
    }

    init(sourceSize: CGSize, cropSize: CGSize, keyframes: [Keyframe]) {
        self.sourceSize = sourceSize
        self.cropSize = cropSize
        fixedOrigin = keyframes.count < 2 ? keyframes.first?.origin : nil
        self.keyframes = keyframes.count < 2 ? [] : keyframes
        note = nil
    }

    var isFixed: Bool { fixedOrigin != nil }

    /// A path planned inside a part of the picture, moved to where that part
    /// is: every crop it makes is shifted by the corner of `content`, and the
    /// source is the whole frame again.
    func placed(in content: CGRect, sourceSize: CGSize) -> ReframePath {
        func shifted(_ origin: CGPoint) -> CGPoint {
            CGPoint(x: origin.x + content.minX, y: origin.y + content.minY)
        }
        if let fixedOrigin {
            return ReframePath(sourceSize: sourceSize, cropSize: cropSize, fixedOrigin: shifted(fixedOrigin), note: note)
        }
        return ReframePath(
            sourceSize: sourceSize,
            cropSize: cropSize,
            keyframes: keyframes.map { Keyframe(time: $0.time, origin: shifted($0.origin)) }
        )
    }

    func cropRect(atSourceTime time: Double) -> CGRect {
        func rect(_ origin: CGPoint) -> CGRect {
            CGRect(origin: origin, size: cropSize)
        }
        if let fixedOrigin { return rect(fixedOrigin) }
        guard let first = keyframes.first, let last = keyframes.last else { return rect(.zero) }
        if time <= first.time { return rect(first.origin) }
        if time >= last.time { return rect(last.origin) }

        var low = 0
        var high = keyframes.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if keyframes[middle].time <= time { low = middle } else { high = middle }
        }
        let before = keyframes[low]
        let after = keyframes[high]
        let fraction = (time - before.time) / max(after.time - before.time, 1e-9)
        return rect(CGPoint(
            x: before.origin.x + (after.origin.x - before.origin.x) * fraction,
            y: before.origin.y + (after.origin.y - before.origin.y) * fraction
        ))
    }
}

nonisolated enum ExportReframePlanner {
    /// Where on the crop's height the face's centre goes when there is room.
    static let faceHeightFraction = 0.42
    /// A face has to stay inside this middle share of the crop to hold it still.
    static let fixedZone = 0.8
    static let fixedShare = 0.98
    static let sigmaSeconds = 0.75
    /// How fast the crop may move, in crop widths a second.
    static let speedLimit = 0.20
    static let minimumFaceShare = 0.2
    static let noFaceNote = "No face found: cropped to the centre."

    /// - Parameter keptRanges: The stretches of the recording the export
    ///   keeps. Samples outside them still help the smoothing but do not decide
    ///   whether the crop can stay still.
    static func plan(
        samples: [FaceSample],
        sourceSize: CGSize,
        cropSize: CGSize,
        keptRanges: [ClosedRange<Double>]
    ) -> ReframePath {
        let sorted = samples.sorted { $0.time < $1.time }
        let kept = sorted.filter { sample in keptRanges.isEmpty || keptRanges.contains { $0.contains(sample.time) } }
        let found = kept.filter { $0.box != nil }
        guard !kept.isEmpty, Double(found.count) / Double(kept.count) >= minimumFaceShare else {
            return ReframePath(
                sourceSize: sourceSize,
                cropSize: cropSize,
                fixedOrigin: clamped(
                    CGPoint(x: (sourceSize.width - cropSize.width) / 2, y: (sourceSize.height - cropSize.height) / 2),
                    sourceSize: sourceSize,
                    cropSize: cropSize
                ),
                note: noFaceNote
            )
        }

        // One centre and size per sample, the gaps filled in.
        let track = filled(sorted)
        let centresX = median(of: 5, track.map(\.centreX))
        let centresY = median(of: 5, track.map(\.centreY))
        let times = track.map(\.time)

        // Still, if the face keeps to the middle of one crop for nearly all of
        // the export: the steadiest picture, and the usual case at a desk.
        let keptIndices = track.indices.filter { index in
            keptRanges.isEmpty || keptRanges.contains { $0.contains(track[index].time) }
        }
        let still = origin(
            centreX: sortedMedian(keptIndices.map { centresX[$0] }),
            centreY: sortedMedian(keptIndices.map { centresY[$0] }),
            sourceSize: sourceSize,
            cropSize: cropSize
        )
        let stillRect = CGRect(origin: still, size: cropSize)
        let zone = stillRect.insetBy(dx: stillRect.width * (1 - fixedZone) / 2, dy: stillRect.height * (1 - fixedZone) / 2)
        let inside = keptIndices.filter { index in
            let sample = track[index]
            let face = CGRect(
                x: sample.centreX * sourceSize.width - sample.width * sourceSize.width / 2,
                y: sample.centreY * sourceSize.height - sample.height * sourceSize.height / 2,
                width: sample.width * sourceSize.width,
                height: sample.height * sourceSize.height
            )
            // Only the sideways reach matters: the height is whatever the crop
            // gives, and a source as tall as the crop cannot move up or down.
            return face.minX >= zone.minX && face.maxX <= zone.maxX
        }
        if !keptIndices.isEmpty, Double(inside.count) / Double(keptIndices.count) >= fixedShare {
            let rounded = CGPoint(x: still.x.rounded(), y: still.y.rounded())
            return ReframePath(
                sourceSize: sourceSize,
                cropSize: cropSize,
                fixedOrigin: clamped(rounded, sourceSize: sourceSize, cropSize: cropSize)
            )
        }

        // Otherwise follow: smoothed over the whole track so that the crop is
        // never behind, then held to a speed a viewer takes for a camera move.
        let grid = regularGrid(times: times, valuesX: centresX, valuesY: centresY)
        let smoothedX = gaussian(grid.valuesX, sigma: sigmaSeconds / grid.step)
        let smoothedY = gaussian(grid.valuesY, sigma: sigmaSeconds / grid.step)
        var origins = zip(smoothedX, smoothedY).map {
            origin(centreX: $0, centreY: $1, sourceSize: sourceSize, cropSize: cropSize)
        }
        origins = limitSpeed(origins, step: grid.step, maxSpeed: speedLimit * Double(cropSize.width))
        let keyframes = origins.enumerated().map { index, origin in
            ReframePath.Keyframe(time: grid.start + Double(index) * grid.step, origin: origin)
        }
        return ReframePath(sourceSize: sourceSize, cropSize: cropSize, keyframes: keyframes)
    }

    // MARK: - Steps

    private struct Filled {
        var time: Double
        var centreX: Double
        var centreY: Double
        var width: Double
        var height: Double
    }

    /// Every sample with a face, and the ones between interpolated; the ends
    /// hold the nearest face.
    private static func filled(_ samples: [FaceSample]) -> [Filled] {
        let known = samples.enumerated().compactMap { index, sample -> (Int, FaceSample)? in
            sample.box == nil ? nil : (index, sample)
        }
        guard let firstKnown = known.first, let lastKnown = known.last else { return [] }

        func face(_ sample: FaceSample) -> Filled {
            let box = sample.box ?? .zero
            return Filled(time: sample.time, centreX: box.midX, centreY: box.midY, width: box.width, height: box.height)
        }
        return samples.enumerated().map { index, sample in
            if sample.box != nil { return face(sample) }
            if index < firstKnown.0 { return withTime(face(firstKnown.1), sample.time) }
            if index > lastKnown.0 { return withTime(face(lastKnown.1), sample.time) }
            let before = known.last { $0.0 < index } ?? firstKnown
            let after = known.first { $0.0 > index } ?? lastKnown
            let a = face(before.1)
            let b = face(after.1)
            let fraction = (sample.time - a.time) / max(b.time - a.time, 1e-9)
            return Filled(
                time: sample.time,
                centreX: a.centreX + (b.centreX - a.centreX) * fraction,
                centreY: a.centreY + (b.centreY - a.centreY) * fraction,
                width: a.width + (b.width - a.width) * fraction,
                height: a.height + (b.height - a.height) * fraction
            )
        }
    }

    private static func withTime(_ face: Filled, _ time: Double) -> Filled {
        var copy = face
        copy.time = time
        return copy
    }

    /// Each value replaced by the middle of it and its neighbours, which takes
    /// out a single wrong detection and nothing slower.
    private static func median(of width: Int, _ values: [Double]) -> [Double] {
        let half = width / 2
        return values.indices.map { index in
            let window = values[max(0, index - half)...min(values.count - 1, index + half)]
            return sortedMedian(Array(window))
        }
    }

    private static func sortedMedian(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0.5 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// Where the crop's top left goes for a face centre, given as fractions of
    /// the picture. Sideways the face is centred. Up and down it sits at 42%
    /// of the crop where the source has room, and nothing moves where it has
    /// none.
    private static func origin(centreX: Double, centreY: Double, sourceSize: CGSize, cropSize: CGSize) -> CGPoint {
        let raw = CGPoint(
            x: centreX * Double(sourceSize.width) - Double(cropSize.width) / 2,
            y: centreY * Double(sourceSize.height) - faceHeightFraction * Double(cropSize.height)
        )
        return clamped(raw, sourceSize: sourceSize, cropSize: cropSize)
    }

    private static func clamped(_ origin: CGPoint, sourceSize: CGSize, cropSize: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(origin.x, 0), max(0, sourceSize.width - cropSize.width)),
            y: min(max(origin.y, 0), max(0, sourceSize.height - cropSize.height))
        )
    }

    private struct Grid {
        var start: Double
        var step: Double
        var valuesX: [Double]
        var valuesY: [Double]
    }

    /// The track on an even grid, so that smoothing is by time and not by how
    /// many samples there happen to be.
    private static func regularGrid(times: [Double], valuesX: [Double], valuesY: [Double]) -> Grid {
        guard let first = times.first, let last = times.last, times.count > 1 else {
            return Grid(start: times.first ?? 0, step: 0.125, valuesX: valuesX, valuesY: valuesY)
        }
        let step = max((last - first) / Double(times.count - 1), 0.02)
        let count = max(2, Int(((last - first) / step).rounded()) + 1)
        func resample(_ values: [Double]) -> [Double] {
            var index = 0
            return (0..<count).map { n in
                let time = first + Double(n) * step
                while index < times.count - 2, times[index + 1] < time { index += 1 }
                let a = times[index]
                let b = times[index + 1]
                let fraction = min(1, max(0, (time - a) / max(b - a, 1e-9)))
                return values[index] + (values[index + 1] - values[index]) * fraction
            }
        }
        return Grid(start: first, step: step, valuesX: resample(valuesX), valuesY: resample(valuesY))
    }

    /// Gaussian smoothing with the weights renormalised at the ends, so that
    /// the first and last values are not pulled towards nothing.
    private static func gaussian(_ values: [Double], sigma: Double) -> [Double] {
        guard values.count > 1, sigma > 0.01 else { return values }
        let radius = Int((3 * sigma).rounded(.up))
        let weights = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        return values.indices.map { index in
            var total = 0.0
            var weightSum = 0.0
            for offset in -radius...radius {
                let source = index + offset
                guard values.indices.contains(source) else { continue }
                let weight = weights[offset + radius]
                total += values[source] * weight
                weightSum += weight
            }
            return total / weightSum
        }
    }

    /// No faster than `maxSpeed` pixels a second, forwards and then backwards,
    /// so that a limit never makes the crop late: it starts to move early.
    private static func limitSpeed(_ origins: [CGPoint], step: Double, maxSpeed: Double) -> [CGPoint] {
        guard origins.count > 1 else { return origins }
        let allowed = maxSpeed * step
        var result = origins
        func limit(_ index: Int, from previous: Int) {
            for axis in 0..<2 {
                let from = axis == 0 ? result[previous].x : result[previous].y
                let value = axis == 0 ? result[index].x : result[index].y
                let limited = min(max(value, from - allowed), from + allowed)
                if axis == 0 { result[index].x = limited } else { result[index].y = limited }
            }
        }
        for index in 1..<result.count { limit(index, from: index - 1) }
        for index in stride(from: result.count - 2, through: 0, by: -1) { limit(index, from: index + 1) }
        return result
    }
}
