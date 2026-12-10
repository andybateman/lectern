//
//  CaptionSpeechModelStore.swift
//  Lectern
//
//  Checking, installing and removing the files of a downloaded speech model.
//  Files are gathered in a folder beside the install folder and only moved into
//  place once every one of them matches its hash, so a half or damaged model is
//  never installed.
//
//  The install folder may be a link to a copy placed by hand. Installing and
//  removing act on the link itself and leave what it points to alone.
//

import CryptoKit
import Foundation

nonisolated enum CaptionSpeechModelError: LocalizedError, Equatable {
    case damaged(String)
    case mismatch(String)
    case incompleteFolder
    case notEnoughSpace(Int)

    var errorDescription: String? {
        switch self {
        case .damaged(let name):
            return "The English speech model is damaged (\(name)). Remove it in Settings and download it again"
        case .mismatch(let name):
            return "\(name) did not match, so nothing was installed"
        case .incompleteFolder:
            return "That folder does not hold all of the model's files"
        case .notEnoughSpace(let bytes):
            let needed = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            return "Not enough disk space: \(needed) is needed"
        }
    }
}

nonisolated enum CaptionSpeechModelStore {
    private static let readSize = 4 * 1_024 * 1_024

    /// Where files are gathered before they are installed.
    static func partialDirectory(for directory: URL) -> URL {
        directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + ".partial", isDirectory: true)
    }

    private static func byteCount(of url: URL) -> Int? {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    /// Whether every file is there at its full size. Their contents are not read.
    static func isComplete(_ files: [CaptionSpeechModelFile], in directory: URL) -> Bool {
        files.allSatisfy { byteCount(of: directory.appendingPathComponent($0.name)) == $0.byteCount }
    }

    /// Whether the file has the size and the SHA-256 expected of it.
    static func matches(_ url: URL, _ file: CaptionSpeechModelFile) throws -> Bool {
        guard byteCount(of: url) == file.byteCount else { return false }

        let handle = try FileHandle(forReadingFrom: url.resolvingSymlinksInPath())
        defer { try? handle.close() }

        var hash = SHA256()
        var isAtEnd = false
        while !isAtEnd {
            try Task.checkCancellation()
            try autoreleasepool {
                if let data = try handle.read(upToCount: readSize), !data.isEmpty {
                    hash.update(data: data)
                } else {
                    isAtEnd = true
                }
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
    }

    /// Reads every file and throws for the first that is not what it should be.
    static func verify(_ files: [CaptionSpeechModelFile], in directory: URL) throws {
        for file in files {
            guard try matches(directory.appendingPathComponent(file.name), file) else {
                throw CaptionSpeechModelError.damaged(file.name)
            }
        }
    }

    /// Downloads what is not already gathered, smallest first so that a wrong
    /// address fails at once, and installs the model.
    ///
    /// - Parameters:
    ///   - requiredSpace: Free space asked for before anything is fetched.
    ///   - fetch: Gets one file and returns where it put it, on the same volume
    ///     as the folder given.
    @concurrent
    static func install(
        _ files: [CaptionSpeechModelFile],
        at directory: URL,
        requiredSpace: Int,
        availableSpace: @Sendable (URL) -> Int? = CaptionSpeechModelStore.availableSpace,
        fetch: @Sendable (CaptionSpeechModelFile, URL) async throws -> URL
    ) async throws {
        let fileManager = FileManager.default
        let partial = partialDirectory(for: directory)
        try fileManager.createDirectory(at: partial, withIntermediateDirectories: true)

        if let free = availableSpace(partial), free < requiredSpace {
            throw CaptionSpeechModelError.notEnoughSpace(requiredSpace)
        }

        for file in files.sorted(by: { $0.byteCount < $1.byteCount }) {
            try Task.checkCancellation()
            let target = partial.appendingPathComponent(file.name)
            if try matches(target, file) { continue }
            try? fileManager.removeItem(at: target)

            let fetched = try await fetch(file, partial)
            guard try matches(fetched, file) else {
                try? fileManager.removeItem(at: fetched)
                throw CaptionSpeechModelError.mismatch(file.name)
            }
            try fileManager.moveItem(at: fetched, to: target)
        }

        try moveIntoPlace(files, from: partial, to: directory)
    }

    /// Installs a copy of the model found in `source`, or in a folder just
    /// inside it as an unpacked download has. The source is left as it was.
    @concurrent
    static func importFolder(
        _ source: URL,
        files: [CaptionSpeechModelFile],
        to directory: URL
    ) async throws {
        let fileManager = FileManager.default
        let inside = (try? fileManager.contentsOfDirectory(
            at: source,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        )) ?? []
        guard let found = ([source] + inside).first(where: { isComplete(files, in: $0) }) else {
            throw CaptionSpeechModelError.incompleteFolder
        }

        let partial = partialDirectory(for: directory)
        try fileManager.createDirectory(at: partial, withIntermediateDirectories: true)

        for file in files {
            try Task.checkCancellation()
            // Copying a link would only copy the link.
            let original = found.appendingPathComponent(file.name).resolvingSymlinksInPath()
            let target = partial.appendingPathComponent(file.name)
            if original.path != target.resolvingSymlinksInPath().path {
                try? fileManager.removeItem(at: target)
                // A clone on the same volume, so it takes no extra space.
                try fileManager.copyItem(at: original, to: target)
            }
            guard try matches(target, file) else {
                try? fileManager.removeItem(at: target)
                throw CaptionSpeechModelError.mismatch(file.name)
            }
        }

        try moveIntoPlace(files, from: partial, to: directory)
    }

    /// Removes the installed model and anything half fetched.
    static func remove(at directory: URL) throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(atPath: partialDirectory(for: directory).path)
        // The path, without a trailing slash, names a link and not its target.
        guard (try? fileManager.attributesOfItem(atPath: directory.path)) != nil else { return }
        try fileManager.removeItem(atPath: directory.path)
    }

    @Sendable static func availableSpace(at url: URL) -> Int? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map { Int($0) }
    }

    private static func moveIntoPlace(
        _ files: [CaptionSpeechModelFile],
        from partial: URL,
        to directory: URL
    ) throws {
        let fileManager = FileManager.default
        // Leftovers of stopped downloads do not belong in the model.
        let wanted = Set(files.map(\.name))
        for name in try fileManager.contentsOfDirectory(atPath: partial.path) where !wanted.contains(name) {
            try? fileManager.removeItem(at: partial.appendingPathComponent(name))
        }

        // Replaces a damaged copy, or the link to one.
        try? fileManager.removeItem(atPath: directory.path)
        try fileManager.moveItem(atPath: partial.path, toPath: directory.path)
    }
}
