import Foundation

// Eye contact checks that need no model weights: only stand-in folders and sidecars.

func testGazeChipSupport() throws {
    try expect(!GazeAvailability.supports(chipName: "Apple M1"), "M1 should not be offered eye contact")
    try expect(!GazeAvailability.supports(chipName: "Apple M1 Max"), "M1 Max should not be offered eye contact")
    try expect(GazeAvailability.supports(chipName: "Apple M2"), "M2 should be supported")
    try expect(GazeAvailability.supports(chipName: "Apple M3 Pro"), "M3 Pro should be supported")
    try expect(GazeAvailability.supports(chipName: "Apple M10"), "A two digit generation should be supported")
    try expect(!GazeAvailability.supports(chipName: "Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz"), "Intel should not be supported")
    try expect(!GazeAvailability.supports(chipName: ""), "An unknown chip should not be supported")
    try expect(!GazeAvailability.currentChipName().isEmpty, "The chip name of this Mac should be readable")
}

func testGazeAvailability() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("gaze-availability-\(UUID().uuidString)")
    defer { try? fileManager.removeItem(at: root) }
    let models = root.appendingPathComponent("Models")

    func check() -> GazeAvailability { .check(modelsDirectory: models, chipName: "Apple M2") }
    func writeSidecar(_ key: String, hash: String, nativeHead: Bool = false) throws {
        var sidecar: [String: Any] = ["source_sha256": hash]
        if nativeHead { sidecar["native_head"] = "metal-moments-v1" }
        try JSONSerialization.data(withJSONObject: sidecar)
            .write(to: models.appendingPathComponent("\(key).json"))
    }

    try expect(check() == .unavailable(reason: GazeAvailability.notInstalledReason), "A missing folder should ask for Locked Gaze")
    try expect(
        GazeAvailability.check(modelsDirectory: models, chipName: "Apple M1")
            == .unavailable(reason: GazeAvailability.unsupportedChipReason),
        "The chip should be checked first"
    )

    for (key, hash) in GazeAvailability.sourceHashes {
        try fileManager.createDirectory(at: models.appendingPathComponent("\(key).mlmodelc"), withIntermediateDirectories: true)
        try writeSidecar(key, hash: hash, nativeHead: key == "landmarks")
    }
    let headURL = models.appendingPathComponent("landmarks.head.json")
    try Data("{}".utf8).write(to: headURL)
    try expect(check() == .available(modelsDirectory: models), "Stand-in models with the pinned hashes should be available")

    let unsupported = GazeAvailability.unavailable(reason: GazeAvailability.unsupportedVersionReason)

    try writeSidecar("encoder", hash: String(repeating: "0", count: 64))
    try expect(check() == unsupported, "A different source hash should be unsupported")
    try writeSidecar("encoder", hash: GazeAvailability.sourceHashes["encoder"]!)

    try fileManager.removeItem(at: models.appendingPathComponent("face.json"))
    try expect(check() == unsupported, "A missing sidecar should be unsupported")
    try writeSidecar("face", hash: GazeAvailability.sourceHashes["face"]!)

    try fileManager.removeItem(at: models.appendingPathComponent("decoder.mlmodelc"))
    try expect(check() == unsupported, "A missing model should be unsupported")
    try fileManager.createDirectory(at: models.appendingPathComponent("decoder.mlmodelc"), withIntermediateDirectories: true)

    try fileManager.removeItem(at: headURL)
    try expect(check() == unsupported, "A named native head with no head file should be unsupported")
}

func testGazeExportSettingAndSummary() throws {
    try expect(!RecordingExportSettings.default.eyeContactEnabled, "Eye contact should be off by default")
    try expect(!RecordingExportSettings(resolutionPreset: .p1080, bitRatePreset: .low).eyeContactEnabled,
               "Eye contact should be off unless asked for")

    var summary = GazeExportSummary()
    summary.correctedFrames = 6
    summary.bypassedFrames = ["no_face": 3]
    summary.errorFrames = 1
    summary.processingSeconds = 0.3
    try expect(summary.frameCount == 10, "Frames should add up")
    try expect(abs(summary.millisecondsPerFrame - 30) < 0.001, "Mean time per frame should be 30 ms")
    try expect(summary.problemMessage == nil, "An export with corrected frames has no problem to report")

    summary.correctedFrames = 0
    try expect(summary.problemMessage != nil, "No corrected frame should be reported")
    try expect(GazeExportSummary(failureReason: "gone").problemMessage?.contains("gone") == true,
               "A failure to start should be reported with its reason")
}
