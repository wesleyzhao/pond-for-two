import XCTest
import PondCore
@testable import QuestionsCore

final class QuestionNoteTests: XCTestCase {
    private let day = DayStamp(year: 2026, month: 12, day: 31)

    func testANoteInWordsStoresItsDayAndItsTrimmedText() throws {
        let note = try QuestionNote.text("  I had no idea.\n", on: day).get()
        XCTAssertEqual(note.content, .text("I had no idea."))
        XCTAssertEqual(note.day, day)
        XCTAssertEqual(try stored(note), ["v": 1, "day": "2026-12-31", "text": "I had no idea."])
    }

    func testAHeartStoresItsDayAndWhoseAnswerItIsOn() throws {
        let note = try QuestionNote.heart(onAnswerOf: "m2", on: day).get()
        XCTAssertEqual(note.content, .heart("m2"))
        XCTAssertEqual(try stored(note), ["v": 1, "day": "2026-12-31", "heart": "m2"])
    }

    func testANoteOfOnlySpacesIsEmpty() {
        for text in ["", "  ", "\n\t"] {
            XCTAssertEqual(QuestionNote.text(text, on: day), .failure(.empty))
        }
    }

    func testANoteOfOnlyInvisibleCharactersIsEmpty() {
        for (name, text) in TextTests.invisible {
            XCTAssertEqual(QuestionNote.text(text, on: day), .failure(.empty), name)
        }
        XCTAssertEqual(try QuestionNote.text("❤️", on: day).get().content, .text("❤️"))
    }

    func testANullCharacterInsideANoteIsDropped() throws {
        let note = try QuestionNote.text("\u{0} Me\u{0} too.\u{0} \n", on: day).get()
        XCTAssertEqual(note.content, .text("Me too."))
        try assertStorable(note)
        // 1,000 letters with a null character after each are 1,000 characters.
        let longest = String(repeating: "x\u{0}", count: 1_000)
        XCTAssertEqual(try QuestionNote.text(longest, on: day).get().content, .text(String(repeating: "x", count: 1_000)))
        XCTAssertEqual(refusal(of: longest + "x"), .tooLong(count: 1_001, limit: 1_000))
    }

    func testANoteOfOnlyNullCharactersIsEmpty() {
        for text in ["\u{0}", "\u{0}\u{0}", " \u{0}\n", "\u{FE0F}\u{0}"] {
            XCTAssertEqual(QuestionNote.text(text, on: day), .failure(.empty), text.debugDescription)
        }
    }

    func testAStoredNoteWithANullCharacterIsReadWithoutIt() throws {
        let note: QuestionNote = try decoded(from: #"{"v": 1, "day": "2026-12-31", "text": "a\u0000b"}"#)
        XCTAssertEqual(note.content, .text("ab"))
        try assertStorable(note)
        assertRefused(QuestionNote.self, #"{"v": 1, "day": "2026-12-31", "text": "\u0000"}"#)
    }

    func testANoteWithinTheCharacterLimitThatTheServerWouldRefuseIsTooLarge() {
        // One letter under 40 accents is one character and 81 bytes.
        let character = "a" + String(repeating: "\u{0301}", count: 40)
        XCTAssertEqual(refusal(of: String(repeating: character, count: 1_000)), .tooLarge(bytes: 81_000, limit: 32_000))
        // 395 of them are 31,995 bytes. Five more letters reach the limit, a sixth passes it.
        let nearLimit = String(repeating: character, count: 395)
        XCTAssertNil(refusal(of: nearLimit + "xxxxx"))
        XCTAssertEqual(refusal(of: nearLimit + "xxxxxx"), .tooLarge(bytes: 32_001, limit: 32_000))
    }

    func testAStoredNoteTooLargeToStoreIsRefused() {
        // 200 characters and 32,200 bytes.
        let text = String(repeating: "a" + String(repeating: "\u{0301}", count: 80), count: 200)
        XCTAssertThrowsError(try decoded(QuestionNote.self, from: #"{"v": 1, "day": "2026-12-31", "text": "\#(text)"}"#)) { error in
            XCTAssertTrue(error is DecodingError)
        }
    }

    /// Why `text` is refused as a note, or nil if it is accepted. Keeps a failing test from
    /// printing the whole text.
    private func refusal(of text: String) -> QuestionNoteProblem? {
        if case .failure(let problem) = QuestionNote.text(text, on: day) { return problem }
        return nil
    }

    func testANoteMayHaveOneToOneThousandCharacters() throws {
        XCTAssertEqual(try QuestionNote.text("x", on: day).get().content, .text("x"))
        let longest = String(repeating: "x", count: 1_000)
        XCTAssertEqual(try QuestionNote.text(" " + longest + " ", on: day).get().content, .text(longest))
        XCTAssertEqual(QuestionNote.text(longest + "x", on: day), .failure(.tooLong(count: 1_001, limit: 1_000)))
    }

    func testStoredNotesReadBackEqual() throws {
        for note in [try QuestionNote.text("Same.", on: day).get(), try QuestionNote.heart(onAnswerOf: "m1", on: day).get()] {
            XCTAssertEqual(try JSONDecoder().decode(QuestionNote.self, from: JSONEncoder().encode(note)), note)
        }
    }

    // MARK: What the app hands over

    /// Days no record can name: they do not exist, or their key is not ten characters.
    private let noSuchDays = [
        DayStamp(year: 2027, month: 2, day: 30), DayStamp(year: 2027, month: 2, day: 29), DayStamp(year: 2026, month: 13, day: 1),
        DayStamp(year: 2026, month: 0, day: 10), DayStamp(year: 2026, month: 4, day: 31), DayStamp(year: 2026, month: 1, day: 0),
        DayStamp(year: 0, month: 1, day: 1), DayStamp(year: -2026, month: 1, day: 1), DayStamp(year: 10_000, month: 1, day: 1),
    ]

    func testANoteOnADayThatNoRecordCanNameIsRefused() {
        for missing in noSuchDays {
            XCTAssertEqual(QuestionNote.text("Hi.", on: missing), .failure(.noSuchDay), "\(missing)")
            XCTAssertEqual(QuestionNote.heart(onAnswerOf: "m1", on: missing), .failure(.noSuchDay), "\(missing)")
        }
        // The day is the app's mistake and the text is the member's: the app's is said first.
        XCTAssertEqual(QuestionNote.text("", on: noSuchDays[0]), .failure(.noSuchDay))
        XCTAssertEqual(QuestionNote.heart(onAnswerOf: "", on: noSuchDays[0]), .failure(.noSuchDay))
    }

    func testAHeartOnNobodysAnswerIsRefused() {
        for nobody in ["", " ", "\n", "\u{200B}", "\u{0}"] {
            XCTAssertEqual(QuestionNote.heart(onAnswerOf: MemberID(nobody), on: day), .failure(.noMember), nobody.debugDescription)
        }
    }

    func testEveryNoteThatCanBeMadeReadsBackEqual() throws {
        // What a factory hands out, the decoder must accept: a note that is posted and then
        // cannot be read by either phone is worse than one that is refused.
        let days = noSuchDays + [day, DayStamp(year: 2028, month: 2, day: 29), DayStamp(year: 1, month: 1, day: 1), DayStamp(year: 9_999, month: 12, day: 31)]
        let members: [MemberID] = ["m1", "", " ", "\u{200B}", "6f1c7f0e-8a57-4a0e-9d0b-2f8f6c0b7d11"]
        let texts = ["Hi.", "", " ", "a\u{0}b", "\u{0}", String(repeating: "x", count: 1_000), String(repeating: "x", count: 1_001)]
        var made = 0
        for candidate in days {
            let notes = members.map { QuestionNote.heart(onAnswerOf: $0, on: candidate) } + texts.map { QuestionNote.text($0, on: candidate) }
            for case .success(let note) in notes {
                XCTAssertEqual(try JSONDecoder().decode(QuestionNote.self, from: JSONEncoder().encode(note)), note, "\(note)")
                made += 1
            }
        }
        // 4 days that exist, each with 2 members that are somebody and 3 texts that are a note.
        XCTAssertEqual(made, 20)
    }

    func testAStoredNoteMustBeExactlyOneOfTextAndHeart() {
        assertRefused(QuestionNote.self, #"{"v": 1, "day": "2026-12-31"}"#)
        assertRefused(QuestionNote.self, #"{"v": 1, "day": "2026-12-31", "text": "Hi.", "heart": "m1"}"#)
    }

    func testAStoredNoteIsHeldToTheSameLimits() {
        let tooLong = String(repeating: "x", count: 1_001)
        let refused = [
            #"{"v": 1, "day": "2026-12-31", "text": " "}"#,
            #"{"v": 1, "day": "2026-12-31", "text": "\#(tooLong)"}"#,
            #"{"v": 1, "day": "2026-12-31", "text": "\u200b\u2800\u3164"}"#,
            #"{"v": 1, "day": "2026-12-31", "heart": "\u200d"}"#,
            #"{"v": 1, "day": "2026-12-31", "heart": ""}"#,
            #"{"v": 1, "day": "2026-12-31", "heart": true}"#,
            #"{"v": 1, "day": "2026-02-30", "text": "Hi."}"#,
            #"{"v": 1, "day": "yesterday", "text": "Hi."}"#,
            #"{"v": 1, "day": {"year": 2026, "month": 12, "day": 31}, "text": "Hi."}"#,
            #"{"v": 1, "text": "Hi."}"#,
            #"{"v": 2, "day": "2026-12-31", "text": "Hi."}"#,
            #"{"day": "2026-12-31", "text": "Hi."}"#,
            "[]", "null",
        ]
        for json in refused {
            assertRefused(QuestionNote.self, json)
        }
    }

    func testFieldsALaterBuildAddsAreIgnored() throws {
        let note: QuestionNote = try decoded(from: #"{"v": 1, "day": "2027-01-01", "text": "Hi.", "mood": "warm"}"#)
        XCTAssertEqual(note.day, DayStamp(year: 2027, month: 1, day: 1))
    }
}
