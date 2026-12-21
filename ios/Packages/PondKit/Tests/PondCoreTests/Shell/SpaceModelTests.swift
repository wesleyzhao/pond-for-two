import XCTest
@testable import PondCore

/// Getting into a space and staying in it, with no mini app anywhere: launching, invites, the
/// question who is holding the phone, and what survives when the app is closed.
@MainActor
final class SpaceModelTests: ShellTestCase {
    private let replacement = Invite("demo.replacement")!

    // MARK: Launch

    func testFirstLaunchAsksWhoIsHoldingThePhoneThenOpensTheSpace() async {
        let model = SpaceModel(environment: environment())
        await model.start()
        guard case .choosingMember(let space) = model.phase else { return XCTFail("phase is \(model.phase)") }
        XCTAssertEqual(space.members.map(\.id), [Couple.juno, Couple.miles])

        await model.choose(Couple.juno)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.me?.id, Couple.juno)
        XCTAssertEqual(model.partner?.id, Couple.miles)
        XCTAssertEqual(model.member(Couple.miles)?.name, "Miles")
        XCTAssertEqual(model.inviteCode, Couple.invite.description)
        XCTAssertEqual(store.load(.session), Couple.session)
    }

    func testRelaunchSkipsOnboardingAndNamesTheMembersOffline() async {
        _ = await readySpace()
        backend.isDown = true
        let offline = SpaceModel(environment: environment())
        await offline.start()
        XCTAssertEqual(offline.phase, .ready)
        XCTAssertEqual(offline.space, Couple.space, "the cached space names the members offline")
    }

    func testFirstLaunchOfflineIsUnreachableAndCanBeRetried() async {
        backend.isDown = true
        let model = SpaceModel(environment: environment())
        await model.start()
        XCTAssertEqual(model.phase, .unreachable)
        await model.retryLaunch()
        XCTAssertEqual(model.phase, .unreachable)

        backend.isDown = false
        await model.retryLaunch()
        guard case .choosingMember = model.phase else { return XCTFail("phase is \(model.phase)") }
    }

    func testJoiningRejectsMalformedInvites() async {
        let model = SpaceModel(environment: environment(builtIn: nil))
        await model.start()
        XCTAssertEqual(model.phase, .welcome)
        do {
            try await model.join(inviteText: "not an invite")
            XCTFail("expected a malformed invite error")
        } catch {
            XCTAssertEqual(error as? SpaceModel.JoinError, .malformedInvite)
        }
        try? await model.join(inviteText: "  https://instaduck.app/join/\(Couple.invite)  ")
        guard case .choosingMember = model.phase else { return XCTFail("phase is \(model.phase)") }
    }

    func testAnInviteTheServerDoesNotKnowAndAServerThatCannotBeReachedAreToldApart() async {
        let model = SpaceModel(environment: environment(builtIn: nil))
        await model.start()
        do {
            try await model.join(inviteText: "nobody.knowsthis")
            XCTFail("expected an unknown invite error")
        } catch {
            XCTAssertEqual(error as? SpaceModel.JoinError, .unknownInvite)
        }
        backend.isDown = true
        do {
            try await model.join(inviteText: Couple.invite.description)
            XCTFail("expected an offline error")
        } catch {
            XCTAssertEqual(error as? SpaceModel.JoinError, .offline)
        }
        XCTAssertEqual(model.phase, .welcome)
    }

    // MARK: An invite the server no longer accepts

    func testABuiltInInviteTheServerRejectsLeadsToTheInviteScreen() async throws {
        backend.invite = replacement
        let model = SpaceModel(environment: environment())
        await model.start()
        XCTAssertEqual(model.phase, .welcome)

        try await model.join(inviteText: replacement.description)
        guard case .choosingMember = model.phase else { return XCTFail("phase is \(model.phase)") }
    }

    // MARK: Someone whose space this is not

    func testTheQuestionWhoHoldsThePhoneCanBeLeftForAnotherInviteAndComeBackTo() async throws {
        let model = SpaceModel(environment: environment())
        await model.start()
        guard case .choosingMember(let builtIn) = model.phase else { return XCTFail("phase is \(model.phase)") }

        model.useAnotherSpace()
        XCTAssertEqual(model.phase, .welcome)
        XCTAssertFalse(model.inviteStoppedWorking, "nothing stopped working; someone asked for this")
        XCTAssertEqual(model.spaceSetAside, builtIn)

        model.returnToSpaceSetAside()
        XCTAssertEqual(model.phase, .choosingMember(builtIn))
        XCTAssertNil(model.spaceSetAside)
        await model.choose(Couple.juno)
        XCTAssertEqual(model.phase, .ready)
    }

    func testAnotherInviteTypedAfterLeavingTheQuestionOpensThatSpace() async throws {
        let model = SpaceModel(environment: environment())
        await model.start()
        model.useAnotherSpace()

        // The other couple's space, on the same server.
        var theirs = backend.space
        theirs.name = "Robin & Sam"
        backend.space = theirs
        backend.invite = replacement
        try await model.join(inviteText: replacement.description)
        XCTAssertEqual(model.phase, .choosingMember(theirs))
        XCTAssertNil(model.spaceSetAside, "there is no going back to a space that was not theirs")
        await model.choose(theirs.members[0].id)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(store.load(.session)?.invite, replacement)
    }

    func testAPhoneThatLeftASwitchOfPersonForTheWelcomeScreenStillAsksAfterARelaunch() async {
        let model = await readySpace()
        model.switchMember()
        model.useAnotherSpace()
        XCTAssertEqual(model.phase, .welcome)

        // The invite a build without one came with is only in the pending join: it must still be there.
        let relaunched = SpaceModel(environment: environment(builtIn: nil))
        await relaunched.start()
        guard case .choosingMember = relaunched.phase else { return XCTFail("phase is \(relaunched.phase)") }
    }

    func testSwitchingMemberKeepsTheSpaceAndForgetsTheSession() async {
        let model = await readySpace()
        model.switchMember()
        guard case .choosingMember = model.phase else { return XCTFail("phase is \(model.phase)") }
        XCTAssertNil(store.load(.session))
        XCTAssertNil(model.session)
        await model.choose(Couple.miles)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.session?.me, Couple.miles)
    }

    func testSwitchPersonSurvivesTheAppBeingClosedEvenOffline() async {
        let model = await readySpace()
        model.switchMember()

        backend.isDown = true
        for builtIn in [Couple.invite, nil] {
            let relaunched = SpaceModel(environment: environment(builtIn: builtIn))
            await relaunched.start()
            guard case .choosingMember(let space) = relaunched.phase else { return XCTFail("phase is \(relaunched.phase)") }
            XCTAssertEqual(space.id, backend.space.id)
        }

        let relaunched = SpaceModel(environment: environment(builtIn: nil))
        await relaunched.start()
        await relaunched.choose(Couple.miles)
        XCTAssertEqual(relaunched.phase, .ready)
        XCTAssertEqual(relaunched.session?.me, Couple.miles)
    }

    // MARK: Closing the app on "who is holding this phone?"

    func testANewSpaceIsNotLostWhenTheAppIsClosedBeforeAnyoneIsPicked() async throws {
        let fresh = Invite("fresh.secret")!
        let space = Space(id: fresh.spaceID, name: "Just made", handle: "justmade", members: backend.space.members)
        backend.created = CreatedSpace(space: space, invite: fresh)

        let model = SpaceModel(environment: environment(builtIn: nil))
        await model.start()
        XCTAssertEqual(model.phase, .welcome)
        try await model.createSpace(SpaceDraft(name: "Just made", memberNames: ["Juno", "Miles"], albumURLs: ["https://photos.app.goo.gl/x"]))
        XCTAssertEqual(model.phase, .choosingMember(space))

        // The app is closed, and nothing else on the phone has the invite.
        let relaunched = SpaceModel(environment: environment(builtIn: nil))
        await relaunched.start()
        XCTAssertEqual(relaunched.phase, .choosingMember(space))
        await relaunched.choose(Couple.juno)
        XCTAssertEqual(relaunched.phase, .ready)
        XCTAssertEqual(store.load(.session)?.invite, fresh)
        XCTAssertNil(store.load(.pendingJoin), "once someone is picked the session holds the invite")
    }

    func testACodeThatWasTypedIsNotLostEither() async throws {
        let model = SpaceModel(environment: environment(builtIn: nil))
        await model.start()
        try await model.join(inviteText: Couple.invite.description)

        let relaunched = SpaceModel(environment: environment(builtIn: nil))
        await relaunched.start()
        guard case .choosingMember = relaunched.phase else { return XCTFail("phase is \(relaunched.phase)") }
        await relaunched.choose(Couple.juno)
        XCTAssertEqual(relaunched.phase, .ready)
    }

    // MARK: Starting a space

    func testASpaceIsStartedFromThreeNamesAndNoAlbum() async throws {
        let fresh = Invite("fresh.secret")!
        let members = [Member(id: "a", name: "Sam", handle: "sam"), Member(id: "b", name: "Alex", handle: "alex")]
        let space = Space(id: fresh.spaceID, name: "Sam & Alex", handle: "samalex", members: members)
        backend.created = CreatedSpace(space: space, invite: fresh)

        let model = SpaceModel(environment: environment(builtIn: nil))
        await model.start()
        try await model.createSpace(SpaceDraft(name: "Sam & Alex", memberNames: ["Sam", "Alex"]))
        XCTAssertEqual(backend.drafts.map(\.albumURLs), [[]], "no album is asked for, and none is sent")
        XCTAssertEqual(backend.drafts.map(\.memberNames), [["Sam", "Alex"]])
        XCTAssertEqual(model.phase, .choosingMember(space))

        // Both people have a name from the start, so either can be picked on this phone.
        await model.choose("a")
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.me?.name, "Sam")
        XCTAssertEqual(model.partner?.name, "Alex")
        XCTAssertEqual(model.inviteCode, fresh.description, "the code the partner joins with")
    }

    func testAnEmptyAlbumListIsStillSentBecauseTheServerExpectsTheField() throws {
        let body = try JSONEncoder().encode(SpaceDraft(name: "Sam & Alex", memberNames: ["Sam", "Alex"]))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(sent["albumUrls"] as? [String], [])
        XCTAssertEqual(sent["name"] as? String, "Sam & Alex")
        XCTAssertEqual((sent["members"] as? [[String: String]])?.map { $0["name"] }, ["Sam", "Alex"])
    }

    func testStartingASpaceThatTheServerTurnsDownLeavesThePhoneOnWelcome() async {
        let model = SpaceModel(environment: environment(builtIn: nil))
        await model.start()
        // Nothing is scripted to be created: the server answers that it has seen too many tries.
        do {
            try await model.createSpace(SpaceDraft(name: "Sam & Alex", memberNames: ["Sam", "Alex"]))
            XCTFail("the server refused")
        } catch {
            XCTAssertEqual(error as? APIError, .rateLimited)
        }
        XCTAssertEqual(model.phase, .welcome)
        XCTAssertNil(store.load(.pendingJoin))
    }

    // MARK: Pasting an invite

    func testTheInviteIsFoundInWhateverWasPasted() {
        // Shaped like the server's: a space id, a dot and a secret.
        let code = "0b9d4c1e-6f5a-4d7b-9c3e-2a1f8e7d6c5b.kJ8s-2Lq_Zx9vB3nM7pQ1rT5wY0uI4oA6eD2fG8hC-E"
        let pasted = [
            code,
            "  \(code)\n",
            // What Pond's share sheet sends, and what a build from before Pond sent.
            SpaceModel.inviteMessage(code: code),
            "Join us on InstaDuck with this invite code: \(code)",
            "Here it is: \(code).",
            "\"\(code)\"",
            "\u{201C}\(code)\u{201D}",
            "(\(code))",
            "<\(code)>",
            "invite code:\n\(code)\n\nSee you there!",
            "https://instaduck.app/join/\(code)",
            "https://instaduck.app/join?code=\(code)&from=share.sheet",
            "\(code) is the code, e.g. for tonight at 8.30",
        ]
        for text in pasted {
            XCTAssertEqual(SpaceModel.invite(in: text)?.description, code, text)
        }
        XCTAssertEqual(SpaceModel.invite(in: "https://instaduck.app/join/sp1.s3cret")?.description, "sp1.s3cret", "a short code in a link")

        for text in ["", "   ", "not an invite", "Join us on InstaDuck.", "no.dots.like.this"] {
            XCTAssertNil(SpaceModel.invite(in: text), text)
        }
    }

    func testPastingTheWholeSharedMessageJoinsTheSpace() async throws {
        let model = SpaceModel(environment: environment(builtIn: nil))
        await model.start()
        XCTAssertEqual(model.phase, .welcome)
        XCTAssertFalse(model.inviteStoppedWorking, "a phone that never had an invite")
        try await model.join(inviteText: "Join us on InstaDuck with this invite code: \(Couple.invite)")
        guard case .choosingMember = model.phase else { return XCTFail("phase is \(model.phase)") }
        XCTAssertEqual(backend.invites, [Couple.invite])
    }

    // MARK: Opening a session

    func testAnUpdatedBuildTalksToItsOwnBackend() async throws {
        let old = URL(string: "https://old.example.test")!
        let new = URL(string: "https://new.example.test")!
        try store.save(Session(baseURL: old, invite: Couple.invite, me: Couple.juno), to: .session)

        let model = await readySpace(environment(baseURL: new))
        XCTAssertEqual(Set(backend.urls), [new])
        XCTAssertEqual(model.session?.baseURL, new)
        XCTAssertEqual(store.load(.session)?.baseURL, new, "the next launch starts from the right address")
    }

    func testLaunchAsksForTheSpaceOnce() async {
        let model = await readySpace()
        XCTAssertEqual(backend.asked, ["space"])
        XCTAssertEqual(model.space, Couple.space)
    }

    // MARK: The space check

    func testTheSpaceCheckTakesInNewNamesAndKeepsThemForOffline() async {
        let model = await readySpace()
        var renamed = backend.space
        renamed.name = "J & M"
        backend.space = renamed
        await model.refresh()
        XCTAssertEqual(model.space?.name, "J & M")
        XCTAssertEqual(store.load(.space)?.name, "J & M")
    }

    func testChecksAskedForWhileOneIsOutShareItsAnswer() async {
        let model = await readySpace()
        let asked = backend.count("space")
        backend.isHeld = true
        let checks = (0..<4).map { _ in Task { await model.refresh() } }
        try? await Task.sleep(nanoseconds: 50_000_000)
        backend.isHeld = false
        for check in checks { await check.value }
        XCTAssertEqual(backend.count("space"), asked + 1)
    }

    func testChangingTheSpaceShowsTheChangeEvenWhenACheckWasAlreadyOut() async throws {
        let model = await readySpace()
        backend.isHeld = true
        let early = Task { await model.refresh() }
        try? await Task.sleep(nanoseconds: 30_000_000)
        let change = Task { try await model.updateSpace(SpacePatch(name: "Renamed")) }
        try? await Task.sleep(nanoseconds: 30_000_000)
        backend.isHeld = false
        await early.value
        try await change.value
        XCTAssertEqual(model.space?.name, "Renamed", "the check made after the write is the one shown")
        XCTAssertEqual(backend.written, ["space"])
    }
}
