/// A themed group of questions that a couple switches on or off as a whole.
public struct QuestionPack: Equatable, Sendable, Identifiable {
    /// What settings and history store, for example `warmup`. Never changes.
    public let id: String
    /// The name shown above a question and in settings.
    public let title: String
    /// One sentence that tells a couple what the pack is about.
    public let blurb: String
    /// The pack's questions in file order. New questions are only ever appended.
    public let questions: [Question]

    /// A pack as written. Nothing is checked here: `QuestionLibrary` checks every pack it is given.
    public init(id: String, title: String, blurb: String, questions: [Question]) {
        self.id = id
        self.title = title
        self.blurb = blurb
        self.questions = questions
    }
}
