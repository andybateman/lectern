import Foundation

struct RecordingTake: Identifiable {
    let takeNumber: Int
    let capturedOutput: CapturedRecordingOutput
    let createdAt: Date?
    let sessionDirectoryName: String

    var id: String {
        capturedOutput.outputURL.standardizedFileURL.path
    }
}

enum RecordingTakeDiscovery {
    /// The takes of one page, found by the name of their folders alone.
    static func takes(
        projectURL: URL,
        projectTitle: String,
        markdownTitle: String,
        fileManager: FileManager = .default
    ) -> [RecordingTake] {
        let names = takeFolderNames(in: projectURL, fileManager: fileManager).filter {
            folderName($0, belongsToPageTitled: markdownTitle, inProjectTitled: projectTitle)
        }
        return takes(inFolders: names, of: projectURL, fileManager: fileManager)
    }

    /// The takes of the page at `pageIndex`, and the takes of the project that
    /// belong to no page that can be told. A page keeps its takes through a
    /// rename of the page or the project: see `RecordingTakeFolders`.
    static func takes(
        projectURL: URL,
        projectTitle: String,
        pages: [RecordingTakeFolderPage],
        pageIndex: Int,
        fileManager: FileManager = .default
    ) -> (page: [RecordingTake], unmatched: [RecordingTake]) {
        let assignment = assignment(
            projectURL: projectURL,
            projectTitle: projectTitle,
            pages: pages,
            fileManager: fileManager
        )
        return (
            takes(inFolders: assignment.folders[pageIndex] ?? [], of: projectURL, fileManager: fileManager),
            takes(inFolders: assignment.unmatched, of: projectURL, fileManager: fileManager)
        )
    }

    static func assignment(
        projectURL: URL,
        projectTitle: String,
        pages: [RecordingTakeFolderPage],
        fileManager: FileManager = .default
    ) -> RecordingTakeFolderAssignment {
        RecordingTakeFolders.assign(
            folderNames: takeFolderNames(in: projectURL, fileManager: fileManager),
            projectTitle: projectTitle,
            pages: pages,
            claims: RecordingTakeFolderClaims.read(forProjectAt: projectURL),
            scriptText: { name in savedScript(inFolder: projectURL.appendingPathComponent(name), fileManager: fileManager) }
        )
    }

    /// The folders of the project that hold a take.
    nonisolated static func takeFolderNames(in projectURL: URL, fileManager: FileManager = .default) -> [String] {
        let directories = ((try? fileManager.contentsOfDirectory(
            at: projectURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? [])
        return directories
            .filter { url in
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return false }
                let rawData = url.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
                return [rawData, url].contains { !primaryScreenRecordingURLs(in: $0, fileManager: fileManager).isEmpty }
            }
            .map(\.lastPathComponent)
            .sorted()
    }

    /// The script saved with a take in the folder, from any of its takes.
    private static func savedScript(inFolder folder: URL, fileManager: FileManager) -> String? {
        let rawData = folder.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
        for directory in [rawData, folder] {
            let files = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
            for file in files.sorted() where file.hasSuffix(RecordingCaptionScript.fileSuffix) {
                if let text = try? String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8) {
                    return text
                }
            }
        }
        return nil
    }

    static func takes(
        inFolders names: [String],
        of projectURL: URL,
        fileManager: FileManager
    ) -> [RecordingTake] {
        let sessionDirectories = names.map { projectURL.appendingPathComponent($0, isDirectory: true) }

        var discovered: [(output: CapturedRecordingOutput, createdAt: Date?, sessionName: String)] = []
        var seenPaths = Set<String>()

        for sessionDirectory in sessionDirectories {
            let rawDataDirectory = sessionDirectory.appendingPathComponent(
                RecordingArtifactOrganizer.rawDataDirectoryName,
                isDirectory: true
            )
            for directory in [rawDataDirectory, sessionDirectory] {
                for outputURL in primaryScreenRecordingURLs(in: directory, fileManager: fileManager) {
                    let path = outputURL.standardizedFileURL.path
                    guard !seenPaths.contains(path),
                          let output = CapturedRecordingOutput(discovering: outputURL, fileManager: fileManager)
                    else {
                        continue
                    }

                    seenPaths.insert(path)
                    discovered.append((
                        output: output,
                        createdAt: creationDate(for: outputURL),
                        sessionName: sessionDirectory.lastPathComponent
                    ))
                }
            }
        }

        let chronological = discovered.sorted { lhs, rhs in
            switch (lhs.createdAt, rhs.createdAt) {
            case let (lhsDate?, rhsDate?):
                return lhsDate < rhsDate
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.output.outputURL.path.localizedStandardCompare(rhs.output.outputURL.path) == .orderedAscending
            }
        }

        return chronological
            .enumerated()
            .map { index, item in
                RecordingTake(
                    takeNumber: index + 1,
                    capturedOutput: item.output,
                    createdAt: item.createdAt,
                    sessionDirectoryName: item.sessionName
                )
            }
            .sorted { lhs, rhs in
                switch (lhs.createdAt, rhs.createdAt) {
                case let (lhsDate?, rhsDate?):
                    return lhsDate > rhsDate
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return lhs.takeNumber > rhs.takeNumber
                }
            }
    }

    private nonisolated static func primaryScreenRecordingURLs(in directory: URL, fileManager: FileManager) -> [URL] {
        guard fileManager.fileExists(atPath: directory.path) else { return [] }

        return ((try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? [])
        .filter { isPrimaryScreenRecordingFile($0) }
        .sorted { lhs, rhs in
            let lhsDate = creationDate(for: lhs) ?? .distantPast
            let rhsDate = creationDate(for: rhs) ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate < rhsDate
            }
            return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
        }
    }

    private nonisolated static func isPrimaryScreenRecordingFile(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "mov" else { return false }

        let stem = url.deletingPathExtension().lastPathComponent
        return RecordingTakeOutputName.isRecordingStem(stem)
            && !RecordingTakeOutputName.isGeneratedOutputStem(stem)
    }

    /// Whether a folder is named for the page: "<project> - <page>", or with
    /// any project name, and with or without the number a later take adds.
    nonisolated static func folderName(
        _ name: String,
        belongsToPageTitled pageTitle: String,
        inProjectTitled projectTitle: String
    ) -> Bool {
        let expectedSessionName = sanitizedRecordingPathComponent("\(projectTitle) - \(pageTitle)")
        let expectedPageSuffix = " - \(sanitizedRecordingPathComponent(pageTitle))"
        // The name as it is, then without the number a later take of the page
        // adds. Both, because a page title may itself end in a number.
        return [name, removingTakeFolderNumber(from: name)].contains {
            $0 == expectedSessionName || $0.hasSuffix(expectedPageSuffix)
        }
    }

    /// Later take folders of a page are numbered from 2.
    nonisolated static func removingTakeFolderNumber(from name: String) -> String {
        guard let range = name.range(of: #" ([2-9]|[1-9]\d+)$"#, options: .regularExpression) else {
            return name
        }

        return String(name[..<range.lowerBound])
    }

    private nonisolated static func creationDate(for url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate
    }

    nonisolated static func sanitizedRecordingPathComponent(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Untitled" }

        let illegalCharacters = CharacterSet(charactersIn: "/:\\?%*|\"<>")
            .union(.controlCharacters)
            .union(.newlines)

        let sanitizedScalars = trimmed.unicodeScalars.map { scalar -> String in
            illegalCharacters.contains(scalar) ? "-" : String(scalar)
        }

        let collapsed = sanitizedScalars
            .joined()
            .replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        if collapsed.isEmpty {
            return "Untitled"
        }

        return String(collapsed.prefix(80))
    }
}
