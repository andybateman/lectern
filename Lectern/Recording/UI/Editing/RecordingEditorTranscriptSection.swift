//
//  RecordingEditorTranscriptSection.swift
//  Lectern
//
//  The words of the take. Select some and delete them to leave them out of the
//  export, or restore struck ones to put them back. Clicking a word goes to it.
//  The struck words are those the edit leaves out, whatever left them out.
//

import AppKit
import SwiftUI

struct RecordingEditorTranscriptSection: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    @State private var selection: ClosedRange<Int>?

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(t("Transcript"))
                    .font(.headline)
                if session.isFindingWords {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button(t("Delete")) { delete() }
                    .controlSize(.small)
                    .disabled(!canDelete)
                    .help(t("Leave the selected words out of the export (Delete)"))
                Button(t("Restore")) { restore() }
                    .controlSize(.small)
                    .disabled(!canRestore)
                    .help(t("Put the selected words that were left out back in"))
            }

            if let transcript = session.transcript, !transcript.isEmpty {
                RecordingTranscriptTextView(
                    transcript: transcript,
                    states: session.transcriptStates,
                    current: session.currentWordIndex,
                    selection: $selection,
                    onSeek: { session.seek(toWord: $0) },
                    onDelete: { delete() },
                    onTogglePlay: { session.perform(.playPause) },
                    onUndo: { session.undo() },
                    onRedo: { session.redo() },
                    canUndo: session.canUndo,
                    canRedo: session.canRedo
                )
                .frame(height: 230)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.secondary.opacity(0.25)))
                .accessibilityLabel(t("Transcript of the take"))
            } else if let note = session.transcriptNote {
                Text(t(note))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(t("No words were heard in this take."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var canDelete: Bool {
        guard let selection else { return false }
        let states = session.transcriptStates
        return selection.contains { states.indices.contains($0) && !states[$0].isRemoved }
    }

    private var canRestore: Bool {
        guard let selection else { return false }
        let states = session.transcriptStates
        return selection.contains { states.indices.contains($0) && states[$0].isRemoved }
    }

    private func delete() {
        guard canDelete, let selection else { return }
        session.deleteWords(selection)
    }

    private func restore() {
        guard canRestore, let selection else { return }
        session.restoreWords(selection)
    }
}

private extension NSAttributedString.Key {
    static let transcriptWord = NSAttributedString.Key("LecternTranscriptWord")
}

/// The words as text that can be selected, with those that are out struck through.
struct RecordingTranscriptTextView: NSViewRepresentable {
    let transcript: RecordingTranscript
    let states: [RecordingTranscriptState]
    let current: Int?
    @Binding var selection: ClosedRange<Int>?
    let onSeek: (Int) -> Void
    let onDelete: () -> Void
    let onTogglePlay: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let canUndo: Bool
    let canRedo: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        let textView = TranscriptTextView()
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.usesFindBar = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.delegate = context.coordinator
        scroll.documentView = textView
        context.coordinator.textView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let textView = coordinator.textView else { return }
        textView.onDelete = onDelete
        textView.onTogglePlay = onTogglePlay
        textView.onUndo = onUndo
        textView.onRedo = onRedo
        textView.canUndo = canUndo
        textView.canRedo = canRedo

        if coordinator.shownWords != transcript.words {
            coordinator.shownWords = transcript.words
            coordinator.shownStates = []
            coordinator.shownCurrent = nil
            coordinator.build(transcript)
        }
        if coordinator.shownStates != states || coordinator.shownCurrent != current {
            let moved = coordinator.shownCurrent != current
            coordinator.shownStates = states
            coordinator.shownCurrent = current
            coordinator.style(transcript: transcript, states: states, current: current)
            if moved, let current, textView.selectedRange().length == 0 {
                coordinator.scrollTo(word: current, transcript: transcript)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RecordingTranscriptTextView?
        weak var textView: TranscriptTextView?
        var shownWords: [RecordingTranscriptWord] = []
        var shownStates: [RecordingTranscriptState] = []
        var shownCurrent: Int?
        /// Where each word is in the text.
        private var ranges: [NSRange] = []

        func build(_ transcript: RecordingTranscript) {
            let text = NSMutableAttributedString()
            ranges = []
            for word in transcript.words {
                if !text.string.isEmpty {
                    text.append(NSAttributedString(string: word.startsLine ? "\n\n" : " "))
                }
                let range = NSRange(location: text.length, length: (word.text as NSString).length)
                text.append(NSAttributedString(string: word.text, attributes: [.transcriptWord: word.id]))
                ranges.append(range)
            }
            textView?.textStorage?.setAttributedString(text)
        }

        func style(transcript: RecordingTranscript, states: [RecordingTranscriptState], current: Int?) {
            guard let storage = textView?.textStorage, ranges.count == transcript.words.count else { return }
            let font = NSFont.systemFont(ofSize: 13)
            storage.beginEditing()
            storage.addAttributes(
                [.font: font, .foregroundColor: NSColor.labelColor],
                range: NSRange(location: 0, length: storage.length)
            )
            storage.removeAttribute(.strikethroughStyle, range: NSRange(location: 0, length: storage.length))
            storage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: storage.length))
            storage.removeAttribute(.toolTip, range: NSRange(location: 0, length: storage.length))
            for (index, range) in ranges.enumerated() {
                if states.indices.contains(index), case .removed(let reason) = states[index] {
                    storage.addAttributes([
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .toolTip: Self.explanation(of: reason)
                    ], range: range)
                }
                if index == current {
                    storage.addAttribute(
                        .backgroundColor,
                        value: NSColor.controlAccentColor.withAlphaComponent(0.28),
                        range: range
                    )
                }
            }
            storage.endEditing()
        }

        func scrollTo(word index: Int, transcript: RecordingTranscript) {
            guard ranges.indices.contains(index), let textView else { return }
            textView.scrollRangeToVisible(ranges[index])
        }

        private static func explanation(of reason: RecordingEditRemoval.Reason?) -> String {
            switch reason {
            case .some(.pause): return "A pause that was trimmed"
            case .some(.filler): return "A filler word that was left out"
            case .some(.fluffedLine): return "A fluffed line that was left out"
            case .some(.retake): return "An earlier attempt at a line that was left out"
            case .some(.manual): return "Left out by hand"
            default: return "Not in the edit"
            }
        }

        /// The words a stretch of the text touches.
        private func words(in range: NSRange) -> ClosedRange<Int>? {
            guard !ranges.isEmpty else { return nil }
            let touched = ranges.indices.filter {
                NSIntersectionRange(ranges[$0], range).length > 0
            }
            guard let first = touched.first, let last = touched.last else { return nil }
            return first...last
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView, let parent else { return }
            let range = textView.selectedRange()
            if range.length > 0 {
                let words = words(in: range)
                DispatchQueue.main.async { parent.selection = words }
                return
            }

            // A click: on the word, or the nearest one.
            DispatchQueue.main.async { parent.selection = nil }
            guard textView.isUserClick, !ranges.isEmpty else { return }
            let at = range.location
            let index = ranges.firstIndex { $0.location + $0.length >= at && at >= $0.location }
                ?? ranges.lastIndex { $0.location < at }
            if let index {
                DispatchQueue.main.async { parent.onSeek(index) }
            }
        }
    }
}

/// A text view that takes the keys of a transcript: Space plays, Delete leaves
/// the selected words out and Undo and Redo reach the edit's own.
final class TranscriptTextView: NSTextView {
    var onDelete: (() -> Void)?
    var onTogglePlay: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var canUndo = false
    var canRedo = false
    /// The selection changed because of the mouse, not because the text did.
    private(set) var isUserClick = false

    override func mouseDown(with event: NSEvent) {
        isUserClick = true
        super.mouseDown(with: event)
        isUserClick = false
    }

    override func keyDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.command) else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 51, 117:
            onDelete?()
        case 49 where !event.modifierFlags.contains(.shift):
            onTogglePlay?()
        default:
            super.keyDown(with: event)
        }
    }

    @objc func undo(_ sender: Any?) { onUndo?() }
    @objc func redo(_ sender: Any?) { onRedo?() }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return canUndo
        case #selector(redo(_:)): return canRedo
        default: return super.validateUserInterfaceItem(item)
        }
    }
}
