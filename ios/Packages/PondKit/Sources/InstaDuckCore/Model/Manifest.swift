import Foundation
import PondCore

/// Everything the server knows about a space's photos, in one document.
/// Photos are unique by `key` and sorted by `takenAt` ascending.
public struct Manifest: Codable, Hashable, Sendable {
    public struct Album: Codable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let count: Int
        public init(id: String, title: String, count: Int) {
            self.id = id
            self.title = title
            self.count = count
        }
    }

    /// A hash of the photo list. Not the HTTP ETag: the albums can change without it.
    public let version: String
    public let generatedAt: Date
    public let albums: [Album]
    public let photos: [Photo]

    public init(version: String, generatedAt: Date, albums: [Album], photos: [Photo]) {
        self.version = version
        self.generatedAt = generatedAt
        self.albums = albums
        self.photos = photos.sorted { ($0.takenAt, $0.key) < ($1.takenAt, $1.key) }
    }

    enum CodingKeys: String, CodingKey { case version, generatedAt, albums, photos }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let generatedMs = try c.decodeIfPresent(Double.self, forKey: .generatedAt) ?? 0
        // One malformed photo must never take the whole library down.
        let lossy = try c.decode([Lossy<Photo>].self, forKey: .photos)
        var seen = Set<PhotoKey>()
        let photos = lossy.compactMap(\.value).filter { seen.insert($0.key).inserted }
        self.init(
            version: try c.decode(String.self, forKey: .version),
            generatedAt: Date(timeIntervalSince1970: generatedMs / 1000),
            albums: try c.decodeIfPresent([Album].self, forKey: .albums) ?? [],
            photos: photos
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode((generatedAt.timeIntervalSince1970 * 1000).rounded(), forKey: .generatedAt)
        try c.encode(albums, forKey: .albums)
        try c.encode(photos, forKey: .photos)
    }

    public static let empty = Manifest(version: "empty", generatedAt: Date(timeIntervalSince1970: 0), albums: [], photos: [])
}

/// Decodes to `nil` instead of throwing, so arrays survive bad elements.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
