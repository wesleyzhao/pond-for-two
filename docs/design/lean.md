# Pond architecture, lean lens

One iOS app for a couple that hosts several mini apps. This document is the smallest design I
could find that meets every requirement, measured as change from the code in `/home/user/pond`
at commit `878bff4`. Each section says what I chose and what I rejected.

The whole design in five sentences:

1. **One Swift package, one pure target per mini app, views stay in the one app target.**
   `InstaDuckCore` is kept; a new `PondCore` target takes the space/session half of `AppModel`.
2. **A mini app is one value** (`MiniAppDescriptor` plus its views) registered in one array.
   The shell draws no chrome: it keeps each opened mini app's root view mounted and offers one
   button that mini apps place in their own header.
3. **Every new mini app stores data in one generic table of records** with three fixed server
   rules (owner, sealed-until-you-posted, write-once) and one endpoint, `POST /v1/records/sync`.
   A new mini app adds nothing to the server. The existing likes/comments/captions sync is left
   exactly as it is.
4. **Photos for the daily photo app are bytes in Postgres** behind `PUT`/`GET /v1/media/:id`,
   capped by quota, with Neon Object Storage as the later home.
5. **Notifications are local**: the daily moment is a pure function of (space, day) that both
   phones compute; "your partner posted" travels as a `notify` field on the record and is shown
   by the receiving phone, the same field a push server forwards later.

Terms used below: a **space** is one couple; a **member** is one person in it; a **seat** is one
member on one phone (today's `Session`); a **record** is one JSON document in the generic store.

---

## 1. Modules

### Decision

One Swift package with several pure targets, and one app target that holds every SwiftUI view in
per-mini-app folders.

```
ios/
  project.yml                       targets: Pond (app), PondSnapshotTests, PondUITests
  Packages/PondKit/                 renamed from Packages/InstaDuckCore (git mv)
    Package.swift                   name "PondKit", swift-tools-version 5.9, no dependencies
    Sources/
      PondCore/                     space, session, store, HTTP, records, shell, notifications plan
      InstaDuckCore/                photos: library, feed, stories, search, social sync, InstaDuckModel
      DailyCore/                    daily photo
      QuestionsCore/                daily question
      LiftCore/                     workout log (+ Resources/program-full.json, program-scaled.json)
      GroceryCore/                  the worked example of the extension guide, compiled and tested
    Tests/<Target>Tests/
  Pond/                             renamed from ios/InstaDuck (git mv)
    Shell/                          PondApp, AppConfig, Registry, MiniAppUI, ShellView, SwitcherSheet,
                                    PondButton, PondSettingsView, Onboarding/, LocalNotifications,
                                    BackgroundRefresh, Keychain
    Design/  Components/            Theme, Styles, Format, AvatarView, MediaImage (shared by all)
    MiniApps/InstaDuck/             today's Features/*, MainTabView, Router, PhotoImage, ...
    MiniApps/Daily/  MiniApps/Questions/  MiniApps/Lift/  MiniApps/Grocery/ (DEBUG only)
    Resources/
  PondSnapshotTests/                hosted unit-test bundle that renders every screen to PNG
  PondUITests/                      today's InstaDuckUITests, run rarely
```

Dependency directions (the only ones allowed):

```
PondCore            imports Foundation, Observation. Nothing else.
InstaDuckCore       imports PondCore
DailyCore           imports PondCore
QuestionsCore       imports PondCore
LiftCore            imports PondCore
GroceryCore         imports PondCore
app target Pond     imports every Core target, SwiftUI, UIKit, Nuke
```

No Core target imports another mini app's Core. No Core target imports SwiftUI, UIKit,
UserNotifications, AVFoundation or Security. All six targets build and test on Linux with
`swift test --package-path ios/Packages/PondKit`.

In the app target the boundary is a folder rule, checked on Linux by a 20-line script
(`scripts/check_boundaries.py`, part of `scripts/check.sh`): a file under
`ios/Pond/MiniApps/<X>/` may import only system frameworks, Nuke, `PondCore` and `<X>Core`; a
file under `ios/Pond/Shell/` may not import any mini app's Core except in `Registry.swift`.
Because each mini app's logic types live in its own module, a view that does not import
`InstaDuckCore` cannot use the photo library by accident.

### What happens to `InstaDuckCore`

It stays, minus what is not about photos. These files move to `PondCore` unchanged apart from
their `import` lines:

| From `Sources/InstaDuckCore/` | To `Sources/PondCore/` | Why |
|---|---|---|
| `Store/Store.swift` (the `Store` type and `Document`; the InstaDuck documents stay behind in an extension file) | `Store/Store.swift` | every mini app persists |
| `API/HTTPTransport.swift` | `HTTP/HTTPTransport.swift` | every mini app talks to the backend |
| `API/APIClient.swift`: `APIError`, `SpacePatch`, `MemberPatch`, `SpaceDraft`, `CreatedSpace`, and the four space methods as a new `protocol SpaceAPI` | `Space/SpaceAPI.swift` | the session layer needs them |
| `API/HTTPAPIClient.swift`: `Auth`, `exchange`, `checked`, `decode`, `segment` as a small `struct PondHTTP` | `HTTP/PondHTTP.swift` | one place that adds `Authorization` and `X-Member` and maps errors |
| `Social/Session.swift` (`Invite`, `Session`) | `Space/Session.swift` | |
| `Social/Member.swift` (`MemberID`, `Member`, `Space`) | `Space/Space.swift` | |
| `Model/Photo.swift`: only `PhotoKey` and `DayStamp` | `Space/Keys.swift` | `Space.avatarKey` and `Space.anniversary` use them |
| `Support/SeededRandom.swift` | `Support/SeededRandom.swift` | the daily moment and the question picker need a stable PRNG |
| `Feed/PartOfDay.swift`: only `ViewerClock.today` as `DayStamp.init(_ date:, in:)` | `Space/Keys.swift` | every daily mini app needs "which day is it" |

`InstaDuckCore.APIClient` becomes `protocol APIClient: SpaceAPI` so `HTTPAPIClient`,
`DemoAPIClient` and the tests' `ScriptedBackend` keep compiling with no change to their bodies.
`HTTPAPIClient` keeps its public surface and delegates its plumbing to `PondHTTP`.

### What happens to the 846-line `AppModel`

It is cut in two along a line that already exists in the file. Nothing is redesigned; methods
keep their names and bodies.

| `AppModel.swift` lines | Goes to | Notes |
|---|---|---|
| 10-39 `Phase`, `JoinError`, `phase`, `inviteStoppedWorking`, `spaceSetAside`, `session`, `space` | `PondCore.SpaceModel` | |
| 94-125 `start`, `retryLaunch` | `SpaceModel` | |
| 127-299 `join`, `invite(in:)`, `createSpace`, `choose`, `useAnotherSpace`, `returnToSpaceSetAside`, `switchMember`, `leaveSpace`, `stopUsingRejectedInvite`, `askAgainWhoIsHoldingThePhone`, `lookUp`, `askWhoIsHoldingThePhone` | `SpaceModel` | `forgetSpace` (lines 228-242) still removes `.space` and the records folder, and calls `forget()` on each mini app's model; the five InstaDuck documents it removes today (social states, manifest, impressions, stories-seen, stories-deal) move to `InstaDuckModel.forget()` |
| 713-742 `me`, `partner`, `member(_:)`, `inviteCode`, `updateSpace`, `updateMe` | `SpaceModel` | |
| 64-68 `seats` and 310-328 (one engine per session, kept while the app runs) | `PondCore.ShellModel` | generalized: the shell keeps one set of mini-app models per seat, so every mini app's outbox has one writer, not only the social one |
| 303-355 `open`, 357-371 `close` | split | session bookkeeping to `ShellModel.openSeat/closeSeat`; the rest is `InstaDuckModel.start()` and `setActive(false)` |
| 40-57, 70-88, 373-711, 744-839: library, feed, stories, impressions, manifest checks, polling, likes, comments, captions, activity, collections | `InstaDuckCore.InstaDuckModel` | the `async let spaceAnswer` in `loadRemote` (line 449) becomes `SpaceModel.refresh()`, called by the shell's own tick |
| 471-481: "any of the three answers can say this phone is no longer let in" | both | `InstaDuckModel` calls `context.sessionWasRefused(error)`; `SpaceModel` reacts exactly as today |

Result: `SpaceModel` about 300 lines, `InstaDuckModel` about 500, `ShellModel` about 200 new.

The 56 `AppModel*Tests` are split the same way (`SpaceModelLaunchTests`, `InstaDuckModelRefreshTests`,
...). `AppModelTestCase.ready()` builds a `ShellModel` with only InstaDuck registered and returns
its `InstaDuckModel`, so most test bodies change one line.

The 17 view files that read `@Environment(AppModel.self)` read `InstaDuckModel` instead; the ones
that use space things (`RootView`, `WelcomeView`, `ChooseMemberView`, `SettingsView`,
`EditProfileView`, `ProfileView` among them) also read `SpaceModel`.

### How the app target shrinks to a shell

The app target ends with **no logic**: `Shell/` (about ten small files: the `App` struct, the
registry, the switcher, onboarding screens moved from `Features/Onboarding`, and three thin
adapters for notifications, background refresh and the Keychain) plus view folders. Everything a
view shows comes from an `@Observable` model in a Core target that a Linux test can put into any
state.

### Rejected

- **A SwiftUI library target per mini app** (`InstaDuckUI`, `DailyUI`, ...). It cannot be compiled
  on Linux, so its boundary would give no guarantee the container can check; it forces `public`
  on views, a shared `PondUI` package for `Theme` and `AvatarView`, and a `Package.swift` that
  hides targets on Linux. The folder rule plus separate Core modules gives the same isolation for
  20 lines of Python.
- **One package per mini app.** Six `Package.swift` files and path dependencies for nothing: one
  package with six targets is one `swift test`.
- **Keeping `AppModel` whole and letting other mini apps borrow its session.** The shell would
  depend on the photo feature, and a couple without Google Photos could not run Pond.
- **A facade named `AppModel` that forwards to the two new models** so views need not change. A
  layer no requirement needs; the view edit is mechanical.
- **`@_exported import PondCore`** in `InstaDuckCore` to save import lines. Explicit imports.

---

## 2. Mini-app contract

### The pure half (`PondCore`, Linux)

```swift
public struct MiniAppID: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String          // lowercase letters and digits: "instaduck", "daily"
}

/// What a mini app's model can be asked by the shell. Every requirement has a default, so the
/// smallest mini app implements none of them.
@MainActor
public protocol MiniAppModel: AnyObject {
    /// For the switcher: unread count and one line ("Iris answered. Your turn.").
    var summary: MiniAppSummary { get }                       // default: no badge, no line
    /// Once, right after the model is made for a seat. Load caches, start the first fetch.
    func start() async                                        // default: nothing
    /// True while the app is in the foreground and this seat is the one in use.
    func setActive(_ active: Bool)                            // default: nothing
    /// A link addressed to this mini app: pond://<id>/<path>?<query>. False when not understood.
    func open(_ link: DeepLink) -> Bool                       // default: false
    /// Local notifications this mini app wants pending from `now` on. Asked again whenever
    /// `context.notificationsChanged()` is called and each time the app becomes active.
    func notifications(from now: Date) -> [PlannedNotification]   // default: []
    /// The phone is leaving the space: delete what this mini app keeps on disk.
    func forget()                                             // default: nothing
}

public struct MiniAppSummary: Hashable, Sendable {
    public var badge = 0
    public var line: String?
}

public struct DeepLink: Hashable, Sendable {
    public let app: MiniAppID
    public let path: [String]
    public let query: [String: String]
    public init?(_ url: URL)             // pond://daily/2026-12-20
}

public struct PlannedNotification: Identifiable, Hashable, Sendable {
    public let id: String                // stable; planning the same id again replaces it
    public let fireAt: Date?             // nil: show now
    public let title: String
    public let body: String
    public let link: DeepLink
}

/// Everything a mini app may reach. Made by the shell, one per mini app per seat.
@MainActor
public final class MiniAppContext {
    public let session: Session                    // backend address, invite, who I am
    public var me: Member { get }
    public var partner: Member? { get }
    public func member(_ id: MemberID) -> Member?
    public var spaceTimeZone: TimeZone { get }     // the couple's home zone, from the shared record pond.settings / prefs
    public var today: DayStamp { get }             // the day it is in that zone: the same key on both phones
    public let records: Records                    // synced data, section 3
    public let store: Store                        // this mini app's unsynced files on this phone
    public let transport: any HTTPTransport        // for a mini app with endpoints of its own
    public let now: @Sendable () -> Date
    public let timeZone: @Sendable () -> TimeZone
    public func sessionWasRefused(_ error: APIError)   // a 401 or not_member seen on its own request
    public func notificationsChanged()
}

/// Identity and factory. Declared in the mini app's Core target.
public struct MiniAppDescriptor<Model: MiniAppModel>: Sendable {
    public let id: MiniAppID
    public let title: String
    public let symbol: String            // SF Symbol name
    public let make: @MainActor @Sendable (MiniAppContext) -> Model
}

/// The same with the model's type erased; what `ShellModel` holds.
public struct AnyMiniApp: Identifiable, Sendable {
    public let id: MiniAppID, title: String, symbol: String
    public init<Model>(_ descriptor: MiniAppDescriptor<Model>)
}
```

### The SwiftUI half (app target, `Shell/MiniAppUI.swift`)

```swift
@MainActor
struct MiniAppUI: Identifiable {
    let app: AnyMiniApp
    let tint: Color
    let root: (any MiniAppModel) -> AnyView
    let settings: ((any MiniAppModel) -> AnyView)?
    let snapshots: [AnySnapshot]
    var id: MiniAppID { app.id }

    /// The author writes typed closures; the one cast lives in here.
    init<Model: MiniAppModel, Root: View>(
        _ descriptor: MiniAppDescriptor<Model>,
        tint: Color,
        @ViewBuilder root: @escaping (Model) -> Root,
        settings: ((Model) -> AnyView)? = nil,
        snapshots: [Snapshot<Model>] = []
    )
}

/// One screen in one state, for the hosted snapshot tests (section 9). `setup` brings a made-up
/// space into the state by doing what phones do; `view` defaults to the mini app's root.
struct Snapshot<Model: MiniAppModel> {
    init(_ name: String,
         setup: @escaping @MainActor (PondWorld, Model) async -> Void = { _, _ in },
         view: ((Model) -> AnyView)? = nil)
}

// Shell/Registry.swift: the only file that knows every mini app.
enum Registry {
    static let miniApps: [MiniAppUI] = [.instaDuck, .daily, .questions, .lift]
}
```

Each mini app registers itself in its own folder, e.g. `MiniApps/Daily/Daily+Registration.swift`:

```swift
extension MiniAppUI {
    static let daily = MiniAppUI(Daily.descriptor, tint: .orange,
        root: { DailyRootView(model: $0) },
        settings: { AnyView(DailySettingsSection(model: $0)) },
        snapshots: DailySnapshots.all)
}
```

How each item in the brief is met:

| Asked for | Where |
|---|---|
| identity, title, icon | `MiniAppDescriptor.id/title/symbol`, `MiniAppUI.tint` |
| root view | `MiniAppUI.root`, built from the typed model |
| state lifetime | one model per mini app per seat, made when the seat opens (all enabled mini apps, eagerly: models are cheap and badges and notifications need them), kept until the phone leaves the space or the process ends. Switching "who holds this phone" keeps both members' models, as `AppModel.seats` does today for the sync engine. Root views are built the first time a mini app is shown and then stay mounted. |
| badge / unread | `summary.badge`; the switcher button shows the sum over the mini apps that are not on screen; the app icon badge is the sum over all |
| deep links | `pond://<id>/...` to `MiniAppModel.open`; `pond://join/<invite>` goes to `SpaceModel.join` |
| settings contributions | `MiniAppUI.settings`, shown as a section in the one Pond settings screen |
| activation / background | `start()`, `setActive(_:)`, `notifications(from:)`, `forget()` |

### The shell (`ShellModel` in `PondCore`, views in `Shell/`)

```swift
@MainActor @Observable
public final class ShellModel {
    public init(environment: PondEnvironment, apps: [AnyMiniApp])
    public let space: SpaceModel
    public private(set) var arrangement: [AnyMiniApp]   // enabled, in the couple's order
    public private(set) var hidden: [AnyMiniApp]
    public private(set) var current: MiniAppID?         // nil until a seat is open
    public private(set) var opened: Set<MiniAppID>      // whose root views exist
    public var isSwitcherShown = false
    public func model(for id: MiniAppID) -> (any MiniAppModel)?
    public func show(_ id: MiniAppID)
    public func open(_ link: DeepLink)
    public func setActive(_ active: Bool)               // from scenePhase, fans out to the seat's models
    public func arrange(order: [MiniAppID], hidden: Set<MiniAppID>)
    public var badgeElsewhere: Int
    public func plannedNotifications() -> [PlannedNotification]
    public func backgroundRefresh() async -> [PlannedNotification]   // what to show right now
}
```

`ShellModel` owns one foreground tick (today's 20 s `pollInterval`): `space.refresh()` and
`records.sync()`. `InstaDuckModel` keeps its own existing poll loop (moved code, not rewritten).

### Switcher UX

- **Launch.** Launch screen, then the photo feed, with nothing of the shell around it: no extra
  bar, no extra tab. `current` starts as the first mini app in the couple's order, and the default
  order puts InstaDuck first. (A notification tap is the one exception: it opens the mini app the
  link names.)
- **Where the button lives.** `PondButton()` is a view the shell provides; a mini app places it as
  the trailing-most item of the top bar of each of its **root** screens, so it is always in the
  top-right corner. In InstaDuck that is the feed header to the right of the heart (the slot where
  Instagram has its messages icon) and the profile header. Pushed screens do not show it; you go
  back first, as in any app. The button is a small lily-pad glyph; it carries a dot when another
  mini app has something unread.
- **What the switcher looks like.** A sheet at medium height, titled with the space's name and
  both avatars. A two-column grid of tiles: tinted icon, title, the `summary.line`
  ("Iris posted. Your turn."), badge. The current mini app is marked. Tap a tile: the sheet
  closes and the mini app cross-fades in. Below the grid: "Edit" and "Settings".
- **Keeps each mini app's place.** `ShellView` is `MainTabView`'s technique one level up
  (`MainTabView.swift` lines 15-24): every opened mini app's root stays in a `ZStack`, and only the
  current one has opacity 1, hit testing and accessibility. Navigation stacks, scroll positions and
  open sheets survive a switch because the views are never torn down. Across a relaunch the app
  opens in the feed again; that is the requirement.
- **Enable, disable, reorder.** "Edit" in the switcher turns the grid into a list with drag handles
  and a switch per mini app. The result is one shared record, `pond.settings` / `apps`:
  `{ "v": 1, "order": ["instaduck","daily","questions","lift"], "hidden": [] }`. It belongs to the
  space, so both phones show the same pond. (The same collection holds `prefs`:
  `{ "v": 1, "zone": "America/Los_Angeles" }`, the couple's home time zone, set by the first phone
  and changeable in settings. Every "which day is it" in Pond uses it.) Ids a build does not know are kept in the record and
  ignored; mini apps the record does not list are appended. At least one stays enabled.
  `ShellModel.arrangement` is a pure function of (registered apps, that record) and is tested on
  Linux.

### Rejected

- **A shell tab bar or a floating button drawn over every mini app.** It breaks "exactly as if the
  user had opened an Instagram-style app" and collides with each mini app's own bars.
- **Per-member arrangement.** "A couple enables" means the space; one record instead of two.
- **Restoring the last mini app at launch.** Contradicts "opens in the photo feed".
- **A `Coordinator`/router framework in the shell.** Each mini app already owns its navigation
  (InstaDuck's `Router` stays as it is).

---

## 3. Data and sync

### Decision: a hybrid, split by age

- **Everything new** (daily photo, questions, workout, shell settings, games later, anything a
  future developer adds) uses **one generic replicated-records primitive**: one table, one
  endpoint, one Swift engine.
- **The existing social sync is left alone.** `SyncEngine`, `SocialState`, `SocialDelta`,
  `PendingMutation`, `/v1/social` and the six write routes in `backend/src/routes/social.ts` are
  not touched. They have 61 Swift tests including a fuzz test and 38 server tests, and their rules (a caption with an `age`, a
  comment id written once, saves private to their owner) are tuned to that feature. Moving them
  into records would be a rewrite that no requirement asks for.

Why a generic primitive passes a "suspicious of frameworks" test: it has five users on day one
(three mini apps, the shell's settings, the worked example), the web workout app already runs on
exactly this shape (`docs (p, id, j, u)` in `<workout-web-app>/api/docs.js`), and the
alternative is four copies of `SyncEngine` + `SocialState` + demo server + routes + tests. What
keeps it from becoming a framework is that the server knows **three rules and no more**, each
carried by the record itself, so there is no per-collection configuration anywhere.

### The record

A record is identified by `(space, collection, owner, key)`.

| Field | Meaning |
|---|---|
| `collection` | `<miniapp>.<name>`, e.g. `lift.days`. Pattern `^[a-z][a-z0-9]{1,23}\.[a-z][a-z0-9-]{0,39}$`. Any name that matches works; nothing is registered on the server. |
| `owner` | A member id, or empty for a record the space shares. **Rule 1: only its owner can write an owned record.** This needs no check: a member's writes with `own: true` always address their own row. |
| `key` | Chosen by the client: a day (`2026-12-20`), a slot (`w0d1`), a UUID. Up to 120 characters. |
| `gate` | Optional string. **Rule 2: a record with a gate can be read by its owner, and by a member who has a record of their own in the same collection with the same gate.** Everyone else receives it sealed: no `value`. Only owned records can have a gate. |
| `once` | **Rule 3: a `once` record is written one time.** A later different write is refused and answered with the stored record. A gate implies `once`; otherwise a member could post a blank, read the partner's, then edit. |
| `value` | A JSON object up to 64 KB, opaque to the server. |
| `notify` | Optional `{ "title", "body", "link" }`, written by the sender, delivered even while the record is sealed (it is the teaser). Section 6. |
| `deleted` | Tombstone. Deletes are soft so they sync. A deleted `once` record stays deleted, as a deleted comment does today. |

**Conflict rule** for records that are not `once`: **the newer edit wins**, where the time of an
edit is the server's clock minus the `age` the phone reports ("this was done 5,400 ms ago"). An
older edit that arrives late is refused with `conflict` and the stored record; the phone drops its
change and shows the stored one. This is the existing caption rule
(`routes/social.ts` lines 193-219) without its same-author exception, and it does not depend on
the two phones' clocks agreeing.

### Schema (`backend/src/db/schema.sql`, appended)

```sql
create sequence if not exists record_seq;

create table if not exists records (
  space_id uuid not null references spaces (id) on delete cascade,
  collection text not null,
  owner text not null default '',
  key text not null,
  gate text,
  once boolean not null default false,
  value jsonb not null,
  notify jsonb,
  deleted boolean not null default false,
  edited_at bigint not null,
  seq bigint not null,
  primary key (space_id, collection, owner, key)
);

create index if not exists records_by_seq on records (space_id, seq);

create index if not exists records_by_gate on records (space_id, collection, gate, owner) where gate is not null;
```

### Endpoint

`POST /v1/records/sync` pushes the outbox and pulls the changes in one round trip.

```jsonc
// request
{ "since": 1042,                     // cursor of the previous reply; 0 asks for everything
  "mutations": [                     // oldest first, at most 50; may be empty (a plain pull)
    { "id": "6f1c…",                 // names this mutation in the reply
      "op": "put",                   // or "delete"
      "collection": "daily.posts", "key": "2026-12-20",
      "own": true,                   // false or absent: the space's record
      "gate": "2026-12-20",          // optional
      "once": true,                  // optional
      "value": { "v": 1, "back": "…", "front": "…" },
      "notify": { "title": "Iris", "body": "posted today's photo", "link": "pond://daily/2026-12-20" },
      "age": 5400 } ] }

// reply 200
{ "cursor": 1050,
  "more": false,                     // true: ask again with this cursor (500 records per reply)
  "minBuild": 0,                     // a build older than this shows "Update Pond"
  "results": [ { "id": "6f1c…", "status": "applied" } ],
        // "applied"   stored
        // "unchanged" already there with this value (a retry): nothing changed, no new seq
        // "conflict"  refused by rule 3 or by a newer edit; "record" holds what is stored
        // "rejected"  will never be accepted; "code" says why: invalid | too_large | quota
  "records": [
    { "collection": "daily.posts", "owner": "<me>", "key": "2026-12-20", "gate": "2026-12-20",
      "value": { … }, "deleted": false, "at": 1797700000000 },
    { "collection": "daily.posts", "owner": "<partner>", "key": "2026-12-20", "gate": "2026-12-20",
      "sealed": true, "notify": { … }, "at": 1797700300000 } ] }
```

Whole-request failures keep today's envelope and codes (`401 unauthorized`, `403 not_member`,
`429 rate_limited`, `400 invalid_request`), so `APIError.isRejection` and the "401 means the invite
stopped working" path apply unchanged.

How the server applies it (one Neon HTTP `transaction([...])`, so one database round trip):

1. `select id from spaces where id = $1 for update` when there are mutations. Within one space
   this makes the order of `seq` the order of commits, so **a cursor can never skip a row** and
   records need no full pull at every cold start (the social tables keep theirs).
2. Per mutation, one upsert whose `where` clause is the rules, then one read of the row:

   ```sql
   with applied as (
     insert into records (space_id, collection, owner, key, gate, once, value, notify, edited_at, seq)
     values ($1, $2, $3, $4, $5, $6, $7::jsonb, $8::jsonb, $9, nextval('record_seq'))
     on conflict (space_id, collection, owner, key) do update
       set value = excluded.value, notify = excluded.notify, deleted = false,
           edited_at = excluded.edited_at, seq = excluded.seq
       where not records.once                          -- rule 3
         and records.edited_at <= excluded.edited_at   -- the newer edit wins
         and (records.value <> excluded.value or records.deleted)   -- a retry changes nothing
     returning 1)
   update records set seq = nextval('record_seq')      -- rule 2, the other side of it:
   where space_id = $1 and collection = $2 and gate = $5 and owner <> $3
     and $5 is not null and exists (select 1 from applied);
   ```

   The second statement is what makes an incremental pull work with gates: when I post, the
   partner's record at the same gate gets a new `seq`, so it arrives in my next delta, now
   readable. `status` is `applied` when the insert returned a row, else `unchanged` when the stored
   value equals the sent one, else `conflict`.
3. The delta, with rule 2 as a `case`:

   ```sql
   select r.collection, r.owner, r.key, r.gate, r.notify, r.deleted, r.edited_at as at, r.seq,
          case when r.gate is null or r.owner = $3 or exists (
                 select 1 from records m where m.space_id = r.space_id and m.collection = r.collection
                    and m.gate = r.gate and m.owner = $3)
               then r.value end as value
   from records r where r.space_id = $1 and r.seq > $2 order by r.seq limit 501;
   ```

   A row whose `value` comes back null is sent as `sealed: true`. The partner learns that I posted
   and when, never what.

**Server-enforced visibility** is therefore one SQL predicate used in two places (the delta and
`GET /v1/media/:id`), not something a client can skip. Its strength equals the strength of
`X-Member`; see section 5 for what that means today.

### The Swift side (`PondCore/Records/`)

```swift
public struct RecordCollection<Value: Codable & Equatable & Sendable>: Sendable {
    public enum Ownership: Sendable { case shared, own }
    public enum Rule: Sendable { case newestWins, once, sealed }   // sealed: gate = key unless given
    public init(_ name: String, ownership: Ownership, rule: Rule = .newestWins, version: Int = 1)
}

public struct Record<Value>: Identifiable {
    public let key: String
    public let owner: MemberID?        // nil: the space's
    public let value: Value?           // nil while sealed
    public let isSealed: Bool
    public let isPending: Bool         // still in this phone's outbox
    public let editedAt: Date
}

public struct Notify: Codable, Hashable, Sendable { public var title, body, link: String }
public struct Attachment: Sendable { public let id: UUID; public let data: Data; public let contentType: String }

/// What mini apps use. Observable: a view or model that reads a collection is redrawn when it changes.
@MainActor @Observable
public final class Records {
    public func all<V>(_ c: RecordCollection<V>) -> [Record<V>]                    // live records of every owner
    public func mine<V>(_ c: RecordCollection<V>, _ key: String) -> Record<V>?
    public func of<V>(_ member: MemberID, _ c: RecordCollection<V>, _ key: String) -> Record<V>?
    public func shared<V>(_ c: RecordCollection<V>, _ key: String) -> Record<V>?
    public func put<V>(_ value: V, in c: RecordCollection<V>, key: String, gate: String? = nil,
                       notify: Notify? = nil, attachments: [Attachment] = [])
    public func update<V>(in c: RecordCollection<V>, key: String, default: V? = nil,
                          notify: Notify? = nil, _ change: (inout V) -> Void)
    public func delete<V>(from c: RecordCollection<V>, key: String)
    public func sync() async
}

/// The wire, with two implementations: HTTP and the in-memory server used by demo mode,
/// snapshots and tests (as `APIClient` has `HTTPAPIClient` and `DemoAPIClient` today).
public protocol RecordsAPI: Sendable {
    func sync(since: Int, mutations: [RecordMutation]) async throws -> SyncReply
    func upload(_ attachment: Attachment, collection: String, key: String, gate: String?) async throws
    func media(_ id: UUID) async throws -> Data
}
```

Underneath is `actor RecordSync`, written on the pattern of `SyncEngine` (same shape, same test
style, its fuzz test ported): state = what the server last said + an outbox; the view is the
server state with the outbox applied.

- **Offline writes.** `put`/`update`/`delete` change the view at once and append to the outbox,
  which is on disk before the call returns. The app can be killed at any point.
- **Flush.** Attachments first, one `PUT /v1/media/:id` each; then all pending mutations in one
  `sync` call. `applied`/`unchanged` acknowledge; `conflict` drops the mutation and adopts the
  stored record; `rejected` drops it and undoes the local effect. A transport error, `5xx`, `429`
  or `401` leaves everything queued, exactly as `APIError.isRejection` decides today.
- **Idempotency.** Keys are chosen by the client, so sending a mutation twice stores it once;
  a retry is `unchanged` and does not bump `seq`, so it is not news on the other phone.
- **Deltas.** Incremental from the stored cursor. A full pull (`since: 0`) happens on a phone's
  first sync, on pull-to-refresh, and when the server's cursor is behind the phone's (a restored
  database), the same guard `SyncEngine.pull` has.
- **Coalescing.** A queued mutation that was never sent is replaced by a later one on the same
  record (`PendingMutation.supersedes`).
- **Files.** `records/<member>/<collection>.json` per collection, and `records/<member>/_sync.json`
  for cursor and outbox, written after the collection files so a crash between the two only
  causes a resend. One writer per member (the seat), as today.

### Schema evolution with one phone on an older build

1. **Add fields at the top level of a value; never rename or repurpose one.** Decoders ignore
   what they do not know.
2. **An old build must not erase what a new build added.** `Records` keeps each value as raw JSON.
   On `put`/`update` it overlays the encoded new value on the stored object and keeps the keys the
   build's type did not round-trip. This is generic (about 20 lines) and is the property that makes
   mixed builds safe for editable records such as a workout day.
3. **A breaking change bumps `"v"` inside the value.** A build whose `RecordCollection.version` is
   lower treats that record as present but unreadable: it shows "Update Pond to see this", and it
   never writes that key.
4. **Last resort:** the server raises `minBuild` in the sync reply and older builds show an update
   banner. The check ships in v1 because only a build that already has it can obey it.
5. The server never needs a migration for a mini app's data: values are opaque.

### Rejected

- **Per-mini-app tables and endpoints.** Four times the code, and every future mini app would need
  a backend change, which fails the extensibility requirement.
- **A policy file on the server per collection** (`{ write: 'own', reveal: 'mutual' }`). The three
  rules ride on the record, so there is nothing to register and nothing to forget.
- **Moving likes, comments and captions into records.** No requirement; risk to working code.
- **Sharing one generic outbox between `SyncEngine` and `RecordSync` now.** It would mean editing
  the proven engine to save about 80 lines. Copy the pattern, port the tests; merge later if both
  ever need the same change.
- **CloudKit shared zones, Firebase, Supabase, a CRDT library.** CloudKit cannot be tested on
  Linux, ties members to Apple IDs and cannot seal a record until the reader has posted. The
  others replace a backend that already exists and is tested. A CRDT solves concurrent editing of
  one document by two people, which none of the mini apps has.
- **Compare-and-set with revision numbers and client merge functions.** The web workout page has
  a merge (`mergeDay`) only because it synced whole days every three minutes. With per-change
  syncing and one phone per member there is nothing to merge; newest-wins is the web app's
  documented behaviour anyway.
- **SQLite on the phone.** JSON files per collection are enough for years of two people's data
  (a year of workout days is about 300 KB) and need no dependency on Linux.

---

## 4. Backend

### Layout

Two route files and one schema block are added. Nothing existing moves.

```
backend/
  api/index.ts                     unchanged
  public/content/questions.v1.json question packs, served by Vercel's CDN as a static file
  src/app.ts                       + registerRecordRoutes(app, deps), registerMediaRoutes(app, deps)
  src/auth.ts http.ts deps.ts spaces.ts                unchanged
  src/routes/manifest.ts social.ts spaces.ts           unchanged
  src/routes/records.ts            POST /v1/records/sync
  src/routes/media.ts              PUT, GET, DELETE /v1/media/:id
  src/records/rules.ts             zod schemas, the three rules as SQL fragments, quotas (pure)
  src/db/schema.sql                + record_seq, records, media
  test/records.test.ts  test/media.test.ts  test/records-conformance.test.ts
```

Routing stays one Hono app in one Vercel function (`vercel.json` rewrites everything to `/api`).
Static files in `public/` are served before the rewrite (as `public/robots.txt` is today), so
`GET /content/questions.v1.json` costs no function invocation and needs no code; `scripts/dev.ts` gets three lines to serve the
same folder locally.

### Schema and migrations

Keep the one idempotent `schema.sql` run by `POST /admin/migrate`. Rules, written at the top of
the file: only `create ... if not exists` and `alter table ... add column if not exists`; no
procedural blocks (the splitter in `db/migrate.ts` cuts on `;` at line ends); a destructive change
gets a one-off admin route, not a framework. After every deploy: migrate, then the live tests
(section 9).

### Media for the daily photo

**Decision: the bytes go into Postgres, in a `media` table, served by the API.** It works on day
one with nothing for the owner to click, it runs in the PGlite test harness, and the gate is the
same SQL predicate as for records.

```sql
create table if not exists media (
  space_id uuid not null references spaces (id) on delete cascade,
  id uuid not null,
  owner uuid not null references members (id) on delete cascade,
  collection text not null,
  key text not null,
  gate text,
  content_type text not null,
  size int not null,
  sha256 text not null,
  body bytea not null,
  created_at bigint not null,
  primary key (space_id, id)
);
```

| Method | Path | Notes |
|---|---|---|
| `PUT` | `/v1/media/:id?collection=daily.posts&key=2026-12-20&gate=2026-12-20` | Body: the raw bytes. `Content-Type: image/heic` or `image/jpeg`. At most 600 KB (`413 too_large`). The id is a client UUID: the same bytes again is `200`, other bytes under a used id is `409 conflict`. Replies `{ id, size }`, `201` when new. |
| `GET` | `/v1/media/:id` | The bytes, `Cache-Control: private, max-age=31536000, immutable`. `403 sealed` under rule 2 (the caller is not the owner and has no record at that gate in that collection). `404 not_found`. |
| `DELETE` | `/v1/media/:id` | Owner only. Also done by the server when the record `(collection, owner, key)` is deleted. |

The phone uploads before it sends the record that names the media ids (`RecordSync` orders this),
so a record never points at bytes that are not there. Uploads older than a week that no record's
`(collection, owner, key)` matches are removed by a statement run on each upload, the way
`limitPerHour` already prunes `rate_limits`.

Sizes: the phone encodes HEIC (`UIImage.heicData()`, JPEG when that returns nil): the back photo
at 1440 px on the long edge, the selfie at 960 px, about 200 KB together per person per day, so
about 150 MB a year for one couple. Neon's free tier holds 0.5 GB, which is roughly three years of
one couple and not a second couple. Hence the quotas below, and hence the path to scale:

**Path to scale.** `routes/media.ts` reaches the bytes through two functions,
`storeMedia(deps, row, bytes)` and `loadMedia(deps, spaceId, id)`. Moving to object storage
replaces their bodies and nothing else: the table keeps the metadata and the gate, and `GET`
answers with a redirect to a presigned URL. The intended target is **Neon Object Storage** (S3
API, 5 GB free per project, same vendor and credentials as the database); as of December 2026 it
is offered in four regions and this project's database is in US West, so it is checked at the
time, with Cloudflare R2 (10 GB free, one sign-up by the owner) as the fallback. Trigger: total
media above 250 MB, or a second couple posting photos.

Rejected: Vercel Blob (paused on this account); R2 on day one (owner clicks); base64 inside
record values (a 64 KB cap exists for a reason, and deltas would carry photos); thumbnails made on
the server (no image library on a free function; Nuke downsamples and caches on the phone).

### Rate limits and quotas

All through the existing `limitPerHour` and constants next to the routes.

| What | Limit | Answer |
|---|---|---|
| Record mutations | share the space's existing `writes:<space>` budget of 3,000 an hour; a mutation costs 2 | `429` |
| Mutations per request | 50 | `400` |
| A record's value | 64 KB | `rejected: too_large` |
| Live records per space | 50,000 | `rejected: quota` |
| Media uploads | 60 an hour per space (`media:<space>`) | `429` |
| A media object | 600 KB | `413` |
| Media per space | 200 MB | `409 quota` |
| Media over all spaces | 350 MB, so photos can never fill the database that holds everything else | `409 quota` |

A pull without mutations is not counted, like `GET /v1/social` today. `GET /admin/stats` (behind
the admin token) returns records and media bytes per space and in total, so the trigger for moving
the photos out of Postgres is a number someone can read.

### What a new mini app adds on the server

**Nothing.** It picks collection names and writes records. If it needs static content (as the
question packs do), it adds a JSON file under `backend/public/content/`. Only a mini app that needs
the server to *do* something (scrape Google Photos, as InstaDuck does) adds a route file.

---

## 5. Identity and security

### Change now (all without the owner)

1. **Invite and member id move to the Keychain.** `PondCore` gets
   `protocol SecretStore { func load(_ name: String) -> Data?; func save(_ data: Data, as name: String) throws; func remove(_ name: String) throws }`
   with a file-backed implementation for Linux, tests and demo mode. The app target adds
   `KeychainSecretStore` (about 40 lines, `kSecClassGenericPassword`,
   `kSecAttrAccessibleAfterFirstUnlock` so background refresh can sync, not synchronizable).
   `SpaceModel` reads `.session` and `.pendingJoin` from it; on first launch it moves an existing
   `session.json` across and deletes the file. Gain: the invite leaves plain files and backups,
   and reinstalling from TestFlight keeps you in your space.
2. **The invite stays out of git.** `INSTADUCK_INVITE` is renamed `POND_INVITE` and stays an empty
   build setting in `project.yml` (the README today says to write the invite into that file).
   `scripts/testflight_local.sh` gains one generic line: when
   `~/.appstoreconnect/<bundle id>.xcconfig` exists on the Mac it is passed to `xcodebuild` with
   `-xcconfig`, and that file holds `POND_INVITE`. A build without it starts at the welcome
   screen, which is the build any other couple uses.
3. **Quotas per space** on records and media (section 4), so neither a leaked invite nor a
   stranger's space can exhaust the shared free tier.
4. **`pond://join/<invite>`** is handled by the shell, so the partner joins by tapping a link in a
   message. `SpaceModel.invite(in:)` already extracts an invite from a link.
5. **The bundle id stays `com.wesleyzhao.instaduck`.** The name under the icon becomes "Pond"
   (`CFBundleDisplayName`). A new bundle id would cost the owner a new app record in App Store
   Connect, which Apple offers no API for; the id is invisible to users. `testflight.json` gets
   `"scheme": "Pond"` and the new repository name.

### Stays as it is, said plainly

Anyone holding the invite can send either member's id in `X-Member`. The sealed rule is enforced
by the server per member id, so the shipped app can never show a partner's answer early, and
neither can a modified client that is honest about who it is. A person who extracts the invite
and forges the header can read both sides. For two people who share one invite on purpose this is
the right cost; it is the first thing to close when strangers' spaces matter.

### Later (one milestone, together with push, because both need the same table)

- `devices (id, space_id, member_id, token_hash, apns_token, created_at, last_seen)` and
  `POST /v1/devices { member }`, which trades the invite for a per-device token stored in the
  Keychain. Requests then carry the device token; `X-Member` goes away; the member is whatever
  the device registered as. A seat that is already taken can be claimed again only with a tap on
  the other phone. From then on rule 2 holds against the partner too.
- A member-facing "new invite code" (`POST /v1/space/invite`); today only the admin route rotates.
- Other couples at scale: external TestFlight (one Beta App Review, owner clicks) or the App
  Store, Sign in with Apple as the account, and a create-space flow without a Google Photos album
  (the server already accepts `albumUrls: []`; the welcome screen needs the option).

Other couples **today** need nothing new: `POST /v1/spaces` is public and rate limited, the
welcome screen creates a space, and every table is keyed by `space_id`.

---

## 6. Notifications

Three mechanisms, all local, all planned by pure code in `PondCore` and executed by one adapter in
the app target.

```swift
// PondCore
public protocol NotificationScheduler: Sendable {
    func authorize() async -> Bool
    /// Makes the pending local notifications equal to `plan`: adds, replaces by id, removes the rest.
    func replaceScheduled(with plan: [PlannedNotification]) async
    func show(_ notification: PlannedNotification) async
}
```

`Shell/LocalNotifications.swift` implements it with `UNUserNotificationCenter` (about 50 lines).
`ShellModel.plannedNotifications()` concatenates every mini app's `notifications(from:)`, sorts by
time and keeps the first 60 (iOS holds 64 per app). It is recomputed when the app becomes active,
when a mini app calls `notificationsChanged()`, and after a background refresh. Permission is
asked the first time Daily or Questions is opened, not at launch.

**1. The daily random moment, without a server.** Both phones compute the same instant:

```swift
// DailyCore
public enum DailyMoment {
    /// Depends only on the space, the day and the window the couple set, so two phones agree
    /// without talking. The "v1" in the seed is the algorithm's version.
    public static func instant(space: String, day: DayStamp, window: DailyWindow, zone: TimeZone) -> Date {
        var random = SeededRandom("daily.moment.v1", space, day.description)
        let minute = window.start + Int(random.unit() * Double(window.end - window.start))
        return day.start(in: zone).addingTimeInterval(Double(minute) * 60)
    }
}
```

`SeededRandom` (FNV-1a + SplitMix64, already in the repository and already documented as stable
across launches and platforms) makes this exact. `DailyModel.notifications(from:)` returns the
next 14 moments (`daily.moment.<day>`) plus, for today, a reminder two hours later that is dropped
from the plan once I have posted. The window (default 10:00 to 21:00) lives in the shared record
`daily.settings` / `window` and the zone is the space's (`pond.settings` / `prefs`), so changing
either on one phone changes both, and two partners in different cities are nudged at the same
instant.
If a phone is not opened for 14 days the moments stop; opening it once plans the next 14.

**2. "Your partner posted / answered", without push.** The sender attaches `notify` to the record.
The receiving phone turns it into a notification when it first sees that record:

- In the foreground (the 20 s tick): a banner inside the app and the badge on the switcher button.
- In the background: `BGAppRefreshTask` (identifier `com.wesleyzhao.instaduck.refresh`,
  `UIBackgroundModes: fetch`). The handler calls `ShellModel.backgroundRefresh()`, which syncs
  records once and returns a `PlannedNotification` (with `fireAt: nil`) for each record from
  another member that carries `notify` and is newer than the persisted `lastNotified` cursor. iOS
  decides when the task runs, typically a few times a day for an app that is used daily. So this
  is late and not guaranteed, which is the honest meaning of "acceptable without push".
- As a floor that needs no network: the questions app plans a daily reminder at the couple's
  chosen time ("Today's question is waiting"), dropped once I answered.

**3. Later, real push.** Nothing above changes shape. The server gains the `devices` table from
section 5 and, when it applies a mutation that has `notify`, sends that same title, body and link
through APNs to the other members' devices, with the record's identity as `apns-collapse-id`.
The phone uses the same string as the local notification id, so a push and a background refresh
never show the same thing twice. The owner's one task is creating an APNs key; it becomes a step
in the `checklist` of `testflight.json`, which the setup helper already walks through. The daily
moment stays local even then: it needs no server.

Rejected: a server cron that picks the moment (a server job and a push dependency for something a
pure function does); silent polling by background `URLSession` tricks; planning the partner's
events locally by guessing.

---

## 7. The mini apps

Display names are one string each in a descriptor; the ids below are what code uses.

### 7.1 Daily photo (`daily`, shown as "Ripple")

Once a day, at the shared moment, both partners are nudged. The camera screen takes the back photo
and then the selfie (one shutter tap; the session switches cameras itself). The post is sealed:
each sees the other's only after posting their own, enforced by rule 2. A round opens at the day's
moment and closes at the next day's; a post is marked on time (within five minutes) or late by so
long. History is a month calendar of past days with both photos, and a streak count. A missed day
keeps the partner's photo sealed, which is the point of the genre.

```swift
// DailyCore
public struct DailyPost: Codable, Equatable, Sendable {
    public var v = 1
    public var back: UUID                 // media ids
    public var front: UUID
    public var takenAt: Date
    public var lateBy: Int                // seconds after the moment; 0 when on time
    public var caption: String?
}
public struct DailyWindow: Codable, Equatable, Sendable { public var v = 1; public var start = 600; public var end = 1260 }   // minutes after midnight

public enum Daily {
    public static let posts  = RecordCollection<DailyPost>("daily.posts", ownership: .own, rule: .sealed)   // key = gate = day
    public static let window = RecordCollection<DailyWindow>("daily.settings", ownership: .shared)          // key "window"
    public static let descriptor = MiniAppDescriptor(id: "daily", title: "Ripple", symbol: "camera.aperture") { DailyModel($0) }
}

@MainActor @Observable public final class DailyModel: MiniAppModel {
    public enum Today: Equatable {
        case waiting(until: Date)                      // before today's moment; yesterday is shown
        case open(partnerPosted: Bool)                 // time to post
        case sending                                   // mine is in the outbox
        case posted(mine: DailyPost, theirs: DailyPost?)   // theirs nil: partner has not posted yet
    }
    public var today: Today { get }
    public var history: [DailyDay] { get }             // newest first
    public var streak: Int { get }
    public func post(back: Data, front: Data, caption: String?)
}
```

App target: `MiniApps/Daily/CameraController.swift` wraps `AVCaptureSession` behind
`protocol CameraFeed` so the capture screen can be rendered in a snapshot with a still image;
`Components/MediaImage.swift` loads `/v1/media/:id` through Nuke with the auth headers, cached by
media id. `NSCameraUsageDescription` goes into `project.yml`.

### 7.2 Questions (`questions`, shown as "Deep End")

One question a day for both. Each answers privately; the answers are revealed to each other only
when both have answered (rule 2). An unanswered day can be answered later, which reveals that
day's pair then. History lists past days. Packs group questions by theme; the couple enables packs
in settings. All content is original and lives in `backend/public/content/questions.v1.json`
(shape: `{ "version": 3, "packs": [{ "id", "title", "blurb", "questions": [{ "id", "text" }] }] }`,
ids never reused, questions only appended), fetched with an ETag and cached, with a copy bundled in
`QuestionsCore/Resources` for a first launch offline. A test checks ids are unique and that the
default packs hold at least 365 questions.

Both phones must show the same question. The day's question is pinned by a write-once record:
the first phone to open the day computes the next unasked question of the enabled packs (a pure
function of packs, settings and history) and puts it with `once`; if the partner's phone got there
first, the reply is `conflict` with the stored record and the phone shows that one.

```swift
// QuestionsCore
public struct QuestionOfDay: Codable, Equatable, Sendable { public var v = 1; public var question: String; public var pack: String }
public struct Answer: Codable, Equatable, Sendable { public var v = 1; public var question: String; public var text: String }  // up to 2,000 characters
public struct QuestionSettings: Codable, Equatable, Sendable { public var v = 1; public var packs: [String]; public var reminderMinute = 480 }

public enum Questions {
    public static let days     = RecordCollection<QuestionOfDay>("questions.days", ownership: .shared, rule: .once)   // key = day
    public static let answers  = RecordCollection<Answer>("questions.answers", ownership: .own, rule: .sealed)        // key = gate = day
    public static let settings = RecordCollection<QuestionSettings>("questions.settings", ownership: .shared)         // key "prefs"
}

@MainActor @Observable public final class QuestionsModel: MiniAppModel {
    public enum Day: Equatable {
        case unanswered(question: Question, partnerAnswered: Bool)
        case waiting(question: Question, mine: String)            // I answered, partner has not
        case revealed(question: Question, mine: String, theirs: String)
    }
    public var today: Day? { get }                 // nil until the packs are loaded
    public var history: [(day: DayStamp, state: Day)] { get }
    public func answer(_ text: String, for day: DayStamp)
}
```

### 7.3 Workout log (`lift`, shown as "Paddle")

A native port of `<workout-web-app>/public/index.html`. The program (16 weeks, 3 days,
465 exercises of five kinds: `text`, `sr`, `pct`, `total`, `run`) is the JSON in that page's
`<script id="prog">`. It is bundled as `program-full.json`. The scaled variant is **not** ported as
code: the page's scaling function `for<Name>()` (25 lines of regex rewrites) is run once under Node by
`tools/lift/export-program.mjs` and its output is bundled as `program-scaled.json`. Each member
picks a variant in settings; nothing is tied to a name.

Ported as pure Swift, each with parity fixtures produced by running the page's own functions under
jsdom (`tools/lift/parity.mjs` writes `Tests/LiftCoreTests/Fixtures/parity.json`): `target`
(percent of max, bodyweight percent, rounding), `daySuggest` / `lastW` / `suggestW` (suggested
weight), `lastTime` (last week's sets, with the page's name aliases), `initSets`, renames for a day
or from a week on, `nextSet`, the set/break timer and its log, `dayHas`, and the CSV export. The
rest timer is local to the phone; starting a break plans a notification (`lift.rest`) for its end.

A day's document keeps the web app's JSON shape, so importing is a copy:

```swift
// LiftCore
public struct LiftDay: Codable, Equatable, Sendable {       // key "w<week>d<day>", e.g. "w0d1"
    public var v = 1
    public var date = ""                                    // "2026-12-20"
    public var note = ""
    public var ex: [String: ExerciseLog] = [:]              // "p3": planned exercise 3; "a<id>": added
    public var add: [AddedExercise] = []
    public var log: [TimerEntry] = []                       // sets and breaks, with start and end
}
public struct ExerciseLog: Codable, Equatable, Sendable { var note = ""; var c = 0; var done = false; var nm: String?; var sets: [SetLog] = [] }
public struct SetLog: Codable, Equatable, Sendable { var id: String; var pi: Int?; var w = ""; var r = ""; var done = false; var note = "" }
public struct LiftSettings: Codable, Equatable, Sendable {  // key "prefs"
    public var v = 1
    public var variant = "full"                             // or "scaled"
    public var maxes: [String: String] = [:]                // clean, cleanpull, squat, bench, deadlift
    public var bw = "", round = "5", unit = "lb"
    public var rest = 120
    public var names: [String: RenameRule] = [:]
}

public enum Lift {
    public static let days     = RecordCollection<LiftDay>("lift.days", ownership: .own)
    public static let settings = RecordCollection<LiftSettings>("lift.settings", ownership: .own)
}
```

Both collections are owned and unsealed, so each partner writes only their own log and reads the
other's: the "Partner" view is the same week grid, read only, built from
`records.of(partner, Lift.days, key)`. Existing logs come in through Settings, "Import from Sprint
Lift Log": paste the backup JSON the web page already exports (`{ app: "sfs", v: 1, settings,
sessions }`); `LiftImport.records(from:)` is pure and tested against
`workout-web-app/tests/fixtures`. No secret of the old site is needed.

### 7.4 Games, later

A turn-based game is a collection of moves: key `<game>/<turn>`, shared, `once`, so a turn is
played exactly once and a double tap or a race resolves to the stored move. The board is a pure
fold over the moves. A simultaneous choice (both pick, then reveal) is two owned records with a
gate. "Your turn" is `notify`. No server change, which is the test that the three rules are the
right ones.

---

## 8. Extension guide in brief

Adding a mini app touches five places and no backend file. The example is real code in the
repository (`GroceryCore`, registered in DEBUG builds), so the guide cannot rot.

**1. Declare the target** in `ios/Packages/PondKit/Package.swift`:

```swift
.target(name: "GroceryCore", dependencies: ["PondCore"]),
.testTarget(name: "GroceryCoreTests", dependencies: ["GroceryCore"]),
```

**2. Write the model**, `Sources/GroceryCore/Grocery.swift`:

```swift
import Foundation
import Observation
import PondCore

public struct GroceryItem: Codable, Equatable, Sendable {
    public var v = 1
    public var name: String
    public var done = false
}

public enum Grocery {
    public static let items = RecordCollection<GroceryItem>("grocery.items", ownership: .shared)
    public static let descriptor = MiniAppDescriptor(id: "grocery", title: "Groceries", symbol: "cart") { GroceryModel($0) }
}

@MainActor @Observable
public final class GroceryModel: MiniAppModel {
    private let context: MiniAppContext
    public init(_ context: MiniAppContext) { self.context = context }

    public var items: [Record<GroceryItem>] {
        context.records.all(Grocery.items).sorted { $0.editedAt < $1.editedAt }
    }
    public var summary: MiniAppSummary {
        let left = items.filter { $0.value?.done == false }.count
        return MiniAppSummary(badge: 0, line: left == 0 ? "Nothing to buy" : "\(left) to buy")
    }
    public func add(_ name: String) {
        context.records.put(GroceryItem(name: name), in: Grocery.items, key: UUID().uuidString.lowercased(),
            notify: Notify(title: context.me.name, body: "added \(name) to the list", link: "pond://grocery"))
    }
    public func toggle(_ key: String) { context.records.update(in: Grocery.items, key: key) { $0.done.toggle() } }
    public func remove(_ key: String) { context.records.delete(from: Grocery.items, key: key) }
}
```

**3. Test it on Linux** with two phones on the in-memory server (`PondWorld` is in `PondCore`; it
is what demo mode and snapshots use too):

```swift
@MainActor final class GroceryTests: XCTestCase {
    func testAnItemAddedOnOnePhoneShowsOnTheOther() async {
        let world = PondWorld()
        let mine = GroceryModel(world.phone(0)), theirs = GroceryModel(world.phone(1))
        mine.add("Oat milk")
        await world.settle()
        XCTAssertEqual(theirs.items.map(\.value?.name), ["Oat milk"])
        theirs.toggle(theirs.items[0].key)
        await world.settle()
        XCTAssertEqual(mine.items[0].value?.done, true)
    }
}
```

`swift test --package-path ios/Packages/PondKit --filter GroceryCoreTests`

**4. Write the view and register it**, `ios/Pond/MiniApps/Grocery/`:

```swift
struct GroceryView: View {
    let model: GroceryModel
    @State private var draft = ""
    var body: some View {
        NavigationStack {
            List { /* rows from model.items; swipe to remove; tap to toggle */ }
                .navigationTitle("Groceries")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { PondButton() } }
        }
    }
}

extension MiniAppUI {
    static let grocery = MiniAppUI(Grocery.descriptor, tint: .green,
        root: { GroceryView(model: $0) },
        snapshots: [
            Snapshot("grocery/empty"),
            Snapshot("grocery/list") { world, model in
                model.add("Oat milk"); GroceryModel(world.phone(1)).add("Lemons")
                await world.settle()
            },
        ])
}
```

Then one line: add `.grocery` to `Registry.miniApps`.

**5. Look at it on the Mac:** `scripts/snapshots_local.sh grocery` builds for "My Mac (Designed for
iPad)", renders every `Snapshot` whose name starts with `grocery/` at 393x852 in light and dark,
and leaves the PNGs in `ios/build/snapshots/`.

Backend: nothing. The server has never heard of `grocery.items`; the first `put` creates it, both
phones sync it, a retry is harmless, an offline edit queues, and the partner gets the `notify`.

`docs/EXTENDING.md` is this section plus the rules of section 3 (schema evolution) and the
checklist: Core target imports only `PondCore`; every stored value has `v`; every screen state has
a `Snapshot`; `PondButton` on every root screen.

---

## 9. Verification

| Layer | How | Where | Cost |
|---|---|---|---|
| All logic | `swift test` on PondKit: models, engines, record sync (unit + the ported fuzz test), shell arrangement, notification plans, the daily moment, the question picker, workout parity fixtures | container | free, about a minute |
| Server | `npm run typecheck && npm test`: existing 245 tests plus records, media, quotas, the gate, on PGlite | container | free |
| Swift and server agree | `docs/conformance/records.json`: scripted scenarios (two members, steps, expected `results` and `records`) run three ways: by vitest against the Hono app, by `RecordsConformanceTests` against the Swift in-memory server, and by the same Swift test against a deployed backend. This is what keeps demo mode honest about the three rules. | container | free |
| Module boundaries | `scripts/check_boundaries.py` | container | free |
| Everything above at once | `scripts/check.sh`, run before every pull request. There is no automatic CI. | container | free |
| Two phones, real backend | `LiveBackendTests` (existing pattern): two models against the deployed API, now also records, a sealed pair revealed, a media upload read back, a refused early read of sealed media. Runs in a dedicated "Pond Test" space (`POND_LIVE_URL`, `POND_LIVE_INVITE`), because write-once records cannot be put back; the existing likes-and-comments live test keeps running in the real space and still cleans up. After every backend deploy. | container to Vercel | free |
| It compiles | `xcodegen` + `xcodebuild build-for-testing`, destination "My Mac (Designed for iPad)". Required for every pull request that touches `ios/Pond/`. | owner's Mac | free |
| Every state of every screen | `PondSnapshotTests`, a unit-test bundle hosted in the app. It walks `Registry.miniApps[*].snapshots` plus the shell's own (launch, welcome, choose member, switcher, settings); for each it builds a `PondWorld`, runs the snapshot's setup, mounts the view in a 393x852 window, renders with `drawHierarchy` and writes a PNG, light and dark, a subset at the largest text size. It fails on a blank image. The agent reads the PNGs. No golden images are committed: they would churn with every Xcode update, and the reviewer of a PNG is the agent that changed the view. | owner's Mac | free, about 3 s per screen |
| Place is kept | A hosted test mounts `ShellView`, moves InstaDuck to the profile tab, switches to Lift and back, and asserts the tab and takes a snapshot. The switching rules themselves are `ShellModel` tests on Linux. | owner's Mac | free |
| Taps and gestures | `PondUITests` (today's `SmokeTests`, plus one flow through the switcher). Needs a simulator or the owner's screen. | see below | |
| The release build | `scripts/testflight_local.sh` on the Mac, then one manual pass on the phone | owner's Mac | free |

**The one paid run** is spent at the v1 release candidate, and only for what nothing else can do:
`PondUITests` on an iPhone simulator on a GitHub macOS runner (manual `workflow_dispatch`, one
job, screenshots through the job log as `scripts/ci/fetch_run.sh` already does). If the owner's Mac
is idle at that point and the owner agrees, the same tests run there instead and the paid run is
not spent at all.

What stays unverified by machine, said in advance: the camera capture on a real iPhone, the
notification permission prompt, background refresh timing. Each is a thin adapter over tested
logic, and each is on the first-launch checklist for the owner's phone.

---

## 10. Build order

Small pull requests, each one change with its own check. "C" means verified in the container
alone; "M" means it also needs a build and snapshots on the Mac.

| # | Pull request | Touches | Check | After |
|---|---|---|---|---|
| 1 | **Pond baseline**: README, `testflight.json`, `scripts/check.sh`, `scripts/check_boundaries.py`, decision log | top level, `scripts/` | C: check.sh | |
| 2 | **Mechanical moves**: `Packages/InstaDuckCore` to `Packages/PondKit` with all six targets declared (new ones hold one placeholder file); `ios/InstaDuck` to `ios/Pond` with views under `MiniApps/InstaDuck`; target and scheme "Pond", display name "Pond"; `PondCore` receives the files of section 1 | `ios/` | C: 262 tests. M: build | 1 |
| 3 | **Snapshot harness**: `PondSnapshotTests`, `Snapshot`, `scripts/snapshots_local.sh`, snapshots of every existing InstaDuck screen from the demo couple | `ios/project.yml`, `ios/PondSnapshotTests`, `MiniApps/InstaDuck/InstaDuckSnapshots.swift` | M: PNGs read one by one | 2 |
| 4 | **Records contract**: `docs/RECORDS.md` (section 3 and 4 of this document as the wire contract) and `docs/conformance/records.json` | `docs/` | C: review | 1 |
| 5 | **Backend: records and media** | `backend/src/routes/records.ts`, `media.ts`, `records/rules.ts`, `schema.sql`, tests | C: npm test, conformance. Then deploy, migrate, conformance against the live URL | 4 |
| 6 | **PondCore: records** (`RecordCollection`, `Records`, `RecordSync`, `HTTPRecordsAPI`, in-memory server, `PondWorld`) | `Sources/PondCore/Records`, tests | C: unit, fuzz, conformance; live two-phone test once 5 is deployed | 2, 4 |
| 7 | **Split `AppModel`** into `SpaceModel` and `InstaDuckModel`; `MiniAppModel`, `MiniAppContext`, `ShellModel` with InstaDuck as the only mini app; views read the two models | `Sources/PondCore/Space`, `Shell`; `Sources/InstaDuckCore`; `ios/Pond` | C: the 56 model tests, re-homed. M: snapshots identical to PR 3's | 3, 6 |
| 8 | **Shell UI**: `ShellView`, `PondButton` in the feed and profile headers, `SwitcherSheet`, arrangement record, `PondSettingsView` (the "You", invite and leave sections of `SettingsView` move here), onboarding rebranded, placeholder registrations for Daily, Questions and Lift, `GroceryCore` example, all Info.plist keys later PRs need (camera text, background task id, `pond` URL scheme) | `ios/Pond/Shell`, `project.yml`, `GroceryCore` | C: ShellModel tests. M: snapshots, place-kept test | 7 |
| 9 | **Notifications, background refresh, deep links, Keychain** | `PondCore/Notifications`, `Shell/` adapters | C: plan tests, secret-store migration test. M: build | 8 |
| 10a | **LiftCore**: program JSONs, parity fixtures, ported logic, import | `Sources/LiftCore`, `tools/lift` | C | 6 |
| 10b | **QuestionsCore** and the question packs | `Sources/QuestionsCore`, `backend/public/content` | C | 6 |
| 10c | **DailyCore** | `Sources/DailyCore` | C | 6 |
| 11a | **Lift views** | `ios/Pond/MiniApps/Lift` | M: snapshots | 8, 10a |
| 11b | **Questions views** | `ios/Pond/MiniApps/Questions` | M: snapshots | 8, 10b |
| 11c | **Daily views**, camera, `MediaImage` | `ios/Pond/MiniApps/Daily`, `Components/MediaImage.swift` | M: snapshots | 8, 9, 10c |
| 12 | **Polish**: app icon, copy pass, empty and error states, accessibility pass on snapshots, `docs/EXTENDING.md`, `docs/ARCHITECTURE.md` rewritten for Pond | docs, assets | M | 11a-c |
| 13 | **Release**: check.sh, live tests, full snapshot review, UI tests (the paid run or the idle Mac), TestFlight upload, first-launch checklist on both phones | none | all | 12 |

Edges (a pull request can start when everything to the left of its arrow is merged):

```
1        -> 2, 4
2        -> 3, 6 (6 also needs 4)
4        -> 5
3, 6     -> 7 -> 8 -> 9
6        -> 10a, 10b, 10c
8, 10a   -> 11a
8, 10b   -> 11b
8, 9, 10c -> 11c
11a, 11b, 11c -> 12 -> 13
```

Parallel work that never touches the same files: {2, 4} after 1; {3, 5, 6} once 2 and 4 are in;
{10a, 10b, 10c} after 6, alongside 7 to 9; {11a, 11b, 11c} after 8. Three things make that true and are done
early on purpose: PR 2 declares every target in `Package.swift`; PR 8 puts every mini app's
registration and Info.plist key in place; `schema.sql` is edited by PR 5 only. The Mac is one
machine, so "M" checks queue; the Core pull requests (5, 6, 10a-c) never need it.

---

## 11. Risks and what I rejected

### Risks

| Risk | Why it is real | What holds it |
|---|---|---|
| The `AppModel` split breaks a subtle race (`opening`, `adoptions`, a cancelled poll making a request) | 7 race tests exist because these bugs happened | Bodies are moved, not rewritten; 56 tests move with them; snapshots before and after must match; it is one pull request with nothing else in it |
| Photos fill the 0.5 GB database | 150 MB a year per couple | Per-space and global quotas answer `409` long before; the two-function seam to object storage; a size line in `GET /admin/stats` |
| A notification does not arrive | Background refresh is at iOS's discretion; local plans end after 14 days unopened | The moment itself is exact and offline; partner events are worded as late-tolerant; the APNs path changes no shapes |
| The sealed rule is only as strong as `X-Member` | One shared invite | Stated in the app's settings copy and in section 5; closed by device tokens in the push milestone |
| The Swift in-memory server drifts from the real one | Two implementations of three rules | One conformance file run against both and against production |
| SwiftUI and camera code cannot be compiled in the container | Constraint | Views hold no logic; every state has a snapshot; a Mac build gates every view pull request; the camera sits behind `CameraFeed` |
| JSON files rewritten whole on each change | A workout day is rewritten per set | One file per collection; a year of days is about 300 KB; the store sits behind `Records`, so SQLite can replace it without touching a mini app |
| Both phones disagree on the daily moment or the question | Settings not yet synced, or a pack version apart | The moment depends on a shared record and a versioned seed; the question is pinned by a write-once record and the loser adopts the winner's |
| Free-tier ceilings (Vercel invocations, Neon compute hours) | 20 s polling while open | Three requests per tick per phone is about 30,000 a month for two daily users; polling stops in the background |
| The Mac has about 6 GB free | Derived data is 1 to 2 GB | One derived-data path under `ios/build`, cleaned by the scripts; no simulator runtimes |

### Rejected, in one line each

- A framework for mini apps (plugin loading, JavaScript or web-view mini apps, a manifest file
  format): iOS apps cannot load code, and "extend" here means add a folder and one line.
- Per-collection server policy, ACL lists, a rules language: three rules carried by the record.
- Generalizing `SyncEngine`, or migrating social data into records: working, tested, not required.
- UI packages per mini app; one package per mini app; a shared `PondUI` package.
- A new bundle id, a renamed Vercel project or API host: owner clicks for no user-visible gain.
- A migration framework: two tables are added and none is altered.
- CloudKit, Firebase, Supabase, CRDTs, WebSockets or server-sent events: polling two phones every
  20 seconds is enough and is what exists.
- Vercel Blob, R2 on day one, server-made thumbnails, photos inside record values.
- Accounts, passwords, Sign in with Apple, per-device tokens now: later, with push.
- Committed golden screenshots and pixel diffs; automatic CI on push; a paid run per pull request.
- A server-chosen daily moment or question: both are pure functions pinned where they must agree.
- Reactions and comments on daily photos and on answers, a Live Activity for the rest timer,
  multi-camera capture, Apple Photos as a source: good second-version work, each fits the design
  (a new collection, or a new source inside `InstaDuckCore`) and none is needed for v1.
