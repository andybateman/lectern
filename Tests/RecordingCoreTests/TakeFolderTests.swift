import Foundation

private func makeFolderTestDirectory(_ name: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("lectern-folders-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

/// A take folder holding a stand-in recording, which is all the list looks for.
private func addTakeFolder(_ name: String, in project: URL, script: String? = nil) throws {
    let rawData = project
        .appendingPathComponent(name, isDirectory: true)
        .appendingPathComponent("raw_data", isDirectory: true)
    try FileManager.default.createDirectory(at: rawData, withIntermediateDirectories: true)
    try Data([0]).write(to: rawData.appendingPathComponent("CameraRecord_2026-12-09_21-05-07.mov"))
    if let script {
        try script.write(
            to: rawData.appendingPathComponent("CameraRecord_2026-12-09_21-05-07_script.txt"),
            atomically: true,
            encoding: .utf8
        )
    }
}

func testTakeFoldersFollowTheName() throws {
    let pages = [
        RecordingTakeFolderPage(id: "A", title: "Intro", text: nil),
        RecordingTakeFolderPage(id: "B", title: "Big Intro", text: nil)
    ]
    let result = RecordingTakeFolders.assign(
        folderNames: ["Talk - Intro", "Talk - Intro 2", "Talk - Big Intro", "Old name - Intro"],
        projectTitle: "Talk",
        pages: pages,
        claims: RecordingTakeFolderClaims()
    )
    try expect(
        result.folders[0] == ["Talk - Intro", "Talk - Intro 2", "Old name - Intro"],
        "Intro has its folders: \(result.folders)"
    )
    try expect(result.folders[1] == ["Talk - Big Intro"], "A longer title is not another page's: \(result.folders)")
    try expect(result.unmatched.isEmpty, "Nothing is left over: \(result.unmatched)")
    try expect(
        result.claims["Talk - Intro"] == "A" && result.claims["Talk - Big Intro"] == "B",
        "The names are claimed: \(result.claims)"
    )
}

func testTakeFoldersStayWithARenamedPage() throws {
    // The page was Untitled and is Alex now; the project was renamed too.
    var claims = RecordingTakeFolderClaims()
    claims.pages["Untitled Project - Untitled"] = "A"
    let pages = [
        RecordingTakeFolderPage(id: "A", title: "Alex", text: nil),
        RecordingTakeFolderPage(id: "B", title: "Untitled", text: nil)
    ]
    let result = RecordingTakeFolders.assign(
        folderNames: ["Untitled Project - Untitled"],
        projectTitle: "Example Project",
        pages: pages,
        claims: claims
    )
    try expect(
        result.folders[0] == ["Untitled Project - Untitled"],
        "The claim keeps the take with its page: \(result.folders)"
    )
    try expect(result.folders[1] == nil, "A new page with the old name does not take it: \(result.folders)")
    try expect(result.unmatched.isEmpty, "Nothing is hidden: \(result.unmatched)")

    // A claim on a page that has gone does not hold the folder.
    claims.pages["Untitled Project - Untitled"] = "gone"
    let after = RecordingTakeFolders.assign(
        folderNames: ["Untitled Project - Untitled"],
        projectTitle: "Example Project",
        pages: pages,
        claims: claims
    )
    try expect(after.folders[1] == ["Untitled Project - Untitled"], "It falls back to the name: \(after.folders)")
}

func testTakeFoldersOfAnEarlierRename() throws {
    // Folders from before claims existed: their page was renamed, so no name fits.
    let one = RecordingTakeFolders.assign(
        folderNames: ["Aes - Run Through 1", "Test Projects - Run Through 1 2"],
        projectTitle: "Test",
        pages: [RecordingTakeFolderPage(id: "A", title: "Testing", text: nil)],
        claims: RecordingTakeFolderClaims()
    )
    try expect(one.folders[0]?.count == 2 && one.unmatched.isEmpty, "The only page takes them: \(one)")
    try expect(one.claims["Aes - Run Through 1"] == "A", "and keeps them: \(one.claims)")

    let pages = [
        RecordingTakeFolderPage(id: "A", title: "One", text: "The  quick brown fox\n"),
        RecordingTakeFolderPage(id: "B", title: "Two", text: "Something else entirely")
    ]
    let scripts: [String: String] = ["Old - First": "The quick brown fox", "Old - Second": "Not on any page"]
    let result = RecordingTakeFolders.assign(
        folderNames: ["Old - First", "Old - Second", "Old - Third"],
        projectTitle: "Talk",
        pages: pages,
        claims: RecordingTakeFolderClaims(),
        scriptText: { scripts[$0] }
    )
    try expect(result.folders[0] == ["Old - First"], "The script that matches a page's words finds it: \(result.folders)")
    try expect(result.unmatched == ["Old - Second", "Old - Third"], "The rest are shown as unmatched: \(result.unmatched)")

    // Two pages with the same words cannot be told apart.
    let twins = RecordingTakeFolders.assign(
        folderNames: ["Old - First"],
        projectTitle: "Talk",
        pages: [
            RecordingTakeFolderPage(id: "A", title: "One", text: "Same words"),
            RecordingTakeFolderPage(id: "B", title: "Two", text: "Same words")
        ],
        claims: RecordingTakeFolderClaims(),
        scriptText: { _ in "Same words" }
    )
    try expect(twins.unmatched == ["Old - First"], "A tie is not guessed: \(twins)")
}

func testTakeFolderDiscoveryAndClaimsOnDisk() throws {
    let project = try makeFolderTestDirectory("discovery")
    defer { try? FileManager.default.removeItem(at: project) }
    try addTakeFolder("Untitled Project - Untitled", in: project)
    try addTakeFolder("Untitled Project - Other 3", in: project)
    try FileManager.default.createDirectory(
        at: project.appendingPathComponent("Notes", isDirectory: true),
        withIntermediateDirectories: true
    )

    let names = RecordingTakeDiscovery.takeFolderNames(in: project)
    try expect(
        names == ["Untitled Project - Other 3", "Untitled Project - Untitled"],
        "Only folders with a take are take folders: \(names)"
    )

    let pages = [
        RecordingTakeFolderPage(id: "A", title: "Alex", text: nil),
        RecordingTakeFolderPage(id: "B", title: "Other", text: nil)
    ]
    var found = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Example", pages: pages, pageIndex: 0)
    try expect(found.page.isEmpty, "No name fits and there is no claim: \(found.page.count)")
    try expect(found.unmatched.count == 1, "so the take is shown as unmatched: \(found.unmatched.count)")
    let other = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Example", pages: pages, pageIndex: 1)
    try expect(other.page.count == 1, "A numbered folder is still Other's: \(other.page.count)")

    var claims = RecordingTakeFolderClaims()
    claims.pages["Untitled Project - Untitled"] = "A"
    try claims.write(forProjectAt: project)
    try expect(
        RecordingTakeFolderClaims.read(forProjectAt: project) == claims,
        "The claims are kept in the project's .lectern folder"
    )
    found = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Example", pages: pages, pageIndex: 0)
    try expect(
        found.page.count == 1 && found.unmatched.isEmpty,
        "After the claim the page has its take: \(found.page.count), \(found.unmatched.count)"
    )

    // The old way of looking still works for a page that was never renamed.
    let plain = RecordingTakeDiscovery.takes(projectURL: project, projectTitle: "Untitled Project", markdownTitle: "Other")
    try expect(plain.count == 1, "Name only: \(plain.count)")
}
