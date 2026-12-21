import Foundation
import Observation

/// What the space layer asks of whoever keeps the mini apps' models: `ShellModel`. A
/// `SpaceModel` without one works alone, which is how its own tests run it.
@MainActor
protocol SeatKeeper: AnyObject {
    /// A session opens: make or find its models and let each read what the phone holds.
    /// Returns false when this opening gave way before it finished: the person was switched,
    /// the space left, or the same seat opened again by a newer call, which loads it instead.
    @discardableResult
    func open(_ session: Session) async -> Bool
    /// The first fetch of a session that just opened. Returns when every answer is in.
    func load(_ session: Session) async
    /// Nobody holds the phone any more: the open session's models go quiet. They are kept.
    func close()
    /// Takes the models and the record sync of one session, or of all with nil, out of use
    /// for good. They are no longer the keeper's when this returns, and each has been told to
    /// stop by the time the returned task ends, which is when their last requests have
    /// returned. No seat is opened before then.
    ///
    /// Whoever removes the files waits for the task. The space check does not: a model may be
    /// waiting, in its `stop()`, for a request of its own that is waiting for that check.
    func vacate(_ session: Session?) -> Task<Void, Never>
    /// The space is being forgotten and every seat has stopped: removes what an earlier build
    /// left of the mini apps' files outside their folders.
    func forgetEarlierFiles()
}

/// The space on this phone: which one it is, who its members are, who is holding the phone,
/// the invite that opens it, and joining and leaving. Views read it and call its methods.
///
/// It knows nothing of any mini app. Whether the server still lets this phone in is decided
/// here and only here, by `refresh()`, the space check: a mini app that gets a 401 on a request
/// of its own reports it through its `MiniAppContext` and the space check is made again.
@MainActor
@Observable
public final class SpaceModel {
    public enum Phase: Hashable, Sendable {
        case launching
        /// The built-in space could not be reached and nothing is saved on this phone yet.
        case unreachable
        /// No space yet, or the invite this phone had no longer opens one: ask for an invite or
        /// offer to start a space.
        case welcome
        /// The space is known; ask which of its members holds this phone.
        case choosingMember(Space)
        case ready
    }

    public enum JoinError: Error, Hashable, Sendable {
        case malformedInvite
        case unknownInvite
        case offline
    }

    // MARK: State the views read

    public private(set) var phase: Phase = .launching
    /// True on `welcome` when the phone got there because the server stopped accepting the
    /// invite it had: the one it was in a space with, or the one the build came with. The
    /// welcome screen can then say that a new code is needed.
    public private(set) var inviteStoppedWorking = false
    /// On `welcome`: the space whose "who is holding this phone?" was left to get here, so the
    /// welcome screen can offer the way back to it.
    public private(set) var spaceSetAside: Space?
    public private(set) var session: Session?
    public private(set) var space: Space?

    // MARK: Internals

    @ObservationIgnored private let env: PondEnvironment
    @ObservationIgnored private var api: (any SpaceAPI)?
    @ObservationIgnored private var pendingInvite: Invite?
    @ObservationIgnored weak var keeper: (any SeatKeeper)?
    /// What follows a space check that ended the session: its models and record syncs
    /// stopping and, when the build comes with another invite, the look-up of that one.
    private typealias Aftermath = Task<Void, Never>
    /// The space check that is out, so that everyone who asks meanwhile shares its answer.
    @ObservationIgnored private var checking: (session: Session, number: Int, task: Task<Aftermath?, Never>)?
    @ObservationIgnored private var checksStarted = 0
    @ObservationIgnored private var isChoosing = false
    @ObservationIgnored private var isLeaving = false
    @ObservationIgnored private var isAskingAgain = false

    public init(environment: PondEnvironment) {
        env = environment
    }

    // MARK: Launch

    /// Call once when the app appears.
    public func start() async {
        guard phase == .launching else { return }
        await launch(askingAgain: true)
    }

    /// After `unreachable`: try the launch again.
    public func retryLaunch() async {
        guard phase == .unreachable else { return }
        phase = .launching
        await start()
    }

    /// `askingAgain` is false right after the server refused the session that is kept: the
    /// same question a moment later gets the same answer.
    private func launch(askingAgain: Bool) async {
        if let session = env.store.load(.session) {
            await open(session)
            return
        }
        if let pending = env.store.load(.pendingJoin) {
            // The app was closed on "who is holding this phone?".
            askWhoIsHoldingThePhone(in: pending.space, invite: pending.invite, remembered: false)
            return
        }
        let kept = env.store.load(.refusedSession)?.session
        var asked: Asked?
        if askingAgain, let kept {
            asked = await askAgain(with: kept)
            if asked == .settled { return }
        }
        if let invite = env.builtInInvite, invite != kept?.invite {
            do {
                askWhoIsHoldingThePhone(in: try await lookUp(invite), invite: invite, remembered: false)
            } catch APIError.unauthorized {
                // The invite this build came with no longer opens the space. Trying again cannot
                // help; a new code can.
                inviteStoppedWorking = true
                phase = .welcome
            } catch {
                phase = .unreachable
            }
            return
        }
        if env.builtInInvite != nil, asked == .noAnswer {
            // The build's own space, and the server could not be asked: the retry screen.
            phase = .unreachable
            return
        }
        inviteStoppedWorking = kept != nil
        phase = .welcome
    }

    // MARK: Joining

    /// Accepts an invite code, a link that ends in one, or a message that has one in it.
    ///
    /// When a session opened while the code was being looked up (the server took back the one
    /// it had refused), the answer is dropped: the phone stays in that session.
    public func join(inviteText: String) async throws {
        guard let invite = SpaceModel.invite(in: inviteText) else { throw JoinError.malformedInvite }
        do {
            let space = try await lookUp(invite)
            guard session == nil else { return }
            askWhoIsHoldingThePhone(in: space, invite: invite, remembered: true)
        } catch let error as APIError {
            switch error {
            case .unauthorized, .notFound: throw JoinError.unknownInvite
            default: throw JoinError.offline
            }
        }
    }

    /// The invite in a pasted text. The code often arrives inside the message it was shared in
    /// ("… this invite code: abc.def") or at the end of a link, so everything that cannot be
    /// part of a code separates the pieces, and the longest piece that reads as a code is the
    /// one meant: a code is far longer than an abbreviation or a time that also has a dot in it.
    public static func invite(in text: String) -> Invite? {
        var found: Invite?
        for var word in text.split(whereSeparator: \.isWhitespace) {
            // The host of a link has a dot in it too, and is never the code.
            if let scheme = word.range(of: "://") {
                word = word[scheme.upperBound...].drop { $0 != "/" }
            }
            let pieces = word.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) && !"._~+-".contains($0) }
            for piece in pieces {
                // A full stop after the code belongs to the sentence.
                guard let invite = Invite(piece.trimmingCharacters(in: CharacterSet(charactersIn: "."))) else { continue }
                if invite.description.count >= found?.description.count ?? 0 { found = invite }
            }
        }
        return found
    }

    /// The message a partner is sent: a sentence with the code in it. `invite(in:)` reads the
    /// code back out of it, so the whole message can be pasted into "Join".
    public static func inviteMessage(code: String) -> String {
        "Join me on Pond with this invite code: \(code)"
    }

    /// Starts a new space; the phone then asks who is holding it. No album is needed: the
    /// photo feed asks for one itself when the space has none. As with `join(inviteText:)`, a
    /// session that opened meanwhile keeps the phone; the new space is then left unused on the
    /// server, as one is when nobody is picked.
    public func createSpace(_ draft: SpaceDraft) async throws {
        let created = try await env.space(env.baseURL, .anonymous).createSpace(draft)
        guard session == nil else { return }
        askWhoIsHoldingThePhone(in: created.space, invite: created.invite, remembered: true)
    }

    /// Answers "who is holding this phone?".
    public func choose(_ member: MemberID) async {
        guard case .choosingMember(let space) = phase, let invite = pendingInvite, !isChoosing else { return }
        // What is cached on this phone belongs to the space it was last in. It outlives a change
        // of person and a replaced invite, and goes the moment the phone joins another space.
        if let cached = env.store.load(.space), cached.id != space.id {
            // Only this wait is guarded against a second tap; opening the session below is
            // not, because someone may switch person again while its first load is still out.
            isChoosing = true
            await forgetSpace()
            isChoosing = false
            // "Use another space" may have been tapped while the old one was being put away.
            guard phase == .choosingMember(space), pendingInvite == invite else { return }
        }
        let session = Session(baseURL: env.baseURL, invite: invite, me: member)
        try? env.store.save(session, to: .session)
        try? env.store.save(space, to: .space)
        try? env.store.remove(.pendingJoin)
        // The phone is in a space again: a session that was refused earlier is history.
        try? env.store.remove(.refusedSession)
        pendingInvite = nil
        await open(session)
    }

    /// From "who is holding this phone?" to the welcome screen, for someone this space is not
    /// theirs: there they can enter another invite or start a space. Nothing is forgotten: the
    /// way back stays open, and after a relaunch the phone asks the same question again.
    public func useAnotherSpace() {
        guard case .choosingMember(let space) = phase else { return }
        spaceSetAside = space
        inviteStoppedWorking = false
        phase = .welcome
    }

    /// Undoes `useAnotherSpace()`.
    public func returnToSpaceSetAside() {
        guard phase == .welcome, let space = spaceSetAside, pendingInvite != nil else { return }
        spaceSetAside = nil
        phase = .choosingMember(space)
    }

    /// Back to "who is holding this phone?" for the same space. What the member had not sent
    /// yet stays on the phone and goes out when they are picked again.
    public func switchMember() {
        guard let session, let space else { return }
        close()
        // On disk before the session goes: from here on the invite is nowhere else.
        askWhoIsHoldingThePhone(in: space, invite: session.invite, remembered: true)
        try? env.store.remove(.session)
    }

    /// Forgets the space on this phone. Nothing is deleted on the server. Every mini app's
    /// model and every record sync of the space is stopped first, and their files are removed
    /// once the last request has returned, so nothing can write them back.
    public func leaveSpace() async {
        guard !isLeaving else { return }
        isLeaving = true
        defer { isLeaving = false }
        close()
        try? env.store.remove(.session)
        try? env.store.remove(.pendingJoin)
        try? env.store.remove(.refusedSession)
        phase = .launching
        await forgetSpace()
        await launch(askingAgain: true)
    }

    /// Drops everything this phone holds of the space it was in, on disk and in memory. That
    /// includes what was moved aside of a space-layer document that could not be read: such a
    /// copy can hold the invite.
    private func forgetSpace() async {
        await keeper?.vacate(nil).value
        keeper?.forgetEarlierFiles()
        try? FileManager.default.removeItem(at: Store.miniAppsFolder(in: env.store))
        try? FileManager.default.removeItem(at: Store.recordsFolder(in: env.store))
        try? env.store.remove(.space)
        try? env.store.removeCopySetAside(of: .space)
        try? env.store.removeCopySetAside(of: .session)
        try? env.store.removeCopySetAside(of: .pendingJoin)
        try? env.store.removeCopySetAside(of: .refusedSession)
        space = nil
    }

    /// The server stopped accepting this phone's invite at the space check: it was replaced or
    /// revoked, or the server was wrong for a moment. Nothing cached is deleted and nothing
    /// unsent is dropped; all of it is used again when the phone gets back into the space, and
    /// goes when it joins another one instead. The session is kept on disk as refused, so the
    /// invite is not lost and the phone can ask again (`askAgainIfRefused()`).
    ///
    /// The phone is on its next screen when this returns. What is returned is still going on.
    private func stopUsingRejectedInvite() -> Aftermath? {
        guard let rejected = session else { return nil }
        close()
        // The refused copy is on disk before the session goes. The session goes even when the
        // copy cannot be written: left where it is, it would be opened, refused and ended again
        // at every launch, and at once when the build comes with another invite.
        try? env.store.save(Store.RefusedSession(session: rejected, at: env.now()), to: .refusedSession)
        try? env.store.remove(.session)
        let stopping = keeper?.vacate(nil)
        if let builtIn = env.builtInInvite, builtIn != rejected.invite {
            // A newer build may come with the invite that replaced this one. It is looked up
            // once everything of the refused session has stopped.
            phase = .launching
            return Task {
                await stopping?.value
                await self.launch(askingAgain: false)
            }
        }
        inviteStoppedWorking = true
        phase = .welcome
        return stopping
    }

    /// The invite still opens the space, but the member this phone was is not in it: the space
    /// was set up again. What that member had not sent stays on disk; someone has to say who
    /// holds the phone before anything else can be sent.
    private func askAgainWhoIsHoldingThePhone() async -> Aftermath? {
        guard let session else { return nil }
        // Asked before anything is closed. Without an answer the next check asks again.
        guard let current = try? await lookUp(session.invite), self.session == session else { return nil }
        close()
        space = current
        try? env.store.save(current, to: .space)
        // On disk before the session goes: from here on the invite is nowhere else.
        askWhoIsHoldingThePhone(in: current, invite: session.invite, remembered: true)
        try? env.store.remove(.session)
        return keeper?.vacate(session)
    }

    private func lookUp(_ invite: Invite) async throws -> Space {
        try await env.space(env.baseURL, .invite(invite)).space()
    }

    /// `remembered` puts the invite on disk first, for when this phone is the only place that has it.
    private func askWhoIsHoldingThePhone(in space: Space, invite: Invite, remembered: Bool) {
        if remembered {
            try? env.store.save(Store.PendingJoin(invite: invite, space: space), to: .pendingJoin)
        }
        pendingInvite = invite
        inviteStoppedWorking = false
        spaceSetAside = nil
        phase = .choosingMember(space)
    }

    // MARK: A session the server refused

    private enum Asked {
        /// The phone is where the answer put it.
        case settled
        /// Still refused.
        case refused
        /// The server could not be asked.
        case noAnswer
    }

    /// On the welcome screen after the server refused this phone's session: asks the server
    /// again with the session that was kept, and opens it when the server accepts it now. Does
    /// nothing anywhere else, and nothing while someone is in the middle of joining a space.
    /// The shell calls it each time the app comes to the front.
    public func askAgainIfRefused() async {
        guard phase == .welcome, inviteStoppedWorking, pendingInvite == nil, !isAskingAgain,
              let kept = env.store.load(.refusedSession)?.session else { return }
        _ = await askAgain(with: kept)
    }

    private func askAgain(with kept: Session) async -> Asked {
        isAskingAgain = true
        defer { isAskingAgain = false }
        let session = Session(baseURL: env.baseURL, invite: kept.invite, me: kept.me)
        let answer: Result<Space, Error>
        do {
            answer = .success(try await env.space(session.baseURL, .member(session.invite, session.me)).space())
        } catch {
            answer = .failure(error)
        }
        // Someone may have joined a space while the question was out.
        guard self.session == nil, pendingInvite == nil, env.store.load(.refusedSession)?.session == kept else { return .noAnswer }
        switch answer {
        case .success(let current):
            try? env.store.save(session, to: .session)
            try? env.store.save(current, to: .space)
            try? env.store.remove(.refusedSession)
            inviteStoppedWorking = false
            await open(session)
            return .settled
        case .failure(let error as APIError) where error.isNotMember:
            // The invite opens the space again, with other members in it.
            guard let current = try? await lookUp(session.invite), self.session == nil, pendingInvite == nil else { return .noAnswer }
            try? env.store.save(current, to: .space)
            askWhoIsHoldingThePhone(in: current, invite: session.invite, remembered: true)
            try? env.store.remove(.refusedSession)
            return .settled
        case .failure(APIError.unauthorized):
            return .refused
        case .failure:
            return .noAnswer
        }
    }

    // MARK: Opening a session

    private func open(_ saved: Session) async {
        // The backend's address belongs to the build, not to the session an older build saved.
        let session = Session(baseURL: env.baseURL, invite: saved.invite, me: saved.me)
        if session != saved { try? env.store.save(session, to: .session) }
        self.session = session
        api = env.space(session.baseURL, .member(session.invite, session.me))
        space = env.store.load(.space) ?? space
        // Every mini app reads what the phone holds before anything is shown.
        // An opening that gave way loads nothing: the one that replaced it does, once it is
        // done, even when it is for the same person picked again (an equal session).
        if let keeper, await !keeper.open(session) { return }
        guard self.session == session else { return }
        phase = .ready
        // The first fetch: the space check beside what the mini apps and the records ask for.
        async let checked: Void = refresh()
        await keeper?.load(session)
        await checked
    }

    private func close() {
        keeper?.close()
        api = nil
        session = nil
    }

    // MARK: The space check

    /// Asks the server for the space as the member holding the phone. This is the one request
    /// whose answer decides whether the phone is still let in: a 401 ends the session (it is
    /// kept, see `askAgainIfRefused()`), "not a member" asks again who is holding the phone,
    /// and anything else, a failure included, leaves the session as it is. A new answer
    /// replaces the names and avatars on screen and on disk.
    ///
    /// One check is out at a time: a call made while one is running waits for that answer.
    ///
    /// When the answer ended the session, this returns once the session's mini apps and its
    /// record sync have stopped. It is for the shell and for views. A mini app's model asks
    /// through its `MiniAppContext`, which does not wait for that.
    public func refresh() async {
        await answered()?.value
    }

    /// The space check, as far as its answer: returns when the answer is in and the phone is
    /// where the answer put it. If it ended the session, what is returned is still going on.
    private func answered() async -> Aftermath? {
        guard let api, let opened = session else { return nil }
        if let checking, checking.session == opened { return await checking.task.value }
        checksStarted += 1
        let number = checksStarted
        // A task of its own: the caller may be a poll that ending the session cancels.
        let task = Task { () -> Aftermath? in
            let aftermath = await self.check(api, as: opened)
            // Before anyone waiting for this check goes on: whoever asks next gets a new one.
            if self.checking?.number == number { self.checking = nil }
            return aftermath
        }
        checking = (opened, number, task)
        return await task.value
    }

    private func check(_ api: any SpaceAPI, as opened: Session) async -> Aftermath? {
        let answer: Result<Space, Error>
        do { answer = .success(try await api.space()) } catch { answer = .failure(error) }
        // The member may have switched or left while the request was out.
        guard session == opened else { return nil }
        switch answer {
        case .success(let current):
            if current != space {
                space = current
                try? env.store.save(current, to: .space)
            }
            return nil
        case .failure(APIError.unauthorized):
            return stopUsingRejectedInvite()
        case .failure(let error as APIError) where error.isNotMember:
            return await askAgainWhoIsHoldingThePhone()
        case .failure:
            return nil
        }
    }

    /// The space check for a mini app's model: names, avatars, members. Returns when the
    /// answer is in. It does not wait for what follows an answer that ended the session,
    /// because that waits for the model's own `stop()`.
    func refreshForMiniApp(of session: Session) async {
        guard self.session == session else { return }
        _ = await answered()
    }

    /// A mini app's own request was answered with 401 or "not a member". That alone ends
    /// nothing: the space is asked, and its answer decides.
    /// - Returns: true when `session` is over, by that answer or already before. Its models
    ///   are stopping or about to be told to; this does not wait for them.
    func sessionWasRefused(_ error: APIError, by session: Session) async -> Bool {
        guard self.session == session else { return true }
        guard error == .unauthorized || error.isNotMember else { return false }
        _ = await answered()
        return self.session != session
    }

    // MARK: People

    public var me: Member? {
        session.flatMap { space?.member($0.me) }
    }

    public var partner: Member? {
        session.flatMap { space?.others(than: $0.me).first }
    }

    public func member(_ id: MemberID) -> Member? {
        space?.member(id)
    }

    /// The code the other member types on their phone to join this space.
    public var inviteCode: String? {
        session?.invite.description
    }

    public func updateSpace(_ patch: SpacePatch) async throws {
        guard let api else { return }
        try await api.updateSpace(patch)
        await refreshAfterWrite()
    }

    public func updateMe(_ patch: MemberPatch) async throws {
        guard let api, let session else { return }
        try await api.updateMember(session.me, patch)
        await refreshAfterWrite()
    }

    /// A check that was already out may have been answered before the write: wait for it and
    /// ask afresh.
    private func refreshAfterWrite() async {
        if let checking { _ = await checking.task.value }
        await refresh()
    }
}
