import Foundation
import PondCore

extension DayStamp {
    private static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]

    /// "June 2025"
    public var monthTitle: String { "\(DayStamp.monthNames[month - 1]) \(year)" }

    /// "March 9, 2025"
    public var title: String { "\(DayStamp.monthNames[month - 1]) \(day), \(year)" }

    /// How this day relates to `today` as an anniversary: how many calendar days it sits from
    /// today's date (0 = the same month and day) and how many years back, rounded, so that
    /// December 30th seen on January 2nd is one year ago rather than two.
    /// `dayOfYear` folds February 29th onto the 28th, so leap-day photos come back every year.
    func anniversary(seenOn today: DayStamp) -> (daysOff: Int, yearsAgo: Int) {
        let apart = abs(dayOfYear - today.dayOfYear)
        let years = Double(today.year - year) + Double(today.dayOfYear - dayOfYear) / 365
        return (min(apart, 365 - apart), Int(years.rounded()))
    }
}
