import XCTest
@testable import PondCore

/// What the switcher shows: one tile per mini app that is on, the days line, and the dot on
/// the button that opens it.
@MainActor
final class ShellSwitcherTests: ShellTestCase {
    func testThereIsOneTilePerMiniAppThatIsOnInTheCouplesOrder() async {
        let shell = await readyShell(["one", "two", "three"])
        XCTAssertEqual(shell.tiles.map(\.id), ["one", "two", "three"])
        XCTAssertEqual(shell.tiles.map(\.isCurrent), [true, false, false])

        shell.show("two")
        shell.arrange(order: ["three", "one", "two"], hidden: ["two"])
        XCTAssertEqual(shell.tiles.map(\.id), ["three", "one"])
        XCTAssertEqual(shell.tiles.map(\.isCurrent), [false, true], "the one on screen was turned off, so home is shown")
    }

    func testATileCarriesTheMiniAppsNameGlyphNewsAndBadge() async {
        let shell = await readyShell(["one", "two", "three"])
        registry.made[1].badge = 1
        registry.made[2].badge = 12
        let tiles = shell.tiles
        XCTAssertEqual(tiles.map(\.title), ["Fake", "Fake", "Fake"])
        XCTAssertEqual(tiles.map(\.symbol), ["circle", "circle", "circle"])
        XCTAssertEqual(tiles.map(\.line), [nil, "1 waiting", "12 waiting"])
        XCTAssertEqual(tiles.map(\.badge), [.none, .dot, .count(12)])
    }

    func testOneThingWaitingIsADotAndMoreIsACount() {
        XCTAssertEqual(TileBadge(-3), .none)
        XCTAssertEqual(TileBadge(0), .none)
        XCTAssertEqual(TileBadge(1), .dot)
        XCTAssertEqual(TileBadge(2), .count(2))
    }

    func testTheTileYouCameFromFollowsTheMiniAppOnScreen() async {
        let shell = await readyShell(["one", "two"])
        shell.openSwitcher()
        XCTAssertTrue(shell.isSwitcherShown)
        shell.show("two")
        XCTAssertFalse(shell.isSwitcherShown, "choosing a tile closes the switcher")
        XCTAssertEqual(shell.tiles.map(\.isCurrent), [false, true])
        shell.openSwitcher()
        shell.closeSwitcher()
        XCTAssertFalse(shell.isSwitcherShown)
        XCTAssertEqual(shell.current, "two", "closing goes back to where you were")
    }

    func testTheSwitcherDoesNotOpenWhileNobodyHoldsThePhone() async {
        let shell = shell(["one"])
        shell.openSwitcher()
        XCTAssertFalse(shell.isSwitcherShown)
        XCTAssertEqual(shell.tiles.map(\.id), ["one"])
        XCTAssertEqual(shell.tiles.map(\.isCurrent), [false])
    }

    func testTheButtonWantsAttentionOnlyForWhatWaitsElsewhere() async {
        let shell = await readyShell(["one", "two"])
        XCTAssertFalse(shell.wantsAttention)
        registry.made[0].badge = 4
        XCTAssertFalse(shell.wantsAttention, "what waits in the mini app on screen is that mini app's to show")
        registry.made[1].badge = 1
        XCTAssertTrue(shell.wantsAttention)
        shell.show("two")
        XCTAssertTrue(shell.wantsAttention, "now the first one's four wait elsewhere")
        registry.made[0].badge = 0
        XCTAssertFalse(shell.wantsAttention)
    }

    func testANegativeNumberFromOneMiniAppDoesNotCancelWhatWaitsInAnother() async {
        let shell = await readyShell(["one", "two", "three"])
        registry.made[0].badge = 12
        registry.made[1].badge = 1
        registry.made[2].badge = -4
        XCTAssertEqual(shell.badgeElsewhere, 1, "a number under 1 is nothing, as on the tile")
        XCTAssertTrue(shell.wantsAttention, "the second tile has a dot, so the button has one too")
        XCTAssertEqual(shell.badgeTotal, 13)
    }

    func testAMiniAppTurnedOffWhileAnotherIsInFrontNoLongerKeepsItsScreen() async {
        let shell = await readyShell(["one", "two", "three"])
        shell.show("two")
        shell.show("three")
        XCTAssertEqual(shell.opened, ["one", "two", "three"])

        shell.setMiniApp("two", on: false)
        XCTAssertEqual(shell.opened, ["one", "three"], "its root view goes with it, and with it anything it was running")
        XCTAssertEqual(shell.current, "three")

        shell.setMiniApp("two", on: true)
        XCTAssertEqual(shell.opened, ["one", "three"], "turned on again, it is drawn when it is next shown")
        shell.show("two")
        XCTAssertEqual(shell.opened, ["one", "two", "three"])
    }

    func testABuildTheServerNoLongerTakesAsksForAttention() async {
        let shell = await readyShell(["one"])
        XCTAssertFalse(shell.needsUpdate)
        recordsServer.minBuild = 7
        await shell.records?.sync()
        XCTAssertTrue(shell.needsUpdate)
        XCTAssertTrue(shell.wantsAttention)
    }

    // MARK: Days together

    func testTheDaysLineCountsWholeDaysFromTheAnniversary() async {
        // The test clock stands at 2026-12-19 10:30 UTC.
        backend.space.anniversary = DayStamp(year: 2022, month: 6, day: 14)
        let shell = await readyShell(["one"])
        XCTAssertEqual(shell.daysTogether, 1649)
    }

    func testASpaceWithoutAnAnniversaryHasNoDaysLine() async {
        let shell = await readyShell(["one"])
        XCTAssertNil(shell.daysTogether)
    }

    func testTheDayIsTheOneInTheCouplesHomeTimeZone() async throws {
        backend.space.anniversary = DayStamp(year: 2026, month: 12, day: 18)
        let shell = await readyShell(["one"])
        XCTAssertEqual(shell.daysTogether, 1, "10:30 on the 19th in UTC, the phone's zone here")
        // In Honolulu it is still half past midnight on the 19th; in Kiritimati it is the 20th.
        shell.setHomeTimeZone(try XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati")))
        XCTAssertEqual(shell.daysTogether, 2)
        shell.setHomeTimeZone(try XCTUnwrap(TimeZone(identifier: "Pacific/Pago_Pago")))
        XCTAssertNil(shell.daysTogether, "there it is still the 18th, and no day has passed")
    }

    func testDaysBetweenTwoDaysFollowTheCalendar() {
        let day = DayStamp(year: 2024, month: 2, day: 28)
        XCTAssertEqual(day.days(until: DayStamp(year: 2024, month: 3, day: 1)), 2, "a leap year")
        XCTAssertEqual(DayStamp(year: 2023, month: 2, day: 28).days(until: DayStamp(year: 2023, month: 3, day: 1)), 1)
        XCTAssertEqual(DayStamp(year: 2022, month: 6, day: 14).days(until: DayStamp(year: 2026, month: 12, day: 20)), 1650)
        XCTAssertEqual(DayStamp(year: 2026, month: 12, day: 20).days(until: DayStamp(year: 2026, month: 12, day: 19)), -1)
        XCTAssertEqual(DayStamp(year: 1999, month: 12, day: 31).days(until: DayStamp(year: 2000, month: 1, day: 1)), 1)
        XCTAssertEqual(DayStamp(year: 1900, month: 2, day: 28).days(until: DayStamp(year: 1900, month: 3, day: 1)), 1, "1900 was not a leap year")
    }

    func testAnAnniversaryTodayOrInTheFutureHasNoDaysLine() {
        var space = Couple.space
        space.anniversary = DayStamp(year: 2026, month: 12, day: 19)
        XCTAssertNil(space.daysTogether(on: DayStamp(year: 2026, month: 12, day: 19)))
        XCTAssertNil(space.daysTogether(on: DayStamp(year: 2026, month: 12, day: 1)))
        XCTAssertEqual(space.daysTogether(on: DayStamp(year: 2026, month: 12, day: 20)), 1)
    }

    // MARK: A mini app that is still to come

    func testAMiniAppThatIsStillToComeHasATileAndNothingElse() async {
        if store.load(.session) == nil { try? store.save(Couple.session, to: .session) }
        let before = Set(files())
        let soon = ComingSoon.descriptor(id: "lift", title: "Paddle", symbol: "dumbbell")
        let shell = ShellModel(environment: environment(), apps: [AnyMiniApp(registry.descriptor("one")), AnyMiniApp(soon)])
        await shell.space.start()
        XCTAssertEqual(shell.tiles.map(\.title), ["Fake", "Paddle"])
        XCTAssertEqual(shell.tiles[1], ShellTile(id: "lift", title: "Paddle", symbol: "dumbbell"))
        XCTAssertFalse(shell.wantsAttention)
        XCTAssertEqual(shell.plannedNotifications(), [])

        shell.show("lift")
        XCTAssertEqual(shell.current, "lift")
        let link = DeepLink(app: "lift", path: ["2026-12-19"])
        XCTAssertFalse(shell.open(link), "a link for the real mini app is not understood yet")
        await shell.records?.sync()
        XCTAssertEqual(shell.records?.pendingCount, 0)
        let added = Set(files()).subtracting(before)
        XCTAssertFalse(added.contains { $0.hasPrefix("apps/lift") }, "it keeps no file: \(added.sorted())")
    }

    // MARK: Words

    func testATileIsReadAsOneSentencePerPart() {
        let ripple = ShellTile(id: "daily", title: "Ripple", symbol: "camera.aperture", badge: .dot)
        XCTAssertEqual(ripple.spokenLabel(glance: "Miles posted. Your turn."), "Ripple. Miles posted. Your turn. Needs you.")
        let feed = ShellTile(id: "instaduck", title: "InstaDuck", symbol: "photo", badge: .count(12), isCurrent: true)
        XCTAssertEqual(feed.spokenLabel(glance: "12 new from Miles"), "InstaDuck. 12 new from Miles. 12 new. You were here.")
        let paddle = ShellTile(id: "lift", title: "Paddle", symbol: "dumbbell")
        XCTAssertEqual(paddle.spokenLabel(glance: "Train together", note: "Coming soon"), "Paddle. Train together. Coming soon.")
        XCTAssertEqual(paddle.spokenLabel(glance: " "), "Paddle.")
    }

    func testTheHeaderNamesTheCoupleInTheSpacesOrder() {
        var space = Space(
            id: "s", name: "Our album", handle: "us", bio: "",
            members: [Member(id: "a", name: "Juno", handle: "juno"), Member(id: "b", name: "Miles", handle: "miles")]
        )
        XCTAssertEqual(SwitcherWords.names(of: space), "Juno & Miles")
        XCTAssertEqual(SwitcherWords.names(of: space, spoken: true), "Juno and Miles")
        space.members = []
        XCTAssertEqual(SwitcherWords.names(of: space), "Our album")
    }

    func testTheDaysLineGroupsItsNumberAndKnowsOneDay() {
        let american = Locale(identifier: "en_US")
        XCTAssertEqual(SwitcherWords.daysLine(1650, locale: american), "1,650 days together")
        XCTAssertEqual(SwitcherWords.daysLine(1, locale: american), "1 day together")
        XCTAssertEqual(SwitcherWords.daysLine(412, locale: american), "412 days together")
    }
}
