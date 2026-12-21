/// Where one member stands on one day's question.
///
/// ```
/// unanswered ─lock in─▶ sending ─accepted─▶ waiting ─partner answers─▶ revealed
///                                    └─────partner had answered──────▶ revealed
/// ```
public enum DayPhase: Equatable, Sendable {
    /// I have not answered. `partnerAnswered` says whether my partner has, never what.
    case unanswered(partnerAnswered: Bool)
    /// I locked my answer in on this phone and the server has not accepted it yet.
    case sending(mine: Answer)
    /// My answer is on the server and my partner's cannot be read yet.
    case waiting(mine: Answer)
    /// Both have answered and both answers can be read. `firstLook` is true until this phone
    /// has shown the pair once, which is when the two cards turn over.
    case revealed(mine: Answer, theirs: Answer, firstLook: Bool)
}

/// What this phone holds about the two answers to one day's question.
public struct DayAnswers: Equatable, Sendable {
    /// My answer, if I have locked one in.
    public var mine: Answer?
    /// Whether my answer is still waiting on this phone to be sent.
    public var mineIsPending: Bool
    /// Whether my partner has an answer on the server. Known before it can be read.
    public var partnerAnswered: Bool
    /// My partner's answer, once the server lets this phone read it: after mine is stored.
    public var theirs: Answer?

    /// What a phone holds about a day. With no arguments: nobody has answered.
    public init(mine: Answer? = nil, mineIsPending: Bool = false, partnerAnswered: Bool = false, theirs: Answer? = nil) {
        self.mine = mine
        self.mineIsPending = mineIsPending
        self.partnerAnswered = partnerAnswered
        self.theirs = theirs
    }
}
