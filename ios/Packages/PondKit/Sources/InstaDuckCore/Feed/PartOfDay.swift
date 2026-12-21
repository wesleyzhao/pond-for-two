import Foundation
import PondCore

/// The four stretches of a day. The feed reshuffles when the viewer crosses into a new one,
/// and captions name the one a photo was taken in.
public enum PartOfDay: String, Hashable, Sendable {
    case night, morning, afternoon, evening

    static let nightEndsAtHour = 5

    /// `hour` is 0...23 on a local clock.
    public init(hour: Int) {
        switch hour {
        case PartOfDay.nightEndsAtHour..<11: self = .morning
        case 11..<17: self = .afternoon
        case 17..<22: self = .evening
        default: self = .night
        }
    }
}

/// The viewer's wall clock: which day it is for them and which part of it.
struct ViewerClock: Hashable {
    let today: DayStamp
    let part: PartOfDay

    init(now: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        today = DayStamp(now, in: timeZone)
        part = PartOfDay(hour: calendar.component(.hour, from: now))
    }
}
