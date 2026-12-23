import Foundation

/// The photos one Add placed, opened in the photo editor one at a time in
/// pick order (#314). Done or Cancel on one moves on to the next still on
/// the page; Skip editing, or the last one closing, ends the walk. The
/// photos are already placed when it starts: ending it early leaves the
/// rest exactly as they landed.
public struct PhotoEditSteps: Equatable, Sendable {
    public let photos: [CanvasItem.ID]
    public private(set) var index = 0

    /// nil for no photos: nothing to edit.
    public init?(_ photos: [CanvasItem.ID]) {
        guard !photos.isEmpty else { return nil }
        self.photos = photos
    }

    /// The photo the editor is on.
    public var current: CanvasItem.ID { photos[index] }

    /// Where the editor is, counted from 1 ("Photo 2 of 3").
    public var position: Int { index + 1 }

    public var count: Int { photos.count }

    /// Where it is shows only when there is more than one photo.
    public var showsPosition: Bool { photos.count > 1 }

    /// Moves on to the next photo `isOnPage` still finds there, now
    /// current; nil when none is left and the walk is over. A photo gone
    /// from the page (cut out into a sticker, taken back) is passed over.
    public mutating func moveOn(isOnPage: (CanvasItem.ID) -> Bool) -> CanvasItem.ID? {
        guard let next = photos.indices.dropFirst(index + 1).first(where: { isOnPage(photos[$0]) }) else {
            return nil
        }
        index = next
        return photos[next]
    }
}

/// The photos landed by an Add and the system picker picks queued behind
/// it (#236): each import is its own undo step, and the photo editor opens
/// on all of them, in the order they landed, once the last one has.
public struct LandedPhotos: Equatable, Sendable {
    public private(set) var photos: [CanvasItem.ID] = []

    public init() {}

    /// An import landed. With more queued behind it, its photos wait for
    /// theirs; with none, every photo gathered so far is the walk (nil if
    /// none landed) and the gathering starts over.
    public mutating func landed(_ ids: [CanvasItem.ID], moreQueued: Bool) -> PhotoEditSteps? {
        photos += ids
        guard !moreQueued else { return nil }
        defer { photos = [] }
        return PhotoEditSteps(photos)
    }

    /// The visit or the pick was left, or the last import failed: nothing
    /// gathered opens.
    public mutating func reset() {
        photos = []
    }
}
