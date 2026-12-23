//
//  RecordingEditOperations+Overlays.swift
//  Lectern
//
//  What the editor can do to the timed images of a take, with no player or
//  window involved. Pure, so it undoes with the rest of the edit.
//

import Foundation

nonisolated extension RecordingEditOperations {
    func image(id: UUID) -> RecordingTimedImage? {
        images.first { $0.id == id }
    }

    /// An image starting at `time`, as long as is usual or as the take allows.
    /// - Returns: Its ID, or nil if the take is too short to hold one.
    @discardableResult
    mutating func addImage(
        file: String,
        label: String,
        at time: Double,
        length: Double = RecordingTimedImage.defaultLength
    ) -> UUID? {
        guard duration >= RecordingTimedImage.minimumLength else { return nil }
        let length = min(max(length, RecordingTimedImage.minimumLength), duration)
        let start = min(max(0, time), duration - length)
        let image = RecordingTimedImage(
            file: file,
            label: label,
            span: RecordingTimeSpan(start: start, end: start + length)
        )
        images.append(image)
        return image.id
    }

    /// Slides an image along the take, keeping its length.
    mutating func moveImage(_ id: UUID, toStart start: Double) {
        guard let index = images.firstIndex(where: { $0.id == id }) else { return }
        let length = images[index].span.duration
        let target = min(max(0, start), max(0, duration - length))
        images[index].span.start = target
        images[index].span.end = target + length
    }

    /// Moves one end of an image's stretch, never closer to the other than the
    /// shortest length, and never outside the take.
    mutating func trimImage(_ id: UUID, edge: RecordingEditEdge, to time: Double) {
        guard let index = images.firstIndex(where: { $0.id == id }) else { return }
        let minimum = RecordingTimedImage.minimumLength
        switch edge {
        case .start:
            images[index].span.start = min(max(0, time), images[index].span.end - minimum)
        case .end:
            images[index].span.end = max(min(duration, time), images[index].span.start + minimum)
        }
    }

    /// Changes how an image looks: its place, size, opacity and fades. Its
    /// stretch and picture are left alone; numbers are held to their limits.
    mutating func updateImageLook(_ id: UUID, _ change: (inout RecordingTimedImage) -> Void) {
        guard let index = images.firstIndex(where: { $0.id == id }) else { return }
        var next = images[index]
        change(&next)
        next.id = images[index].id
        next.file = images[index].file
        next.label = images[index].label
        next.span = images[index].span
        images[index] = next.clamped
    }

    /// Gives an image another picture.
    mutating func replaceImagePicture(_ id: UUID, file: String, label: String) {
        guard let index = images.firstIndex(where: { $0.id == id }) else { return }
        images[index].file = file
        images[index].label = label
    }

    mutating func deleteImage(_ id: UUID) {
        images.removeAll { $0.id == id }
    }

    /// A copy straight after the image, or before it if there is no room.
    /// - Returns: The copy's ID.
    @discardableResult
    mutating func duplicateImage(_ id: UUID) -> UUID? {
        guard let original = image(id: id) else { return nil }
        var copy = original
        copy.id = UUID()
        let length = original.span.duration
        let start = original.span.end + length <= duration ? original.span.end : max(0, original.span.start - length)
        copy.span = RecordingTimeSpan(start: start, end: start + length)
        images.append(copy)
        return copy.id
    }

    /// Whether what plays is the same: the cuts, the removals and the order.
    /// Pictures over the video change none of it.
    func hasSameTimeline(as other: RecordingEditOperations) -> Bool {
        cuts == other.cuts && removals == other.removals && order == other.order
    }

    /// Images as they are kept: inside the take, long enough to be seen.
    static func sanitisedImages(_ images: [RecordingTimedImage], duration: Double) -> [RecordingTimedImage] {
        images.compactMap { image in
            var next = image.clamped
            next.span.start = min(max(0, next.span.start), duration)
            next.span.end = min(max(next.span.start, next.span.end), duration)
            return next.span.duration >= 0.05 ? next : nil
        }
    }
}
