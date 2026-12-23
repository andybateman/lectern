//
//  PracticeStore.swift
//  Lectern
//
//  What practice runs leave behind, in ~/Library/Application Support/Lectern/Practice/
//  and nowhere else (never in a project, so that no take list can find it):
//
//    Practice/<page>/runs.json         the last few reports, newest last
//    Practice/<page>/<run>/            only the newest run keeps its folder:
//                                      the movie and the files beside it
//
//  The store makes no folder until a run is saved, reads and cleans up
//  without making one, and deletes nothing outside its own folder. Tests give
//  it a temporary folder, so nothing they do reaches the Library.
//
//  A run's folder is also made by the recorder, when the run starts (it makes
//  the folder of every recording as it begins). The store never relies on
//  that: it saves into whatever folder the recording ended up in.
//

import Foundation

// MARK: - Settings

/// What practice keeps, and for how long. Written to the preferences only once
/// one differs from its default, so an app that never changes them has no trace.
nonisolated struct PracticeSettings: Codable, Equatable, Sendable {
    static let runsPerPageRange = 1...20
    static let keepDaysRange = 1...365

    /// Keep the movie of the last run, to watch back.
    var keepLastVideo = true
    /// Reports kept for each page.
    var runsPerPage = 5
    /// Reports older than this many days are deleted.
    var keepDays = 90

    init() {}

    private enum Keys: String, CodingKey { case keepLastVideo, runsPerPage, keepDays }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        keepLastVideo = (try? container.decodeIfPresent(Bool.self, forKey: .keepLastVideo)) ?? true
        runsPerPage = (try? container.decodeIfPresent(Int.self, forKey: .runsPerPage)) ?? 5
        keepDays = (try? container.decodeIfPresent(Int.self, forKey: .keepDays)) ?? 90
        self = clamped()
    }

    func clamped() -> PracticeSettings {
        var next = self
        next.runsPerPage = min(max(runsPerPage, Self.runsPerPageRange.lowerBound), Self.runsPerPageRange.upperBound)
        next.keepDays = min(max(keepDays, Self.keepDaysRange.lowerBound), Self.keepDaysRange.upperBound)
        return next
    }
}

nonisolated struct PracticeSettingsStore {
    static let key = "practiceSettings"

    var store: RecordingExportPreferenceStore = UserDefaults.standard

    var settings: PracticeSettings {
        Self.settings(from: store.data(forKey: Self.key))
    }

    /// The settings in stored data, for a view that watches the key itself.
    static func settings(from data: Data?) -> PracticeSettings {
        data.flatMap { try? JSONDecoder().decode(PracticeSettings.self, from: $0) } ?? PracticeSettings()
    }

    /// Nothing is written while the settings are the defaults.
    func remember(_ settings: PracticeSettings) {
        let next = settings.clamped()
        guard next != PracticeSettings() else {
            reset()
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(next) else { return }
        store.set(data, forKey: Self.key)
    }

    func reset() {
        store.set(nil, forKey: Self.key)
    }
}

// MARK: - What is kept for a run

/// One practice run, as kept: its numbers, and where its folder is.
nonisolated struct PracticeRunRecord: Codable, Equatable, Sendable, Identifiable {
    /// The name of the run's folder under its page's folder.
    var id: String
    var date: Date
    /// Which words the page had, so a changed page is known (`PracticeScript.hash`).
    var scriptHash: String
    /// The run's movie is still there to watch.
    var hasVideo = false
    var videoFileName: String?
    var report: CoachingReport

    init(id: String, date: Date, scriptHash: String, report: CoachingReport) {
        self.id = id
        self.date = date
        self.scriptHash = scriptHash
        self.report = report
    }

    private enum Keys: String, CodingKey { case id, date, scriptHash, hasVideo, videoFileName, report }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        id = try container.decode(String.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        scriptHash = (try? container.decodeIfPresent(String.self, forKey: .scriptHash)) ?? ""
        hasVideo = (try? container.decodeIfPresent(Bool.self, forKey: .hasVideo)) ?? false
        videoFileName = try? container.decodeIfPresent(String.self, forKey: .videoFileName)
        report = (try? container.decodeIfPresent(CoachingReport.self, forKey: .report)) ?? CoachingReport()
    }
}

/// The file of a page's runs. Records that cannot be read are left out, and a
/// file written by a newer build with keys this one does not know still loads.
nonisolated struct PracticeRunsFile: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = currentVersion
    var runs: [PracticeRunRecord] = []

    init(runs: [PracticeRunRecord] = []) {
        self.runs = runs
    }

    private enum Keys: String, CodingKey { case version, runs }

    private struct Lossy: Decodable {
        var value: PracticeRunRecord?
        init(from decoder: Decoder) throws {
            value = try? PracticeRunRecord(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? Self.currentVersion
        let lossy = (try? container.decodeIfPresent([Lossy].self, forKey: .runs)) ?? []
        runs = lossy.compactMap(\.value)
    }
}

nonisolated enum PracticeScript {
    /// A number for the words of a page that is the same on every launch (a
    /// plain hash of its words, ignoring spacing and capitals).
    static func hash(_ text: String) -> String {
        var value: UInt64 = 0xCBF2_9CE4_8422_2325
        let words = RecordingTakeFolders.comparableText(text).lowercased()
        for byte in words.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01B3
        }
        return String(value, radix: 16)
    }
}

nonisolated enum PracticePageKey {
    /// The folder name for a page: the ID its project file keeps for it, or,
    /// for a page without one, a hash of its file name or title. Only letters,
    /// digits and dashes, so it is always one safe folder name.
    static func make(pageID: String?, fileName: String?, title: String) -> String {
        if let pageID, let clean = sanitised(pageID) { return clean }
        if let fileName, !fileName.isEmpty { return "file-" + PracticeScript.hash(fileName) }
        return "title-" + PracticeScript.hash(title)
    }

    private static func sanitised(_ value: String) -> String? {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let clean = String(value.filter { allowed.contains($0) }.prefix(64))
        return clean.isEmpty ? nil : clean
    }
}

// MARK: - The store

nonisolated struct PracticeStore: Sendable {
    static let runsFileName = "runs.json"
    /// A run folder with no report is left alone for this long, so that a run
    /// still being measured is not taken for one left by a crash.
    static let orphanAge: TimeInterval = 24 * 60 * 60

    let baseURL: URL
    var now: @Sendable () -> Date = { Date() }

    init(baseURL: URL = PracticeStore.defaultBaseURL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.baseURL = baseURL
        self.now = now
    }

    /// Where it lives. Working this out makes nothing.
    static var defaultBaseURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return support
            .appendingPathComponent("Lectern", isDirectory: true)
            .appendingPathComponent("Practice", isDirectory: true)
    }

    var exists: Bool {
        FileManager.default.fileExists(atPath: baseURL.path)
    }

    func pageFolder(for page: String) -> URL {
        baseURL.appendingPathComponent(Self.component(page), isDirectory: true)
    }

    func runFolder(page: String, run: String) -> URL {
        pageFolder(for: page).appendingPathComponent(Self.component(run), isDirectory: true)
    }

    /// One path component and nothing else, whatever it was given.
    private static func component(_ name: String) -> String {
        let last = name.split(separator: "/").last.map(String.init) ?? ""
        return last.isEmpty || last == "." || last == ".." ? "unnamed" : last
    }

    // MARK: Reading

    /// The reports kept for a page, oldest first. Reads only.
    func runs(forPage page: String) -> [PracticeRunRecord] {
        readRuns(in: pageFolder(for: page))
    }

    /// The movie of a run, if it is still kept.
    func videoURL(for record: PracticeRunRecord, page: String) -> URL? {
        guard record.hasVideo, let name = record.videoFileName else { return nil }
        let url = runFolder(page: page, run: record.id).appendingPathComponent(Self.component(name))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func readRuns(in folder: URL) -> [PracticeRunRecord] {
        let file = folder.appendingPathComponent(Self.runsFileName)
        guard let data = try? Data(contentsOf: file),
              let kept = try? Self.decoder.decode(PracticeRunsFile.self, from: data)
        else { return [] }
        return kept.runs
    }

    private func writeRuns(_ runs: [PracticeRunRecord], in folder: URL) throws {
        try Self.encoder.encode(PracticeRunsFile(runs: runs)).write(
            to: folder.appendingPathComponent(Self.runsFileName),
            options: .atomic
        )
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: Saving

    /// Keeps a run's report for its page, and the run's folder if its movie is
    /// to be kept, and takes away what the settings no longer keep: reports
    /// past the count or the age, and the folder of every run but the newest.
    /// This is the one place that makes the Practice folder.
    ///
    /// - Parameter videoName: The movie in the run's folder, or nil if there is none.
    /// - Returns: The page's reports as kept, oldest first.
    @discardableResult
    func save(
        _ record: PracticeRunRecord,
        page: String,
        videoName: String?,
        settings: PracticeSettings
    ) throws -> [PracticeRunRecord] {
        let settings = settings.clamped()
        let folder = pageFolder(for: page)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var record = record
        let runFolder = runFolder(page: page, run: record.id)
        let keepsVideo = settings.keepLastVideo && videoName != nil
            && FileManager.default.fileExists(atPath: runFolder.path)
        record.hasVideo = keepsVideo
        record.videoFileName = keepsVideo ? videoName : nil

        var runs = readRuns(in: folder).filter { $0.id != record.id }
        runs.append(record)
        let result = trimmed(runs, settings: settings)
        try writeRuns(result.kept, in: folder)

        // The files go after the list that no longer names them.
        for gone in result.droppedFolders + (keepsVideo ? [] : [record.id]) {
            remove(self.runFolder(page: page, run: gone))
        }
        return result.kept
    }

    /// What stays of a page's reports, and which run folders go.
    private func trimmed(
        _ runs: [PracticeRunRecord],
        settings: PracticeSettings
    ) -> (kept: [PracticeRunRecord], droppedFolders: [String]) {
        let oldest = now().addingTimeInterval(-Double(settings.keepDays) * 24 * 60 * 60)
        var dropped: [String] = []
        var kept: [PracticeRunRecord] = []
        for (index, run) in runs.enumerated() {
            // The newest report is always kept, whatever its age says.
            if run.date < oldest, index != runs.count - 1 {
                dropped.append(run.id)
            } else {
                kept.append(run)
            }
        }
        while kept.count > settings.runsPerPage {
            dropped.append(kept.removeFirst().id)
        }
        // Only the newest run keeps its movie, and it only if the setting says so.
        for index in kept.indices {
            let isNewest = index == kept.count - 1
            if kept[index].hasVideo, !(isNewest && settings.keepLastVideo) {
                dropped.append(kept[index].id)
                kept[index].hasVideo = false
                kept[index].videoFileName = nil
            }
        }
        return (kept, dropped)
    }

    // MARK: Clean-up

    /// What the settings no longer keep, and what a crash left. Run when the
    /// app starts and after the setting changes. Makes nothing: with no
    /// Practice folder it does nothing at all.
    func cleanUp(settings: PracticeSettings) {
        guard exists else { return }
        let settings = settings.clamped()
        let fileManager = FileManager.default
        let pages = (try? fileManager.contentsOfDirectory(at: baseURL, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for folder in pages where isDirectory(folder) {
            let before = readRuns(in: folder)
            let result = trimmed(before, settings: settings)
            if result.kept != before {
                if result.kept.isEmpty {
                    remove(folder.appendingPathComponent(Self.runsFileName))
                } else {
                    try? writeRuns(result.kept, in: folder)
                }
            }
            for gone in result.droppedFolders {
                remove(folder.appendingPathComponent(Self.component(gone), isDirectory: true))
            }

            // A run folder that no report keeps its movie for, and that is not new.
            let wanted = Set(result.kept.filter(\.hasVideo).map(\.id))
            let entries = (try? fileManager.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey]
            )) ?? []
            for entry in entries where isDirectory(entry) && !wanted.contains(entry.lastPathComponent) {
                let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let modified, now().timeIntervalSince(modified) > Self.orphanAge {
                    remove(entry)
                }
            }
        }
        removeEmptyFolders()
    }

    /// Takes away the folders that have nothing in them: a run that never
    /// started, a page that has no runs left, and the Practice folder itself.
    func removeEmptyFolders() {
        guard exists else { return }
        let fileManager = FileManager.default
        for page in (try? fileManager.contentsOfDirectory(at: baseURL, includingPropertiesForKeys: nil)) ?? [] where isDirectory(page) {
            let runs = (try? fileManager.contentsOfDirectory(at: page, includingPropertiesForKeys: nil)) ?? []
            for run in runs where isDirectory(run) && isEmpty(run) {
                remove(run)
            }
            if isEmpty(page) { remove(page) }
        }
        if isEmpty(baseURL) { remove(baseURL, allowingBase: true) }
    }

    /// Deletes everything practice has kept, and the folder.
    func deleteAll() {
        guard exists else { return }
        remove(baseURL, allowingBase: true)
    }

    /// A name for the folder of a new run: the date to the second and a few
    /// letters, so that two runs never share one.
    static func newRunName(at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let tail = UUID().uuidString.prefix(4).lowercased()
        return "run-\(formatter.string(from: date))-\(tail)"
    }

    /// Takes away a run folder that was not kept (a run closed before its card
    /// was made). Only a folder inside the Practice folder can go.
    func discardRun(at folder: URL) {
        remove(folder)
    }

    // MARK: Deleting

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private func isEmpty(_ url: URL) -> Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? ["?"]).isEmpty
    }

    /// A Practice folder is never the root, a volume or a home folder, however it was set.
    static func isDeepEnough(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.count >= 4
    }

    /// Whether a path is inside the Practice folder and is not the folder itself.
    func isInside(_ url: URL) -> Bool {
        let base = baseURL.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let target = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return target.count > base.count && Array(target.prefix(base.count)) == base
    }

    /// The one way anything is deleted. Nothing outside the Practice folder is
    /// ever touched, and the folder itself only when asked.
    private func remove(_ url: URL, allowingBase: Bool = false) {
        let isBase = url.resolvingSymlinksInPath().standardizedFileURL == baseURL.resolvingSymlinksInPath().standardizedFileURL
        if isBase {
            // Never the root, a home folder or anything shallow, whatever the base was set to.
            guard allowingBase, Self.isDeepEnough(baseURL) else { return }
        } else {
            guard isInside(url) else { return }
        }
        try? FileManager.default.removeItem(at: url)
    }
}
