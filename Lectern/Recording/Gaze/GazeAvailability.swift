import Foundation

/// Whether "Eye contact" can be offered on this Mac. Pure Swift and cheap enough to run when the
/// editor opens: no model is loaded. `ModelStore` does the full check at the start of an export.
///
/// The models belong to the installed Locked Gaze app. They are read where they are, and never
/// copied into Lectern, its repository or its bundle.
nonisolated enum GazeAvailability: Equatable, Sendable {
    case available(modelsDirectory: URL)
    case unavailable(reason: String)

    static let defaultModelsDirectory = URL(
        fileURLWithPath: "/Applications/Locked Gaze.app/Contents/Resources/Models",
        isDirectory: true
    )

    /// Must match `ModelStore.sourceHashes`; the gaze tests compare the two.
    static let sourceHashes = [
        "face": "5c50a841191a32f947080dedc3a846791832521f2d885b2cff2da1060d1ff238",
        "landmarks": "35530d2d266932cf6d4140ad536a313bb5a2d542be25bf01062abfa833544ead",
        "encoder": "fb874567c0eff68aea1bd0f03f99de9f0b2595af381e127b18ea6f65f77dcacf",
        "decoder": "6fb208ffdae4a399b39aa63559fd6fa50ea361141b8ed0af4c06f262ba1ff67d"
    ]

    static let unsupportedChipReason = "Eye contact needs an Apple M2 or newer chip."
    static let notInstalledReason = "Install Locked Gaze from the Mac App Store to use eye contact."
    static let unsupportedVersionReason = "The installed Locked Gaze is a version this build does not support."
    static let noCameraReason = "This take has no camera picture."

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var unavailableReason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }

    static func check(
        modelsDirectory: URL = defaultModelsDirectory,
        chipName: String = currentChipName()
    ) -> GazeAvailability {
        guard supports(chipName: chipName) else { return .unavailable(reason: unsupportedChipReason) }

        let fileManager = FileManager.default
        func isDirectory(_ url: URL) -> Bool {
            var directory: ObjCBool = false
            return fileManager.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
        }
        guard isDirectory(modelsDirectory) else { return .unavailable(reason: notInstalledReason) }

        for (key, hash) in sourceHashes {
            let sidecarURL = modelsDirectory.appendingPathComponent("\(key).json")
            guard isDirectory(modelsDirectory.appendingPathComponent("\(key).mlmodelc")),
                  let data = try? Data(contentsOf: sidecarURL),
                  let sidecar = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  sidecar["source_sha256"] as? String == hash else {
                return .unavailable(reason: unsupportedVersionReason)
            }
            if key == "landmarks", sidecar["native_head"] is String,
               !fileManager.fileExists(atPath: modelsDirectory.appendingPathComponent("landmarks.head.json").path) {
                return .unavailable(reason: unsupportedVersionReason)
            }
        }
        return .available(modelsDirectory: modelsDirectory)
    }

    static func supports(chipName: String) -> Bool {
        let prefix = "Apple M"
        guard chipName.hasPrefix(prefix),
              let generation = Int(chipName.dropFirst(prefix.count).prefix(while: \.isNumber)) else {
            return false
        }
        return generation >= 2
    }

    static func currentChipName() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &value, &size, nil, 0) == 0 else { return "" }
        return String(decoding: value.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// What eye contact did to one export.
nonisolated struct GazeExportSummary: Equatable, Sendable {
    var correctedFrames = 0
    /// Frames left as recorded, by the pipeline's reason.
    var bypassedFrames: [String: Int] = [:]
    var errorFrames = 0
    var processingSeconds: Double = 0
    var turnedOffAfterErrors = false
    /// Set when eye contact could not run at all.
    var failureReason: String?

    var bypassedFrameCount: Int { bypassedFrames.values.reduce(0, +) }
    var frameCount: Int { correctedFrames + bypassedFrameCount + errorFrames }
    var millisecondsPerFrame: Double {
        frameCount > 0 ? processingSeconds * 1000 / Double(frameCount) : 0
    }

    var logLine: String {
        if let failureReason { return "Eye contact did not run: \(failureReason)" }
        let reasons = bypassedFrames.sorted { $0.key < $1.key }
            .map { "\($0.key) \($0.value)" }
            .joined(separator: ", ")
        return String(
            format: "Eye contact: %d frames, %d corrected, %d bypassed%@, %d errors, %.1f ms per frame",
            frameCount, correctedFrames, bypassedFrameCount,
            reasons.isEmpty ? "" : " (\(reasons))", errorFrames, millisecondsPerFrame
        )
    }

    /// Shown to the user when the export did not get the eye contact that was asked for.
    var problemMessage: String? {
        if let failureReason { return "Exported without eye contact. \(failureReason)" }
        if turnedOffAfterErrors {
            return correctedFrames > 0
                ? "Eye contact stopped partway through the export after repeated errors."
                : "Exported without eye contact after repeated errors."
        }
        if correctedFrames == 0 { return "Exported without eye contact: no frame could be corrected." }
        return nil
    }
}
