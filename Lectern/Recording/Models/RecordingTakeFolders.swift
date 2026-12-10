//
//  RecordingTakeFolders.swift
//  Lectern
//
//  Which take folders belong to which page. A take is recorded into a folder
//  named "<project> - <page>", and the page finds its takes by that name. A
//  rename of the page leaves the folder with the old name, so a page also
//  keeps a claim on its folders, by the page's ID, which a rename does not
//  change. The claims are kept in the project's .lectern folder.
//

import Foundation

/// One page of a project, as far as take folders are concerned.
nonisolated struct RecordingTakeFolderPage: Equatable, Sendable {
    /// The page's ID in the project file, or nil if it has none yet.
    var id: String?
    var title: String
    /// The words of the page, used to match a take that was read from them.
    /// Nil where they are not known.
    var text: String?
}

nonisolated struct RecordingTakeFolderAssignment: Equatable, Sendable {
    /// The folders of each page, by its position in the project.
    var folders: [Int: [String]] = [:]
    /// Folders that belong to no page that can be told.
    var unmatched: [String] = []
    /// Claims to keep, as a folder name and the ID of the page that has it.
    var claims: [String: String] = [:]
}

/// The claims of a project, in `.lectern/take-folders.json`.
nonisolated struct RecordingTakeFolderClaims: Codable, Equatable, Sendable {
    static let fileName = "take-folders.json"

    var version = 1
    /// Folder name to page ID.
    var pages: [String: String] = [:]

    static func url(forProjectAt projectURL: URL) -> URL {
        projectURL
            .appendingPathComponent(LecternProjectManifest.metadataDirectoryName, isDirectory: true)
            .appendingPathComponent(fileName)
    }

    static func read(forProjectAt projectURL: URL) -> RecordingTakeFolderClaims {
        guard let data = try? Data(contentsOf: url(forProjectAt: projectURL)),
              let claims = try? JSONDecoder().decode(RecordingTakeFolderClaims.self, from: data)
        else {
            return RecordingTakeFolderClaims()
        }
        return claims
    }

    func write(forProjectAt projectURL: URL, fileManager: FileManager = .default) throws {
        let fileURL = Self.url(forProjectAt: projectURL)
        try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: fileURL, options: .atomic)
    }
}

nonisolated enum RecordingTakeFolders {
    /// The words of a script or page without the spacing, so that a trailing
    /// newline or a changed line break does not tell them apart.
    static func comparableText(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Where each take folder goes.
    ///
    /// A folder goes to the page that has a claim on it. Failing that, to the
    /// page or pages its name fits. A folder whose name fits no page (its page
    /// was renamed before the claims existed) goes to the only page of the
    /// project, or to the one page whose words match the script saved with the
    /// take, and is otherwise left unmatched, so that it can still be shown.
    ///
    /// - Parameter scriptText: The script saved with a take folder, if any.
    static func assign(
        folderNames: [String],
        projectTitle: String,
        pages: [RecordingTakeFolderPage],
        claims: RecordingTakeFolderClaims,
        scriptText: (String) -> String? = { _ in nil }
    ) -> RecordingTakeFolderAssignment {
        var result = RecordingTakeFolderAssignment()
        let pageIndexByID = Dictionary(
            pages.enumerated().compactMap { index, page in page.id.map { ($0, index) } },
            uniquingKeysWith: { first, _ in first }
        )

        for name in folderNames {
            // 1. A claim, while the page it names is still there.
            if let id = claims.pages[name], let index = pageIndexByID[id] {
                result.folders[index, default: []].append(name)
                result.claims[name] = id
                continue
            }

            // 2. The name.
            let named = pages.indices.filter { index in
                RecordingTakeDiscovery.folderName(
                    name,
                    belongsToPageTitled: pages[index].title,
                    inProjectTitled: projectTitle
                )
            }
            if !named.isEmpty {
                for index in named { result.folders[index, default: []].append(name) }
                if named.count == 1, let id = pages[named[0]].id { result.claims[name] = id }
                continue
            }

            // 3. Whatever is left: the only page, or the page the script fits.
            if pages.count == 1 {
                result.folders[0, default: []].append(name)
                if let id = pages[0].id { result.claims[name] = id }
                continue
            }
            if let script = scriptText(name).map(comparableText), !script.isEmpty {
                let fitting = pages.indices.filter { index in
                    pages[index].text.map(comparableText) == script
                }
                if fitting.count == 1 {
                    result.folders[fitting[0], default: []].append(name)
                    if let id = pages[fitting[0]].id { result.claims[name] = id }
                    continue
                }
            }
            result.unmatched.append(name)
        }
        return result
    }
}
