import XCTest
import PondCore
import DailyCore

final class DailyThreadTests: XCTestCase {
    private let sunday = day(2026, 12, 20)
    private let me: MemberID = "member-w"
    private let partner: MemberID = "member-e"
    private let noon = Fixture.utc(2026, 12, 20, 20)
    private let keys = (1...9).map { "0000000\($0)-0000-4000-8000-000000000000" }

    private var complete: DailyDay {
        DailyDay(day: sunday, mine: .revealed(Fixture.post()), theirs: .revealed(Fixture.post()))
    }

    private func text(_ key: String, _ author: MemberID, _ text: String, after seconds: TimeInterval, on day: DayStamp? = nil) -> DailyNoteEntry {
        DailyNoteEntry(key: key, author: author, note: DailyNote(day: day ?? sunday, body: .text(text)), at: noon + seconds)
    }

    private func heart(_ key: String, _ author: MemberID, on day: DayStamp? = nil) -> DailyNoteEntry {
        DailyNoteEntry(key: key, author: author, note: DailyNote(day: day ?? sunday, body: .heart), at: noon)
    }

    func testADayWithoutNotesHasAnEmptyThread() {
        let thread = DailyThread(under: complete, from: [])
        XCTAssertEqual(thread.day, sunday)
        XCTAssertEqual(thread.lines, [])
        XCTAssertEqual(thread.hearts, [])
        XCTAssertEqual(thread.heartedBy, [])
    }

    func testNotesComeInTheOrderTheyWereWrittenWhateverOrderTheRecordsArriveIn() {
        let thread = DailyThread(under: complete, from: [
            text(keys[2], me, "third", after: 300),
            text(keys[0], partner, "first", after: 10),
            text(keys[1], me, "second", after: 20),
        ])
        XCTAssertEqual(thread.lines.map(\.text), ["first", "second", "third"])
        XCTAssertEqual(thread.lines.map(\.author), [partner, me, me])
        XCTAssertEqual(thread.lines.first?.key, UUID(uuidString: keys[0]))
    }

    func testNotesWrittenAtTheSameInstantStillHaveOneOrder() {
        let entries = [text(keys[3], me, "b", after: 0), text(keys[1], partner, "a", after: 0), text(keys[2], me, "c", after: 0)]
        let forward = DailyThread(under: complete, from: entries)
        let backward = DailyThread(under: complete, from: entries.reversed())
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.lines.count, 3)
    }

    func testEachPartnersHeartIsCountedOnce() {
        let thread = DailyThread(under: complete, from: [heart(keys[0], me), heart(keys[1], partner), heart(keys[2], me)])
        XCTAssertEqual(thread.heartedBy, [me, partner])
        XCTAssertEqual(thread.hearts.filter { $0.author == me }.count, 2, "both records are listed so both can be deleted")
        XCTAssertEqual(thread.lines, [])
    }

    func testNotesAndHeartsForOtherDaysAreLeftOut() {
        let thread = DailyThread(under: complete, from: [
            text(keys[0], me, "yesterday's", after: 0, on: day(2026, 12, 19)),
            heart(keys[1], partner, on: day(2026, 12, 21)),
            text(keys[2], me, "today's", after: 0),
        ])
        XCTAssertEqual(thread.lines.map(\.text), ["today's"])
        XCTAssertEqual(thread.hearts, [])
    }

    func testADayThatIsNotARevealedPairHasNoThreadWhateverRecordsExist() {
        let entries = [text(keys[0], partner, "peeking?", after: 0), heart(keys[1], partner)]
        let mineOnly = DailyDay(day: sunday, mine: .revealed(Fixture.post()), theirs: .missing)
        let theirsOnly = DailyDay(day: sunday, mine: .missing, theirs: .sealed)
        let nobody = DailyDay(day: sunday, mine: .missing, theirs: .missing)
        // Both posted, and the partner's post has not been revealed on this phone yet.
        let stillSealed = DailyDay(day: sunday, mine: .revealed(Fixture.post()), theirs: .sealed)
        XCTAssertEqual(stillSealed.status, .both)
        for incomplete in [mineOnly, theirsOnly, nobody, stillSealed] {
            let thread = DailyThread(under: incomplete, from: entries)
            XCTAssertEqual(thread.lines, [])
            XCTAssertEqual(thread.hearts, [])
            XCTAssertEqual(thread.day, sunday)
        }
    }

    func testRecordsWhoseKeyIsNotAUUIDAreLeftOut() {
        let thread = DailyThread(under: complete, from: [
            text("2026-12-20", me, "keyed by day", after: 0),
            text("", me, "no key", after: 0),
            text("not-a-uuid", partner, "junk", after: 0),
            text(keys[0] + "x", partner, "almost", after: 0),
            heart("window", partner),
            text(keys[0], me, "fine", after: 0),
        ])
        XCTAssertEqual(thread.lines.map(\.text), ["fine"])
        XCTAssertEqual(thread.hearts, [])
    }

    func testNotesThatFailValidationAreNotShown() {
        var newer = DailyNote(day: sunday, body: .text("from the future"))
        newer.v = 2
        let thread = DailyThread(under: complete, from: [
            text(keys[0], partner, String(repeating: "x", count: 100_000), after: 0),
            text(keys[1], partner, "   ", after: 0),
            text(keys[2], partner, " padded ", after: 0),
            DailyNoteEntry(key: keys[3], author: partner, note: newer, at: noon),
            text(keys[4], partner, "ok", after: 0),
        ])
        XCTAssertEqual(thread.lines.map(\.text), ["ok"])
    }

    func testTwoRecordsUnderOneKeyFromOneMemberCountOnceAndTheLaterOneWins() {
        // The same UUID written in lower and in upper case is one key.
        let lower = "abcdef01-0000-4000-8000-00000000000a"
        let thread = DailyThread(under: complete, from: [
            text(lower, me, "edited", after: 60),
            text(lower.uppercased(), me, "original", after: 0),
        ])
        XCTAssertEqual(thread.lines.map(\.text), ["edited"])
        let hearts = DailyThread(under: complete, from: [heart(lower, me), heart(lower.uppercased(), me)])
        XCTAssertEqual(hearts.hearts.count, 1)
    }

    func testOfTwoRecordsUnderOneKeyWrittenAtTheSameInstantTheFirstGivenCounts() {
        let first = text(keys[0], me, "first given", after: 0)
        let second = text(keys[0], me, "second given", after: 0)
        XCTAssertEqual(DailyThread(under: complete, from: [first, second]).lines.map(\.text), ["first given"])
        XCTAssertEqual(DailyThread(under: complete, from: [second, first]).lines.map(\.text), ["second given"])
    }

    func testTheSameKeyUsedByBothMembersGivesTwoLinesWithDifferentIds() {
        let thread = DailyThread(under: complete, from: [text(keys[0], me, "mine", after: 0), text(keys[0], partner, "theirs", after: 1)])
        XCTAssertEqual(thread.lines.map(\.text), ["mine", "theirs"])
        XCTAssertEqual(Set(thread.lines.map(\.id)).count, 2)
    }

    func testManyNotesAreAllKeptInOrder() {
        let entries = (0..<2000).map { index in
            text(UUID().uuidString, index.isMultiple(of: 2) ? me : partner, "note \(index)", after: TimeInterval(index))
        }
        let thread = DailyThread(under: complete, from: entries.reversed())
        XCTAssertEqual(thread.lines.map(\.text), entries.compactMap { entry in
            if case let .text(text) = entry.note.body { return text }
            return nil
        })
    }
}
