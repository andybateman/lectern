import CoreGraphics
import Foundation

nonisolated enum RecordingEditLayoutMode: String, CaseIterable, Codable, Equatable, Sendable {
    case cameraFullScreen
    case screenFullScreen
    case screenWithCamera

    var label: String {
        switch self {
        case .cameraFullScreen:
            return "Person"
        case .screenFullScreen:
            return "Screen"
        case .screenWithCamera:
            return "Screen + Camera"
        }
    }

    var shortLabel: String {
        switch self {
        case .cameraFullScreen:
            return "Person"
        case .screenFullScreen:
            return "Screen"
        case .screenWithCamera:
            return "Combo"
        }
    }

    /// The short name of the layout. The picture of a take made without the
    /// screen is the camera, so it is not called Screen.
    func shortLabel(isCameraOnlyTake: Bool) -> String {
        isCameraOnlyTake && self == .screenFullScreen ? "Camera" : shortLabel
    }

    var systemImage: String {
        switch self {
        case .cameraFullScreen:
            return "person.crop.rectangle.fill"
        case .screenFullScreen:
            return "rectangle.fill"
        case .screenWithCamera:
            return "rectangle.inset.filled.and.person.filled"
        }
    }

    var requiresCamera: Bool {
        switch self {
        case .cameraFullScreen, .screenWithCamera:
            return true
        case .screenFullScreen:
            return false
        }
    }
}

nonisolated struct RecordingEditNormalizedRect: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let defaultCameraFrame = RecordingEditNormalizedRect(x: 0.68, y: 0.08, width: 0.24, height: 0.24)

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(videoRect: CGRect, in outputExtent: CGRect) {
        let normalizedWidth = Double(videoRect.width / max(outputExtent.width, 1))
        let normalizedHeight = Double(videoRect.height / max(outputExtent.height, 1))
        x = Double((videoRect.minX - outputExtent.minX) / max(outputExtent.width, 1))
        y = Double((outputExtent.maxY - videoRect.maxY) / max(outputExtent.height, 1))
        width = normalizedWidth
        height = normalizedHeight
        clamp()
    }

    mutating func clamp() {
        width = min(max(width, 0.08), 0.72)
        height = min(max(height, 0.08), 0.72)
        x = min(max(x, 0), max(0, 1 - width))
        y = min(max(y, 0), max(0, 1 - height))
    }

    func clamped() -> RecordingEditNormalizedRect {
        var copy = self
        copy.clamp()
        return copy
    }

    func videoRect(in outputExtent: CGRect) -> CGRect {
        let clampedRect = clamped()
        let rectWidth = CGFloat(clampedRect.width) * outputExtent.width
        let rectHeight = CGFloat(clampedRect.height) * outputExtent.height
        let rectX = outputExtent.minX + CGFloat(clampedRect.x) * outputExtent.width
        let rectY = outputExtent.maxY - CGFloat(clampedRect.y) * outputExtent.height - rectHeight

        return CGRect(x: rectX, y: rectY, width: rectWidth, height: rectHeight)
    }
}

nonisolated struct RecordingEditCut: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var startTime: Double
    var endTime: Double
    var layoutMode: RecordingEditLayoutMode
    var cameraFrame: RecordingEditNormalizedRect
    var cameraShape: CameraOverlayShape
    /// What the editor calls it, which stays with it as others come and go.
    /// Nil in edits saved before cuts were numbered.
    var number: Int?

    init(
        id: UUID = UUID(),
        startTime: Double,
        endTime: Double,
        layoutMode: RecordingEditLayoutMode,
        cameraFrame: RecordingEditNormalizedRect,
        cameraShape: CameraOverlayShape,
        number: Int? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.layoutMode = layoutMode
        self.cameraFrame = cameraFrame.clamped()
        self.cameraShape = cameraShape
        self.number = number
    }

    var duration: Double {
        max(0, endTime - startTime)
    }
}

/// A stretch of the raw recording left out of the export. Cuts say what the take
/// is made of and how each part looks; removals take footage out of them and can
/// be given back.
nonisolated struct RecordingEditRemoval: Identifiable, Codable, Equatable, Sendable {
    /// A string, so that a reason added by a later build survives an older one.
    nonisolated struct Reason: RawRepresentable, Codable, Hashable, Sendable {
        var rawValue: String

        static let fluffedLine = Reason(rawValue: "fluffedLine")
        static let pause = Reason(rawValue: "pause")
        static let filler = Reason(rawValue: "filler")
        static let manual = Reason(rawValue: "manual")
        /// An earlier attempt at a line of the script that was read again.
        static let retake = Reason(rawValue: "retake")
    }

    nonisolated enum Confidence: String, Codable, Sendable {
        case high
        case low
    }

    var id: UUID
    /// Seconds of the raw recording.
    var startTime: Double
    var endTime: Double
    var reason: Reason
    /// Off keeps the footage.
    var isEnabled: Bool
    var confidence: Confidence
    /// Set once the user has made, moved or switched it.
    var isUserAdjusted: Bool
    var note: String?
    var markID: UUID?

    init(
        id: UUID = UUID(),
        startTime: Double,
        endTime: Double,
        reason: Reason = .manual,
        isEnabled: Bool = true,
        confidence: Confidence = .high,
        isUserAdjusted: Bool = true,
        note: String? = nil,
        markID: UUID? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.reason = reason
        self.isEnabled = isEnabled
        self.confidence = confidence
        self.isUserAdjusted = isUserAdjusted
        self.note = note
        self.markID = markID
    }

    private enum CodingKeys: String, CodingKey {
        case id, startTime, endTime, reason, isEnabled, confidence, isUserAdjusted, note, markID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            try? container.decodeIfPresent(type, forKey: key)
        }

        // Without both times there is nothing to remove.
        startTime = try container.decode(Double.self, forKey: .startTime)
        endTime = try container.decode(Double.self, forKey: .endTime)
        id = value(UUID.self, .id) ?? UUID()
        reason = value(Reason.self, .reason) ?? .manual
        isEnabled = value(Bool.self, .isEnabled) ?? true
        confidence = value(Confidence.self, .confidence) ?? .high
        isUserAdjusted = value(Bool.self, .isUserAdjusted) ?? false
        note = value(String.self, .note)
        markID = value(UUID.self, .markID)
    }
}

nonisolated struct RecordingEditDecision: Codable, Equatable, Sendable {
    var cuts: [RecordingEditCut]
    var removals: [RecordingEditRemoval]
    /// The IDs of the cuts in the order they play, when that is not the order
    /// of the recording. Nil means the order of the recording, and so does an
    /// edit saved before cuts could be moved. See `RecordingEditOrder`.
    var order: [UUID]?
    /// Pictures shown over the video for a stretch of the take. Empty for an
    /// edit with none, which is then written exactly as before they existed.
    var images: [RecordingTimedImage]
    /// Other takes' pictures shown in place of this one for a stretch. Empty
    /// for an edit with none, which is then written as before they existed.
    var cutaways: [RecordingCutaway]
    /// Other takes played in sequence with this one. Empty for an edit with
    /// none, which is then written as before they existed.
    var clips: [RecordingSequenceClip]

    init(
        cuts: [RecordingEditCut],
        removals: [RecordingEditRemoval] = [],
        order: [UUID]? = nil,
        images: [RecordingTimedImage] = [],
        cutaways: [RecordingCutaway] = [],
        clips: [RecordingSequenceClip] = []
    ) {
        self.cuts = cuts
        self.removals = removals
        self.order = order
        self.images = images
        self.cutaways = cutaways
        self.clips = clips
    }

    private enum CodingKeys: String, CodingKey {
        case cuts, removals, order, images, cutaways, clips
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cuts = try container.decode([RecordingEditCut].self, forKey: .cuts)
        removals = try container.decodeIfPresent([RecordingEditRemoval].self, forKey: .removals) ?? []
        order = try? container.decodeIfPresent([UUID].self, forKey: .order)
        images = (try? container.decodeIfPresent(LossyList<RecordingTimedImage>.self, forKey: .images))?.items ?? []
        cutaways = (try? container.decodeIfPresent(LossyList<RecordingCutaway>.self, forKey: .cutaways))?.items ?? []
        clips = (try? container.decodeIfPresent(LossyList<RecordingSequenceClip>.self, forKey: .clips))?.items ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cuts, forKey: .cuts)
        try container.encode(removals, forKey: .removals)
        try container.encodeIfPresent(order, forKey: .order)
        if !images.isEmpty { try container.encode(images, forKey: .images) }
        if !cutaways.isEmpty { try container.encode(cutaways, forKey: .cutaways) }
        if !clips.isEmpty { try container.encode(clips, forKey: .clips) }
    }
}
