//
//  RecordingTimedImage.swift
//  Lectern
//
//  A picture shown over the video for a stretch of the take, with a place,
//  a size and a fade. It is part of the edit, so it undoes, is saved with the
//  edit and repeated by Re-export. Its stretch is in the take's own seconds,
//  so it stays with the words it sits on when a pause is cut out earlier. The
//  picture is a PNG kept beside the take.
//

import CryptoKit
import Foundation

nonisolated struct RecordingTimedImage: Identifiable, Codable, Equatable, Sendable {
    static let widthRange = 0.04...0.9
    static let defaultFade = 0.3
    static let defaultLength = 4.0
    static let minimumLength = 0.2

    var id: UUID
    /// The PNG beside the take, `<take>_image_<hash8>.png`.
    var file: String
    /// The name it was picked by, shown in the timeline.
    var label: String
    var span: RecordingTimeSpan
    var anchor: OverlayAnchor
    /// Right and down from the anchor, as fractions of the safe area.
    var offsetX: Double
    var offsetY: Double
    /// A fraction of the frame's shorter side.
    var width: Double
    var opacity: Double
    /// Seconds.
    var fadeIn: Double
    var fadeOut: Double

    init(
        id: UUID = UUID(),
        file: String,
        label: String,
        span: RecordingTimeSpan,
        anchor: OverlayAnchor = .center,
        offsetX: Double = 0,
        offsetY: Double = 0,
        width: Double = 0.3,
        opacity: Double = 1,
        fadeIn: Double = RecordingTimedImage.defaultFade,
        fadeOut: Double = RecordingTimedImage.defaultFade
    ) {
        self.id = id
        self.file = file
        self.label = label
        self.span = span
        self.anchor = anchor
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.width = width
        self.opacity = opacity
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self = clamped
    }

    /// Every number inside what it can be.
    var clamped: RecordingTimedImage {
        var next = self
        next.width = min(max(width, Self.widthRange.lowerBound), Self.widthRange.upperBound)
        next.opacity = min(max(opacity, 0), 1)
        next.offsetX = min(max(offsetX, -1), 1)
        next.offsetY = min(max(offsetY, -1), 1)
        next.fadeIn = min(max(fadeIn, 0), 5)
        next.fadeOut = min(max(fadeOut, 0), 5)
        return next
    }

    private enum CodingKeys: String, CodingKey {
        case id, file, label, span, anchor, offsetX, offsetY, width, opacity, fadeIn, fadeOut
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            try? container.decodeIfPresent(type, forKey: key)
        }

        // Without its picture and its stretch there is nothing to show.
        file = try container.decode(String.self, forKey: .file)
        span = try container.decode(RecordingTimeSpan.self, forKey: .span)
        id = value(UUID.self, .id) ?? UUID()
        label = value(String.self, .label) ?? file
        anchor = value(OverlayAnchor.self, .anchor) ?? .center
        offsetX = value(Double.self, .offsetX) ?? 0
        offsetY = value(Double.self, .offsetY) ?? 0
        width = value(Double.self, .width) ?? 0.3
        opacity = value(Double.self, .opacity) ?? 1
        fadeIn = value(Double.self, .fadeIn) ?? Self.defaultFade
        fadeOut = value(Double.self, .fadeOut) ?? Self.defaultFade
        self = clamped
    }
}

/// A list in which one entry that cannot be read does not lose the others.
nonisolated struct LossyList<Element: Decodable>: Decodable {
    var items: [Element]

    private struct Slot: Decodable {
        var value: Element?

        init(from decoder: Decoder) throws {
            value = try? Element(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [Element] = []
        while !container.isAtEnd {
            if let value = try container.decode(Slot.self).value { items.append(value) }
        }
        self.items = items
    }
}

/// The picture files of timed images, kept beside the take.
nonisolated enum RecordingTimedImageFiles {
    static let infix = "_image_"

    struct Stored: Equatable, Sendable {
        var file: String
        var label: String
        var size: CGSize
    }

    /// Where an image file is, wherever the take's files currently are.
    static func url(forFile file: String, recordingURL: URL, sessionDirectory: URL, fileManager: FileManager = .default) -> URL? {
        let besideTake = recordingURL.deletingLastPathComponent().appendingPathComponent(file)
        let candidates = [
            sessionDirectory
                .appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
                .appendingPathComponent(file),
            besideTake,
            sessionDirectory.appendingPathComponent(file)
        ]
        return candidates.first { fileManager.fileExists(atPath: $0.path) }
    }

    /// The take's folder, from where its recording is: the recording may have
    /// moved into `raw_data` inside it.
    static func sessionDirectory(forRecordingAt recordingURL: URL) -> URL {
        let folder = recordingURL.deletingLastPathComponent()
        return folder.lastPathComponent == RecordingArtifactOrganizer.rawDataDirectoryName
            ? folder.deletingLastPathComponent()
            : folder
    }

    /// Copies a picture in beside the take as a PNG named for its content, so
    /// that adding the same picture twice keeps one file. The original is not
    /// changed.
    static func store(
        _ source: URL,
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> Stored {
        let converted = try OverlayImageLoader.convertedToPNG(from: source)
        let digest = SHA256.hash(data: converted.png).map { String(format: "%02x", $0) }.joined().prefix(8)
        let stem = recordingURL.deletingPathExtension().lastPathComponent
        let file = "\(stem)\(infix)\(digest).png"
        if url(forFile: file, recordingURL: recordingURL, sessionDirectory: sessionDirectory, fileManager: fileManager) == nil {
            let destination = recordingURL.deletingLastPathComponent().appendingPathComponent(file)
            try converted.png.write(to: destination, options: .atomic)
        }
        return Stored(file: file, label: source.deletingPathExtension().lastPathComponent, size: converted.size)
    }
}
