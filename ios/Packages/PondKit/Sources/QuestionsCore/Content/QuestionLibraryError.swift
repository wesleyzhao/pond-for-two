import Foundation

/// Why a question file was refused. Every case names what is wrong so the file can be fixed.
public enum QuestionLibraryError: Error, Equatable, Sendable {
    /// The build has no question file in its bundle.
    case missingResource(String)
    /// The bytes are not the JSON shape of a question file.
    case unreadable(String)
    /// The file says it is a version this build does not know.
    case unsupportedVersion(Int)
    /// The file holds no packs.
    case noPacks
    /// A pack has no id, title or blurb. `pack` is its id, or its position when the id is the blank one.
    case blankPackField(pack: String, field: String)
    /// Two packs share an id.
    case duplicatePack(String)
    /// A pack holds no questions.
    case emptyPack(String)
    /// A question has no id. `position` counts from 1 within the pack.
    case blankQuestionID(pack: String, position: Int)
    /// Two questions share an id, in one pack or across packs.
    case duplicateQuestion(String)
    /// A question's kind is not one this build knows.
    case unknownKind(question: String, kind: String)
    /// A question has no text.
    case blankText(question: String)
    /// A question's depth is outside 1 to 3.
    case depthOutOfRange(question: String, depth: Int)
    /// A pick does not have exactly two different, non-blank options, or an open question has options.
    case badOptions(question: String)
}

extension QuestionLibraryError: LocalizedError, CustomStringConvertible {
    /// The refusal in a sentence, naming the pack or question at fault.
    public var description: String {
        switch self {
        case .missingResource(let name):
            return "The question file \(name) is not in the app."
        case .unreadable(let reason):
            return "The question file cannot be read: \(reason)"
        case .unsupportedVersion(let version):
            return "The question file is version \(version); this build reads version \(QuestionLibrary.supportedVersion)."
        case .noPacks:
            return "The question file has no packs."
        case .blankPackField(let pack, let field):
            return "Pack \(pack) has no \(field)."
        case .duplicatePack(let id):
            return "Two packs have the id \(id)."
        case .emptyPack(let id):
            return "Pack \(id) has no questions."
        case .blankQuestionID(let pack, let position):
            return "Question \(position) of pack \(pack) has no id."
        case .duplicateQuestion(let id):
            return "Two questions have the id \(id)."
        case .unknownKind(let question, let kind):
            return "Question \(question) has the unknown kind \"\(kind)\"."
        case .blankText(let question):
            return "Question \(question) has no text."
        case .depthOutOfRange(let question, let depth):
            return "Question \(question) has depth \(depth); depth runs from \(Question.depths.lowerBound) to \(Question.depths.upperBound)."
        case .badOptions(let question):
            return "Question \(question) must have exactly \(Question.optionCount) different options if it is a pick, and none if it is open."
        }
    }

    /// The same sentence, for code that reports errors through `LocalizedError`.
    public var errorDescription: String? { description }
}
