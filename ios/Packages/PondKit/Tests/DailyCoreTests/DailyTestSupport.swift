import Foundation
import XCTest
import PondCore
@testable import DailyCore

/// Shared helpers for DailyCore's tests. Nothing here reads the real clock or the phone's zone.
enum Fixture {
    static let space = "5f0c1a52-9d1e-4a36-8a0b-0d3f6f1f8c11"

    static let losAngeles = zone("America/Los_Angeles")
    static let london = zone("Europe/London")
    static let kolkata = zone("Asia/Kolkata")
    static let lordHowe = zone("Australia/Lord_Howe")
    static let kiritimati = zone("Pacific/Kiritimati")
    static let utc = zone("UTC")

    /// A zone the test machine must know. A missing zone database fails loudly here instead
    /// of quietly testing UTC.
    static func zone(_ identifier: String) -> TimeZone {
        guard let zone = TimeZone(identifier: identifier) else {
            fatalError("the test machine has no time zone named \(identifier)")
        }
        return zone
    }

    /// The couple's schedule in Los Angeles with the default window.
    static func schedule(
        window: DailyWindow = DailyWindow(), zone: TimeZone = losAngeles, space: String = space
    ) -> DailySchedule {
        DailySchedule(space: space, window: window, zone: zone)
    }

    /// An instant given as a UTC reading.
    static func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        let days = DayStamp(year: year, month: month, day: day).dayNumber
        return Date(timeIntervalSince1970: TimeInterval(days * 86_400 + hour * 3600 + minute * 60 + second))
    }

    /// Foundation's Gregorian calendar in `zone`: the independent check on DailyCore's own
    /// arithmetic.
    static func gregorian(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// What a clock in `zone` shows at `instant`, by Foundation's calendar.
    static func wallClock(at instant: Date, in zone: TimeZone) -> (day: DayStamp, minute: Int) {
        let parts = gregorian(in: zone).dateComponents([.year, .month, .day, .hour, .minute], from: instant)
        let day = DayStamp(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
        return (day, (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    /// Numbers `DayStamp` accepts that are no day, from slightly off to absurd.
    static let daysThatDoNotExist = [
        day(2026, 2, 30), day(2027, 2, 29), day(2026, 13, 1), day(2026, 6, 0), day(0, 0, 0),
        day(.max, 1, 1), day(.min, 1, 1), day(2026, .max, 1), day(2026, .min, 1), day(2026, 6, .max), day(2026, 6, .min),
        day(.max, .max, .max), day(.min, .min, .min),
    ]

    static let backID = uuid("11111111-1111-4111-8111-111111111111")
    static let frontID = uuid("22222222-2222-4222-8222-222222222222")

    static func uuid(_ text: String) -> UUID {
        guard let id = UUID(uuidString: text) else { fatalError("\(text) is not a UUID") }
        return id
    }

    /// A valid post. Each call gives new media ids unless they are passed in.
    static func post(
        back: UUID = UUID(), front: UUID = UUID(), takenAt: Date = utc(2026, 12, 20, 22, 36), lateBy: Int = 0,
        caption: String? = nil
    ) -> DailyPost {
        DailyPost(back: back, front: front, takenAt: takenAt, lateBy: lateBy, caption: caption)
    }

    /// JSON with its keys in a fixed order, so a stored shape can be compared as text.
    static func json<Value: Encodable>(_ value: Value) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }
}

func day(_ year: Int, _ month: Int, _ day: Int) -> DayStamp {
    DayStamp(year: year, month: month, day: day)
}
