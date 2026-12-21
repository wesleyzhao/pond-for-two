import Foundation

/// A length of time, rounded down the way Ripple's screens say it: "14 min", "2 h".
public enum DailySpan: Equatable, Sendable {
    /// Less than an hour: 0 to 59 whole minutes. Zero is for the view to word ("just now").
    case minutes(Int)
    /// An hour or more, in whole hours.
    case hours(Int)

    /// The span of `seconds`; a negative count is no time at all.
    public init(seconds: Int) {
        let seconds = max(0, seconds)
        self = seconds < 3600 ? .minutes(seconds / 60) : .hours(seconds / 3600)
    }

    /// The span from `earlier` to `later`, for lines such as "posted 14 min ago".
    public init(from earlier: Date, to later: Date) {
        self.init(seconds: Int(saturating: later.timeIntervalSince(earlier).rounded(.down)))
    }
}
