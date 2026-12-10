import CryptoKit
import Foundation

/// A made-up model of two small files, in a folder of its own.
private struct ModelFixture {
    let root: URL
    let files: [CaptionSpeechModelFile]
    let contents: [String: Data]

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("LecternModelStore-\(UUID().uuidString)")
        contents = ["weights.onnx": Data("the weights".utf8), "tokens.txt": Data("a b".utf8)]
        files = ["weights.onnx", "tokens.txt"].map { [contents] name in
            let data = contents[name]!
            return CaptionSpeechModelFile(
                name: name,
                byteCount: data.count,
                sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            )
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func folder(_ name: String, _ data: [String: Data]? = nil) throws -> URL {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (file, contents) in data ?? contents {
            try contents.write(to: directory.appendingPathComponent(file))
        }
        return directory
    }

    /// The same size as the real file, with one byte changed.
    var damagedWeights: Data {
        var data = contents["weights.onnx"]!
        data[0] ^= 1
        return data
    }
}

private final class Fetched: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []

    func add(_ name: String) {
        lock.withLock { names.append(name) }
    }

    func take() -> [String] {
        lock.withLock {
            defer { names = [] }
            return names
        }
    }
}

private func expectModelError(
    _ expected: CaptionSpeechModelError,
    _ message: String,
    _ body: () async throws -> Void
) async throws {
    do {
        try await body()
    } catch let error as CaptionSpeechModelError where error == expected {
        return
    }
    throw TestFailure.failed(message)
}

func testCaptionSpeechModelDownload() async throws {
    let fixture = try ModelFixture()
    let fileManager = FileManager.default
    defer { try? fileManager.removeItem(at: fixture.root) }

    let installed = fixture.root.appendingPathComponent("models/english", isDirectory: true)
    let partial = CaptionSpeechModelStore.partialDirectory(for: installed)
    let fetched = Fetched()

    func install(serving served: [String: Data], space: Int = 1_000) async throws {
        try await CaptionSpeechModelStore.install(
            fixture.files,
            at: installed,
            requiredSpace: 500,
            availableSpace: { _ in space }
        ) { file, directory in
            fetched.add(file.name)
            let url = directory.appendingPathComponent(file.name + ".download")
            guard let data = served[file.name] else { throw URLError(.notConnectedToInternet) }
            try data.write(to: url)
            return url
        }
    }

    try await expectModelError(.notEnoughSpace(500), "Too little space should be refused") {
        try await install(serving: fixture.contents, space: 499)
    }
    try expect(fetched.take().isEmpty, "Nothing should be fetched without the space for it")

    // The smaller file arrives, then the connection drops.
    do {
        try await install(serving: ["tokens.txt": fixture.contents["tokens.txt"]!])
        throw TestFailure.failed("A stopped download should throw")
    } catch is URLError {}
    try expect(fetched.take() == ["tokens.txt", "weights.onnx"], "The smallest file should come first")
    try expect(!fileManager.fileExists(atPath: installed.path), "Half a model should not be installed")

    var damaged = fixture.contents
    damaged["weights.onnx"] = fixture.damagedWeights
    try await expectModelError(.mismatch("weights.onnx"), "A wrong byte should be refused") {
        try await install(serving: damaged)
    }
    try expect(fetched.take() == ["weights.onnx"], "A file already gathered and right should not be fetched again")
    try expect(
        !fileManager.fileExists(atPath: partial.appendingPathComponent("weights.onnx.download").path),
        "A file that does not match should be deleted"
    )
    try expect(!fileManager.fileExists(atPath: installed.path), "A wrong file should install nothing")

    try Data("left over".utf8).write(to: partial.appendingPathComponent("weights.onnx.resume"))
    try await install(serving: fixture.contents)
    try expect(
        (try? fileManager.contentsOfDirectory(atPath: installed.path).sorted()) == ["tokens.txt", "weights.onnx"],
        "The installed folder should hold the model and nothing else"
    )
    try expect(!fileManager.fileExists(atPath: partial.path), "Nothing should be left behind")
    try CaptionSpeechModelStore.verify(fixture.files, in: installed)

    // Damaged where it lies, with the size unchanged.
    try fixture.damagedWeights.write(to: installed.appendingPathComponent("weights.onnx"))
    try expect(CaptionSpeechModelStore.isComplete(fixture.files, in: installed), "Sizes alone cannot show the damage")
    try await expectModelError(.damaged("weights.onnx"), "The check before loading should find the damage") {
        try CaptionSpeechModelStore.verify(fixture.files, in: installed)
    }

    try CaptionSpeechModelStore.remove(at: installed)
    try expect(!fileManager.fileExists(atPath: installed.path), "Removing should delete the model")
    try CaptionSpeechModelStore.remove(at: installed)
}

func testCaptionSpeechModelImport() async throws {
    let fixture = try ModelFixture()
    let fileManager = FileManager.default
    defer { try? fileManager.removeItem(at: fixture.root) }

    let byHand = try fixture.folder("by-hand")
    let models = try fixture.folder("models", [:])
    let installed = models.appendingPathComponent("english", isDirectory: true)

    func stillByHand() -> Bool {
        (try? fileManager.contentsOfDirectory(atPath: byHand.path).count) == 2
    }

    // A link placed by hand counts as installed, and removing it leaves the copy.
    try fileManager.createSymbolicLink(at: installed, withDestinationURL: byHand)
    try expect(CaptionSpeechModelStore.isComplete(fixture.files, in: installed), "A linked model should count")
    try CaptionSpeechModelStore.verify(fixture.files, in: installed)
    try CaptionSpeechModelStore.remove(at: installed)
    try expect(stillByHand(), "Removing a link should not delete what it points to")
    try expect((try? fileManager.attributesOfItem(atPath: installed.path)) == nil, "The link should be gone")

    // Installing over a link whose target has gone.
    try fileManager.createSymbolicLink(at: installed, withDestinationURL: fixture.root.appendingPathComponent("gone"))
    let unpacked = try fixture.folder("download/unpacked")
    try await CaptionSpeechModelStore.importFolder(
        fixture.root.appendingPathComponent("download"),
        files: fixture.files,
        to: installed
    )
    try CaptionSpeechModelStore.verify(fixture.files, in: installed)
    try expect(
        (try? fileManager.attributesOfItem(atPath: installed.path))?[.type] as? FileAttributeType == .typeDirectory,
        "A chosen folder should be copied, not linked"
    )
    try expect(fileManager.fileExists(atPath: unpacked.path), "The chosen folder should be left as it was")

    // A damaged folder is refused and what was installed stays.
    let damaged = try fixture.folder("damaged", [
        "weights.onnx": fixture.damagedWeights,
        "tokens.txt": fixture.contents["tokens.txt"]!
    ])
    try await expectModelError(.mismatch("weights.onnx"), "A damaged folder should be refused") {
        try await CaptionSpeechModelStore.importFolder(damaged, files: fixture.files, to: installed)
    }
    try CaptionSpeechModelStore.verify(fixture.files, in: installed)

    let short = try fixture.folder("short", ["tokens.txt": fixture.contents["tokens.txt"]!])
    try await expectModelError(.incompleteFolder, "A folder without every file should be refused") {
        try await CaptionSpeechModelStore.importFolder(short, files: fixture.files, to: installed)
    }

    // Choosing the folder already installed, or the one a link points at.
    try await CaptionSpeechModelStore.importFolder(installed, files: fixture.files, to: installed)
    try CaptionSpeechModelStore.verify(fixture.files, in: installed)
    try CaptionSpeechModelStore.remove(at: installed)
    try fileManager.createSymbolicLink(at: installed, withDestinationURL: byHand)
    try await CaptionSpeechModelStore.importFolder(installed, files: fixture.files, to: installed)
    try CaptionSpeechModelStore.verify(fixture.files, in: installed)
    try expect(stillByHand(), "Replacing a link should not delete what it pointed to")
}
