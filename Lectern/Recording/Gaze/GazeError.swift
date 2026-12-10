// From albond/locked-gaze (https://github.com/albond/locked-gaze), Sources/Core/GazeError.swift,
// commit 274f4e4744fc30005f471c44f626dbcc4ccdc5aa.
// MIT License, Copyright (c) 2026 albond. See Notices/LockedGaze-LICENSE.txt.
// Changes: `nonisolated`.

import Foundation

nonisolated enum GazeError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(message) = self { return message }; return nil }
}
