//
//  CutawayFeeder.swift
//  Lectern
//
//  Gives the export the picture of a cutaway at any moment of it. The export
//  is driven by the take's own frames, so this is asked for the picture at an
//  export time and answers from a reader of the clip's file, opened when the
//  export reaches a run of the cutaway and closed when it leaves. A run that
//  comes after a moved cut gets a reader of its own, and carries on where the
//  clip left off. If the clip ends early its last frame holds.
//

import AVFoundation
import CoreImage
import Foundation

/// A cutaway whose clip has been found and looked at, ready to be read.
nonisolated struct ResolvedCutaway {
    var cutaway: RecordingCutaway
    var url: URL
    var asset: AVURLAsset
    var track: AVAssetTrack
    /// The clip's own framing record, read where it is kept: where its real
    /// picture is if it has black bars, and any crop chosen by hand.
    var framing: RecordingTakeFraming?
}

nonisolated enum CutawayClips {
    /// Finds and checks the clip of each cutaway, once, before the export
    /// begins. A clip that is gone, is not the file that was added, or would
    /// need turning goes unused, with a note, and the export shows the main
    /// picture for that stretch: the voice carries on, so only the picture
    /// is lost.
    static func resolve(
        _ cutaways: [RecordingCutaway],
        inProject projectURL: URL,
        notes: inout [String],
        fileManager: FileManager = .default,
        probe: (URL) async -> RecordingClipSource.Probe? = { await RecordingClipSource.probe($0) }
    ) async -> [ResolvedCutaway] {
        var found: [ResolvedCutaway] = []
        var told = Set<String>()
        func note(_ text: String, for source: RecordingClipSource) {
            if told.insert(source.folder + "/" + source.file).inserted { notes.append(text) }
        }
        for cutaway in cutaways {
            let source = cutaway.source
            switch await source.resolve(inProject: projectURL, fileManager: fileManager, durationOf: { await probe($0)?.duration }) {
            case .missing:
                note("The clip \"\(source.label)\" is missing, so the export keeps the main picture where it was to show.", for: source)
            case .changed:
                note("The clip \"\(source.label)\" is not the file that was added, so the export keeps the main picture where it was to show.", for: source)
            case .found(let url):
                guard let details = await probe(url) else {
                    note("The clip \"\(source.label)\" could not be read, so the export keeps the main picture where it was to show.", for: source)
                    continue
                }
                guard details.isUpright else {
                    note("The clip \"\(source.label)\" is turned in its file. Import it again to turn it. The export keeps the main picture there.", for: source)
                    continue
                }
                let asset = AVURLAsset(url: url)
                guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
                    note("The clip \"\(source.label)\" could not be read, so the export keeps the main picture where it was to show.", for: source)
                    continue
                }
                let session = RecordingTimedImageFiles.sessionDirectory(forRecordingAt: url)
                found.append(ResolvedCutaway(
                    cutaway: cutaway,
                    url: url,
                    asset: asset,
                    track: track,
                    framing: RecordingTakeFraming.read(forRecordingAt: url, sessionDirectory: session)
                ))
            }
        }
        return found
    }
}

final nonisolated class CutawayFeeder {
    /// How far before a run's first moment the reader starts, so that the frame
    /// on screen at that moment is among those it gives, however seldom the
    /// clip sends frames.
    static let lead = 2.0

    private struct Run {
        var item: Int
        var output: ClosedRange<Double>
        var elapsedBefore: Double
    }

    private let items: [ResolvedCutaway]
    private let runs: [Run]
    private let outputSize: CGSize
    private let aspect: RecordingExportAspectRatio
    private let readerSettings: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ]

    private var activeRun: Int?
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var upcoming: CMSampleBuffer?
    private var current: CVPixelBuffer?
    private var framed: CIImage?
    private var failedRuns = Set<Int>()

    /// The stretches of the export where a cutaway shows, which is where a
    /// still screen needs frames drawn for the clip to play.
    let activeRanges: [ClosedRange<Double>]

    /// - Parameters:
    ///   - pieces: The kept stretches of the take and where each lands in the
    ///     export, from the render's own cuts.
    ///   - aspect: The export's shape, which picks the clip's crop made by hand.
    init(items: [ResolvedCutaway], pieces: [OverlayTimePiece], outputSize: CGSize, aspect: RecordingExportAspectRatio) {
        self.items = items
        self.outputSize = outputSize
        self.aspect = aspect
        var made: [Run] = []
        for (index, item) in items.enumerated() {
            let found = OverlayTiming.runs(forSource: item.cutaway.span.start, to: item.cutaway.span.end, in: pieces)
            made += found.map { Run(item: index, output: $0.output, elapsedBefore: $0.elapsedBefore) }
        }
        runs = made.sorted { $0.output.lowerBound < $1.output.lowerBound }
        activeRanges = runs.map(\.output)
    }

    var isEmpty: Bool { runs.isEmpty }

    /// The clip's picture, framed into the export's frame, at an export time;
    /// nil when no cutaway shows then, or when its clip cannot be read, so
    /// that the main picture stays.
    func picture(atOutput time: Double) -> CIImage? {
        guard let index = runs.firstIndex(where: { time >= $0.output.lowerBound && time < $0.output.upperBound }) else {
            close()
            return nil
        }
        guard !failedRuns.contains(index) else { return nil }
        if activeRun != index {
            close()
            guard open(index) else {
                failedRuns.insert(index)
                return nil
            }
        }

        let run = runs[index]
        let item = items[run.item]
        let target = item.cutaway.clipStart + run.elapsedBefore + (time - run.output.lowerBound)
        advance(to: target)
        return framed
    }

    /// Lets go of the reader. Called when the export is finished.
    func finish() {
        close()
    }

    // MARK: - Reading

    private func open(_ index: Int) -> Bool {
        let run = runs[index]
        let item = items[run.item]
        guard let reader = try? AVAssetReader(asset: item.asset) else { return false }

        let begins = item.cutaway.clipStart + run.elapsedBefore
        let length = run.output.upperBound - run.output.lowerBound
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: max(0, begins - Self.lead), preferredTimescale: 600),
            end: CMTime(seconds: begins + length + 0.2, preferredTimescale: 600)
        )
        let output = AVAssetReaderTrackOutput(track: item.track, outputSettings: readerSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        guard reader.startReading() else { return false }

        self.reader = reader
        self.output = output
        activeRun = index
        upcoming = output.copyNextSampleBuffer()
        current = nil
        framed = nil
        return true
    }

    private func close() {
        reader?.cancelReading()
        reader = nil
        output = nil
        upcoming = nil
        current = nil
        framed = nil
        activeRun = nil
    }

    /// Takes the clip's frames up to the one on screen at `target` seconds into
    /// the clip. The first frame is used even if it comes a little late, and
    /// the last holds when the clip has run out.
    private func advance(to target: Double) {
        var changed = false
        while let sample = upcoming {
            let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
            guard seconds <= target + 0.000_5 || current == nil else { break }
            if let buffer = CMSampleBufferGetImageBuffer(sample) {
                current = buffer
                changed = true
            }
            upcoming = output?.copyNextSampleBuffer()
        }
        guard changed, let buffer = current, let activeRun else { return }
        framed = frame(buffer, of: items[runs[activeRun].item])
    }

    private func frame(_ buffer: CVPixelBuffer, of item: ResolvedCutaway) -> CIImage? {
        Self.framedPicture(
            buffer,
            framing: item.framing,
            fit: item.cutaway.fit,
            outputSize: outputSize,
            aspect: aspect
        )
    }

    /// A clip's frame put into the export's frame: filled or fitted, cut to its
    /// real picture where it has black bars, black where it does not reach.
    /// Shared by the cutaways and the clips played in sequence.
    static func framedPicture(
        _ buffer: CVPixelBuffer,
        framing: RecordingTakeFraming?,
        fit: RecordingClipFit,
        outputSize: CGSize,
        aspect: RecordingExportAspectRatio
    ) -> CIImage? {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let content = TakeFraming.contentRect(sourceSize: size, framing: framing)
        guard let placement = CutawayFraming.placement(
            sourceSize: size,
            content: content,
            output: outputSize,
            fit: fit,
            manual: framing?.manualFrame(for: aspect)
        ) else { return nil }

        let crop = CutawayFraming.coreImageRect(placement.crop, inHeight: size.height)
        let destination = CutawayFraming.coreImageRect(placement.destination, inHeight: outputSize.height)
        let scaleX = destination.width / crop.width
        let scaleY = destination.height / crop.height
        let picture = CIImage(cvPixelBuffer: buffer)
            .cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .transformed(by: CGAffineTransform(translationX: destination.minX, y: destination.minY))
        let frame = CGRect(origin: .zero, size: outputSize)
        // Black where the clip does not reach.
        return picture.composited(over: CIImage(color: .black).cropped(to: frame)).cropped(to: frame)
    }
}
