import Foundation

/// Every question this build ships, grouped in packs.
///
/// A library only exists if its file passed every check below, so code that holds one can
/// rely on: at least one pack, no empty pack, ids unique across packs, text never blank,
/// depth in 1...3, and exactly two different options on a pick.
public struct QuestionLibrary: Equatable, Sendable {
    /// The file version this build reads.
    public static let supportedVersion = 1
    /// The name of the bundled question file.
    public static let resourceName = "questions.v1.json"

    /// The packs in the order the file lists them, which is the order settings shows them.
    public let packs: [QuestionPack]

    private let packIndexByID: [String: Int]
    private let positionByQuestionID: [String: Position]

    private struct Position: Equatable, Sendable {
        var pack: Int
        var question: Int
    }

    /// Builds a library from packs, refusing them with a `QuestionLibraryError` if any check fails.
    public init(packs: [QuestionPack]) throws {
        guard !packs.isEmpty else { throw QuestionLibraryError.noPacks }
        var packIndexByID: [String: Int] = [:]
        var positionByQuestionID: [String: Position] = [:]
        for (packIndex, pack) in packs.enumerated() {
            try QuestionLibrary.check(pack, at: packIndex)
            guard packIndexByID.updateValue(packIndex, forKey: pack.id) == nil else {
                throw QuestionLibraryError.duplicatePack(pack.id)
            }
            for (questionIndex, question) in pack.questions.enumerated() {
                try QuestionLibrary.check(question, in: pack, at: questionIndex)
                let position = Position(pack: packIndex, question: questionIndex)
                guard positionByQuestionID.updateValue(position, forKey: question.id) == nil else {
                    throw QuestionLibraryError.duplicateQuestion(question.id)
                }
            }
        }
        self.packs = packs
        self.packIndexByID = packIndexByID
        self.positionByQuestionID = positionByQuestionID
    }

    /// Reads a question file, refusing it with a `QuestionLibraryError` if it is not valid.
    public init(data: Data) throws {
        let file = try QuestionLibraryFile.decode(data)
        guard file.version == QuestionLibrary.supportedVersion else {
            throw QuestionLibraryError.unsupportedVersion(file.version)
        }
        try self.init(packs: file.packs.map { pack in
            QuestionPack(
                id: pack.id, title: pack.title, blurb: pack.blurb,
                questions: try pack.questions.map(QuestionLibrary.question(from:))
            )
        })
    }

    /// The questions that ship inside this build.
    public static func bundled() throws -> QuestionLibrary {
        guard let url = Bundle.module.url(forResource: resourceName, withExtension: nil) else {
            throw QuestionLibraryError.missingResource(resourceName)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw QuestionLibraryError.unreadable(error.localizedDescription)
        }
        return try QuestionLibrary(data: data)
    }

    /// The pack with this id, if this build has it.
    public func pack(id: String) -> QuestionPack? {
        packIndexByID[id].map { packs[$0] }
    }

    /// The question with this id, if this build has it.
    public func question(id: String) -> Question? {
        positionByQuestionID[id].map { packs[$0.pack].questions[$0.question] }
    }

    /// The pack that holds the question with this id, if this build has it.
    public func pack(ofQuestion id: String) -> QuestionPack? {
        positionByQuestionID[id].map { packs[$0.pack] }
    }

    /// How many questions the library holds in all packs together.
    public var questionCount: Int { positionByQuestionID.count }
}

// MARK: - Checks

extension QuestionLibrary {
    private static func question(from entry: QuestionLibraryFile.Entry) throws -> Question {
        guard let kind = QuestionKind(rawValue: entry.kind) else {
            throw QuestionLibraryError.unknownKind(question: entry.id, kind: entry.kind)
        }
        return Question(id: entry.id, kind: kind, text: entry.text, options: entry.options ?? [], depth: entry.depth)
    }

    private static func check(_ pack: QuestionPack, at index: Int) throws {
        let name = pack.id.isBlank ? "number \(index + 1)" : pack.id
        for (field, value) in [("id", pack.id), ("title", pack.title), ("blurb", pack.blurb)] where value.isBlank {
            throw QuestionLibraryError.blankPackField(pack: name, field: field)
        }
        guard !pack.questions.isEmpty else { throw QuestionLibraryError.emptyPack(pack.id) }
    }

    private static func check(_ question: Question, in pack: QuestionPack, at index: Int) throws {
        guard !question.id.isBlank else {
            throw QuestionLibraryError.blankQuestionID(pack: pack.id, position: index + 1)
        }
        guard !question.text.isBlank else { throw QuestionLibraryError.blankText(question: question.id) }
        guard Question.depths.contains(question.depth) else {
            throw QuestionLibraryError.depthOutOfRange(question: question.id, depth: question.depth)
        }
        guard question.kind.accepts(options: question.options) else {
            throw QuestionLibraryError.badOptions(question: question.id)
        }
    }
}
