//
//  RecordingEditHistory.swift
//  Lectern
//
//  Undo and redo for the editor, as whole states. Kept only while the editor is
//  open.
//

import Foundation

/// The editor as it was.
nonisolated struct RecordingEditSnapshot: Equatable, Sendable {
    var operations: RecordingEditOperations
    var selectedCutID: UUID?
    var playheadTime: Double
}

nonisolated struct RecordingEditHistory: Sendable {
    static let limit = 100

    private var undoStack: [RecordingEditSnapshot] = []
    private var redoStack: [RecordingEditSnapshot] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Notes the state a change started from. One drag is one change.
    mutating func record(_ before: RecordingEditSnapshot) {
        undoStack.append(before)
        if undoStack.count > Self.limit {
            undoStack.removeFirst(undoStack.count - Self.limit)
        }
        redoStack.removeAll()
    }

    mutating func undo(from current: RecordingEditSnapshot) -> RecordingEditSnapshot? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    mutating func redo(from current: RecordingEditSnapshot) -> RecordingEditSnapshot? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }
}
