//
//  LecternApp.swift
//  Lectern
//
//

import SwiftUI

private let supportedLecternFileExtensions: Set<String> = ["md", "lectern"]

extension Notification.Name {
    static let openSettings = Notification.Name("openSettings")
    static let openAbout = Notification.Name("openAbout")
}

class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        LowerThirdPreferences.registerDefaults()
        NSWindow.allowsAutomaticWindowTabbing = false
        let launchedByURL: Bool
        if let event = NSAppleEventManager.shared().currentAppleEvent {
            launchedByURL = event.eventClass == kInternetEventClass
        } else {
            launchedByURL = false
        }
        if launchedByURL {
            LecternService.shared.launchedExternally = true
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = LecternService.shared
        NSUpdateDynamicServices()

        if LecternService.shared.launchedExternally {
            LecternService.shared.hideMainWindow()
        }

        // Practice reports past their count or age, and the folders of runs a crash left behind.
        // With no Practice folder this does nothing, and it never makes one.
        let practiceSettings = PracticeSettingsStore().settings
        Task.detached(priority: .utility) {
            PracticeStore().cleanUp(settings: practiceSettings)
        }

        // Set window delegate to intercept close, disable tabs and fullscreen
        DispatchQueue.main.async {
            for window in NSApp.windows where !(window is NSPanel) {
                window.delegate = self
                window.tabbingMode = .disallowed
                window.collectionBehavior.remove(.fullScreenPrimary)
                window.collectionBehavior.insert(.fullScreenNone)
            }
            self.removeUnwantedMenus()
        }
    }

    private func removeUnwantedMenus() {
        guard let mainMenu = NSApp.mainMenu else { return }
        // Remove View and Window menus (keep Edit for copy/paste)
        let menusToRemove = ["View", "Window"]
        for title in menusToRemove {
            if let index = mainMenu.items.firstIndex(where: { $0.title == title }) {
                mainMenu.removeItem(at: index)
            }
        }
    }

    // Undo and Redo of the edit while a take is being reviewed. Text being
    // edited answers them first, so these are reached only with nothing typed.
    @objc func undo(_ sender: Any?) {
        RecordingReview.current?.undo()
    }

    @objc func redo(_ sender: Any?) {
        RecordingReview.current?.redo()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)): return RecordingReview.current?.canUndo == true
        case #selector(redo(_:)): return RecordingReview.current?.canRedo == true
        default: return true
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        LecternService.shared.saveFile()
        NSApp.terminate(nil)
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if LecternService.shared.launchedExternally {
            LecternService.shared.launchedExternally = false
            NSApp.setActivationPolicy(.regular)
        }
        if !flag {
            // Show existing window instead of letting SwiftUI create a duplicate
            for window in NSApp.windows where !(window is NSPanel) {
                window.makeKeyAndOrderFront(nil)
                return false
            }
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.hasDirectoryPath || supportedLecternFileExtensions.contains(url.pathExtension.lowercased()) {
                LecternService.shared.openFileAtURL(url)
                // Show the main window for file opens
                for window in NSApp.windows where !(window is NSPanel) {
                    window.makeKeyAndOrderFront(nil)
                }
                NSApp.activate(ignoringOtherApps: true)
            } else {
                let wasExternal = LecternService.shared.launchedExternally
                LecternService.shared.launchedExternally = true
                if !wasExternal {
                    NSApp.setActivationPolicy(.accessory)
                }
                LecternService.shared.hideMainWindow()
                LecternService.shared.handleURL(url)
            }
        }
    }
}

/// Opens a copy of the NOTICE file shipped in the app. The copy has a .txt
/// extension for the text editor, and editing it cannot break the signature.
func openAcknowledgements(in bundle: Bundle = .main) {
    guard let notice = bundle.url(forResource: "NOTICE", withExtension: nil) else { return }
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent("Lectern Acknowledgements.txt")
    try? FileManager.default.removeItem(at: copy)
    do {
        try FileManager.default.copyItem(at: notice, to: copy)
    } catch {
        return
    }
    NSWorkspace.shared.open(copy)
}

@main
struct LecternApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var interfaceLanguage = InterfaceLanguageSettings.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onOpenURL { url in
                    if url.hasDirectoryPath || supportedLecternFileExtensions.contains(url.pathExtension.lowercased()) {
                        LecternService.shared.openFileAtURL(url)
                    } else {
                        LecternService.shared.handleURL(url)
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 740, height: 430)
        .windowResizability(.contentSize)

        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(interfaceLanguage.text("About Lectern")) {
                    NotificationCenter.default.post(name: .openAbout, object: nil)
                }
            }
            CommandGroup(after: .appSettings) {
                Button(interfaceLanguage.text("Settings…")) {
                    NotificationCenter.default.post(name: .openSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button(interfaceLanguage.text("Open Folder…")) {
                    LecternService.shared.openFile()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) { }
            CommandGroup(replacing: .windowArrangement) { }
            CommandGroup(replacing: .help) {
                Button(interfaceLanguage.text("Acknowledgements")) {
                    openAcknowledgements()
                }
            }
        }
    }
}
