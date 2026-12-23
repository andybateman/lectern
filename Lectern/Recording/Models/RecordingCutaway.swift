//
//  RecordingCutaway.swift
//  Lectern
//
//  Another take's picture shown in place of the talking head for a stretch of
//  the take. The sound is the take's own and carries on, so only the picture
//  changes. Like a timed image, its stretch is in the take's own seconds, so
//  it stays with the words when a pause is cut out earlier. It is part of the
//  edit, so it undoes, is saved with the edit and repeated by Re-export.
//

import Foundation

nonisolated struct RecordingCutaway: Identifiable, Codable, Equatable, Sendable {
    static let defaultLength = 3.0
    static let minimumLength = 0.5

    var id: UUID
    var source: RecordingClipSource
    /// The stretch of this take it covers.
    var span: RecordingTimeSpan
    /// Where the clip begins, in seconds into the clip.
    var clipStart: Double
    var fit: RecordingClipFit

    init(
        id: UUID = UUID(),
        source: RecordingClipSource,
        span: RecordingTimeSpan,
        clipStart: Double = 0,
        fit: RecordingClipFit = .fill
    ) {
        self.id = id
        self.source = source
        self.span = span
        self.clipStart = max(0, clipStart)
        self.fit = fit
    }

    /// How much of the clip is left from where it starts, if its length is known.
    var clipRemaining: Double? {
        source.length.map { max(0, $0 - clipStart) }
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, span, clipStart, fit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Without its clip and its stretch there is nothing to show.
        source = try container.decode(RecordingClipSource.self, forKey: .source)
        span = try container.decode(RecordingTimeSpan.self, forKey: .span)
        id = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        clipStart = max(0, (try? container.decodeIfPresent(Double.self, forKey: .clipStart)) ?? 0)
        fit = (try? container.decodeIfPresent(RecordingClipFit.self, forKey: .fit)) ?? .fill
    }
}
