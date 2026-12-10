//
//  RecordingExportNaming.swift
//  Lectern
//
//  The name of the copy made for sharing: the day the take was recorded and
//  the title of the page it was read from.
//

import Foundation

nonisolated enum RecordingExportNaming {
    /// The page title as it was when the take was recorded, beside the raw file.
    static let pageFileSuffix = "_page.txt"

    /// Room for " 999.mp4" within the 255 bytes a file name may have.
    private static let maximumStemBytes = 200

    static func savePageTitle(_ title: String, forRecordingAt recordingURL: URL) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let url = recordingURL.deletingLastPathComponent()
            .appendingPathComponent(recordingURL.deletingPathExtension().lastPathComponent + pageFileSuffix)
        do {
            try trimmed.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            print("⚠️  Failed to save the page title of the take: \(error.localizedDescription)")
        }
    }

    /// The saved title, or for a take recorded before titles were saved, the
    /// page part of its folder name, "<project> - <page>".
    static func pageTitle(
        forRecordingAt recordingURL: URL,
        sessionDirectory: URL,
        fileManager: FileManager = .default
    ) -> String {
        let fileName = recordingURL.deletingPathExtension().lastPathComponent + pageFileSuffix
        let directories = [
            recordingURL.deletingLastPathComponent(),
            sessionDirectory,
            sessionDirectory.appendingPathComponent(RecordingArtifactOrganizer.rawDataDirectoryName, isDirectory: true)
        ]
        for directory in directories {
            if let saved = try? String(contentsOf: directory.appendingPathComponent(fileName), encoding: .utf8),
               !saved.isEmpty {
                return saved
            }
        }

        let name = sessionDirectory.lastPathComponent
        let project = sessionDirectory.deletingLastPathComponent()
        let prefix = project.lastPathComponent + " - "
        let page: String
        if name.hasPrefix(prefix) {
            page = String(name.dropFirst(prefix.count))
        } else if let separator = name.range(of: " - ", options: .backwards) {
            page = String(name[separator.upperBound...])
        } else {
            page = name
        }

        // A later take of a page has " 2" and so on after its folder name. A
        // page may end in a number too, so the number goes only when the page
        // or an earlier folder is there without it.
        guard let number = page.range(of: #" ([2-9]|[1-9]\d+)$"#, options: .regularExpression),
              !fileManager.fileExists(atPath: project.appendingPathComponent("\(page).md").path)
        else {
            return page
        }
        let bare = String(page[..<number.lowerBound])
        let earlierFolder = String(name.dropLast(page.count - bare.count))
        let isTakeNumber = fileManager.fileExists(atPath: project.appendingPathComponent("\(bare).md").path)
            || fileManager.fileExists(atPath: project.appendingPathComponent(earlierFolder).path)
        return isTakeNumber ? bare : page
    }

    /// When the take was recorded, so that a re-export keeps the date.
    static func recordingDate(of recordingURL: URL) -> Date {
        (try? recordingURL.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
    }

    /// "2026-12-09 Team update", safe for OneDrive and SharePoint. A shape other
    /// than the recording's own is added at the end ("2026-12-09 Team update
    /// 9x16"), so that two shapes of one take do not become "Name" and "Name 2".
    static func stem(
        pageTitle: String,
        date: Date,
        shape: String? = nil,
        timeZone: TimeZone = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        let title = LecternPathPolicy.sanitizedPathComponent(pageTitle)
        let ending = shape.map { " \($0)" } ?? ""
        var stem = "\(formatter.string(from: date)) \(title)"
        while stem.utf8.count + ending.utf8.count > maximumStemBytes {
            stem.removeLast()
        }
        return stem.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) + ending
    }
}
