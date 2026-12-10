//
//  AppBuildInfo.swift
//  Lectern
//
//  The version, build number and build time of this copy of the app.
//

import Foundation

nonisolated struct AppBuildInfo {
    /// Info.plist key stamped by `scripts/stamp-build-date.sh`.
    static let buildDateKey = "LecternBuildDate"

    let version: String
    let build: String
    let buildDate: Date?

    init(infoDictionary: [String: Any]) {
        version = infoDictionary["CFBundleShortVersionString"] as? String ?? ""
        build = infoDictionary["CFBundleVersion"] as? String ?? ""
        buildDate = (infoDictionary[Self.buildDateKey] as? String).flatMap(Self.date(fromStamp:))
    }

    /// The stamp is ISO 8601 with its offset, such as `2026-12-09T10:42:31+13:00`.
    static func date(fromStamp stamp: String) -> Date? {
        ISO8601DateFormatter().date(from: stamp)
    }

    /// "Lectern 0.14 (build 14), built 9 Dec 2026 10:42", in the time zone the
    /// app is built in. The date is left out of an unstamped copy.
    var summary: String {
        let name = "Lectern \(version) (build \(build))"
        guard let buildDate else { return name }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Pacific/Auckland")
        formatter.dateFormat = "d MMM yyyy HH:mm"
        return "\(name), built \(formatter.string(from: buildDate))"
    }
}
