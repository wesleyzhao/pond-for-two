import Foundation
import PondCore

/// A stretch of photos taken together: no gap over three hours and no move over 20 km.
public struct Moment: Identifiable, Hashable, Sendable {
    /// Never empty, oldest first.
    public let photos: [Photo]
    /// Most common place among the photos that have one.
    public let place: String?
    public let centroid: Coordinate?

    /// The first photo's key, so the id survives re-syncs that only append photos.
    public var id: PhotoKey { photos[0].key }
    public var start: Date { photos[0].takenAt }
    public var end: Date { photos[photos.count - 1].takenAt }

    /// Takes of the same shot: runs of photos at most 8 seconds apart. Every photo is in exactly one run.
    public var bursts: [[Photo]] {
        Grouping.bursts(in: photos).map { Array(photos[$0]) }
    }
}
