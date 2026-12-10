//
//  LowerThirdPreferences.swift
//  Lectern
//
//  The name and role for the name caption, and how long it shows and how it
//  looks, as chosen in Settings. Whether it is on is not kept here: it is
//  switched on for each export and starts off.
//

import Foundation

nonisolated enum LowerThirdPreferences {
    static let nameKey = "exportLowerThirdName"
    static let roleKey = "exportLowerThirdRole"
    static let secondsKey = "exportLowerThirdSeconds"
    static let themeKey = "exportLowerThirdTheme"

    /// What Settings starts with, before anything is chosen.
    static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            nameKey: LowerThirdPersonal.name,
            roleKey: LowerThirdPersonal.role,
            secondsKey: LowerThirdConfiguration.defaultVisibleSeconds,
            themeKey: LowerThirdPersonal.themeID
        ])
    }

    /// The name caption to switch on, or nil while there is no name to show.
    static func configuration(in defaults: UserDefaults = .standard) -> LowerThirdConfiguration? {
        let name = (defaults.string(forKey: nameKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let seconds = defaults.object(forKey: secondsKey) as? Double ?? LowerThirdConfiguration.defaultVisibleSeconds
        let range = LowerThirdConfiguration.visibleSecondsRange
        return LowerThirdConfiguration(
            name: name,
            role: (defaults.string(forKey: roleKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            visibleSeconds: min(max(seconds, range.lowerBound), range.upperBound),
            startDelay: LowerThirdConfiguration.defaultStartDelay,
            themeID: LowerThirdTheme.theme(id: defaults.string(forKey: themeKey) ?? "").id
        )
    }
}
