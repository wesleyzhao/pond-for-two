import XCTest
@testable import InstaDuckCore
import PondCore

/// Loads that overlap: a poll, a return to the foreground and a pull-to-refresh can all be out
/// at the same moment, and whatever order their answers come back in, the phone must end up
/// showing what the server holds.
@MainActor
final class InstaDuckModelRaceTests: PhoneTestCase {
    private func client() -> any APIClient {
        backend.client(DemoContent.session.baseURL, .member(DemoContent.session.invite, me))
    }

    /// The server holds a list long enough that turning it into a library takes a while, and
    /// the album behind it has shrunk back to `left`: the next ask is answered with the long
    /// list, and every ask after it with the short one.
    private func serveALongListOnce(thenOnly left: [Photo]) async throws {
        let day = PhoneTestCase.start.addingTimeInterval(-400 * 86_400)
        backend.addToAlbum((0..<30_000).map { photo("extra-\($0)", at: day.addingTimeInterval(Double($0) * 540)) })
        _ = try await client().refreshManifest()
        backend.leaveInAlbum(left)
        backend.scansAfterAnswering = true
    }

    /// Starts a load and returns once its long list is being turned into a library.
    private func loadTheLongList(_ model: Phone) async -> Task<Void, Never> {
        let asked = backend.count("manifest")
        let load = Task { await model.fetchUpdates() }
        await eventually("the long list to be answered") { self.backend.count("manifest") == asked + 1 }
        // The main actor is this test's again only once the load waits for its library.
        try? await Task.sleep(nanoseconds: 20_000_000)
        return load
    }

    func testAPhotoListThatArrivesWhileAnEarlierOneIsStillBeingBuiltIsTheOneShown() async throws {
        let model = await ready()
        let demo = model.library.photos
        try await serveALongListOnce(thenOnly: demo + [photo("kept", at: clock.now)])

        let slow = await loadTheLongList(model)
        await model.fetchUpdates()
        XCTAssertNotNil(model.library.photo(for: "kept"))
        await slow.value

        XCTAssertEqual(model.library.photos.count, demo.count + 1, "the list that was built slowly is the older one")
        XCTAssertEqual(model.library.version, store.miniApp(InstaDuck.id).load(.manifest)?.manifest.version, "what is shown is what was kept")
    }

    func testAPhotoListStillBeingBuiltWhenTheSpaceIsLeftIsNotShownAfterwards() async throws {
        let model = await ready(environment(builtIn: nil))
        try await serveALongListOnce(thenOnly: [])

        let slow = await loadTheLongList(model)
        await model.leaveSpace()
        await slow.value
        XCTAssertEqual(model.phase, .welcome)
        XCTAssertTrue(model.library.photos.isEmpty)
    }

    func testAnOutboxSurvivesASwitchOfPersonFollowedByAReplacedInvite() async throws {
        let replacement = Invite("demo.replacement")!
        let model = await ready()
        backend.isDown = true
        let refused = backend.refused
        model.addComment("from the tunnel", on: backend.photos[0])
        await eventually("the comment to be queued") { model.social.pending.count == 1 }
        await eventually("the failed attempt") { self.backend.refused == refused + 2 }
        backend.isDown = false

        model.switchMember()
        backend.invite = replacement
        await model.choose(partner)
        XCTAssertEqual(model.phase, .welcome)
        try await model.join(inviteText: replacement.description)
        await model.choose(me)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(backend.written, ["juno comment from the tunnel"])
    }

    // MARK: Picking the same person again

    /// A like whose request hangs, and the same member picked again while it does.
    private func pickAgainWhileALikeIsOnItsWay(_ model: Phone, _ photo: PhotoKey) async -> Task<Void, Never> {
        backend.stickNextWrite()
        model.setLike(true, photos: [photo])
        await eventually("the like to be on its way") { self.backend.hasStuckWrite }
        model.switchMember()
        let picked = Task { await model.choose(self.me) }
        await eventually("the feed again") { model.phase == .ready && model.social.me == self.me }
        return picked
    }

    func testWhatIsStillOnItsWayWhenTheSamePersonIsPickedAgainIsNotSentASecondTime() async {
        let model = await ready()
        let photo = backend.photos[0]
        let picked = await pickAgainWhileALikeIsOnItsWay(model, photo)

        // Changing their mind must be the last word, also once the hanging request gets through.
        model.setLike(false, photos: [photo])
        await eventually("the unlike on the phone") { !model.social.isLiked([photo]) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        backend.releaseStuckWrite()
        await picked.value
        await eventually("the outbox to drain") { model.social.pending.isEmpty }
        // Long enough for the request that hung to have arrived wherever it was going.
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(backend.written, ["juno like \(photo)", "juno unlike \(photo)"])
        await model.fetchUpdates()
        XCTAssertFalse(model.social.isLiked([photo]))
    }

    func testWhatIsWrittenAfterPickingTheSamePersonAgainIsNotLostWhenTheOlderRequestGetsThrough() async {
        let model = await ready()
        let picked = await pickAgainWhileALikeIsOnItsWay(model, backend.photos[0])
        try? await Task.sleep(nanoseconds: 50_000_000)

        // A comment written in a tunnel waits on disk for its turn.
        backend.isDown = true
        model.addComment("from the tunnel", on: backend.photos[1])
        await eventually("the comment to be queued") { model.social.commentCount(for: [self.backend.photos[1]]) == 1 }
        try? await Task.sleep(nanoseconds: 50_000_000)
        backend.isDown = false
        backend.releaseStuckWrite()
        await picked.value
        try? await Task.sleep(nanoseconds: 50_000_000)

        // The app is closed and opened again: whatever was not sent must still be there to send.
        let relaunched = await ready()
        await eventually("the outbox to drain") { relaunched.social.pending.isEmpty }
        XCTAssertEqual(backend.written.filter { $0 == "juno comment from the tunnel" }.count, 1)
    }

    func testARefreshAForegroundAndAPollAllOutAtOnceEndOnWhatTheServerHolds() async {
        let model = await ready(environment(pollInterval: 0.01))
        backend.addToAlbum([photo("just-added", at: clock.now)])
        backend.like(backend.photos[0], by: partner, at: clock.now)
        backend.isHeld = true
        model.setActive(true)
        async let pulled: Void = model.refresh()
        async let fetched: Void = model.fetchUpdates()
        model.setActive(false)
        model.setActive(true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        backend.isHeld = false
        _ = await (pulled, fetched)
        await severalPolls()
        model.setActive(false)

        XCTAssertEqual(model.phase, .ready)
        XCTAssertNotNil(model.library.photo(for: "just-added"))
        XCTAssertEqual(model.library.version, store.miniApp(InstaDuck.id).load(.manifest)?.manifest.version)
        XCTAssertEqual(model.social.activity().count, 1)
        XCTAssertFalse(model.isLoadingLibrary)
        XCTAssertNil(model.libraryError)
    }
}

/// Many overlapping things in a made-up order, then a look at where it all ended up.
@MainActor
final class InstaDuckModelStormTests: PhoneTestCase {
    func testWhateverOverlapsEveryLikeArrivesAndThePhoneShowsWhatTheServerHolds() async throws {
        for seed in 0..<10 {
            try await storm(seed: seed)
        }
    }

    private func storm(seed: Int) async throws {
        // A phone, a clock and a backend of its own for every order that is tried.
        let backend = ScriptedBackend(now: PhoneTestCase.start, timeZone: PhoneTestCase.utc)
        let clock = AdjustableClock(PhoneTestCase.start)
        let store = Store(directory: directory.appendingPathComponent("storm-\(seed)"))
        try store.save(DemoContent.session, to: .session)
        let model = Phone(environment: PhoneEnvironment(
            store: store, baseURL: DemoContent.session.baseURL, builtInInvite: DemoContent.session.invite,
            api: { url, auth in backend.client(url, auth) },
            now: { clock.now }, timeZone: { PhoneTestCase.utc }, pollInterval: 0.01
        ))
        await model.start()
        XCTAssertEqual(model.phase, .ready)

        var random = SeededRandom("storm-\(seed)")
        let photos = Array(backend.photos.prefix(6))
        var wanted: [MemberID: [PhotoKey: Bool]] = [:]
        var loads: [Task<Void, Never>] = []
        var added = 0
        var rotations = 0

        for _ in 0..<60 {
            let roll = Int(random.unit() * 14)
            switch roll {
            case 0: model.setActive(true)
            case 1: model.setActive(false)
            case 2: loads.append(Task { await model.refresh() })
            case 3: loads.append(Task { await model.fetchUpdates() })
            case 4: loads.append(Task { await model.fetchUpdates(scanningAlbums: true) })
            case 5: backend.isDown.toggle()
            case 6: backend.isHeld.toggle()
            case 7:
                added += 1
                backend.addToAlbum([photo("storm-\(added)", at: clock.now)])
            case 8:
                if model.phase == .ready, let current = model.session?.me {
                    model.switchMember()
                    let next = random.unit() < 0.5 ? current : (current == me ? partner : me)
                    loads.append(Task { await model.choose(next) })
                    // Picking is one tap; the next thing happens after it was taken in.
                    await eventually("the pick") { model.session?.me == next }
                }
            case 9: clock.now = clock.now.addingTimeInterval(random.unit() * 900)
            case 10:
                if model.phase == .ready, let current = model.session?.me {
                    rotations += 1
                    let fresh = Invite("demo.rotated\(rotations)")!
                    backend.invite = fresh
                    backend.isDown = false
                    backend.isHeld = false
                    await model.fetchUpdates()
                    await eventually("seed \(seed) the invite screen") { model.phase == .welcome }
                    try await model.join(inviteText: fresh.description)
                    await model.choose(current)
                    XCTAssertEqual(model.phase, .ready, "seed \(seed) after rotation")
                }
            default:
                if model.phase == .ready, let current = model.session?.me, model.social.me == current {
                    let photo = photos[Int(random.unit() * Double(photos.count))]
                    let on = random.unit() < 0.6
                    model.setLike(on, photos: [photo], tapped: photo)
                    wanted[current, default: [:]][photo] = on
                    // A tap is seen before the next one is made.
                    await eventually("the tap") { model.social.isLiked([photo]) == on }
                }
            }
            if random.unit() < 0.5 { try? await Task.sleep(nanoseconds: UInt64(random.unit() * 8_000_000)) }
        }

        // Calm: everything is reachable, and each member gets the phone once more.
        backend.isDown = false
        backend.isHeld = false
        for load in loads { await load.value }
        model.setActive(false)
        XCTAssertEqual(model.phase, .ready, "seed \(seed)")
        for member in [me, partner] {
            if model.session?.me != member {
                model.switchMember()
                await model.choose(member)
            }
            await model.fetchUpdates(scanningAlbums: true)
            await eventually("seed \(seed): the outbox of \(member)") { model.social.pending.isEmpty }
            await model.fetchUpdates()
            for (photo, on) in wanted[member] ?? [:] {
                XCTAssertEqual(model.social.isLiked([photo]), on, "seed \(seed): \(member) \(photo) on the phone")
                XCTAssertEqual(backend.lastLike(photo, by: member) ?? false, on, "seed \(seed): \(member) \(photo) on the server")
            }
        }
        XCTAssertEqual(model.library.photos.count, backend.photos.count, "seed \(seed)")
        XCTAssertEqual(model.library.version, store.miniApp(InstaDuck.id).load(.manifest)?.manifest.version, "seed \(seed)")
        XCTAssertFalse(model.isLoadingLibrary, "seed \(seed)")
        XCTAssertNil(model.libraryError, "seed \(seed)")
    }
}
