//
//  RecordingStraightExport.swift
//  Lectern
//
//  Export straight away: a camera-only take that goes from Stop to the export
//  with the choices made before recording, and no editor in between.
//

import Foundation

/// The part of `UserDefaults` the switch needs.
nonisolated protocol RecordingStraightExportStore {
    func object(forKey defaultName: String) -> Any?
    func set(_ value: Any?, forKey defaultName: String)
}

nonisolated extension UserDefaults: RecordingStraightExportStore {}

nonisolated struct RecordingStraightExportPreference {
    static let key = "recordingExportStraightAway"

    var store: RecordingStraightExportStore = UserDefaults.standard

    /// Off until it is switched on.
    var isOn: Bool {
        store.object(forKey: Self.key) as? Bool ?? false
    }

    func set(_ isOn: Bool) {
        store.set(isOn, forKey: Self.key)
    }

    /// Whether a take that has just stopped skips the editor. Only a take with
    /// nothing to cut yet can: a screen take has its camera layout to look at,
    /// and a take with an edit or an export already has more than the whole take.
    static func skipsEditor(isOn: Bool, isCameraOnly: Bool, hasSavedEdit: Bool) -> Bool {
        isOn && isCameraOnly && !hasSavedEdit
    }
}

nonisolated extension RecordingExportPreferences {
    /// Changes the remembered choices in one place, leaving every other one as it was.
    /// For choices that need no check of what this Mac can do: eye contact is
    /// switched here only where it is available.
    func change(_ edit: (inout RecordingExportSettings) -> Void) {
        var settings = self.settings
        edit(&settings)
        guard let data = try? JSONEncoder().encode(settings) else { return }
        store.set(data, forKey: Self.key)
    }
}
