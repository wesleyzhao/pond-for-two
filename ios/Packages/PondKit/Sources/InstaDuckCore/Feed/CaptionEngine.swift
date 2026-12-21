import Foundation

/// Writes the short line under a post when the couple has not written one themselves.
public enum CaptionEngine {
    /// "Christmas Day in Lisbon", "Saturday night in Portland", or just "Tuesday morning" without a place.
    /// Everything is read off the clock where the photo was taken, never the viewer's.
    public static func caption(for photo: Photo, place: String?) -> String {
        // The small hours belong to the evening before: 1 am after a Saturday out is still
        // "Saturday night", and 1 am on January 1st is still New Year's Eve.
        let evening = photo.localTime.addingTimeInterval(-TimeInterval(PartOfDay.nightEndsAtHour * 3600))
        let c = Photo.utcCalendar.dateComponents([.month, .day, .weekday], from: evening)
        let month = c.month ?? 1, day = c.day ?? 1, weekday = c.weekday ?? 1
        let occasion = holiday(month: month, day: day, weekday: weekday)
            ?? "\(weekdayNames[weekday - 1]) \(PartOfDay(hour: photo.localHour).rawValue)"
        guard let city = place?.placeCity else { return occasion }
        return "\(occasion) in \(city)"
    }

    private static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// `weekday` is 1 = Sunday ... 7 = Saturday.
    static func holiday(month: Int, day: Int, weekday: Int) -> String? {
        switch (month, day) {
        case (1, 1): return "New Year's Day"
        case (2, 14): return "Valentine's Day"
        case (7, 4): return "Fourth of July"
        case (10, 31): return "Halloween"
        // The fourth Thursday is the one that falls on the 22nd to the 28th.
        case (11, 22...28) where weekday == 5: return "Thanksgiving"
        case (12, 24): return "Christmas Eve"
        case (12, 25): return "Christmas Day"
        case (12, 31): return "New Year's Eve"
        default: return nil
        }
    }
}
