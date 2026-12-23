//
//  PracticeOutputGuard.swift
//  Lectern
//
//  Remembers where Record was writing while a practice run uses the recorder,
//  so that it can be put back exactly. A practice run points the recorder at
//  the practice folder; if Record were ever left pointing there, the next take
//  would be written into it and the clean-up could delete a real take. So this
//  is a small pure type with nothing else in it, and it is tested on its own:
//
//  - the first `begin` keeps what Record had, and a second `begin` while a run
//    is active changes nothing (it must never keep the practice folder as the
//    thing to restore);
//  - `end` gives back what was kept, once; ending again, or ending a run that
//    never began, gives nothing and so restores nothing.
//

import Foundation

nonisolated struct PracticeOutputGuard<Mode> {
    /// What Record had before the run.
    struct Saved {
        var directory: URL
        var sessionName: String
        var mode: Mode
    }

    private(set) var saved: Saved?

    var isActive: Bool { saved != nil }

    /// Keeps what Record has now. False, and nothing kept again, if a run is
    /// already active.
    mutating func begin(directory: URL, sessionName: String, mode: Mode) -> Bool {
        guard saved == nil else { return false }
        saved = Saved(directory: directory, sessionName: sessionName, mode: mode)
        return true
    }

    /// What to put back, the first time after a `begin`. Nil if no run is active.
    mutating func end() -> Saved? {
        defer { saved = nil }
        return saved
    }
}

extension PracticeOutputGuard.Saved: Sendable where Mode: Sendable {}
extension PracticeOutputGuard.Saved: Equatable where Mode: Equatable {}
extension PracticeOutputGuard: Sendable where Mode: Sendable {}
extension PracticeOutputGuard: Equatable where Mode: Equatable {}
