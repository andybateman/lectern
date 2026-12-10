//
//  RecordingEditorCommand.swift
//  Lectern
//
//  The editor's keys.
//

import Foundation

nonisolated enum RecordingEditorCommand: Equatable, Sendable {
    case playPause
    case split
    case delete
    /// As delete, but a selected pause goes entirely.
    case deleteAll
    case undo
    case redo
    case markStart
    case markEnd
    case clearRange
    case stepBackward
    case stepForward
    case secondBackward
    case secondForward
    case previousEdge
    case nextEdge
    /// Play the selected cut one place earlier or later.
    case moveEarlier
    case moveLater

    /// - Parameters:
    ///   - keyCode: The hardware key, for those that type nothing.
    ///   - characters: What the key types without modifiers.
    static func forKey(
        keyCode: UInt16,
        characters: String,
        command: Bool = false,
        shift: Bool = false,
        option: Bool = false,
        control: Bool = false
    ) -> RecordingEditorCommand? {
        guard !control else { return nil }
        if option {
            return !command && !shift && (keyCode == 51 || keyCode == 117) ? .deleteAll : nil
        }

        if command {
            switch characters.lowercased() {
            case "z": return shift ? .redo : .undo
            case "b" where !shift: return .split
            default: return nil
            }
        }

        switch keyCode {
        case 49: return shift ? nil : .playPause
        case 51, 117: return .delete
        case 53: return .clearRange
        case 123: return shift ? .secondBackward : .stepBackward
        case 124: return shift ? .secondForward : .stepForward
        case 126: return .previousEdge
        case 125: return .nextEdge
        default: break
        }

        switch characters.lowercased() {
        case "s": return .split
        case "i": return .markStart
        case "o": return .markEnd
        case "[": return .moveEarlier
        case "]": return .moveLater
        default: return nil
        }
    }

    /// Whether holding the key down repeats it.
    var repeats: Bool {
        switch self {
        case .stepBackward, .stepForward, .secondBackward, .secondForward, .undo, .redo: return true
        default: return false
        }
    }
}
