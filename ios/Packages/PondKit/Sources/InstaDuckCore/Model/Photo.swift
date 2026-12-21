import Foundation
import PondCore

public struct Coordinate: Hashable, Codable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in kilometres.
    public func distance(to other: Coordinate) -> Double {
        let radius = 6371.0
        let lat1 = latitude * .pi / 180, lat2 = other.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLng = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLng / 2) * sin(dLng / 2)
        return 2 * radius * asin(min(1, sqrt(a)))
    }
}

public struct Photo: Identifiable, Hashable, Sendable {
    public let key: PhotoKey
    /// Size-less image URL. Use `ImageURL` to request a concrete rendition.
    public let baseURL: String
    public let width: Int
    public let height: Int
    public let takenAt: Date
    /// Offset from UTC, in seconds, of the place the photo was taken.
    public let utcOffset: Int
    public let addedAt: Date
    public let coordinate: Coordinate?
    /// Human readable place, already normalised by the server ("Rome, Italy").
    public let place: String?
    /// Duration of the attached live/motion clip in milliseconds, when there is one.
    public let liveDurationMs: Int?

    public var id: PhotoKey { key }

    public init(
        key: PhotoKey, baseURL: String, width: Int, height: Int, takenAt: Date, utcOffset: Int,
        addedAt: Date, coordinate: Coordinate? = nil, place: String? = nil, liveDurationMs: Int? = nil
    ) {
        self.key = key
        self.baseURL = baseURL
        self.width = max(1, width)
        self.height = max(1, height)
        self.takenAt = takenAt
        self.utcOffset = utcOffset
        self.addedAt = addedAt
        self.coordinate = coordinate
        self.place = place
        self.liveDurationMs = liveDurationMs
    }

    /// width / height
    public var aspectRatio: Double { Double(width) / Double(height) }
    public var isPortrait: Bool { height > width }

    /// The wall-clock instant shifted so that reading it as UTC yields local time where the photo was taken.
    public var localTime: Date { takenAt.addingTimeInterval(TimeInterval(utcOffset)) }

    public var localDay: DayStamp {
        let c = Photo.utcCalendar.dateComponents([.year, .month, .day], from: localTime)
        return DayStamp(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// Hour of day (0...23) where the photo was taken.
    public var localHour: Int { Photo.utcCalendar.component(.hour, from: localTime) }

    /// 1 = Sunday ... 7 = Saturday, where the photo was taken.
    public var localWeekday: Int { Photo.utcCalendar.component(.weekday, from: localTime) }

    static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()
}

extension Photo: Codable {
    // Wire format is compact because the manifest carries ~1.5k of these.
    enum CodingKeys: String, CodingKey {
        case key, url, w, h, t, tz, added, lat, lng, place, live
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lat = try c.decodeIfPresent(Double.self, forKey: .lat)
        let lng = try c.decodeIfPresent(Double.self, forKey: .lng)
        let takenMs = try c.decode(Double.self, forKey: .t)
        let addedMs = try c.decodeIfPresent(Double.self, forKey: .added) ?? takenMs
        let offsetMs = try c.decodeIfPresent(Double.self, forKey: .tz) ?? 0
        // Converting an out-of-range Double to Int traps, and a trap here would take the whole
        // manifest (and every launch that reads the cached copy) down with one bad photo.
        guard abs(offsetMs) <= 86_400_000, takenMs.isFinite, addedMs.isFinite else {
            throw DecodingError.dataCorruptedError(forKey: .tz, in: c, debugDescription: "time out of range")
        }
        // A position that is not on the globe is no position.
        let onGlobe = lat.map { (-90...90).contains($0) } == true && lng.map { (-180...180).contains($0) } == true
        self.init(
            key: try c.decode(PhotoKey.self, forKey: .key),
            baseURL: try c.decode(String.self, forKey: .url),
            width: try c.decode(Int.self, forKey: .w),
            height: try c.decode(Int.self, forKey: .h),
            takenAt: Date(timeIntervalSince1970: takenMs / 1000),
            utcOffset: Int(offsetMs / 1000),
            addedAt: Date(timeIntervalSince1970: addedMs / 1000),
            coordinate: onGlobe ? Coordinate(latitude: lat!, longitude: lng!) : nil,
            place: try c.decodeIfPresent(String.self, forKey: .place),
            liveDurationMs: try c.decodeIfPresent(Int.self, forKey: .live)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(baseURL, forKey: .url)
        try c.encode(width, forKey: .w)
        try c.encode(height, forKey: .h)
        try c.encode((takenAt.timeIntervalSince1970 * 1000).rounded(), forKey: .t)
        try c.encode(Double(utcOffset) * 1000, forKey: .tz)
        try c.encode((addedAt.timeIntervalSince1970 * 1000).rounded(), forKey: .added)
        try c.encodeIfPresent(coordinate?.latitude, forKey: .lat)
        try c.encodeIfPresent(coordinate?.longitude, forKey: .lng)
        try c.encodeIfPresent(place, forKey: .place)
        try c.encodeIfPresent(liveDurationMs, forKey: .live)
    }
}
