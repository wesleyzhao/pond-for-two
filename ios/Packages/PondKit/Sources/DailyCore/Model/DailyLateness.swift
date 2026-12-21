import Foundation

/// How a post stands against its day's moment, as a value a view can word: "On time" or
/// "2 h late".
public enum DailyLateness: Equatable, Sendable {
    /// Taken within five minutes of the moment.
    case onTime
    /// Taken this long after the moment.
    case late(DailySpan)

    /// The lateness a stored `DailyPost.lateBy` means. Anything up to the five minutes of
    /// grace is on time, and nothing is later than the longest round.
    public init(lateBy seconds: Int) {
        if seconds <= DailyRound.onTimeGrace {
            self = .onTime
        } else {
            self = .late(DailySpan(seconds: min(seconds, DailyRound.longestDuration)))
        }
    }
}

/// Where an open round stands for someone who has not posted yet: still on time, with the
/// seconds left ("1:42 left to be on time"), or already late ("Today's Ripple · 3 h ago").
public enum DailyCountdown: Equatable, Sendable {
    /// A photo taken now is on time, and stays so for this many more seconds.
    case onTime(secondsLeft: Int)
    /// The moment was this long ago and a photo taken now is late.
    case late(DailySpan)
}

extension DailyRound {
    /// Where this round stands at `now` for someone who has not posted. It turns late at the
    /// same instant `lateBy(takenAt:)` starts storing a late post.
    public func countdown(at now: Date) -> DailyCountdown {
        let late = lateBy(takenAt: now)
        guard late == 0 else { return .late(DailySpan(seconds: late)) }
        let sinceMoment = max(0, Int(saturating: now.timeIntervalSince(opensAt).rounded(.down)))
        return .onTime(secondsLeft: Self.onTimeGrace - sinceMoment)
    }
}
