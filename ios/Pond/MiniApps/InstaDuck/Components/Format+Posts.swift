import Foundation
import InstaDuckCore

/// How the photo feed's own things read.
extension Format {
    /// Under a post: relative for the last week, then the day the photo was taken where it was taken.
    static func postDate(_ photo: Photo, now: Date = Date()) -> String {
        let elapsed = now.timeIntervalSince(photo.takenAt)
        switch elapsed {
        case ..<60: return "Just now"
        case ..<3600: return plural(Int(elapsed / 60), "minute") + " ago"
        case ..<86_400: return plural(Int(elapsed / 3600), "hour") + " ago"
        case ..<(7 * 86_400): return plural(Int(elapsed / 86_400), "day") + " ago"
        default: return photo.localDay.title
        }
    }

    static func reason(_ reason: Post.Reason) -> String {
        switch reason {
        case .new: return "New"
        case .onThisDay(let years): return "On this day · \(plural(years, "year")) ago"
        case .thisWeek(let years): return "This week · \(plural(years, "year")) ago"
        }
    }
}
