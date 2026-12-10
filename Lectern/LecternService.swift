//
//  LecternService.swift
//  Lectern
//
//

import AppKit
import Combine
import CoreServices
import SwiftUI
import UniformTypeIdentifiers

private struct LecternDocument: Codable {
    let version: Int?
    let pages: [String]
    let pageTitles: [String]?
}

struct LecternProject: Identifiable, Hashable {
    let id: URL
    var url: URL
    var title: String
    var markdownURLs: [URL]
    var markdownTitles: [String]
    var markdownPreviews: [String]
    var modifiedDates: [Date?]
}

class LecternService: NSObject, ObservableObject {
    static let shared = LecternService()
    private static let vaultPathDefaultsKey = "lecternVaultPath"
    private static let supportedLegacyDocumentExtensions: Set<String> = ["lectern"]
    private static let supportedURLSchemes: Set<String> = ["lectern"]
    private static let pageSaveDebounceDelay: TimeInterval = 0.55
    let overlayController = NotchOverlayController()
    let externalDisplayController = ExternalDisplayController()
    var onOverlayDismissed: (() -> Void)?
    var launchedExternally = false

    @Published var pages: [String] = [""]
    @Published var pageTitles: [String] = ["Untitled"]
    @Published var currentPageIndex: Int = 0
    @Published var readPages: Set<Int> = []
    @Published var vaultURL: URL?
    @Published var projects: [LecternProject] = []
    @Published var currentProjectIndex: Int = 0
    @Published var pageMarkdownURLs: [URL] = []
    @Published var currentFileURL: URL?
    @Published var savedPages: [String] = [""]
    @Published var savedPageTitles: [String] = ["Untitled"]
    private var vaultEventStream: FSEventStreamRef?
    private var watchedVaultURL: URL?
    private var vaultRefreshWorkItem: DispatchWorkItem?
    private var ignoreVaultEventsUntil: Date = .distantPast
    private var pageFileSnapshots: [URL: LecternFileSnapshot] = [:]
    private var pendingPageSaveWorkItems: [Int: DispatchWorkItem] = [:]

    override init() {
        super.init()
        let defaults = UserDefaults.standard
        if let path = defaults.string(forKey: Self.vaultPathDefaultsKey), !path.isEmpty {
            vaultURL = URL(fileURLWithPath: path)
        }
    }

    deinit {
        stopVaultFileWatcher()
        vaultRefreshWorkItem?.cancel()
        pendingPageSaveWorkItems.values.forEach { $0.cancel() }
    }

    var hasNextPage: Bool {
        for i in (currentPageIndex + 1)..<pages.count {
            if !pages[i].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        return false
    }

    var currentPageText: String {
        guard currentPageIndex < pages.count else { return "" }
        return pages[currentPageIndex]
    }

    var vaultDisplayName: String {
        let name = vaultURL?.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Vault" : name
    }

    var projectDisplayName: String {
        guard currentProjectIndex >= 0, currentProjectIndex < projects.count else { return "Project" }
        return projects[currentProjectIndex].title
    }

    func currentMarkdownFileURL() -> URL? {
        guard currentPageIndex >= 0, currentPageIndex < pageMarkdownURLs.count else { return nil }
        return pageMarkdownURLs[currentPageIndex]
    }

    func currentProjectDirectoryURL() -> URL? {
        guard currentProjectIndex >= 0, currentProjectIndex < projects.count else { return nil }
        return projects[currentProjectIndex].url
    }

    func currentRecordingSessionName() -> String {
        "\(projectDisplayName) - \(pageTitle(at: currentPageIndex))"
    }

    func selectProject(at index: Int) {
        guard index >= 0, index < projects.count else { return }
        persistAllPages()
        loadProject(at: index)
    }

    func selectMarkdown(projectIndex: Int, markdownIndex: Int) {
        guard projectIndex >= 0, projectIndex < projects.count else { return }
        guard markdownIndex >= 0, markdownIndex < projects[projectIndex].markdownURLs.count else { return }
        persistAllPages()
        if projectIndex != currentProjectIndex {
            loadProject(at: projectIndex, preferredMarkdownURL: projects[projectIndex].markdownURLs[markdownIndex])
        }
        guard markdownIndex >= 0, markdownIndex < pages.count else { return }
        currentPageIndex = markdownIndex
        syncCurrentProjectManifest(selectedMarkdownURL: currentMarkdownFileURL())
        updatePageInfo()
    }

    @discardableResult
    func addProject(title: String = "Untitled Project") -> Int? {
        guard let vaultURL else { return nil }

        do {
            ignoreOwnVaultChanges()
            let projectURL = uniqueProjectDirectory(in: vaultURL, title: title)
            try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
            let projectStore = LecternProjectStore(projectURL: projectURL)
            let markdownURL = projectStore.uniqueMarkdownURL(title: "Untitled")
            _ = try projectStore.writeMarkdown("", to: markdownURL, expectedSnapshot: nil)
            _ = try projectStore.syncManifest(
                markdownURLs: [markdownURL],
                titles: ["Untitled"],
                pages: [""],
                selectedURL: markdownURL
            )

            refreshProjects(selecting: projectURL)
            guard let index = projects.firstIndex(where: { $0.url == projectURL }) else { return nil }
            loadProject(at: index, preferredMarkdownURL: markdownURL)
            return index
        } catch {
            showFileError(title: "Failed to create project", error: error)
            return nil
        }
    }

    func removeProject(at index: Int) {
        guard index >= 0, index < projects.count else { return }
        persistAllPages()

        let removedProjectURL = projects[index].url
        let currentProjectURL = currentProjectDirectoryURL()
        let selectedURL: URL?
        if let currentProjectURL,
           currentProjectURL.standardizedFileURL != removedProjectURL.standardizedFileURL {
            selectedURL = currentProjectURL
        } else if projects.count > 1 {
            let nextIndex = index < projects.count - 1 ? index + 1 : index - 1
            selectedURL = projects[nextIndex].url
        } else {
            selectedURL = nil
        }

        trashOrRemoveFile(removedProjectURL)
        refreshProjects(selecting: selectedURL)

        guard !projects.isEmpty else {
            clearLoadedPages()
            return
        }

        loadProject(at: currentProjectIndex)
    }

    func renameProject(at index: Int, to title: String) {
        guard index >= 0, index < projects.count else { return }
        guard let vaultURL else { return }
        persistAllPages()

        let oldProjectURL = projects[index].url
        // The claims on the take folders go with the project's folder.
        keepTakeFolderClaims(
            projectURL: oldProjectURL,
            projectTitle: projects[index].title,
            markdownURLs: projects[index].markdownURLs,
            titles: projects[index].markdownTitles
        )
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextTitle = trimmed.isEmpty ? "Untitled Project" : trimmed
        let newProjectURL = uniqueProjectDirectory(in: vaultURL, title: nextTitle, excluding: oldProjectURL)

        guard oldProjectURL.standardizedFileURL != newProjectURL.standardizedFileURL else {
            refreshCurrentProjectMetadata()
            return
        }

        do {
            ignoreOwnVaultChanges()
            try FileManager.default.moveItem(at: oldProjectURL, to: newProjectURL)
            refreshProjects(selecting: newProjectURL)
            guard let renamedProjectIndex = projects.firstIndex(where: { $0.url.standardizedFileURL == newProjectURL.standardizedFileURL }) else {
                return
            }
            loadProject(at: renamedProjectIndex)
        } catch {
            showFileError(title: "Failed to rename project", error: error)
            refreshProjects(selecting: oldProjectURL)
        }
    }

    func pageTitle(at index: Int) -> String {
        guard index >= 0, index < pages.count else { return "Untitled" }
        if index < pageTitles.count {
            let title = pageTitles[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                return title
            }
        }
        return defaultPageTitle(for: index)
    }

    func renamePage(at index: Int, to title: String) {
        guard index >= 0, index < pages.count else { return }
        // The takes of the page are in folders named for it: claim them first,
        // while the name still fits.
        if let projectURL = currentProjectDirectoryURL() {
            keepTakeFolderClaims(
                projectURL: projectURL,
                projectTitle: projects[currentProjectIndex].title,
                markdownURLs: pageMarkdownURLs,
                titles: pages.indices.map(pageTitle),
                texts: pages
            )
        }
        normalizePageTitles()
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextTitle = trimmed.isEmpty ? "Untitled" : trimmed

        if let projectURL = currentProjectDirectoryURL(), index < pageMarkdownURLs.count {
            let projectStore = LecternProjectStore(projectURL: projectURL)
            let oldMarkdown = pageMarkdownURLs[index]
            let newMarkdown = projectStore.uniqueMarkdownURL(title: nextTitle, excluding: oldMarkdown)
            let resolvedTitle = markdownTitle(from: newMarkdown)

            do {
                ignoreOwnVaultChanges()
                if oldMarkdown != newMarkdown {
                    try validateNoExternalChange(at: oldMarkdown)
                    if FileManager.default.fileExists(atPath: oldMarkdown.path) {
                        try FileManager.default.moveItem(at: oldMarkdown, to: newMarkdown)
                    } else {
                        _ = try projectStore.writeMarkdown(pages[index], to: newMarkdown, expectedSnapshot: nil)
                    }
                    removeSnapshot(for: oldMarkdown)
                }

                pageMarkdownURLs[index] = newMarkdown
                pageTitles[index] = resolvedTitle
                rememberSnapshot(
                    LecternFileSnapshot.current(for: newMarkdown, cachedText: pages[index]),
                    for: newMarkdown
                )
                try projectStore.recordMarkdownRename(
                    from: oldMarkdown,
                    to: newMarkdown,
                    title: resolvedTitle,
                    contentHash: LecternPathPolicy.contentHash(pages[index])
                )
            } catch {
                handleFileMutationError(error, title: "Failed to rename markdown file")
                return
            }
        } else {
            pageTitles[index] = nextTitle
        }

        persistPage(at: index)
        refreshCurrentProjectMetadata()
        syncCurrentProjectManifest()
        updatePageInfo()
    }

    @discardableResult
    func addMarkdown(toProjectAt projectIndex: Int, text: String = "", title: String? = "Untitled") -> Int? {
        guard projectIndex >= 0, projectIndex < projects.count else { return nil }
        persistAllPages()

        let projectURL = projects[projectIndex].url
        let rawTitle = title ?? "Untitled"
        let requestedTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : rawTitle

        do {
            ignoreOwnVaultChanges()
            try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
            let projectStore = LecternProjectStore(projectURL: projectURL)
            let markdownURL = projectStore.uniqueMarkdownURL(title: requestedTitle)
            _ = try projectStore.writeMarkdown(text, to: markdownURL, expectedSnapshot: nil)

            refreshProjects(selecting: projectURL)
            guard let refreshedProjectIndex = projects.firstIndex(where: { $0.url.standardizedFileURL == projectURL.standardizedFileURL }) else {
                return nil
            }
            loadProject(at: refreshedProjectIndex, preferredMarkdownURL: markdownURL)
            return currentPageIndex
        } catch {
            showFileError(title: "Failed to create markdown file", error: error)
            return nil
        }
    }

    func removePage(at index: Int) {
        guard pages.count > 1, index >= 0, index < pages.count else { return }
        persistAllPages()
        if index < pageMarkdownURLs.count {
            do {
                try validateNoExternalChange(at: pageMarkdownURLs[index])
            } catch {
                handleFileMutationError(error, title: "Failed to remove markdown file")
                return
            }
            trashOrRemoveFile(pageMarkdownURLs[index])
            removeSnapshot(for: pageMarkdownURLs[index])
            pageMarkdownURLs.remove(at: index)
        }
        pages.remove(at: index)
        if index < pageTitles.count {
            pageTitles.remove(at: index)
        }
        normalizePageTitles()

        let adjustedReadPages = readPages.compactMap { readIndex -> Int? in
            if readIndex == index {
                return nil
            }
            return readIndex > index ? readIndex - 1 : readIndex
        }
        readPages = Set(adjustedReadPages)

        if currentPageIndex >= pages.count {
            currentPageIndex = pages.count - 1
        } else if currentPageIndex > index {
            currentPageIndex -= 1
        }
        refreshCurrentProjectMetadata()
        syncCurrentProjectManifest()
        updatePageInfo()
    }

    func updatePageText(at index: Int, to text: String) {
        guard index >= 0, index < pages.count else { return }
        pages[index] = text
        ensureMarkdownStorageExists(for: index)
        schedulePersistPage(at: index)
        refreshCurrentProjectMetadataFromLoadedPages()
        updatePageInfo()
    }

    /// A page with the typed fill-ins put in, as it is shown and tracked.
    private func filledPage(_ text: String) -> TeleprompterFillIns.Filled {
        TeleprompterFillIns.apply(values: TeleprompterFillInStore.shared.values, to: text)
    }

    func readText(_ text: String, filledWordIndices: Set<Int> = [], hidesMainWindow: Bool = true) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if hidesMainWindow {
            launchedExternally = true
            hideMainWindow()
        }

        overlayController.show(text: trimmed, filledWordIndices: filledWordIndices, hasNextPage: hasNextPage) { [weak self] in
            self?.externalDisplayController.dismiss()
            self?.onOverlayDismissed?()
        }
        updatePageInfo()

        // Also show on external display if configured (same parsing as overlay)
        let words = splitTextIntoWords(trimmed)
        let totalCharCount = words.joined(separator: " ").count
        externalDisplayController.show(
            speechRecognizer: overlayController.speechRecognizer,
            words: words,
            filledWordIndices: filledWordIndices,
            totalCharCount: totalCharCount,
            hasNextPage: hasNextPage
        )
    }

    func readCurrentPage(hidesMainWindow: Bool = true) {
        persistAllPages()
        let trimmed = currentPageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        readPages.insert(currentPageIndex)
        let filled = filledPage(trimmed)
        readText(filled.text, filledWordIndices: filled.filledWordIndices, hidesMainWindow: hidesMainWindow)
    }

    /// Takes the prompter off the screen at once, as a recording stops.
    func closePrompter() {
        overlayController.close()
    }

    func advanceToNextPage() {
        // Skip empty pages
        var nextIndex = currentPageIndex + 1
        while nextIndex < pages.count {
            let text = pages[nextIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { break }
            nextIndex += 1
        }
        guard nextIndex < pages.count else { return }
        jumpToPage(index: nextIndex)
    }

    func jumpToPage(index: Int) {
        persistAllPages()
        guard index >= 0 && index < pages.count else { return }
        let text = pages[index].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        // Mute mic before switching page content
        let wasListening = overlayController.speechRecognizer.isListening
        if wasListening {
            overlayController.speechRecognizer.stop()
        }

        currentPageIndex = index
        readPages.insert(currentPageIndex)

        let trimmed = currentPageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Update content in-place without recreating the panel
        let filled = filledPage(trimmed)
        overlayController.updateContent(text: filled.text, filledWordIndices: filled.filledWordIndices, hasNextPage: hasNextPage)
        updatePageInfo()

        // Also update external display content in-place
        let words = splitTextIntoWords(filled.text)
        externalDisplayController.overlayContent.words = words
        externalDisplayController.overlayContent.filledWordIndices = filled.filledWordIndices
        externalDisplayController.overlayContent.totalCharCount = words.joined(separator: " ").count
        externalDisplayController.overlayContent.hasNextPage = hasNextPage

        // Unmute after new page content is loaded
        if wasListening {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.overlayController.speechRecognizer.resume()
            }
        }
    }

    func updatePageInfo() {
        let content = overlayController.overlayContent
        content.pageCount = pages.count
        content.currentPageIndex = currentPageIndex
        content.pagePreviews = pages.enumerated().map { (i, text) in
            let title = pageTitle(at: i)
            let trimmed = filledPage(text.trimmingCharacters(in: .whitespacesAndNewlines)).text
            if trimmed.isEmpty { return title }
            let preview = String(trimmed.prefix(40))
            return title + " · " + preview + (trimmed.count > 40 ? "…" : "")
        }
    }

    func hideMainWindow() {
        DispatchQueue.main.async {
            for window in NSApp.windows where !(window is NSPanel) {
                window.makeFirstResponder(nil)
                window.orderOut(nil)
            }
        }
    }

    // MARK: - File Operations

    func prepareInitialDocument() {
        guard pages == [""], pageTitles == ["Untitled"], pageMarkdownURLs.isEmpty else { return }
        guard let vaultURL else { return }
        loadVaultDirectory(in: vaultURL)
    }

    func chooseVaultFolder() {
        let panel = NSOpenPanel()
        panel.message = "Choose Lectern Workspace"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setVaultFolder(url)
        }
    }

    func setVaultFolder(_ url: URL) {
        vaultURL = url
        currentFileURL = nil
        UserDefaults.standard.set(url.path, forKey: Self.vaultPathDefaultsKey)
        loadVaultDirectory(in: url)
    }

    private func loadVaultDirectory(in folderURL: URL) {
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            startVaultFileWatcher(for: folderURL)
            try migrateLooseMarkdownFiles(in: folderURL)
            ignoreOwnVaultChanges()
            _ = try LecternVaultRepairer().repairVault(at: folderURL)

            let legacyURLs = legacyDocumentURLs(in: folderURL)
            if projectDirectories(in: folderURL).isEmpty,
               let legacyURL = legacyURLs.first,
               let legacyDocument = try? loadLegacyDocument(from: legacyURL) {
                let projectURL = uniqueProjectDirectory(in: folderURL, title: markdownTitle(from: legacyURL))
                try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)

                projects = [
                    LecternProject(
                        id: projectURL,
                        url: projectURL,
                        title: projectURL.lastPathComponent,
                        markdownURLs: [],
                        markdownTitles: [],
                        markdownPreviews: [],
                        modifiedDates: []
                    )
                ]
                currentProjectIndex = 0
                pages = legacyDocument.pages
                pageTitles = legacyDocument.titles
                rebuildVaultPagesFromCurrentState()
                trashOrRemoveFile(legacyURL)
            }

            refreshProjects()
            if projects.isEmpty {
                _ = addProject()
                return
            }

            currentProjectIndex = min(currentProjectIndex, max(projects.count - 1, 0))
            loadProject(at: currentProjectIndex)
        } catch {
            let alert = NSAlert()
            alert.messageText = uiText("Failed to open Lectern workspace")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    func saveFile() {
        persistAllPages()
    }

    func openFile() {
        chooseVaultFolder()
    }

    func openFileAtURL(_ url: URL) {
        if url.hasDirectoryPath {
            setVaultFolder(url)
            return
        }

        if Self.supportedLegacyDocumentExtensions.contains(url.pathExtension.lowercased()) {
            let folderURL = url.deletingLastPathComponent()
            setVaultFolder(folderURL)
            return
        }

        if url.pathExtension.lowercased() == "md" {
            let projectURL = url.deletingLastPathComponent()
            let vaultURL = projectURL.deletingLastPathComponent()
            setVaultFolder(vaultURL)
            if let projectIndex = projects.firstIndex(where: { $0.url.standardizedFileURL == projectURL.standardizedFileURL }) {
                loadProject(at: projectIndex, preferredMarkdownURL: url)
            }
            return
        }

        do {
            let data = try Data(contentsOf: url)
            let loadedPages: [String]
            let loadedTitles: [String]
            if let document = try? JSONDecoder().decode(LecternDocument.self, from: data) {
                loadedPages = document.pages
                loadedTitles = LecternService.normalizedPageTitles(for: document.pages, titles: document.pageTitles)
            } else {
                loadedPages = try JSONDecoder().decode([String].self, from: data)
                loadedTitles = LecternService.normalizedPageTitles(for: loadedPages)
            }
            guard !loadedPages.isEmpty else { return }
            pages = loadedPages
            pageTitles = loadedTitles
            savedPages = loadedPages
            savedPageTitles = loadedTitles
            currentPageIndex = 0
            readPages.removeAll()
            currentFileURL = url
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            let alert = NSAlert()
            alert.messageText = uiText("Failed to open file")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private func legacyDocumentURLs(in folderURL: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        return files.filter { Self.supportedLegacyDocumentExtensions.contains($0.pathExtension.lowercased()) }
    }

    private func loadLegacyDocument(from url: URL) throws -> (pages: [String], titles: [String]) {
        let data = try Data(contentsOf: url)
        let loadedPages: [String]
        let loadedTitles: [String]
        if let document = try? JSONDecoder().decode(LecternDocument.self, from: data) {
            loadedPages = document.pages
            loadedTitles = LecternService.normalizedPageTitles(for: document.pages, titles: document.pageTitles)
        } else {
            loadedPages = try JSONDecoder().decode([String].self, from: data)
            loadedTitles = LecternService.normalizedPageTitles(for: loadedPages)
        }
        return (loadedPages.isEmpty ? [""] : loadedPages, loadedTitles.isEmpty ? ["Untitled"] : loadedTitles)
    }

    private func refreshProjects(selecting selectedURL: URL? = nil) {
        guard let vaultURL else {
            projects = []
            currentProjectIndex = 0
            return
        }

        let selected = selectedURL ?? currentProjectDirectoryURL()
        projects = projectDirectories(in: vaultURL).compactMap(projectMetadata(for:))

        if let selected,
           let index = projects.firstIndex(where: { $0.url.standardizedFileURL == selected.standardizedFileURL }) {
            currentProjectIndex = index
        } else {
            currentProjectIndex = min(currentProjectIndex, max(projects.count - 1, 0))
        }
    }

    private func refreshVaultFromDisk(flushPendingChanges: Bool = true) {
        guard let vaultURL else { return }
        if flushPendingChanges {
            persistAllPages()
        } else {
            cancelPendingPageSaves()
        }

        guard FileManager.default.fileExists(atPath: vaultURL.path) else {
            stopVaultFileWatcher()
            self.vaultURL = nil
            projects = []
            clearLoadedPages()
            return
        }

        let selectedProjectURL = currentProjectDirectoryURL()
        let selectedMarkdownURL = currentMarkdownFileURL()
        refreshProjects(selecting: selectedProjectURL)

        guard !projects.isEmpty else {
            clearLoadedPages()
            return
        }

        loadProject(at: currentProjectIndex, preferredMarkdownURL: selectedMarkdownURL)
    }

    private func clearLoadedPages() {
        cancelPendingPageSaves()
        pages = [""]
        pageTitles = ["Untitled"]
        pageMarkdownURLs = []
        pageFileSnapshots.removeAll()
        currentProjectIndex = 0
        currentPageIndex = 0
        readPages.removeAll()
        savedPages = pages
        savedPageTitles = pageTitles
        updatePageInfo()
    }

    private func refreshCurrentProjectMetadata() {
        guard currentProjectIndex >= 0, currentProjectIndex < projects.count else {
            refreshProjects()
            return
        }

        let projectURL = projects[currentProjectIndex].url
        if let project = projectMetadata(for: projectURL) {
            projects[currentProjectIndex] = project
        } else {
            refreshProjects()
        }
    }

    private func refreshCurrentProjectMetadataFromLoadedPages() {
        guard currentProjectIndex >= 0, currentProjectIndex < projects.count else { return }
        var project = projects[currentProjectIndex]
        project.markdownURLs = pageMarkdownURLs
        project.markdownTitles = pageTitles.indices.map(pageTitle)
        project.markdownPreviews = pages.map(markdownPreview)
        project.modifiedDates = pageMarkdownURLs.map(modifiedDate)
        projects[currentProjectIndex] = project
    }

    private func loadProject(at index: Int, preferredMarkdownURL: URL? = nil) {
        guard index >= 0, index < projects.count else { return }
        cancelPendingPageSaves()

        currentProjectIndex = index
        let project = projects[index]
        let projectStore = LecternProjectStore(projectURL: project.url)
        let loaded = loadMarkdownFiles(project.markdownURLs)
        pages = loaded.pages.isEmpty ? [""] : loaded.pages
        pageTitles = LecternService.normalizedPageTitles(for: pages, titles: loaded.titles)
        pageMarkdownURLs = project.markdownURLs
        pageFileSnapshots = loaded.snapshots

        let selectedMarkdownURL = preferredMarkdownURL ?? projectStore.selectedMarkdownURL(from: pageMarkdownURLs)
        if let selectedMarkdownURL,
           let markdownIndex = pageMarkdownURLs.firstIndex(where: { $0.standardizedFileURL == selectedMarkdownURL.standardizedFileURL }) {
            currentPageIndex = markdownIndex
        } else {
            currentPageIndex = min(currentPageIndex, max(pages.count - 1, 0))
        }

        readPages.removeAll()
        savedPages = pages
        savedPageTitles = pageTitles
        syncCurrentProjectManifest(selectedMarkdownURL: currentMarkdownFileURL())
        keepTakeFolderClaims(
            projectURL: project.url,
            projectTitle: project.title,
            markdownURLs: pageMarkdownURLs,
            titles: pages.indices.map(pageTitle),
            texts: pages
        )
        updatePageInfo()
    }

    private func projectMetadata(for projectURL: URL) -> LecternProject? {
        let markdownURLs = markdownFiles(in: projectURL)
        let loaded = loadMarkdownFiles(markdownURLs)
        return LecternProject(
            id: projectURL,
            url: projectURL,
            title: projectURL.lastPathComponent,
            markdownURLs: markdownURLs,
            markdownTitles: loaded.titles,
            markdownPreviews: loaded.pages.map(markdownPreview),
            modifiedDates: markdownURLs.map(modifiedDate)
        )
    }

    private func projectDirectories(in vaultURL: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: vaultURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? [])
        .filter { url in
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDirectory else { return false }
            return isProjectDirectory(url)
        }
        .sorted { lhs, rhs in
            lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
        }
    }

    private func isProjectDirectory(_ url: URL) -> Bool {
        !markdownFiles(in: url).isEmpty
    }

    private func migrateLooseMarkdownFiles(in vaultURL: URL) throws {
        let looseMarkdownFiles = markdownFiles(in: vaultURL)
        guard !looseMarkdownFiles.isEmpty else { return }

        ignoreOwnVaultChanges()
        let projectURL = uniqueProjectDirectory(in: vaultURL, title: "Imported Markdown")
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)

        for markdownURL in looseMarkdownFiles {
            let destinationURL = uniqueMarkdownFile(in: projectURL, title: markdownTitle(from: markdownURL))
            try FileManager.default.moveItem(at: markdownURL, to: destinationURL)
        }
    }

    private func createPageStorage(title: String, text: String) -> (title: String, markdownURL: URL?) {
        guard let projectURL = currentProjectDirectoryURL() else {
            return (title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : title, nil)
        }

        do {
            ignoreOwnVaultChanges()
            try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
            let projectStore = LecternProjectStore(projectURL: projectURL)
            let markdownURL = projectStore.uniqueMarkdownURL(title: title)
            let resolvedTitle = markdownTitle(from: markdownURL)
            let snapshot = try projectStore.writeMarkdown(text, to: markdownURL, expectedSnapshot: nil)
            rememberSnapshot(snapshot, for: markdownURL)
            return (resolvedTitle, markdownURL)
        } catch {
            showFileError(title: "Failed to create markdown file", error: error)
            return (title, nil)
        }
    }

    private func rebuildVaultPagesFromCurrentState(replacing previousMarkdownURLs: [URL] = []) {
        guard let projectURL = currentProjectDirectoryURL() else { return }

        do {
            ignoreOwnVaultChanges()
            for markdownURL in previousMarkdownURLs {
                try validateNoExternalChange(at: markdownURL)
                trashOrRemoveFile(markdownURL)
                removeSnapshot(for: markdownURL)
            }
            pageMarkdownURLs.removeAll()
            pageFileSnapshots.removeAll()
            try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)

            let currentPages = pages
            let currentTitles = pageTitles
            for index in currentPages.indices {
                let title = index < currentTitles.count ? currentTitles[index] : "Untitled"
                let storage = createPageStorage(title: title, text: currentPages[index])
                if let markdownURL = storage.markdownURL {
                    pageMarkdownURLs.append(markdownURL)
                    pageTitles[index] = storage.title
                }
            }
        } catch {
            handleFileMutationError(error, title: "Failed to update Lectern project")
        }
        refreshCurrentProjectMetadata()
        syncCurrentProjectManifest()
    }

    @discardableResult
    private func persistPage(at index: Int) -> Bool {
        guard index >= 0, index < pages.count else { return true }
        guard index < pageMarkdownURLs.count else { return true }
        guard let projectURL = currentProjectDirectoryURL() else { return true }

        do {
            ignoreOwnVaultChanges()
            let markdownURL = pageMarkdownURLs[index]
            let projectStore = LecternProjectStore(projectURL: projectURL)
            let snapshot = try projectStore.writeMarkdown(
                pages[index],
                to: markdownURL,
                expectedSnapshot: snapshot(for: markdownURL)
            )
            rememberSnapshot(snapshot, for: markdownURL)
            savedPages = pages
            savedPageTitles = pageTitles
            syncCurrentProjectManifest()
            return true
        } catch {
            handleFileMutationError(error, title: "Failed to save markdown file")
            return false
        }
    }

    private func ensureMarkdownStorageExists(for index: Int) {
        guard index >= 0, index < pages.count else { return }
        guard index >= pageMarkdownURLs.count else { return }
        guard currentProjectDirectoryURL() != nil else { return }

        while pageMarkdownURLs.count < index {
            let fillerIndex = pageMarkdownURLs.count
            let fillerTitle = fillerIndex < pageTitles.count ? pageTitles[fillerIndex] : "Untitled"
            let fillerText = fillerIndex < pages.count ? pages[fillerIndex] : ""
            let storage = createPageStorage(title: fillerTitle, text: fillerText)
            guard let markdownURL = storage.markdownURL else { return }
            pageMarkdownURLs.append(markdownURL)
            if fillerIndex < pageTitles.count {
                pageTitles[fillerIndex] = storage.title
            }
        }

        let title = index < pageTitles.count ? pageTitles[index] : "Untitled"
        let storage = createPageStorage(title: title, text: pages[index])
        guard let markdownURL = storage.markdownURL else { return }
        pageMarkdownURLs.append(markdownURL)
        if index < pageTitles.count {
            pageTitles[index] = storage.title
        }
    }

    private func persistAllPages() {
        cancelPendingPageSaves()
        for index in pages.indices {
            guard persistPage(at: index) else { return }
        }
    }

    private func schedulePersistPage(at index: Int) {
        pendingPageSaveWorkItems[index]?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingPageSaveWorkItems[index] = nil
            guard self.persistPage(at: index) else { return }
            self.refreshCurrentProjectMetadata()
        }

        pendingPageSaveWorkItems[index] = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.pageSaveDebounceDelay,
            execute: workItem
        )
    }

    private func cancelPendingPageSaves() {
        pendingPageSaveWorkItems.values.forEach { $0.cancel() }
        pendingPageSaveWorkItems.removeAll()
    }

    private func markdownFiles(in projectURL: URL) -> [URL] {
        LecternProjectStore(projectURL: projectURL).markdownFiles()
    }

    private func loadMarkdownFiles(_ markdownFiles: [URL]) -> (pages: [String], titles: [String], snapshots: [URL: LecternFileSnapshot]) {
        var loadedPages: [String] = []
        var loadedSnapshots: [URL: LecternFileSnapshot] = [:]

        for url in markdownFiles {
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            loadedPages.append(text)
            loadedSnapshots[snapshotKey(for: url)] = LecternFileSnapshot.current(for: url, cachedText: text)
        }

        let loadedTitles = markdownFiles.map(markdownTitle(from:))
        return (loadedPages, loadedTitles, loadedSnapshots)
    }

    private func uniqueMarkdownFile(in vaultURL: URL, title: String, excluding excludedURL: URL? = nil) -> URL {
        LecternPathPolicy.uniqueFileURL(
            in: vaultURL,
            title: title,
            pathExtension: "md",
            excluding: excludedURL
        )
    }

    private func uniqueProjectDirectory(in vaultURL: URL, title: String, excluding excludedURL: URL? = nil) -> URL {
        LecternPathPolicy.uniqueDirectoryURL(
            in: vaultURL,
            title: title,
            excluding: excludedURL
        )
    }

    private func markdownTitle(from url: URL) -> String {
        let title = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Untitled" : title
    }

    private func markdownPreview(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Empty" }
        let words = trimmed.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let preview = words.prefix(6).joined(separator: " ")
        return preview.count > 34 ? String(preview.prefix(34)) + "…" : preview
    }

    private func modifiedDate(for url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
    }

    private func snapshotKey(for url: URL) -> URL {
        url.standardizedFileURL
    }

    private func snapshot(for url: URL) -> LecternFileSnapshot? {
        pageFileSnapshots[snapshotKey(for: url)]
    }

    private func rememberSnapshot(_ snapshot: LecternFileSnapshot, for url: URL) {
        pageFileSnapshots[snapshotKey(for: url)] = snapshot
    }

    private func removeSnapshot(for url: URL) {
        pageFileSnapshots.removeValue(forKey: snapshotKey(for: url))
    }

    private func validateNoExternalChange(at url: URL) throws {
        guard let previousSnapshot = snapshot(for: url) else { return }
        let currentSnapshot = LecternFileSnapshot.current(for: url)
        guard currentSnapshot.matches(previousSnapshot) else {
            throw LecternFileConflictError.changedOnDisk(url)
        }
    }

    /// The pages of a project as its take folders see them: each with the ID
    /// the project file keeps for it, which a rename does not change.
    func takeFolderPages(
        projectURL: URL,
        markdownURLs: [URL],
        titles: [String],
        texts: [String]? = nil
    ) -> [RecordingTakeFolderPage] {
        let store = LecternProjectStore(projectURL: projectURL)
        let ids = Dictionary(
            (store.loadManifest()?.files ?? []).map { ($0.relativePath, $0.id) },
            uniquingKeysWith: { first, _ in first }
        )
        return markdownURLs.indices.map { index in
            RecordingTakeFolderPage(
                id: ids[store.relativePath(for: markdownURLs[index])],
                title: index < titles.count ? titles[index] : "Untitled",
                text: texts.flatMap { index < $0.count ? $0[index] : nil }
            )
        }
    }

    /// Records which page each take folder of a project belongs to, so that a
    /// rename of the page or the project leaves its takes with it. Done as a
    /// project is opened and just before a rename, while the names still fit.
    private func keepTakeFolderClaims(
        projectURL: URL,
        projectTitle: String,
        markdownURLs: [URL],
        titles: [String],
        texts: [String]? = nil
    ) {
        let folders = RecordingTakeDiscovery.takeFolderNames(in: projectURL)
        let assignment = RecordingTakeDiscovery.assignment(
            projectURL: projectURL,
            projectTitle: projectTitle,
            pages: takeFolderPages(projectURL: projectURL, markdownURLs: markdownURLs, titles: titles, texts: texts)
        )
        var claims = RecordingTakeFolderClaims.read(forProjectAt: projectURL)
        var next = claims.pages.filter { folders.contains($0.key) }
        for (folder, id) in assignment.claims { next[folder] = id }
        guard next != claims.pages else { return }
        claims.pages = next
        ignoreOwnVaultChanges()
        try? claims.write(forProjectAt: projectURL)
    }

    /// Takes a folder that no page claims to the page at `pageIndex` of the
    /// current project.
    func attachTakeFolder(named folderName: String, toPageAt pageIndex: Int) {
        guard let projectURL = currentProjectDirectoryURL(), pageIndex >= 0, pageIndex < pageMarkdownURLs.count else { return }
        let pages = takeFolderPages(projectURL: projectURL, markdownURLs: pageMarkdownURLs, titles: pageTitles.indices.map(pageTitle))
        guard let id = pages[pageIndex].id else { return }
        var claims = RecordingTakeFolderClaims.read(forProjectAt: projectURL)
        claims.pages[folderName] = id
        ignoreOwnVaultChanges()
        try? claims.write(forProjectAt: projectURL)
        objectWillChange.send()
    }

    @discardableResult
    private func syncCurrentProjectManifest(selectedMarkdownURL: URL? = nil) -> LecternProjectManifest? {
        guard let projectURL = currentProjectDirectoryURL() else { return nil }

        do {
            ignoreOwnVaultChanges()
            return try LecternProjectStore(projectURL: projectURL).syncManifest(
                markdownURLs: pageMarkdownURLs,
                titles: pageTitles,
                pages: pages,
                selectedURL: selectedMarkdownURL ?? currentMarkdownFileURL()
            )
        } catch {
            showFileError(title: "Failed to update project manifest", error: error)
            return nil
        }
    }

    private func trashOrRemoveFile(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        do {
            ignoreOwnVaultChanges()
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        } catch {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func ignoreOwnVaultChanges() {
        ignoreVaultEventsUntil = Date().addingTimeInterval(1.0)
    }

    private func startVaultFileWatcher(for folderURL: URL) {
        let standardizedURL = folderURL.standardizedFileURL
        if watchedVaultURL?.standardizedFileURL == standardizedURL, vaultEventStream != nil {
            return
        }

        stopVaultFileWatcher()

        var context = FSEventStreamContext(
            version: 0,
            info: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, eventCount, eventPaths, eventFlags, _ in
            guard let info else { return }
            let service = Unmanaged<LecternService>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            let flags = (0..<eventCount).map { eventFlags[$0] }

            DispatchQueue.main.async {
                service.handleVaultFileEvents(paths: paths, flags: flags)
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [folderURL.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) else {
            watchedVaultURL = nil
            return
        }

        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        FSEventStreamStart(stream)
        vaultEventStream = stream
        watchedVaultURL = standardizedURL
    }

    private func stopVaultFileWatcher() {
        guard let stream = vaultEventStream else {
            watchedVaultURL = nil
            return
        }

        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        vaultEventStream = nil
        watchedVaultURL = nil
    }

    private func handleVaultFileEvents(paths: [String], flags: [FSEventStreamEventFlags]) {
        guard vaultURL != nil else { return }
        guard Date() >= ignoreVaultEventsUntil else { return }

        let hasRelevantChange = zip(paths, flags).contains { _, flag in
            let event = FSEventStreamEventFlags(flag)
            return event & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated) != 0 ||
                event & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved) != 0 ||
                event & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed) != 0 ||
                event & FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified) != 0 ||
                event & FSEventStreamEventFlags(kFSEventStreamEventFlagItemChangeOwner) != 0 ||
                event & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 ||
                event & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 ||
                event & FSEventStreamEventFlags(kFSEventStreamEventFlagUserDropped) != 0 ||
                event & FSEventStreamEventFlags(kFSEventStreamEventFlagKernelDropped) != 0
        }
        guard hasRelevantChange else { return }

        scheduleVaultRefreshFromDisk()
    }

    private func scheduleVaultRefreshFromDisk() {
        vaultRefreshWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.refreshVaultFromDisk()
        }
        vaultRefreshWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: workItem)
    }

    private func showFileError(title: String, error: Error) {
        let alert = NSAlert()
        alert.messageText = uiText(title)
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    private func handleFileMutationError(_ error: Error, title: String) {
        if error is LecternFileConflictError {
            showFileError(title: "File changed on disk", error: error)
            refreshVaultFromDisk(flushPendingChanges: false)
        } else {
            showFileError(title: title, error: error)
        }
    }

    // macOS Services handler
    @objc func readInLectern(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string) else {
            error.pointee = "No text found on pasteboard" as NSString
            return
        }
        readText(text)
    }

    // URL scheme handler: lectern://read?text=Hello%20World.
    func handleURL(_ url: URL) {
        guard Self.supportedURLSchemes.contains(url.scheme?.lowercased() ?? "") else { return }

        if url.host == "read" || url.path == "/read" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let textParam = components.queryItems?.first(where: { $0.name == "text" })?.value {
                readText(textParam)
            }
        }
    }

    func normalizePageTitles() {
        pageTitles = LecternService.normalizedPageTitles(for: pages, titles: pageTitles)
    }

    private func defaultPageTitle(for index: Int) -> String {
        LecternService.defaultPageTitle(for: index)
    }

    private static func defaultPageTitle(for index: Int) -> String {
        index == 0 ? "Untitled" : "Untitled \(index + 1)"
    }

    static func normalizedPageTitles(for pages: [String], titles: [String]? = nil) -> [String] {
        pages.indices.map { index in
            if let titles, index < titles.count {
                let title = titles[index].trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    return title
                }
            }
            return defaultPageTitle(for: index)
        }
    }
}
