//
//  RecordingExportPreferences.swift
//  Lectern
//
//  The export choices last used, which the next export starts from.
//

import Foundation

/// The part of `UserDefaults` the preferences need.
nonisolated protocol RecordingExportPreferenceStore {
    func data(forKey defaultName: String) -> Data?
    func set(_ value: Any?, forKey defaultName: String)
}

nonisolated extension UserDefaults: RecordingExportPreferenceStore {}

nonisolated struct RecordingExportPreferences {
    static let key = "recordingExportSettings"

    var store: RecordingExportPreferenceStore = UserDefaults.standard

    var settings: RecordingExportSettings {
        guard let data = store.data(forKey: Self.key),
              let settings = try? JSONDecoder().decode(RecordingExportSettings.self, from: data)
        else {
            return .default
        }
        return settings
    }

    /// Where eye contact could not be chosen, the remembered choice is kept, so
    /// that a take with no camera does not switch it off for the next one.
    func remember(_ settings: RecordingExportSettings, eyeContact: GazeAvailability) {
        var settings = settings
        if !eyeContact.isAvailable {
            settings.eyeContactEnabled = self.settings.eyeContactEnabled
        }
        guard let data = try? JSONEncoder().encode(settings) else { return }
        store.set(data, forKey: Self.key)
    }
}

nonisolated extension RecordingExportSettings {
    /// The settings an export can run: eye contact is dropped where it is not
    /// available, even if it is remembered as on.
    func gated(by eyeContact: GazeAvailability) -> RecordingExportSettings {
        var settings = self
        settings.eyeContactEnabled = eyeContactEnabled && eyeContact.isAvailable
        return settings
    }
}
