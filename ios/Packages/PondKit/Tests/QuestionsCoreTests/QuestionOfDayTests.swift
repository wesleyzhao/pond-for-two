import XCTest
@testable import QuestionsCore

final class QuestionOfDayTests: XCTestCase {
    private let pack = QuestionPack(id: "warmup", title: "Warm-ups", blurb: "Quick ones.", questions: [])

    func testAPinnedOpenQuestionStoresItsIDTextKindAndPackWithoutOptions() throws {
        let pinned = QuestionOfDay(Question(id: "warmup-001", kind: .open, text: "Best bite this week?", depth: 1), in: pack)
        XCTAssertEqual(try stored(pinned), [
            "v": 1, "question": "warmup-001", "pack": "warmup", "packTitle": "Warm-ups", "kind": "open",
            "text": "Best bite this week?",
        ])
    }

    func testAPinnedPickAlsoStoresItsTwoOptionsInOrder() throws {
        let question = Question(id: "warmup-004", kind: .pick, text: "Which one?", options: ["A long nap", "A great snack"], depth: 1)
        XCTAssertEqual(try stored(QuestionOfDay(question, in: pack)), [
            "v": 1, "question": "warmup-004", "pack": "warmup", "packTitle": "Warm-ups", "kind": "pick",
            "text": "Which one?", "options": ["A long nap", "A great snack"],
        ])
    }

    func testAPinnedQuestionReadsBackEqual() throws {
        for pinned in [Fixtures.openDay, Fixtures.pickDay] {
            let data = try JSONEncoder().encode(pinned)
            XCTAssertEqual(try JSONDecoder().decode(QuestionOfDay.self, from: data), pinned)
        }
    }

    func testAQuestionThisBuildDoesNotHaveCanStillBeShown() throws {
        // Pinned by a newer build from a pack this build has never seen.
        let pinned: QuestionOfDay = try decoded(from: """
        {"v": 1, "question": "travel-007", "pack": "travel", "packTitle": "Far away", "kind": "pick",
         "text": "Window or aisle?", "options": ["Window", "Aisle"], "addedLater": true}
        """)
        XCTAssertEqual(pinned.question, "travel-007")
        XCTAssertEqual(pinned.packTitle, "Far away")
        XCTAssertEqual(pinned.text, "Window or aisle?")
        XCTAssertEqual(pinned.options, ["Window", "Aisle"])
    }

    func testAValueOfAnotherVersionIsRefused() {
        assertRefused(QuestionOfDay.self, #"{"v": 2, "question": "a-001", "pack": "a", "packTitle": "A", "kind": "open", "text": "Why?"}"#)
        assertRefused(QuestionOfDay.self, #"{"v": 0, "question": "a-001", "pack": "a", "packTitle": "A", "kind": "open", "text": "Why?"}"#)
        assertRefused(QuestionOfDay.self, #"{"question": "a-001", "pack": "a", "packTitle": "A", "kind": "open", "text": "Why?"}"#)
    }

    func testAKindThisBuildDoesNotKnowIsRefused() {
        assertRefused(QuestionOfDay.self, #"{"v": 1, "question": "a-001", "pack": "a", "packTitle": "A", "kind": "scale", "text": "How much?"}"#)
    }

    func testABlankOrMissingIDPackOrTextIsRefused() {
        let fields = ["question": "a-001", "pack": "a", "packTitle": "A", "text": "Why?"]
        for field in ["question", "pack", "text"] {
            var blank = fields
            blank[field] = "  "
            var invisible = fields
            invisible[field] = "\\u200b"
            var missing = fields
            missing[field] = nil
            for variant in [blank, invisible, missing] {
                let body = variant.keys.sorted().map { "\"\($0)\": \"\(variant[$0] ?? "")\"" }.joined(separator: ", ")
                assertRefused(QuestionOfDay.self, #"{"v": 1, "kind": "open", \#(body)}"#)
            }
        }
    }

    func testAPinnedQuestionWithoutAPackTitleIsShownUnderItsPackID() throws {
        // PLAN D5 asks for the id and the text. A build that writes no title, or a blank one,
        // must not make the day unreadable here.
        for title in ["", #""packTitle": null, "#, #""packTitle": "", "#, #""packTitle": " \u200b", "#] {
            let pinned: QuestionOfDay = try decoded(from: #"{"v": 1, \#(title)"question": "deep-015", "pack": "deep", "kind": "open", "text": "Why?"}"#)
            XCTAssertEqual(pinned.packTitle, "deep", title)
            XCTAssertEqual(pinned.question, "deep-015", title)
            XCTAssertEqual(pinned.text, "Why?", title)
        }
    }

    func testOptionsThatDoNotFitTheKindAreRefused() {
        let pick = #""v": 1, "question": "a-001", "pack": "a", "packTitle": "A", "kind": "pick", "text": "Which?""#
        let wrong = [
            "", #", "options": []"#, #", "options": ["One"]"#, #", "options": ["One", "One"]"#,
            #", "options": ["One", "Two", "Three"]"#, #", "options": ["One", ""]"#, #", "options": ["One", "One", "Two"]"#,
        ]
        for options in wrong {
            assertRefused(QuestionOfDay.self, "{\(pick)\(options)}")
        }
        let open = #""v": 1, "question": "a-001", "pack": "a", "packTitle": "A", "kind": "open", "text": "Why?""#
        assertRefused(QuestionOfDay.self, #"{\#(open), "options": ["One", "Two"]}"#)
    }

    func testValuesOfTheWrongShapeAreRefused() {
        let numberAsID = #"{"v": 1, "question": 7, "pack": "a", "packTitle": "A", "kind": "open", "text": "Why?"}"#
        let numberAsTitle = #"{"v": 1, "question": "a-001", "pack": "a", "packTitle": 7, "kind": "open", "text": "Why?"}"#
        for json in ["[]", "null", "\"warmup-001\"", "{}", #"{"v": "1"}"#, numberAsID, numberAsTitle] {
            assertRefused(QuestionOfDay.self, json)
        }
    }
}
