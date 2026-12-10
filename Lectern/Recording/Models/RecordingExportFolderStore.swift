//
//  RecordingExportFolderStore.swift
//  Lectern
//
//  The folder that named copies are saved to, chosen in Settings. A bookmark
//  follows the folder if it is renamed or moved; the path is the fallback.
//

import Foundation

nonisolated struct RecordingExportFolderStore {
    static let key = "recordingExportDeliveryFolder"

    var store: RecordingExportPreferenceStore = UserDefaults.standard

    private struct Saved: Codable {
        var path: String
        var bookmark: Data?
    }

    /// Nil when none has been chosen. The folder may no longer be there.
    var folder: URL? {
        guard let data = store.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(Saved.self, from: data)
        else {
            return nil
        }

        if let bookmark = saved.bookmark {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ),
               // A folder put in the Bin is not where copies should go.
               !url.pathComponents.contains(".Trash"),
               FileManager.default.fileExists(atPath: url.path) {
                if isStale || url.path != saved.path {
                    choose(url)
                }
                return url
            }
        }
        return URL(fileURLWithPath: saved.path, isDirectory: true)
    }

    func choose(_ url: URL) {
        let saved = Saved(path: url.path, bookmark: try? url.bookmarkData())
        guard let data = try? JSONEncoder().encode(saved) else { return }
        store.set(data, forKey: Self.key)
    }

    func clear() {
        store.set(nil, forKey: Self.key)
    }
}
