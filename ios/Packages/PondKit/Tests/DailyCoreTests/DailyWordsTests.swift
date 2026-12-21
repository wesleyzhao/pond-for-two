import Foundation
import XCTest
import PondCore
@testable import DailyCore

/// The words Ripple's screens show, from values written out by hand.
final class DailyWordsTests: XCTestCase {
    private let words = DailyWords(partner: "Miles", zone: Fixture.losAngeles)

    func testSpansClocksAndRuns() {
        XCTAssertEqual(DailyWords.span(.minutes(0)), "under a minute")
        XCTAssertEqual(DailyWords.span(.minutes(24)), "24 min")
        XCTAssertEqual(DailyWords.span(.hours(2)), "2 h")
        XCTAssertEqual(DailyWords.clock(102), "1:42")
        XCTAssertEqual(DailyWords.clock(-5), "0:00")
        XCTAssertEqual(DailyWords.ago(.minutes(0)), "just now")
        XCTAssertEqual(DailyWords.ago(.minutes(23)), "23 min ago")
        XCTAssertNil(DailyWords.run(0))
        XCTAssertEqual(DailyWords.run(1), "1 day in a row")
        XCTAssertEqual(DailyWords.run(12), "12 days in a row")
        XCTAssertEqual(DailyTiming.hidden.text, nil)
        XCTAssertEqual(DailyTiming.notYet.text, "Not yet")
        XCTAssertEqual(DailyWords.timing(of: Fixture.post()), .onTime)
        XCTAssertEqual(DailyWords.timing(of: Fixture.post(lateBy: 2 * 3600 + 60)).text, "2 h late")
    }

    func testCardsAndLinesNameThePartner() {
        XCTAssertEqual(words.waitingCard.title, "You'll get a notification when Miles posts")
        XCTAssertEqual(words.inviteCard.title, "Miles hasn't joined yet")
        XCTAssertEqual(words.lineUnderPair(for: .waiting(mine: Fixture.post()), streak: 3, isToday: true), "Today counts once Miles posts.")
        XCTAssertNil(words.lineUnderPair(for: .waiting(mine: Fixture.post()), streak: 3, isToday: false))
        XCTAssertEqual(words.lineUnderPair(for: .onlyMine(mine: Fixture.post()), streak: 0, isToday: false), "A day counts when you both post.")
        XCTAssertEqual(words.monthLine(DailyMonthID(year: 2026, month: 12)!, together: 17, isCurrent: true), "December so far: 17 days together.")
        XCTAssertEqual(words.monthLine(DailyMonthID(year: 2026, month: 11)!, together: 1, isCurrent: false), "November: 1 day together.")
    }

    func testNoticesForThePartnersPhone() {
        XCTAssertEqual(DailyWords.postNotice(from: "Juno", partnerPosted: false), "Juno posted today's Ripple. Post yours to see it.")
        XCTAssertEqual(DailyWords.postNotice(from: "Juno", partnerPosted: true), "Juno posted today's Ripple. See it now.")
        XCTAssertEqual(DailyWords.noteNotice(from: "Juno", text: "hi"), "Juno: hi")
        let long = DailyWords.noteNotice(from: "Juno", text: String(repeating: "é", count: 400))
        XCTAssertEqual(long.utf16.count, 300)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    func testHalvesNeverShowAPhotoBeforeBothPosted() {
        let schedule = Fixture.schedule()
        let sunday = day(2026, 12, 20)
        let now = schedule.moment(on: sunday).addingTimeInterval(60)
        let mine = Fixture.post()
        let ledger = DailyLedger(mine: [DailyPostEntry(key: Daily.key(for: sunday), post: mine)], theirs: [DailyPostEntry(key: Daily.key(for: sunday), post: nil)])
        let view = DailyBoard.roundView(sunday, at: now, schedule: schedule, ledger: ledger, firstDay: sunday)
        let halves = words.halves(for: view, at: now)
        XCTAssertEqual(halves.mine, .photo(mine))
        if case .photo = halves.theirs { XCTFail("their photo stays hidden until it unlocks") }
    }
}
