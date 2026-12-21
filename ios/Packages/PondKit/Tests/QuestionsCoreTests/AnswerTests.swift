import XCTest
@testable import QuestionsCore

final class AnswerTests: XCTestCase {
    // MARK: Open questions

    func testAnOpenAnswerIsStoredTrimmedWithItsQuestion() throws {
        let answer = try Answer.make(to: Fixtures.openDay, text: "  The soup.\n\nAll of it. \n").get()
        XCTAssertEqual(answer.text, "The soup.\n\nAll of it.")
        XCTAssertEqual(answer.question, "q-001")
        XCTAssertNil(answer.choice)
        XCTAssertEqual(try stored(answer), ["v": 1, "question": "q-001", "text": "The soup.\n\nAll of it."])
    }

    func testAnOpenAnswerOfOnlySpacesAndLineBreaksIsEmpty() {
        for text in ["", " ", "\n\n", " \t\r\n "] {
            XCTAssertEqual(Answer.make(to: Fixtures.openDay, text: text), .failure(.empty))
        }
    }

    func testAnOpenAnswerMayHaveOneToTwoThousandCharacters() throws {
        XCTAssertEqual(try Answer.make(to: Fixtures.openDay, text: "x").get().text, "x")
        let longest = String(repeating: "x", count: 2_000)
        XCTAssertEqual(try Answer.make(to: Fixtures.openDay, text: longest).get().text.count, 2_000)
        XCTAssertEqual(
            Answer.make(to: Fixtures.openDay, text: longest + "x"),
            .failure(.tooLong(count: 2_001, limit: 2_000))
        )
    }

    func testLengthIsCountedAfterTrimmingAndInCharactersAsSeen() throws {
        let padded = "  " + String(repeating: "x", count: 2_000) + "\n\n"
        XCTAssertNotNil(try? Answer.make(to: Fixtures.openDay, text: padded).get())
        // A flag is one character to a person, two code points and eight bytes.
        let flags = String(repeating: "🇯🇵", count: 2_000)
        XCTAssertEqual(try Answer.make(to: Fixtures.openDay, text: flags).get().text.count, 2_000)
        XCTAssertEqual(Answer.make(to: Fixtures.openDay, text: flags + "é"), .failure(.tooLong(count: 2_001, limit: 2_000)))
    }

    func testAnOpenAnswerOfOnlyInvisibleCharactersIsEmpty() {
        for (name, text) in TextTests.invisible {
            XCTAssertEqual(Answer.make(to: Fixtures.openDay, text: text), .failure(.empty), name)
        }
        XCTAssertEqual(Answer.make(to: Fixtures.openDay, text: " \u{200D}\u{FE0F}\n\u{2800}\u{3164} "), .failure(.empty))
    }

    func testInvisibleCharactersNextToVisibleOnesAreKeptAsWritten() throws {
        // A heart with its variation selector, a family joined by zero-width joiners, and a
        // Persian word that needs its zero-width non-joiner.
        for text in ["❤️", "👨‍👩‍👧‍👦", "می\u{200C}خواهم"] {
            XCTAssertEqual(try Answer.make(to: Fixtures.openDay, text: text).get().text, text)
        }
    }

    // MARK: A character the server refuses

    func testANullCharacterInsideAnOpenAnswerIsDropped() throws {
        let answer = try Answer.make(to: Fixtures.openDay, text: "The\u{0} soup\u{0}.\nAll of it.").get()
        XCTAssertEqual(answer.text, "The soup.\nAll of it.")
        try assertStorable(answer)
    }

    func testAnOpenAnswerOfOnlyNullCharactersIsEmpty() {
        for text in ["\u{0}", "\u{0}\u{0}\u{0}", " \u{0} ", "\u{0}\n\u{0}", "\u{200B}\u{0}"] {
            XCTAssertEqual(Answer.make(to: Fixtures.openDay, text: text), .failure(.empty), text.debugDescription)
        }
    }

    func testNullCharactersAreDroppedBeforeAnAnswerIsTrimmedAndCounted() throws {
        // Once the null characters are gone, the spaces next to them are at the edge.
        XCTAssertEqual(try Answer.make(to: Fixtures.openDay, text: "\u{0} hello \u{0}\n\u{0}").get().text, "hello")
        // 2,000 letters with a null character after each: 2,000 characters are stored.
        let longest = String(repeating: "x\u{0}", count: 2_000)
        XCTAssertEqual(try Answer.make(to: Fixtures.openDay, text: longest).get().text, String(repeating: "x", count: 2_000))
        XCTAssertEqual(refusal(of: longest + "x"), .tooLong(count: 2_001, limit: 2_000))
        // The same for bytes: 32,000 of them stay, the 32,000 null characters do not count.
        let largest = "x" + String(repeating: "\u{0301}\u{0}", count: 15_999) + "\u{0}x"
        XCTAssertNil(refusal(of: largest))
        XCTAssertEqual(refusal(of: largest + "x"), .tooLarge(bytes: 32_001, limit: 32_000))
    }

    func testANullCharacterInAPickLineIsDropped() throws {
        let answer = try Answer.make(to: Fixtures.pickDay, text: " Al\u{0}ways.\n\u{0}\nEven at\u{0} night. \u{0}", choice: 0).get()
        XCTAssertEqual(answer.text, "Always. Even at night.")
        try assertStorable(answer)
        let alone = try Answer.make(to: Fixtures.pickDay, text: "\u{0}", choice: 1).get()
        XCTAssertEqual(alone.text, "")
        try assertStorable(alone)
    }

    func testAStoredAnswerWithANullCharacterIsReadWithoutIt() throws {
        let open: Answer = try decoded(from: #"{"v": 1, "question": "q-001", "text": "a\u0000b"}"#)
        XCTAssertEqual(open.text, "ab")
        try assertStorable(open)
        let pick: Answer = try decoded(from: #"{"v": 1, "question": "q-002", "choice": 0, "text": "\u0000a\u0000 b\u0000"}"#)
        XCTAssertEqual(pick.text, "a b")
        try assertStorable(pick)
        let noLine: Answer = try decoded(from: #"{"v": 1, "question": "q-002", "choice": 0, "text": "\u0000"}"#)
        XCTAssertEqual(noLine.text, "")
        assertRefused(Answer.self, #"{"v": 1, "question": "q-001", "text": "\u0000"}"#)
    }

    // MARK: Text too large to store

    /// One character to a person: a letter under `marks` accents. `1 + 2 * marks` bytes.
    private func stacked(_ letter: String = "a", marks: Int) -> String {
        letter + String(repeating: "\u{0301}", count: marks)
    }

    /// Why `text` is refused as an answer, or nil if it is accepted. Keeps a failing test
    /// from printing the whole text.
    private func refusal(of text: String, to question: QuestionOfDay = Fixtures.openDay, choice: Int? = nil) -> AnswerProblem? {
        if case .failure(let problem) = Answer.make(to: question, text: text, choice: choice) { return problem }
        return nil
    }

    func testAnAnswerWithinTheCharacterLimitThatTheServerWouldRefuseIsTooLarge() {
        // 2,000 characters of 121 bytes each: 242,000 bytes, and the server stops at 64 KB.
        let accents = String(repeating: stacked(marks: 60), count: 2_000)
        XCTAssertEqual(accents.count, 2_000)
        XCTAssertEqual(refusal(of: accents), .tooLarge(bytes: 242_000, limit: 32_000))
        // A family emoji is 25 bytes.
        XCTAssertEqual(refusal(of: String(repeating: "👨‍👩‍👧‍👦", count: 2_000)), .tooLarge(bytes: 50_000, limit: 32_000))
        XCTAssertEqual(Questions.textByteLimit, 32_000)
    }

    func testAnAnswerMayTakeExactlyTheByteLimit() {
        let atLimit = "x" + stacked("x", marks: 15_999)
        XCTAssertEqual(atLimit.utf8.count, 32_000)
        XCTAssertNil(refusal(of: atLimit))
        XCTAssertEqual(refusal(of: "x" + atLimit), .tooLarge(bytes: 32_001, limit: 32_000))
    }

    func testAnAnswerThatIsBothTooLongAndTooLargeIsReportedAsTooLong() {
        // The character count is what a person can see and act on.
        let text = String(repeating: stacked(marks: 60), count: 2_001)
        XCTAssertEqual(refusal(of: text), .tooLong(count: 2_001, limit: 2_000))
    }

    func testThePickLineIsHeldToTheSameByteLimit() {
        let line = String(repeating: stacked(marks: 60), count: 280)
        XCTAssertEqual(refusal(of: line, to: Fixtures.pickDay, choice: 0), .tooLarge(bytes: 33_880, limit: 32_000))
        XCTAssertNil(refusal(of: String(repeating: stacked(marks: 50), count: 280), to: Fixtures.pickDay, choice: 0))
    }

    func testAStoredAnswerTooLargeToStoreIsRefused() {
        // 200 characters and 32,200 bytes: within both character limits.
        let text = String(repeating: stacked(marks: 80), count: 200)
        for fields in [#""question": "q-001""#, #""question": "q-002", "choice": 0"#] {
            XCTAssertThrowsError(try decoded(Answer.self, from: #"{"v": 1, \#(fields), "text": "\#(text)"}"#), fields) { error in
                XCTAssertTrue(error is DecodingError, fields)
            }
        }
    }

    func testTheLargestAnswerThatIsAcceptedFitsTheServersValueLimit() throws {
        // The worst text for JSON: 1,999 control characters, which are written as six bytes
        // each, and one letter under enough accents to reach the byte limit. A question id
        // as long as a record key may be (120 characters) is added on top.
        let text = stacked("x", marks: 15_000) + String(repeating: "\u{0001}", count: 1_999)
        XCTAssertEqual(text.count, 2_000)
        XCTAssertEqual(text.utf8.count, Questions.textByteLimit)
        let longID = String(repeating: "q", count: 120)
        let question = QuestionOfDay(
            Question(id: longID, kind: .open, text: "Why?", depth: 1),
            in: QuestionPack(id: "q", title: "Pack q", blurb: "About q.", questions: [])
        )
        let stored = try JSONEncoder().encode(try Answer.make(to: question, text: text).get())
        XCTAssertGreaterThan(stored.count, 41_000, "the control characters were written in their long form")
        XCTAssertLessThan(stored.count, 64_000, "the server accepts a value up to 64 KB")
    }

    func testAnOpenQuestionCannotBeAnsweredWithAChoice() {
        XCTAssertEqual(Answer.make(to: Fixtures.openDay, text: "Tea", choice: 0), .failure(.choiceOnOpenQuestion))
    }

    // MARK: Picks

    func testAPickIsAnsweredWithOneOfItsTwoOptions() throws {
        let answer = try Answer.make(to: Fixtures.pickDay, text: "", choice: 1).get()
        XCTAssertEqual(answer.choice, 1)
        XCTAssertEqual(answer.text, "")
        XCTAssertEqual(answer.chosenOption(in: Fixtures.pickDay), "Coffee")
        XCTAssertEqual(try stored(answer), ["v": 1, "question": "q-002", "choice": 1, "text": ""])
    }

    func testAPickMayCarryOneLineOfTextBroughtOntoOneLine() throws {
        let answer = try Answer.make(to: Fixtures.pickDay, text: "  Always.\n\n  Even at night. \n", choice: 0).get()
        XCTAssertEqual(answer.text, "Always. Even at night.")
        XCTAssertEqual(answer.chosenOption(in: Fixtures.pickDay), "Tea")
    }

    func testAPickLineThatShowsNothingIsNoLine() throws {
        let answer = try Answer.make(to: Fixtures.pickDay, text: "\u{200B}\n \u{2800}\u{FE0F}\n", choice: 0).get()
        XCTAssertEqual(answer.text, "")
        let kept = try Answer.make(to: Fixtures.pickDay, text: "\u{200D}\nYes.\n\u{3164}", choice: 0).get()
        XCTAssertEqual(kept.text, "Yes.")
    }

    func testAPickWithoutAChoiceIsRefusedEvenWithText() {
        XCTAssertEqual(Answer.make(to: Fixtures.pickDay, text: "Tea"), .failure(.choiceMissing))
        XCTAssertEqual(Answer.make(to: Fixtures.pickDay, text: ""), .failure(.choiceMissing))
    }

    func testAChoiceThatIsNotOneOfTheTwoOptionsIsRefused() {
        for choice in [-1, 2, 3, Int.max, Int.min] {
            XCTAssertEqual(Answer.make(to: Fixtures.pickDay, text: "", choice: choice), .failure(.choiceOutOfRange(choice)))
        }
    }

    func testThePickLineMayHaveUpToTwoHundredEightyCharacters() throws {
        let longest = String(repeating: "x", count: 280)
        XCTAssertEqual(try Answer.make(to: Fixtures.pickDay, text: longest, choice: 0).get().text, longest)
        XCTAssertEqual(
            Answer.make(to: Fixtures.pickDay, text: longest + "x", choice: 0),
            .failure(.tooLong(count: 281, limit: 280))
        )
    }

    // MARK: An answer held against a question

    func testAnAnswerFitsTheQuestionItWasGivenTo() throws {
        XCTAssertNil(try Fixtures.answer(to: Fixtures.openDay).problem(asAnswerTo: Fixtures.openDay))
        XCTAssertNil(try Fixtures.answer(to: Fixtures.pickDay).problem(asAnswerTo: Fixtures.pickDay))
    }

    func testAnAnswerToAnotherQuestionIsNoticedAndShowsNoOption() throws {
        // The phone answered what it showed while offline; the day was pinned to something else.
        let answer = try Fixtures.answer(to: Fixtures.pickDay, choice: 1)
        XCTAssertEqual(answer.problem(asAnswerTo: Fixtures.openDay), .differentQuestion(answered: "q-002"))
        XCTAssertNil(answer.chosenOption(in: Fixtures.openDay))
        // Another pick has an option at the same index. Showing it would put words in the
        // member's mouth: they chose "Coffee", not "Mountains".
        XCTAssertEqual(answer.problem(asAnswerTo: Fixtures.otherPickDay), .differentQuestion(answered: "q-002"))
        XCTAssertNil(answer.chosenOption(in: Fixtures.otherPickDay))
        XCTAssertEqual(try Fixtures.answer(to: Fixtures.otherPickDay, choice: 1).chosenOption(in: Fixtures.otherPickDay), "Mountains")
    }

    func testAnAnswerOfTheWrongKindForItsQuestionIsNoticed() throws {
        let asOpen: Answer = try decoded(from: #"{"v": 1, "question": "q-002", "text": "Tea"}"#)
        XCTAssertEqual(asOpen.problem(asAnswerTo: Fixtures.pickDay), .choiceMissing)
        XCTAssertNil(asOpen.chosenOption(in: Fixtures.pickDay))
        let asPick: Answer = try decoded(from: #"{"v": 1, "question": "q-001", "choice": 0, "text": ""}"#)
        XCTAssertEqual(asPick.problem(asAnswerTo: Fixtures.openDay), .choiceOnOpenQuestion)
        XCTAssertNil(asPick.chosenOption(in: Fixtures.openDay))
    }

    func testAnOpenAnswerHasNoChosenOption() throws {
        XCTAssertNil(try Fixtures.answer(to: Fixtures.openDay).chosenOption(in: Fixtures.openDay))
    }

    // MARK: Answers from the server

    func testAStoredAnswerReadsBackEqual() throws {
        for answer in [try Fixtures.answer(to: Fixtures.openDay), try Fixtures.answer(to: Fixtures.pickDay, "Sure.", choice: 1)] {
            XCTAssertEqual(try JSONDecoder().decode(Answer.self, from: JSONEncoder().encode(answer)), answer)
        }
    }

    func testAStoredAnswerIsHeldToTheSameLimits() {
        let tooLong = String(repeating: "x", count: 2_001)
        let lineTooLong = String(repeating: "x", count: 281)
        let refused = [
            #"{"v": 1, "question": "q-001", "text": ""}"#,
            #"{"v": 1, "question": "q-001", "text": "   "}"#,
            #"{"v": 1, "question": "q-001", "text": "\#(tooLong)"}"#,
            #"{"v": 1, "question": "q-001", "text": "\u200d\ufe0f\u0000"}"#,
            #"{"v": 1, "question": "\u200b", "text": "Yes."}"#,
            #"{"v": 1, "question": "q-002", "choice": 2, "text": ""}"#,
            #"{"v": 1, "question": "q-002", "choice": -1, "text": ""}"#,
            #"{"v": 1, "question": "q-002", "choice": 0, "text": "\#(lineTooLong)"}"#,
            #"{"v": 1, "question": "q-002", "choice": 0.5, "text": ""}"#,
            #"{"v": 1, "question": "q-002", "choice": "Tea", "text": ""}"#,
            #"{"v": 1, "question": "", "text": "Yes."}"#,
            #"{"v": 1, "text": "Yes."}"#,
            #"{"v": 1, "question": "q-001"}"#,
            #"{"v": 2, "question": "q-001", "text": "Yes."}"#,
            #"{"question": "q-001", "text": "Yes."}"#,
            "[]", "null", "\"Yes.\"",
        ]
        for json in refused {
            assertRefused(Answer.self, json)
        }
    }

    func testAStoredAnswerIsTidiedTheWayANewOneIs() throws {
        let answer: Answer = try decoded(from: #"{"v": 1, "question": "q-002", "choice": 1, "text": " a\nb ", "later": 1}"#)
        XCTAssertEqual(answer.text, "a b")
        let open: Answer = try decoded(from: #"{"v": 1, "question": "q-001", "choice": null, "text": " yes "}"#)
        XCTAssertEqual(open.text, "yes")
    }
}
