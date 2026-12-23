//
//  RecordingClipSource.swift
//  Lectern
//
//  Another take's picture, named so that it can be found again. It is the
//  take folder's name and the recording's file name, never a path, so it
//  survives a renamed page, a renamed project, a project moved elsewhere and a
//  take that has moved into raw_data. Only the picture is used.
//

import AVFoundation
import Foundation

nonisolated struct RecordingClipSource: Codable, Equatable, Sendable {
    /// How far a file's length may differ from the one noted when it was added
    /// before it counts as a different file.
    static let lengthTolerance = 0.5

    /// The take folder's name as it was when the clip was added.
    var folder: String
    /// The recording's file name, such as `CameraRecord_2026-12-09_21-30-00.mov`.
    var file: String
    /// What to call it when its file is gone.
    var label: String
    /// Seconds when it was added, to notice a replaced file.
    var length: Double?

    init(folder: String, file: String, label: String? = nil, length: Double? = nil) {
        self.folder = folder
        self.file = file
        self.label = label ?? Self.defaultLabel(folder: folder, file: file)
        self.length = length
    }

    private enum CodingKeys: String, CodingKey {
        case folder, file, label, length
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        folder = try container.decode(String.self, forKey: .folder)
        file = try container.decode(String.self, forKey: .file)
        label = (try? container.decodeIfPresent(String.self, forKey: .label)) ?? Self.defaultLabel(folder: folder, file: file)
        length = try? container.decodeIfPresent(Double.self, forKey: .length)
    }

    /// The page the take was made for: what follows "<project> - " in the
    /// folder's name.
    static func pageName(ofFolder folder: String) -> String {
        guard let range = folder.range(of: " - ") else { return folder }
        return String(folder[range.upperBound...])
    }

    private static func defaultLabel(folder: String, file: String) -> String {
        let page = pageName(ofFolder: folder)
        return page.isEmpty ? file : page
    }

    // MARK: - Finding the file

    /// Where a source's file is.
    enum Resolution: Equatable, Sendable {
        /// The file, and it is the length it was.
        case found(URL)
        /// A file of that name, but not the length it was: not used.
        case changed(URL)
        case missing

        /// The file to read, if it is the one that was added.
        var url: URL? {
            if case .found(let url) = self { return url }
            return nil
        }
    }

    /// Looks in the folder it was added from (raw_data first, as a take's other
    /// files are), then for the file name in any other take folder of the
    /// project, which covers a folder renamed in Finder.
    /// - Parameters:
    ///   - projectURL: The project's folder, the parent of the take folders.
    ///   - durationOf: Seconds in a file, nil if it cannot be read.
    func resolve(
        inProject projectURL: URL,
        fileManager: FileManager = .default,
        durationOf: (URL) async -> Double? = { await Self.probe($0)?.duration }
    ) async -> Resolution {
        var folders = [folder]
        folders += RecordingTakeDiscovery.takeFolderNames(in: projectURL, fileManager: fileManager).filter { $0 != folder }

        var changed: URL?
        for name in folders {
            let directory = projectURL.appendingPathComponent(name, isDirectory: true)
            let candidates = [
                directory.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
                    .appendingPathComponent(file),
                directory.appendingPathComponent(file)
            ]
            for candidate in candidates where fileManager.fileExists(atPath: candidate.path) {
                guard let length else { return .found(candidate) }
                if let seconds = await durationOf(candidate), abs(seconds - length) <= Self.lengthTolerance {
                    return .found(candidate)
                }
                changed = changed ?? candidate
            }
        }
        return changed.map(Resolution.changed) ?? .missing
    }

    // MARK: - Reading the file

    /// What a picture file is, as far as a cutaway cares.
    struct Probe: Equatable, Sendable {
        var duration: Double
        /// The picture as it is stored. A cutaway reads stored pixels.
        var size: CGSize
        /// False if the file asks to be turned or flipped when shown, which
        /// the reader would not do.
        var isUpright: Bool
    }

    /// Nil if the file has no picture or cannot be read.
    static func probe(_ url: URL) async -> Probe? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform)
        else { return nil }
        return Probe(duration: duration.seconds, size: size, isUpright: transform.isIdentity)
    }
}

/// How a clip is put into a frame of another shape.
nonisolated enum RecordingClipFit: String, Codable, Sendable {
    /// Covers the frame and crops what overhangs.
    case fill
    /// Shows all of it, with black bars where it does not reach.
    case fit
}

/// Where a take is used as a clip by another.
nonisolated enum RecordingClipUsage {
    struct User: Equatable, Sendable {
        /// The take folder of the take that uses it.
        var folder: String
        /// The page that take belongs to, as its folder is named.
        var page: String
    }

    /// The takes of the project, other than `file`'s own, that use `file` as a
    /// cutaway or a clip in their saved edit or their last export. Quick: it reads two
    /// small files for each take and never opens a video.
    static func takesUsing(
        file: String,
        inProject projectURL: URL,
        fileManager: FileManager = .default
    ) -> [User] {
        var users: [User] = []
        for folder in RecordingTakeDiscovery.takeFolderNames(in: projectURL, fileManager: fileManager) {
            let directory = projectURL.appendingPathComponent(folder, isDirectory: true)
            let directories = [
                directory.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true),
                directory
            ]
            let ownStem = (file as NSString).deletingPathExtension
            let found = directories.contains { place in
                let names = (try? fileManager.contentsOfDirectory(atPath: place.path)) ?? []
                // A take's own files never count: a take cannot be a clip in itself.
                return names.filter { !$0.hasPrefix(ownStem) }.contains { name in
                    sidecarUses(file, at: place.appendingPathComponent(name), named: name)
                }
            }
            if found {
                users.append(User(folder: folder, page: RecordingClipSource.pageName(ofFolder: folder)))
            }
        }
        return users
    }

    /// The takes that use a recording, found from the recording's own place:
    /// its folder sits in the project's folder.
    static func takesUsing(recordingAt recordingURL: URL, fileManager: FileManager = .default) -> [User] {
        let session = RecordingTimedImageFiles.sessionDirectory(forRecordingAt: recordingURL)
        return takesUsing(
            file: recordingURL.lastPathComponent,
            inProject: session.deletingLastPathComponent(),
            fileManager: fileManager
        )
    }

    /// The line the delete confirmation adds, nil when nothing uses the take.
    static func warning(for users: [User]) -> String? {
        var pages: [String] = []
        for user in users where !pages.contains(user.page) {
            pages.append(user.page)
        }
        return pages.isEmpty ? nil : "Used as a clip in: \(pages.joined(separator: ", "))."
    }

    private static func sidecarUses(_ file: String, at url: URL, named name: String) -> Bool {
        let isEdit = name.hasSuffix(RecordingEditDraft.fileSuffix)
        let isExport = name.hasSuffix(RecordingExportHistory.fileSuffix)
        guard isEdit || isExport, let data = try? Data(contentsOf: url) else { return false }
        let decoder = JSONDecoder()
        let edits: [ClipUsageEdit]
        if isEdit {
            edits = (try? decoder.decode(ClipUsageEdit.self, from: data)).map { [$0] } ?? []
        } else {
            // Only the last export of the take: older ones no longer say what is wanted.
            edits = (try? decoder.decode(ClipUsageExports.self, from: data)).map { Array($0.exports.suffix(1)) } ?? []
        }
        return edits.contains { edit in
            edit.cutaways.contains { $0.source.file == file } || edit.clips.contains { $0.source.file == file }
        }
    }
}

/// What the scan reads of a saved edit or an export record: the cutaways and
/// the clips played in sequence.
private nonisolated struct ClipUsageEdit: Decodable {
    var cutaways: [RecordingCutaway]
    var clips: [RecordingSequenceClip]

    private enum CodingKeys: String, CodingKey { case cutaways, clips }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cutaways = (try? container.decodeIfPresent(LossyList<RecordingCutaway>.self, forKey: .cutaways))?.items ?? []
        clips = (try? container.decodeIfPresent(LossyList<RecordingSequenceClip>.self, forKey: .clips))?.items ?? []
    }
}

/// An export history, as far as the scan reads it.
private nonisolated struct ClipUsageExports: Decodable {
    var exports: [ClipUsageEdit]

    private enum CodingKeys: String, CodingKey { case exports }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exports = (try? container.decodeIfPresent(LossyList<ClipUsageEdit>.self, forKey: .exports))?.items ?? []
    }
}
