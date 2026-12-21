import Foundation

/// Stable identity of a photo across albums and re-syncs (Google's content dedup key).
/// Likes, comments and saves attach to this, never to a feed post, so regrouping photos
/// into different posts can never orphan social state.
public struct PhotoKey: RawRepresentable, Hashable, Codable, Sendable, Comparable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
    public static func < (lhs: PhotoKey, rhs: PhotoKey) -> Bool { lhs.rawValue < rhs.rawValue }
    public var description: String { rawValue }
}

/// A calendar day in the timezone the photo was taken in.
public struct DayStamp: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int
    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }
    public static func < (lhs: DayStamp, rhs: DayStamp) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
    /// Day number within a non-leap year, 1...365 (Feb 29 folds onto Feb 28). Used for "on this day" matching.
    public var dayOfYear: Int {
        let cumulative = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
        return cumulative[month - 1] + min(day, month == 2 ? 28 : 31)
    }

    /// The calendar day `date` falls on for someone whose clock is in `timeZone`: "which day is it".
    public init(_ date: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }
}
