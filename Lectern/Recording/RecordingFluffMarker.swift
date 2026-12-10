//
//  RecordingFluffMarker.swift
//  Lectern
//
//  Marks a fluffed line during a take, with Control-Option-Z or the button on
//  the stop bar, and sends the prompter back to the start of the sentence.
//

import Carbon.HIToolbox
import Combine
import Foundation

@MainActor
final class RecordingFluffMarker: ObservableObject {
    /// Presses closer together than this are one.
    private static let repeatGuard: TimeInterval = 1.5

    @Published private(set) var count = 0

    /// Hands the request to whatever is showing the script.
    var sendToPrompter: (TeleprompterRewind) -> Void = { rewind in
        LecternService.shared.overlayController.overlayContent.rewind = rewind
        LecternService.shared.externalDisplayController.overlayContent.rewind = rewind
    }

    private var marks = RecordingTakeMarks()
    private var marksURL: URL?
    private var startedAt = Date()
    private var lastPress = Date.distantPast
    private var mediaTime: () -> TimeInterval? = { nil }
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    /// Listens for the keys for as long as the take lasts, so that they stay
    /// free for other apps the rest of the time.
    func start(recordingAt recordingURL: URL, mediaTime: @escaping () -> TimeInterval?) {
        let fileName = recordingURL.deletingPathExtension().lastPathComponent + RecordingTakeMarks.sidecarSuffix
        marksURL = recordingURL.deletingLastPathComponent().appendingPathComponent(fileName)
        marks = RecordingTakeMarks()
        count = 0
        startedAt = Date()
        lastPress = .distantPast
        self.mediaTime = mediaTime
        registerHotKey()
    }

    func stop() {
        unregisterHotKey()
        marksURL = nil
        mediaTime = { nil }
    }

    func mark(at now: Date = Date()) {
        guard marksURL != nil, now.timeIntervalSince(lastPress) >= Self.repeatGuard else { return }
        lastPress = now

        let timing = RecordingTakeMarks.timing(media: mediaTime(), elapsed: now.timeIntervalSince(startedAt))
        let mark = RecordingTakeMark(time: timing.time, timeSource: timing.source)
        marks.marks.append(mark)
        count = marks.marks.count
        // Written at each press, so that the marks outlive a crash.
        save()
        rewindPrompter(for: mark.id)
    }

    private func rewindPrompter(for id: RecordingTakeMark.ID) {
        let rewind = TeleprompterRewind { [weak self] sentence in
            guard let self, let index = self.marks.marks.firstIndex(where: { $0.id == id }) else { return }
            self.marks.marks[index].sentence = sentence
            self.save()
        }
        sendToPrompter(rewind)
    }

    private func save() {
        guard let marksURL else { return }
        do {
            try marks.write(to: marksURL)
        } catch {
            print("⚠️ Could not save the marks of this take: \(error.localizedDescription)")
        }
    }

    // MARK: - Control-Option-Z

    private func registerHotKey() {
        unregisterHotKey()

        var pressed = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                // Hot key events arrive on the main thread.
                MainActor.assumeIsolated {
                    Unmanaged<RecordingFluffMarker>.fromOpaque(context).takeUnretainedValue().mark()
                }
                return noErr
            },
            1,
            &pressed,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )

        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_Z),
            UInt32(controlKey | optionKey),
            // "LCfl", to tell it from any other hot key.
            EventHotKeyID(signature: 0x4C43_666C, id: 1),
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        if status != noErr {
            print("⚠️ Control-Option-Z could not be registered (\(status)). The stop bar button still marks.")
        }
    }

    private func unregisterHotKey() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }
}
