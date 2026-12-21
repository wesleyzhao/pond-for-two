import PondCore

/// One day of Deep End as a screen shows it: the question and where I stand on it.
public struct QuestionDayState: Equatable, Sendable, Identifiable {
    /// The day the question belongs to.
    public let day: DayStamp
    /// The question that was pinned for the day.
    public let question: QuestionOfDay
    /// Where I stand on it.
    public let phase: DayPhase
    /// Whether my partner has answered, in every phase. History fills the partner's avatar with it.
    public let partnerAnswered: Bool

    /// A day has one question, so the day identifies the row.
    public var id: DayStamp { day }

    /// Whether I have locked in an answer, sent or not.
    public var iAnswered: Bool {
        if case .unanswered = phase { return false }
        return true
    }
}

/// Turns what a phone holds about the days into what its screens show.
public enum QuestionDays {
    /// The phase the answers put a day in.
    ///
    /// My partner's answer is never part of the result before mine is on the server, whatever
    /// this phone was sent: without an answer of mine the day is `unanswered`, and while mine
    /// is still being sent it is `sending`.
    ///
    /// - Parameter revealSeen: Whether this phone has already shown this day's pair.
    public static func phase(of answers: DayAnswers, revealSeen: Bool) -> DayPhase {
        guard let mine = answers.mine else {
            return .unanswered(partnerAnswered: answers.partnerAnswered || answers.theirs != nil)
        }
        if answers.mineIsPending { return .sending(mine: mine) }
        guard let theirs = answers.theirs else { return .waiting(mine: mine) }
        return .revealed(mine: mine, theirs: theirs, firstLook: !revealSeen)
    }

    /// The state of one day, or nil while the day has no pinned question.
    public static func state(
        of day: DayStamp, question: QuestionOfDay?, answers: DayAnswers, revealSeen: Bool
    ) -> QuestionDayState? {
        guard let question else { return nil }
        return QuestionDayState(
            day: day, question: question, phase: phase(of: answers, revealSeen: revealSeen),
            partnerAnswered: answers.partnerAnswered || answers.theirs != nil
        )
    }

    /// The days before `today` that have a pinned question, newest first.
    ///
    /// A past day is never closed: one I have not answered is `unanswered` here and can still
    /// be answered, which moves it on to `waiting` or `revealed` like today's.
    ///
    /// - Parameters:
    ///   - questions: The pinned question of each day.
    ///   - answers: What this phone holds about the answers of each day. A day without an
    ///     entry has no answers.
    ///   - seenReveals: The days whose pair this phone has already shown.
    public static func history(
        questions: [DayStamp: QuestionOfDay],
        answers: [DayStamp: DayAnswers],
        seenReveals: Set<DayStamp>,
        before today: DayStamp
    ) -> [QuestionDayState] {
        questions.keys.filter { $0 < today }.sorted(by: >).compactMap { day in
            state(of: day, question: questions[day], answers: answers[day] ?? DayAnswers(), revealSeen: seenReveals.contains(day))
        }
    }
}
