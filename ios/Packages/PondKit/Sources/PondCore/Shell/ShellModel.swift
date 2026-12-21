import Foundation
import Observation

/// The shell: which mini apps this build has, the ones the couple turned on and their order,
/// which one is on screen, and one model per mini app for each person who has held this phone
/// since the app started.
///
/// It owns the `SpaceModel` and is told by it when a session opens or closes. Each session has
/// a seat: its record sync and its mini apps' models. A seat is kept when someone else takes
/// the phone, so every outbox has one writer and whoever is picked again finds their models as
/// they left them. Seats go when the space is left or the server refuses the session.
///
/// While the app is in front and a session is open the shell runs one tick, every
/// `PondEnvironment.pollInterval`: the space check, then the record sync. A mini app that
/// talks to endpoints of its own polls for itself.
@MainActor
@Observable
public final class ShellModel {
    /// The space on this phone.
    public let space: SpaceModel
    /// The mini app on screen. Nil until a session is open.
    public private(set) var current: MiniAppID?
    /// The mini apps whose root views exist: each one shown since the session opened that is
    /// still on.
    public private(set) var opened: Set<MiniAppID> = []
    public var isSwitcherShown = false
    /// The synced records of the member holding the phone, for the shell's own screens (the
    /// sync status line). Nil while nobody does.
    public private(set) var records: Records?
    /// Goes up each time a mini app says its planned notifications changed.
    public private(set) var notificationsVersion = 0

    /// The open seat's models.
    private var models: [MiniAppID: any MiniAppModel] = [:]

    @ObservationIgnored private let env: PondEnvironment
    @ObservationIgnored private let apps: [AnyMiniApp]
    @ObservationIgnored private var seats: [Session: Seat] = [:]
    @ObservationIgnored private var currentSession: Session?
    /// The seat that was open last, for a screen that shows something of it after it closed.
    @ObservationIgnored private var recentSession: Session?
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var ticking: Task<Void, Never>?
    /// The session whose seat is being opened or whose first load is still out, so that
    /// becoming active meanwhile does not start the tick beside it.
    @ObservationIgnored private var opening: Session?
    @ObservationIgnored private var pendingLink: DeepLink?
    /// The seats taken out of use last, until their last requests have returned. No seat is
    /// opened before then: a new seat of the same member would be a second writer of the same
    /// files beside the one that is still stopping.
    @ObservationIgnored private var stopping: Task<Void, Never>?
    @ObservationIgnored private var hasAdoptedEarlierFiles = false

    /// One person's place on this phone.
    @MainActor
    private final class Seat {
        let session: Session
        let records: Records
        var models: [MiniAppID: any MiniAppModel] = [:]
        /// The mini apps whose models were started and not turned off since.
        var running: Set<MiniAppID> = []
        var watching: Task<Void, Never>?
        /// The one record of the models that are in `start()` at this moment or wait for their
        /// turn to be: for each mini app the newest start that was asked for, by `open` or
        /// for a mini app that was turned on later, until `start()` has returned or the start
        /// was dropped. A model in here is told nothing else: whoever started it goes on with
        /// `setActive` and `load`. Kept so that nothing starts a model twice at once, so that
        /// giving the seat up can wait for a start that is under way before it stops the
        /// model, and so that the seat's first load leaves the model to the start that will
        /// load it. The task ends when `start()` has returned or was never called: nobody who
        /// waits for it waits for the request that follows.
        var starting: [MiniAppID: (number: Int, returned: Task<Void, Never>)] = [:]
        /// Counts the starts above, to tell the newest of one mini app from an earlier one.
        var starts = 0
        /// The models that are running and have returned from `start()`.
        var started: [any MiniAppModel] {
            running.filter { starting[$0] == nil }.compactMap { models[$0] }
        }
        /// True while `open` is starting this seat's models one after the other.
        var isStarting = false
        /// The records changed while it was: `open` looks at the arrangement again when it is done.
        var changedWhileStarting = false
        /// Goes up each time the seat is opened or closed. A start that was asked for under an
        /// earlier number belongs to a time this person no longer holds the phone as they did.
        var opening = 0
        /// True from the moment the seat is given up: its models are about to be stopped, and
        /// nothing may start or load them any more.
        var isLeaving = false

        init(session: Session, records: Records) {
            self.session = session
            self.records = records
        }

        /// True while a start asked for at opening number `opening` is still the thing to do.
        func stillWants(_ id: MiniAppID, asOf opening: Int) -> Bool {
            !isLeaving && self.opening == opening && running.contains(id)
        }

        /// Notes a start that is about to be asked of a model, and gives it its number.
        func nextStart() -> Int {
            starts += 1
            return starts
        }

        /// True while start `number` is the newest that was asked for of this mini app.
        func isNewest(_ number: Int, of id: MiniAppID) -> Bool {
            starting[id]?.number == number
        }

        /// A start is over: `start()` has returned, or the start was dropped before it. Does
        /// nothing when a newer start of the same mini app has taken its place.
        func settle(_ id: MiniAppID, start number: Int) {
            if isNewest(number, of: id) { starting[id] = nil }
        }
    }

    /// - Parameter apps: every mini app of this build, in the order a new space shows them.
    ///   The first is the one the app opens in. A second mini app with an id already taken,
    ///   or with an id that is not well formed, is left out.
    public init(environment: PondEnvironment, apps: [AnyMiniApp]) {
        env = environment
        var seen: Set<MiniAppID> = []
        self.apps = apps.filter { $0.id.isWellFormed && seen.insert($0.id).inserted }
        space = SpaceModel(environment: environment)
        space.keeper = self
    }

    // MARK: Arrangement

    /// The mini apps that are on, in the couple's order. Before a session is open: all of
    /// them, as registered.
    public var arrangement: [AnyMiniApp] {
        resolved().enabled.compactMap(app)
    }

    /// The mini apps the couple turned off.
    public var hidden: [AnyMiniApp] {
        resolved().hidden.compactMap(app)
    }

    private func app(_ id: MiniAppID) -> AnyMiniApp? {
        apps.first { $0.id == id }
    }

    private func resolved(_ records: Records? = nil) -> ShellArrangement {
        let record = (records ?? self.records)?.get(PondSettings.apps, key: PondSettings.appsKey)?.value
        return ShellArrangement.resolve(registered: apps.map(\.id), record: record)
    }

    /// The mini app the app opens in: the first this build registered. It cannot be turned off.
    public var home: MiniAppID? { apps.first?.id }

    /// The rows of "Mini apps" in Pond settings: every mini app this build has, on or off,
    /// in the couple's order.
    public var miniAppSettings: [MiniAppSetting] {
        let arrangement = resolved()
        let on = Set(arrangement.enabled)
        return arrangement.order.compactMap { id in
            guard let app = app(id) else { return nil }
            return MiniAppSetting(id: id, title: app.title, symbol: app.symbol, isOn: on.contains(id), isHome: id == arrangement.home)
        }
    }

    /// True when a newer build of Pond arranged the mini apps in a way this build cannot
    /// read. This build then shows them as it registered them and changes nothing: Pond
    /// settings says so in place of its switches.
    public var arrangementNeedsUpdate: Bool {
        records?.get(PondSettings.apps, key: PondSettings.appsKey)?.needsUpdate == true
    }

    /// Turns one mini app on or off for both phones. The home mini app stays on.
    public func setMiniApp(_ id: MiniAppID, on: Bool) {
        let arrangement = resolved()
        var hidden = Set(arrangement.hidden)
        if on { hidden.remove(id) } else { hidden.insert(id) }
        arrange(order: arrangement.order, hidden: hidden)
    }

    /// Moves rows of "Mini apps" as a list's drag handle reports it, for both phones.
    public func moveMiniApps(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let arrangement = resolved()
        let order = ShellArrangement.moving(arrangement.order, fromOffsets: offsets, toOffset: destination)
        arrange(order: order, hidden: Set(arrangement.hidden))
    }

    /// Moves one row of "Mini apps" one place up (`-1`) or down (`1`), for both phones: what
    /// VoiceOver's "Move up" and "Move down" do. Does nothing at the end of the list.
    public func moveMiniApp(_ id: MiniAppID, by step: Int) {
        let order = resolved().order
        guard let index = order.firstIndex(of: id), step != 0, order.indices.contains(index + step) else { return }
        // A list counts the destination before anything has moved: one past, going down.
        moveMiniApps(fromOffsets: IndexSet(integer: index), toOffset: step < 0 ? index + step : index + step + 1)
    }

    /// Writes the couple's order and the mini apps they turned off, for both phones. The home
    /// mini app stays on. Does nothing while no session is open.
    public func arrange(order: [MiniAppID], hidden: Set<MiniAppID>) {
        guard let records, let session = currentSession else { return }
        // A newer build's arrangement is not this build's to write over: the write would be
        // refused and kept as a change that failed, for something nobody can do here.
        guard !arrangementNeedsUpdate else { return }
        let previous = records.get(PondSettings.apps, key: PondSettings.appsKey)?.value
        let next = ShellArrangement.record(order: order, hidden: hidden, registered: apps.map(\.id), previous: previous)
        guard next != previous else { return }
        records.put(next, in: PondSettings.apps, key: PondSettings.appsKey)
        reconcile(session)
    }

    /// The couple's home time zone when they have set one: `pond.settings` / `prefs`.
    public var homeTimeZone: TimeZone? {
        records.flatMap(Self.homeTimeZone)
    }

    /// True when a newer build of Pond set the couple's time zone in a way this build cannot
    /// read. This build then uses the phone's own zone and does not set another.
    public var timeZoneNeedsUpdate: Bool {
        records?.get(PondSettings.prefs, key: PondSettings.prefsKey)?.needsUpdate == true
    }

    /// Sets the couple's home time zone, for both phones. Does nothing while no session is open.
    public func setHomeTimeZone(_ zone: TimeZone) {
        guard let records, zone != homeTimeZone, !timeZoneNeedsUpdate else { return }
        records.put(PondSettings.Prefs(zone: zone.identifier), in: PondSettings.prefs, key: PondSettings.prefsKey)
    }

    /// The zone Pond's days start and end in: the couple's, or this phone's until the space
    /// has one. What "Time zone" in Pond settings shows.
    public var timeZone: TimeZone {
        homeTimeZone ?? env.timeZone()
    }

    /// Gives the space this phone's time zone when it has none: the first phone to sync with
    /// a new space sets it, and the other phone then reads it.
    ///
    /// Only right after a sync that worked and left nothing waiting, so that what this phone
    /// holds is what the server holds: a phone that has not heard from the server yet would
    /// otherwise write its own zone over the one the couple chose.
    private func adoptTimeZone(in records: Records) {
        guard records.status == .idle, records.lastSyncedAt != nil else { return }
        guard records.get(PondSettings.prefs, key: PondSettings.prefsKey) == nil else { return }
        records.put(PondSettings.Prefs(zone: env.timeZone().identifier), in: PondSettings.prefs, key: PondSettings.prefsKey)
    }

    private static func homeTimeZone(in records: Records) -> TimeZone? {
        records.get(PondSettings.prefs, key: PondSettings.prefsKey)?.value?.zone.flatMap { TimeZone(identifier: $0) }
    }

    // MARK: Mini apps

    /// The model of a mini app for the member holding the phone. Nil while nobody does, and
    /// for a mini app that is turned off and was never on in this seat.
    public func model(for id: MiniAppID) -> (any MiniAppModel)? {
        models[id]
    }

    /// The same with its type, for the place that registered the descriptor.
    public func model<Model>(for descriptor: MiniAppDescriptor<Model>) -> Model? {
        models[descriptor.id] as? Model
    }

    /// The model a mini app had in the seat that was open last, when that seat still exists:
    /// for "who is holding this phone?", which is shown right after a seat closed.
    public func recentModel(for id: MiniAppID) -> (any MiniAppModel)? {
        recentSession.flatMap { seats[$0]?.models[id] }
    }

    /// The same with its type, for the place that registered the descriptor.
    public func recentModel<Model>(for descriptor: MiniAppDescriptor<Model>) -> Model? {
        recentModel(for: descriptor.id) as? Model
    }

    /// Puts a mini app on screen. Does nothing for one that is turned off or unknown.
    public func show(_ id: MiniAppID) {
        guard models[id] != nil, resolved().enabled.contains(id) else { return }
        current = id
        opened.insert(id)
        isSwitcherShown = false
    }

    /// Hands a link to the mini app it names and shows that mini app when it understood the
    /// link. A link that arrives before a session is open is kept and delivered when one is.
    /// - Returns: true when the link was understood now.
    @discardableResult
    public func open(_ link: DeepLink) -> Bool {
        guard currentSession != nil else {
            pendingLink = link
            return false
        }
        guard let model = models[link.app], resolved().enabled.contains(link.app), model.open(link) else { return false }
        show(link.app)
        return true
    }

    /// How many things wait in the mini apps that are not on screen: the dot on the switcher's button.
    public var badgeElsewhere: Int {
        resolved().enabled.filter { $0 != current }.reduce(0) { $0 + waiting(in: $1) }
    }

    /// What one mini app says waits in it. A number under 1 is nothing, as on its tile
    /// (`TileBadge`): one model's negative number must not cancel another's.
    private func waiting(in id: MiniAppID) -> Int {
        max(0, models[id]?.summary.badge ?? 0)
    }

    /// True when the switcher's button carries its dot: something waits in a mini app that is
    /// not on screen, or this build has to be updated before it can send anything.
    public var wantsAttention: Bool {
        badgeElsewhere > 0 || needsUpdate
    }

    /// True when the server no longer takes what this build sends. The mini apps still open
    /// and show what is on the phone; the switcher says how to update.
    public var needsUpdate: Bool {
        records?.status == .needsUpdate
    }

    /// What "Diagnostics" in Pond settings shows, as of now. `version` is the app's version
    /// as its bundle writes it; the shell knows only the build's number.
    public func diagnostics(version: String) -> Diagnostics {
        Diagnostics(
            version: version, build: env.build, server: env.baseURL, status: records?.status,
            lastSynced: records?.lastSyncedAt, waiting: records?.pendingCount ?? 0,
            failures: records?.failures ?? [], titles: Dictionary(apps.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }),
            now: env.now(), zone: timeZone
        )
    }

    // MARK: The switcher

    /// The switcher's tiles: the mini apps that are on, in the couple's order, each with what
    /// its model says about itself.
    public var tiles: [ShellTile] {
        resolved().enabled.compactMap { id in
            guard let app = app(id) else { return nil }
            let summary = models[id]?.summary ?? MiniAppSummary()
            let line = summary.line?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ShellTile(
                id: id, title: app.title, symbol: app.symbol, line: line?.isEmpty == false ? line : nil,
                badge: TileBadge(summary.badge), isCurrent: id == current
            )
        }
    }

    /// Whole days from the space's anniversary to today, in the couple's home time zone. Nil
    /// when the space has no anniversary or the count would not be at least one.
    public var daysTogether: Int? {
        guard let space = space.space else { return nil }
        let zone = homeTimeZone ?? env.timeZone()
        return space.daysTogether(on: DayStamp(env.now(), in: zone))
    }

    /// Brings the switcher up. Does nothing while nobody holds the phone.
    public func openSwitcher() {
        guard current != nil else { return }
        isSwitcherShown = true
    }

    public func closeSwitcher() {
        isSwitcherShown = false
    }

    /// How many things wait in all mini apps that are on: the app icon's badge.
    public var badgeTotal: Int {
        resolved().enabled.reduce(0) { $0 + waiting(in: $1) }
    }

    /// The local notifications the mini apps that are on want pending from now on.
    public func plannedNotifications() -> [PlannedNotification] {
        let now = env.now()
        return resolved().enabled.flatMap { models[$0]?.notifications(from: now) ?? [] }
    }

    // MARK: App lifecycle

    /// Call with true when the app comes to the foreground and false when it leaves.
    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if let session = currentSession, let seat = seats[session] {
            // A model still in `start()` hears it from whoever started it, once it has returned.
            for model in seat.started { model.setActive(active) }
        }
        if active {
            // While a session is still opening, its first load is the tick; `load` starts the rest.
            if let session = currentSession, opening != session { startTicking(immediately: true) }
            // A session the server refused earlier may be welcome again.
            if currentSession == nil { Task { await space.askAgainIfRefused() } }
        } else {
            ticking?.cancel()
            ticking = nil
        }
    }

    private func startTicking(immediately: Bool) {
        ticking?.cancel()
        let interval = UInt64(max(0, env.pollInterval) * 1_000_000_000)
        ticking = Task { [weak self] in
            if !immediately { try? await Task.sleep(nanoseconds: interval) }
            // Back in front, possibly days later: the first sync goes whatever failed before.
            var isFirst = immediately
            while !Task.isCancelled {
                // A shell that is gone has nothing left to ask for.
                guard await self?.tick(forced: isFirst) != nil else { return }
                isFirst = false
                try? await Task.sleep(nanoseconds: interval)
            }
        }
    }

    private func tick(forced: Bool) async {
        guard let session = currentSession, let seat = seats[session] else { return }
        await space.refresh()
        // The check may have ended the session.
        guard currentSession == session, !Task.isCancelled else { return }
        if forced { await seat.records.sync() } else { await seat.records.engine.syncIfDue() }
        // A space made while this phone was offline gets its zone at the first sync that works.
        if currentSession == session { adoptTimeZone(in: seat.records) }
    }

    // MARK: Seats

    private func seat(for session: Session) -> Seat {
        if let seat = seats[session] { return seat }
        let engine = RecordSync(
            api: env.records(session), store: env.store, space: session.invite.spaceID, me: session.me,
            build: env.build, clock: env.now
        )
        let seat = Seat(session: session, records: Records(engine))
        seats[session] = seat
        // The other phone may rearrange the mini apps: every change to the records is looked at.
        let changes = seat.records.changes()
        seat.watching = Task { [weak self] in
            for await _ in changes {
                self?.letGoOfSettingsThatLost(in: seat.records)
                self?.reconcile(session)
            }
        }
        return seat
    }

    /// Forgets the shell's own edits that lost to a newer one from the other phone.
    ///
    /// Both phones may change the arrangement or the time zone at the same moment; the newest
    /// wins and this phone already shows it. A failure is kept for a mini app to tell its
    /// member about; the shell has nothing to tell, and one it kept would stand in
    /// Diagnostics as a change that could not be saved for as long as the app is installed.
    /// An edit the server refused for another reason stays: that one was not saved.
    private func letGoOfSettingsThatLost(in records: Records) {
        for failure in records.failures(in: PondSettings.apps) where failure.kind == .conflict {
            records.dismiss(failure)
        }
    }

    private func context(for app: AnyMiniApp, in seat: Seat) -> MiniAppContext {
        let session = seat.session
        let records = seat.records
        return MiniAppContext(
            session: session, records: records, store: env.store.miniApp(app.id), transport: env.transport,
            now: env.now, timeZone: env.timeZone,
            space: { [weak space] in space?.space },
            spaceTimeZone: { ShellModel.homeTimeZone(in: records) },
            // Neither waits for a seat to stop: a model may be waiting, in its `stop()`, for the
            // request that is asking.
            sessionWasRefused: { [weak space] error in await space?.sessionWasRefused(error, by: session) ?? true },
            refreshSpace: { [weak space] in await space?.refreshForMiniApp(of: session) },
            notificationsChanged: { [weak self] in self?.notificationsVersion += 1 }
        )
    }

    /// Brings the open seat in line with the arrangement: a mini app that was turned on gets
    /// its model started, one that was turned off goes quiet, and the mini app on screen is
    /// always one that is on.
    private func reconcile(_ session: Session) {
        guard currentSession == session, let seat = seats[session] else { return }
        // `open` is starting the models one by one and has not reached them all: starting one
        // here would start it twice. It comes back here when it is done.
        guard !seat.isStarting else {
            seat.changedWhileStarting = true
            return
        }
        seat.records.refresh()
        let enabled = resolved(seat.records).enabled
        for id in seat.running where !enabled.contains(id) {
            seat.running.remove(id)
            // A model still in `start()` was not told the app was in front: nothing to take back.
            if seat.starting[id] == nil { seat.models[id]?.setActive(false) }
        }
        for id in enabled where !seat.running.contains(id) {
            guard let app = app(id) else { continue }
            let model = seat.models[id] ?? app.make(context(for: app, in: seat))
            seat.models[id] = model
            seat.running.insert(id)
            start(model, of: id, in: seat)
        }
        if models.count != seat.models.count { models = seat.models }
        // A mini app that was turned off keeps no root view, hidden or not: whatever its
        // screen runs ends with it. It is drawn again when it is next shown.
        let off = opened.subtracting(enabled)
        if !off.isEmpty { opened.subtract(off) }
        if let shown = current, !enabled.contains(shown) {
            // The mini app on screen was turned off, here or on the other phone: back home.
            let next = home.flatMap { enabled.contains($0) ? $0 : nil } ?? enabled.first
            current = next
            if let next { opened.insert(next) }
        }
    }

    /// Starts a mini app that was turned on after its seat had opened: `start()`, whether the
    /// app is in front, `load()`, as `open` and `load` do for the others.
    ///
    /// The start waits its turn behind an earlier one of the same model, and is dropped when
    /// a newer one was asked for meanwhile (off and on again in one breath: the newest does
    /// it, once), when the mini app was turned off again, when the seat was closed or opened
    /// anew (that opening starts every model itself), and when the seat is being given up: a
    /// model is not started or loaded once `stop()` is on its way.
    ///
    /// Until `start()` has returned the model stays in `seat.starting` and hears nothing
    /// else. Whether the app is in front is asked when it has, not when the mini app was
    /// turned on. `load()` is sent off and not waited for, as the seat's first load is not:
    /// whoever waits for this start (the next opening of the seat, giving the seat up) waits
    /// for the disk and never for the server, and `stop()` reaches a model whose request has
    /// stalled.
    private func start(_ model: any MiniAppModel, of id: MiniAppID, in seat: Seat) {
        let earlier = seat.starting[id]?.returned
        let opening = seat.opening
        let number = seat.nextStart()
        let returned = Task { [weak seat] in
            await earlier?.value
            // Turned off and on again since: the start that was asked for last does it.
            guard let seat, seat.isNewest(number, of: id) else { return }
            guard seat.stillWants(id, asOf: opening) else { return seat.settle(id, start: number) }
            await model.start()
        }
        seat.starting[id] = (number, returned)
        Task { [weak self, weak seat] in
            await returned.value
            // Still this start's entry: `start()` was called, has returned, and no newer start
            // of this model waits behind it. From here to `load()` nothing else can run.
            guard let self, let seat, seat.isNewest(number, of: id) else { return }
            seat.settle(id, start: number)
            // The mini app may have been turned off, or the phone have changed hands, while
            // the model was reading the disk. It was told nothing, and is told nothing.
            guard seat.stillWants(id, asOf: opening) else { return }
            model.setActive(self.isActive && self.currentSession == seat.session)
            await model.load()
        }
    }
}

extension ShellModel: SeatKeeper {
    @discardableResult
    func open(_ session: Session) async -> Bool {
        // Seats taken out of use a moment ago may still be waiting for their last requests.
        await stopping?.value
        // The person may have been switched, or the space left, during that wait.
        guard space.session == session else { return false }
        adoptEarlierFiles()
        let seat = seat(for: session)
        currentSession = session
        recentSession = session
        // From here until the first load is over: the app coming to the front starts no tick.
        opening = session
        records = seat.records
        let enabled = resolved(seat.records).enabled
        // The arrangement may have changed since this person last held the phone.
        seat.running = []
        seat.changedWhileStarting = false
        seat.isStarting = true
        // What was being started when this person last held the phone is started here instead.
        seat.opening += 1
        let opening = seat.opening
        for id in enabled {
            guard let app = app(id) else { continue }
            let model = seat.models[id] ?? app.make(context(for: app, in: seat))
            seat.models[id] = model
            seat.running.insert(id)
            // A start from last time may still be reading the disk: not two at once.
            await seat.starting[id]?.returned.value
            // The seat was closed during that wait, or opened a second time: whoever opens it
            // next starts its models, and two openings do not walk the same list.
            guard seat.opening == opening else { return false }
            let number = seat.nextStart()
            let returned = Task { await model.start() }
            seat.starting[id] = (number, returned)
            await returned.value
            seat.settle(id, start: number)
            guard seat.opening == opening else { return false }
        }
        seat.isStarting = false
        // The person may have been switched while the models were reading the disk.
        guard currentSession == session else { return false }
        models = seat.models
        // The app opens in its home mini app, wherever the couple's order puts it.
        let first = home.flatMap { enabled.contains($0) ? $0 : nil } ?? enabled.first
        current = first
        opened = first.map { [$0] } ?? []
        for model in seat.started { model.setActive(isActive) }
        // The other phone may have rearranged the mini apps while these were starting.
        if seat.changedWhileStarting {
            seat.changedWhileStarting = false
            reconcile(session)
        }
        if let link = pendingLink {
            pendingLink = nil
            open(link)
        }
        return true
    }

    func load(_ session: Session) async {
        // Only after an opening that finished: one that gave way to a newer opening of the same
        // seat must not load the models that newer one is still starting.
        guard currentSession == session, let seat = seats[session], !seat.isStarting else { return }
        opening = session
        // A model the arrangement turned on a moment ago may still be in `start()`; it is
        // loaded by whoever started it. Each model is asked again when its own load begins:
        // between here and then it may have been turned off and on, or its person picked
        // again, and be back in `start()`.
        let loading = seat.started
        let records = seat.records
        await withTaskGroup(of: Void.self) { group in
            for model in loading { group.addTask { await ShellModel.loadIfStill(model, in: seat) } }
            group.addTask { await records.sync() }
        }
        if opening == session { opening = nil }
        // The load may have ended the session: the invite was refused, or the person switched.
        guard currentSession == session else { return }
        adoptTimeZone(in: records)
        // That was the first load; the next one is an interval away.
        if isActive { startTicking(immediately: false) }
    }

    /// `load()`, unless the model is no longer running with nothing of `start()` still out:
    /// the seam promises that `load()` never meets a `start()` that has not returned.
    private static func loadIfStill(_ model: any MiniAppModel, in seat: Seat) async {
        guard seat.started.contains(where: { $0 === model }) else { return }
        await model.load()
    }

    func close() {
        ticking?.cancel()
        ticking = nil
        if let session = currentSession, let seat = seats[session] {
            // A model still in `start()` was not told the app was in front: nothing to take back.
            for model in seat.started { model.setActive(false) }
            // A mini app that was about to be started for this person is not, now.
            seat.opening += 1
        }
        currentSession = nil
        opening = nil
        models = [:]
        records = nil
        current = nil
        opened = []
        isSwitcherShown = false
    }

    func vacate(_ session: Session?) -> Task<Void, Never> {
        let leaving: [Seat]
        if let session {
            leaving = seats.removeValue(forKey: session).map { [$0] } ?? []
        } else {
            leaving = Array(seats.values)
            seats = [:]
        }
        for seat in leaving {
            seat.watching?.cancel()
            seat.isLeaving = true
        }
        let earlier = stopping
        let task = Task {
            await earlier?.value
            for seat in leaving {
                // `stop()` comes after `start()`: a start that is under way returns first, and
                // one that has not begun sees that the seat is leaving and does nothing. A
                // `load()` that is out is not waited for: `stop()` is what ends it.
                for start in seat.starting.values { await start.returned.value }
                for model in seat.models.values { await model.stop() }
                await seat.records.engine.stop()
            }
        }
        stopping = task
        return task
    }

    func forgetEarlierFiles() {
        for found in earlierFiles() { try? FileManager.default.removeItem(at: found.file) }
    }

    /// Moves what an earlier build kept directly in the phone's folder into the folder of the
    /// mini app that claims it, once, before the first model of this launch is made. A file is
    /// left where it is when the mini app's folder already has one of that name: that one is
    /// newer, and the old one goes when the space is left.
    private func adoptEarlierFiles() {
        guard !hasAdoptedEarlierFiles else { return }
        hasAdoptedEarlierFiles = true
        let files = FileManager.default
        for found in earlierFiles() {
            let folder = env.store.miniApp(found.app).directory
            let target = folder.appendingPathComponent(found.file.lastPathComponent)
            guard !files.fileExists(atPath: target.path) else { continue }
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            try? files.moveItem(at: found.file, to: target)
        }
    }

    /// The files directly in the phone's folder that a mini app of this build claims.
    private func earlierFiles() -> [(file: URL, app: MiniAppID)] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        let found = (try? FileManager.default.contentsOfDirectory(at: env.store.directory, includingPropertiesForKeys: keys)) ?? []
        return found.compactMap { file in
            guard (try? file.resourceValues(forKeys: Set(keys)).isRegularFile) == true else { return nil }
            let name = file.lastPathComponent
            guard !Store.isSpaceLayerFile(name), let app = apps.first(where: { $0.claimsEarlierFile(name) }) else { return nil }
            return (file, app.id)
        }
    }
}
