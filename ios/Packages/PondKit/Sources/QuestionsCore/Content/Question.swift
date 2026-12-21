/// How a question is answered.
public enum QuestionKind: String, Codable, Equatable, Sendable {
    /// Answered in the member's own words.
    case open
    /// Answered by choosing one of two options, with an optional line of text.
    case pick
}

extension QuestionKind {
    /// Whether these are the options a question of this kind must come with: none when it is
    /// open, and two different, non-blank ones when it is a pick.
    func accepts(options: [String]) -> Bool {
        switch self {
        case .open:
            return options.isEmpty
        case .pick:
            return options.count == Question.optionCount
                && Set(options).count == Question.optionCount
                && !options.contains(where: \.isBlank)
        }
    }
}

/// One question from a pack, as this build ships it.
public struct Question: Equatable, Sendable, Identifiable {
    /// Unique across all packs and never reused, for example `deep-015`.
    public let id: String
    /// Whether it is answered in words or by choosing.
    public let kind: QuestionKind
    /// The question as the couple reads it.
    public let text: String
    /// The two choices of a pick, in the order they are shown. Empty for an open question.
    public let options: [String]
    /// How much the question asks of a couple: 1 is light, 3 is the hardest.
    public let depth: Int

    /// A question as written. Nothing is checked here: `QuestionLibrary` checks every
    /// question it is given and is the only way questions reach the rest of the module.
    public init(id: String, kind: QuestionKind, text: String, options: [String] = [], depth: Int) {
        self.id = id
        self.kind = kind
        self.text = text
        self.options = options
        self.depth = depth
    }
}

extension Question {
    /// The depths a question can have.
    public static let depths = 1...3
    /// How many options a pick has.
    public static let optionCount = 2
}
