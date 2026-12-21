import XCTest
@testable import PondCore

/// What a mini app's model may wait for in `stop()`, and who waits for `stop()`.
///
/// The seam asks a model to return from `stop()` only once its last request has returned. A
/// request that is, at that moment, telling the shell that it was refused must therefore not
/// be made to wait for the model to stop: the two would wait for each other for good.
@MainActor
final class MiniAppStopTests: ShellTestCase {
    private let replacement = Invite("demo.replacement")!

    /// True once `work` has returned. The test goes on without waiting for it, so a wait that
    /// never ends fails the test instead of hanging it.
    private func returns(_ work: @escaping @MainActor () async -> Void) -> Flag {
        let flag = Flag()
        Task {
            await work()
            flag.set()
        }
        return flag
    }

    /// The rank of each of `names` by where it first comes in `events`: `[0, 1, 2]` when they
    /// came in the order given. Nil for one that is not there.
    private func order(of names: [String], in events: [String]) -> [Int?] {
        let places = names.map { events.firstIndex(of: $0) }
        let sorted = places.compactMap { $0 }.sorted()
        return places.map { place in place.flatMap { sorted.firstIndex(of: $0) } }
    }

    // MARK: A model may wait for its own requests

    func testAModelMayWaitInStopForTheRequestThatReportedTheRefusal() async throws {
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        let model = try XCTUnwrap(registry.made.first)
        // The invite is replaced on the server, and the mini app's own request is the first to hear of it.
        backend.invite = replacement
        model.report(.unauthorized)

        await eventually("the model to have stopped") { model.events.last == "stopped" }
        XCTAssertEqual(order(of: ["reporting", "reported", "stopped"], in: model.events), [0, 1, 2], "stop() waited for the request, not the request for stop()")
        XCTAssertTrue(model.events.contains("stop"))
        XCTAssertEqual(model.answers, [true], "the request was told that the session is over")
        XCTAssertEqual(shell.space.phase, .welcome)
        XCTAssertTrue(shell.space.inviteStoppedWorking)
        XCTAssertEqual(store.load(.refusedSession)?.session, Couple.session, "and the invite is kept")

        // Nothing is left waiting: the next check, by anyone, is answered.
        let checked = returns { await shell.space.refresh() }
        let left = returns { await shell.space.leaveSpace() }
        await eventually("a later space check to return") { checked.isSet }
        await eventually("leaving the space to return") { left.isSet }
    }

    func testAModelMayWaitInStopForItsOwnPullToRefresh() async throws {
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        let model = try XCTUnwrap(registry.made.first)
        backend.invite = replacement
        model.pullToRefresh()

        await eventually("the model to have stopped") { model.events.last == "stopped" }
        XCTAssertEqual(order(of: ["refreshing", "refreshed", "stopped"], in: model.events), [0, 1, 2], "stop() waited for the request")
        XCTAssertTrue(model.events.contains("stop"))
        XCTAssertEqual(shell.space.phase, .welcome)
    }

    func testTwoMiniAppsThatReportTheSameRefusalBothStop() async throws {
        let shell = await readyShell(["one", "two"], environment(builtIn: nil))
        let one = try XCTUnwrap(registry.models(of: "one").first)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        backend.invite = replacement
        let asked = backend.count("space")
        one.report(.unauthorized)
        two.report(.unauthorized)

        await eventually("both models to have stopped") { one.events.last == "stopped" && two.events.last == "stopped" }
        XCTAssertEqual(one.answers, [true])
        XCTAssertEqual(two.answers, [true])
        XCTAssertEqual(backend.count("space"), asked + 1, "they shared one space check")
        XCTAssertEqual(shell.space.phase, .welcome)
    }

    func testAMemberTheSpaceNoLongerHasStopsAModelThatWaitsForItsRequestToo() async throws {
        let shell = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        var again = backend.space
        again.members = again.members.map { Member(id: MemberID("new-\($0.id.rawValue)"), name: $0.name, handle: $0.handle) }
        backend.space = again
        model.report(.server(status: 403, code: APIError.notMemberCode, message: "Who?"))

        await eventually("the model to have stopped") { model.events.last == "stopped" }
        XCTAssertEqual(model.answers, [true])
        XCTAssertEqual(shell.space.phase, .choosingMember(again))
    }

    // MARK: What the call answers

    func testTheCallSaysWhetherTheSessionIsStillTheOneInUse() async throws {
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        let juno = try XCTUnwrap(registry.made.first)
        let stillIn = await juno.context.sessionWasRefused(.unauthorized)
        XCTAssertFalse(stillIn, "the space still lets the phone in")
        let notARefusal = await juno.context.sessionWasRefused(.transport("offline"))
        XCTAssertFalse(notARefusal)

        // Someone else holds the phone: Juno's model is kept, and a late answer of hers is of no use.
        shell.space.switchMember()
        await shell.space.choose(Couple.miles)
        let asked = backend.count("space")
        let setAside = await juno.context.sessionWasRefused(.unauthorized)
        XCTAssertTrue(setAside)
        XCTAssertEqual(backend.count("space"), asked, "and the space is not asked on her behalf")
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertFalse(juno.events.contains("stop"))

        let miles = try XCTUnwrap(registry.made.last)
        backend.invite = replacement
        let ended = await miles.context.sessionWasRefused(.unauthorized)
        XCTAssertTrue(ended)
        let after = await miles.context.sessionWasRefused(.unauthorized)
        XCTAssertTrue(after, "and it stays over")
        await eventually("both seats to have stopped") { juno.events.last == "stopped" && miles.events.last == "stopped" }
    }

    // MARK: Who does wait for stop()

    func testTheShellsOwnSpaceCheckReturnsOnlyWhenTheModelsHaveStopped() async throws {
        let gate = Gate()
        registry.stopGates["fake"] = gate
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        let model = try XCTUnwrap(registry.made.first)
        backend.invite = replacement

        let checked = returns { await shell.space.refresh() }
        await eventually("the model to be asked to stop") { model.events.last == "stop" }
        XCTAssertEqual(shell.space.phase, .welcome, "the phone is on its next screen meanwhile")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(checked.isSet, "the check has not returned while a model is still stopping")
        await gate.open()
        await eventually("the check to return") { checked.isSet }
        XCTAssertEqual(model.events.last, "stopped")
    }

    func testASessionTheServerAcceptsAgainGetsItsSeatOnlyWhenTheOldOneHasStopped() async throws {
        let gate = Gate()
        registry.stopGates["fake"] = gate
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        let old = try XCTUnwrap(registry.made.first)
        backend.invite = replacement
        old.report(.unauthorized)
        await eventually("the old model to be asked to stop") { old.events.contains("stop") }
        await eventually("its request to be answered") { old.events.contains("reported") }
        XCTAssertEqual(shell.space.phase, .welcome)

        // The refusal was the server's mistake. The phone asks again while the old seat's last
        // request is still out.
        backend.invite = Couple.invite
        registry.stopGates["fake"] = nil
        let back = returns { await shell.space.askAgainIfRefused() }
        await eventually("the server to be asked again") { self.store.load(.session) == Couple.session }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(registry.made.count, 1, "no second model beside the one that is still stopping")
        XCTAssertNil(shell.model(for: "fake"))

        await gate.open()
        await eventually("the session to be open again") { back.isSet }
        XCTAssertEqual(old.events.last, "stopped")
        XCTAssertEqual(registry.made.count, 2)
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertTrue(shell.model(for: "fake") === registry.made.last)
    }

    // MARK: Opening a seat

    func testAChangeOfRecordsWhileASeatOpensStartsNoModelTwice() async throws {
        let gate = Gate()
        registry.startGates["one"] = gate
        try store.save(Couple.session, to: .session)
        let shell = shell(["one", "two"])
        let launched = returns { await shell.space.start() }
        await eventually("the first model to be reading the disk") { self.registry.models(of: "one").first?.events == ["start"] }
        XCTAssertTrue(registry.models(of: "two").isEmpty, "the second one's turn has not come")

        // Meanwhile a record changes, as when the other phone's edit arrives.
        let records = try XCTUnwrap(shell.records)
        records.put(FakeModel.Note(text: "arrived meanwhile"), in: FakeModel.notes, key: "k")
        try await Task.sleep(nanoseconds: 100_000_000)

        await gate.open()
        await eventually("the launch to finish") { launched.isSet }
        let one = try XCTUnwrap(registry.models(of: "one").first)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(registry.made.count, 2)
        XCTAssertEqual(one.events.filter { $0 == "start" }.count, 1)
        XCTAssertEqual(two.events, ["start", "inactive", "load"], "started once, by the seat that was opening")
    }

    func testComingToTheFrontWhileASeatOpensTellsNoModelBeforeItHasStartedAndAsksTheServerNothingTwice() async throws {
        let gate = Gate()
        registry.startGates["one"] = gate
        try store.save(Couple.session, to: .session)
        let shell = shell(["one", "two"])
        let launched = returns { await shell.space.start() }
        await eventually("the first model to be reading the disk") { self.registry.models(of: "one").first?.events == ["start"] }

        // The scene turns active while the saved session is still being opened.
        shell.setActive(true)
        try await Task.sleep(nanoseconds: 100_000_000)
        let one = try XCTUnwrap(registry.models(of: "one").first)
        XCTAssertEqual(one.events, ["start"], "a model hears nothing else before start() has returned")
        XCTAssertEqual(backend.count("space"), 0, "no tick beside a seat that is still opening")
        XCTAssertEqual(recordsServer.syncCalls.count, 0)

        await gate.open()
        await eventually("the launch to finish") { launched.isSet }
        let two = try XCTUnwrap(registry.models(of: "two").first)
        XCTAssertEqual(one.events, ["start", "active", "load"])
        XCTAssertEqual(two.events, ["start", "active", "load"])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(backend.count("space"), 1, "the first load asked once, and the next tick is an interval away")
        // One sync that asks, and after it the one that sends the zone this phone gave the space.
        XCTAssertEqual(recordsServer.syncCalls.map(\.mutationIDs.count), [0, 1])
        shell.setActive(false)
    }

    func testAModelTurnedOnWhileTheAppComesToTheFrontIsToldSoOnceItHasStarted() async throws {
        let shell = await readyShell(["one", "two"])
        shell.arrange(order: ["one", "two"], hidden: ["two"])
        let first = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the second mini app to go quiet") { first.events.last == "inactive" }

        // It is turned on again in the background, and the app comes to the front while its
        // model is still reading the disk.
        let gate = Gate()
        first.startGate = gate
        let before = first.events.count
        shell.arrange(order: ["one", "two"], hidden: [])
        await eventually("the model to be reading the disk again") { first.events.dropFirst(before) == ["start"] }
        shell.setActive(true)
        XCTAssertEqual(Array(first.events.dropFirst(before)), ["start"], "nothing before start() has returned")
        await gate.open()
        await eventually("the model to be loaded") { first.events.last == "load" }
        XCTAssertEqual(Array(first.events.dropFirst(before)), ["start", "active", "load"], "in front, as the app is by then")
        shell.setActive(false)
    }

    func testAModelTurnedOnWhileASeatOpensIsLoadedOnlyOnceItHasStarted() async throws {
        // The second mini app was turned off when this phone was last used.
        let earlier = await readyShell(["one", "two"])
        earlier.arrange(order: ["one", "two"], hidden: ["two"])
        await earlier.records?.sync()
        let made = registry.made.count

        // At the next launch it is turned on again while the seat is still opening, so its
        // model is started beside the session's first load.
        let first = Gate()
        let second = Gate()
        registry.startGates["one"] = first
        registry.startGates["two"] = second
        let relaunched = self.shell(["one", "two"])
        let launched = returns { await relaunched.space.start() }
        await eventually("the first model to be reading the disk") {
            self.registry.made.count == made + 1 && self.registry.made.last?.events == ["start"]
        }
        let records = try XCTUnwrap(relaunched.records)
        records.put(PondSettings.Apps(order: ["one", "two"], hidden: []), in: PondSettings.apps, key: PondSettings.appsKey)
        try await Task.sleep(nanoseconds: 100_000_000)
        await first.open()
        await eventually("the launch to finish") { launched.isSet }
        XCTAssertEqual(registry.made.count, made + 2)
        let two = try XCTUnwrap(registry.models(of: "two").last)
        XCTAssertEqual(two.events, ["start"], "the first load leaves out a model that is still in start()")

        await second.open()
        await eventually("the second model to be loaded") { two.events.last == "load" }
        XCTAssertEqual(two.events, ["start", "inactive", "load"], "it is loaded once, by whoever started it")
        _ = earlier
    }

    func testAModelStillStartingWhenThePersonIsSwitchedHearsNothingElse() async throws {
        let gate = Gate()
        registry.startGates["one"] = gate
        try store.save(Couple.session, to: .session)
        try store.save(Couple.space, to: .space)
        let shell = shell(["one"])
        let launched = returns { await shell.space.start() }
        await eventually("the model to be reading the disk") { self.registry.made.first?.events == ["start"] }
        let one = try XCTUnwrap(registry.made.first)

        shell.space.switchMember()
        guard case .choosingMember = shell.space.phase else { return XCTFail("phase is \(shell.space.phase)") }
        XCTAssertEqual(one.events, ["start"], "nothing before start() has returned")
        await gate.open()
        await eventually("the launch to finish") { launched.isSet }
        XCTAssertEqual(one.events, ["start"], "it was never told the app was in front, so there is nothing to take back")
        XCTAssertNil(shell.current)
    }

    func testTheSamePersonPickedAgainWhileTheirSeatOpensIsLoadedOnceByTheOpeningThatFinished() async throws {
        let gate = Gate()
        registry.startGates["two"] = gate
        try store.save(Couple.session, to: .session)
        try store.save(Couple.space, to: .space)
        let shell = shell(["one", "two"])
        let launched = returns { await shell.space.start() }
        await eventually("the second model to be reading the disk") { self.registry.models(of: "two").first?.events == ["start"] }
        let one = try XCTUnwrap(registry.models(of: "one").first)
        // Every load of the first model stays out until the end, so two at once would show.
        let loads = Gate()
        one.loadGate = loads

        // The person is switched, and the same person picked again, while the seat is opening.
        shell.space.switchMember()
        let chosen = returns { await shell.space.choose(Couple.juno) }
        await eventually("the seat to be opening a second time") { one.events.filter { $0 == "start" }.count == 2 }
        await gate.open()
        await eventually("the opening that finished to load") { one.events.contains("load") }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(one.events.filter { $0 == "load" }.count, 1, "the opening that gave way loads nothing")
        let two = try XCTUnwrap(registry.models(of: "two").first)
        XCTAssertEqual(two.events.filter { $0 == "load" }.count, 1)
        XCTAssertEqual(backend.count("space"), 1, "and asks for the space once")

        await loads.open()
        await eventually("both to return") { launched.isSet && chosen.isSet }
        XCTAssertEqual(one.events.filter { $0 == "load" }.count, 1)
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertEqual(shell.current, "one")
    }

    func testAnArrangementThatChangedWhileASeatWasOpeningIsFollowedOnceItIsOpen() async throws {
        let gate = Gate()
        registry.startGates["one"] = gate
        try store.save(Couple.session, to: .session)
        // A connection on which nothing is answered: no later reply can bring the news again.
        let network = InMemoryRecordsAPI(server: recordsServer, member: Couple.juno, device: "test")
        network.hold()
        var environment = environment()
        environment.records = { _ in network }
        let shell = shell(["one", "two"], environment)
        let launched = returns { await shell.space.start() }
        await eventually("the first model to be reading the disk") { self.registry.models(of: "one").first?.events == ["start"] }

        // The second mini app is turned off while this phone is still starting the first.
        // (The first is the one the app opens in, which no record can turn off.)
        let records = try XCTUnwrap(shell.records)
        records.put(PondSettings.Apps(order: ["two", "one"], hidden: ["two"]), in: PondSettings.apps, key: PondSettings.appsKey)
        // Long enough for the change to be heard while the seat is still opening.
        try await Task.sleep(nanoseconds: 100_000_000)
        await gate.open()
        await eventually("the mini app that was turned off to go quiet") { self.registry.models(of: "two").first?.events.last == "inactive" }
        XCTAssertEqual(shell.arrangement.map(\.id), ["one"])
        XCTAssertEqual(shell.current, "one")
        XCTAssertEqual(shell.opened, ["one"])
        XCTAssertFalse(launched.isSet, "and that without an answer from the server")

        network.release()
        await eventually("the launch to finish") { launched.isSet }
        XCTAssertEqual(shell.current, "one")
        XCTAssertEqual(shell.tiles.map(\.id), ["one"])
    }
}
