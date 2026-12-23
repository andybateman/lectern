import CoreGraphics
import Foundation

nonisolated enum RecordingRenderMode: Equatable, Sendable {
    case all
    case cameraOnlyTransparent
    case edited(RecordingEditDecision)

    var statusText: String {
        switch self {
        case .all:
            return "Rendering recording"
        case .cameraOnlyTransparent:
            return "Rendering camera"
        case .edited:
            return "Rendering edit"
        }
    }
}

nonisolated enum RecordingExportResolutionPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case p720
    case p1080
    case p4K

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .p720:
            return "720p"
        case .p1080:
            return "1080p"
        case .p4K:
            return "4K"
        }
    }

    private var maxLongEdge: CGFloat {
        switch self {
        case .p720:
            return 1280
        case .p1080:
            return 1920
        case .p4K:
            return 3840
        }
    }

    func outputSize(for sourceSize: CGSize) -> CGSize {
        let sourceWidth = max(abs(sourceSize.width), 2)
        let sourceHeight = max(abs(sourceSize.height), 2)
        let sourceLongEdge = max(sourceWidth, sourceHeight)
        let scale = sourceLongEdge > maxLongEdge ? maxLongEdge / sourceLongEdge : 1

        return CGSize(
            width: Self.evenPixelDimension(sourceWidth * scale),
            height: Self.evenPixelDimension(sourceHeight * scale)
        )
    }

    private static func evenPixelDimension(_ value: CGFloat) -> Int {
        max(2, Int(value.rounded(.toNearestOrAwayFromZero)) / 2 * 2)
    }
}

nonisolated enum RecordingExportBitRatePreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case low
    case medium
    case high

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .low:
            return "Low"
        case .medium:
            return "Medium"
        case .high:
            return "High"
        }
    }

    /// What a 1920 x 1080 export at 30 fps is encoded at. Medium matches
    /// the Teams-ready preset.
    private var referenceBitRate: Int {
        switch self {
        case .low:
            return 4_000_000
        case .medium:
            return 8_000_000
        case .high:
            return 16_000_000
        }
    }

    private var minimumBitRate: Int {
        switch self {
        case .low:
            return 1_500_000
        case .medium:
            return 2_500_000
        case .high:
            return 4_000_000
        }
    }

    /// The target for the video of an export: the reference rate by pixel count,
    /// then half as much again at 60 fps, as upload guidance has it.
    func averageBitRate(for outputSize: CGSize, frameRate: Int = 30) -> Int {
        let share = Double(outputSize.width * outputSize.height) / (1920 * 1080)
        let atThirty = max(Double(minimumBitRate), Double(referenceBitRate) * share)
        // Screen takes skip frames while nothing moves, so their average rate
        // can read far lower than what they run at when something does.
        let frames = Double(min(max(frameRate, 24), 60))
        return Int(atThirty * (0.5 + frames / 60))
    }
}

nonisolated struct RecordingExportSettings: Equatable, Sendable {
    var resolutionPreset: RecordingExportResolutionPreset
    var bitRatePreset: RecordingExportBitRatePreset
    /// Burn captions into the exported video and save a matching .srt.
    var captionsEnabled = false
    /// With captions, also save WebVTT beside the .srt.
    var webVTTEnabled = false
    /// Redirect the speaker's gaze to the camera in the edited export.
    var eyeContactEnabled = false
    /// How burnt-in captions look. The lines and the files are the same for all.
    var captionAppearance = CaptionAppearance.standard
    /// Where burnt-in captions sit and how large their text is. The lines break
    /// at the size, so the .srt follows it; the place changes nothing in the files.
    var captionPlacement = CaptionPlacement.lower
    var captionSize = CaptionSize.medium
    var delivery = RecordingExportDelivery()
    /// The speech model asked for in Settings, filled in as an export starts.
    /// Not saved with the export, so a re-export follows the current setting.
    var captionEngine = CaptionSpeechEngineChoice.automatic
    /// The frames a second the take runs at, which Custom's bit rate is scaled
    /// by, filled in as an export starts. Not saved with the export.
    var takeFrameRate: Int?
    /// The chosen preset, or empty for the user's own resolution and bit rate.
    var presetID = ""
    var video = RecordingExportVideoOptions()
    var audio = RecordingExportAudioOptions()
    var aspectRatio = RecordingExportAspectRatio.original
    /// Nil is off.
    var lowerThird: LowerThirdConfiguration? = nil
    /// The logo for the whole video, nil for none. Unlike the name caption it
    /// is remembered, and a re-export repeats it.
    var logo: LogoChoice?
    var thumbnail = RecordingExportThumbnail.none

    static let `default` = RecordingExportSettings(
        resolutionPreset: .p4K,
        bitRatePreset: .medium,
        audio: .standard
    )

    func outputSize(for sourceSize: CGSize) -> CGSize {
        resolutionPreset.outputSize(for: sourceSize)
    }

    /// The size of the edited export, in the shape chosen. The same as
    /// `outputSize` for the recording's own shape.
    func editedOutputSize(for sourceSize: CGSize) -> CGSize {
        ExportReframe.outputSize(sourceSize: sourceSize, aspect: aspectRatio, resolution: resolutionPreset)
    }

    /// A preset's rate is by size alone: it caps the frame rate instead.
    func averageBitRate(for outputSize: CGSize, frameRate: Int = 30) -> Int {
        guard let reference = video.referenceBitRate else {
            return bitRatePreset.averageBitRate(for: outputSize, frameRate: frameRate)
        }
        let share = Double(outputSize.width * outputSize.height) / (1920 * 1080)
        return min(reference, max(video.minimumBitRate, Int(Double(reference) * share)))
    }

    func outputDimensionsText(for sourceSize: CGSize) -> String {
        let outputSize = editedOutputSize(for: sourceSize)
        return "\(Int(outputSize.width)) x \(Int(outputSize.height))"
    }
}

nonisolated struct CapturedRecordingOutput: Sendable {
    /// File name prefix of a take recorded with the "No screen recording" source,
    /// where the main file is the camera and microphone recording itself.
    static let cameraOnlyFilePrefix = "CameraRecord_"

    let outputURL: URL
    let cameraURL: URL?
    let overlayMetadataURL: URL?

    init(outputURL: URL, cameraURL: URL?, overlayMetadataURL: URL?) {
        self.outputURL = outputURL
        self.cameraURL = cameraURL
        self.overlayMetadataURL = overlayMetadataURL
    }

    init?(discovering outputURL: URL, fileManager: FileManager = .default) {
        guard fileManager.fileExists(atPath: outputURL.path) else { return nil }

        let basePath = outputURL.deletingPathExtension().path
        let fileExtension = outputURL.pathExtension
        let cameraURL = URL(fileURLWithPath: "\(basePath)_camera.\(fileExtension)")
        let overlayURL = URL(fileURLWithPath: "\(basePath)_overlay.json")

        self.init(
            outputURL: outputURL,
            cameraURL: fileManager.fileExists(atPath: cameraURL.path) ? cameraURL : nil,
            overlayMetadataURL: fileManager.fileExists(atPath: overlayURL.path) ? overlayURL : nil
        )
    }

    /// The take's folder: where its exports go. The recording itself is there
    /// or, once exported, in `raw_data` inside it.
    var sessionDirectory: URL {
        let directory = outputURL.deletingLastPathComponent()
        return directory.lastPathComponent == RecordingArtifactOrganizer.rawDataDirectoryName
            ? directory.deletingLastPathComponent()
            : directory
    }

    var canRenderCameraOnly: Bool {
        guard let cameraURL, let overlayMetadataURL else { return false }
        return FileManager.default.fileExists(atPath: cameraURL.path)
            && FileManager.default.fileExists(atPath: overlayMetadataURL.path)
    }

    /// True for a take recorded without screen capture ("No screen recording" source).
    var isCameraOnlyRecording: Bool {
        outputURL.deletingPathExtension().lastPathComponent.hasPrefix(Self.cameraOnlyFilePrefix)
    }
}

nonisolated struct RecordingPostProcessingResult: Sendable {
    let finalOutputURL: URL
    let mode: RecordingRenderMode
    let didExportCompositedVideo: Bool
    let didExportCameraOnlyVideo: Bool
    let movedRawArtifactCount: Int
    /// Set when the export asked for eye contact.
    var gazeSummary: GazeExportSummary? = nil
    /// The copy named for sharing, if one was made.
    var namedCopyURL: URL? = nil
    /// What the user should be told about captions or the named copy.
    var notes: [String] = []
    /// Why nothing was exported, when a clip in the edit could not be played.
    /// Nothing was written or moved: the take and its files are as they were.
    var refusal: String?
}

nonisolated enum RecordingPostProcessingEvent: Sendable {
    case started(exportID: UUID, outputURL: URL, mode: RecordingRenderMode)
    case progress(exportID: UUID, pass: RecordingExportPass, fraction: Double)
    case completed(RecordingPostProcessingResult)
}

nonisolated enum RecordingArtifactOrganizer {
    static let rawDataDirectoryName = "raw_data"

    @discardableResult
    static func moveRawArtifacts(
        in sessionDirectory: URL,
        keeping finalOutputURL: URL,
        fileManager: FileManager = .default
    ) throws -> [URL] {
        try moveRawArtifacts(in: sessionDirectory, keeping: [finalOutputURL], fileManager: fileManager)
    }

    /// Tidies the session folder: the files named stay, as do earlier exports,
    /// their named copies and the files that go with them. Everything else moves into `raw_data`,
    /// including an old file that only shares its name with one being kept
    /// (last time's .srt, say).
    @discardableResult
    static func moveRawArtifacts(
        in sessionDirectory: URL,
        keeping keptURLs: [URL],
        fileManager: FileManager = .default
    ) throws -> [URL] {
        let rawDataDirectory = sessionDirectory.appendingPathComponent(rawDataDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: rawDataDirectory, withIntermediateDirectories: true)

        let keptPaths = Set(keptURLs.map(\.standardizedFileURL.path))
        let keptStems = Set(keptURLs.map { $0.deletingPathExtension().lastPathComponent })
        let namedCopies = RecordingExportHistory.copyFileNames(inSessionDirectory: sessionDirectory, fileManager: fileManager)
        let contents = try fileManager.contentsOfDirectory(
            at: sessionDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var movedURLs: [URL] = []
        for sourceURL in contents {
            if sourceURL.lastPathComponent == rawDataDirectoryName {
                continue
            }

            if keptPaths.contains(sourceURL.standardizedFileURL.path)
                || namedCopies.contains(sourceURL.lastPathComponent) {
                continue
            }

            let stem = sourceURL.deletingPathExtension().lastPathComponent
            if RecordingTakeOutputName.isEditedExportStem(stem), !keptStems.contains(stem) {
                continue
            }

            let values = try? sourceURL.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true {
                continue
            }

            let destinationURL = uniqueDestinationURL(
                for: rawDataDirectory.appendingPathComponent(sourceURL.lastPathComponent),
                fileManager: fileManager
            )
            try fileManager.moveItem(at: sourceURL, to: destinationURL)
            movedURLs.append(destinationURL)
        }

        return movedURLs
    }

    @discardableResult
    static func deleteArtifacts(
        for capturedOutput: CapturedRecordingOutput,
        fileManager: FileManager = .default
    ) throws -> [URL] {
        let outputDirectory = capturedOutput.outputURL.deletingLastPathComponent()
        let sessionDirectory = outputDirectory.lastPathComponent == rawDataDirectoryName
            ? outputDirectory.deletingLastPathComponent()
            : outputDirectory
        let rawDataDirectory = sessionDirectory.appendingPathComponent(rawDataDirectoryName, isDirectory: true)
        let baseName = capturedOutput.outputURL.deletingPathExtension().lastPathComponent
        var deletedURLs: [URL] = []
        // Read before anything goes: the history is one of the take's files.
        // Copies saved to another folder are not touched.
        let namedCopies = Set(RecordingExportHistory.read(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: sessionDirectory,
            fileManager: fileManager
        )?.exports.flatMap(\.copyFileNames) ?? [])

        func shouldDelete(_ url: URL) -> Bool {
            let fileName = url.deletingPathExtension().lastPathComponent
            return fileName == baseName || fileName.hasPrefix("\(baseName)_")
                || namedCopies.contains(url.lastPathComponent)
        }

        func deleteMatchingFiles(in directory: URL) throws {
            guard fileManager.fileExists(atPath: directory.path) else { return }
            let contents = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )

            for url in contents where shouldDelete(url) {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                guard values?.isDirectory != true else { continue }
                try fileManager.removeItem(at: url)
                deletedURLs.append(url)
            }
        }

        try deleteMatchingFiles(in: sessionDirectory)
        try deleteMatchingFiles(in: rawDataDirectory)

        if fileManager.fileExists(atPath: rawDataDirectory.path),
           (try fileManager.contentsOfDirectory(atPath: rawDataDirectory.path)).isEmpty {
            try fileManager.removeItem(at: rawDataDirectory)
            deletedURLs.append(rawDataDirectory)
        }

        if fileManager.fileExists(atPath: sessionDirectory.path),
           (try fileManager.contentsOfDirectory(atPath: sessionDirectory.path)).isEmpty {
            try fileManager.removeItem(at: sessionDirectory)
            deletedURLs.append(sessionDirectory)
        }

        return deletedURLs
    }

    private static func uniqueDestinationURL(for url: URL, fileManager: FileManager) -> URL {
        guard fileManager.fileExists(atPath: url.path) else {
            return url
        }

        let directory = url.deletingLastPathComponent()
        let baseName = url.deletingPathExtension().lastPathComponent
        let pathExtension = url.pathExtension
        var suffix = 2

        while true {
            let candidateName = pathExtension.isEmpty
                ? "\(baseName) \(suffix)"
                : "\(baseName) \(suffix).\(pathExtension)"
            let candidateURL = directory.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
            suffix += 1
        }
    }
}
