import Foundation
import PondCore

/// Everything the library holds for one place name.
public struct PlaceSummary: Identifiable, Hashable, Sendable {
    public let name: String
    public let photoCount: Int
    /// Distinct local days with a photo here.
    public let dayCount: Int
    public let cover: Photo
    public let centroid: Coordinate?
    public let firstDate: Date
    public let lastDate: Date

    public var id: String { name }
}

/// A stay away from home.
public struct Trip: Identifiable, Hashable, Sendable {
    /// "Lisbon", "Portugal": the city, the country or state, or the most photographed stop.
    public let name: String
    /// Never empty, oldest first.
    public let photos: [Photo]
    public let cover: Photo

    /// The first photo's key, so the id survives re-syncs that only append photos.
    public var id: PhotoKey { photos[0].key }
    public var start: Date { photos[0].takenAt }
    public var end: Date { photos[photos.count - 1].takenAt }
}

/// The numbers on the profile header.
public struct LibraryStats: Hashable, Sendable {
    public let photoCount: Int
    public let postCount: Int
    public let placeCount: Int
    /// Distinct local days with at least one photo.
    public let dayCount: Int
    public let firstDate: Date?
    public let lastDate: Date?
}

extension String {
    /// "Lisbon" for "Lisbon, Portugal".
    var placeCity: String {
        split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? self
    }
}
