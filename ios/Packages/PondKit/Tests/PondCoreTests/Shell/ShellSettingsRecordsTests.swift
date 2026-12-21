import XCTest
@testable import PondCore

/// The shell's own records (`pond.settings`) when two phones change them at once, when a
/// newer build wrote them, and what a mini app is asked when it is turned on at a bad moment.
@MainActor
final class ShellSettingsRecordsTests: ShellTestCase {
    /// A second phone of the same space, held by Miles.
    private func otherPhone(_ ids: [MiniAppID]) async throws -> ShellModel {
        try Store(directory: directory.deletingLastPathComponent().appendingPathComponent("phone-b"))
            .save(Session(baseURL: Couple.baseURL, invite: Couple.invite, me: Couple.miles), to: .session)
        let other = shell(ids, environment(phone: "b"))
        await other.space.start()
        XCTAssertEqual(other.space.phase, .ready)
        return other
    }

    /// Juno's phone on a connection the test can hold, so that an edit of hers reaches the
    /// server after one Miles made later, whenever the phone tries to send it.
    private func phoneOnAHeldLine(_ ids: [MiniAppID]) async -> (shell: ShellModel, line: InMemoryRecordsAPI) {
        let line = InMemoryRecordsAPI(server: recordsServer, member: Couple.juno, device: "test")
        var environment = environment()
        environment.records = { _ in line }
        return (await readyShell(ids, environment), line)
    }

    /// Writes a record straight onto the server as a newer build would: `v` is one more than
    /// this build reads.
    private func writeAsANewerBuild(key: String, _ members: [String: JSONValue]) async throws {
        let newer = RecordSync(
            api: InMemoryRecordsAPI(server: recordsServer, member: Couple.miles, device: "newer"),
            store: Store(directory: directory.deletingLastPathComponent().appendingPathComponent("phone-newer")),
            space: Couple.invite.spaceID, me: Couple.miles, build: 99, clock: { [clock] in clock!.now }
        )
        let records = Records(newer, autoSync: false)
        XCTAssertTrue(records.put(members, in: RecordCollection<[String: JSONValue]>("pond.settings", version: 2), key: key))
        await records.sync()
        await newer.stop()
    }

    // MARK: Two phones at once

    func testAnArrangementTheOtherPhoneChangedAtTheSameMomentLeavesNothingBehindInDiagnostics() async throws {
        let (a, line) = await phoneOnAHeldLine(["one", "two", "three"])
        let b = try await otherPhone(["one", "two", "three"])
        await a.records?.sync()
        await b.records?.sync()

        // Each changes the arrangement before hearing of the other's change.
        line.hold()
        a.setMiniApp("two", on: false)
        clock.now += 1
        b.moveMiniApps(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        await b.records?.sync()
        line.release()
        await a.records?.sync()
        await eventually("the first phone to take the newer arrangement") { a.miniAppSettings.map(\.id) == ["three", "one", "two"] }
        XCTAssertEqual(a.miniAppSettings.map(\.isOn), [true, true, true], "the newer change wins whole")
        XCTAssertEqual(b.miniAppSettings.map(\.id), ["three", "one", "two"])

        // The older change lost to the newer one. That is how the record works, not a
        // change that could not be saved: nothing is kept about it.
        await eventually("the lost edit to be let go") { a.records?.failures.isEmpty == true }
        XCTAssertEqual(a.diagnostics(version: "1.0").failures, [])
        XCTAssertFalse(a.diagnostics(version: "1.0").text.contains("Couldn't be saved"))
    }

    func testATimeZoneBothPhonesChoseAtTheSameMomentLeavesNothingBehindInDiagnostics() async throws {
        let (a, line) = await phoneOnAHeldLine(["fake"])
        let b = try await otherPhone(["fake"])
        await a.records?.sync()
        await b.records?.sync()
        await eventually("the space to have a zone on both phones") { a.homeTimeZone != nil && b.homeTimeZone != nil }

        line.hold()
        a.setHomeTimeZone(try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon")))
        clock.now += 1
        b.setHomeTimeZone(try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")))
        await b.records?.sync()
        line.release()
        await a.records?.sync()
        await eventually("the first phone to take the newer zone") { a.homeTimeZone?.identifier == "Asia/Tokyo" }
        await eventually("the lost edit to be let go") { a.records?.failures.isEmpty == true }
        XCTAssertEqual(a.diagnostics(version: "1.0").failures, [])
    }

    func testAChangeOfAMiniAppsOwnThatLostIsStillTheMiniAppsToTellOrDismiss() async throws {
        let (a, line) = await phoneOnAHeldLine(["fake"])
        let b = try await otherPhone(["fake"])
        await a.records?.sync()
        await b.records?.sync()
        line.hold()
        a.records?.put(FakeModel.Note(text: "older"), in: FakeModel.notes, key: "k")
        clock.now += 1
        b.records?.put(FakeModel.Note(text: "newer"), in: FakeModel.notes, key: "k")
        await b.records?.sync()
        line.release()
        await a.records?.sync()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(a.records?.failures.map(\.record.collection), ["fake.notes"], "the shell lets go of its own records only")
    }

    // MARK: A record a newer build wrote

    func testAnArrangementANewerBuildWroteIsLeftAloneAndThePhoneSaysItNeedsUpdating() async throws {
        try await writeAsANewerBuild(key: PondSettings.appsKey, ["order": .array([.string("two"), .string("one")]), "groups": .array([])])
        let shell = await readyShell(["one", "two"])
        await shell.records?.sync()
        await eventually("the newer build's record to arrive") { shell.arrangementNeedsUpdate }
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["one", "two"], "what this build cannot read is not followed")

        // Nothing is written over it, and nothing is kept as a change that failed.
        shell.setMiniApp("two", on: false)
        shell.moveMiniApps(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        shell.arrange(order: ["two", "one"], hidden: ["two"])
        XCTAssertEqual(shell.miniAppSettings.map(\.isOn), [true, true])
        XCTAssertEqual(shell.records?.failures, [])
        XCTAssertEqual(shell.records?.pendingCount, 0)
        XCTAssertEqual(shell.diagnostics(version: "1.0").failures, [])
    }

    func testAnArrangementThisBuildReadsDoesNotAskForAnUpdate() async throws {
        let shell = await readyShell(["one", "two"])
        XCTAssertFalse(shell.arrangementNeedsUpdate)
        shell.setMiniApp("two", on: false)
        XCTAssertFalse(shell.arrangementNeedsUpdate)
        XCTAssertFalse(self.shell(["one"]).arrangementNeedsUpdate, "nor while nobody holds the phone")
    }

    func testATimeZoneANewerBuildWroteIsLeftAlone() async throws {
        try await writeAsANewerBuild(key: PondSettings.prefsKey, ["zones": .array([.string("Asia/Tokyo")])])
        let shell = await readyShell()
        await shell.records?.sync()
        await eventually("the newer build's record to arrive") { shell.timeZoneNeedsUpdate }
        XCTAssertNil(shell.homeTimeZone)
        shell.setHomeTimeZone(try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon")))
        XCTAssertNil(shell.homeTimeZone)
        XCTAssertEqual(shell.records?.failures, [])
        XCTAssertEqual(shell.records?.pendingCount, 0)
    }

    // MARK: Turned on at a bad moment

    func testAMiniAppTurnedOnJustBeforeTheSpaceIsLeftIsNotStartedAfterItWasStopped() async throws {
        let shell = await readyShell(["one", "two"], environment(builtIn: nil))
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count

        shell.setMiniApp("two", on: true)
        await shell.space.leaveSpace()
        try await Task.sleep(nanoseconds: 100_000_000)

        let after = Array(two.events.dropFirst(before))
        XCTAssertEqual(after.filter { $0 == "stop" }.count, 1, "\(after)")
        XCTAssertEqual(after.last, "stopped", "stop comes last: \(after)")
        XCTAssertFalse(after.contains("load"), "\(after)")
        XCTAssertEqual(files(), [], "and it wrote nothing after the space's files were removed")
    }

    func testAMiniAppThatIsStillStartingWhenTheSpaceIsLeftIsStoppedOnlyOnceItHasStarted() async throws {
        let shell = await readyShell(["one", "two"], environment(builtIn: nil))
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count
        let gate = Gate()
        two.startGate = gate

        shell.setMiniApp("two", on: true)
        await eventually("the model to be reading the disk again") { two.events.dropFirst(before).contains("start") }
        let left = Task { await shell.space.leaveSpace() }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(two.events.dropFirst(before).contains("stop"), "a model is not stopped in the middle of its start")
        await gate.open()
        await left.value

        let after = Array(two.events.dropFirst(before))
        XCTAssertEqual(after.last, "stopped", "\(after)")
        XCTAssertFalse(after.contains("load"), "nothing is asked of the server for a space that was left: \(after)")
        XCTAssertEqual(files(), [])
    }

    func testAMiniAppTurnedOnJustBeforeSomeoneElseTakesThePhoneIsStartedOnceWhenItsOwnerIsBack() async throws {
        let shell = await readyShell(["one", "two"])
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count

        // On again, and in the same breath the phone changes hands and comes back.
        shell.setMiniApp("two", on: true)
        shell.space.switchMember()
        await shell.space.choose(Couple.juno)
        try await Task.sleep(nanoseconds: 100_000_000)

        let after = Array(two.events.dropFirst(before))
        XCTAssertEqual(after.filter { $0 == "start" }.count, 1, "started once, by the seat that opened: \(after)")
        XCTAssertEqual(after.filter { $0 == "load" }.count, 1, "\(after)")
        XCTAssertEqual(registry.models(of: "two").count, 1, "and it is the model she left")
    }

    func testAMiniAppTurnedOnAndOffAgainAtOnceIsNotStarted() async throws {
        let shell = await readyShell(["one", "two"])
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count

        shell.setMiniApp("two", on: true)
        shell.setMiniApp("two", on: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        let after = Array(two.events.dropFirst(before))
        XCTAssertFalse(after.contains("start"), "\(after)")
        XCTAssertFalse(after.contains("load"), "\(after)")

        // And on for good: started once.
        shell.setMiniApp("two", on: true)
        await eventually("the mini app to be started") { two.events.dropFirst(before).contains("load") }
        XCTAssertEqual(two.events.dropFirst(before).filter { $0 == "start" }.count, 1)
    }

    func testAMiniAppTurnedOnOffAndOnAgainInOneBreathIsStartedOnceAndLoadedOnce() async throws {
        let shell = await readyShell(["one", "two"])
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count

        shell.setMiniApp("two", on: true)
        shell.setMiniApp("two", on: false)
        shell.setMiniApp("two", on: true)
        await eventually("the mini app to be loaded") { two.events.dropFirst(before).contains("load") }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(
            Array(two.events.dropFirst(before)), ["start", "inactive", "load"],
            "one read of the disk and one request for one turning-on: the start asked for last does it"
        )
    }

    func testAMiniAppStillStartingWhenItIsTurnedOffAgainHearsNothingElse() async throws {
        let shell = await readyShell(["one", "two"])
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count
        let gate = Gate()
        two.startGate = gate

        shell.setMiniApp("two", on: true)
        await eventually("the model to be reading the disk again") { two.events.dropFirst(before).contains("start") }
        shell.setMiniApp("two", on: false)
        XCTAssertEqual(Array(two.events.dropFirst(before)), ["start"], "nothing before start() has returned")
        await gate.open()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(
            Array(two.events.dropFirst(before)), ["start"],
            "it was never told the app was in front, so there is nothing to take back, and nothing to ask the server"
        )
    }

    func testAMiniAppTurnedOffAndOnAgainWhileItIsStillStartingIsLoadedOnce() async throws {
        let shell = await readyShell(["one", "two"])
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count
        let gate = Gate()
        two.startGate = gate

        shell.setMiniApp("two", on: true)
        await eventually("the model to be reading the disk again") { two.events.dropFirst(before).contains("start") }
        shell.setMiniApp("two", on: false)
        shell.setMiniApp("two", on: true)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(Array(two.events.dropFirst(before)), ["start"], "the second start waits for the first: not two at once")
        await gate.open()
        await eventually("the mini app to be loaded") { two.events.dropFirst(before).contains("load") }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(Array(two.events.dropFirst(before)), ["start", "start", "inactive", "load"])
    }

    func testAMiniAppStillStartingWhenThePhoneChangesHandsOrTheAppComesToTheFrontHearsNothingElse() async throws {
        let shell = await readyShell(["one", "two"])
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count
        let gate = Gate()
        two.startGate = gate

        shell.setMiniApp("two", on: true)
        await eventually("the model to be reading the disk again") { two.events.dropFirst(before).contains("start") }
        shell.setActive(true)
        shell.setActive(false)
        shell.space.switchMember()
        XCTAssertEqual(Array(two.events.dropFirst(before)), ["start"], "nothing before start() has returned")
        await gate.open()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(Array(two.events.dropFirst(before)), ["start"], "and nothing after it either: the phone is no longer hers")
    }

    func testPickingThePersonAgainWhileTheirSeatIsStillOpeningStartsNoModelTwiceAtOnce() async throws {
        let gate = Gate()
        registry.startGates["one"] = gate
        try store.save(Couple.session, to: .session)
        try store.save(Couple.space, to: .space)
        let shell = shell(["one", "two"])
        let launched = Flag()
        Task {
            await shell.space.start()
            launched.set()
        }
        await eventually("the first model to be reading the disk") { self.registry.models(of: "one").first?.events == ["start"] }
        let one = try XCTUnwrap(registry.models(of: "one").first)

        // Back to "who is holding this phone?" and the same answer, while the seat still opens.
        shell.space.switchMember()
        let chosen = Flag()
        Task {
            await shell.space.choose(Couple.juno)
            chosen.set()
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(one.events, ["start"], "the second opening waits for the start that is under way")
        XCTAssertTrue(registry.models(of: "two").isEmpty)

        await gate.open()
        await eventually("both to return") { launched.isSet && chosen.isSet }
        XCTAssertEqual(shell.space.phase, .ready)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(one.events, ["start", "start", "inactive", "load"], "read again for the opening that counts, and loaded once")
        XCTAssertEqual(two.events, ["start", "inactive", "load"], "started by one opening, not by both")
        XCTAssertEqual(registry.made.count, 2)
    }

    /// A mini app that was turned off and is on again, with its first request to the server
    /// still out: `load()` is waiting behind a gate the test holds.
    private func shellWithARequestOutInAMiniAppJustTurnedOn(
        _ environment: PondEnvironment? = nil
    ) async throws -> (shell: ShellModel, two: FakeModel, gate: Gate, before: Int) {
        let shell = await readyShell(["one", "two"], environment)
        shell.setMiniApp("two", on: false)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }
        let before = two.events.count
        let gate = Gate()
        two.loadGate = gate

        shell.setMiniApp("two", on: true)
        await eventually("its request to be out") { two.events.dropFirst(before).contains("load") }
        return (shell, two, gate, before)
    }

    func testLeavingDoesNotWaitForTheRequestOfAMiniAppThatWasJustTurnedOn() async throws {
        let (shell, two, gate, before) = try await shellWithARequestOutInAMiniAppJustTurnedOn(environment(builtIn: nil))
        let left = Flag()
        Task {
            await shell.space.leaveSpace()
            left.set()
        }

        // `stop()` is what lets a model cancel a request that stalls, so it comes while the
        // request is out, as it does when the space is left during the first load of all.
        await eventually("the model to be told to stop") { two.events.contains("stop") }
        await eventually("leaving to return") { left.isSet }
        XCTAssertEqual(shell.space.phase, .welcome)
        XCTAssertEqual(Array(two.events.dropFirst(before)), ["start", "inactive", "load", "inactive", "stop", "stopped"])
        XCTAssertEqual(files(), [])
        await gate.open()
    }

    func testWhoeverIsPickedNextDoesNotWaitForTheRequestOfAMiniAppThatWasJustTurnedOn() async throws {
        let (shell, two, gate, before) = try await shellWithARequestOutInAMiniAppJustTurnedOn()
        shell.space.switchMember()
        let chosen = Task { await shell.space.choose(Couple.juno) }

        await eventually("the phone to be ready for her") { shell.space.phase == .ready }
        XCTAssertTrue(shell.model(for: "two") === two, "and it is the model she left")
        XCTAssertEqual(two.events.dropFirst(before).filter { $0 == "start" }.count, 2, "read from the disk again for the seat that opened")
        await gate.open()
        await chosen.value
    }

    func testAMiniAppTurnedOnWhileItsSeatWasOpeningIsLoadedOnceAndOnlyAfterItHasStarted() async throws {
        let shell = await readyShell(["one", "two"])
        shell.setMiniApp("two", on: false)
        let one = try XCTUnwrap(registry.models(of: "one").first)
        let two = try XCTUnwrap(registry.models(of: "two").first)
        await eventually("the launch to settle") { two.events.contains("load") }

        // The phone changes hands and comes back, and both models are slow to read the disk.
        shell.space.switchMember()
        let oneGate = Gate()
        let twoGate = Gate()
        one.startGate = oneGate
        two.startGate = twoGate
        let before = two.events.count
        let chosen = Task { await shell.space.choose(Couple.juno) }
        await eventually("the first model to be reading the disk again") { one.events.last == "start" }

        // Meanwhile the second mini app is turned on again, as when the other phone's edit arrives.
        let records = try XCTUnwrap(shell.records)
        records.put(PondSettings.Apps(order: ["one", "two"], hidden: []), in: PondSettings.apps, key: PondSettings.appsKey)
        try await Task.sleep(nanoseconds: 100_000_000)
        await oneGate.open()
        await eventually("the second model to be reading the disk") { two.events.dropFirst(before).contains("start") }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(Array(two.events.dropFirst(before)), ["start"], "the seat's first load leaves a model alone that has not read the disk yet")

        await twoGate.open()
        await eventually("the second model to be loaded") { two.events.dropFirst(before).contains("load") }
        await chosen.value
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(Array(two.events.dropFirst(before)), ["start", "inactive", "load"], "start, whether the app is in front, load: once each")
    }

    // MARK: Moving a row without dragging

    func testARowMovesOnePlaceUpOrDownAndStaysAtTheEnds() async throws {
        let shell = await readyShell(["one", "two", "three"])
        shell.moveMiniApp("three", by: -1)
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["one", "three", "two"])
        shell.moveMiniApp("one", by: 1)
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["three", "one", "two"])
        shell.moveMiniApp("three", by: -1)
        shell.moveMiniApp("two", by: 1)
        shell.moveMiniApp("one", by: 0)
        shell.moveMiniApp("nine", by: 1)
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["three", "one", "two"], "nothing moves past an end, and nothing unknown moves")
        shell.moveMiniApp("three", by: 2)
        XCTAssertEqual(shell.miniAppSettings.map(\.id), ["one", "two", "three"])
        XCTAssertEqual(shell.home, "one", "home is a mini app, not a place in the list")
    }

    // MARK: What Diagnostics calls a change

    func testDiagnosticsNamesTheMiniAppAChangeWasInAndSaysWhyInWords() async throws {
        let shell = await readyShell(["fake"])
        let model = try XCTUnwrap(registry.made.first)
        model.context.records.put(FakeModel.Note(text: "x"), in: FakeModel.notes, key: "not a key")
        try XCTSkipIf(shell.records?.failures.isEmpty == true, "this build does not refuse such a key on the phone")
        let facts = shell.diagnostics(version: "1.0")
        XCTAssertEqual(facts.failures.map(\.what), ["Fake"], "the mini app's name, not the collection's")
        XCTAssertTrue(facts.failures[0].detail.hasSuffix(" · Pond couldn't send it"), facts.failures[0].detail)
        // What is copied for whoever is helping keeps the exact place and code.
        XCTAssertTrue(facts.text.contains("  Fake (fake.notes), "), facts.text)
        XCTAssertTrue(facts.text.contains("invalid"), facts.text)
    }

    func testEveryReasonAChangeWasNotTakenHasPlainWords() {
        let words = ["conflict", "quota", "needs_update", "invalid", "too_large", "server_error", "something_new"].map(Diagnostics.reason)
        XCTAssertEqual(words[0], "A newer change replaced it")
        XCTAssertEqual(words[1], "The space is full")
        XCTAssertEqual(words[2], "Needs a newer Pond")
        XCTAssertEqual(Set(words[3...]).count, 1, "the rest are the app's or the server's own trouble")
        XCTAssertFalse(words.contains { $0.contains("_") })
    }

    func testAChangeToPondSettingsOrOfAnUnknownMiniAppIsNamedAsWell() {
        XCTAssertEqual(Diagnostics.name(of: "pond.settings", titles: [:]), "Pond settings")
        XCTAssertEqual(Diagnostics.name(of: "daily.posts", titles: ["daily": "Ripple"]), "Ripple")
        XCTAssertEqual(Diagnostics.name(of: "games.scores", titles: ["daily": "Ripple"]), "games.scores")
        XCTAssertEqual(Diagnostics.name(of: "odd", titles: [:]), "odd")
    }
}
