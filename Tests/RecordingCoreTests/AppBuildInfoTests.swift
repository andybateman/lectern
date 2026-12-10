//
//  AppBuildInfoTests.swift
//  Lectern
//
//  The build date stamped into Info.plist, and the line the About box shows.
//

import Foundation

func testBuildInfoSummary() throws {
    var info: [String: Any] = [
        "CFBundleShortVersionString": "0.14",
        "CFBundleVersion": "14",
        AppBuildInfo.buildDateKey: "2026-12-09T10:42:31+13:00"
    ]
    let summary = AppBuildInfo(infoDictionary: info).summary
    try expect(summary == "Lectern 0.14 (build 14), built 9 Dec 2026 10:42", "Unexpected summary: \(summary)")

    for stamp in [nil, "", "9 Dec 2026"] as [String?] {
        info[AppBuildInfo.buildDateKey] = stamp
        let unstamped = AppBuildInfo(infoDictionary: info).summary
        try expect(unstamped == "Lectern 0.14 (build 14)", "A bad stamp should leave the date out: \(unstamped)")
    }
}

/// Runs the real build script on a plist and reads back what it wrote.
func testBuildDateStamp() throws {
    let fileManager = FileManager.default
    let plist = fileManager.temporaryDirectory.appendingPathComponent("LecternStamp-\(UUID().uuidString).plist")
    defer { try? fileManager.removeItem(at: plist) }
    let copyright = "Copyright 2026 Andy Bateman. Based on CueRecord by Nolan Lai (Apache 2.0)"
    try PropertyListSerialization
        .data(fromPropertyList: ["NSHumanReadableCopyright": copyright], format: .xml, options: 0)
        .write(to: plist)

    let script = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts/stamp-build-date.sh")
    let before = Date()
    // Twice, as an incremental build does.
    for _ in 0..<2 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, plist.path]
        try process.run()
        process.waitUntilExit()
        try expect(process.terminationStatus == 0, "The stamp script should succeed")
    }

    let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
    let stamp = info?[AppBuildInfo.buildDateKey] as? String ?? ""
    guard let date = AppBuildInfo.date(fromStamp: stamp) else {
        throw TestFailure.failed("The stamp should parse: \(stamp)")
    }
    try expect(date.timeIntervalSince(before) > -2 && date.timeIntervalSinceNow < 2, "The stamp should be now: \(stamp)")
    try expect(stamp.hasSuffix("+13:00") || stamp.hasSuffix("+12:00"), "The stamp should be New Zealand time: \(stamp)")

    let shown = AppBuildInfo(infoDictionary: info ?? [:]).summary.components(separatedBy: ", built ").last ?? ""
    let line = info?["NSHumanReadableCopyright"] as? String ?? ""
    try expect(line == "\(copyright). Built \(shown)", "Get Info should show the same time, once: \(line)")
}
