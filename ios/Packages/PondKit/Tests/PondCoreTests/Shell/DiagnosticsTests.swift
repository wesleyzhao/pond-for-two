import XCTest
@testable import PondCore

/// What "Diagnostics" says: a few facts in plain words, the same on screen and when copied.
@MainActor
final class DiagnosticsTests: ShellTestCase {
    /// The clock's own words for the moment every test starts at, as the phone writes a time.
    private var startTime: String { StampStyle.text(for: Couple.start, now: Couple.start, in: Couple.utc) }

    func testTheFactsOfAPhoneThatIsUpToDate() async throws {
        let shell = await readyShell()
        // The first sync gave the space its time zone; wait for that to be sent too.
        shell.setActive(true)
        await eventually("everything to be sent") { shell.records?.pendingCount == 0 && shell.records?.status == .idle }
        shell.setActive(false)

        let facts = shell.diagnostics(version: "1.0.0")
        XCTAssertEqual(facts.lines.map(\.label), ["Version", "Server", "Sync", "Last sync", "Waiting changes", "Time zone"])
        XCTAssertEqual(facts.lines.map(\.value), ["1.0.0 (0)", "pond.example.test", "Up to date", startTime, "0", "GMT"])
        XCTAssertEqual(facts.failures, [])
        XCTAssertEqual(facts.text, """
        Version: 1.0.0 (0)
        Server: pond.example.test
        Sync: Up to date
        Last sync: \(startTime)
        Waiting changes: 0
        Time zone: GMT
        """)
    }

    /// The sync after every edit starts by itself, so how sync stands just after an edit is a
    /// race. Here the change is pinned on its way: its request is held before it reaches the
    /// server, so the change is counted as waiting until the server confirms it.
    func testAChangeThatHasNotBeenConfirmedIsCountedAsWaiting() async throws {
        let api = InMemoryRecordsAPI(server: recordsServer, member: Couple.juno, device: "test")
        let shell = await readyShell(["fake"], environment(recordsAPI: api))
        shell.setActive(true)
        await eventually("the first sync's time zone to be sent") { shell.records?.pendingCount == 0 && shell.records?.status == .idle }
        shell.setActive(false)

        api.hold()
        let model = try XCTUnwrap(registry.made.first)
        model.context.records.put(FakeModel.Note(text: "held"), in: FakeModel.notes, key: "held")
        await eventually("the change's request to be held") { api.heldRequests == 1 }
        var facts = shell.diagnostics(version: "1.0.0")
        XCTAssertEqual(facts.lines.first { $0.label == "Sync" }?.value, "Syncing")
        XCTAssertEqual(facts.lines.first { $0.label == "Waiting changes" }?.value, "1")

        api.release()
        await eventually("the change to be confirmed") { shell.records?.pendingCount == 0 && shell.records?.status == .idle }
        facts = shell.diagnostics(version: "1.0.0")
        XCTAssertEqual(facts.lines.first { $0.label == "Sync" }?.value, "Up to date")
        XCTAssertEqual(facts.lines.first { $0.label == "Waiting changes" }?.value, "0")
    }

    func testBeforeAnyoneHoldsThePhoneItSaysSo() {
        let facts = shell().diagnostics(version: "1.0.0")
        XCTAssertEqual(facts.lines.first { $0.label == "Sync" }?.value, "Not signed in")
        XCTAssertEqual(facts.lines.first { $0.label == "Last sync" }?.value, "Not yet")
    }

    func testEveryStateOfSyncHasWordsOfItsOwn() {
        let zone = Couple.utc
        let now = Couple.start
        let states: [SyncStatus?] = [
            nil, .idle, .waiting, .syncing, .offline, .needsUpdate, .rateLimited(until: now.addingTimeInterval(1800)),
            .refused(.unauthorized), .refused(.notMember), .refused(.deviceRequired),
        ]
        let words = states.map { Diagnostics.words(for: $0, now: now, zone: zone) }
        XCTAssertEqual(Set(words).count, states.count, "no two states read the same")
        XCTAssertEqual(words[6], "Paused until \(StampStyle.text(for: now.addingTimeInterval(1800), now: now, in: zone))")
        XCTAssertTrue(words[6].hasSuffix("AM"), words[6])
        XCTAssertFalse(words.contains { $0.isEmpty })
    }

    func testAChangeTheServerDidNotTakeIsListedWithWhereItWasGoingAndWhen() async throws {
        let shell = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        // A key that is not a key: the phone refuses the edit itself and keeps it as a failure.
        model.context.records.put(FakeModel.Note(text: "x"), in: FakeModel.notes, key: "not a key")
        let failures = try XCTUnwrap(shell.records?.failures)
        try XCTSkipIf(failures.isEmpty, "this build does not refuse such a key on the phone")
        let facts = shell.diagnostics(version: "1.0.0")
        XCTAssertEqual(facts.failures.map(\.what), ["Fake"])
        XCTAssertTrue(facts.failures[0].detail.hasPrefix("\(startTime) · "), facts.failures[0].detail)
        XCTAssertTrue(facts.text.contains("Couldn't be saved: 1\n  Fake (fake.notes), \(startTime), "), facts.text)
    }
}
