import XCTest
import DailyCore

final class DailyPostTests: XCTestCase {
    private let wire = """
        {"back":"11111111-1111-4111-8111-111111111111","caption":"Sunday market","front":"22222222-2222-4222-8222-222222222222",\
        "lateBy":7200,"takenAt":1797700000123,"v":1}
        """

    private var stored: DailyPost {
        DailyPost(
            back: Fixture.backID, front: Fixture.frontID, takenAt: Date(timeIntervalSince1970: 1_797_700_000.123),
            lateBy: 7200, caption: "Sunday market"
        )
    }

    func testTheStoredShapeIsPinnedWithTheTimeInMillisecondsSince1970() throws {
        XCTAssertEqual(try Fixture.json(stored), wire)
        XCTAssertEqual(try Fixture.decode(DailyPost.self, wire), stored)
    }

    func testTheStoredShapeDoesNotDependOnTheEncodersDateSetting() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .iso8601
        XCTAssertEqual(String(decoding: try encoder.encode(stored), as: UTF8.self), wire)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(DailyPost.self, from: Data(wire.utf8)), stored)
    }

    func testAPostWithoutACaptionStoresNoCaptionField() throws {
        let post = Fixture.post(back: Fixture.backID, front: Fixture.frontID, takenAt: Date(timeIntervalSince1970: 1_797_700_000))
        let json = try Fixture.json(post)
        XCTAssertFalse(json.contains("caption"))
        XCTAssertEqual(try Fixture.decode(DailyPost.self, json), post)
    }

    func testAFieldAddedByANewerBuildIsIgnored() throws {
        let newer = wire.replacingOccurrences(of: #""v":1"#, with: #""v":1,"retakes":2,"place":{"lat":1}"#)
        XCTAssertEqual(try Fixture.decode(DailyPost.self, newer), stored)
    }

    func testANewerVersionDecodesAndIsThenRefusedByValidation() throws {
        let newer = try Fixture.decode(DailyPost.self, wire.replacingOccurrences(of: #""v":1"#, with: #""v":2"#))
        XCTAssertEqual(newer.v, 2)
        assertInvalid(newer, .unsupportedVersion(2))
    }

    func testAStoredValueThatIsNotAPostFailsToDecode() {
        let broken = [
            "{}", "[]", "null", #""post""#,
            wire.replacingOccurrences(of: #","v":1"#, with: ""),
            wire.replacingOccurrences(of: #""lateBy":7200,"#, with: ""),
            wire.replacingOccurrences(of: "7200", with: "7200.5"),
            wire.replacingOccurrences(of: "7200", with: #""7200""#),
            wire.replacingOccurrences(of: "1797700000123", with: #""2026-12-20T22:36:00Z""#),
            wire.replacingOccurrences(of: "1797700000123", with: "null"),
            wire.replacingOccurrences(of: "11111111-1111-4111-8111-111111111111", with: "not-a-uuid"),
            wire.replacingOccurrences(of: "11111111-1111-4111-8111-111111111111", with: "../../media/1"),
            wire.replacingOccurrences(of: #""Sunday market""#, with: "12"),
            wire.replacingOccurrences(of: "7200", with: "99999999999999999999999999"),
        ]
        for json in broken {
            XCTAssertThrowsError(try Fixture.decode(DailyPost.self, json), json)
        }
    }

    func testAnAbsurdTimeDecodesWithoutATrapAndEncodesAgain() throws {
        let far = try Fixture.decode(DailyPost.self, wire.replacingOccurrences(of: "1797700000123", with: "1e300"))
        XCTAssertNoThrow(try Fixture.json(far))
        let negative = try Fixture.decode(DailyPost.self, wire.replacingOccurrences(of: "1797700000123", with: "-1e300"))
        XCTAssertNoThrow(try Fixture.json(negative))
    }

    func testAnOnTimePostAndALatePostAreValid() {
        XCTAssertNoThrow(try Fixture.post(lateBy: 0).validate())
        XCTAssertNoThrow(try Fixture.post(lateBy: 301).validate())
        XCTAssertNoThrow(try Fixture.post(lateBy: DailyRound.longestDuration, caption: "late").validate())
    }

    func testLateByMustBeZeroOrLaterThanTheGraceAndNoLongerThanARound() {
        assertInvalid(Fixture.post(lateBy: -1), .lateByOutOfRange)
        assertInvalid(Fixture.post(lateBy: 1), .lateByOutOfRange)
        assertInvalid(Fixture.post(lateBy: 300), .lateByOutOfRange)
        assertInvalid(Fixture.post(lateBy: DailyRound.longestDuration + 1), .lateByOutOfRange)
        assertInvalid(Fixture.post(lateBy: .max), .lateByOutOfRange)
        assertInvalid(Fixture.post(lateBy: .min), .lateByOutOfRange)
    }

    func testBothPhotosMustBeDifferentMedia() {
        let id = UUID()
        assertInvalid(Fixture.post(back: id, front: id), .samePhotoTwice)
    }

    func testACaptionMustBeTrimmedNotBlankAndWithinTheLimit() {
        XCTAssertEqual(DailyPost.captionLimit, 140)
        XCTAssertNoThrow(try Fixture.post(caption: String(repeating: "a", count: 140)).validate())
        XCTAssertNoThrow(try Fixture.post(caption: String(repeating: "🦆", count: 140)).validate())
        XCTAssertNoThrow(try Fixture.post(caption: "two\nlines").validate())
        assertInvalid(Fixture.post(caption: String(repeating: "a", count: 141)), .captionTooLong)
        assertInvalid(Fixture.post(caption: ""), .captionBlank)
        assertInvalid(Fixture.post(caption: " \n\t "), .captionBlank)
        assertInvalid(Fixture.post(caption: "\u{FEFF}"), .captionBlank)
        assertInvalid(Fixture.post(caption: "\u{200B}\u{2060} \u{0}"), .captionBlank)
        XCTAssertNoThrow(try Fixture.post(caption: "👨‍👩‍👧‍👦").validate(), "a joiner inside an emoji is not a blank caption")
        assertInvalid(Fixture.post(caption: " hello"), .captionNotTrimmed)
        assertInvalid(Fixture.post(caption: "hello\n"), .captionNotTrimmed)
    }

    func testACaptionOfFewCharactersButManyBytesIsTooLong() {
        let stacked = "a" + String(repeating: "\u{0301}", count: 5000)
        XCTAssertEqual(stacked.count, 1, "one character as a person sees it")
        assertInvalid(Fixture.post(caption: stacked), .captionTooLong)
        assertInvalid(Fixture.post(caption: String(repeating: "x", count: 2_000_000)), .captionTooLong)
    }

    func testWhatAMemberTypedBecomesAStorableCaption() {
        XCTAssertNil(DailyPost.caption(from: nil))
        XCTAssertNil(DailyPost.caption(from: ""))
        XCTAssertNil(DailyPost.caption(from: "  \n "))
        XCTAssertNil(DailyPost.caption(from: "\u{FEFF}\u{2060}\u{200B}"), "characters that show nothing")
        XCTAssertNil(DailyPost.caption(from: " \u{0}\u{1} "))
        XCTAssertEqual(DailyPost.caption(from: "  Sunday market \n"), "Sunday market")
        XCTAssertEqual(DailyPost.caption(from: String(repeating: "a", count: 500)), String(repeating: "a", count: 140))
        XCTAssertEqual(DailyPost.caption(from: String(repeating: "👨‍👩‍👧‍👦", count: 141))?.count, 56, "cut again to fit the byte limit")
        XCTAssertEqual(
            DailyPost.caption(from: String(repeating: "a", count: 139) + " b"), String(repeating: "a", count: 139),
            "a cut that ends on a space is trimmed again"
        )
        XCTAssertNil(DailyPost.caption(from: "a" + String(repeating: "\u{0301}", count: 5000)))
    }

    func testEveryCleanedCaptionPassesValidation() {
        let typed = [
            "hi", "  padded  ", String(repeating: "é", count: 300), String(repeating: "👨‍👩‍👧‍👦", count: 200),
            String(repeating: "a ", count: 400), "a" + String(repeating: "\u{0301}", count: 2000) + "b", "\u{0}\u{1}", "\u{202E}abc",
        ]
        for text in typed {
            XCTAssertNoThrow(try Fixture.post(caption: DailyPost.caption(from: text)).validate(), text.prefix(20).debugDescription)
        }
    }

    func testAPostMadeFromACaptureIsValidAndEqualsItsStoredForm() throws {
        let round = Fixture.schedule().round(on: day(2026, 12, 20))
        let onTime = DailyPost(
            back: Fixture.backID, front: Fixture.frontID, takenAt: round.opensAt + 61.23456789, in: round,
            typedCaption: "  market day \n"
        )
        XCTAssertEqual(onTime.lateBy, 0)
        XCTAssertEqual(onTime.caption, "market day")
        XCTAssertNoThrow(try onTime.validate())
        XCTAssertEqual(try Fixture.decode(DailyPost.self, try Fixture.json(onTime)), onTime)

        let late = DailyPost(
            back: Fixture.backID, front: Fixture.frontID, takenAt: round.opensAt + 3 * 3600 + 0.4, in: round, typedCaption: "  "
        )
        XCTAssertEqual(late.lateBy, 3 * 3600)
        XCTAssertNil(late.caption)
        XCTAssertEqual(late.lateness, .late(.hours(3)))
        XCTAssertNoThrow(try late.validate())
        XCTAssertEqual(try Fixture.decode(DailyPost.self, try Fixture.json(late)), late)
    }

    func testAStoredLatenessOfExactlyTheGraceIsShownAsOnTime() {
        let atTheGrace = Fixture.post(lateBy: DailyRound.onTimeGrace)
        XCTAssertThrowsError(try atTheGrace.validate(), "five minutes exactly is on time and stores 0")
        XCTAssertEqual(atTheGrace.normalized.lateBy, 0)
        XCTAssertNoThrow(try atTheGrace.normalized.validate())
        XCTAssertEqual(Fixture.post(lateBy: DailyRound.onTimeGrace + 1).normalized.lateBy, 301)
    }

    func testAValidPostIsItsOwnNormalizedForm() {
        for post in [Fixture.post(), Fixture.post(lateBy: 301, caption: "late again"), Fixture.post(lateBy: 100_000)] {
            XCTAssertEqual(post.normalized, post)
        }
    }

    func testAHostilePostIsBroughtInsideTheRulesForShowing() throws {
        var hostile = Fixture.post(lateBy: .max, caption: "  " + String(repeating: "z", count: 10_000))
        XCTAssertEqual(hostile.normalized.lateBy, DailyRound.longestDuration)
        XCTAssertEqual(hostile.normalized.caption, String(repeating: "z", count: 140))
        XCTAssertNoThrow(try hostile.normalized.validate())
        hostile.lateBy = .min
        hostile.caption = " \n"
        XCTAssertEqual(hostile.normalized.lateBy, 0)
        XCTAssertNil(hostile.normalized.caption)
        hostile.lateBy = 200
        XCTAssertEqual(hostile.normalized.lateBy, 0, "a late value inside the grace is on time")
        XCTAssertEqual(hostile.normalized.back, hostile.back)
        XCTAssertEqual(hostile.normalized.takenAt, hostile.takenAt)
    }

    private func assertInvalid(
        _ post: DailyPost, _ expected: DailyPost.Invalid, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try post.validate(), file: file, line: line) { error in
            XCTAssertEqual(error as? DailyPost.Invalid, expected, file: file, line: line)
        }
    }
}
