//
//  CoachingFills.swift
//  Lectern
//
//  The words typed for placeholders such as [NAME] before a take, kept in
//  <take>_fills.json beside the recording. The script saved with the take has
//  the words in place of the brackets, so without this file the coaching card
//  could not tell where the name was. It lists one entry for each place a
//  value was put in, in the order the script is read, and is written only when
//  there is one.
//

import Foundation

nonisolated struct CoachingFills: Codable, Equatable, Sendable {
    static let currentVersion = 1
    static let fileSuffix = "_fills.json"

    nonisolated struct Fill: Codable, Equatable, Sendable {
        /// What stood between the brackets, such as NAME.
        var label: String
        /// The words put in its place, as the script saved with the take has them.
        var value: String
    }

    var version = Self.currentVersion
    var fills: [Fill] = []

    init(fills: [Fill] = []) {
        self.fills = fills
    }

    private enum CodingKeys: String, CodingKey { case version, fills }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? Self.currentVersion
        fills = (try? container.decodeIfPresent([Fill].self, forKey: .fills)) ?? []
    }

    /// One entry for each placeholder of the pages that will be read (the page
    /// shown and the ones after it, which is what the saved script holds) that
    /// has a value. Nil if there is none: nothing is written then.
    static func make(values: [String: String], pages: [String], startingAt pageIndex: Int) -> CoachingFills? {
        guard pageIndex >= 0, pageIndex < pages.count else { return nil }
        var fills: [Fill] = []
        for page in pages[pageIndex...] {
            for placeholder in TeleprompterBrackets.placeholders(in: page) {
                let value = TeleprompterFillIns.cleaned(values[placeholder.label] ?? "")
                if !value.isEmpty {
                    fills.append(Fill(label: placeholder.label, value: value))
                }
            }
        }
        return fills.isEmpty ? nil : CoachingFills(fills: fills)
    }

    // MARK: The file beside the take

    /// The fills of a take, wherever its raw files are now. Empty if it has
    /// none, as a take recorded before this file existed does not.
    static func read(forRecordingAt recordingURL: URL, sessionDirectory: URL) -> [Fill] {
        let url = RecordingTakeSidecar.url(
            suffix: fileSuffix,
            forRecordingAt: recordingURL,
            sessionDirectory: sessionDirectory
        )
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(CoachingFills.self, from: data),
              saved.version == currentVersion
        else { return [] }
        return saved.fills
    }

    func write(forRecordingAt recordingURL: URL) {
        let url = recordingURL
            .deletingLastPathComponent()
            .appendingPathComponent(recordingURL.deletingPathExtension().lastPathComponent + Self.fileSuffix)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(self).write(to: url, options: .atomic)
        } catch {
            print("⚠️  Failed to save the fill-ins for coaching: \(error.localizedDescription)")
        }
    }
}
