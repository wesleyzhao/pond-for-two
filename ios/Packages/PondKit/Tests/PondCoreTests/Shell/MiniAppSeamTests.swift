import XCTest
@testable import PondCore

/// The seam between the shell and a mini app, tried with a small fake mini app registered in a
/// registry made for the test: what it is handed, what it is asked and in which order, and
/// what it is told when the person changes and when the space is left.
@MainActor
final class MiniAppSeamTests: ShellTestCase {
    // MARK: Registering and the context

    func testARegisteredMiniAppIsMadeForTheSessionAndHandedItsContext() async throws {
        let shell = shell(["fake"])
        XCTAssertTrue(registry.made.isEmpty, "nothing is made before someone holds the phone")
        XCTAssertNil(shell.current)
        XCTAssertNil(shell.model(for: "fake"))
        XCTAssertEqual(shell.arrangement.map(\.id), ["fake"])

        await shell.space.start()
        await shell.space.choose(Couple.juno)
        XCTAssertEqual(registry.made.count, 1)
        let model = try XCTUnwrap(registry.made.first)
        XCTAssertTrue(shell.model(for: "fake") === model)
        XCTAssertTrue(shell.model(for: registry.descriptor("fake")) === model)
        XCTAssertEqual(shell.current, "fake")
        XCTAssertEqual(shell.opened, ["fake"])

        let context = model.context
        XCTAssertEqual(context.session, Couple.session)
        XCTAssertEqual(context.me, Couple.space.members[0])
        XCTAssertEqual(context.partner, Couple.space.members[1])
        XCTAssertEqual(context.member(Couple.miles)?.name, "Miles")
        XCTAssertEqual(context.space, Couple.space)
        XCTAssertEqual(context.records.me, Couple.juno)
        XCTAssertEqual(context.store.directory.path, directory.appendingPathComponent("apps/fake").path, "a folder of its own")
        XCTAssertEqual(context.now(), clock.now)
        XCTAssertEqual(context.timeZone(), Couple.utc)
        XCTAssertEqual(context.spaceTimeZone, Couple.utc, "the phone's zone until the couple set one")
        XCTAssertEqual(context.today, DayStamp(year: 2026, month: 12, day: 19))
    }

    func testAMiniAppIsStartedToldWhetherTheAppIsInFrontAndThenLoaded() async throws {
        let shell = shell(["fake"])
        shell.setActive(true)
        try store.save(Couple.session, to: .session)
        await shell.space.start()
        let model = try XCTUnwrap(registry.made.first)
        XCTAssertEqual(model.events, ["start", "active", "load"])

        shell.setActive(false)
        shell.setActive(false)
        shell.setActive(true)
        XCTAssertEqual(model.events, ["start", "active", "load", "inactive", "active"])
        shell.setActive(false)
    }

    func testWhatAMiniAppWritesToItsRecordsReachesTheOtherMember() async throws {
        let shell = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        model.context.records.put(FakeModel.Note(text: "from juno"), in: FakeModel.notes, key: "k")
        await shell.records?.sync()
        let held = try recordsServer.everything(for: Couple.miles)
        // Beside it, the shell's own record: the time zone the first phone gave the space.
        XCTAssertEqual(held.values.map(\.id.collection).sorted(), ["fake.notes", "pond.settings"])
    }

    func testTheContextNamesMembersFromTheNewestSpace() async throws {
        let shell = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        var renamed = backend.space
        renamed.members[1].name = "Milo"
        backend.space = renamed
        await model.context.refreshSpace()
        XCTAssertEqual(model.context.partner?.name, "Milo")
        XCTAssertEqual(shell.space.partner?.name, "Milo")
    }

    func testTheCouplesHomeTimeZoneDecidesWhichDayItIsOnBothPhones() async throws {
        let shell = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        XCTAssertEqual(shell.homeTimeZone, Couple.utc, "the first phone gave the space its own zone")
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        shell.setHomeTimeZone(tokyo)
        XCTAssertEqual(shell.homeTimeZone, tokyo)
        XCTAssertEqual(model.context.spaceTimeZone, tokyo)
        // 16:00 UTC on the 19th is already the 20th in Tokyo.
        clock.now = Couple.start.addingTimeInterval(5.5 * 3600)
        XCTAssertEqual(model.context.today, DayStamp(year: 2026, month: 12, day: 20))
        XCTAssertEqual(DayStamp(clock.now, in: model.context.timeZone()), DayStamp(year: 2026, month: 12, day: 19))

        // The other phone reads the same zone from the shared record.
        await shell.records?.sync()
        try Store(directory: directory.deletingLastPathComponent().appendingPathComponent("phone-b"))
            .save(Session(baseURL: Couple.baseURL, invite: Couple.invite, me: Couple.miles), to: .session)
        let other = self.shell(["fake"], environment(phone: "b"))
        await other.space.start()
        XCTAssertEqual(other.homeTimeZone, tokyo)
        XCTAssertEqual(registry.made.last?.context.today, DayStamp(year: 2026, month: 12, day: 20))
    }

    // MARK: Who holds the phone

    func testEveryoneWhoHoldsThePhoneHasAModelOfTheirOwnAndFindsItAgain() async throws {
        let shell = await readyShell()
        let juno = try XCTUnwrap(registry.made.first)
        XCTAssertEqual(juno.events, ["start", "inactive", "load"])

        shell.space.switchMember()
        XCTAssertNil(shell.current)
        XCTAssertNil(shell.model(for: "fake"), "nobody holds the phone")
        XCTAssertNil(shell.records)
        XCTAssertTrue(shell.recentModel(for: registry.descriptor("fake")) === juno, "the question who holds it can still show their photo")
        XCTAssertEqual(juno.events.last, "inactive")
        XCTAssertFalse(juno.events.contains("stop"), "a change of person stops nothing")

        await shell.space.choose(Couple.miles)
        XCTAssertEqual(registry.made.count, 2)
        let miles = try XCTUnwrap(registry.made.last)
        XCTAssertEqual(miles.context.session.me, Couple.miles)
        XCTAssertEqual(miles.context.me.name, "Miles")
        XCTAssertEqual(miles.context.partner?.name, "Juno")
        XCTAssertEqual(miles.context.records.me, Couple.miles)
        XCTAssertTrue(shell.model(for: "fake") === miles)

        shell.space.switchMember()
        await shell.space.choose(Couple.juno)
        XCTAssertEqual(registry.made.count, 2, "the same person gets the model they had")
        XCTAssertTrue(shell.model(for: "fake") === juno)
        XCTAssertEqual(juno.events, ["start", "inactive", "load", "inactive", "start", "inactive", "load"])
        XCTAssertFalse(miles.events.contains("stop"))
    }

    // MARK: Leaving the space

    func testLeavingTheSpaceTellsTheMiniAppWaitsForItAndOnlyThenRemovesItsFilesAndTheRecords() async throws {
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        let model = try XCTUnwrap(registry.made.first)
        model.context.records.put(FakeModel.Note(text: "synced"), in: FakeModel.notes, key: "k")
        XCTAssertTrue(files().contains("apps/fake/note.json"))
        XCTAssertTrue(files().contains { $0.hasPrefix("records/juno/") })

        let gate = Gate()
        model.stopGate = gate
        let leaving = Task { await shell.space.leaveSpace() }
        await eventually("the mini app to be told") { model.events.contains("stop") }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(shell.space.phase, .launching)
        XCTAssertNil(shell.model(for: "fake"), "nothing of the space is on screen meanwhile")
        XCTAssertTrue(files().contains("apps/fake/note.json"), "nothing is removed while the mini app is still stopping")
        XCTAssertTrue(files().contains { $0.hasPrefix("records/juno/") })

        await gate.open()
        await leaving.value
        XCTAssertEqual(model.events.suffix(2), ["stop", "stopped"])
        XCTAssertEqual(model.filesWereThereAtStop, true, "its files were still there when it was told")
        XCTAssertEqual(shell.space.phase, .welcome)
        XCTAssertNil(shell.space.space)
        XCTAssertEqual(files(), [], "nothing of the space is left on the phone")

        // A model that goes on after being told cannot bring the records back.
        let sent = recordsServer.syncCalls.count
        model.context.records.put(FakeModel.Note(text: "too late"), in: FakeModel.notes, key: "late")
        await model.context.records.sync()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(files(), [])
        XCTAssertEqual(recordsServer.syncCalls.count, sent, "and nothing was sent after leaving")
        XCTAssertEqual(try recordsServer.everything(for: Couple.miles).keys.filter { $0.collection == "fake.notes" }.map(\.key), ["k"])
    }

    func testLeavingWaitsForARecordSyncThatIsStillOut() async throws {
        let api = HeldRecords()
        let clock = clock!
        let backend = backend!
        let environment = PondEnvironment(
            store: store, baseURL: Couple.baseURL,
            space: { backend.client($0, $1) }, records: { _ in api },
            now: { clock.now }, timeZone: { Couple.utc }, pollInterval: 3600
        )
        try store.save(Couple.session, to: .session)
        let shell = shell(["fake"], environment)
        let launch = Task { await shell.space.start() }
        await eventually("the first sync to be out") { api.waiting == 1 }
        let model = try XCTUnwrap(registry.made.first)
        model.context.records.put(FakeModel.Note(text: "unsent"), in: FakeModel.notes, key: "k")

        let leaving = Task { await shell.space.leaveSpace() }
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(shell.space.phase, .launching, "leaving has not finished: a request is still out")
        XCTAssertTrue(files().contains { $0.hasPrefix("records/juno/") })

        api.release()
        await leaving.value
        await launch.value
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(shell.space.phase, .welcome)
        XCTAssertEqual(files(), [], "the sync that returned afterwards wrote nothing back")
        XCTAssertEqual(api.calls, 1, "and no request followed the one that was out")
    }

    func testEveryoneWhoHeldThePhoneIsToldWhenTheSpaceIsLeft() async throws {
        let shell = await readyShell(["one", "two"], environment(builtIn: nil))
        shell.space.switchMember()
        await shell.space.choose(Couple.miles)
        XCTAssertEqual(registry.made.count, 4)

        await shell.space.leaveSpace()
        for model in registry.made {
            XCTAssertEqual(model.events.suffix(2), ["stop", "stopped"], "\(model.context.session.me)")
        }
        XCTAssertEqual(files(), [])

        // A space joined afterwards starts with new models and empty folders.
        try await shell.space.join(inviteText: Couple.invite.description)
        await shell.space.choose(Couple.juno)
        XCTAssertEqual(registry.made.count, 6)
        XCTAssertFalse(registry.made[4].events.contains("stop"))
    }

    func testLeavingFromTheQuestionWhoHoldsThePhoneRemovesWhatEarlierSessionsLeft() async throws {
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        // The first launch sends what it still has to (the zone it gave the space) before the
        // app is closed: its shell stays alive in this test, which a closed app's does not,
        // and would write its records again after the second launch has left.
        let records = try XCTUnwrap(shell.records)
        await eventually("the first launch to have sent everything") { records.pendingCount == 0 && records.status == .idle }
        shell.space.switchMember()
        XCTAssertTrue(files().contains("apps/fake/note.json"))

        // The app is closed and opened again: no model exists for the files on disk.
        let relaunched = self.shell(["fake"], environment(builtIn: nil))
        await relaunched.space.start()
        guard case .choosingMember = relaunched.space.phase else { return XCTFail("phase is \(relaunched.space.phase)") }
        await relaunched.space.leaveSpace()
        XCTAssertEqual(relaunched.space.phase, .welcome)
        XCTAssertEqual(files(), [])
        _ = shell
    }

    func testLeavingAlsoRemovesWhatWasSetAsideOfSpaceDocumentsThatCouldNotBeRead() async throws {
        // Four documents of the space layer that this build cannot read.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["session", "pending-join", "refused-session", "space"] {
            try Data("an invite, and not JSON".utf8).write(to: directory.appendingPathComponent("\(name).json"))
        }
        let shell = shell(["fake"], environment(builtIn: nil))
        await shell.space.start()
        XCTAssertEqual(shell.space.phase, .welcome)
        try await shell.space.join(inviteText: Couple.invite.description)
        await shell.space.choose(Couple.juno)
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertEqual(
            files().filter { $0.contains(".corrupt") },
            ["pending-join.corrupt.json", "refused-session.corrupt.json", "session.corrupt.json", "space.corrupt.json"],
            "each was moved aside when it was read"
        )

        await shell.space.leaveSpace()
        XCTAssertEqual(shell.space.phase, .welcome)
        XCTAssertEqual(files(), [], "a copy that was set aside can hold the invite, and goes with the rest")
    }

    func testJoiningAnotherSpaceRemovesTheFirstOnesFilesAndRecords() async throws {
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        let first = try XCTUnwrap(registry.made.first)
        first.context.records.put(FakeModel.Note(text: "theirs"), in: FakeModel.notes, key: "k")
        shell.space.switchMember()
        shell.space.useAnotherSpace()

        let other = Invite("other.secret")!
        backend.space = Space(id: other.spaceID, name: "Another couple", handle: "another", members: Couple.space.members)
        backend.invite = other
        try await shell.space.join(inviteText: other.description)
        XCTAssertFalse(first.events.contains("stop"), "nothing goes before the other space is joined")
        await shell.space.choose(Couple.juno)

        XCTAssertEqual(first.events.suffix(2), ["stop", "stopped"])
        let second = try XCTUnwrap(registry.made.last)
        XCTAssertFalse(second === first)
        XCTAssertTrue(second.context.records.all(FakeModel.notes).isEmpty, "a record of one space is never shown in another")
        XCTAssertEqual(shell.space.space?.id, other.spaceID)
    }

    // MARK: Several mini apps

    func testTheFirstRegisteredMiniAppIsOnScreenAndOthersAreShownOnDemand() async throws {
        let shell = await readyShell(["one", "two"])
        XCTAssertEqual(shell.arrangement.map(\.id), ["one", "two"])
        XCTAssertEqual(shell.current, "one")
        XCTAssertEqual(shell.opened, ["one"])
        XCTAssertEqual(registry.made.count, 2, "every mini app that is on has its model from the start")
        XCTAssertNotEqual(registry.made[0].context.store.directory, registry.made[1].context.store.directory)

        shell.isSwitcherShown = true
        shell.show("two")
        XCTAssertEqual(shell.current, "two")
        XCTAssertEqual(shell.opened, ["one", "two"], "the first one's screens are kept")
        XCTAssertFalse(shell.isSwitcherShown)
        shell.show("nope")
        XCTAssertEqual(shell.current, "two")
    }

    func testAMiniAppWithATakenOrMalformedIdIsLeftOut() async {
        let shell = ShellModel(environment: environment(), apps: [
            AnyMiniApp(registry.descriptor("one")), AnyMiniApp(registry.descriptor("one", title: "Again")),
            AnyMiniApp(registry.descriptor("Not An Id")), AnyMiniApp(registry.descriptor("")),
        ])
        XCTAssertEqual(shell.arrangement.map(\.title), ["Fake"])
    }

    func testTheBadgeCountsWhatWaitsInMiniAppsThatAreNotOnScreen() async throws {
        let shell = await readyShell(["one", "two", "three"])
        registry.made[0].badge = 2
        registry.made[1].badge = 3
        registry.made[2].badge = 4
        XCTAssertEqual(shell.badgeElsewhere, 7)
        XCTAssertEqual(shell.badgeTotal, 9)
        shell.show("three")
        XCTAssertEqual(shell.badgeElsewhere, 5)
        XCTAssertEqual(shell.model(for: "two")?.summary, MiniAppSummary(badge: 3, line: "3 waiting"))
    }

    func testALinkGoesToTheMiniAppItNamesWhichIsThenShown() async throws {
        let shell = await readyShell(["one", "two"])
        registry.made[1].understands = ["day"]
        let link = try XCTUnwrap(DeepLink(XCTUnwrap(URL(string: "pond://two/day/2026-12-20?from=push"))))
        XCTAssertTrue(shell.open(link))
        XCTAssertEqual(shell.current, "two")
        XCTAssertEqual(registry.made[1].links, [link])

        shell.show("one")
        XCTAssertFalse(shell.open(DeepLink(app: "two", path: ["unknown"])), "a link it does not understand changes nothing")
        XCTAssertFalse(shell.open(DeepLink(app: "nobody", path: ["day"])))
        XCTAssertEqual(shell.current, "one")
    }

    func testALinkThatArrivesBeforeAnyoneHoldsThePhoneIsDeliveredWhenSomeoneDoes() async throws {
        let shell = shell(["one", "two"])
        XCTAssertFalse(shell.open(DeepLink(app: "two")))
        try store.save(Couple.session, to: .session)
        await shell.space.start()
        // The fake understands nothing, so the link is offered and the first mini app stays.
        XCTAssertEqual(shell.current, "one")

        let again = self.shell(["one", "two"], environment(phone: "b"))
        XCTAssertFalse(again.open(DeepLink(app: "one", path: ["x"])))
        await again.space.start()
        await again.space.choose(Couple.juno)
        XCTAssertEqual(again.current, "one")
    }

    func testPlannedNotificationsComeFromEveryMiniAppThatIsOn() async throws {
        let shell = await readyShell(["one", "two"])
        let link = DeepLink(app: "one")
        registry.made[0].planned = [PlannedNotification(id: "a", fireAt: nil, title: "A", body: "a", link: link)]
        registry.made[1].planned = [PlannedNotification(id: "b", fireAt: clock.now, title: "B", body: "b", link: link)]
        XCTAssertEqual(shell.plannedNotifications().map(\.id), ["a", "b"])

        let version = shell.notificationsVersion
        registry.made[1].context.notificationsChanged()
        XCTAssertEqual(shell.notificationsVersion, version + 1)

        shell.arrange(order: ["one", "two"], hidden: ["two"])
        XCTAssertEqual(shell.plannedNotifications().map(\.id), ["a"], "a mini app that is off plans nothing")
    }

    // MARK: The couple's arrangement

    func testTheArrangementBelongsToTheSpaceSoBothPhonesShowTheSamePond() async throws {
        let shell = await readyShell(["one", "two", "three"])
        shell.setActive(true)
        let two = registry.made[1]
        shell.show("two")
        shell.arrange(order: ["three", "one", "two"], hidden: ["two"])
        XCTAssertEqual(shell.arrangement.map(\.id), ["three", "one"])
        XCTAssertEqual(shell.hidden.map(\.id), ["two"])
        XCTAssertEqual(shell.current, "one", "the one on screen was turned off: home takes its place, wherever the order puts it")
        XCTAssertEqual(two.events.last, "inactive", "a mini app that is off goes quiet")
        XCTAssertEqual(shell.badgeTotal, 0)
        shell.show("two")
        XCTAssertEqual(shell.current, "one", "and cannot be shown")
        await shell.records?.sync()
        shell.setActive(false)

        try Store(directory: directory.deletingLastPathComponent().appendingPathComponent("phone-b"))
            .save(Session(baseURL: Couple.baseURL, invite: Couple.invite, me: Couple.miles), to: .session)
        let other = self.shell(["one", "two", "three"], environment(phone: "b"))
        await other.space.start()
        await eventually("the other phone to take the arrangement in") { other.arrangement.map(\.id) == ["three", "one"] }
        XCTAssertEqual(other.hidden.map(\.id), ["two"])
        XCTAssertEqual(other.current, "one", "the app opens in its home mini app, not in the first of the order")

        // Turned on again from the other phone: the first phone starts it again.
        other.arrange(order: ["two", "three", "one"], hidden: [])
        await other.records?.sync()
        let events = two.events.count
        await shell.records?.sync()
        await eventually("the first phone to take it in") { shell.arrangement.map(\.id) == ["two", "three", "one"] }
        await eventually("the mini app to be started again") { two.events.dropFirst(events).contains("load") }
        XCTAssertEqual(Array(two.events.dropFirst(events)), ["start", "inactive", "load"])
        XCTAssertEqual(shell.current, "one", "what is on screen stays")
    }

    func testTheHomeMiniAppStaysOnWhateverIsAskedOrWritten() async throws {
        let shell = await readyShell(["one", "two"])
        XCTAssertEqual(shell.home, "one")
        shell.arrange(order: ["one", "two"], hidden: ["one", "two"])
        XCTAssertEqual(shell.arrangement.map(\.id), ["one"])
        XCTAssertEqual(shell.hidden.map(\.id), ["two"])
        shell.setMiniApp("one", on: false)
        XCTAssertEqual(shell.arrangement.map(\.id), ["one"])

        // A record from somewhere else that turns home off is not followed.
        shell.records?.put(PondSettings.Apps(order: ["two", "one"], hidden: ["one"]), in: PondSettings.apps, key: PondSettings.appsKey)
        XCTAssertEqual(shell.arrangement.map(\.id), ["two", "one"])
        XCTAssertEqual(shell.hidden.map(\.id), [])
    }

    func testTheRowsOfPondSettingsTurnMiniAppsOnAndOffAndMoveThem() async throws {
        let shell = await readyShell(["one", "two", "three"])
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["one", "two", "three"])
        XCTAssertEqual(shell.miniAppSettings.map(\.isOn), [true, true, true])
        XCTAssertEqual(shell.miniAppSettings.map(\.isHome), [true, false, false])
        XCTAssertEqual(shell.miniAppSettings.map(\.title), ["Fake", "Fake", "Fake"])

        shell.setMiniApp("two", on: false)
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["one", "two", "three"], "a mini app that is off keeps its row and its place")
        XCTAssertEqual(shell.miniAppSettings.map(\.isOn), [true, false, true])
        XCTAssertEqual(shell.tiles.map(\.id), ["one", "three"])

        // The last row dragged to the top, as the list reports it.
        shell.moveMiniApps(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["three", "one", "two"])
        XCTAssertEqual(shell.miniAppSettings.map(\.isHome), [false, true, false], "home is a mini app, not a place in the list")
        XCTAssertEqual(shell.tiles.map(\.id), ["three", "one"])
        XCTAssertEqual(shell.current, "one")

        shell.setMiniApp("two", on: true)
        XCTAssertEqual(shell.tiles.map(\.id), ["three", "one", "two"])

        // What was arranged is one record, the one the other phone reads.
        let record = try XCTUnwrap(shell.records?.get(PondSettings.apps, key: PondSettings.appsKey)?.value)
        XCTAssertEqual(record, PondSettings.Apps(order: ["three", "one", "two"], hidden: []))
    }

    func testTheRowsAreThereBeforeAnyoneHoldsThePhoneAndChangeNothingThen() {
        let shell = shell(["one", "two"])
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["one", "two"])
        shell.setMiniApp("two", on: false)
        shell.moveMiniApps(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["one", "two"])
        XCTAssertEqual(shell.miniAppSettings.map(\.isOn), [true, true])
    }

    // MARK: The space's time zone

    func testTheFirstPhoneToSyncGivesTheSpaceItsOwnTimeZoneAndTheSecondKeepsIt() async throws {
        let lisbon = try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon"))
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        var first = environment()
        first.timeZone = { lisbon }
        let shell = await readyShell(["fake"], first)
        XCTAssertEqual(shell.homeTimeZone, lisbon)
        XCTAssertEqual(shell.timeZone, lisbon)
        await shell.records?.sync()

        // The partner's phone is somewhere else. The space's zone is not its to replace.
        try Store(directory: directory.deletingLastPathComponent().appendingPathComponent("phone-b"))
            .save(Session(baseURL: Couple.baseURL, invite: Couple.invite, me: Couple.miles), to: .session)
        var second = environment(phone: "b")
        second.timeZone = { tokyo }
        let other = self.shell(["fake"], second)
        await other.space.start()
        XCTAssertEqual(other.homeTimeZone, lisbon)
        XCTAssertEqual(other.timeZone, lisbon)
        XCTAssertEqual(registry.made.last?.context.spaceTimeZone, lisbon)

        // Either of them can change it, for both.
        other.setHomeTimeZone(tokyo)
        await other.records?.sync()
        await shell.records?.sync()
        XCTAssertEqual(shell.homeTimeZone, tokyo)
    }

    func testAPhoneThatCannotReachTheServerDoesNotGiveTheSpaceATimeZone() async throws {
        let api = InMemoryRecordsAPI(server: recordsServer, member: Couple.juno, device: "test")
        api.isOffline = true
        var offline = environment()
        offline.records = { _ in api }
        let shell = await readyShell(["fake"], offline)
        XCTAssertNil(shell.homeTimeZone, "it does not know what the space has")
        XCTAssertEqual(shell.timeZone, Couple.utc, "its own zone stands in until it does")
        XCTAssertEqual(shell.records?.pendingCount, 0, "and nothing is queued that could overwrite the couple's choice")

        // Back online and back in front: that sync is the first that works, and the zone is set then.
        api.isOffline = false
        shell.setActive(true)
        await eventually("the zone to be set after the first sync that works") { shell.homeTimeZone == Couple.utc }
        shell.setActive(false)
    }

    func testAPhoneOnAnOldBuildDoesNotWriteATimeZone() async throws {
        recordsServer.minBuild = 5
        let shell = await readyShell()
        XCTAssertTrue(shell.needsUpdate)
        XCTAssertNil(shell.homeTimeZone)
        XCTAssertEqual(shell.records?.pendingCount, 0, "nothing is queued that could never be sent")
    }

    func testArrangingDoesNothingWhileNobodyHoldsThePhone() async {
        let shell = shell(["one", "two"])
        shell.arrange(order: ["two", "one"], hidden: [])
        XCTAssertEqual(shell.arrangement.map(\.id), ["one", "two"])
    }

    // MARK: The tick

    func testWhileTheAppIsInFrontTheShellAsksForTheSpaceAndSyncsTheRecords() async {
        let shell = await readyShell(["fake"], environment(pollInterval: 0.02))
        let asked = backend.count("space")
        let synced = recordsServer.syncCalls.count
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(backend.count("space"), asked, "nothing while the app is in the background")

        shell.setActive(true)
        await eventually("several ticks") { self.backend.count("space") >= asked + 4 && self.recordsServer.syncCalls.count >= synced + 3 }
        shell.setActive(false)
        try? await Task.sleep(nanoseconds: 60_000_000)
        let after = backend.count("space")
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(backend.count("space"), after, "and nothing once it has left the front")
    }

    func testATickNoticesThatTheSessionIsRefused() async {
        let shell = await readyShell(["fake"], environment(builtIn: nil, pollInterval: 0.02))
        shell.setActive(true)
        backend.invite = Invite("demo.replacement")!
        await eventually("the welcome screen") { shell.space.phase == .welcome }
        XCTAssertEqual(store.load(.refusedSession)?.session, Couple.session)
        let asked = backend.asked.count
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(backend.asked.count, asked, "the tick ended with the session")
        shell.setActive(false)
    }
}

/// A records API whose sync waits until the test lets it go, whatever happens to the task.
private final class HeldRecords: RecordsAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    private var made = 0

    var waiting: Int { lock.withLock { held.count } }
    var calls: Int { lock.withLock { made } }

    func release() {
        let resumed: [CheckedContinuation<Void, Never>] = lock.withLock {
            isOpen = true
            defer { held = [] }
            return held
        }
        for continuation in resumed { continuation.resume() }
    }

    func sync(_ request: SyncRequest) async throws -> SyncReply {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let waits = lock.withLock {
                made += 1
                if !isOpen { held.append(continuation) }
                return !isOpen
            }
            if !waits { continuation.resume() }
        }
        throw APIError.transport("The request timed out.")
    }

    func putMedia(_ attachment: Attachment, for address: MediaAddress) async throws { throw APIError.transport("offline") }
    func media(_ id: String) async throws -> MediaObject { throw APIError.transport("offline") }
    func deleteMedia(_ id: String) async throws { throw APIError.transport("offline") }
}
