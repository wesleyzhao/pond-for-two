/// Why a text or a choice cannot be locked in as an answer.
public enum AnswerProblem: Error, Equatable, Sendable {
    /// An open question was answered with nothing that shows: no text, or only spaces, line
    /// breaks and invisible characters.
    case empty
    /// The text has `count` characters and the limit is `limit`.
    case tooLong(count: Int, limit: Int)
    /// The text is within its limit in characters but takes `bytes` bytes to store, and the
    /// limit is `limit` (`Questions.textByteLimit`).
    case tooLarge(bytes: Int, limit: Int)
    /// A pick was answered without choosing an option.
    case choiceMissing
    /// The choice is not the index of one of the two options.
    case choiceOutOfRange(Int)
    /// An open question was answered with a choice.
    case choiceOnOpenQuestion
    /// The answer was given to another question than the one it is held against.
    case differentQuestion(answered: String)
}
