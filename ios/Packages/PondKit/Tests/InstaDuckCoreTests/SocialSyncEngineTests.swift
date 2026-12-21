import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import InstaDuckCore
import PondCore

final class SocialSyncEngineTests: XCTestCase {
    private var directory: URL!
    private var store: Store!
    private let me: MemberID = "m1"

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("InstaDuckSyncTests-\(UUID().uuidString)")
        store = Store(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The real HTTP client over a fake transport, so the engine is tested against real status codes.
    /// Without `now`, time moves one second per reading.
    private func engine(_ transport: FakeTransport, as member: MemberID? = nil, now: (@Sendable () -> Date)? = nil) -> SyncEngine {
        let member = member ?? me
        let session = Session(baseURL: FakeTransport.base, invite: Invite("sp1.s3cret")!, me: member)
        let clock = Clock()
        return SyncEngine(
            me: member, api: HTTPAPIClient(session: session, transport: transport), store: store, now: now ?? { clock.tick() }
        )
    }

    private func comment(_ id: String, on photo: PhotoKey) -> Comment {
        Comment(id: id, photo: photo, author: me, text: "hi", createdAt: Date(timeIntervalSince1970: 1))
    }

    func testSendsTheOutboxOldestFirstThenPullsAndLaterPullsAreIncremental() async throws {
        let transport = FakeTransport { request in
            request.isSocialPull ? .json(#"{"cursor":41,"likes":[{"photo":"z","member":"m2","on":true,"at":1000}]}"#) : .json("{}")
        }
        let engine = engine(transport)
        await engine.enqueue([.setLike(photo: "a", on: true)])
        await engine.enqueue([.putComment(comment("c1", on: "a")), .setSave(photo: "b", on: true)])

        try await engine.sync()
        XCTAssertEqual(transport.calls, ["PUT /v1/likes/a", "PUT /v1/comments/c1", "PUT /v1/saves/b", "GET /v1/social?since=0"])
        let state = await engine.state
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.cursor, 41)
        XCTAssertEqual(state.likers(of: ["z"]), ["m2"])

        try await engine.sync()
        XCTAssertEqual(transport.calls.last, "GET /v1/social?since=41")
        XCTAssertEqual(transport.calls.count, 5)
    }

    func testLikeThenUnlikeBeforeASyncSendsNothing() async throws {
        let transport = FakeTransport { request in request.isSocialPull ? .json(#"{"cursor":3}"#) : .json("{}") }
        let engine = engine(transport)
        await engine.enqueue([.setLike(photo: "a", on: true)])
        await engine.enqueue([.setLike(photo: "a", on: false)])
        try await engine.sync()
        XCTAssertEqual(transport.calls, ["GET /v1/social?since=0"])
    }

    func testServerErrorStopsTheFlushKeepsTheRestQueuedAndStillPulls() async throws {
        let transport = FakeTransport { request in
            if request.isSocialPull {
                return .json(#"{"cursor":5,"likes":[{"photo":"z","member":"m2","on":true,"at":1000},{"photo":"a","member":"m1","on":true,"at":2000}]}"#)
            }
            return request.url.path == "/v1/saves/b" ? .failure(503, code: "unavailable", message: "Later.") : .json("{}")
        }
        let engine = engine(transport)
        await engine.enqueue([.setLike(photo: "a", on: true), .setSave(photo: "b", on: true), .setLike(photo: "c", on: true)])

        await assertThrows(.server(status: 503, code: "unavailable", message: "Later.")) { try await engine.sync() }
        XCTAssertEqual(transport.calls, ["PUT /v1/likes/a", "PUT /v1/saves/b", "GET /v1/social?since=0"])
        var state = await engine.state
        XCTAssertEqual(state.pending.map(\.action), [.setSave(photo: "b", on: true), .setLike(photo: "c", on: true)])
        XCTAssertTrue(state.isSaved(["b"]) && state.isLiked(["c"]) && state.isLiked(["a"]), "nothing the member did disappears")
        XCTAssertEqual(state.likers(of: ["z"]), ["m2"], "a stuck write does not hide the other member's activity")

        // After a relaunch, once the server has recovered, the rest goes out in order.
        let healthy = FakeTransport { request in request.isSocialPull ? .json(#"{"cursor":9}"#) : .json("{}") }
        let resumed = self.engine(healthy)
        try await resumed.sync()
        XCTAssertEqual(healthy.calls, ["PUT /v1/saves/b", "PUT /v1/likes/c", "GET /v1/social?since=0"])
        state = await resumed.state
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testOfflineAndRateLimitedWritesStayQueued() async throws {
        for failure in ["offline", "429"] {
            try? FileManager.default.removeItem(at: directory)
            let transport = FakeTransport { request in
                if request.isSocialPull { return .json(#"{"cursor":1}"#) }
                if failure == "offline" { throw URLError(.notConnectedToInternet) }
                return .failure(429)
            }
            let engine = engine(transport)
            await engine.enqueue([.setLike(photo: "a", on: true), .setLike(photo: "b", on: true)])
            do {
                try await engine.sync()
                XCTFail("\(failure): sync should report the failure")
            } catch {}
            XCTAssertEqual(transport.calls, ["PUT /v1/likes/a", "GET /v1/social?since=0"], failure)
            let pending = await engine.state.pending
            XCTAssertEqual(pending.map(\.action), [.setLike(photo: "a", on: true), .setLike(photo: "b", on: true)], failure)
        }
    }

    func testRejectedWriteIsDroppedSoItCannotWedgeTheQueue() async throws {
        let transport = FakeTransport { request in
            if request.isSocialPull { return .json(#"{"cursor":2,"likes":[{"photo":"a","member":"m1","on":true,"at":2000}]}"#) }
            switch request.url.path {
            case "/v1/comments/c1": return .failure(400, code: "invalid", message: "Text is required.")
            case "/v1/comments/gone/like": return .failure(404)
            default: return .json("{}")
            }
        }
        let engine = engine(transport)
        await engine.enqueue([.putComment(comment("c1", on: "a")), .setCommentLike(comment: "gone", on: true), .setLike(photo: "a", on: true)])
        let optimistic = await engine.state
        XCTAssertEqual(optimistic.commentCount(for: ["a"]), 1)

        try await engine.sync()
        XCTAssertEqual(transport.calls, ["PUT /v1/comments/c1", "PUT /v1/comments/gone/like", "PUT /v1/likes/a", "GET /v1/social?since=0"])
        let state = await engine.state
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.commentCount(for: ["a"]), 0, "a refused comment stops being shown")
        XCTAssertFalse(state.isCommentLiked("gone"))
        XCTAssertTrue(state.isLiked(["a"]))
    }

    func testBadInviteKeepsTheOutboxBecauseTheWritesThemselvesMayBeFine() async throws {
        let transport = FakeTransport { _ in .failure(401) }
        let engine = engine(transport)
        await engine.enqueue([.setLike(photo: "a", on: true)])
        await assertThrows(.unauthorized) { try await engine.sync() }
        let pending = await engine.state.pending
        XCTAssertEqual(pending.count, 1)
    }

    func testSyncCalledWhileOneIsRunningJoinsItInsteadOfStartingAnother() async throws {
        let gate = Gate()
        let transport = FakeTransport { request in
            if request.isSocialPull { await gate.pass() }
            return request.isSocialPull ? .json(#"{"cursor":1}"#) : .json("{}")
        }
        let engine = engine(transport)
        await engine.enqueue([.setLike(photo: "a", on: true)])

        let first = Task { try await engine.sync() }
        await gate.firstArrival()
        let joiners = (0..<3).map { _ in Task { try await engine.sync() } }
        // Give the joiners time to reach the engine before the running sync is allowed to finish.
        try await Task.sleep(nanoseconds: 200_000_000)
        await gate.open()
        try await first.value
        for joiner in joiners { try await joiner.value }
        XCTAssertEqual(transport.calls, ["PUT /v1/likes/a", "GET /v1/social?since=0"])

        try await engine.sync()
        XCTAssertEqual(transport.calls.count, 3, "once a sync has finished the next call starts a new one")
    }

    func testJoinersShareTheFailureOfTheSyncTheyJoined() async throws {
        let gate = Gate()
        let transport = FakeTransport { _ in
            await gate.pass()
            return .failure(500, code: "internal", message: "Boom.")
        }
        let engine = engine(transport)
        let first = Task { try await engine.sync() }
        await gate.firstArrival()
        let joiner = Task { try await engine.sync() }
        try await Task.sleep(nanoseconds: 200_000_000)
        await gate.open()
        await assertThrows(.server(status: 500, code: "internal", message: "Boom.")) { try await first.value }
        await assertThrows(.server(status: 500, code: "internal", message: "Boom.")) { try await joiner.value }
        XCTAssertEqual(transport.calls.count, 1)
    }

    func testUnlikeTappedWhileTheLikeIsInFlightIsSentAfterIt() async throws {
        let gate = Gate()
        let transport = FakeTransport { request in
            if request.method == "PUT" { await gate.pass() }
            return request.isSocialPull ? .json(#"{"cursor":2}"#) : .json("{}")
        }
        let engine = engine(transport)
        await engine.enqueue([.setLike(photo: "a", on: true)])
        let syncing = Task { try await engine.sync() }
        await gate.firstArrival()

        let optimistic = await engine.enqueue([.setLike(photo: "a", on: false)])
        XCTAssertFalse(optimistic.isLiked(["a"]))
        await gate.open()
        try await syncing.value

        XCTAssertEqual(transport.calls, ["PUT /v1/likes/a", "DELETE /v1/likes/a", "GET /v1/social?since=0"])
        let state = await engine.state
        XCTAssertFalse(state.isLiked(["a"]))
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testActionTakenWhileThePullIsInFlightIsSentBeforeSyncReturns() async throws {
        let gate = Gate()
        let transport = FakeTransport { request in
            if request.isSocialPull { await gate.pass() }
            return request.isSocialPull ? .json(#"{"cursor":2}"#) : .json("{}")
        }
        let engine = engine(transport)
        let syncing = Task { try await engine.sync() }
        await gate.firstArrival()
        await engine.enqueue([.setLike(photo: "a", on: true)])
        await gate.open()
        try await syncing.value

        XCTAssertEqual(transport.calls, ["GET /v1/social?since=0", "PUT /v1/likes/a"])
        let state = await engine.state
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertTrue(state.isLiked(["a"]))
    }

    func testOutboxSurvivesBeingKilledMidFlushAndTheNextLaunchPullsEverything() async throws {
        // First launch: one write lands, the app dies while the second is in flight.
        let gate = Gate()
        let dying = FakeTransport { request in
            if request.url.path == "/v1/comments/c1" { await gate.pass() }
            return request.isSocialPull ? .json(#"{"cursor":50}"#) : .json("{}")
        }
        var first: SyncEngine? = engine(dying)
        await first?.enqueue([.setLike(photo: "a", on: true), .putComment(comment("c1", on: "a")), .setCaption(photo: "a", text: "us")])
        let killed = Task { [first] in try await first?.sync() }
        await gate.firstArrival()
        first = nil

        // Second launch reads only what reached the disk.
        let onDisk = try XCTUnwrap(store.load(.socialState(of: me)))
        XCTAssertEqual(onDisk.pending.map(\.action), [.putComment(comment("c1", on: "a")), .setCaption(photo: "a", text: "us")])
        XCTAssertEqual(onDisk.pending.map(\.delivery), [.attempted, .queued])
        XCTAssertTrue(onDisk.isLiked(["a"]))

        let relaunched = FakeTransport { request in
            request.isSocialPull ? .json(#"{"cursor":60,"likes":[{"photo":"a","member":"m1","on":true,"at":1000}]}"#) : .json("{}")
        }
        let second = engine(relaunched)
        let restored = await second.state
        XCTAssertEqual(restored, onDisk)
        try await second.sync()
        XCTAssertEqual(relaunched.calls, ["PUT /v1/comments/c1", "PUT /v1/captions/a", "GET /v1/social?since=0"],
                       "the in-flight write is repeated and the first pull after launch is a full one")
        let state = await second.state
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.cursor, 60)
        XCTAssertEqual(state.likers(of: ["a"]), [me])
        XCTAssertEqual(store.load(.socialState(of: me)), state)

        await gate.open()
        _ = try? await killed.value
    }

    // MARK: One state per member

    func testEveryMemberKeepsTheirOwnUnsentWorkOnThisPhone() async throws {
        let healthy: FakeTransport.Handler = { request in request.isSocialPull ? .json(#"{"cursor":3}"#) : .json("{}") }
        // m1 likes a photo with no connection, then hands the phone over.
        let mine = engine(FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        await mine.enqueue([.setLike(photo: "a", on: true), .putComment(comment("c1", on: "a"))])
        _ = try? await mine.sync()

        let partnerTransport = FakeTransport(healthy)
        let partner = engine(partnerTransport, as: "m2")
        let fresh = await partner.state
        XCTAssertEqual(fresh, SocialState(me: "m2"), "nobody starts from what someone else did")
        await partner.enqueue([.setSave(photo: "b", on: true)])
        try await partner.sync()
        XCTAssertEqual(partnerTransport.calls, ["PUT /v1/saves/b", "GET /v1/social?since=0"], "and nobody sends it either")

        // Back with m1, whose outbox was not touched by anything m2 did.
        let backTransport = FakeTransport(healthy)
        let back = engine(backTransport)
        let restored = await back.state
        XCTAssertEqual(restored.pending.map(\.action), [.setLike(photo: "a", on: true), .putComment(comment("c1", on: "a"))])
        try await back.sync()
        XCTAssertEqual(backTransport.calls, ["PUT /v1/likes/a", "PUT /v1/comments/c1", "GET /v1/social?since=0"])
        XCTAssertEqual(backTransport.requests.first?.headers["X-Member"], "m1")
        let partnerOnDisk = await partner.state
        XCTAssertEqual(store.load(.socialState(of: "m2")), partnerOnDisk, "m2's own file is still theirs")
    }

    func testStateSavedByAnEarlierBuildMovesToItsOwnersFile() async throws {
        // Earlier builds kept a single file for whoever held the phone last.
        var old = SocialState(me: "m2")
        old.enqueue(PendingMutation(id: UUID(), createdAt: Date(timeIntervalSince1970: 1), .setLike(photo: "a", on: true)))
        try store.save(old, to: .socialState)

        let someoneElse = engine(FakeTransport { _ in .json(#"{"cursor":0}"#) })
        let state = await someoneElse.state
        XCTAssertEqual(state, SocialState(me: me), "a state saved for another member is not reused")
        XCTAssertEqual(store.load(.socialState), old, "and stays for its owner")

        let transport = FakeTransport { request in request.isSocialPull ? .json(#"{"cursor":2}"#) : .json("{}") }
        let owner = engine(transport, as: "m2")
        let adopted = await owner.state
        XCTAssertEqual(adopted, old)
        XCTAssertNil(store.load(.socialState), "moved, not copied: the old file can never come back with stale work")
        XCTAssertEqual(store.load(.socialState(of: "m2")), old)
        try await owner.sync()
        XCTAssertEqual(transport.calls, ["PUT /v1/likes/a", "GET /v1/social?since=0"])
    }

    func testMemberIDsCannotNameAFileOutsideTheStore() async throws {
        let odd: MemberID = "../../m 1/x"
        let engine = engine(FakeTransport { _ in throw URLError(.notConnectedToInternet) }, as: odd)
        await engine.enqueue([.setLike(photo: "a", on: true)])
        XCTAssertEqual(store.load(.socialState(of: odd))?.pending.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["social-..%2F..%2Fm%201%2Fx.json"])
    }

    func testForgettingRemovesEveryMembersStateAndNothingElse() async throws {
        let offline = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        for member in ["m1", "m2"] as [MemberID] {
            await engine(offline, as: member).enqueue([.setLike(photo: "a", on: true)])
        }
        try store.save(SocialState(me: "m3"), to: .socialState)
        try Data("nope".utf8).write(to: directory.appendingPathComponent("social-m4.json"))
        XCTAssertNil(store.load(.socialState(of: "m4")), "unreadable, so moved aside")
        try store.save(Store.Settings(), to: .settings)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 5)

        try store.removeSocialStates()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["settings.json"])
        try Store(directory: directory.appendingPathComponent("never-created")).removeSocialStates()
    }

    // MARK: Full pulls

    /// Like the real server: it never answers with a cursor below the one it was asked about, so a
    /// phone that is ahead of a sequence that started again hears nothing new.
    private func restartableServer(_ restarted: Locked<Bool>) -> FakeTransport {
        FakeTransport { request in
            guard request.isSocialPull, let since = request.since else { return .json("{}") }
            if !restarted.value {
                return since == 0
                    ? .json(#"{"cursor":40,"likes":[{"photo":"old","member":"m2","on":true,"at":1000}]}"#)
                    : .json(#"{"cursor":\#(max(since, 40))}"#)
            }
            return since == 0
                ? .json(#"{"cursor":1,"likes":[{"photo":"new","member":"m2","on":true,"at":2000}]}"#)
                : .json(#"{"cursor":\#(max(since, 1))}"#)
        }
    }

    func testPullingEverythingRepairsAPhoneThatIsAheadOfASequenceThatStartedAgain() async throws {
        let restarted = Locked(false)
        let transport = restartableServer(restarted)
        let engine = engine(transport)
        try await engine.sync()

        // A new database behind the same address: the partner's new like has seq 1, we hold 40.
        restarted.value = true
        try await engine.sync()
        var state = await engine.state
        XCTAssertEqual(state.cursor, 40)
        XCTAssertEqual(state.likers(of: ["new"]), [], "an incremental pull cannot see it")

        await engine.pullEverythingNext()
        try await engine.sync()
        XCTAssertEqual(transport.calls, ["GET /v1/social?since=0", "GET /v1/social?since=40", "GET /v1/social?since=0"])
        state = await engine.state
        XCTAssertEqual(state.cursor, 1, "the cursor follows the server, backwards too")
        XCTAssertEqual(state.likers(of: ["new"]), ["m2"])
        XCTAssertEqual(state.likers(of: ["old"]), [], "what the server no longer has is gone")

        try await engine.sync()
        XCTAssertEqual(transport.calls.last, "GET /v1/social?since=1", "one full pull, then incremental again")
    }

    func testACursorBehindOursMakesTheSameSyncPullEverything() async throws {
        // A server that reports its real head shows that its sequence started again.
        let restarted = Locked(false)
        let transport = FakeTransport { request in
            guard request.isSocialPull, let since = request.since else { return .json("{}") }
            if !restarted.value { return .json(#"{"cursor":40,"likes":[{"photo":"old","member":"m2","on":true,"at":1000}]}"#) }
            return since == 0 ? .json(#"{"cursor":1,"likes":[{"photo":"new","member":"m2","on":true,"at":2000}]}"#) : .json(#"{"cursor":1}"#)
        }
        let engine = engine(transport)
        try await engine.sync()
        restarted.value = true
        try await engine.sync()
        XCTAssertEqual(transport.calls, ["GET /v1/social?since=0", "GET /v1/social?since=40", "GET /v1/social?since=0"])
        let state = await engine.state
        XCTAssertEqual(state.cursor, 1)
        XCTAssertEqual(state.likers(of: ["new"]), ["m2"])
        XCTAssertEqual(state.likers(of: ["old"]), [])
    }

    func testFullPullAskedForWhileAnIncrementalOneIsInFlightHappensBeforeTheSyncEnds() async throws {
        let gate = Gate()
        let transport = FakeTransport { request in
            if request.since == 5 { await gate.pass() }
            return request.isSocialPull ? .json(#"{"cursor":5}"#) : .json("{}")
        }
        let engine = engine(transport)
        try await engine.sync()
        let syncing = Task { try await engine.sync() }
        await gate.firstArrival()
        await engine.pullEverythingNext()
        await gate.open()
        try await syncing.value
        XCTAssertEqual(transport.calls, ["GET /v1/social?since=0", "GET /v1/social?since=5", "GET /v1/social?since=0"])

        try await engine.sync()
        XCTAssertEqual(transport.calls.last, "GET /v1/social?since=5")
    }

    func testFullPullAskedForWhileAnotherFullOneIsInFlightIsMadeAfterIt() async throws {
        // The one in flight may have been answered before whatever the new one is meant to repair.
        let gate = Gate()
        let restarted = Locked(false)
        let transport = FakeTransport { request in
            guard request.isSocialPull else { return .json("{}") }
            let answer: HTTPResponse = restarted.value
                ? .json(#"{"cursor":1,"likes":[{"photo":"new","member":"m2","on":true,"at":2000}]}"#)
                : .json(#"{"cursor":40,"likes":[{"photo":"old","member":"m2","on":true,"at":1000}]}"#)
            await gate.pass()
            return answer
        }
        let engine = engine(transport)
        let launching = Task { try await engine.sync() }
        await gate.firstArrival()
        restarted.value = true
        await engine.pullEverythingNext()
        await gate.open()
        try await launching.value
        XCTAssertEqual(transport.calls, ["GET /v1/social?since=0", "GET /v1/social?since=0"])
        let state = await engine.state
        XCTAssertEqual(state.cursor, 1)
        XCTAssertEqual(state.likers(of: ["new"]), ["m2"])
        XCTAssertEqual(state.likers(of: ["old"]), [])

        try await engine.sync()
        XCTAssertEqual(transport.calls.last, "GET /v1/social?since=1")
    }

    func testFullPullThatFailsIsStillOwed() async throws {
        let failing = Locked(false)
        let transport = FakeTransport { request in
            failing.value ? .failure(503, code: "unavailable", message: "Later.") : .json(#"{"cursor":7}"#)
        }
        let engine = engine(transport)
        try await engine.sync()
        await engine.pullEverythingNext()
        failing.value = true
        await assertThrows(.server(status: 503, code: "unavailable", message: "Later.")) { try await engine.sync() }
        failing.value = false
        try await engine.sync()
        try await engine.sync()
        XCTAssertEqual(transport.calls, [
            "GET /v1/social?since=0", "GET /v1/social?since=0", "GET /v1/social?since=0", "GET /v1/social?since=7",
        ])
    }

    // MARK: Answers that are not about the write

    func testAnErrorPageFromTheHostKeepsTheOutbox() async throws {
        for status in [404, 403, 400, 413] {
            try? FileManager.default.removeItem(at: directory)
            // A bad deploy: every path gets the host's own page.
            let down = FakeTransport { _ in .hostPage(status) }
            let engine = engine(down)
            await engine.enqueue([.setLike(photo: "a", on: true), .putComment(comment("c1", on: "a"))])
            await assertThrows(.server(status: status, code: "", message: "")) { try await engine.sync() }
            let state = await engine.state
            XCTAssertEqual(state.pending.count, 2, "\(status): nothing the member did is thrown away")
            XCTAssertTrue(state.isLiked(["a"]), "\(status)")
            XCTAssertEqual(state.commentCount(for: ["a"]), 1, "\(status)")

            // The deploy is fixed; the next launch sends everything.
            let healthy = FakeTransport { request in request.isSocialPull ? .json(#"{"cursor":2}"#) : .json("{}") }
            let resumed = self.engine(healthy)
            try await resumed.sync()
            XCTAssertEqual(healthy.calls, ["PUT /v1/likes/a", "PUT /v1/comments/c1", "GET /v1/social?since=0"], "\(status)")
        }
    }

    func testNoSuchRouteKeepsTheWriteWhileNoSuchCommentStillDropsIt() async throws {
        let noRoute = APIError.server(status: 404, code: "no_route", message: "no route for PUT /v1/likes/a")
        let transport = FakeTransport { request in
            if request.isSocialPull { return .json(#"{"cursor":2}"#) }
            return request.url.path == "/v1/likes/a"
                ? .failure(404, code: "no_route", message: "no route for PUT /v1/likes/a")
                : .failure(404, code: "not_found", message: "no such comment")
        }
        let engine = engine(transport)
        await engine.enqueue([.setCommentLike(comment: "gone", on: true), .setLike(photo: "a", on: true), .setSave(photo: "b", on: true)])
        await assertThrows(noRoute) { try await engine.sync() }
        XCTAssertEqual(transport.calls, ["PUT /v1/comments/gone/like", "PUT /v1/likes/a", "GET /v1/social?since=0"])
        let state = await engine.state
        XCTAssertEqual(state.pending.map(\.action), [.setLike(photo: "a", on: true), .setSave(photo: "b", on: true)])
        XCTAssertFalse(state.isCommentLiked("gone"))
    }

    // MARK: Captions

    func testACaptionSaysHowLongAgoItWasWrittenAndGivesWayToANewerOne() async throws {
        let clock = Locked(Date(timeIntervalSince1970: 36_000))
        // Written at ten with no connection.
        let offline = engine(FakeTransport { _ in throw URLError(.notConnectedToInternet) }, now: { clock.value })
        await offline.enqueue([.setCaption(photo: "a", text: "mine")])
        _ = try? await offline.sync()

        // Delivered at two. At noon the partner wrote their own, which the server keeps.
        clock.value += 4 * 3600
        let transport = FakeTransport { request in
            request.isSocialPull
                ? .json(#"{"cursor":9,"captions":[{"photo":"a","text":"theirs"}]}"#)
                : .failure(409, code: "conflict", message: "a newer caption is already there")
        }
        let online = engine(transport, now: { clock.value })
        let optimistic = await online.state
        XCTAssertEqual(optimistic.caption(for: ["a"]), "mine")
        try await online.sync()
        XCTAssertEqual(transport.calls, ["PUT /v1/captions/a", "GET /v1/social?since=0"])
        XCTAssertEqual(try transport.requests[0].jsonBody(), ["text": "mine", "age": 14_400_000])
        let state = await online.state
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.caption(for: ["a"]), "theirs")
    }

    func testARetriedCaptionKeepsCountingFromWhenItWasWritten() async throws {
        let clock = Locked(Date(timeIntervalSince1970: 1000))
        let reachable = Locked(false)
        let transport = FakeTransport { request in
            if request.isSocialPull { return .json(#"{"cursor":1}"#) }
            // The first PUT may well have reached the server: only its answer is lost.
            if !reachable.value { throw URLError(.timedOut) }
            return .json("{}")
        }
        let engine = engine(transport, now: { clock.value })
        await engine.enqueue([.setCaption(photo: "a", text: "mine")])
        clock.value += 2
        _ = try? await engine.sync()
        clock.value += 20
        reachable.value = true
        try await engine.sync()
        let ages = try transport.requests.filter { $0.method == "PUT" }.map { try $0.jsonBody()["age"] as? Int }
        XCTAssertEqual(ages, [2000, 22_000])

        // A phone whose clock was set back never claims a caption from the future.
        clock.value -= 3600
        await engine.enqueue([.setCaption(photo: "a", text: "again")])
        clock.value -= 3600
        try await engine.sync()
        XCTAssertEqual(try transport.requests.last { $0.method == "PUT" }?.jsonBody()["age"] as? Int, 0)
    }

    func testPublishesEveryNewStateAndStampsMutationsWithTheClock() async throws {
        let transport = FakeTransport { request in
            request.isSocialPull ? .json(#"{"cursor":8,"likes":[{"photo":"z","member":"m2","on":true,"at":1000}]}"#) : .json("{}")
        }
        let engine = engine(transport)
        var states = engine.states.makeAsyncIterator()
        let initial = await states.next()
        XCTAssertEqual(initial, SocialState(me: me))

        await engine.enqueue([.setLike(photo: "a", on: true), .setSave(photo: "b", on: true)])
        let optimistic = await states.next()
        XCTAssertEqual(optimistic?.isLiked(["a"]), true)
        XCTAssertEqual(optimistic?.pending.map(\.createdAt), [Date(timeIntervalSince1970: 1), Date(timeIntervalSince1970: 2)])

        try await engine.sync()
        let synced = await states.next()
        XCTAssertEqual(synced?.likers(of: ["z"]), ["m2"])
        XCTAssertEqual(synced?.pending, [])
        let current = await engine.state
        XCTAssertEqual(synced, current)
    }
}

/// A clock that moves one second per reading, so mutations get distinct, ordered timestamps.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval = 0

    func tick() -> Date {
        lock.lock()
        defer { lock.unlock() }
        seconds += 1
        return Date(timeIntervalSince1970: seconds)
    }
}
