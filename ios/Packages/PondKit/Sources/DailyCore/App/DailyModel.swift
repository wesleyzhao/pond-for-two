import Foundation
import Observation
import PondCore

extension Daily {
    /// What the shell registers: the tile's name and glyph, and how the model is made for
    /// whoever holds the phone.
    public static let descriptor = MiniAppDescriptor(id: MiniAppID(miniAppID), title: DailyWords.title, symbol: "camera.aperture") {
        DailyModel($0)
    }
}

/// Ripple as its screens read it, behind the shell's seam (`MiniAppModel`).
///
/// Everything is worked out from the records when it is read: the posts (`Daily.posts`), the
/// window (`Daily.windows`), the days whose moment is fixed (`Daily.moments`), the notes and
/// hearts (`Daily.notes`) and the day the space's Ripple began (`Daily.starts`). The rules are DailyCore's pure functions (`DailyBoard`,
/// `DailyPhase`, `DailyHistory`, `DailyWords`), so this class only gathers and writes.
///
/// What this phone keeps for itself in the mini app's folder, one file per member: the
/// camera's step (`DailyCapture`), the days whose reveal has been seen, and the posts on
/// their way with their photos (`DailyOutgoing`).
///
/// Time: `now` is the clock as the screens last read it. While the app is in front a timer
/// moves it at every change a screen shows (the moment, the end of the five minutes, the
/// round closing) and at least once a minute; a screen that counts seconds reads the clock
/// itself. Nothing runs in the background: notifications are planned by `notifications(from:)`,
/// and the shell schedules them (PLAN, pull request 9).
@MainActor
@Observable
public final class DailyModel: MiniAppModel {
    @ObservationIgnored private let context: MiniAppContext
    @ObservationIgnored private let joined: @MainActor () -> Bool
    @ObservationIgnored private let firstWeekday: Int

    /// The clock as the screens last read it.
    public private(set) var now: Date
    /// The camera's step and what it has taken.
    public private(set) var capture = DailyCapture()
    /// The step whose photo the camera could not take (`photoCouldNotBeTaken`), until a photo
    /// is taken or the camera starts again. Not kept: a relaunch simply tries again.
    private var failedStep: DailyCapture.Step?
    /// The day a link asked to open (`pond://daily/2026-12-20`); the root pushes it and sets
    /// it back to nil.
    public var openedDay: DayStamp?
    /// Days whose reveal has been seen on this phone, by key.
    private var seen: Set<String> = []
    /// Posts on their way, by day key.
    private var outgoing: [String: DailyOutgoing] = [:]
    /// Days whose post could not be sent because the space was full until the round closed.
    private var unsentForFullSpace: Set<String> = []
    /// Days a second post of yours was meant for and not sent, because the day already had
    /// yours (a post held offline that turned out to belong to it), by key.
    private var secondNotSent: Set<String> = []

    /// True while the app is in front and this seat is in use (`setActive`).
    public private(set) var isActive = false
    /// True while Ripple is the mini app on screen (`setInFront`).
    public private(set) var isInFront = false

    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored private var isHurrying = false
    /// When a post refused because the space was full is sent again, by day key.
    @ObservationIgnored private var spaceFullRetryAt: [String: Date] = [:]
    /// Writes and reads of the camera's photos, in order and off the main thread. One queue
    /// for every model, so a model made after a relaunch reads what the last one wrote.
    private static let photoQueue = DispatchQueue(label: "com.wesleyzhao.pond.daily.capture")
    private var photoQueue: DispatchQueue { Self.photoQueue }

    /// - Parameters:
    ///   - firstWeekday: the first day of a week on the phone (`Calendar.firstWeekday`), for
    ///     the week strip and the calendar.
    ///   - partnerHasJoined: whether the partner has a phone in the space. Devices arrive with
    ///     pull request 9; until then the shell knows of none, and a space with a second member
    ///     counts as joined.
    public init(
        _ context: MiniAppContext, firstWeekday: Int = Calendar.current.firstWeekday,
        partnerHasJoined: @escaping @MainActor () -> Bool = { true }
    ) {
        self.context = context
        self.firstWeekday = firstWeekday
        joined = partnerHasJoined
        now = context.now()
    }

    private var records: Records { context.records }
    private var me: MemberID { context.session.me }

    // MARK: Documents of this phone

    private var captureFile: Store.Document<DailyCapture> { Store.Document(name: "capture-\(me.rawValue)") }
    private var seenFile: Store.Document<[String]> { Store.Document(name: "seen-\(me.rawValue)") }
    private var outgoingFile: Store.Document<[String: DailyOutgoing]> { Store.Document(name: "outgoing-\(me.rawValue)") }
    private var unsentFile: Store.Document<[String]> { Store.Document(name: "unsent-\(me.rawValue)") }
    private var secondFile: Store.Document<[String]> { Store.Document(name: "second-\(me.rawValue)") }
    private var backPhotoFile: Store.Document<DailyCapture.Photo> { Store.Document(name: "capture-back-\(me.rawValue)") }
    private var frontPhotoFile: Store.Document<DailyCapture.Photo> { Store.Document(name: "capture-front-\(me.rawValue)") }

    // MARK: The seam

    /// Reads what the phone holds. No network.
    public func start() async {
        guard !isStopped else { return }
        isStarted = true
        let saved = context.store.load(captureFile) ?? DailyCapture()
        let store = context.store
        let backFile = backPhotoFile
        let frontFile = frontPhotoFile
        // Through the queue the photos are written on, so a write still under way is read.
        let photos = photoQueue.sync { (store.load(backFile), store.load(frontFile)) }
        capture = saved.restoring(back: photos.0, front: photos.1)
        failedStep = nil
        seen = Set(context.store.load(seenFile) ?? [])
        outgoing = context.store.load(outgoingFile) ?? [:]
        unsentForFullSpace = Set(context.store.load(unsentFile) ?? [])
        secondNotSent = Set(context.store.load(secondFile) ?? [])
        now = context.now()
        if listener == nil {
            let changes = records.changes()
            listener = Task { [weak self] in
                for await _ in changes { self?.tidy() }
            }
        }
    }

    /// The records are synced by the shell beside this call. Here the model writes the day
    /// the space's Ripple began, if no phone has yet, and tidies what it keeps.
    public func load() async {
        guard isStarted, !isStopped else { return }
        tick()
        writeStartIfMissing()
    }

    public func setActive(_ active: Bool) {
        guard !isStopped, active != isActive else { return }
        isActive = active
        ticker?.cancel()
        ticker = nil
        guard active, isStarted else {
            updateHurry()
            return
        }
        tick()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.secondsUntilNextChange() else { return }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
    }

    /// Nothing more is written. The shell removes the folder afterwards.
    public func stop() async {
        guard !isStopped else { return }
        if isHurrying {
            isHurrying = false
            records.relax()
        }
        isStopped = true
        // A photo still being written lands before the shell removes the folder.
        photoQueue.sync {}
        ticker?.cancel()
        ticker = nil
        listener?.cancel()
        listener = nil
    }

    /// `pond://daily` is the root; `pond://daily/2026-12-20` opens that day.
    public func open(_ link: DeepLink) -> Bool {
        guard link.app.rawValue == Daily.miniAppID else { return false }
        guard let first = link.path.first else {
            openedDay = nil
            return true
        }
        guard link.path.count == 1, let day = Daily.day(fromKey: first) else { return false }
        openedDay = day
        return true
    }

    /// The switcher's tile: a dot while a round waits for your photo or a reveal waits to be
    /// seen, and one line of news.
    public var summary: MiniAppSummary {
        if needsUpdate { return MiniAppSummary(line: DailyWords.needsUpdateLine) }
        guard let board else { return MiniAppSummary() }
        let firstLook = board.shown.map { isFirstLook($0) } ?? false
        let badge = (board.shown?.phase.isDue ?? false) || firstLook ? 1 : 0
        return MiniAppSummary(badge: badge, line: words.glance(for: board, firstLookPending: firstLook))
    }

    /// The moments and reminders from `now` on, from the space's first round. The shell
    /// schedules them; until pull request 9 it does not, and this is the seam it will use.
    public func notifications(from now: Date) -> [PlannedNotification] {
        guard let schedule else { return [] }
        let ledger = ledger
        let first = DailyBoard.firstDay(startDay, now: now, schedule: schedule, ledger: ledger)
        let posted = Set(ledger.mine.compactMap { Daily.day(fromKey: $0.key) })
        return DailyNotificationPlan.plan(now: now, schedule: schedule, postedDays: posted)
            .filter { $0.day >= first }
            .map { planned in
                PlannedNotification(
                    id: planned.id, fireAt: planned.fireAt, title: DailyWords.title,
                    body: planned.kind == .moment ? "Time for today's Ripple" : "Today's Ripple is still open. A late one still counts.",
                    link: DeepLink(app: MiniAppID(Daily.miniAppID), path: [Daily.key(for: planned.day)])
                )
            }
    }

    // MARK: Time

    /// Reads the clock again, and tidies what the phone keeps. The timer calls it; a test
    /// calls it after moving the clock.
    public func tick() {
        guard !isStopped else { return }
        now = context.now()
        tidy()
    }

    // MARK: On screen

    /// Whether Ripple is the mini app on screen. The root view says so; the model hurries the
    /// sync while the waiting screen is seen, and spends a first look only while it is.
    public func setInFront(_ inFront: Bool) {
        guard !isStopped, inFront != isInFront else { return }
        isInFront = inFront
        updateHurry()
    }

    /// Whether the member can see Ripple now: the app is in front, this seat is in use and
    /// Ripple is the mini app on screen.
    public var isSeen: Bool {
        isStarted && isActive && isInFront && !isStopped
    }

    /// Hurries the sync while "Waiting for Miles" is seen (experience 7.1), and relaxes it
    /// when it is not.
    private func updateHurry() {
        guard !isStopped else { return }
        var isWaiting = false
        if isSeen, partnerHasJoined, case .waiting? = board?.shown?.phase { isWaiting = true }
        if isWaiting, !isHurrying {
            isHurrying = true
            records.hurry()
        } else if !isWaiting, isHurrying {
            isHurrying = false
            records.relax()
        }
    }

    /// Seconds to the next instant a screen changes at, at least 1 and at most 60.
    private func secondsUntilNextChange() -> TimeInterval? {
        guard !isStopped else { return nil }
        let current = context.now()
        var next = current.addingTimeInterval(60)
        if let schedule {
            let open = schedule.openRound(at: current)
            for instant in [open.onTimeUntil, open.closesAt] where instant > current { next = min(next, instant) }
        }
        return min(60, max(1, next.timeIntervalSince(current) + 0.05))
    }

    // MARK: What is read

    /// The couple's window, the default one until either has set it.
    public var window: DailyWindow {
        records.get(Daily.windows, key: Daily.windowKey)?.value?.normalized ?? DailyWindow()
    }

    /// The minute of every day whose moment is fixed. A record whose key is not a moment
    /// key, or whose value is not a minute of a day, is left out on its own.
    ///
    /// A record counts only when `DailyFixedMoment.counts` says so: not when written before
    /// the day before its day began. The phone's own clock plays no part. Of a day's records
    /// that count, the one the server stamped first decides the day (`DailyMomentRecords`).
    public var fixedMoments: [DayStamp: Int] {
        momentRecords.fixed
    }

    /// The days decided by a record that counts, readable or not: none is written again.
    private var takenMomentDays: Set<DayStamp> {
        momentRecords.decided
    }

    /// The latest time heard from the server: its clock in the last reply since launch, or a
    /// stamp on a record of Ripple's this phone has pulled, which a phone offline since launch
    /// still has. A time that has surely come, whatever this phone's clock says. Nil before
    /// the first sync.
    private var latestServerStamp: Date? {
        var stamps = records.serverTime.map { [$0] } ?? []
        func add<Value>(_ collection: RecordCollection<Value>) {
            stamps += records.all(collection).filter { !$0.isPending }.map(\.editedAt)
        }
        add(Daily.moments)
        add(Daily.posts)
        add(Daily.windows)
        add(Daily.notes)
        add(Daily.starts)
        return stamps.max()
    }

    private var momentRecords: DailyMomentRecords {
        DailyMomentRecords(
            records.all(Daily.moments).map { .init(key: $0.key, value: $0.value, writtenAt: $0.editedAt, isPending: $0.isPending) },
            members: Set(context.space?.members.map(\.id) ?? []), zone: zone
        )
    }

    /// True when a newer build wrote the window or a fixed moment in a shape this build does
    /// not read. Then this build cannot know when the moments are: it shows no round, posts
    /// nothing and plans no notification, and the root asks to update Pond.
    ///
    /// Only where it decides something, and never for good: the window decides every day not
    /// fixed, and a newer build that wrote it can write it again. A fixed moment decides one
    /// day, so a newer one asks only while that day is yesterday, today or tomorrow, and only
    /// if it would count (`DailyFixedMoment.counts`); a record whose key is not a day asks
    /// nothing.
    public var needsUpdate: Bool {
        if records.get(Daily.windows, key: Daily.windowKey)?.needsUpdate == true { return true }
        let today = WallClock.day(at: now, in: zone)
        return records.all(Daily.moments).contains { record in
            guard record.needsUpdate, let day = Daily.moment(fromKey: record.key)?.day else { return false }
            return day >= today.adding(days: -1) && DailyFixedMoment.counts(for: day, writtenAt: record.editedAt, in: zone)
        }
    }

    /// The space's time zone.
    public var zone: TimeZone { context.spaceTimeZone }

    /// When the couple's moments are. Nil until the space has been fetched (the moment
    /// depends on the space's id as the server spells it), and while `needsUpdate`.
    public var schedule: DailySchedule? {
        guard let space = context.space, !needsUpdate else { return nil }
        return DailySchedule(space: space.id, window: window, zone: zone, fixed: fixedMoments)
    }

    /// The first day recorded in `Daily.starts`, if a phone has written one.
    ///
    /// The record is written once and never replaced, so one this build cannot read (a newer
    /// shape, or garbage) must not leave the space without a first day: then the first day is
    /// the one the record would have named when it was written, from its server time.
    private var startDay: DayStamp? {
        guard let record = records.get(Daily.starts, key: Daily.startKey) else { return nil }
        if let day = record.value?.firstDay { return day }
        guard let space = context.space, !needsUpdate else { return nil }
        let schedule = DailySchedule(space: space.id, window: window, zone: zone, fixed: fixedMoments)
        return DailyStart.next(at: record.editedAt, schedule: schedule).firstDay
    }

    /// The space's first round as the screens count it (`DailyBoard.firstDay`).
    public var firstDay: DayStamp? {
        guard let schedule else { return nil }
        return DailyBoard.firstDay(startDay, now: now, schedule: schedule, ledger: ledger)
    }

    /// The partner, when the space has one.
    public var partner: Member? { context.partner }

    /// The member holding the phone.
    public var myself: Member { context.me }

    /// Whether the partner has a phone in the space.
    public var partnerHasJoined: Bool { joined() }

    /// The invite, for "Share invite" while the partner has not joined.
    public var invite: String { context.session.invite.description }

    /// The words of every screen, with the partner's name and the space's zone.
    public var words: DailyWords {
        DailyWords(partner: partner?.name ?? "", zone: zone, partnerHasJoined: partnerHasJoined)
    }

    /// The first weekday the calendar and the week strip start on.
    public var weekStartsOn: Int { firstWeekday }

    /// Everything the records say about posts, before any rule is applied.
    public var ledger: DailyLedger {
        let all = records.all(Daily.posts)
        var ledger = DailyLedger(isOffline: records.status == .offline)
        var mineKeys: Set<String> = []
        for record in all {
            let entry = DailyPostEntry(key: record.key, post: record.value)
            if record.owner == me {
                ledger.mine.append(entry)
                mineKeys.insert(record.key)
                if record.isPending, let day = Daily.day(fromKey: record.key) { ledger.pending.insert(day) }
            } else if record.owner != nil {
                ledger.theirs.append(entry)
                if let day = Daily.day(fromKey: record.key) {
                    ledger.partnerPostedAt[day] = min(ledger.partnerPostedAt[day] ?? record.editedAt, record.editedAt)
                }
            }
        }
        // A post waiting to be placed counts as yours, on its way, on the day it was taken for.
        for (key, leaving) in outgoing where leaving.isHeld == true && !mineKeys.contains(key) {
            guard let day = Daily.day(fromKey: key) else { continue }
            ledger.mine.append(DailyPostEntry(key: key, post: leaving.post))
            ledger.pending.insert(day)
            mineKeys.insert(key)
        }
        ledger.unsentForFullSpace = Set(unsentForFullSpace.compactMap(Daily.day(fromKey:)))
        ledger.secondNotSent = Set(secondNotSent.compactMap(Daily.day(fromKey:)))
        for failure in records.failures(in: Daily.posts) where failure.kind == .rejected && failure.record.owner == me.rawValue {
            guard !mineKeys.contains(failure.record.key), let day = Daily.day(fromKey: failure.record.key) else { continue }
            if let post = outgoing[failure.record.key]?.post ?? failure.value(in: Daily.posts) {
                ledger.notSent[day] = post
                if failure.isSpaceFull { ledger.spaceFull.insert(day) }
            }
        }
        return ledger
    }

    /// What the root shows. Nil until the space has been fetched.
    public var board: DailyBoard? {
        guard let schedule else { return nil }
        return DailyBoard.make(now: now, schedule: schedule, ledger: ledger, firstDay: startDay)
    }

    /// One day's round, for a day opened from the history.
    public func round(on day: DayStamp) -> DailyRoundView? {
        rounds(on: [day])[day]
    }

    /// The rounds of several days at once, from one reading of the records: what a week or
    /// a month of cells draws from.
    public func rounds(on days: [DayStamp]) -> [DayStamp: DailyRoundView] {
        guard let schedule else { return [:] }
        let ledger = ledger
        let first = startDay
        var rounds: [DayStamp: DailyRoundView] = [:]
        for day in days {
            rounds[day] = DailyBoard.roundView(day, at: now, schedule: schedule, ledger: ledger, firstDay: first)
        }
        return rounds
    }

    /// The days the open round's day is reached by: today's, or yesterday's before today's
    /// moment.
    public var openDay: DayStamp? {
        schedule?.openRound(at: now).day
    }

    /// The three numbers of the history.
    public var stats: DailyStats {
        guard let openDay else { return DailyStats(streak: 0, longestRun: 0, bothPosted: 0) }
        return DailyStats(days: ledger.deliveredDays(through: openDay), openDay: openDay)
    }

    /// The month the open round is in.
    public var currentMonth: DailyMonthID {
        DailyMonthID(containing: schedule?.day(at: now) ?? context.today)
    }

    /// The month of the space's first round, before which there is nothing to page to.
    public var firstMonth: DailyMonthID {
        firstDay.map { DailyMonthID(containing: $0) } ?? currentMonth
    }

    /// One month of the calendar.
    public func month(_ id: DailyMonthID) -> DailyMonth? {
        guard let openDay else { return nil }
        return DailyMonth(id, days: ledger.cellDays(through: openDay), openDay: openDay, firstDay: firstDay, calendar: calendar)
    }

    /// How many days of `month` you both posted, up to now.
    public func together(in month: DailyMonthID) -> Int {
        guard let openDay else { return 0 }
        return DailyStats.together(in: month, days: ledger.deliveredDays(through: openDay), openDay: openDay)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    // MARK: The reveal

    /// Whether `view` is a pair both posted that this phone has not shown yet: the first look
    /// sharpens it out of a blur.
    public func isFirstLook(_ view: DailyRoundView) -> Bool {
        guard case .together = view.phase else { return false }
        return !seen.contains(Daily.key(for: view.day))
    }

    /// The pair of `day` has been seen; later visits show it sharp at once.
    /// Counts only while the member can see Ripple (`isSeen`): a pair that arrives while
    /// another mini app, or another app, is in front keeps its first look.
    /// - Returns: whether the day is now remembered as seen.
    @discardableResult
    public func markSeen(_ day: DayStamp) -> Bool {
        guard isSeen, seen.insert(Daily.key(for: day)).inserted else { return false }
        try? context.store.save(seen.sorted(), to: seenFile)
        return true
    }

    // MARK: The camera

    /// The clock as it reads right now, for a screen that counts seconds ("1:42 left to be on
    /// time"). It is the context's clock, so a picture taken with a stopped clock stays still.
    public func readClock() -> Date {
        context.now()
    }

    /// The camera took a photo: the back one, then the front one.
    ///
    /// The step, with the photo's new id, is written first; the photo is written after it,
    /// off the main thread, under that id. An app killed in between finds a photo with another
    /// id, or none, and the camera starts again: never a pair of one photo and another's time.
    public func captured(_ photo: Data, contentType: String = "image/jpeg") {
        guard !isStopped else { return }
        let step = capture.step
        let id = UUID()
        capture.captured(photo, id: id, contentType: contentType, at: context.now())
        guard capture.step != step else { return }
        saveCapture()
        let file = step == .back ? backPhotoFile : frontPhotoFile
        let store = context.store
        let saved = DailyCapture.Photo(id: id, data: photo)
        photoQueue.async { try? store.save(saved, to: file) }
    }

    /// The camera could not take the photo of this step. The screen says so, with "Try again"
    /// and, for the front photo, "Start over" (`lastPhotoFailed`).
    public func photoCouldNotBeTaken() {
        guard !isStopped else { return }
        failedStep = capture.step
    }

    /// Whether the photo of the step the camera is at could not be taken.
    public var lastPhotoFailed: Bool {
        failedStep != nil && failedStep == capture.step
    }

    /// "Retake": both photos are dropped and the camera starts again with the back one.
    public func retake() {
        guard !isStopped else { return }
        capture.retake()
        failedStep = nil
        saveCapture()
        removePhotos()
    }

    /// The caption as it is being typed.
    public func setCaption(_ caption: String) {
        guard !isStopped, caption != capture.caption else { return }
        capture.caption = String(caption.prefix(DailyPost.captionLimit))
        saveCapture()
    }

    /// The round a photo taken now would be for.
    public var captureRound: DailyRound? {
        guard let schedule else { return nil }
        return schedule.openRound(at: capture.takenAt ?? now)
    }

    /// Whether the photos in the camera were taken for a round that has closed since: they
    /// cannot be posted (a post's time must lie in its round), only taken again.
    public var captureIsStale: Bool {
        guard let takenAt = capture.takenAt, let schedule else { return false }
        return !schedule.openRound(at: takenAt).isOpen(at: now)
    }

    /// The step, the time and the caption: small, so it is written on every keystroke. The
    /// photos are written once each, by `captured`.
    private func saveCapture() {
        if capture.isEmpty && capture.step == .back {
            try? context.store.remove(captureFile)
        } else {
            try? context.store.save(capture.withoutPhotos, to: captureFile)
        }
    }

    private func removePhotos() {
        let store = context.store
        let backFile = backPhotoFile
        let frontFile = frontPhotoFile
        photoQueue.async {
            try? store.remove(backFile)
            try? store.remove(frontFile)
        }
    }

    /// Empties the camera, keeping what was typed when asked.
    private func emptyCamera(keepingCaption: Bool) {
        var fresh = DailyCapture()
        if keepingCaption { fresh.caption = capture.caption }
        capture = fresh
        failedStep = nil
        saveCapture()
        removePhotos()
    }

    /// "Post": the pair goes into the outbox with its photos, and the camera is emptied.
    /// - Returns: false, changing nothing, when there is no pair to post, the space is not
    ///   known yet, or you already have a post for that round (from another phone): then the
    ///   camera is emptied too.
    @discardableResult
    public func post() -> Bool {
        guard !isStopped, capture.isReady, let back = capture.back, let front = capture.front,
              let takenAt = capture.takenAt, let schedule else { return false }
        fixMoments()
        let round = schedule.openRound(at: takenAt)
        // Taken for a round that has closed since: the server would refuse it, and posting it
        // into that round would surprise the member. The photos are dropped; the screen says so.
        guard round.isOpen(at: context.now()) else {
            emptyCamera(keepingCaption: true)
            return false
        }
        let key = Daily.key(for: round.day)
        if records.get(Daily.posts, key: key) != nil {
            emptyCamera(keepingCaption: false)
            return false
        }
        if outgoing[key] != nil {
            emptyCamera(keepingCaption: false)
            return false
        }
        let post = DailyPost(back: UUID(), front: UUID(), takenAt: takenAt, in: round, typedCaption: capture.caption)
        guard (try? post.validate()) != nil else { return false }
        // Held until the phone has heard from the server since the photo was taken: its day is
        // then worked out against the moments both phones agree on (`placeHeldPosts`).
        let leaving = DailyOutgoing(day: round.day, post: post, back: back, front: front, contentType: capture.contentType, isHeld: true)
        outgoing[key] = leaving
        saveOutgoing()
        emptyCamera(keepingCaption: false)
        now = context.now()
        if placeHeldPosts() {
            saveOutgoing()
        } else {
            Task { [weak self] in
                guard let records = self?.records else { return }
                await records.sync()
                self?.tick()
            }
        }
        updateHurry()
        return true
    }

    /// How long a sync stays fresh enough to place a post taken after it. Moments are fixed
    /// an hour ahead, so a minute old view of them is the agreed one.
    static let placingFreshness: TimeInterval = 60

    /// Places every held post the phone now knows enough to place: once it has heard from the
    /// server no more than `placingFreshness` before the photo was taken, the post goes into
    /// the round its own time falls in under the moments as known now, with its lateness
    /// worked out again. A post taken offline, while a changed window made the phone guess
    /// the wrong round, so lands in the round both phones agree it was taken in. The first
    /// post of a day is the one kept: a later one for a day that already has yours is not
    /// sent, and that day says so (`DailyRoundView.secondNotSent`).
    /// - Returns: whether anything changed.
    @discardableResult
    private func placeHeldPosts() -> Bool {
        guard !isStopped, let schedule, let synced = records.lastSyncedAt else { return false }
        let held = outgoing.filter { $0.value.isHeld == true }
        let ready = held.filter { synced >= $0.value.post.takenAt.addingTimeInterval(-Self.placingFreshness) }
        // Oldest photo first, so the first one taken is the one a day keeps.
        let inOrder = ready.sorted { ($0.value.post.takenAt, $0.key) < ($1.value.post.takenAt, $1.key) }
        // Every post placed now leaves `outgoing` first, so none is mistaken for the day's
        // post. (A post is placed as soon as it is ready, before a later one can be taken, so
        // a ready post never meets a later one still held under its day.)
        for (key, _) in inOrder { outgoing[key] = nil }
        var changed = false
        for (_, leaving) in inOrder {
            let round = schedule.openRound(at: leaving.post.takenAt)
            let agreed = Daily.key(for: round.day)
            changed = true
            guard records.get(Daily.posts, key: agreed) == nil, outgoing[agreed] == nil else {
                // The day already has your post: the first one stays, and this one goes with
                // its photos, said once on that day.
                if secondNotSent.insert(agreed).inserted {
                    try? context.store.save(secondNotSent.sorted(), to: secondFile)
                }
                continue
            }
            let post = DailyPost(
                back: leaving.post.back, front: leaving.post.front, takenAt: leaving.post.takenAt, in: round,
                typedCaption: leaving.post.caption
            )
            let placed = DailyOutgoing(day: round.day, post: post, back: leaving.back, front: leaving.front, contentType: leaving.contentType)
            outgoing[agreed] = placed
            send(placed)
        }
        return changed
    }

    /// "Try again" on a post the server refused.
    @discardableResult
    public func retrySend(_ day: DayStamp) -> Bool {
        let key = Daily.key(for: day)
        guard !isStopped, let leaving = outgoing[key], records.get(Daily.posts, key: key) == nil else { return false }
        for failure in records.failures(in: Daily.posts) where failure.record.key == key && failure.record.owner == me.rawValue {
            records.dismiss(failure)
        }
        return send(leaving)
    }

    @discardableResult
    private func send(_ leaving: DailyOutgoing) -> Bool {
        let partnerPosted = records.all(Daily.posts).contains { $0.key == leaving.day && $0.owner != me && $0.owner != nil }
        let name = context.me.name
        let notify = name.isEmpty ? nil : Notify(
            title: DailyWords.title, body: DailyWords.postNotice(from: name, partnerPosted: partnerPosted),
            link: "pond://\(Daily.miniAppID)/\(leaving.day)"
        )
        return records.put(leaving.post, in: Daily.posts, key: leaving.day, notify: notify, attachments: leaving.attachments)
    }

    private func saveOutgoing() {
        if outgoing.isEmpty {
            try? context.store.remove(outgoingFile)
        } else {
            try? context.store.save(outgoing, to: outgoingFile)
        }
    }

    /// The bytes of a photo a post names: from the phone when it is one of yours on its way,
    /// otherwise from the records layer, which keeps what it fetched.
    public func photo(_ id: UUID) async -> Data? {
        guard !isStopped else { return nil }
        for leaving in outgoing.values {
            if leaving.post.back == id { return leaving.back }
            if leaving.post.front == id { return leaving.front }
        }
        return try? await records.media(id.uuidString.lowercased())?.data
    }

    // MARK: Notes and hearts

    /// The notes and hearts under `day`'s pair: empty until both posts can be seen.
    public func thread(on day: DayStamp) -> DailyThread {
        let dailyDay = openDay.flatMap { open in ledger.days(through: max(open, day)).first { $0.day == day } }
            ?? DailyDay(day: day, mine: .missing, theirs: .missing)
        let entries = records.all(Daily.notes).compactMap { record -> DailyNoteEntry? in
            guard let owner = record.owner, let note = record.value else { return nil }
            return DailyNoteEntry(key: record.key, author: owner, note: note, at: record.editedAt)
        }
        return DailyThread(under: dailyDay, from: entries)
    }

    /// Whether you have hearted the partner's photo of `day`.
    public func hasHearted(_ day: DayStamp) -> Bool {
        thread(on: day).heartedBy.contains(me)
    }

    /// Whether the partner has hearted your photo of `day`.
    public func partnerHearted(_ day: DayStamp) -> Bool {
        thread(on: day).heartedBy.contains { $0 != me }
    }

    /// Leaves a note under `day`'s pair.
    /// - Returns: false when there is nothing to say, or the pair cannot be seen.
    @discardableResult
    public func addNote(_ typed: String, on day: DayStamp) -> Bool {
        guard !isStopped, isRevealed(day), let note = DailyNote.text(typed, on: day), case let .text(text) = note.body else { return false }
        let name = context.me.name
        let notify = name.isEmpty ? nil : Notify(
            title: DailyWords.title, body: DailyWords.noteNotice(from: name, text: text), link: "pond://\(Daily.miniAppID)/\(Daily.key(for: day))"
        )
        return records.put(note, in: Daily.notes, key: UUID().uuidString.lowercased(), notify: notify)
    }

    /// Hearts the partner's photo of `day`, or takes the heart back. A heart taken back is
    /// every heart record of yours for the day, as a heart left on two phones is two.
    public func toggleHeart(on day: DayStamp) {
        guard !isStopped, isRevealed(day) else { return }
        let mine = thread(on: day).hearts.filter { $0.author == me }
        if mine.isEmpty {
            records.put(DailyNote(day: day, body: .heart), in: Daily.notes, key: UUID().uuidString.lowercased())
        } else {
            for heart in mine { records.delete(from: Daily.notes, key: heart.key.uuidString.lowercased()) }
        }
    }

    private func isRevealed(_ day: DayStamp) -> Bool {
        guard let view = round(on: day), case .together = view.phase else { return false }
        return true
    }

    // MARK: Settings

    /// Changes the couple's window, for both phones. Days whose moment has come, or comes
    /// within the hour under the old window or the new one, are fixed first with the time
    /// they have (`DailySchedule.daysToFix`): the change moves only the days after them.
    /// - Returns: false when the window cannot be used (`DailyWindow.validate()`).
    @discardableResult
    public func setWindow(_ window: DailyWindow) -> Bool {
        guard !isStopped, window.isValid, schedule != nil else { return false }
        guard !window.hasSameTimes(as: self.window) else { return true }
        fixMoments(changingTo: window)
        return records.put(DailyWindow(start: window.start, end: window.end), in: Daily.windows, key: Daily.windowKey)
    }

    /// Writes down the moment of every day that has come, or comes within the hour, and is
    /// not fixed yet; with `newWindow`, also of every day the new window would bring within
    /// the hour. Each is written once, and the first write for a day is the one kept.
    private func fixMoments(changingTo newWindow: DailyWindow? = nil) {
        guard !isStopped, let schedule, let first = firstDay else { return }
        // Bounded by the server's time, not this phone's clock: a clock running ahead would
        // otherwise spend days to come on records stamped too early to count for them. Before
        // the first sync there is no such time, and the window decides.
        guard let seen = latestServerStamp else { return }
        let known = momentRecords
        let days = schedule.daysToFix(
            at: context.now(), from: first, changingTo: newWindow, taken: known.decided,
            through: schedule.day(at: seen).adding(days: 1)
        )
        for (day, minute) in days.sorted(by: { $0.key < $1.key }) {
            guard let key = known.keyToWrite(for: day, me: me) else { continue }
            records.put(DailyFixedMoment(minute: minute), in: Daily.moments, key: key)
        }
    }

    // MARK: Housekeeping

    /// Writes the day the space's Ripple begins when no phone has, and forgets what is done:
    /// a delivered post's photos, and a refused start or post another write overtook.
    private func tidy() {
        guard isStarted, !isStopped else { return }
        fixMoments()
        var changed = placeHeldPosts()
        let current = context.now()
        for failure in records.failures(in: Daily.posts) where failure.isSpaceFull && failure.record.owner == me.rawValue {
            let key = failure.record.key
            guard let day = Daily.day(fromKey: key), let schedule else { continue }
            if schedule.round(on: day).closesAt <= current {
                // The round closed with the space still full: the post can no longer count,
                // so it and its photos go. The day reads as one you did not post.
                records.dismiss(failure)
                spaceFullRetryAt[key] = nil
                if outgoing.removeValue(forKey: key) != nil { changed = true }
                if unsentForFullSpace.insert(key).inserted {
                    try? context.store.save(unsentForFullSpace.sorted(), to: unsentFile)
                }
                continue
            }
            // Room may have been made since: send it again now and then, quietly.
            guard let due = spaceFullRetryAt[key] else {
                spaceFullRetryAt[key] = current.addingTimeInterval(Self.spaceFullRetry)
                continue
            }
            guard current >= due else { continue }
            spaceFullRetryAt[key] = current.addingTimeInterval(Self.spaceFullRetry)
            retrySend(day)
        }
        let refused = Set(records.failures(in: Daily.posts).filter { $0.record.owner == me.rawValue }.map(\.record.key))
        for (key, leaving) in outgoing where leaving.isHeld != true {
            if let record = records.get(Daily.posts, key: key) {
                guard !record.isPending else { continue }
            } else if refused.contains(key) {
                // Refused and still on screen as not sent: kept for "Try again".
                continue
            }
            // Delivered, or refused and dismissed: nothing will send these photos again.
            outgoing[key] = nil
            changed = true
        }
        if changed { saveOutgoing() }
        // A write the server kept another version of: the record shows what won, and there
        // is nothing to tell the member.
        for failure in records.failures(in: Daily.starts) { records.dismiss(failure) }
        for failure in records.failures(in: Daily.moments) { records.dismiss(failure) }
        for failure in records.failures(in: Daily.posts) where failure.kind == .conflict { records.dismiss(failure) }
        updateHurry()
    }

    /// How long after a post was refused for a full space it is sent again, and again after
    /// that, while its round is open.
    static let spaceFullRetry: TimeInterval = 30 * 60

    private func writeStartIfMissing() {
        guard !isStopped, let schedule, records.get(Daily.starts, key: Daily.startKey) == nil else { return }
        records.put(DailyStart.next(at: context.now(), schedule: schedule), in: Daily.starts, key: Daily.startKey)
    }
}
