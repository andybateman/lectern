//
//  LogoLibrary.swift
//  Lectern
//
//  The logos a person has set up, kept as user data in Application Support
//  (Lectern/Logos): logos.json lists the presets and each preset has its image
//  beside it as a PNG. A logo is the person's own mark, used across projects,
//  so it never goes into a project folder or the repository.
//

import CoreGraphics
import Foundation

nonisolated struct LogoPreset: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var name: String
    /// The PNG, in the library's folder.
    var file: String
    var corner: LogoCorner
    var width: Double
    var margin: Double
    var opacity: Double

    init(
        id: String = UUID().uuidString,
        name: String,
        file: String,
        placement: LogoPlacementSettings = LogoPlacementSettings()
    ) {
        self.id = id
        self.name = name
        self.file = file
        corner = placement.corner
        width = placement.width
        margin = placement.margin
        opacity = placement.opacity
    }

    var placement: LogoPlacementSettings {
        get { LogoPlacementSettings(corner: corner, width: width, margin: margin, opacity: opacity).clamped }
        set {
            let value = newValue.clamped
            (corner, width, margin, opacity) = (value.corner, value.width, value.margin, value.opacity)
        }
    }
}

/// The logo an export uses: which preset, and its name for the note when it
/// has gone. Saved with the export so that Re-export repeats it.
nonisolated struct LogoChoice: Codable, Equatable, Sendable {
    var presetID: String
    var name: String
    /// Whether the logo stays on over clips played in sequence with the take,
    /// such as an intro or an outro, which usually carry their own mark. Off
    /// unless ticked, and only written when it is.
    var showsOverClips = false

    init(presetID: String, name: String, showsOverClips: Bool = false) {
        self.presetID = presetID
        self.name = name
        self.showsOverClips = showsOverClips
    }

    private enum CodingKeys: String, CodingKey {
        case presetID, name, showsOverClips
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        presetID = try container.decode(String.self, forKey: .presetID)
        name = try container.decode(String.self, forKey: .name)
        showsOverClips = (try? container.decodeIfPresent(Bool.self, forKey: .showsOverClips)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(presetID, forKey: .presetID)
        try container.encode(name, forKey: .name)
        if showsOverClips { try container.encode(true, forKey: .showsOverClips) }
    }
}

nonisolated enum LogoLibraryError: Error, Equatable, LocalizedError, Sendable {
    case unknownPreset
    case couldNotSave

    var errorDescription: String? {
        switch self {
        case .unknownPreset: return "That logo is no longer in the list."
        case .couldNotSave: return "The logo list could not be saved."
        }
    }
}

nonisolated struct LogoLibrary: Sendable {
    static let currentVersion = 1
    static let fileName = "logos.json"

    let directory: URL

    init(directory: URL = LogoLibrary.defaultDirectory) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("Lectern", isDirectory: true)
            .appendingPathComponent("Logos", isDirectory: true)
    }

    private var listURL: URL { directory.appendingPathComponent(Self.fileName) }

    private struct File: Codable {
        var version: Int
        var presets: [LogoPreset]
    }

    struct Loaded: Equatable, Sendable {
        var presets: [LogoPreset]
        /// A list that could not be read was set aside under this name.
        var setAsideFile: String?
    }

    /// The presets. A list that cannot be read is kept under another name and
    /// a new one started, so nothing is lost and nothing stops working.
    func load(fileManager: FileManager = .default) -> Loaded {
        guard let data = try? Data(contentsOf: listURL) else { return Loaded(presets: [], setAsideFile: nil) }
        if !data.isEmpty,
           let file = try? JSONDecoder().decode(File.self, from: data),
           file.version <= Self.currentVersion {
            return Loaded(presets: file.presets, setAsideFile: nil)
        }
        guard !data.isEmpty else { return Loaded(presets: [], setAsideFile: nil) }
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = "logos-unreadable-\(stamp).json"
        try? fileManager.moveItem(at: listURL, to: directory.appendingPathComponent(aside))
        return Loaded(presets: [], setAsideFile: aside)
    }

    var presets: [LogoPreset] { load().presets }

    func preset(id: String) -> LogoPreset? {
        presets.first { $0.id == id }
    }

    /// The image file of a preset, nil when it is not there.
    func imageURL(for preset: LogoPreset, fileManager: FileManager = .default) -> URL? {
        let url = directory.appendingPathComponent(preset.file)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    /// Adds a logo from a picture, an SVG or a PDF, stored as a PNG.
    @discardableResult
    func add(name: String, from source: URL) throws -> LogoPreset {
        let converted = try OverlayImageLoader.convertedToPNG(from: source)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let file = "\(id).png"
        try converted.png.write(to: directory.appendingPathComponent(file), options: .atomic)
        let preset = LogoPreset(id: id, name: name, file: file)
        var all = presets
        all.append(preset)
        try save(all)
        return preset
    }

    /// Changes the name or the placement of a preset. Its picture stays.
    func update(_ preset: LogoPreset) throws {
        var all = presets
        guard let index = all.firstIndex(where: { $0.id == preset.id }) else { throw LogoLibraryError.unknownPreset }
        var next = preset
        next.file = all[index].file
        next.placement = preset.placement
        all[index] = next
        try save(all)
    }

    func rename(id: String, to name: String) throws {
        guard var preset = preset(id: id) else { throw LogoLibraryError.unknownPreset }
        preset.name = name
        try update(preset)
    }

    func delete(id: String) throws {
        var all = presets
        guard let index = all.firstIndex(where: { $0.id == id }) else { throw LogoLibraryError.unknownPreset }
        let removed = all.remove(at: index)
        try save(all)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(removed.file))
    }

    private func save(_ presets: [LogoPreset]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoder.encode(File(version: Self.currentVersion, presets: presets))
                .write(to: listURL, options: .atomic)
        } catch {
            throw LogoLibraryError.couldNotSave
        }
    }

    /// What an export needs of a chosen logo, or the reason it cannot have it.
    enum Resolution {
        case ready(ResolvedLogo)
        /// Gone, or its picture is: the export carries on without it and says so.
        case missing(note: String)
    }

    func resolve(_ choice: LogoChoice) -> Resolution {
        guard let preset = preset(id: choice.presetID) else {
            return .missing(note: "The logo \"\(choice.name)\" is no longer in the list, so the export has none.")
        }
        guard let url = imageURL(for: preset), let image = OverlayImageLoader.cgImage(fromPNGAt: url) else {
            return .missing(note: "The picture of the logo \"\(preset.name)\" is missing, so the export has none.")
        }
        return .ready(ResolvedLogo(name: preset.name, image: image, placement: preset.placement))
    }
}

/// A logo ready to be drawn into an export.
nonisolated struct ResolvedLogo: @unchecked Sendable {
    var name: String
    var image: CGImage
    var placement: LogoPlacementSettings

    var aspect: Double {
        Double(image.width) / Double(max(image.height, 1))
    }
}
