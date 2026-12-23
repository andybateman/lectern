//
//  RecordingSequenceClip.swift
//  Lectern
//
//  A clip played in sequence with the take: an intro, an outro, or another take
//  between two parts of this one. Unlike a cutaway, which shows another picture
//  while the take's voice carries on, a clip is its own picture and its own
//  sound, and the take waits for it. It is the raw recording of the other take,
//  not its saved edit, so its pauses and retakes are still in it.
//

import Foundation

nonisolated struct RecordingSequenceClip: Identifiable, Codable, Equatable, Sendable {
    static let minimumLength = 0.5

    var id: UUID
    var source: RecordingClipSource
    /// Where it plays: before everything, after everything, or just before a
    /// point of the take.
    var position: RecordingClipPosition
    /// The part of the clip's recording that plays, in seconds into it.
    var clipStart: Double
    var clipEnd: Double
    var fit: RecordingClipFit
    /// Its sound is left as recorded: not evened out and not cleaned, so that
    /// music in an intro is not taken for noise.
    var keepsOwnSound: Bool

    init(
        id: UUID = UUID(),
        source: RecordingClipSource,
        position: RecordingClipPosition,
        clipStart: Double = 0,
        clipEnd: Double,
        fit: RecordingClipFit = .fill,
        keepsOwnSound: Bool = false
    ) {
        self.id = id
        self.source = source
        self.position = position
        self.clipStart = max(0, clipStart)
        self.clipEnd = max(self.clipStart, clipEnd)
        self.fit = fit
        self.keepsOwnSound = keepsOwnSound
    }

    /// Seconds it plays for.
    var duration: Double {
        max(0, clipEnd - clipStart)
    }

    /// What the play order needs of it.
    var insertion: RecordingProgramme.Insertion {
        RecordingProgramme.Insertion(id: id, position: position, duration: duration)
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, position, clipStart, clipEnd, fit, keepsOwnSound
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Without its recording and its length there is nothing to play.
        source = try container.decode(RecordingClipSource.self, forKey: .source)
        let start = try max(0, container.decode(Double.self, forKey: .clipStart))
        let end = try container.decode(Double.self, forKey: .clipEnd)
        guard end > start else {
            throw DecodingError.dataCorruptedError(forKey: .clipEnd, in: container, debugDescription: "A clip with no length")
        }
        clipStart = start
        clipEnd = end
        id = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        position = (try? container.decodeIfPresent(RecordingClipPosition.self, forKey: .position)) ?? .end
        fit = (try? container.decodeIfPresent(RecordingClipFit.self, forKey: .fit)) ?? .fill
        keepsOwnSound = (try? container.decodeIfPresent(Bool.self, forKey: .keepsOwnSound)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(source, forKey: .source)
        try container.encode(position, forKey: .position)
        try container.encode(clipStart, forKey: .clipStart)
        try container.encode(clipEnd, forKey: .clipEnd)
        try container.encode(fit, forKey: .fit)
        // Only when ticked, as the other choices of an edit are.
        if keepsOwnSound { try container.encode(true, forKey: .keepsOwnSound) }
    }
}

nonisolated extension Array where Element == RecordingSequenceClip {
    /// What the play order needs of the clips, in the order they were added.
    var insertions: [RecordingProgramme.Insertion] {
        map(\.insertion)
    }
}
