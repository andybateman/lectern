//
//  StraightExportTests.swift
//  Lectern
//
//  The "After recording" choices and "Export straight away".
//

import Foundation

private final class MemoryStraightExportStore: RecordingStraightExportStore {
    private(set) var values: [String: Any] = [:]
    func object(forKey defaultName: String) -> Any? { values[defaultName] }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
}

/// Off until switched on, and the choice is remembered.
func testStraightExportIsOffUntilSwitchedOn() throws {
    let store = MemoryStraightExportStore()
    let preference = RecordingStraightExportPreference(store: store)
    try expect(!preference.isOn, "Off by default")
    try expect(store.values.isEmpty, "Reading it writes nothing")
    preference.set(true)
    try expect(preference.isOn, "On once switched on")
    preference.set(false)
    try expect(!preference.isOn, "Off once switched off")
}

/// Only a camera-only take with nothing saved goes past the editor, and only with the switch on.
func testStraightExportOnlySkipsTheEditorForACleanCameraTake() throws {
    func skips(_ isOn: Bool, _ isCameraOnly: Bool, _ hasSavedEdit: Bool) -> Bool {
        RecordingStraightExportPreference.skipsEditor(isOn: isOn, isCameraOnly: isCameraOnly, hasSavedEdit: hasSavedEdit)
    }
    try expect(skips(true, true, false), "A camera-only take with the switch on")
    try expect(!skips(false, true, false), "Switch off: the editor opens as it always did")
    try expect(!skips(false, false, false) && !skips(false, true, true) && !skips(false, false, true), "Off is off for every take")
    try expect(!skips(true, false, false), "A screen take has a camera layout to look at")
    try expect(!skips(true, true, true), "A take with an edit or an export already goes to Review")
}

/// The bar and the editor read and write the same stored choices.
func testAfterRecordingChoicesAreTheEditorsChoices() throws {
    let preferences = RecordingExportPreferences(store: MemoryPreferenceStore())
    var chosen = RecordingExportSettings(resolutionPreset: .p1080, bitRatePreset: .high, captionsEnabled: false, eyeContactEnabled: true)
    chosen.webVTTEnabled = true
    chosen.aspectRatio = .vertical
    chosen.presetID = ""
    let available = GazeAvailability.available(modelsDirectory: URL(fileURLWithPath: "/"))
    preferences.remember(chosen, eyeContact: available)

    // A change in the bar leaves every other choice as the editor remembered it.
    preferences.change { $0.captionsEnabled = true }
    var expected = chosen
    expected.captionsEnabled = true
    try expect(preferences.settings == expected, "Only captions changed")

    preferences.change { $0.presetID = RecordingExportPreset.teamsReady.id }
    expected.presetID = RecordingExportPreset.teamsReady.id
    try expect(preferences.settings == expected, "Only the preset changed")
    try expect(preferences.settings.preset == RecordingExportPreset.teamsReady, "The preset is the editor's")

    preferences.change { $0.eyeContactEnabled = false }
    expected.eyeContactEnabled = false
    try expect(preferences.settings == expected, "Only eye contact changed")

    // And the editor's own save, which the bar then shows.
    var fromEditor = preferences.settings
    fromEditor.captionsEnabled = false
    preferences.remember(fromEditor, eyeContact: available)
    try expect(!preferences.settings.captionsEnabled, "The editor's change is what the bar reads")
}

/// With nothing chosen the stored settings are the defaults, as the editor has them.
func testAfterRecordingStartsAsTheEditorDoes() throws {
    let preferences = RecordingExportPreferences(store: MemoryPreferenceStore())
    try expect(preferences.settings == RecordingExportSettings.default, "The same start")
    try expect(!preferences.settings.captionsEnabled && !preferences.settings.eyeContactEnabled, "Nothing on")
    try expect(preferences.settings.preset == nil, "Custom size")
}
