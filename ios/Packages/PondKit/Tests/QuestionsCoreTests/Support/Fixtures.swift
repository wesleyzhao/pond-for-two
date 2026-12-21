import Foundation
import XCTest
@testable import QuestionsCore

/// Small libraries and files for tests, so each test states only what it is about.
enum Fixtures {
    /// A question whose id is `<pack>-<number>` with three digits, as the shipped ids are.
    static func question(_ pack: String, _ number: Int, depth: Int = 1, pick: Bool = false) -> Question {
        let id = pack + "-" + String(format: "%03d", number)
        return Question(
            id: id, kind: pick ? .pick : .open, text: "What about \(id)?",
            options: pick ? ["This", "That"] : [], depth: depth
        )
    }

    /// A pack whose questions have the given depths, in order.
    static func pack(_ id: String, depths: [Int]) -> QuestionPack {
        QuestionPack(
            id: id, title: "Pack \(id)", blurb: "About \(id).",
            questions: depths.enumerated().map { question(id, $0.offset + 1, depth: $0.element) }
        )
    }

    /// A library of packs given as id and depths. Fails the test if the packs are not valid.
    static func library(_ packs: [(id: String, depths: [Int])]) throws -> QuestionLibrary {
        try QuestionLibrary(packs: packs.map { pack($0.id, depths: $0.depths) })
    }

    /// The bytes of a question file with one pack, `p`, holding the given questions as JSON objects.
    static func file(version: Int = 1, questions: String) -> Data {
        Data("""
        {"version": \(version), "packs": [{"id": "p", "title": "P", "blurb": "About p.", "questions": [\(questions)]}]}
        """.utf8)
    }
}

/// Runs `body` and returns the `QuestionLibraryError` it throws, failing the test if it throws
/// anything else or nothing.
func libraryError(
    _ body: @autoclosure () throws -> QuestionLibrary, file: StaticString = #filePath, line: UInt = #line
) -> QuestionLibraryError? {
    do {
        _ = try body()
        XCTFail("expected the library to be refused", file: file, line: line)
    } catch let error as QuestionLibraryError {
        return error
    } catch {
        XCTFail("expected a QuestionLibraryError, got \(error)", file: file, line: line)
    }
    return nil
}

extension Fixtures {
    /// A pinned open question, `q-001` of pack `q`.
    static let openDay = QuestionOfDay(
        Question(id: "q-001", kind: .open, text: "What made you laugh today?", depth: 1),
        in: QuestionPack(id: "q", title: "Pack q", blurb: "About q.", questions: [])
    )

    /// A pinned pick, `q-002` of pack `q`, between "Tea" and "Coffee".
    static let pickDay = QuestionOfDay(
        Question(id: "q-002", kind: .pick, text: "Which one?", options: ["Tea", "Coffee"], depth: 1),
        in: QuestionPack(id: "q", title: "Pack q", blurb: "About q.", questions: [])
    )

    /// Another pinned pick, `q-003` of pack `q`, between "Sea" and "Mountains".
    static let otherPickDay = QuestionOfDay(
        Question(id: "q-003", kind: .pick, text: "Where to?", options: ["Sea", "Mountains"], depth: 1),
        in: QuestionPack(id: "q", title: "Pack q", blurb: "About q.", questions: [])
    )

    /// An answer that must be valid, for tests that are about something else.
    static func answer(
        to question: QuestionOfDay, _ text: String = "Because.", choice: Int? = nil
    ) throws -> Answer {
        try Answer.make(to: question, text: text, choice: choice ?? (question.kind == .pick ? 0 : nil)).get()
    }
}
