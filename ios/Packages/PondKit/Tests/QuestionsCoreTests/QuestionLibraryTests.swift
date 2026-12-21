import XCTest
@testable import QuestionsCore

final class QuestionLibraryTests: XCTestCase {
    private let open = #"{"id": "p-001", "kind": "open", "text": "Why?", "depth": 2}"#
    private let pick = #"{"id": "p-002", "kind": "pick", "text": "Which?", "options": ["Tea", "Coffee"], "depth": 1}"#

    // MARK: A valid file

    func testAValidFileLoadsItsPacksAndQuestionsInFileOrder() throws {
        let library = try QuestionLibrary(data: Fixtures.file(questions: "\(open), \(pick)"))
        XCTAssertEqual(library.packs.map(\.id), ["p"])
        XCTAssertEqual(library.packs[0].title, "P")
        XCTAssertEqual(library.packs[0].blurb, "About p.")
        XCTAssertEqual(library.packs[0].questions, [
            Question(id: "p-001", kind: .open, text: "Why?", depth: 2),
            Question(id: "p-002", kind: .pick, text: "Which?", options: ["Tea", "Coffee"], depth: 1),
        ])
        XCTAssertEqual(library.questionCount, 2)
    }

    func testAQuestionAndItsPackAreFoundByID() throws {
        let library = try Fixtures.library([("a", [1, 2]), ("b", [3])])
        XCTAssertEqual(library.question(id: "b-001")?.depth, 3)
        XCTAssertEqual(library.pack(ofQuestion: "a-002")?.id, "a")
        XCTAssertEqual(library.pack(id: "b")?.questions.count, 1)
    }

    func testAnIDThisBuildDoesNotHaveIsNotFound() throws {
        let library = try Fixtures.library([("a", [1])])
        XCTAssertNil(library.question(id: "a-002"))
        XCTAssertNil(library.question(id: ""))
        XCTAssertNil(library.pack(ofQuestion: "zz-001"))
        XCTAssertNil(library.pack(id: "A"))
    }

    func testUnknownFieldsInAFileAreIgnored() throws {
        let data = Data("""
        {"version": 1, "note": "x", "packs": [{"id": "p", "title": "P", "blurb": "B", "color": "red",
          "questions": [{"id": "p-001", "kind": "open", "text": "Why?", "depth": 1, "tags": ["new"]}]}]}
        """.utf8)
        XCTAssertEqual(try QuestionLibrary(data: data).questionCount, 1)
    }

    // MARK: Files that are not question files

    func testBytesThatAreNotJSONAreRefusedWithAMessage() {
        for bytes in [Data(), Data("not json".utf8), Data([0xFF, 0xFE, 0x00]), Data("[1, 2, 3]".utf8), Data("null".utf8)] {
            guard case .unreadable(let reason)? = libraryError(try QuestionLibrary(data: bytes)) else {
                return XCTFail("expected unreadable for \(Array(bytes.prefix(8)))")
            }
            XCTAssertFalse(reason.isEmpty)
        }
    }

    func testAMissingFieldIsNamedInTheMessage() {
        let data = Fixtures.file(questions: #"{"id": "p-001", "kind": "open", "text": "Why?"}"#)
        guard case .unreadable(let reason)? = libraryError(try QuestionLibrary(data: data)) else {
            return XCTFail("expected unreadable")
        }
        XCTAssertTrue(reason.contains("depth"), reason)
        XCTAssertTrue(reason.contains("packs.0.questions.0"), reason)
    }

    func testAFieldOfTheWrongTypeIsRefused() {
        let data = Fixtures.file(questions: #"{"id": "p-001", "kind": "open", "text": "Why?", "depth": "deep"}"#)
        guard case .unreadable? = libraryError(try QuestionLibrary(data: data)) else {
            return XCTFail("expected unreadable")
        }
    }

    func testAFileOfAnotherVersionIsRefused() {
        for version in [0, 2, -1] {
            XCTAssertEqual(
                libraryError(try QuestionLibrary(data: Fixtures.file(version: version, questions: open))),
                .unsupportedVersion(version)
            )
        }
    }

    // MARK: Packs

    func testAFileWithoutPacksIsRefused() {
        XCTAssertEqual(libraryError(try QuestionLibrary(data: Data(#"{"version": 1, "packs": []}"#.utf8))), .noPacks)
        XCTAssertEqual(libraryError(try QuestionLibrary(packs: [])), .noPacks)
    }

    func testAPackWithoutQuestionsIsRefused() {
        XCTAssertEqual(libraryError(try QuestionLibrary(data: Fixtures.file(questions: ""))), .emptyPack("p"))
    }

    func testAPackWithABlankIDTitleOrBlurbIsRefused() {
        let question = Fixtures.question("p", 1)
        XCTAssertEqual(
            libraryError(try QuestionLibrary(packs: [QuestionPack(id: " ", title: "T", blurb: "B", questions: [question])])),
            .blankPackField(pack: "number 1", field: "id")
        )
        XCTAssertEqual(
            libraryError(try QuestionLibrary(packs: [QuestionPack(id: "p", title: "", blurb: "B", questions: [question])])),
            .blankPackField(pack: "p", field: "title")
        )
        XCTAssertEqual(
            libraryError(try QuestionLibrary(packs: [QuestionPack(id: "p", title: "T", blurb: "\n", questions: [question])])),
            .blankPackField(pack: "p", field: "blurb")
        )
    }

    func testTwoPacksWithOneIDAreRefused() {
        let packs = [Fixtures.pack("a", depths: [1]), QuestionPack(id: "a", title: "T", blurb: "B", questions: [Fixtures.question("b", 1)])]
        XCTAssertEqual(libraryError(try QuestionLibrary(packs: packs)), .duplicatePack("a"))
    }

    // MARK: Questions

    func testAQuestionIDUsedTwiceInOnePackIsRefused() {
        XCTAssertEqual(
            libraryError(try QuestionLibrary(data: Fixtures.file(questions: "\(open), \(open)"))),
            .duplicateQuestion("p-001")
        )
    }

    func testAQuestionIDUsedInTwoPacksIsRefused() {
        let shared = Fixtures.question("a", 1)
        let packs = [
            QuestionPack(id: "a", title: "A", blurb: "B", questions: [shared]),
            QuestionPack(id: "b", title: "B", blurb: "B", questions: [Fixtures.question("b", 1), shared]),
        ]
        XCTAssertEqual(libraryError(try QuestionLibrary(packs: packs)), .duplicateQuestion("a-001"))
    }

    func testAQuestionWithABlankIDIsRefusedByItsPosition() {
        let data = Fixtures.file(questions: #"\#(open), {"id": "", "kind": "open", "text": "Why?", "depth": 1}"#)
        XCTAssertEqual(libraryError(try QuestionLibrary(data: data)), .blankQuestionID(pack: "p", position: 2))
    }

    func testAQuestionOfAnUnknownKindIsRefusedNotCrashedOn() {
        let data = Fixtures.file(questions: #"{"id": "p-001", "kind": "scale", "text": "How much?", "depth": 1}"#)
        XCTAssertEqual(libraryError(try QuestionLibrary(data: data)), .unknownKind(question: "p-001", kind: "scale"))
    }

    func testAQuestionWithBlankTextIsRefused() {
        for text in ["", "   ", "\\n\\t"] {
            let data = Fixtures.file(questions: #"{"id": "p-001", "kind": "open", "text": "\#(text)", "depth": 1}"#)
            XCTAssertEqual(libraryError(try QuestionLibrary(data: data)), .blankText(question: "p-001"))
        }
    }

    func testADepthOutsideOneToThreeIsRefused() {
        for depth in [0, 4, -1, 1_000_000] {
            let data = Fixtures.file(questions: #"{"id": "p-001", "kind": "open", "text": "Why?", "depth": \#(depth)}"#)
            XCTAssertEqual(libraryError(try QuestionLibrary(data: data)), .depthOutOfRange(question: "p-001", depth: depth))
        }
    }

    func testAPickMustHaveExactlyTwoDifferentNonBlankOptions() {
        let wrong = [
            #""options": []"#, #""options": ["Tea"]"#, #""options": ["Tea", "Coffee", "Water"]"#,
            #""options": ["Tea", "Tea"]"#, #""options": ["Tea", " "]"#, #""options": null"#,
            // Three options are not two, also when only two of them differ.
            #""options": ["Tea", "Tea", "Coffee"]"#,
        ]
        for options in wrong {
            let data = Fixtures.file(questions: #"{"id": "p-001", "kind": "pick", "text": "Which?", \#(options), "depth": 1}"#)
            XCTAssertEqual(libraryError(try QuestionLibrary(data: data)), .badOptions(question: "p-001"), options)
        }
        let missing = Fixtures.file(questions: #"{"id": "p-001", "kind": "pick", "text": "Which?", "depth": 1}"#)
        XCTAssertEqual(libraryError(try QuestionLibrary(data: missing)), .badOptions(question: "p-001"))
    }

    func testAnOpenQuestionMustNotHaveOptions() {
        let data = Fixtures.file(questions: #"{"id": "p-001", "kind": "open", "text": "Why?", "options": ["Tea", "Coffee"], "depth": 1}"#)
        XCTAssertEqual(libraryError(try QuestionLibrary(data: data)), .badOptions(question: "p-001"))
    }

    // MARK: Messages

    func testEveryRefusalHasAMessageThatNamesWhatIsWrong() {
        let errors: [(QuestionLibraryError, String)] = [
            (.missingResource("questions.v1.json"), "questions.v1.json"),
            (.unreadable("bad byte"), "bad byte"),
            (.unsupportedVersion(7), "7"),
            (.noPacks, "no packs"),
            (.blankPackField(pack: "p", field: "title"), "title"),
            (.duplicatePack("warmup"), "warmup"),
            (.emptyPack("deep"), "deep"),
            (.blankQuestionID(pack: "play", position: 3), "play"),
            (.duplicateQuestion("deep-015"), "deep-015"),
            (.unknownKind(question: "deep-015", kind: "scale"), "scale"),
            (.blankText(question: "deep-015"), "deep-015"),
            (.depthOutOfRange(question: "deep-015", depth: 9), "9"),
            (.badOptions(question: "deep-015"), "deep-015"),
        ]
        for (error, expected) in errors {
            XCTAssertTrue(error.description.contains(expected), error.description)
            XCTAssertEqual(error.errorDescription, error.description)
        }
    }
}
