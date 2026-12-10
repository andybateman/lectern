import CoreVideo
import Foundation

/// Runs eye contact over the speaker's frames during one export. Create it, use it and read its
/// summary on the export's own thread; it is never shared.
///
/// It can never fail an export: any frame it cannot correct is returned as it was.
nonisolated final class GazeFrameFilter {
    static let maximumConsecutiveErrors = 60
    /// A larger step between filtered frames is a jump, so tracking must not carry over.
    static let maximumFrameGapSeconds = 0.5
    private static let progressIntervalSeconds = 5.0

    private(set) var summary = GazeExportSummary()
    /// Only used by the progress line.
    var expectedFrameCount: Int?

    private let pipeline: LGFramePipeline
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0
    private var consecutiveErrors = 0
    private var previousTime: Double?
    private var lastProgress = ProcessInfo.processInfo.systemUptime

    init(models: LGModelProvider) {
        pipeline = LGFramePipeline(models: models)
    }

    convenience init(modelsDirectory: URL) throws {
        self.init(models: try ModelStore(directory: modelsDirectory))
    }

    /// The filter for one export, or the summary that says why there is none.
    static func forExport(hasCameraPicture: Bool) -> (GazeFrameFilter?, GazeExportSummary) {
        func without(_ reason: String) -> (GazeFrameFilter?, GazeExportSummary) {
            let summary = GazeExportSummary(failureReason: reason)
            print("⚠️  \(summary.logLine)")
            return (nil, summary)
        }
        guard hasCameraPicture else { return without(GazeAvailability.noCameraReason) }
        switch GazeAvailability.check() {
        case .unavailable(let reason):
            return without(reason)
        case .available(let modelsDirectory):
            do {
                return (try GazeFrameFilter(modelsDirectory: modelsDirectory), GazeExportSummary())
            } catch {
                return without(error.localizedDescription)
            }
        }
    }

    /// Forget tracking and smoothing, at a cut or when the speaker leaves the picture.
    /// A filter that switched itself off after repeated errors stays off.
    func reset() {
        pipeline.reset()
        previousTime = nil
    }

    /// Returns the corrected frame, or `source` itself when it is left as recorded.
    /// `source` is never written to. Call once per shown frame, in order.
    func process(_ source: CVPixelBuffer, at seconds: Double) -> CVPixelBuffer {
        guard !summary.turnedOffAfterErrors else {
            summary.bypassedFrames["turned_off_after_errors", default: 0] += 1
            return source
        }

        if let previousTime, abs(seconds - previousTime) > Self.maximumFrameGapSeconds {
            pipeline.reset()
        }
        previousTime = seconds

        let start = ProcessInfo.processInfo.systemUptime
        // The pipeline autoreleases objects for every frame, and an export has thousands.
        let result: CVPixelBuffer = autoreleasepool {
            guard let output = makeOutputBuffer(like: source) else {
                recordError("no output buffer")
                return source
            }
            do {
                try pipeline.processPixelBuffer(source, into: output)
            } catch {
                recordError(error.localizedDescription)
                return source
            }
            consecutiveErrors = 0
            guard pipeline.lastStatus == "corrected" else {
                summary.bypassedFrames[pipeline.lastReason, default: 0] += 1
                return source
            }
            // Core Image reads the colour attachments; without them only corrected frames shift colour.
            CVBufferRemoveAllAttachments(output)
            CVBufferPropagateAttachments(source, output)
            summary.correctedFrames += 1
            return output
        }
        summary.processingSeconds += ProcessInfo.processInfo.systemUptime - start
        reportProgress()
        return result
    }

    private func recordError(_ message: String) {
        summary.errorFrames += 1
        consecutiveErrors += 1
        if consecutiveErrors == 1 {
            print("⚠️  Eye contact error: \(message)")
        }
        if consecutiveErrors >= Self.maximumConsecutiveErrors {
            summary.turnedOffAfterErrors = true
            print("⚠️  Eye contact turned off after \(consecutiveErrors) errors in a row: \(message)")
        }
    }

    private func makeOutputBuffer(like source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        if pool == nil || width != poolWidth || height != poolHeight {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            var created: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created) == kCVReturnSuccess else {
                return nil
            }
            pool = created
            poolWidth = width
            poolHeight = height
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }

    private func reportProgress() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastProgress >= Self.progressIntervalSeconds else { return }
        lastProgress = now
        let expected = expectedFrameCount.map { " of about \($0)" } ?? ""
        print("👁️  Eye contact: \(summary.frameCount)\(expected) frames")
    }
}
