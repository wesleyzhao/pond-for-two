import Foundation
import Observation
import PondCore

/// The photo feed's single source of truth for one member on this phone: the photo library,
/// what everyone liked and said, and the feed built from them. Views read it and call its
/// methods; nothing else in the feed talks to the network or the disk.
///
/// The shell makes one for each person who holds the phone and keeps it while someone else
/// does. Who is signed in, the space and its members are not here: they are the shell's
/// (`SpaceModel`), reached through the `MiniAppContext`.
@MainActor
@Observable
public final class InstaDuckModel: MiniAppModel {
    // MARK: State the views read

    public private(set) var library = PhotoLibrary(manifest: .empty)
    public private(set) var search = SearchIndex(library: PhotoLibrary(manifest: .empty))
    public private(set) var social = SocialState(me: MemberID(""))
    public private(set) var feed: [FeedEntry] = []
    public private(set) var reels: [StoryReel] = []
    public private(set) var feedMode: FeedMode = .forYou
    public private(set) var storySeen = Store.StorySeen()
    /// True while the first manifest is on its way and there is nothing to show yet.
    public private(set) var isLoadingLibrary = false
    /// Why there are no photos, when there are none and the last attempt to get them failed.
    public private(set) var libraryError: String?
    /// True when the photo list is here, from the server or from this phone's copy of it, and
    /// names no album: the space was started without one, or its only one was taken out. The
    /// feed then offers to link one. False while no list has arrived yet: that is loading, or
    /// `libraryError`, and nobody should be asked for a link because the phone is offline.
    public var needsAlbum: Bool {
        library.version != Manifest.empty.version && library.albums.isEmpty
    }
    /// The library changed under a feed the reader is already scrolling; `showNewPhotos()` applies it.
    public private(set) var hasNewPhotos = false
    /// Bumped whenever the feed is dealt differently, so the feed view knows to jump back to the
    /// top. A rebuild that comes out the same leaves the reader where they are.
    public private(set) var feedGeneration = 0
    /// The server's time on the newest activity that has been on screen; newer activity is unread.
    public private(set) var lastSeenActivity: Date?

    // MARK: Internals

    @ObservationIgnored private let context: MiniAppContext
    @ObservationIgnored private let api: any APIClient
    @ObservationIgnored private let pollInterval: TimeInterval
    @ObservationIgnored private let manifestMaxAge: TimeInterval
    /// One engine for as long as this model lives: the member's file has one writer.
    @ObservationIgnored private var engine: SyncEngine?
    /// Takes the engine's states in.
    @ObservationIgnored private var observing: Task<Void, Never>?

    @ObservationIgnored private var etag: String?
    @ObservationIgnored private var manifestCheckedAt: Date?
    /// The photo list is to be asked for once more on the next poll; see `manifestWasChecked`.
    @ObservationIgnored private var manifestFollowUpOwed = false
    /// Counts the libraries asked for, so that one still being built when a later one was asked
    /// for, or when the space was forgotten, is not shown; see `adopt`.
    @ObservationIgnored private var adoptions = 0
    @ObservationIgnored private var settings = Store.Settings()
    @ObservationIgnored private var storyDeal: Store.StoryDeal?
    @ObservationIgnored private var impressions: [Post.ID: FeedContext.Impression] = [:]
    @ObservationIgnored private var impressedThisBuild: Set<Post.ID> = []
    @ObservationIgnored private var impressionsDirty = false
    @ObservationIgnored private var refreshCount = 0
    @ObservationIgnored private var feedClock: ViewerClock?
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var isActive = false
    /// Whether the seat has been opened at least once, so there is something to show.
    @ObservationIgnored private var isStarted = false
    /// Set by `stop()`, for good.
    @ObservationIgnored private var isStopped = false
    /// Counts the times the seat was opened; see `load()`.
    @ObservationIgnored private var visits = 0
    /// True from the moment `start()` is called until the first load of that visit is over, so
    /// that becoming active meanwhile, also while `start()` is still reading the disk, does not
    /// start a second one.
    @ObservationIgnored private var firstLoadIsOwed = false

    private var store: Store { context.store }
    private var now: Date { context.now() }
    private var timeZone: TimeZone { context.timeZone() }

    /// - Parameters:
    ///   - api: the photo feed's endpoints, as the member of `context.session`.
    ///   - pollInterval: how often the other member's likes and comments are pulled while the app is open.
    ///   - manifestMaxAge: how long a photo list is trusted before the server is asked whether it changed.
    public init(context: MiniAppContext, api: any APIClient, pollInterval: TimeInterval = 20, manifestMaxAge: TimeInterval = 600) {
        self.context = context
        self.api = api
        self.pollInterval = pollInterval
        self.manifestMaxAge = manifestMaxAge
        social = SocialState(me: context.session.me)
    }

    /// The member this model belongs to.
    public var me: MemberID { context.session.me }

    // MARK: What the shell asks

    /// What is unread in the Activity tab, for the switcher: the count, and a line that says
    /// whose likes and comments they are. No line when nothing is new; the tile then shows
    /// what the mini app is.
    public var summary: MiniAppSummary {
        let unread = unreadActivityCount
        guard unread > 0 else { return MiniAppSummary() }
        let name = context.partner?.name ?? ""
        return MiniAppSummary(badge: unread, line: name.isEmpty ? "\(unread) new" : "\(unread) new from \(name)")
    }

    /// The seat opens, for the first time or again after someone else held the phone: reads
    /// what the phone holds, so the feed is there before any answer from the server.
    public func start() async {
        guard !isStopped else { return }
        visits += 1
        isStarted = true
        // Before the first wait below: the app may come to the front during any of them.
        firstLoadIsOwed = true
        polling?.cancel()
        polling = nil
        manifestCheckedAt = nil
        manifestFollowUpOwed = false
        hasNewPhotos = false
        libraryError = nil
        isLoadingLibrary = false
        let engine: SyncEngine
        if let running = self.engine {
            engine = running
            // As for an engine that starts from disk: its first pull fetches everything.
            await engine.pullEverythingNext()
        } else {
            let started = SyncEngine(me: me, api: api, store: store, now: context.now)
            engine = started
            self.engine = started
            observing = Task { [weak self] in
                for await state in started.states { self?.social = state }
            }
        }
        social = await engine.state

        settings = store.load(.settings) ?? Store.Settings()
        feedMode = settings.feedMode
        lastSeenActivity = settings.lastSeenActivity
        beginVisit()
        impressions = store.load(.impressions) ?? [:]
        storySeen = store.load(.storySeen) ?? Store.StorySeen()
        storyDeal = store.load(.storyDeal)

        if let cached = store.load(.manifest) {
            etag = cached.etag
            await adopt(cached.manifest)
            rebuildFeed()
        } else {
            isLoadingLibrary = true
        }
    }

    /// Fetches what the other member did and the photo list, once. The first call after
    /// `start()` is the seat's first load; when it is over and the app is in front, polling
    /// begins a poll interval later.
    public func load() async {
        guard isStarted, !isStopped else { return }
        let visit = visits
        let isFirst = firstLoadIsOwed
        await loadRemote()
        // The seat may have been closed and opened again, or the model stopped, meanwhile.
        guard isFirst, visit == visits, !isStopped else { return }
        firstLoadIsOwed = false
        if isActive { startPolling(loadFirst: false) }
    }

    /// The space is being left or the session was refused: nothing is sent or saved from here
    /// on. Returns when the engine's last request has returned.
    public func stop() async {
        guard !isStopped else { return }
        // The last thing this model writes.
        saveImpressions()
        isStopped = true
        polling?.cancel()
        polling = nil
        observing?.cancel()
        observing = nil
        adoptions += 1
        let engine = engine
        self.engine = nil
        await engine?.stop()
    }


    /// A visit is a day's worth of opens: photos that were new this morning stay "new" until
    /// tomorrow instead of vanishing the second time the app is opened.
    private func beginVisit() {
        let now = context.now()
        let today = ViewerClock(now: now, timeZone: timeZone).today
        if let started = settings.visitStart {
            if ViewerClock(now: started, timeZone: timeZone).today != today {
                settings.lastVisit = started
                settings.visitStart = now
            }
        } else {
            settings.visitStart = now
        }
        saveSettings()
    }

    // MARK: Loading

    /// Pull-to-refresh on the Home feed, and only there: has the albums read again, fetches what
    /// changed and deals a fresh For You. Everywhere else a pull calls `fetchUpdates`.
    public func refresh() async {
        refreshCount += 1
        await fetchUpdates(scanningAlbums: true)
        guard !isStopped else { return }
        rebuildFeed()
    }

    /// Pull-to-refresh away from the feed: fetches what the other member did, the space and the
    /// photo list, and leaves the feed and the stories exactly as they were dealt. A changed
    /// library shows up as `hasNewPhotos`, as it does when it arrives on its own.
    ///
    /// With `scanningAlbums` the server reads the albums again first, which takes a few seconds
    /// and is what brings in a photo added a minute ago; without it the server answers from the
    /// list it already has.
    public func fetchUpdates(scanningAlbums: Bool = false) async {
        // A pull the member asked for fetches everything, which repairs whatever the
        // incremental pulls missed.
        await engine?.pullEverythingNext()
        // The space is the shell's to ask for; a pull the member asked for asks for it too.
        async let space: Void = context.refreshSpace()
        await loadRemote(manifest: scanningAlbums ? .afterScan : .now)
        await space
    }

    /// Asks Google Photos for the albums again, for when a photo was just added.
    public func rescanAlbums() async throws {
        guard !isStopped else { return }
        _ = try await api.refreshManifest()
        await loadRemote()
        rebuildFeed()
    }

    /// Links a shared Google Photos album to the space. The server reads it before it answers,
    /// which can take a minute for a large one; when this returns the feed holds its photos.
    /// Throws what the server said when the link does not open a shared album.
    public func addAlbum(url: String) async throws {
        guard !isStopped else { return }
        try await api.addAlbum(url: url.trimmingCharacters(in: .whitespacesAndNewlines))
        await loadRemote()
        rebuildFeed()
    }

    /// Takes a shared album out of the space. Its photos leave the feed unless another album
    /// has them too; likes and comments on them are kept on the server.
    public func removeAlbum(id: String) async throws {
        guard !isStopped else { return }
        try await api.removeAlbum(id: id)
        await loadRemote()
        rebuildFeed()
    }


    /// When a load asks the server for the photo list.
    private enum ManifestCheck {
        /// Only when the copy held is old, or a second ask is owed.
        case whenDue
        case now
        /// Has the server read the albums again first.
        case afterScan
    }

    /// What `work` returned or threw, for requests that run side by side and are judged together.
    private nonisolated static func outcome<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    private func loadRemote(manifest check: ManifestCheck = .now) async {
        guard let engine, !isStopped else { return }
        let api = api
        async let syncAnswer = InstaDuckModel.outcome { try await engine.sync() }
        var manifestResult: Result<ManifestFetch, Error>?
        // A second ask only settles things when it comes soon after the first. One that comes
        // after the copy has gone old again is a first ask, and is owed a second of its own.
        let isFollowUp = check == .whenDue && manifestFollowUpOwed && !manifestIsStale
        if check != .whenDue || manifestFollowUpOwed || manifestIsStale {
            if check == .afterScan {
                // Best effort: offline, or with Google not answering, the list the server has still loads.
                _ = try? await api.refreshManifest()
            }
            do {
                manifestResult = .success(try await api.manifest(ifNoneMatch: etag))
            } catch {
                manifestResult = .failure(error)
            }
        }
        let syncOutcome = await syncAnswer
        let pulled = await engine.state
        // The space may have been left while the requests were out.
        guard !isStopped else { return }
        // Either answer can say this phone is no longer let in. That is not for the feed to
        // judge: the shell asks the space itself, and only that answer ends a session. If it
        // did, or someone else holds the phone by now, the answers are of no use; `stop()`
        // follows an ended session and may not have been called yet.
        let failures = [syncOutcome.failure, manifestResult?.failure].compactMap { $0 as? APIError }
        if let refusal = failures.first(where: { $0 == .unauthorized || $0.isNotMember }) {
            let isOver = await context.sessionWasRefused(refusal)
            guard !isOver, !isStopped else {
                isLoadingLibrary = false
                return
            }
        }
        // The engine's stream delivers the same state a moment later; a feed or a tray dealt
        // below must already see the likes that were just pulled.
        if pulled != social { social = pulled }


        switch manifestResult {
        case .success(.manifest(let manifest, let newTag)):
            manifestWasChecked(followUpOwed: !isFollowUp && check != .afterScan)
            etag = newTag
            try? store.save(Store.CachedManifest(manifest: manifest, etag: newTag), to: .manifest)
            let hadFeed = !feed.isEmpty
            let changed = manifest.version != library.version
            await adopt(manifest)
            libraryError = nil
            isLoadingLibrary = false
            if !hadFeed {
                rebuildFeed()
            } else if changed {
                hasNewPhotos = true
            }
        case .success(.notModified):
            manifestWasChecked(followUpOwed: !isFollowUp && check != .afterScan)
            libraryError = nil
            isLoadingLibrary = false
        case .failure(let error):
            isLoadingLibrary = false
            // A space without an album has no photos to fail to load: the feed keeps asking
            // for a link, and the attempt to add one says when the phone is offline.
            if library.photos.isEmpty, !needsAlbum {
                libraryError = InstaDuckModel.describe(error)
            }
        case nil:
            break
        }
    }

    private var manifestIsStale: Bool {
        guard let manifestCheckedAt else { return true }
        return now.timeIntervalSince(manifestCheckedAt) > manifestMaxAge
    }

    /// The server answers from the list it has, and only then, when that list is old, reads the
    /// albums again. So the answer to one ask can be out of date the moment it arrives, and a
    /// second ask on the next poll picks up what the first set in motion. After a scan the
    /// answer is current and there is nothing to wait for.
    private func manifestWasChecked(followUpOwed: Bool) {
        manifestCheckedAt = now
        manifestFollowUpOwed = followUpOwed
    }

    /// Building a library clusters every photo, so it happens off the main thread.
    private func adopt(_ manifest: Manifest) async {
        adoptions += 1
        let adoption = adoptions
        let built = await Task.detached(priority: .userInitiated) { () -> (PhotoLibrary, SearchIndex) in
            let library = PhotoLibrary(manifest: manifest)
            return (library, SearchIndex(library: library))
        }.value
        // Loads overlap, and a long list takes longer to build than a short one. The list asked
        // for last is the one the cache and its tag are of, so it is the one to show: an earlier
        // one that finishes later would stay on screen until the server's list changed again.
        guard adoption == adoptions else { return }
        setLibrary(built.0, built.1)
    }

    private func setLibrary(_ library: PhotoLibrary, _ search: SearchIndex) {
        self.library = library
        self.search = search
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case APIError.transport: return "You're offline. Connect to the internet to load your photos."
        case APIError.rateLimited: return "Too many requests right now. Try again in a little while."
        default: return "We couldn't load your photos. Pull down to try again."
        }
    }

    // MARK: App lifecycle

    /// True while the app is in the foreground and this member holds the phone.
    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            guard isStarted, !isStopped else { return }
            beginVisit()
            // A feed left open since this morning (or yesterday) is dealt again.
            if let feedClock, feedClock != ViewerClock(now: now, timeZone: timeZone) {
                rebuildFeed()
            }
            // While the seat is still opening, its first load is the poll; `load` starts the rest.
            if !firstLoadIsOwed { startPolling(fullPull: true) }
        } else {
            polling?.cancel()
            polling = nil
            saveImpressions()
        }
    }

    /// `loadFirst` is false when a load has only just finished, so the first poll waits its turn.
    private func startPolling(loadFirst: Bool = true, fullPull: Bool = false) {
        polling?.cancel()
        let interval = UInt64(pollInterval * 1_000_000_000)
        polling = Task { [weak self] in
            // Back in the foreground, possibly days after launch: pull everything once, which
            // repairs whatever the incremental pulls missed in the meantime.
            if fullPull { await self?.engine?.pullEverythingNext() }
            if !loadFirst { try? await Task.sleep(nanoseconds: interval) }
            while !Task.isCancelled {
                // A model that is gone has nothing left to poll for.
                guard await self?.loadRemote(manifest: .whenDue) != nil else { return }
                try? await Task.sleep(nanoseconds: interval)
            }
        }
    }

    // MARK: Feed

    public func setFeedMode(_ mode: FeedMode) {
        guard mode != feedMode else { return }
        feedMode = mode
        settings.feedMode = mode
        saveSettings()
        rebuildFeed()
    }

    /// Applies a library that arrived while the reader was scrolling.
    public func showNewPhotos() {
        rebuildFeed()
    }

    private func rebuildFeed() {
        guard isStarted, !isStopped else { return }
        let me = me
        let now = now
        let zone = timeZone
        let clock = ViewerClock(now: now, timeZone: zone)
        let liked = Set(social.likedPhotos)
        let context = FeedContext(
            now: now, timeZone: zone, refreshCount: refreshCount,
            // On the first day there is no earlier visit; what arrived since the first open is new.
            lastVisit: settings.lastVisit ?? settings.visitStart,
            impressions: impressions, likedKeys: liked
        )
        let dealt = FeedEngine.feed(library: library, mode: feedMode, context: context)
        // A timeline that comes back the same leaves the reader where they are.
        if dealt != feed {
            feed = dealt
            feedGeneration += 1
        }

        // The tray is dealt once a day, from the likes of that moment. A like made since would
        // pick other photos and other reels, and bring back as unseen what was already watched.
        if storyDeal?.member != me || storyDeal?.day != clock.today || storyDeal?.libraryVersion != library.version {
            let deal = Store.StoryDeal(member: me, day: clock.today, libraryVersion: library.version, likedKeys: liked)
            storyDeal = deal
            try? store.save(deal, to: .storyDeal)
        }
        let tray = StoriesEngine.reels(
            library: library, now: now, timeZone: zone, likedKeys: storyDeal?.likedKeys ?? liked,
            lastVisit: settings.lastVisit
        )
        // Watched reels go to the back, as they do when the tray is next dealt.
        reels = tray.filter { !isSeen($0) } + tray.filter { isSeen($0) }
        feedClock = clock
        impressedThisBuild = []
        hasNewPhotos = false
    }

    /// A post stayed on screen long enough to count as seen; For You shows it less eagerly next
    /// time. For You weighs timeline posts, so a hero photo counts against the moment it was cut
    /// from. A collection samples many moments and counts against none of them.
    public func recordImpression(of post: Post) {
        switch post.kind {
        case .moment:
            countImpression(of: post.id)
        case .single:
            if let moment = library.timelinePost(containing: post.photos[0].key) { countImpression(of: moment.id) }
        case .collection:
            break
        }
    }

    /// The same, for a caller that holds only the id of a post in the feed.
    public func recordImpression(of post: Post.ID) {
        for case .post(let shown) in feed where shown.id == post {
            recordImpression(of: shown)
            return
        }
    }

    /// `post` is the id of a timeline post.
    private func countImpression(of post: Post.ID) {
        guard impressedThisBuild.insert(post).inserted else { return }
        var impression = impressions[post] ?? FeedContext.Impression(count: 0, lastSeen: now)
        impression.count += 1
        impression.lastSeen = now
        impressions[post] = impression
        impressionsDirty = true
        if impressedThisBuild.count % 10 == 0 { saveImpressions() }
    }

    private func saveImpressions() {
        guard impressionsDirty, !isStopped else { return }
        impressionsDirty = false
        try? store.save(impressions, to: .impressions)
    }

    /// Like every write of this model, it does nothing once the model is stopped: its folder
    /// may be gone by then, and a file written now would be found by whoever joins next.
    private func saveSettings() {
        guard !isStopped else { return }
        try? store.save(settings, to: .settings)
    }

    // MARK: Stories

    public func isSeen(_ reel: StoryReel) -> Bool {
        storySeen.seenPhotos(in: reel.id, at: now).isSuperset(of: reel.photos.map(\.key))
    }

    /// Where to resume a reel: its first unwatched photo, or the start once all are watched.
    public func resumeIndex(in reel: StoryReel) -> Int {
        let seen = storySeen.seenPhotos(in: reel.id, at: now)
        return reel.photos.firstIndex { !seen.contains($0.key) } ?? 0
    }

    public func markSeen(_ photo: PhotoKey, in reel: StoryReel) {
        guard !storySeen.seenPhotos(in: reel.id, at: now).contains(photo) else { return }
        storySeen.markSeen(photo, in: reel.id, at: now)
        guard !isStopped else { return }
        try? store.save(storySeen, to: .storySeen)
    }

    // MARK: Likes, saves, comments, captions

    public func isLiked(_ post: Post) -> Bool {
        social.isLiked(post.photos.map(\.key))
    }

    public func isSaved(_ post: Post) -> Bool {
        social.isSaved(post.photos.map(\.key))
    }

    /// The caption the couple wrote, or else the generated one.
    public func caption(for post: Post) -> String? {
        social.caption(for: post.photos.map(\.key)) ?? post.caption
    }

    /// `tapped` is the photo that was on screen, which is the one that gets the like.
    public func setLike(_ on: Bool, photos: [PhotoKey], tapped: PhotoKey? = nil) {
        perform { $0.likeActions(for: photos, on: on, tapped: tapped) }
    }

    public func setSaved(_ on: Bool, photos: [PhotoKey]) {
        perform { $0.saveActions(for: photos, on: on) }
    }

    public func addComment(_ text: String, on photo: PhotoKey) {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(InstaDuckModel.maxCommentLength))
        guard !text.isEmpty else { return }
        let comment = Comment(
            id: UUID().uuidString.lowercased(), photo: photo, author: me, text: text, createdAt: now
        )
        perform { _ in [.putComment(comment)] }
    }

    public func deleteComment(_ id: Comment.ID) {
        perform { _ in [.deleteComment(id: id)] }
    }

    public func setCommentLiked(_ on: Bool, comment: Comment.ID) {
        perform { state in state.isCommentLiked(comment) == on ? [] : [.setCommentLike(comment: comment, on: on)] }
    }

    /// Empty text goes back to the generated caption.
    public func setCaption(_ text: String, on photo: PhotoKey) {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(InstaDuckModel.maxCaptionLength))
        perform { _ in [.setCaption(photo: photo, text: text)] }
    }

    public static let maxCommentLength = 1000
    public static let maxCaptionLength = 2000

    /// Decides what to do against the engine's own state, so two quick taps cannot both act on
    /// the same stale copy; the result comes back through `engine.states`.
    private func perform(_ actions: @escaping @Sendable (SocialState) -> [PendingMutation.Action]) {
        guard let engine else { return }
        Task {
            await engine.enqueue(actions)
            try? await engine.sync()
        }
    }

    // MARK: Writes that did not go through

    /// Likes, comments and captions the server kept failing on, set aside so that later ones
    /// could go out. Their effect is not shown. Each stays until it is sent again or dismissed,
    /// or until the member does the same thing again.
    public var parkedWrites: [PendingMutation] {
        social.parked
    }

    /// Queues a parked write again, as if the member had made it now.
    public func retryParked(_ id: PendingMutation.ID) {
        guard let engine else { return }
        Task {
            await engine.retryParked(id)
            try? await engine.sync()
        }
    }

    /// Forgets a parked write the member has seen.
    public func dismissParked(_ id: PendingMutation.ID) {
        guard let engine else { return }
        Task { await engine.dismissParked(id) }
    }

    // MARK: Activity

    public var unreadActivityCount: Int {
        social.unreadActivityCount(since: lastSeenActivity)
    }

    /// Call when the Activity list is shown and again when it goes away.
    public func markActivitySeen() {
        // Up to what was on screen, in the server's time, not up to this phone's clock: something
        // the partner did earlier that has not arrived yet must still count as new when it does.
        guard let newest = social.activity().first?.at, newest != lastSeenActivity else { return }
        lastSeenActivity = newest
        settings.lastSeenActivity = newest
        saveSettings()
    }

    // MARK: Collections for the profile

    /// Every post, newest first.
    public var gridPosts: [Post] {
        library.timeline.reversed()
    }

    public var savedPhotos: [Photo] {
        social.savedPhotos.compactMap(library.photo(for:))
    }

    public var likedPhotos: [Photo] {
        social.likedPhotos.compactMap(library.photo(for:))
    }

    /// The timeline post a photo belongs to, for opening it from a grid.
    public func post(containing photo: PhotoKey) -> Post? {
        library.timelinePost(containing: photo)
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
