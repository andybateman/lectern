//
//  RecordingExportHistory.swift
//  Lectern
//
//  What was run each time a take was exported, kept in <take>_export.json
//  beside the raw recording so that the take can be exported again with the
//  same cuts and options.
//
//  Every field is optional when read, so records written by an older or newer
//  build still load. A file with a higher version is left alone.
//

import Foundation

nonisolated extension RecordingExportSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case resolutionPreset
        case bitRatePreset
        case captionsEnabled
        case webVTTEnabled
        case eyeContactEnabled
        case namedCopyEnabled
        case presetID
        case evenVolume
        case noiseReduction
        case aspectRatio
        case thumbnailEnabled
        case captionAppearance
        case captionPlacement
        case captionSize
        case logo
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            try? container.decodeIfPresent(type, forKey: key)
        }

        // A preset this build does not know falls back to the default.
        self = .default
        if let preset = value(String.self, .resolutionPreset).flatMap(RecordingExportResolutionPreset.init(rawValue:)) {
            resolutionPreset = preset
        }
        if let preset = value(String.self, .bitRatePreset).flatMap(RecordingExportBitRatePreset.init(rawValue:)) {
            bitRatePreset = preset
        }
        captionsEnabled = value(Bool.self, .captionsEnabled) ?? false
        webVTTEnabled = value(Bool.self, .webVTTEnabled) ?? false
        eyeContactEnabled = value(Bool.self, .eyeContactEnabled) ?? false
        delivery.savesNamedCopy = value(Bool.self, .namedCopyEnabled) ?? true
        // Choices saved before there was anything to choose get the usual ones.
        audio.evenVolume = value(Bool.self, .evenVolume) ?? audio.evenVolume
        audio.noiseReduction = value(Double.self, .noiseReduction).map { min(max($0, 0), 1) } ?? audio.noiseReduction
        presetID = value(String.self, .presetID).flatMap(RecordingExportPreset.preset(id:))?.id ?? ""
        aspectRatio = value(String.self, .aspectRatio).flatMap(RecordingExportAspectRatio.init(rawValue:)) ?? .original
        // Which frame was chosen belongs to that take's edit, not to the choice.
        thumbnail = (value(Bool.self, .thumbnailEnabled) ?? false) ? .automatic : .none
        captionAppearance = value(String.self, .captionAppearance).flatMap(CaptionAppearance.init(rawValue:)) ?? .standard
        captionPlacement = value(String.self, .captionPlacement).flatMap(CaptionPlacement.init(rawValue:)) ?? .lower
        captionSize = value(String.self, .captionSize).flatMap(CaptionSize.init(rawValue:)) ?? .medium
        logo = value(LogoChoice.self, .logo)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(resolutionPreset.rawValue, forKey: .resolutionPreset)
        try container.encode(bitRatePreset.rawValue, forKey: .bitRatePreset)
        try container.encode(captionsEnabled, forKey: .captionsEnabled)
        try container.encode(webVTTEnabled, forKey: .webVTTEnabled)
        try container.encode(eyeContactEnabled, forKey: .eyeContactEnabled)
        try container.encode(delivery.savesNamedCopy, forKey: .namedCopyEnabled)
        // Only which preset: its figures are those of the build that runs it.
        try container.encode(presetID, forKey: .presetID)
        try container.encode(audio.evenVolume, forKey: .evenVolume)
        try container.encode(audio.noiseReduction, forKey: .noiseReduction)
        try container.encode(aspectRatio.rawValue, forKey: .aspectRatio)
        try container.encode(thumbnail != .none, forKey: .thumbnailEnabled)
        try container.encode(captionAppearance.rawValue, forKey: .captionAppearance)
        try container.encode(captionPlacement.rawValue, forKey: .captionPlacement)
        try container.encode(captionSize.rawValue, forKey: .captionSize)
        // Only when there is one, so that an export without a logo is recorded as before.
        try container.encodeIfPresent(logo, forKey: .logo)
    }
}

nonisolated struct RecordingExportRecord: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    /// Nil while the export is still running.
    var outputFileName: String?
    var settings: RecordingExportSettings
    /// Empty if they could not be read.
    var cuts: [RecordingEditCut]
    /// Footage taken out of the cuts, kept apart so that it can be given back.
    var removals: [RecordingEditRemoval] = []
    /// The order the cuts played in, nil for the order of the recording.
    var order: [UUID]?
    /// Pictures that were over the video. Empty is not written.
    var images: [RecordingTimedImage] = []
    /// Cutaways that were over the picture. Empty is not written.
    var cutaways: [RecordingCutaway] = []
    /// Clips that were played in sequence. Empty is not written.
    var clips: [RecordingSequenceClip] = []
    var appBuild: String
    /// Whether a named copy was saved, in the take's folder or elsewhere.
    var madeNamedCopy = false
    /// Named copies of this export left in the take's folder.
    var copyFileNames: [String] = []

    init(
        date: Date = Date(),
        outputFileName: String? = nil,
        settings: RecordingExportSettings,
        cuts: [RecordingEditCut],
        removals: [RecordingEditRemoval] = [],
        order: [UUID]? = nil,
        images: [RecordingTimedImage] = [],
        cutaways: [RecordingCutaway] = [],
        clips: [RecordingSequenceClip] = [],
        appBuild: String
    ) {
        self.date = date
        self.outputFileName = outputFileName
        self.settings = settings
        self.cuts = cuts
        self.removals = removals
        self.order = order
        self.images = images
        self.cutaways = cutaways
        self.clips = clips
        self.appBuild = appBuild
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, outputFileName, settings, cuts, removals, order, images, cutaways, clips, appBuild, madeNamedCopy, copyFileNames
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            try? container.decodeIfPresent(type, forKey: key)
        }

        id = value(UUID.self, .id) ?? UUID()
        date = value(Date.self, .date) ?? .distantPast
        outputFileName = value(String.self, .outputFileName)
        settings = value(RecordingExportSettings.self, .settings) ?? .default
        cuts = value([RecordingEditCut].self, .cuts) ?? []
        removals = value([RecordingEditRemoval].self, .removals) ?? []
        order = value([UUID].self, .order)
        images = value(LossyList<RecordingTimedImage>.self, .images)?.items ?? []
        cutaways = value(LossyList<RecordingCutaway>.self, .cutaways)?.items ?? []
        clips = value(LossyList<RecordingSequenceClip>.self, .clips)?.items ?? []
        appBuild = value(String.self, .appBuild) ?? ""
        madeNamedCopy = value(Bool.self, .madeNamedCopy) ?? false
        copyFileNames = value([String].self, .copyFileNames) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(date, forKey: .date)
        try container.encodeIfPresent(outputFileName, forKey: .outputFileName)
        try container.encode(settings, forKey: .settings)
        try container.encode(cuts, forKey: .cuts)
        try container.encode(removals, forKey: .removals)
        try container.encodeIfPresent(order, forKey: .order)
        // Only when there are some, so that an export without is recorded as before.
        if !images.isEmpty { try container.encode(images, forKey: .images) }
        if !cutaways.isEmpty { try container.encode(cutaways, forKey: .cutaways) }
        if !clips.isEmpty { try container.encode(clips, forKey: .clips) }
        try container.encode(appBuild, forKey: .appBuild)
        try container.encode(madeNamedCopy, forKey: .madeNamedCopy)
        try container.encode(copyFileNames, forKey: .copyFileNames)
    }
}

nonisolated extension RecordingExportRecord {
    /// The edit that was exported, nil if its cuts could not be read.
    var decision: RecordingEditDecision? {
        cuts.isEmpty ? nil : RecordingEditDecision(
            cuts: cuts, removals: removals, order: order, images: images, cutaways: cutaways, clips: clips
        )
    }
}

nonisolated struct RecordingExportHistory: Equatable, Sendable {
    static let currentVersion = 1
    static let fileSuffix = "_export.json"

    /// Oldest first.
    var exports: [RecordingExportRecord] = []

    /// The latest export that finished.
    var lastExport: RecordingExportRecord? {
        exports.last { $0.outputFileName != nil }
    }

    func record(forOutputFileName fileName: String) -> RecordingExportRecord? {
        exports.last { $0.outputFileName == fileName }
    }

    /// The history of a take wherever it currently is, or where it will be
    /// written: beside the recording.
    static func url(
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> URL {
        RecordingTakeSidecar.url(
            suffix: fileSuffix,
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory,
            fileManager: fileManager
        )
    }

    /// Nil when there is no history that this build can read.
    static func read(
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> RecordingExportHistory? {
        let fileURL = url(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory, fileManager: fileManager)
        guard case .loaded(let history) = load(fileURL, fileManager: fileManager) else { return nil }
        return history
    }

    /// Notes an export that is about to start.
    /// - Returns: False if nothing was written.
    @discardableResult
    static func begin(
        _ record: RecordingExportRecord,
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        update(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory, fileManager: fileManager) {
            $0.exports.append(record)
        }
    }

    /// Names the file an export produced, or forgets the export if it failed.
    @discardableResult
    static func finish(
        id: RecordingExportRecord.ID,
        outputFileName: String?,
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        update(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory, fileManager: fileManager) { history in
            guard let index = history.exports.firstIndex(where: { $0.id == id }) else { return }
            if let outputFileName {
                history.exports[index].outputFileName = outputFileName
            } else {
                history.exports.remove(at: index)
            }
        }
    }

    /// Notes that an export saved a named copy, and any of its files that were
    /// left in the take's folder.
    @discardableResult
    static func addCopies(
        _ fileNames: [String],
        id: RecordingExportRecord.ID,
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        update(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory, fileManager: fileManager) { history in
            guard let index = history.exports.firstIndex(where: { $0.id == id }) else { return }
            history.exports[index].madeNamedCopy = true
            history.exports[index].copyFileNames += fileNames
        }
    }

    /// Every named copy that the histories in a take's folder list.
    static func copyFileNames(
        inSessionDirectory sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> Set<String> {
        let directories = [
            sessionDirectory,
            sessionDirectory.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
        ]
        var names = Set<String>()
        for directory in directories {
            let contents = (try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            for url in contents where url.lastPathComponent.hasSuffix(fileSuffix) {
                guard case .loaded(let history) = load(url, fileManager: fileManager) else { continue }
                names.formUnion(history.exports.flatMap(\.copyFileNames))
            }
        }
        return names
    }

    private enum LoadResult {
        case loaded(RecordingExportHistory)
        case missing
        /// Written by a newer build, or not understood. It must not be rewritten.
        case unreadable
    }

    private struct File: Codable {
        var version: Int
        var exports: [Entry]

        /// One damaged entry should not hide the others.
        struct Entry: Codable {
            var record: RecordingExportRecord?

            init(_ record: RecordingExportRecord) {
                self.record = record
            }

            init(from decoder: Decoder) throws {
                record = try? RecordingExportRecord(from: decoder)
            }

            func encode(to encoder: Encoder) throws {
                try record?.encode(to: encoder)
            }
        }
    }

    private struct Version: Decodable {
        var version: Int
    }

    private static func load(_ url: URL, fileManager: FileManager) -> LoadResult {
        guard fileManager.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        // An empty file holds nothing to lose.
        guard !data.isEmpty else { return .missing }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let version = try? decoder.decode(Version.self, from: data).version,
              version <= currentVersion,
              let file = try? decoder.decode(File.self, from: data)
        else {
            return .unreadable
        }
        return .loaded(RecordingExportHistory(exports: file.exports.compactMap(\.record)))
    }

    private static func update(
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager,
        _ change: (inout RecordingExportHistory) -> Void
    ) -> Bool {
        let fileURL = url(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory, fileManager: fileManager)
        var history: RecordingExportHistory
        switch load(fileURL, fileManager: fileManager) {
        case .loaded(let loaded):
            history = loaded
        case .missing:
            history = RecordingExportHistory()
        case .unreadable:
            print("⚠️  Export history left as it is, this build cannot read it: \(fileURL.lastPathComponent)")
            return false
        }
        change(&history)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let file = File(version: currentVersion, exports: history.exports.map(File.Entry.init))
            try encoder.encode(file).write(to: fileURL, options: .atomic)
            return true
        } catch {
            print("⚠️  Failed to save the export history: \(error.localizedDescription)")
            return false
        }
    }
}
