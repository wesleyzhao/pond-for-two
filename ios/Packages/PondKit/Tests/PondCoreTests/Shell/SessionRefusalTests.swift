import XCTest
@testable import PondCore

/// Who decides that this phone is no longer let in, and what becomes of its invite.
///
/// Before, a 401 on any request removed the session, and with it the only copy of the invite.
/// Now only the space check decides, and a session it refuses is kept so the phone can ask again.
@MainActor
final class SessionRefusalTests: ShellTestCase {
    private let replacement = Invite("demo.replacement")!

    /// A phone in the space whose session the space check has just refused.
    private func refusedShell(builtIn: Invite? = nil) async -> ShellModel {
        let shell = await readyShell(["fake"], environment(builtIn: builtIn))
        backend.invite = replacement
        await shell.space.refresh()
        XCTAssertEqual(shell.space.phase, .welcome)
        return shell
    }

    // MARK: Only the space check decides

    func testAMiniAppsOwn401EndsNothingTheSpaceIsAskedAndItsAnswerDecides() async throws {
        let shell = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        for refusal in [APIError.unauthorized, .server(status: 403, code: APIError.notMemberCode, message: "Who?")] {
            let asked = backend.count("space")
            await model.context.sessionWasRefused(refusal)
            XCTAssertEqual(backend.count("space"), asked + 1, "the space was asked")
            XCTAssertEqual(shell.space.phase, .ready, "and it still lets the phone in")
            XCTAssertEqual(shell.space.session, Couple.session)
            XCTAssertEqual(store.load(.session), Couple.session, "the invite is where it was")
            XCTAssertNil(store.load(.refusedSession))
            XCTAssertFalse(shell.space.inviteStoppedWorking)
            XCTAssertFalse(model.events.contains("stop"))
            XCTAssertTrue(shell.model(for: "fake") === model)
        }
    }

    func testAnErrorThatIsNotARefusalDoesNotEvenAskTheSpace() async throws {
        let shell = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        let asked = backend.count("space")
        await model.context.sessionWasRefused(.server(status: 500, code: "internal", message: "Boom."))
        await model.context.sessionWasRefused(.transport("offline"))
        XCTAssertEqual(backend.count("space"), asked)
        XCTAssertEqual(shell.space.phase, .ready)
    }

    func testAMiniAppsOwn401WhenTheSpaceRefusesTooEndsTheSession() async throws {
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        let model = try XCTUnwrap(registry.made.first)
        backend.invite = replacement
        let isOver = await model.context.sessionWasRefused(.unauthorized)
        XCTAssertTrue(isOver, "the mini app is told that its session is over")
        XCTAssertEqual(shell.space.phase, .welcome)
        XCTAssertTrue(shell.space.inviteStoppedWorking)
        // The call does not wait for the mini app to stop (see MiniAppStopTests); it is stopped right after.
        await eventually("the mini app to be stopped") { model.events.suffix(2) == ["stop", "stopped"] }
    }

    func testAnyOtherFailureOfTheSpaceCheckLeavesTheSessionAlone() async {
        let shell = await readyShell()
        let failures: [APIError] = [
            .server(status: 500, code: "internal", message: "Boom."), .server(status: 502, code: "", message: ""),
            .rateLimited, .notFound, .decoding("not JSON"),
        ]
        for failure in failures {
            backend.failure = failure
            await shell.space.refresh()
            XCTAssertEqual(shell.space.phase, .ready, "\(failure)")
            XCTAssertEqual(store.load(.session), Couple.session, "\(failure)")
        }
        backend.failure = nil
        backend.isDown = true
        await shell.space.refresh()
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertEqual(store.load(.session), Couple.session)
        XCTAssertEqual(shell.space.space, Couple.space, "what was known stays on screen")
    }

    // MARK: The invite is kept

    func testA401AtTheSpaceCheckEndsTheSessionAndKeepsTheInvite() async throws {
        let shell = await refusedShell()
        let model = try XCTUnwrap(registry.made.first)
        XCTAssertTrue(shell.space.inviteStoppedWorking, "the welcome screen can say a new code is needed")
        XCTAssertNil(shell.space.session)
        XCTAssertNil(store.load(.session))
        XCTAssertEqual(store.load(.refusedSession)?.session, Couple.session, "the invite is still on the phone")
        XCTAssertEqual(store.load(.refusedSession)?.at, clock.now)
        XCTAssertNil(shell.current)
        XCTAssertNil(shell.model(for: "fake"))
        XCTAssertEqual(model.events.suffix(2), ["stop", "stopped"])
        XCTAssertNotNil(model.context.store.load(FakeModel.note), "nothing the mini app kept is deleted")
        XCTAssertEqual(store.load(.space), Couple.space)
    }

    func testEveryLaterLaunchAsksAgainAndTheSessionIsBackTheMomentTheServerAcceptsIt() async {
        _ = await refusedShell()

        // Still refused: the same screen, and the invite is still kept.
        let asked = backend.count("space")
        let second = shell()
        await second.space.start()
        XCTAssertEqual(second.space.phase, .welcome)
        XCTAssertTrue(second.space.inviteStoppedWorking)
        XCTAssertEqual(backend.count("space"), asked + 1, "one question, as the member the phone was")
        XCTAssertEqual(store.load(.refusedSession)?.session, Couple.session)

        // The refusal was the server's mistake, or the invite was put back.
        backend.invite = Couple.invite
        let third = shell()
        await third.space.start()
        XCTAssertEqual(third.space.phase, .ready, "nobody had to type the code again")
        XCTAssertFalse(third.space.inviteStoppedWorking)
        XCTAssertEqual(third.space.session, Couple.session)
        XCTAssertEqual(store.load(.session), Couple.session)
        XCTAssertNil(store.load(.refusedSession))
        XCTAssertEqual(third.current, "fake")
    }

    func testThePhoneAsksAgainWhenTheAppComesBackToTheFront() async {
        let shell = await refusedShell()
        shell.setActive(true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(shell.space.phase, .welcome, "still refused")

        backend.invite = Couple.invite
        shell.setActive(false)
        shell.setActive(true)
        await eventually("the session to be back") { shell.space.phase == .ready }
        XCTAssertEqual(shell.space.session, Couple.session)
        XCTAssertNil(store.load(.refusedSession))
        XCTAssertEqual(registry.made.count, 2, "the mini app has a new model for the session that is back")
        shell.setActive(false)
    }

    func testAskingAgainWithoutAConnectionChangesNothing() async {
        let shell = await refusedShell()
        backend.isDown = true
        await shell.space.askAgainIfRefused()
        XCTAssertEqual(shell.space.phase, .welcome)
        XCTAssertTrue(shell.space.inviteStoppedWorking)
        XCTAssertEqual(store.load(.refusedSession)?.session, Couple.session)

        let relaunched = self.shell(["fake"], environment(builtIn: nil))
        await relaunched.space.start()
        XCTAssertEqual(relaunched.space.phase, .welcome)
        XCTAssertTrue(relaunched.space.inviteStoppedWorking)
        XCTAssertEqual(store.load(.refusedSession)?.session, Couple.session)
    }

    func testABuildWithTheSameInviteBuiltInShowsTheRetryScreenWhileOfflineAndGetsBackIn() async {
        _ = await refusedShell(builtIn: Couple.invite)
        backend.isDown = true
        let relaunched = shell()
        await relaunched.space.start()
        XCTAssertEqual(relaunched.space.phase, .unreachable)

        backend.isDown = false
        backend.invite = Couple.invite
        await relaunched.space.retryLaunch()
        XCTAssertEqual(relaunched.space.phase, .ready)
        XCTAssertEqual(relaunched.space.session, Couple.session)
    }

    func testABuildThatComesWithAnotherInviteTriesThatOneAtOnce() async {
        let shell = await readyShell(["fake"], environment(builtIn: replacement))
        backend.invite = replacement
        let asked = backend.asked.count
        await shell.space.refresh()
        guard case .choosingMember = shell.space.phase else { return XCTFail("phase is \(shell.space.phase)") }
        XCTAssertEqual(backend.asked.count, asked + 2, "the refused check and the look-up of the built-in invite, nothing else")
        await shell.space.choose(Couple.juno)
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertNil(store.load(.refusedSession), "back in a space: the refused session is history")
        XCTAssertEqual(store.load(.session)?.invite, replacement)
    }

    func testTypingTheNewCodeForgetsTheRefusedSession() async throws {
        let shell = await refusedShell()
        try await shell.space.join(inviteText: replacement.description)
        XCTAssertEqual(store.load(.refusedSession)?.session, Couple.session, "kept until someone is picked")
        await shell.space.askAgainIfRefused()
        guard case .choosingMember = shell.space.phase else { return XCTFail("phase is \(shell.space.phase)") }
        await shell.space.choose(Couple.miles)
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertNil(store.load(.refusedSession))
        XCTAssertEqual(store.load(.session)?.me, Couple.miles)
    }

    func testLeavingTheWelcomeScreenForAnotherSpaceDoesNotBringTheRefusedOneBack() async throws {
        let shell = await refusedShell()
        let other = Invite("other.secret")!
        let theirs = Space(id: other.spaceID, name: "Another couple", handle: "another", members: Couple.space.members)
        backend.space = theirs
        backend.invite = other
        try await shell.space.join(inviteText: other.description)
        await shell.space.choose(Couple.juno)
        XCTAssertEqual(shell.space.space?.id, other.spaceID)

        let relaunched = self.shell(["fake"], environment(builtIn: nil))
        await relaunched.space.start()
        XCTAssertEqual(relaunched.space.phase, .ready)
        XCTAssertEqual(relaunched.space.session?.invite, other)
    }

    func testLeavingFromTheWelcomeScreenForgetsTheRefusedSessionToo() async {
        let shell = await refusedShell()
        XCTAssertEqual(store.load(.refusedSession)?.session, Couple.session)

        await shell.space.leaveSpace()
        XCTAssertEqual(shell.space.phase, .welcome)
        XCTAssertFalse(shell.space.inviteStoppedWorking, "there is no invite left that could have stopped working")
        XCTAssertNil(store.load(.refusedSession))
        XCTAssertEqual(files(), [])

        // The server accepts the old invite again: this phone no longer has it to ask with.
        backend.invite = Couple.invite
        let asked = backend.asked.count
        let relaunched = self.shell(["fake"], environment(builtIn: nil))
        await relaunched.space.start()
        XCTAssertEqual(relaunched.space.phase, .welcome)
        XCTAssertNil(relaunched.space.session)
        XCTAssertEqual(backend.asked.count, asked)
    }

    /// The refused copy cannot be written (here a folder is in its way, as a full disk would
    /// be). The session still goes: left on disk it would be opened, refused and ended again,
    /// at once when the build comes with another invite.
    func testARefusedSessionThatCannotBeKeptIsNotOpenedAgainAndAgain() async throws {
        let shell = await readyShell(["fake"], environment(builtIn: replacement))
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("refused-session.json/in-the-way"), withIntermediateDirectories: true
        )
        backend.invite = replacement
        let asked = backend.count("space")
        let checking = Task { await shell.space.refresh() }
        await eventually("the built-in invite to be looked up") {
            if case .choosingMember = shell.space.phase { return true }
            return false
        }
        // Ends the loop, if there is one, so the test can.
        backend.isDown = true
        await checking.value
        XCTAssertNil(store.load(.session))
        XCTAssertNil(store.load(.refusedSession), "the copy could not be written")
        XCTAssertEqual(backend.count("space"), asked + 2, "the refused check and the look-up of the built-in invite, once each")
    }

    // MARK: A join answered after the refused session came back

    /// The models that were told they are on and not told since that they are off or stopped:
    /// only the shell's own may be one of them.
    private func assertNoOtherModelIsOn(_ shell: ShellModel, file: StaticString = #filePath, line: UInt = #line) {
        let current = shell.model(for: "fake") as AnyObject?
        let on = registry.made.filter { $0.events.last { ["active", "inactive", "stop"].contains($0) } == "active" }
        XCTAssertTrue(on.allSatisfy { $0 === current }, "a model the shell no longer has is still on: \(on.map(\.events))", file: file, line: line)
    }

    /// On the welcome screen a code is typed and its look-up is slow; meanwhile the app comes to
    /// the front and the server takes the refused session back. The phone stays in that session.
    func testAJoinAnsweredAfterTheRefusedSessionCameBackIsDropped() async throws {
        let shell = await refusedShell()
        backend.holdsRequestsWithoutAMember = true
        let joining = Task { try await shell.space.join(inviteText: Couple.invite.description) }
        await eventually("the look-up to be out") { backend.invites.last == Couple.invite }

        backend.invite = Couple.invite
        shell.setActive(true)
        await eventually("the session to be back") { shell.space.phase == .ready }
        backend.holdsRequestsWithoutAMember = false
        try await joining.value

        XCTAssertEqual(shell.space.phase, .ready, "not on \"who is holding this phone?\" with a session open")
        XCTAssertEqual(shell.space.session, Couple.session)
        XCTAssertEqual(store.load(.session), Couple.session)
        XCTAssertNil(store.load(.pendingJoin))
        assertNoOtherModelIsOn(shell)

        // Someone else picks up the phone, from whichever screen it is on: the model of the
        // one before goes quiet.
        if case .choosingMember = shell.space.phase {} else { shell.space.switchMember() }
        await shell.space.choose(Couple.miles)
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertEqual(shell.space.session?.me, Couple.miles)
        assertNoOtherModelIsOn(shell)
        shell.setActive(false)
        assertNoOtherModelIsOn(shell)
        XCTAssertTrue(registry.made.allSatisfy { $0.events.last != "active" })
    }

    func testASpaceCreatedAfterTheRefusedSessionCameBackDoesNotTakeThePhone() async throws {
        let fresh = Invite("fresh.secret")!
        backend.created = CreatedSpace(
            space: Space(id: fresh.spaceID, name: "Just made", handle: "justmade", members: Couple.space.members), invite: fresh
        )
        let shell = await refusedShell()
        backend.holdsRequestsWithoutAMember = true
        let creating = Task {
            try await shell.space.createSpace(SpaceDraft(name: "Just made", memberNames: ["Juno", "Miles"], albumURLs: ["https://photos.app.goo.gl/x"]))
        }
        await eventually("the request to be out") { backend.urls.count > 0 }

        backend.invite = Couple.invite
        shell.setActive(true)
        await eventually("the session to be back") { shell.space.phase == .ready }
        backend.holdsRequestsWithoutAMember = false
        try await creating.value

        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertEqual(shell.space.session, Couple.session)
        XCTAssertEqual(store.load(.session), Couple.session)
        XCTAssertNil(store.load(.pendingJoin))
        assertNoOtherModelIsOn(shell)
        shell.setActive(false)
        XCTAssertTrue(registry.made.allSatisfy { $0.events.last != "active" })
    }

    // MARK: A member the space no longer has

    func testAMemberTheSpaceNoLongerHasIsAskedWhoHoldsThePhone() async throws {
        let shell = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        var again = backend.space
        again.members = again.members.map { Member(id: MemberID("new-\($0.id.rawValue)"), name: $0.name, handle: $0.handle) }
        backend.space = again

        await shell.space.refresh()
        XCTAssertEqual(shell.space.phase, .choosingMember(again))
        XCTAssertFalse(shell.space.inviteStoppedWorking)
        XCTAssertNil(store.load(.session))
        XCTAssertEqual(store.load(.pendingJoin)?.invite, Couple.invite, "closing the app now loses nothing")
        XCTAssertNil(store.load(.refusedSession))
        XCTAssertEqual(model.events.suffix(2), ["stop", "stopped"])
        XCTAssertNotNil(model.context.store.load(FakeModel.note))

        await shell.space.choose(again.members[0].id)
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertEqual(registry.made.last?.context.session.me, again.members[0].id)
    }
}
