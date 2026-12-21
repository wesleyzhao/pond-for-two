import Foundation

/// One member's answer to a day's question, locked once it is written.
///
/// Stored in `questions.answers`, owned by the member and sealed under the day's key: the
/// partner can read it only after writing their own for the same day.
///
/// An answer to an open question is its `text`. An answer to a pick is a `choice` and, if
/// the member added one, a line of `text`.
public struct Answer: Codable, Equatable, Sendable {
    /// The value version this build reads and writes.
    public static let version = 1
    /// The most characters an answer to an open question can have. The least is one.
    public static let openLimit = 2_000
    /// The most characters the optional line under a pick can have.
    public static let pickLineLimit = 280

    /// The version of this value's shape. Always `version` for a value this build holds.
    public let v: Int
    /// The id of the question that was answered. A day's pinned question can turn out to be
    /// another one than a phone showed while offline; this is how that is noticed.
    public let question: String
    /// For a pick, the index of the chosen option: 0 or 1. Nil for an open question.
    public let choice: Int?
    /// For an open question, the answer. For a pick, the optional line, or the empty string.
    public let text: String

    /// Makes the answer to lock in for `question`, or says what is wrong with it.
    ///
    /// The text is tidied before it is checked. A character the server refuses in a record's
    /// value (U+0000) is dropped, wherever it stands: it is never the reason an answer is
    /// refused. Then the spaces and line breaks around the text go, and a pick's line is
    /// also brought onto one line. Length is counted in characters as a person sees them,
    /// after that tidying. An open answer must show something: one made only of invisible
    /// characters is empty. No text may take more than `Questions.textByteLimit` bytes.
    public static func make(to question: QuestionOfDay, text: String, choice: Int? = nil) -> Result<Answer, AnswerProblem> {
        switch (question.kind, choice) {
        case (.open, .some):
            return .failure(.choiceOnOpenQuestion)
        case (.pick, .none):
            return .failure(.choiceMissing)
        case (.open, .none), (.pick, .some):
            return checked(question: question.question, choice: choice, text: text)
        }
    }

    /// What is wrong with this answer as an answer to `question`, or nil if it fits.
    ///
    /// A stored answer is always well formed on its own; this adds the checks that need the
    /// question: that it is the one that was answered, and that its kind matches.
    public func problem(asAnswerTo question: QuestionOfDay) -> AnswerProblem? {
        guard self.question == question.question else { return .differentQuestion(answered: self.question) }
        switch (question.kind, choice) {
        case (.open, .some): return .choiceOnOpenQuestion
        case (.pick, .none): return .choiceMissing
        case (.open, .none), (.pick, .some): return nil
        }
    }

    /// The option this answer chose, in the question's words. Nil for an answer to an open
    /// question and for an answer that does not fit `question`.
    public func chosenOption(in question: QuestionOfDay) -> String? {
        guard problem(asAnswerTo: question) == nil, let choice, question.options.indices.contains(choice) else {
            return nil
        }
        return question.options[choice]
    }

    private enum CodingKeys: String, CodingKey {
        case v, question, choice, text
    }

    /// Reads an answer written by any phone, tidying its text and applying the same limits
    /// as `make`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try RecordVersion.require(Answer.version, in: container, forKey: .v)
        let question = try container.decode(String.self, forKey: .question)
        guard !question.isBlank else {
            throw DecodingError.dataCorruptedError(forKey: .question, in: container, debugDescription: "\"question\" is blank.")
        }
        let checked = Answer.checked(
            question: question,
            choice: try container.decodeIfPresent(Int.self, forKey: .choice),
            text: try container.decode(String.self, forKey: .text)
        )
        switch checked {
        case .success(let answer):
            self = answer
        case .failure(let problem):
            throw DecodingError.dataCorruptedError(forKey: .text, in: container, debugDescription: "Not an answer: \(problem).")
        }
    }

    private init(question: String, choice: Int?, text: String) {
        self.v = Answer.version
        self.question = question
        self.choice = choice
        self.text = text
    }

    /// The checks that need no question: a choice means a pick, no choice means open.
    private static func checked(question: String, choice: Int?, text written: String) -> Result<Answer, AnswerProblem> {
        let text = written.storable
        if let choice {
            guard (0..<Question.optionCount).contains(choice) else { return .failure(.choiceOutOfRange(choice)) }
            let line = text.components(separatedBy: .newlines).map(\.trimmed).filter { !$0.isBlank }.joined(separator: " ")
            return fitting(line, limit: pickLineLimit).map { Answer(question: question, choice: choice, text: $0) }
        }
        let answer = text.trimmed
        guard !answer.isBlank else { return .failure(.empty) }
        return fitting(answer, limit: openLimit).map { Answer(question: question, choice: nil, text: $0) }
    }

    /// `text` if it has at most `limit` characters and can be stored, or the reason it cannot.
    private static func fitting(_ text: String, limit: Int) -> Result<String, AnswerProblem> {
        guard text.count <= limit else { return .failure(.tooLong(count: text.count, limit: limit)) }
        let bytes = text.utf8.count
        guard bytes <= Questions.textByteLimit else { return .failure(.tooLarge(bytes: bytes, limit: Questions.textByteLimit)) }
        return .success(text)
    }
}
