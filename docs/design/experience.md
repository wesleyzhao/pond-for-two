# Pond architecture: the experience and correctness design

Lens: start from what two people holding two phones experience, then derive the modules, the
sync protocol and the server from those moments. Every section picks one answer and says what
was turned down.

Read before writing: `README.md`, `docs/ARCHITECTURE.md`, `decisions.tsv`, all of
`ios/Packages/InstaDuckCore/Sources` (notably `App/AppModel.swift`, `Social/SyncEngine.swift`,
`Social/SocialState.swift`, `Store/Store.swift`, `API/*`), the app target under `ios/InstaDuck`,
`backend/src` and its tests, and the workout web app (its checkout: `api/docs.js`,
the script and the embedded program in `public/index.html`, `tests/fixtures`). One fact was
looked up rather than assumed: the Neon project behind the backend is in a region where Neon's
own object storage (5 GB free per project, S3-style) is not offered yet (docs dated 2026-12-08
list us-east-1, us-east-2, eu-central-1, ap-southeast-1). That shapes the media answer in
section 4.

The answers, in one screen:

1. One Swift package, `Pond`: a pure `PondCore` plus a pure `<Name>Core` per mini app (all
   tested on Linux), and SwiftUI targets (`PondKit`, `PondShell`, `<Name>UI`) declared only on
   Apple hosts. The app target is four files.
2. `AppModel` splits into `PondSession` (space, member, joining, the one sync loop) and
   `InstaDuckModel` (photos, feed, social).
3. A mini app is a `MiniApp` type: manifest, model factory, root view, optional settings,
   demo data and snapshot cases. Its model reports badge, glance and planned notifications,
   and handles activation and deep links.
4. The switcher is a button at the top leading corner of every root screen and a full-screen
   grid of live tiles. A cold launch always opens the photo feed; opened mini apps stay alive.
5. New mini apps store data as generic replicated records through `POST /v1/sync`. Access
   rules (read: `space`, `author`, `sealed`; write: `author`, `anyone`, `once`) travel with
   the record and the server enforces them. A typical mini app needs no server change.
6. InstaDuck's likes, comments and captions keep their own tested sync.
7. Images go through `/v1/media` into Postgres now, behind an interface with a bucket later.
8. The session moves to the Keychain and devices are registered now; enrolment tokens, join
   codes and a seat lock come together before a second couple.
9. The daily moment is decided by the server two weeks ahead and delivered as local
   notifications. Partner news uses the app's own polling and background refresh until an
   APNs key exists, and the build is ready for that key.
10. Verification is Linux first (unit, conformance, fuzz, live localhost), then hosted
    snapshots on the Mac, then one paid simulator run on the release candidate.

## 0. Seven moments the design has to get right

| # | Moment | What it forces |
|---|---|---|
| 1 | Cold launch lands in the photo feed, with photos, on a train with no signal. | The shell draws nothing of its own. The home mini app starts from its cache before anything else is created. |
| 2 | Tap the pond button, open the workout, log a set, tap again, and the feed is at the same post. | View trees of opened mini apps stay alive; navigation state lives in models, not in views. |
| 3 | Both answer the daily question on the couch. The second to lock in sees both answers at once; the first sees them within seconds. | The partner's answer is withheld by the server, comes back in the same round trip as the second answer, and the waiting phone polls fast for a while. |
| 4 | Both phones buzz at the same random minute, one of them in airplane mode since yesterday. | The moment is decided once, by the server, days ahead, and delivered as local notifications the phones schedule themselves. |
| 5 | Forty sets logged in a basement gym. Nothing is lost, nothing blocks, one request goes out on the stairs. | Local-first writes, a durable outbox that coalesces, one batch endpoint. |
| 6 | Iris is on last month's build. | Collections an old build does not know are never sent to it; fields it does not know survive its writes; a record from a newer schema is shown as "update to see this", never overwritten. |
| 7 | Theo's phone clock is eleven minutes fast. | No client timestamp is ever trusted or compared. Writes carry an age (a duration); the phone learns the server's clock from every sync reply. |

## 1. Modules

### 1.1 Layout

One local Swift package, `ios/Packages/Pond`, replaces `ios/Packages/InstaDuckCore`. It holds
every target. The manifest declares the SwiftUI targets only on Apple hosts, so `swift test` on
Linux builds and tests exactly the pure targets and cannot be broken by a view.

```
ios/Packages/Pond/
  Package.swift
  Sources/
    PondCore/          pure   space, session, identity, HTTP, Store, clock, records engine, media outbox,
                              notification planner, shell state, mini-app contract (pure half), DemoPond
    InstaDuckCore/     pure   photos, feed, stories, search, social sync, InstaDuckModel
    DailyCore/         pure   the once-a-day photo: rounds, capture flow, DailyModel
    QuestionsCore/     pure   the daily question: day state, drafts, QuestionsModel
    LiftCore/          pure   program, scaled variant, targets, suggestions, timer, import, LiftModel
    PondKit/           SwiftUI  design system, MiniApp protocol, PondButton, MiniAppBar, MediaImage, snapshot support
    PondShell/         SwiftUI  root view, onboarding, switcher, Pond settings, notification driver, Keychain, BG refresh
    InstaDuckUI/       SwiftUI  everything under today's ios/InstaDuck/Features and Components
    DailyUI/  QuestionsUI/  LiftUI/      SwiftUI  one per mini app
  Tests/
    PondCoreTests/  InstaDuckCoreTests/  DailyCoreTests/  QuestionsCoreTests/  LiftCoreTests/
ios/Pond/              the app target: PondApp.swift, MiniApps.swift, PondConfig.swift, Assets, Info, entitlements
ios/PondSnapshotTests/ unit-test bundle hosted in the app: renders every registered snapshot case to PNG
ios/PondUITests/       XCUITest smoke walk (idle Mac or the one paid CI run)
```

```swift
// Package.swift (shape)
var targets: [Target] = [
    .target(name: "PondCore"),
    .testTarget(name: "PondCoreTests", dependencies: ["PondCore"]),   // reads spec/sync/*.json by path from #filePath
]
var products: [Product] = [.library(name: "PondCore", targets: ["PondCore"])]
var packages: [Package.Dependency] = []

/// One call per mini app: a pure core with tests everywhere, a SwiftUI target on Apple hosts.
func miniApp(_ name: String, resources: [Resource] = [], ui: [Target.Dependency] = []) {
    targets += [
        .target(name: "\(name)Core", dependencies: ["PondCore"], resources: resources),
        .testTarget(name: "\(name)CoreTests", dependencies: ["\(name)Core"]),
    ]
    products.append(.library(name: "\(name)Core", targets: ["\(name)Core"]))
    #if canImport(Darwin)
    targets.append(.target(name: "\(name)UI", dependencies: [.target(name: "\(name)Core"), "PondKit"] + ui))
    products.append(.library(name: "\(name)UI", targets: ["\(name)UI"]))
    #endif
}
#if canImport(Darwin)
packages.append(.package(url: "https://github.com/kean/Nuke", from: "12.8.0"))   // never resolved on Linux
let nuke: [Target.Dependency] = [.product(name: "Nuke", package: "Nuke"), .product(name: "NukeUI", package: "Nuke")]
#else
let nuke: [Target.Dependency] = []
#endif
miniApp("InstaDuck", ui: nuke); miniApp("Daily"); miniApp("Questions"); miniApp("Lift", resources: [.process("Resources")])
#if canImport(Darwin)
targets += [
    .target(name: "PondKit", dependencies: ["PondCore"] + nuke),
    .target(name: "PondShell", dependencies: ["PondKit"]),
]
products += [.library(name: "PondKit", targets: ["PondKit"]), .library(name: "PondShell", targets: ["PondShell"])]
#endif
let package = Package(name: "Pond", platforms: [.iOS(.v18), .macOS(.v14)],
                      products: products, dependencies: packages, targets: targets)
```

### 1.2 Dependency rules

```
app target ──▶ PondShell ──▶ PondKit ──▶ PondCore
     │                          ▲            ▲
     └──▶ <Name>UI ─────────────┘            │
              └──▶ <Name>Core ───────────────┘
```

- `<Name>Core` depends on `PondCore` only. `<Name>UI` depends on its own core and `PondKit`.
- No mini app depends on another mini app or on `PondShell`. The compiler enforces it because
  the target lists say so.
- Pure targets import only `Foundation` and `Observation` (`FoundationNetworking` behind
  `canImport`). `scripts/verify.sh` greps `Sources/*Core` for
  `import (SwiftUI|UIKit|Combine|Security|UserNotifications|AVFoundation)` and fails on a hit.
- Only the app target names every mini app (`ios/Pond/MiniApps.swift`).

Views are thin by rule: a view reads an `@Observable` model and calls its methods. A view
holds `@State` only for things that die with the view (a focus flag, a sheet's drag). Anything
a snapshot must be able to set (which screen, which sheet, which draft) is a model property.

### 1.3 What happens to `InstaDuckCore` and the 846-line `AppModel`

`AppModel` does three jobs. They are separated; no behaviour changes in that step.

| `App/AppModel.swift` today | Goes to |
|---|---|
| `Phase`, `JoinError`, `start`, `retryLaunch`, `join(inviteText:)`, `invite(in:)`, `createSpace`, `choose`, `useAnotherSpace`, `returnToSpaceSetAside`, `switchMember`, `leaveSpace`, `stopUsingRejectedInvite`, `askAgainWhoIsHoldingThePhone`, `lookUp`, `askWhoIsHoldingThePhone` (lines 10–39, 94–299) | `PondCore/Session/PondSession.swift` |
| `me`, `partner`, `member(_:)`, `inviteCode`, `updateSpace`, `updateMe` (713–742), the `api.space()` leg of `loadRemote` and its `unauthorized` / `not_member` verdicts (449, 470–490) | `PondSession` (space profile) |
| `seats` (64–68, 311–328): one engine per member who has held the phone | `PondSession.seats: [Session: SessionScope]`; a scope owns the records engine and that member's mini-app models, so one member's files keep a single writer |
| `setActive`, `startPolling` (562–598) | `PondSession.SyncLoop`: one loop for the whole app; it syncs records and sends `activate(.tick)` to mini apps |
| library, search, social, feed, reels, impressions, stories, visits, manifest checks, likes, comments, captions, activity, profile collections (40–57, 373–560 without the space leg, 600–711, 744–839) | `InstaDuckCore/InstaDuckModel.swift` (about 480 lines), created from a `MiniAppContext` |

Files that move out of today's `InstaDuckCore` into `PondCore`: `API/HTTPTransport.swift`;
`APIError` and the request plumbing of `API/HTTPAPIClient.swift` (`Auth`, `exchange`, `checked`,
`decode`, `segment`) as `SpaceHTTP`; the space endpoints of `API/APIClient.swift` (`space`,
`updateSpace`, `updateMember`, `createSpace`) as `SpaceAPI`; `Store/Store.swift` (the type and
`Document`; the photo documents stay behind as extensions); `Social/Session.swift` (`Invite`,
`Session`); `Social/Member.swift` (`MemberID`, `Member`, `Space`); `DayStamp` from
`Model/Photo.swift`; `Support/SeededRandom.swift`; `App/AppEnvironment.swift` as
`PondEnvironment`. Everything else stays in `InstaDuckCore` untouched: `Feed/`, `Library/`,
`Stories/`, `Search/`, `Model/`, `Demo/`, `Support/ImageURL.swift`, and `Social/` with
`SyncEngine` renamed `SocialSyncEngine` (see 3.9).

The 23 test files split the same way: `AppModelLaunchTests` and the join half of
`AppModelTests` become `PondSessionTests`; the feed, refresh, race and social tests keep their
bodies and build an `InstaDuckModel` from a ready `DemoPond` phone instead of an `AppModel`.

### 1.4 How the app target shrinks to a shell

| Today | After |
|---|---|
| `ios/InstaDuck/Features/**`, `Components/**` (except `AvatarView`), `App/MainTabView.swift`, `App/Router.swift`, `App/PostSource+Content.swift` | `Sources/InstaDuckUI/` (`MainTabView` becomes `InstaDuckRoot`) |
| `Design/**`, `Components/AvatarView.swift` | `Sources/PondKit/Design/` |
| `App/RootView.swift`, `Features/Onboarding/**` | `Sources/PondShell/` |
| `Features/Settings/SettingsView.swift` | split: You, Invite, About go to `PondShell/PondSettingsView.swift`; Feed and Albums stay as `InstaDuckUI/InstaDuckSettings.swift` |
| `App/InstaDuckApp.swift`, `App/AppConfig.swift` | `ios/Pond/PondApp.swift`, `ios/Pond/PondConfig.swift` |
| `Resources/Fonts/Cookie-Regular.ttf` | `Sources/InstaDuckUI/Resources/` (it is InstaDuck's wordmark) |

The app target is then four Swift files and the asset catalog:

```swift
// ios/Pond/MiniApps.swift: the only file that knows every mini app. Order here is the default order.
enum MiniApps {
    @MainActor static let all: [AnyMiniApp] = [
        AnyMiniApp(InstaDuckApp.self),
        AnyMiniApp(DailyApp.self),
        AnyMiniApp(QuestionsApp.self),
        AnyMiniApp(LiftApp.self),
    ]
}

// ios/Pond/PondApp.swift
@main struct PondApp: App {
    @State private var pond = PondRuntime(apps: MiniApps.all, environment: PondConfig.makeEnvironment())
    var body: some Scene { WindowGroup { PondRootView(runtime: pond) } }
}
```

`PondRuntime` (`PondShell`) owns the `PondSession`, the `ShellModel`, the current member's
mini-app models and the drivers for notifications, background refresh and scene phase.

**The bundle identifier stays `com.wesleyzhao.instaduck`; only the name under the icon becomes
"Pond".** The app record, the TestFlight group and the App ID exist; a new identifier needs the
owner to create an app record by hand (Apple has no API for it) and makes both phones join
again. With the identifier kept, the Pond build arrives as an update and finds the existing
files. `testflight.json` changes `name` and `scheme` only. Turned down: `com.wesleyzhao.pond`
(one owner visit and a re-join for an invisible string; it stays possible later).

## 2. Mini-app contract

### 2.1 The pure half (`PondCore`, tested on Linux)

```swift
public struct MiniAppID: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String          // "instaduck", "daily", "questions", "lift"
}

public struct MiniAppManifest: Sendable {
    public var id: MiniAppID             // also the deep-link host and the record namespace "<id>."
    public var title: String             // "Ripple"
    public var symbol: String            // SF Symbol name
    public var tint: Tint                // a named colour pair from the design system
    public var blurb: String             // one line under the title in Settings ▸ Mini apps
    public var isHome = false            // the mini app a cold launch opens; exactly one; cannot be switched off
    public var topics: [NotificationTopic] = []   // switches shown in Settings ▸ Notifications
}

public enum Badge: Hashable, Sendable { case none, dot, count(Int) }

/// The line on this mini app's tile in the switcher: "Iris posted. Your turn."
public struct Glance: Hashable, Sendable {
    public var text: String
    public var wantsAttention = false
}

public enum Activation: Hashable, Sendable {
    case opened              // became the mini app on screen
    case foreground          // the app came forward with this mini app on screen
    case tick                // the poll: every 20 s while on screen, every 60 s otherwise
    case backgroundRefresh   // iOS woke the app; about five seconds
}

public struct DeepLink: Hashable, Codable, Sendable {      // pond://daily/day/2026-12-20?focus=notes
    public var app: MiniAppID
    public var path: [String]
    public var query: [String: String]
}

public struct PlannedNotification: Hashable, Sendable {
    public enum Kind: Sendable { case scheduled, event }   // known ahead of time / something just happened
    public var id: String              // stable: "daily.moment.2026-12-20"
    public var at: Date                // server time
    public var title: String
    public var body: String
    public var link: DeepLink
    public var kind: Kind
    public var topic: String
}

/// What the shell needs from a mini app's state object. Every requirement has a default.
@MainActor
public protocol MiniAppModel: AnyObject, Observable {
    var badge: Badge { get }                                              // default .none
    var glance: Glance? { get }                                           // default nil
    func plannedNotifications(now: Date) -> [PlannedNotification]         // default []
    func activate(_ reason: Activation) async                             // default: nothing
    func deactivate()                                                     // left the screen or the app left the foreground
    func open(_ link: DeepLink) -> Bool                                   // default false
}

/// Everything a mini app may touch. Built by the shell for one member of one space; a test or a
/// snapshot builds the same thing from `DemoPond`.
@MainActor
public final class MiniAppContext {
    public let app: MiniAppID
    public let space: SpaceInfo        // @Observable: id, name, anniversary, members, me, partner, timeZone
    public let clock: PondClock        // now() corrected to the server's clock; today(); the space's time zone
    public let records: Records        // synced records (section 3)
    public let media: MediaClient      // image bytes (section 4.4)
    public let files: Store            // this mini app's own unsynced documents, in its own directory
    public let http: SpaceHTTP         // authenticated requests for endpoints of its own (InstaDuck's manifest)
    public let shell: ShellActions     // open(_ link:), openSwitcher(), openSettings(), report(_ authFailure:)
    public func double<T>(_ type: T.Type) -> T?   // a stand-in a test or the demo registered, else nil
}
```

### 2.2 The SwiftUI half (`PondKit`)

```swift
@MainActor
public protocol MiniApp {
    associatedtype Model: MiniAppModel
    associatedtype Root: View
    associatedtype SettingsContent: View = EmptyView

    static var manifest: MiniAppManifest { get }
    /// Called once per member session, right after the home mini app has drawn its first frame
    /// (the home mini app itself: before). Read from disk here; do not wait for the network.
    static func makeModel(_ context: MiniAppContext) -> Model
    @ViewBuilder static func root(_ model: Model) -> Root
    @ViewBuilder static func settings(_ model: Model) -> SettingsContent
    /// The made-up couple's data for this mini app: `-demo 1`, tests and snapshots.
    static func seedDemo(_ pond: DemoPond)
    /// Every state of every screen worth looking at. The snapshot bundle renders all of them.
    static var snapshots: [SnapshotCase] { get }
}
// Defaults: `settings` is EmptyView, `seedDemo` does nothing, `snapshots` is empty.

public struct SnapshotCase {
    public init(_ name: String, _ make: @escaping @MainActor (DemoPond) async -> AnyView)
}

public struct AnyMiniApp: Identifiable {       // what the shell holds
    public init<A: MiniApp>(_ app: A.Type)
    public let manifest: MiniAppManifest
}

/// The switcher button. Root screens put it at the top leading corner.
public struct PondButton: View { public init() }
/// The standard top bar for mini apps that do not draw their own: [PondButton] title … trailing.
public struct MiniAppBar<Trailing: View>: View { public init(_ title: String, @ViewBuilder trailing: () -> Trailing) }
```

What each part of the brief maps to:

| Asked for | Answer |
|---|---|
| Identity, title, icon | `manifest` |
| Root view | `root(_:)`; it fills the screen, safe areas included; the shell adds no chrome |
| State lifetime | One `Model` per mini app per member session. Created when the session becomes ready, kept until the member switches or leaves. Never destroyed in the background. View trees are a separate matter (2.3). |
| Badge, unread | `model.badge` and `model.glance`, read by the shell under observation |
| Deep links | `pond://<id>/…` reaches `model.open(_:)` after the shell has brought the mini app forward |
| Settings | `settings(_:)`, listed in Pond Settings and presentable by the mini app itself |
| Activation, background | `activate(_:)`, `deactivate()` |
| Notifications | `plannedNotifications(now:)`, a pure function of state (section 6) |
| Demo and snapshots | `seedDemo`, `snapshots` |

### 2.3 The shell and its switcher

**State (pure, `PondCore/Shell/ShellModel.swift`):**

```swift
@MainActor @Observable
public final class ShellModel {
    public private(set) var active: MiniAppID            // on screen
    public private(set) var isSwitcherOpen = false
    public private(set) var alive: [MiniAppID]           // mini apps whose view tree exists, most recent first
    public private(set) var layout: ShellLayout          // order, off, home (2.4)
    public var tiles: [Tile] { get }                     // in layout order: manifest, glance, badge, isActive
    public var awayBadge: Badge { get }                  // every other mini app's badge combined, for PondButton

    public func openSwitcher()
    public func closeSwitcher()
    public func show(_ id: MiniAppID)                    // closes the switcher, sends deactivate / activate(.opened)
    public func handle(_ link: DeepLink)                 // waits for a ready session, then show + model.open
    public func memoryWarning()                          // alive = [active]
    public func sessionChanged()                         // member switched or left: back to home, alive = [home]
}
```

**Opens in the photo feed.** A cold launch always shows the home mini app (`layout.home`,
InstaDuck), whatever was on screen when the app was last killed. The launch path is today's:
`PondSession.start()` reads the session, `InstaDuckModel` adopts the cached manifest, and the
feed is on screen before any other model exists. The other models are made after that first
frame. A notification tap or a `pond://` link at launch goes to its target instead.

**Where the button lives.** Top leading corner of every root screen of every mini app, drawn
by the mini app with the shell's `PondButton` (a 32-point round mark of a ripple, 44-point hit
area, accessibility identifier `pond.switcher`, label "Pond"). It shows a small dot when
another mini app wants attention (`awayBadge`). Pushed screens show their back button in that
place as usual. In InstaDuck it sits left of the wordmark in `FeedHeader` and at the same spot
in the Search, Places and Profile roots; InstaDuck keeps its own tab bar. The other three use
`MiniAppBar`. A contract test in the snapshot bundle renders each registered mini app's root
and fails when no element with that identifier lies within the top 110 points and the leading
80 points.

**What the switcher looks like.** Tapping the button (soft haptic) scales the current mini
app to 0.92 with rounded corners, dims it under a material, and brings up the pond over it
(spring, 0.32 s response; Reduce Motion gets a cross-fade):

```
┌───────────────────────────────────────┐
│  (T)(I)  Theo & Iris             ⚙︎    │   avatars, space name; under it "412 days together"
│                                       │   from the anniversary; gear = Pond Settings
│  ┌───────────────┐ ┌───────────────┐  │
│  │ ◎        ● 3  │ │ ◉           ● │  │   two columns of square tiles, 28 pt corners,
│  │               │ │               │  │   each in its mini app's tint
│  │ InstaDuck     │ │ Ripple        │  │   symbol top left, badge top right
│  │ 12 new photos │ │ Iris posted.  │  │   title, then the glance (two lines at most)
│  │        ◦ open │ │ Your turn.    │  │   the mini app you came from carries a ring
│  └───────────────┘ └───────────────┘  │
│  ┌───────────────┐ ┌───────────────┐  │
│  │ Deep End      │ │ Lift          │  │
│  │ Both answered │ │ Week 3 · Day 2│  │
│  └───────────────┘ └───────────────┘  │
└───────────────────────────────────────┘
```

A tap on a tile brings that mini app forward (scale 0.92 to 1, cross-fade). A tap outside the
tiles, a swipe down, or a tap on the ringed tile returns to where you were. Two taps take you
anywhere and two taps bring you back.

**Keeps each mini app's place**, at three depths:

1. While the app is in memory: `PondRootView` is a `ZStack` over `shell.alive`; mini apps that
   are not on screen are kept with `opacity(0)`, `allowsHitTesting(false)` and
   `accessibilityHidden(true)`, the technique `MainTabView` already uses for its tabs. Scroll
   offsets, text being typed and sheets survive exactly.
2. After a memory warning: the view trees of the others are dropped, their models are not. The
   mini app comes back at the same screen because its navigation path is a model property
   (rule in 1.2); a scroll offset may be lost.
3. After a cold launch: the feed opens at the top, as any feed app does. Each other mini app
   restores the place that means something for it from its own persisted state (Lift: the week
   and day last worked on; Ripple and Deep End: today). Turned down: generic restoration of
   navigation paths across launches; no screen here needs it.

Turned down for the button: a floating button drawn by the shell over every screen (covers
content and back buttons, and the shell cannot know a mini app's layout); a shell-level tab
bar (InstaDuck has its own, and Pond would no longer open "exactly like" a feed app); an edge
gesture (undiscoverable, fights the system's).

### 2.4 Enabling, disabling and reordering

One shared record, `pond.layout` / `layout` (read `space`, write `anyone`; section 3):

```jsonc
{ "v": 1, "order": ["instaduck", "daily", "questions", "lift"], "off": ["lift"], "home": "instaduck" }
```

Pond Settings ▸ Mini apps is a list with drag handles and a switch per row; the home row's
switch is disabled. It is a couple-level choice: a daily photo for one is no use. A mini app
that is off has no tile, no model and no notifications; its records stay. Ids a build does not
know are kept in place when it rewrites the record, and a mini app the record has never heard
of is appended and on, so a newer build's new mini app is neither lost nor hidden by an older
phone.

## 3. Data and sync

### 3.1 The decision

**One generic primitive, replicated records, used by every new mini app. InstaDuck keeps the
endpoints it has.** A record is a small JSON document in a named collection, owned by one
space, synced to both phones through one endpoint, `POST /v1/sync`, which sends what the phone
has not sent and returns what it has not seen.

The access rules of a record are declared once, in the Swift `RecordKind` value, travel with
the write that creates the record, are stored on it and are enforced by the server from then
on. The server knows nothing about a typical collection, so **a typical new mini app changes
nothing on the server**. A mini app adds a server file only when the server itself must decide
or check something (the daily moment, the daily question).

Turned down: tables and endpoints per mini app. The existing social sync is the price list:
about 1,000 lines of Swift, 220 of TypeScript and a fuzz suite for one feature, four times
over for v1 and again for every mini app a future couple writes. Turned down as well: CRDT
libraries (nothing here is edited by two people at once at character level) and CloudKit or a
hosted realtime database (cannot run in the Linux container, cannot withhold a partner's
answer on the server, and need accounts the owner would have to create).

### 3.2 A record

| Field | Meaning |
|---|---|
| `collection` | `<miniapp>.<kind>`, e.g. `questions.answer`. Pattern `^[a-z][a-z0-9]*(\.[a-z][a-z0-9]*){1,3}$`. The first part is the mini app's id. |
| `id` | Chosen by the phone, unique in the collection. `^[A-Za-z0-9._:-]{1,96}$`. A natural key when there is one (`2026-12-20.<memberId>`), else a lowercase UUID. |
| `group` | A partition inside the collection, at most 64 characters; `""` when unused. It is what `sealed` reciprocity is counted in (a day, a round). |
| `author` | The member who created it; `null` when the server did. |
| `read` | `space`: every member. `author`: only its author. `sealed`: its author, and any member who has a record of their own in the same collection and group. |
| `write` | `author`: only its author changes or deletes it. `anyone`: any member. `once`: its author, exactly once; never changed, never deleted. (`server`: set only by the server on its own records.) |
| `body` | A JSON object of at most 32 KB. The key `v` is reserved for the schema number (3.10). |
| `media` | Ids of uploaded images the body refers to, at most 8 (4.4). |
| `rev` | Counts accepted changes; 1 on creation. |
| `made` | When the write was made, in server time: receive time minus the age the phone reported. |
| `seq` | Its position in the space's change order (3.5). |
| `deleted` | A tombstone: the record stays, with an empty body. |

`read` and `write` are fixed at creation. They are the author's own choice about the author's
own data, which is why the phone may state them: nobody can loosen the rules on a record that
is not theirs.

### 3.3 The Swift API a mini app sees (`PondCore/Records`)

```swift
public protocol RecordBody: Codable, Equatable, Sendable {
    /// Raise it only for a change older builds must not touch. Adding an optional field does not.
    static var schema: Int { get }                      // default 1
}

/// A collection and its rules, declared once. (Not named `Collection`: that is the standard library's.)
public struct RecordKind<Body: RecordBody>: Sendable {
    public init(_ collection: String, read: ReadRule = .space, write: WriteRule = .author)
}
public enum ReadRule: String, Codable, Sendable { case space, author, sealed }
public enum WriteRule: String, Codable, Sendable { case author, anyone, once }

public struct Record<Body: RecordBody>: Identifiable, Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case body(Body)
        case sealed          // it exists; the server withholds it until I have mine in this group
        case needsUpdate     // a newer build wrote it with a schema this build does not know
    }
    public enum Delivery: Equatable, Sendable { case synced, pending }
    public let id: String
    public let group: String
    public let author: MemberID?        // nil: the server wrote it
    public let madeAt: Date             // server time; this phone's corrected clock while pending
    public let rev: Int                 // 0 until the server has it
    public let content: Content
    public let delivery: Delivery
    public var body: Body? { get }
}

/// One collection, live. Reads are plain properties; writes change what is read before they return.
@MainActor @Observable
public final class Shelf<Body: RecordBody> {
    public private(set) var all: [Record<Body>]                     // without tombstones, by id
    public subscript(id: String) -> Record<Body>? { get }
    public func group(_ group: String) -> [Record<Body>]
    @discardableResult
    public func put(_ body: Body, id: String, group: String = "", media: [MediaRef] = []) -> Record<Body>
    public func delete(_ id: String)
    public private(set) var refusals: [Refusal]                     // writes the server said no to, newest first
}

@MainActor
public final class Records {
    public func shelf<Body>(_ kind: RecordKind<Body>) -> Shelf<Body>
    public var status: SyncStatus { get }      // .upToDate(Date) | .sending(Int) | .waitingForNetwork(Int)
    public func syncNow() async
    public func hurry(for seconds: TimeInterval)    // poll every 5 s for a while: someone is watching for a reveal
}
```

A mini app never sees a cursor, an outbox or a request. Its model derives everything from
shelves with pure functions, which is what its Linux tests exercise.

### 3.4 The endpoint

```jsonc
POST /v1/sync
Authorization: Bearer <spaceId>.<secret>      X-Member: <memberId>
X-Device: <deviceId>                          X-Pond-Build: 202612201530
{
  "cursor": 1042,                 // highest seq applied on this phone; 0 = everything
  "epoch": "b1f4c0",              // from the last reply; absent the first time
  "want": ["pond.", "daily.", "questions.", "lift."],   // collection prefixes this build understands
  "push": [                       // at most 50, oldest first
    { "c": "questions.answer", "id": "2026-12-20.5b0c", "g": "2026-12-20",
      "read": "sealed", "write": "once",
      "body": { "v": 1, "text": "The night we got lost in Rome." }, "media": [], "age": 4200 },
    { "c": "pantry.item", "id": "9f6c", "delete": true, "age": 0 }
  ]
}

200
{
  "epoch": "b1f4c0", "cursor": 1050, "more": false,
  "now": 1797700000000,           // the server's clock, ms
  "push": false,                  // true once this device can be reached through APNs
  "minBuild": 0,                  // builds below this are asked to update
  "results": [                    // one per pushed item, same order
    { "rev": 1, "seq": 1048, "made": 1797699995800 },
    { "error": { "code": "conflict", "message": "a later change is already there" } }
  ],
  "changes": [                    // at most 500, by seq
    { "c": "questions.answer", "id": "2026-12-20.aa11", "g": "2026-12-20", "by": "aa11", "ed": "aa11",
      "read": "sealed", "write": "once", "rev": 1, "seq": 1049, "made": 1797690000000,
      "body": { "v": 1, "text": "When you taught me to drive stick." } },
    { "c": "daily.post", "id": "2026-12-20.aa11", "g": "2026-12-20", "by": "aa11", "ed": "aa11",
      "read": "sealed", "write": "once", "rev": 1, "seq": 1050, "made": 1797698000000,
      "sealed": true },                                       // no body, no media ids
    { "c": "pantry.item", "id": "9f6c", "g": "", "by": "5b0c", "ed": "5b0c",
      "read": "space", "write": "anyone", "rev": 3, "seq": 1047, "made": 1797699000000, "deleted": true }
  ]
}
```

`age` is how many milliseconds ago the member did it, by the phone's own count: a duration,
so a wrong phone clock does not matter. The server caps it at 30 days.

Whole-request errors use the existing error shape: `401 unauthorized`, `403 not_member`,
`413 too_large` (the phone halves its batch), `426 upgrade_required`, `429 rate_limited`.

Per-item error codes: `invalid` (shape, size, rules differ from the stored ones), `forbidden`
(not the author; a server-only collection), `final` (a `once` record exists with another
body), `conflict` (3.7), `newer_schema` (3.10), `quota`, `rejected` (a server module said no;
the message says why), and `media_missing` (an image id the server does not have). All are
final except `media_missing`, after which the phone uploads the image again and retries.

How the server takes one pushed item, in order:

1. Shape and size, else `invalid`. A module's server-only collection, else `forbidden`. The
   owning module's `validate`, else `rejected`.
2. No stored record: create it (author and editor = caller, rules from the item, `rev` 1).
   Over the space's quota: `quota`.
3. A stored record: rules in the item that differ from the stored ones are `invalid`. `author`
   or `once` and the caller is not the author: `forbidden`. `once`: the same body is a success
   that changes nothing, any other body or a delete is `final`. A stored `body.v` above the
   item's: `newer_schema`. `anyone`, last edited by the other member, and that edit was made
   later than this one: `conflict`. The same body and deleted flag as stored: a success that
   changes nothing, neither `rev` nor `seq`, so a retry is never news on the other phone.
   Otherwise accept: `rev + 1`, a new `seq`, editor = caller.
4. Every id in `media` must be an uploaded image of this space, else `media_missing`.
5. An accepted `sealed` record that is the caller's first in its collection and group gives
   every other member's sealed record in that group a new `seq` (3.9).

The pushes, the re-stamping and the read of `changes` run in one database transaction, in
that order, so the reply to a push already contains what the push unsealed.

### 3.5 Order, cursors and the tables

A sequence handed out by `nextval` is assigned before commit, so a reader can see 11 before
10 commits and move its cursor past 10 for good. The existing social sync repairs that with a
full pull on every cold start. Records do not need the repair: each space has one counter
row, and every write takes its `seq` by updating that row inside its own transaction. The row
lock makes a space's writes commit in `seq` order, with no gaps a later commit could fill.
Two phones never contend.

```sql
create table if not exists space_clocks (
  space_id uuid primary key references spaces (id) on delete cascade,
  seq bigint not null default 0,
  epoch text not null                    -- random; a database restored from a backup gets a new one
);

create table if not exists records (
  space_id uuid not null references spaces (id) on delete cascade,
  collection text not null,
  id text not null,
  grp text not null default '',
  author uuid references members (id) on delete cascade,      -- null: the server
  editor uuid references members (id) on delete cascade,      -- who made the current version
  read_rule text not null check (read_rule in ('space', 'author', 'sealed')),
  write_rule text not null check (write_rule in ('author', 'anyone', 'once', 'server')),
  body jsonb not null,
  media text[] not null default '{}',
  rev int not null,
  seq bigint not null,
  made_at bigint not null,
  created_at bigint not null,
  deleted boolean not null default false,
  primary key (space_id, collection, id)
);
create unique index if not exists records_by_seq on records (space_id, seq);
create index if not exists records_by_group on records (space_id, collection, grp, author);
```

- **Cursor.** One number per phone and member: the highest `seq` applied. A pull is
  `seq > cursor`, in order, 500 at a time (`more: true` means ask again at once).
- **Epoch.** When the reply's `epoch` differs from the one the phone holds, the server has
  ignored the cursor and sent everything; the phone drops its copies of what the server said
  and keeps its outbox. This replaces the "cursor went backwards" check in `SyncEngine.pull`.
- **Want.** The phone stores the `want` list beside its cursor. A build that knows more
  prefixes than the stored list (a new mini app arrived) starts once from cursor 0. An old
  build is never sent collections it cannot read.

### 3.6 Offline writes: the outbox

`shelf.put` changes the shelf in the same turn of the run loop, then hands the write to the
engine (an actor), which saves it to the outbox file before anything is sent. Nothing waits
for the network, ever.

```swift
struct PendingWrite: Codable, Sendable {
    let collection: String, id: String, group: String
    let read: ReadRule, write: WriteRule
    let body: JSONValue?          // nil: a delete
    let media: [String]
    let madeAt: Date              // this phone's clock; only ever turned into an age
    var attempted: Bool           // a request carrying it has gone out
}
```

- A new write to a record removes earlier writes to it that were never attempted. Forty edits
  to one workout day in a basement are one item when the phone finds signal.
- A write that was attempted stays until the server answers for it, and is sent again in the
  same position. Sending it twice is safe by rule 3 above.
- A batch is the first 50 pending writes whose images are uploaded (4.4). Transport failure,
  `5xx`, `429` and `401` leave everything queued; retries back off from 2 s to 60 s while
  anything is pending. A per-item error other than `media_missing` removes the write, restores
  the server's version in the shelf and adds a `Refusal` the mini app can show.
- A success turns the pending write into the phone's copy of the server's record (with the
  returned `rev`, `seq`, `made`), so the shelf never flickers between "pending" and the next pull.
- What the member sees is the server's copy with their pending writes on top, the same two
  layers as `SocialState`'s `server` and `view`.

### 3.7 The conflict rule

**The version made last wins, where "made" is the server's receive time minus the phone's
reported age, and one member's writes always apply in the order that member made them.**

- Only `anyone` records can have two members' writes compete. v1 has two (`pond.layout`,
  `questions.settings`); the three mini apps' own data is `author` or `once` by design, which
  is the real conflict strategy: no shared mutable documents where a per-member one will do.
- It is the rule `PUT /v1/captions` already implements and tests (`age`, `409` when the other
  member's caption is newer), generalised. A toggle that sat in an outbox for two days does
  not undo what the partner did yesterday.
- Phone clocks never meet each other, so skew cannot reorder anything. A clock changed while a
  write waits in the outbox can misstate one age; the server clamps it to 0…30 days.
- Reserved, not built: `"base": <rev>` on a pushed item for compare-and-set. Turn-based games
  need it ("it was not your move any more"); adding it later breaks no old build because an
  item without `base` keeps today's meaning.

### 3.8 Deletes

A delete is a pushed item with `"delete": true`. The record becomes a tombstone (empty body,
no media, `deleted: true`, new `rev` and `seq`) and syncs like any change. Tombstones are
kept; at this size they cost nothing and they keep ids from being reused. `once` records
cannot be deleted. A tombstone still counts as "a record of my own in the group".

### 3.9 Visibility the server enforces

The pull, for the member asking (`$me`):

```sql
select r.collection, r.id, r.grp, r.author, r.editor, r.read_rule, r.write_rule,
       r.rev, r.seq, r.made_at, r.deleted,
       (r.read_rule = 'sealed' and r.author is distinct from $me and not exists (
           select 1 from records mine
           where mine.space_id = r.space_id and mine.collection = r.collection
             and mine.grp = r.grp and mine.author = $me)) as sealed,
       r.body, r.media                       -- both dropped in TypeScript when `sealed`
from records r
where r.space_id = $space and r.seq > $cursor
  and r.collection like any ($want)
  and (r.read_rule <> 'author' or r.author = $me)
order by r.seq
limit 501
```

- `author` records never leave the server for anyone else.
- A `sealed` record the reader may not see yet is sent as a stub: who, which group, when, no
  body, no image ids. That is what lets the phone say "Iris has answered" without being
  able to show what.
- The moment the reader's own record in that group is accepted, step 5 of 3.4 gives the other
  member's record a new `seq`. It is now past the reader's cursor, the predicate above is
  false, and it arrives whole, in the same reply. Without the re-stamp it would sit behind the
  cursor for ever.
- With two members, "I have mine in the group" is the same as "both have answered", so one
  rule serves both the daily photo and the daily question.
- Sealed bodies are never on a phone that has not earned them, so no client bug, old build or
  jailbroken file browser can show them. The limit of the guarantee is identity: the server
  believes `X-Member`. Section 5 says what that means and what closes it.

The property is tested as an invariant, not by example: in the two-phone fuzz test (section
9), after every step, no phone holds the body of a sealed record whose group lacks that
phone's own record on the server.

### 3.10 Schema evolution with one phone on an older build

| Case | What happens |
|---|---|
| A newer build adds an optional field to a body | Old builds ignore it when reading. When an old build rewrites the record, the engine merges the encoded body over the stored raw JSON, so top-level keys the old build did not produce are kept. The mini app author does nothing. |
| A change old builds must not touch | Raise `RecordBody.schema`; the engine writes it as `body.v`. An older build gets `Record.content == .needsUpdate` (the mini app shows "Update Pond to see this"), and the engine refuses to `put` or `delete` over it. The server refuses too (`newer_schema`), in case a build has that wrong. |
| A new collection, or a whole new mini app | Old builds do not list its prefix in `want` and never receive it. |
| The server stops supporting a build | `minBuild` in every sync reply; the shell shows "Update Pond in TestFlight" and stops sending writes when the build is below it. `426` is the hard stop. |
| A newer server, the InstaDuck build already on TestFlight | Every existing route keeps its path and shape; nothing in this design changes one. |
| Unknown fields in the sync reply or request | Both sides ignore what they do not know. New fields are additions. |

### 3.11 The existing likes, comments and captions

**Left alone.** `SyncEngine` (renamed `SocialSyncEngine`), `SocialState`, `PendingMutation`,
`SocialDelta`, the `/v1/social` pull and the `PUT`/`DELETE` routes stay as they are, inside
`InstaDuckCore` and `backend/src/apps/instaduck`. They are tested (fuzz included), reviewed,
live, and the build on TestFlight speaks that protocol. Moving them onto records would buy
the couple nothing they can see and risk the one part that already works. New social
features elsewhere (notes under a daily photo or a question) are records. If Apple Photos
becomes a second source its photos get keys in the same `PhotoKey` space and social data
needs no change.

### 3.12 On the phone's disk

```
Application Support/Pond/spaces/<spaceId>/
  space.json                                 the space as last fetched
  shared/instaduck/manifest.json             per space
  members/<memberId>/
    sync/state.json                          cursor, epoch, want, server clock offset
    sync/outbox.json                         pending writes, in order
    sync/c-<collection>.json                 the server's records of one collection (raw JSON kept)
    media/pending/<sha256>                   images not yet uploaded
    media/mine/<sha256>                      my own images (kept, backed up)
    apps/<miniapp>/…                         that mini app's `files` store (InstaDuck: social-<member>.json, settings.json, …)
Caches/Pond/media/                           downloaded images of the partner (purgeable)
Keychain                                     the session (section 5)
```

Files are whole-document JSON written atomically with the existing `Store`. The largest is
Lift's collection at about 400 KB after sixteen weeks; rewriting it per logged set costs a few
milliseconds. The outbox is written before the collection file, so a crash between the two
loses nothing. Turned down: SQLite or GRDB (a system or network dependency in the Linux
container for no v1 need; it can replace the files behind `Records` later) and SwiftData (not
available on Linux).

A one-time `LegacyMigration` (pure, tested with temporary directories) moves today's
`Application Support/InstaDuck/*.json` to these places and the session into the Keychain.

## 4. Backend

### 4.1 Layout

```
backend/
  api/index.ts                 unchanged: env, Neon, waitUntil → buildApp
  src/app.ts                   mounts core, records, media, devices, then every server module
  src/auth.ts  http.ts  deps.ts  db/*  preview.ts
  src/spaces.ts  routes/spaces.ts            (+ tz on the space)
  src/records/wire.ts          zod for the sync request and reply
  src/records/store.ts         the statements of 3.4, 3.5 and 3.9
  src/records/routes.ts        POST /v1/sync
  src/records/modules.ts       the ServerModule interface and the list of modules
  src/media/store.ts           MediaStore interface, PgMediaStore
  src/media/routes.ts          PUT / GET /v1/media/:id
  src/devices/routes.ts        PUT /v1/devices/:id
  src/apps/instaduck/…         google/, manifest/, routes/manifest.ts, routes/social.ts, moved as they are
  src/apps/daily.ts            ServerModule: moments, checks on posts
  src/apps/questions.ts        ServerModule: the day's question, GET /v1/questions/packs
  content/questions/*.json     the question packs (original text)
  test/…                       + records.test.ts, sealed.test.ts, media.test.ts, daily.test.ts, questions.test.ts, spec.test.ts
```

Still one Vercel function and one Hono app. `vercel.json` adds `content/**` to `includeFiles`.

### 4.2 Schema and migrations

Keep the single idempotent `schema.sql`. New tables are `create table if not exists`; a new
column is `alter table … add column if not exists`. Since new mini apps no longer need tables,
this file nearly stops changing. Turned down: numbered migrations with a ledger table; nothing
planned needs a data migration.

One change: the schema applies itself. On a function instance's first request, `ensureSchema`
reads `schema_meta.hash`; when it differs from the hash of the bundled `schema.sql` it runs
the file in one transaction that starts with `pg_advisory_xact_lock`, then stores the hash.
That is one cheap query per cold start, and "deployed but forgot `POST /admin/migrate`" can no
longer happen. The admin route stays.

New in `schema.sql`: `space_clocks`, `records` (3.5), `media` (4.4), `devices` (5.2),
`module_state (space_id, module, ensured_until)`, `schema_meta`, and
`alter table spaces add column if not exists tz text`.

### 4.3 Server modules: what a mini app can add on the server

```ts
export interface ServerModule {
  /** The collection prefix it owns, e.g. "daily." */
  prefix: string
  /** Collections only the server writes. A phone's write to one is `forbidden`. */
  serverOnly?: string[]
  /** Makes sure the records the server owes this space exist (the next moments, the next questions).
   *  Called before a sync is answered, only when `ensuredUntil` has passed. Returns the next time to call it. */
  ensure?(ctx: ModuleContext): Promise<number>
  /** Refuses a write the generic rules would take. Returns the reason, or null. */
  validate?(write: IncomingWrite, ctx: ModuleContext): Promise<string | null>
  /** Routes of its own under /v1/<prefix>… */
  routes?(app: Hono<AppEnv>, deps: Deps): void
  /** The push to send the other member when one of its records is accepted (used once APNs is on). */
  notify?(write: AcceptedWrite, ctx: ModuleContext): PushMessage | null
}
// ModuleContext: { deps, spaceId, memberId, tz, now, read(collection, ids), write(serverRecords) }
export const modules: ServerModule[] = [daily, questions]
```

**What a new mini app must add on the server: nothing**, when its data is records with the
generic rules (Lift is the proof inside v1; the grocery list in section 8 is the worked
example). One file in `src/apps/` and one line in `modules` when the server must author
records, check writes or serve content.

### 4.4 Images: upload, storage, serving

Decision: **image bytes go through the API into Postgres on day one, behind a `MediaStore`
interface whose second implementation is any S3-style bucket.** Vercel Blob is not assumed.
Neon's object storage would be the natural second store (same project, 5 GB free) but is not
offered in this project's region yet; Cloudflare R2 is the other candidate and needs an
account. Neither is needed for two people for years (numbers below), and switching is a
server change the phones do not notice, because they only ever talk to `/v1/media`.

```sql
create table if not exists media (
  space_id uuid not null references spaces (id) on delete cascade,
  id text not null,                    -- sha256 of the bytes, hex
  content_type text not null check (content_type in ('image/heic', 'image/jpeg')),
  size int not null,
  bytes bytea,                         -- null once the bytes live in a bucket
  uploader uuid not null references members (id) on delete cascade,
  created_at bigint not null,
  primary key (space_id, id)
);
```

| Request | Behaviour |
|---|---|
| `PUT /v1/media/<sha256>` with the raw bytes and `Content-Type` | At most 400 KB. The server hashes the body and refuses a mismatch (`invalid_request`), so a corrupted upload cannot be stored. `on conflict do nothing`: a retry is free. `201` or `200` with `{ "id", "size" }`. |
| `GET /v1/media/<sha256>` | The bytes, `Cache-Control: private, max-age=31536000, immutable`, `ETag` = the id. `404` when unknown. |

- **The phone** makes each image small before it exists anywhere else: HEIC, quality 0.6, long
  edge 1280 px for the back camera and 720 px for the front, about 170 KB a post. The id is
  the hash of the bytes (a 60-line pure-Swift SHA-256 in `PondCore`, tested against the
  standard vectors, so no dependency is added). `MediaClient.store(data, type)` writes
  `media/pending/<id>` and returns a `MediaRef` at once; the engine uploads pending images
  before the records that name them, and the server double-checks (`media_missing`). A record
  can therefore never point at an image the partner cannot load.
- **Sealing needs nothing extra.** An image id is the hash of a photo nobody else has, and it
  is only ever sent inside a record body. A sealed record's stub carries no ids. `GET` still
  requires the space's credentials.
- **Shown with** `MediaImage(ref)` from `PondKit`: own images from `media/mine`, others
  through Nuke with the authorisation header, cached on disk by id for good.
- **Budget.** Two posts a day at 170 KB is about 125 MB a year. The database's free limit is
  0.5 GB (the project reports a 1,024 MB cap per branch). A space is capped at 300 MB of
  images and 50,000 records; over that, uploads answer `quota`. `GET /v1/space` reports usage
  so the shell can warn at 80 percent.
- **Housekeeping.** At most once a day per space, after an upload, a background task deletes
  images older than 24 hours that no record's `media` lists.
- **The path to scale** (a second couple, or 250 MB): set `MEDIA_S3_ENDPOINT`, `_BUCKET`,
  `_KEY`, `_SECRET`; `S3MediaStore` then stores new bytes in the bucket, `GET` answers with a
  redirect to a five-minute presigned URL, and `scripts/media-to-bucket.ts` moves old rows.
  Direct-to-bucket uploads with presigned `PUT`s come with it when Apple Photos import makes
  images large.

Turned down: base64 images inside record bodies (every pull would carry them); keeping images
only on the phones with the server as a relay (a new phone would lose the history, which is
the point of the app).

### 4.5 Rate limits and quotas

The existing `limitPerHour` and its `rate_limits` table are reused; limits stay constants
beside the routes.

| What | Limit |
|---|---|
| Pushed records | The space's existing 3,000 an hour budget; an item costs `1 + ⌈bytes / 2048⌉`. A sync with no pushes costs nothing and touches no limiter row. |
| Sync request | 50 items, 512 KB |
| Image uploads | 120 an hour and 40 MB a day per space |
| Records, images per space | 50,000 records, 300 MB |
| Existing limits | unchanged |

## 5. Identity and security

### 5.1 Now

1. **The session moves into the Keychain.** `PondCore` defines `SecretStore` (get, set,
   remove). `FileSecretStore` serves Linux tests and demo mode; `KeychainSecretStore` in
   `PondShell` stores one generic-password item (service `com.wesleyzhao.pond`, this device
   only, readable after first unlock so a background refresh can sync). `session.json` and
   `pending-join.json` are migrated and deleted. Diagnostics and logs never print the secret.
2. **A device registry, without a new credential.** Each install makes a device id (UUID, in
   the Keychain) and sends it as `X-Device`; `PUT /v1/devices/<id>` with
   `{ name, build, tz, apnsToken?, apnsEnv? }` runs when a session opens and when a value
   changes. Pond Settings ▸ Devices lists them per member ("Iris: Iris's iPhone, seen
   today"). It gives the APNs path its token table (section 6) and makes a second device in
   your seat visible.
3. **Member selection stays as it is**: the invite opens the space, "Who's holding this
   phone?" picks the member, `X-Member` says who is asking. The built-in invite stays a build
   setting supplied on the Mac at archive time, never committed.
4. **The space gets a time zone** (`spaces.tz`, IANA). The first Pond launch sets it from the
   phone when it is null. The daily moment and "today's question" are defined in it.
5. Everything the server does for a caller stays scoped to `caller.spaceId` in SQL, as today;
   the records and media statements all take the space id from the authenticated caller,
   never from the request body.

What the sealed rule does and does not promise today: the server withholds a partner's answer
or photo from every request that does not come as a member who has posted their own. It
protects against client bugs, old builds, curiosity in the app and inspection of the phone's
files. It does not stop someone who holds the invite from deliberately presenting themselves
as the other member, because the invite lets a phone be either. Inside one couple that is
the trust the product already assumes (either can read every comment today), the device list
makes it visible, and step 5.2 removes it before strangers share the backend.

### 5.2 Later, in one change, before a second couple is invited

- **Enrolment tokens.** `POST /v1/devices` with the invite and a member returns
  `d.<deviceId>.<secret>`; requests then carry only that, the server derives the member, and
  `X-Member` is ignored. The invite leaves the phone after enrolment.
- **Join codes** instead of pasting the long invite: `POST /v1/invites` (from an enrolled
  device) returns a short single-use code valid for 48 hours; `POST /v1/join { code }` lists
  the seats.
- **Seat lock.** A seat someone has enrolled in is taken; a second device for it needs a code
  made on a device already in that seat ("Move to a new phone"). That is what turns the
  sealed rule into a guarantee between partners too.
- The built-in invite disappears from builds; a revoked device stops at once without rotating
  everything.

All of it is server work plus one onboarding screen. Not built now because, without the seat
lock, a token says no more than the invite it was issued for, and the seat lock is friction
one engaged couple does not need. Owner effort for both stages: none.

### 5.3 Other couples

`POST /v1/spaces` already exists, is public and rate limited, and takes zero albums. The
welcome screen keeps "Start a space"; a space without albums opens InstaDuck on its "add a
shared album" state and every other mini app works. Per-space quotas (4.5) keep one space
from filling the free database. Before opening the door wider: 5.2, and the image bucket.

## 6. Notifications

### 6.1 One mechanism: planned notifications

Each mini app's model states, as a pure function of its state, the notifications that should
exist (`plannedNotifications(now:)`). `PondCore/Notifications/NotificationPlanner.swift`
turns all of them into actions:

```swift
public struct NotificationPlan: Equatable, Sendable {
    public var schedule: [(PlannedNotification, fireAt: Date)]   // device time = server time − clock offset
    public var cancel: [String]
    public var deliverNow: [PlannedNotification]
}
public enum NotificationPlanner {
    public static func plan(
        wanted: [PlannedNotification], pending: Set<String>, alreadyDelivered: Set<String>,
        now: Date, clockOffset: TimeInterval, appIsActive: Bool, visible: MiniAppID?,
        pushIsOn: Bool, mutedTopics: Set<String>
    ) -> NotificationPlan
}
```

Rules, all tested on Linux: keep the 60 soonest scheduled ones (iOS allows 64 pending); cancel
pending ids nobody wants any more (you posted, so the reminder goes); an `event` is delivered
once per id, at once, and not at all while its own mini app is on screen; with `pushIsOn`
events are left to the server. `PondShell/NotificationDriver.swift` is the only code that
touches `UNUserNotificationCenter`: it runs the plan after every sync, on every model change
(debounced) and at the end of a background refresh, and maps a tap to `shell.handle(link)`.
In the foreground the system banner is allowed, so there is no custom in-app banner to build.
The app icon badge is the sum of the mini apps' badges.

Permission is asked in context, the first time Ripple or Deep End is opened ("Get the nudge
when it's time?"), never at launch.

### 6.2 The shared random moment, without a push server

- **The server decides, ahead of time.** The `daily` module's `ensure` keeps a
  `daily.moment` record (server-written, `read: space`) for each of the next 14 days of the
  space's calendar: `{ "v": 1, "at": <ms> }`, a random minute inside the couple's window
  (default 9:00 to 21:00 in the space's time zone, `daily.settings`). It is inserted once
  and never recomputed, so there is exactly one answer to "when is today's moment".
- **Both phones schedule it themselves.** Every sync brings the coming moments; `DailyModel`
  plans `daily.moment.<day>` at each `at`; the driver schedules them as local notifications.
  They fire at the same instant on both phones (to the accuracy of the phones' clocks,
  corrected by the last known server offset), with no signal, with the app not running, for
  up to two weeks after the last sync.
- Turned down: both phones computing the minute from a shared seed (the first time the
  algorithm, the window or the time zone handling differs between two builds, the couple gets
  two different moments, and it cannot be fixed from the server); a server push at the moment
  (Hobby cron runs daily, not at a chosen minute, and there is no APNs key).

### 6.3 "Your partner posted / answered", without push

Honest answer: without APNs, a phone learns news only when it runs.

1. App open: the sync loop (20 s, 5 s while `records.hurry` is on) brings the record; the
   model's state changes; an `event` notification shows as a banner unless that mini app is on
   screen; the pond button shows its dot.
2. App closed: `BGAppRefreshTask` (`com.wesleyzhao.pond.refresh`, asked for again at every
   background transition, earliest in 20 minutes). iOS grants it when it likes, usually a few
   times a day for an app opened daily. The task syncs once, gives each model
   `activate(.backgroundRefresh)`, runs the plan, and the event becomes a local notification:
   "Iris answered today's question."
3. Scheduled nudges cover the gap without needing news: "Today's question is waiting" at the
   day's opening hour, and one reminder each for an unanswered question (20:00) and an
   unposted Ripple (four hours after the moment), cancelled the moment you do it.

### 6.4 The APNs path

Prepared so that turning it on is a server change, not a new build:

- v1 ships with the `aps-environment` entitlement, registers for remote notifications after
  permission is granted, and sends the token with `PUT /v1/devices/<id>`. A device token is
  issued whether or not a key exists. (If automatic signing refuses the capability on the
  first archive, v1 ships without it and it comes with the next build; nothing else depends
  on it.)
- The owner creates one APNs key (a `.p8`, two minutes on Apple's site; a checklist entry in
  `testflight.json` walks through it and the setup helper stores it as `APNS_KEY`,
  `APNS_KEY_ID`, `APNS_TEAM_ID` on Vercel).
- `backend/src/push/apns.ts`: after a sync that accepted writes, for each accepted record the
  owning module's `notify` may return a message; the server sends it to the other member's
  devices over HTTP/2 with a token signed by `node:crypto`, inside `waitUntil`, with
  `apns-collapse-id` = the planned notification's id. Tokens APNs reports as gone are
  cleared.
- Sync replies then say `"push": true` and the planner stops making local `event`
  notifications, so nothing arrives twice. Scheduled ones (the moment, reminders, the rest
  timer) stay local for good: they are exact and need no network.

## 7. Each mini app: one paragraph plus its data model

Working titles: **Ripple** (the once-a-day photo, id `daily`), **Deep End** (the daily
question, id `questions`), **Lift** (the workout log, id `lift`). Titles are strings in the
manifests; ids are what code and data use.

### 7.1 Ripple: one photo a day, both cameras, at the same moment

Once a day, at a minute neither chose, both phones say "Time for today's Ripple". Each takes
a back-camera photo and then a front-camera photo, and posts. You see your partner's post
only after yours has reached the server; until then you see that they posted and when. A
round stays open until the next day's moment, so a late post is possible and is labelled with
how late. Under a round that both have posted, either can leave notes. History is a calendar
of days with both photos side by side and a count of days in a row you both posted.

**Data**

| Collection | Id / group | Rules | Body |
|---|---|---|---|
| `daily.moment` | `<day>` / `""` | server-written, read `space` | `{ "v": 1, "at": <ms> }` |
| `daily.settings` | `settings` / `""` | `space`, `anyone` | `{ "v": 1, "from": 540, "to": 1260 }` minutes of the day in the space's time zone |
| `daily.post` | `<day>.<memberId>` / `<day>` | `sealed`, `once` | `{ "v": 1, "back": { "m": "<sha256>", "w": 960, "h": 1280 }, "front": { "m": "…", "w": 540, "h": 720 }, "caption": "", "retakes": 1 }`, `media` = both ids |
| `daily.note` | uuid / `<day>` | `space`, `author` | `{ "v": 1, "text": "…" }` or `{ "v": 1, "heart": true }` |

`<day>` is `YYYY-MM-DD` in the space's calendar. A post's time is its `made`, which the
server derives from the phone's age, so "2 h late" is right even for a photo taken offline
and delivered the next morning.

**Server module** (`src/apps/daily.ts`): `serverOnly: ['daily.moment']`; `ensure` keeps
moments for today and the next 13 days, regenerates those more than an hour away when
`daily.settings` or the space's time zone changed, and gives a brand-new space a first moment
two minutes from now. `validate` for `daily.post`: the id is `<group>.<caller>`, the group has
a moment, and `made` lies in that round, `[moment(day) − 60 s, moment(next day))`.

**State** (pure, `DailyCore`):

```swift
public enum PartnerSide: Equatable, Sendable { case nothing, posted(at: Date) }   // posted = sealed stub

public enum RoundPhase: Equatable, Sendable {
    case noRoundYet(next: Date?)                              // a new space before its first moment
    case due(onTimeUntil: Date?, partner: PartnerSide)        // open, I have not posted; nil once more than 3 min late
    case sending(mine: Post, partner: PartnerSide)            // mine is in the outbox
    case waiting(mine: Post)                                  // mine delivered, theirs not there
    case together(mine: Post, theirs: Post, firstLook: Bool)
    case missed(partner: PartnerSide)                         // a closed round I never posted in
}

public enum DailyRounds {
    /// The open round is the latest moment at or before `now`; it closes at the next moment.
    public static func openDay(moments: [Record<Moment>], now: Date) -> DayStamp?
    public static func phase(day: DayStamp, moments: [Record<Moment>], posts: [Record<Post>],
                             me: MemberID, seen: Set<DayStamp>, now: Date) -> RoundPhase
}

public struct CaptureFlow: Equatable, Codable, Sendable {     // saved after every step; a kill resumes at the same step
    public enum Step: String, Codable, Sendable { case back, front, review }
    public private(set) var step: Step
    public private(set) var back: MediaRef?, front: MediaRef?
    public private(set) var retakes: Int
    public mutating func captured(_ image: MediaRef)          // back → front → review
    public mutating func retake()                             // review → back; both images dropped
}
```

```
            moment fires                 Post                    server accepted mine
 noRoundYet ───────────▶ due ──────────────────▶ sending ───────────────────────────┬──▶ waiting ──▶ together
                          │  (partner: nothing │ posted)        theirs came back in  │      theirs arrives
                          │                                      the same reply ─────┴──────────────▶ together
                          └── next moment, never posted ──▶ missed
```

**Screens**

1. *Today* (root). `MiniAppBar("Ripple")` with a calendar button. Content by phase:
   - `due`: the time line ("1:42 left to be on time" as a ring, or "Today's Ripple · 3 h
     ago"), the partner card (a blurred, locked tile: "Iris posted 14 min ago. Post yours to
     see it." or "Iris hasn't posted yet"), and one wide button, "Open camera".
   - `sending`: my post (back photo, front photo inset top left, tap the inset to swap them)
     with a "Sending…" chip; the partner card locked: "Unlocks when yours is delivered".
   - `waiting`: my post with "On time" or "2 h late"; "Waiting for Iris"; `records.hurry`
     while this is on screen.
   - `together`: both posts. On first look the partner's photo sharpens out of its blur over
     0.6 s with a success haptic; that day is then remembered as seen. Notes below, with a
     heart on each post.
   - Before today's moment, the screen shows yesterday's round in its phase under the line
     "Today's Ripple hasn't happened yet. You'll both hear at the same time."
2. *Camera* (full-screen cover, driven by `CaptureFlow`): 3:4 viewfinder, shutter; after the
   back photo the camera flips, counts "Now you" for one second and takes the front photo;
   *review* shows the pair with "Retake", an optional caption and "Post". Without camera
   permission: an explanation and "Open Settings". The camera sits behind a small `Camera`
   protocol in `DailyUI`; demo mode and snapshots use a stand-in that returns bundled images.
   v1 takes the two photos one after the other with `AVCapturePhotoOutput`.
3. *History*: a month grid; a day cell shows both photos as a split thumbnail, one photo and
   a lock, or a hollow dot; the streak is at the top. A day opens the same view as Today for
   that round.
4. *Settings*: the nudge window, the space's time zone, the notification switches.

**Notifications**: `daily.moment.<day>` scheduled at each moment ("Time for today's Ripple");
`daily.reminder.<day>` four hours later while I have not posted; the event
`daily.partner.<day>` ("Iris posted her Ripple. Post yours to see it." or "…See it now.").
Badge: a dot while a round is due or a reveal is unseen. Glance: "Time to post", "Iris
posted. Your turn.", "Both in. Have a look.", "Waiting for Iris".

### 7.2 Deep End: one question a day, answered apart, revealed together

Each day has one question from the packs the couple switched on. Each writes an answer and
locks it in; a locked answer cannot be changed. You see that your partner has answered, never
what, until yours is on the server; then both appear together. After the reveal, either can
write notes under the pair. Earlier days stay answerable from History. Packs are lists of
original questions written for Pond and kept on the server, so new packs ship without a build.

**Data**

| Collection | Id / group | Rules | Body |
|---|---|---|---|
| `questions.day` | `<day>` / `""` | server-written, read `space` | `{ "v": 1, "opens": <ms>, "q": "us-014", "text": "…", "pack": "us", "packTitle": "The two of us" }` |
| `questions.settings` | `settings` / `""` | `space`, `anyone` | `{ "v": 1, "packs": ["everyday", "us"], "hour": 7 }` |
| `questions.answer` | `<day>.<memberId>` / `<day>` | `sealed`, `once` | `{ "v": 1, "text": "…" }` (1 to 2,000 characters) |
| `questions.note` | uuid / `<day>` | `space`, `author` | `{ "v": 1, "text": "…" }` or `{ "v": 1, "heart": "<memberId of the answer>" }` |

The question's text is copied into the day's record, so history never changes when a pack is
edited, and a phone can show the day without having the pack. Drafts are local
(`files`: `draft-<day>.json`) and never leave the phone.

**Server module** (`src/apps/questions.ts`): `serverOnly: ['questions.day']`; `ensure` assigns
the next 7 days (each opening at `hour` in the space's time zone), drawing a question the
space has not had from the enabled packs, and reassigns future, unanswered days when the
settings change; `validate` for `questions.answer`: the id is `<group>.<caller>`, the group is
a day that has opened, the text is not blank. `GET /v1/questions/packs` returns
`[{ id, title, about, count }]` with an `ETag`. Packs live in
`backend/content/questions/<id>.json` as `{ id, title, about, questions: [{ id, text }] }`;
v1 ships five packs of about forty questions each, all written new for Pond (everyday, the
two of us, memory lane, someday, deep end).

**State** (pure, `QuestionsCore`):

```swift
public enum DayPhase: Equatable, Sendable {
    case unanswered(partnerAnswered: Bool)
    case sending(mine: String)                                  // locked in here, not yet on the server
    case waiting(mine: String)                                  // on the server; theirs is not there
    case revealed(mine: String, theirs: String, firstLook: Bool)
}
public enum QuestionDays {
    public static func today(days: [Record<QuestionDay>], now: Date) -> Record<QuestionDay>?   // latest with opens <= now
    public static func phase(day: String, answers: [Record<Answer>], me: MemberID, seen: Set<String>) -> DayPhase
}
```

```
 unanswered ──lock in──▶ sending ──accepted, theirs absent──▶ waiting ──theirs arrives──▶ revealed
     ▲  │ stub arrives:        └──accepted, theirs in the same reply────────────────────▶ revealed
     │  ▼ partnerAnswered      └──refused `final` (answered on another device)──▶ waiting or revealed, with the server's text
 unanswered(partnerAnswered: true)
```

The second person to lock in sees the reveal as the reply to their own request. The first
sees it within five seconds when watching (`hurry`), otherwise by notification.

**Screens**

1. *Today* (root). `MiniAppBar("Deep End")` with a history button. The pack's title in small
   capitals, the question in the display style, then by phase:
   - `unanswered`: a text field of at least four lines with a character count from 1,800; a
     chip, "Iris has answered" or nothing; the button "Lock in answer", which asks once:
     "Lock it in? You can't change it afterwards."
   - `sending`: my answer on a card with "Sending…"; a locked card for the partner.
   - `waiting`: my answer; "Waiting for Iris" with a slow pulse.
   - `revealed`: on first look the two cards turn over one after the other (0.5 s each,
     0.15 s apart, success haptic; Reduce Motion: a fade). Then both answers, a heart on
     each, and "Talk about it": the notes thread with a text field pinned to the keyboard.
2. *History*: days newest first; each row shows the question and two small avatars, filled
   for who has answered. A day opens the Today view for that day.
3. *Packs* (in settings): each pack with its description, a switch and "23 of 40 asked".

**Notifications**: `questions.ready.<day>` at the opening hour ("Today's question is
waiting"); `questions.reminder.<day>` at 20:00 while unanswered; the event
`questions.partner.<day>` ("Iris answered. Your turn." or "Iris answered too. See what
she said."). Badge: a dot while today is unanswered or a reveal is unseen. Glance: "Today's
question is waiting", "Iris answered. Your turn.", "Both answered. Have a look.", "Waiting
for Iris".

### 7.3 Lift: the 16-week program, logged set by set

A native port of the web app: sixteen weeks of three days, a full variant and a scaled one,
per-set logging with weight and reps, a set and rest timer, last week's sets beside each
exercise, and a suggested weight in every empty field. Each partner has their own log and
settings and can open the other's read-only. Everything works with no signal; the day's log
is one record that syncs when it can.

**Data**

| Collection | Id / group | Rules | Body |
|---|---|---|---|
| `lift.day` | `<memberId>.w<week>d<day>` / `<memberId>` | `space`, `author` | the web app's day document plus `v`: `{ "v": 1, "date": "2027-01-05", "note": "", "ex": { "p2": { "note": "", "c": 0, "done": false, "nm": null, "sets": [{ "id": "dqlu1hn", "pi": 0, "w": "85", "r": "5", "done": true, "note": "" }] } }, "add": [], "log": [{ "t": "set", "a": <ms>, "b": <ms>, "ex": "p2", "sid": "dqlu1hn" }] }` |
| `lift.settings` | `<memberId>` / `<memberId>` | `space`, `author` | `{ "v": 1, "variant": "full" \| "scaled", "maxes": { "squat": 225 }, "bw": 165, "round": 5, "unit": "lb", "rest": 60, "names": {} }` |

The body keeps the web app's JSON keys (Swift names them properly through `CodingKeys`), so
importing is copying. One record per day and member: one writer, so last-write-wins on the
whole day is exact, and the outbox folds a whole workout into one item. The timer
(`idle | set(startedAt, …) | rest(startedAt, …)`) and the place in the program
(`view: { week, day }`) are local files; they are about this phone, not about the log.

**Pure core** (`LiftCore`), each ported from the function of the same job in
`public/index.html` and checked against it:

| Swift | From | Check |
|---|---|---|
| `Program` decoded from `Resources/program.json` | the `<script id="prog">` block, copied verbatim | decodes; 16 weeks of 3 days; every exercise kind (`text`, `sr`, `pct`, `total`, `run`) |
| `Program.scaled()` | `for<Name>(src)`, the page's scaling function | equal to the JSON the original function prints in Node (`scripts/lift_golden.mjs` writes the fixture from the web app's own code) |
| `Targets.target(exercise, plannedSet, settings)` | `target`, `maxFor`, `bwPct`, `roundW` | golden table over settings × exercises |
| `History.lastTime(week, day, name)` | `lastTime`, `prevSetVal` | fixture days from `tests/fixtures/sample-days.json` |
| `Suggestions.weight(…)` | `daySuggest`, `lastW`, `suggestW` | golden table |
| `LiftSession.start/finish(set)`, `endRest`, `cancel` | `startSet`, `finishSet`, `endBreak`, `cancelTimer` | state-machine tests, including the autofill of weight and reps on finish |
| `LiftImport.records(from:)` | the `docs` payload of `api/docs.js` | `seed.json` and `sample-days.json` become records and back without loss |

```
 idle ──Start set──▶ set(startedAt) ──Done──▶ rest(startedAt) ──rest elapsed or Skip──▶ idle
                          └──Done on another set: the running set is logged as ended, then rest
```

**Screens**

1. *Program* (root). `MiniAppBar("Lift")` with a partner button and a gear. A strip of the
   sixteen weeks (a tick on finished ones), a three-way day picker, the session date, then
   one card per exercise: name (renamable for the day or from this week on), the plan
   ("5 × 50%, 4 × 60%, 4 × 2 × 70%"), cues, "Last week: 185×5 · 205×4 · 225×2", and a row per
   set: number, weight field whose placeholder is the suggestion, reps field, and a Start /
   Done button. Totals and runs show a counter. A note per exercise and per day; "Add
   exercise" offers the day's alternates. A status line says "All saved" or "Saved on this
   phone" from `records.status`.
2. *Timer bar*, pinned above the home indicator while a set or rest runs: "Squat · set 3
   0:42 · Done" or "Rest 0:37 of 1:00 · Skip". The screen stays awake while it runs.
3. *Partner*: the same program screen over the partner's records, without fields or buttons,
   under "Iris · Week 2".
4. *Settings*: variant, maxes, body weight, rounding, unit, rest length, "Import from Sprint
   Lift Log" and "Export CSV".

**Import, with one thing for the owner to type**: Settings ▸ Import asks for the web app's
passphrase and whose log this is, fetches `…/api/docs?p=w` or `p=e` from the web app itself,
and writes a record for every day the phone does not already have. Nothing secret passes
through an agent, and the web app keeps running untouched as the backup.

**Notifications**: `lift.rest` at the end of the rest ("Rest's over: Squat, set 4"), local
and exact. Glance: "Week 3 · Day 2 next" or "Iris lifted today". No badge.

### 7.4 Later: games

A turn-based game is a mini app whose state is one `anyone` record per game plus an `author`
record per move, with the reserved `base` (3.7) turned on so a stale move is refused instead
of applied. Hidden information (a hand, a secret answer) is `sealed` or `author` records.
Nothing in the shell, the sync endpoint or the tables changes.

## 8. Extension guide in brief

A mini app is two folders in the package, one line in the manifest and one line in the app.
The worked example is a shared grocery list, "Pantry". It needs **no backend change**.

**Step 1. Scaffold.** `python3 scripts/new_miniapp.py Pantry` creates the files below and
adds the two registration lines; doing it by hand is the same five files.

```
ios/Packages/Pond/Sources/PantryCore/Pantry.swift
ios/Packages/Pond/Tests/PantryCoreTests/PantryTests.swift
ios/Packages/Pond/Sources/PantryUI/PantryApp.swift
ios/Packages/Pond/Package.swift          + miniApp("Pantry")
ios/Pond/MiniApps.swift                  + AnyMiniApp(PantryApp.self)
```

**Step 2. Data and logic, pure Swift.**

```swift
// Sources/PantryCore/Pantry.swift
import Foundation
import Observation
import PondCore

public struct PantryItem: RecordBody {
    public var name: String
    public var done = false
    /// Either of us may tick or remove any item; both of us see all of them.
    public static let kind = RecordKind<PantryItem>("pantry.item", read: .space, write: .anyone)
}

@MainActor @Observable
public final class PantryModel: MiniAppModel {
    private let items: Shelf<PantryItem>
    public var draft = ""

    public init(_ context: MiniAppContext) {
        items = context.records.shelf(PantryItem.kind)
    }

    public var toGet: [Record<PantryItem>] { items.all.filter { $0.body?.done == false } }
    public var got: [Record<PantryItem>] { items.all.filter { $0.body?.done == true } }

    public func add() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        items.put(PantryItem(name: name), id: UUID().uuidString.lowercased())
        draft = ""
    }

    public func toggle(_ id: String) {
        guard var item = items[id]?.body else { return }
        item.done.toggle()
        items.put(item, id: id)
    }

    public func remove(_ id: String) { items.delete(id) }

    public var badge: Badge { toGet.isEmpty ? .none : .count(toGet.count) }
    public var glance: Glance? { toGet.isEmpty ? nil : Glance(text: "\(toGet.count) to get") }
}
```

**Step 3. Test it on Linux with two phones.**

```swift
// Tests/PantryCoreTests/PantryTests.swift
@MainActor
final class PantryTests: XCTestCase {
    func testAnItemAddedWithNoSignalReachesThePartnerLater() async {
        let pond = DemoPond()                                   // a made-up couple and an in-memory server
        let theo = pond.phone(.first), iris = pond.phone(.second)
        let his = PantryModel(theo.context(for: "pantry"))
        let hers = PantryModel(iris.context(for: "pantry"))

        theo.network = .offline
        his.draft = "Oat milk"
        his.add()
        XCTAssertEqual(his.toGet.map(\.body?.name), ["Oat milk"])   // on his screen at once
        await pond.settle()
        XCTAssertTrue(hers.toGet.isEmpty)                            // not on hers yet

        theo.network = .online
        await pond.settle()
        XCTAssertEqual(hers.toGet.map(\.body?.name), ["Oat milk"])

        hers.toggle(hers.toGet[0].id)
        await pond.settle()
        XCTAssertEqual(his.got.count, 1)
    }
}
```

`swift test --package-path ios/Packages/Pond --filter PantryCoreTests` runs it in seconds.

One rule for these tests, checked in the Linux container with Swift 6.3.3: a test method in a
`@MainActor` test class must be `async`, as above and as in the existing suite. A synchronous one
compiles and then crashes the whole test run at discovery on Linux. `scripts/verify.sh` (PR A1)
greps for the synchronous form and fails with a one-line explanation, and the generator (PR X1)
only ever writes the `async` form. The same check confirmed that a manifest that declares the
SwiftUI targets only under `#if canImport(Darwin)` resolves, builds and tests on Linux.

**Step 4. The views and the registration.**

```swift
// Sources/PantryUI/PantryApp.swift
import SwiftUI
import PondKit
import PantryCore

public enum PantryApp: MiniApp {
    public static let manifest = MiniAppManifest(
        id: "pantry", title: "Pantry", symbol: "cart", tint: .moss, blurb: "One shopping list for two")

    public static func makeModel(_ context: MiniAppContext) -> PantryModel { PantryModel(context) }
    public static func root(_ model: PantryModel) -> some View { PantryView(model: model) }

    public static func seedDemo(_ pond: DemoPond) {
        let model = PantryModel(pond.phone(.second).context(for: "pantry"))
        for name in ["Oat milk", "Lemons", "Dish soap"] { model.draft = name; model.add() }
    }

    public static var snapshots: [SnapshotCase] {
        [
            SnapshotCase("pantry/empty") { pond in
                AnyView(root(makeModel(pond.phone(.first).context(for: "pantry"))))
            },
            SnapshotCase("pantry/list") { pond in
                seedDemo(pond); await pond.settle()
                return AnyView(root(makeModel(pond.phone(.first).context(for: "pantry"))))
            },
        ]
    }
}

struct PantryView: View {
    @Bindable var model: PantryModel

    var body: some View {
        VStack(spacing: 0) {
            MiniAppBar("Pantry") { EmptyView() }          // the pond button comes with the bar
            List {
                Section {
                    TextField("Add something", text: $model.draft).onSubmit(model.add)
                }
                Section("To get") {
                    ForEach(model.toGet) { item in
                        Button(item.body?.name ?? "") { model.toggle(item.id) }
                    }
                    .onDelete { offsets in offsets.map { model.toGet[$0].id }.forEach(model.remove) }
                }
                Section("Got") {
                    ForEach(model.got) { item in
                        Button(item.body?.name ?? "") { model.toggle(item.id) }.foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
```

**Step 5. Look at it on the Mac.** `scripts/mac_snapshots.sh pantry` builds the app for
"My Mac (Designed for iPad)", runs the hosted bundle for the cases whose names start with
`pantry/`, and leaves `ios/build/snapshots/pantry/*.png` (light, dark and large text). The
contract test in the same run checks that the pond button is where it belongs.

**What you get without writing it:** offline writes, sync between the two phones, the
conflict rule, deletes, a tile with a badge and a glance in the switcher, a place in Settings
▸ Mini apps, demo mode, snapshots, and old builds that simply never see `pantry.` records.

**When a mini app does need the server** (it must decide something for both phones, or check
writes): one file `backend/src/apps/<name>.ts` exporting a `ServerModule` (4.3), one line in
`modules`, one test file. `daily.ts` is the model to copy.

**To hide something until both have done it:** `read: .sealed, write: .once`, an id of
`"\(group).\(me)"`, and the same `group` for both partners. The rest is the server's job.

`docs/EXTENDING.md` is this section with the generator's output; the Pantry sources live in
`ios/Packages/Pond/Examples/` and are built and tested by `verify.sh`, so the guide cannot
drift from the code.

## 9. Verification

| Layer | Where it runs | What it proves | When |
|---|---|---|---|
| `swift test` on the `Pond` package | Linux container, under a minute | All logic: session and joining, shell state, records engine, outbox, notification planner, every mini app's state machine, the Lift port against golden output of the original JavaScript | Every PR |
| Sync conformance | Linux, both languages | `spec/sync/*.json` (scripted requests of two members with the exact replies expected) is replayed against the TypeScript server on PGlite and against `DemoSyncServer` in Swift. Demo mode, tests and snapshots therefore behave like production. | Every PR that touches sync |
| Two-phone fuzz | Linux | Random interleavings of puts, deletes, lost replies, repeated requests, offline spells and member switches for two `Records` engines. Invariants checked after every step: both phones converge to what the server would show each; no acknowledged write is lost; **no phone ever holds a sealed body it has not earned**; `seq` never repeats. Modelled on `SocialSyncFuzzTests`. | Every PR that touches sync |
| Backend `vitest` on PGlite | Linux | Rules of 3.4 one by one, the sealed matrix (who sees what before and after each post), quotas, limits, modules with a moved clock, image hashing, the self-applying schema, and the 245 existing tests | Every backend PR |
| Live, localhost | Linux | Two `PondSession`s in one test process against `npm run dev` over real HTTP: a question answered on both and revealed, a Ripple with an image upload, a Lift day written offline and delivered. Part of `scripts/verify.sh`. | Every PR that touches sync or a module |
| Live, deployed | Linux against Vercel and Neon | The same test against production in a throwaway space made through `/admin/spaces` and removed afterwards (`DELETE /admin/spaces/:id`, new). Never the couple's space. | After every backend deploy |
| Hosted snapshots | The owner's Mac, about 3 s a screen, no simulator | Every `SnapshotCase` of every mini app and of the shell, at 393×852 with an iPhone's safe-area insets, in light, dark and at the largest supported text size. PNGs land in `ios/build/snapshots`; the agent reads each one that is new or changed. `ios/PondSnapshotTests/hashes.json` holds a 64-bit perceptual hash per image, so a run lists exactly which screens changed. Images are not committed. | Every PR that touches a view |
| Contract checks | Same run | Each registered mini app's root has the pond button in place; no snapshot case crashes; every manifest id is unique and matches its collections' prefix | Same |
| XCUITest smoke | The Mac when the owner says it is idle | Launch lands in the feed; switcher to each mini app and back with the feed where it was; demo mode end to end | Before a release, when possible |
| The one paid CI run | GitHub macOS runner with a simulator | The same smoke walk on an iPhone simulator with real safe areas, keyboard and camera permission sheet, screenshots carried in the job log (`scripts/ci/export_screenshots.py` already does this) | Once, on the v1 release candidate |
| On the phones | TestFlight | Camera, notifications firing on two real devices, background refresh. Pond Settings ▸ Diagnostics shows build, server, last sync, outbox size, clock offset and the pending notifications, with "Copy" so one paste tells an agent everything. | v1 |

`scripts/verify.sh` runs everything in the Linux rows with one command and prints one line
per suite; a PR description carries that output. No workflow runs on push; the repository
has none today and gains only the manual release check.

## 10. Build order

Each line is one pull request with its own check. Tracks run in parallel where the graph
allows; within the tracks, PRs touch disjoint directories.

**Track A: the shell (serial; it moves files everyone else builds on)**

| PR | Change | Check |
|---|---|---|
| A1 | `scripts/verify.sh`, the import-boundary check, `docs/` reshaped (today's contract becomes `docs/INSTADUCK.md`) | The script runs both existing suites green |
| A2 | Hosted snapshot bundle and `scripts/mac_snapshots.sh` for the app as it is today; hashes committed | About twenty existing screens rendered on the Mac and read; this is the baseline for A3 to A5 |
| A3 | Package becomes `Pond`; `PondCore` split out by moving files (1.3); `InstaDuckCore` re-exports it for now | 262 tests on Linux; Mac build; snapshot hashes unchanged |
| A4 | `PondSession` and `InstaDuckModel` replace `AppModel`; `MiniAppContext`; `DemoPond` (space half) | Same tests, re-homed, plus `PondSessionTests`; Mac build; hashes unchanged |
| A5 | `PondKit`, `PondShell`, `InstaDuckUI`; app target `Pond`; the `MiniApp` contract; switcher; Keychain; `LegacyMigration`; Daily, Questions and Lift registered as placeholder targets so later PRs stay in their own folders | `ShellModel` and migration tests on Linux; Mac build; snapshots: switcher states new, InstaDuck changed only by the pond button; contract check |

**Track B: the backend (starts at once; only `backend/`, `spec/`, `docs/SYNC.md`)**

| PR | Change | Check |
|---|---|---|
| B1 | InstaDuck's server code moved to `src/apps/instaduck`; self-applying schema | 245 tests, typecheck; deploy; the existing live test |
| B2 | `docs/SYNC.md` and `spec/sync/*.json`: the wire contract of section 3 as fixtures. No code. | Read by the authors of B3 and C1 before they start |
| B3 | `space_clocks`, `records`, `POST /v1/sync`, every rule of 3.4, sealing, quotas | New `vitest` suites, the fixtures, the sealed matrix |
| B4 | `media` table, `PUT`/`GET /v1/media/:id`, housekeeping | `vitest` |
| B5 | `ServerModule` plumbing, `module_state`, `spaces.tz`, `devices` | `vitest` |
| B6 | `daily` module | `vitest` with a moved clock and two time zones |
| B7 | `questions` module, the five packs | `vitest`; a script that fails on duplicate or empty questions |

**Track C: sync on the phone (after A3; adds files under `PondCore` only until C5)**

| PR | Change | Check |
|---|---|---|
| C1 | `Records`, `Shelf`, outbox, on-disk files, `DemoSyncServer`, `DemoPond` phones with a switchable network (needs B2) | Fixtures, fuzz, unit tests on Linux |
| C2 | SHA-256, `MediaClient`, upload-before-record ordering, demo images | Linux |
| C3 | `PondClock` with the server offset, `NotificationPlanner` | Linux |
| C4 | Live localhost test in `verify.sh` (needs B3, C1; the image part needs B4, C2) | It passes |
| C5 | Wiring in the shell (needs A5, C1, C3): the sync loop in `PondSession`, `NotificationDriver`, background refresh, `pond://` links, `pond.layout` with Settings ▸ Mini apps, Devices, Diagnostics | Linux for the pure parts; Mac build; snapshots of the settings screens |

**Track D: the mini apps (each needs A5 and C1; three agents in parallel)**

| PR | Change | Needs | Check |
|---|---|---|---|
| L1 | `LiftCore`: program, scaled variant, targets, history, suggestions, session and timer, import; golden fixtures from the web app's code | C1 | Linux, golden |
| L2 | `LiftUI` and its snapshot cases | L1 | Mac snapshots: empty day, mid-workout, timer running, resting, partner view, settings |
| Q1 | `QuestionsCore`: day phases, drafts, notes, planned notifications | C1, C3 | Linux, including a two-phone reveal through `DemoPond` |
| Q2 | `QuestionsUI` and snapshots of every phase | Q1 | Mac snapshots |
| R1 | `DailyCore`: rounds, capture flow, posts, notes, planned notifications | C1, C2, C3 | Linux, including late and offline posts |
| R2 | `DailyUI`: camera, screens, snapshots with the stand-in camera | R1 | Mac snapshots; the camera file compiled and read line by line |
| X1 | `scripts/new_miniapp.py`, `docs/EXTENDING.md`, the Pantry example under `Examples/` | C1, A5 | The generator's output builds and its test passes on Linux |

**Track E: shipping**

| PR | Change | Check |
|---|---|---|
| E1 | Deploy the backend; `DELETE /admin/spaces/:id`; live deployed test for all three mini apps in a throwaway space | It passes against production |
| E2 | Release candidate: icon and name, onboarding copy, a full read of every snapshot in light, dark and large text, the push entitlement | The one paid CI run; then `scripts/testflight_local.sh` on the Mac; the owner's only step is opening TestFlight |
| E3 | After v1, separately: APNs (the owner creates one key), the identity change of 5.2, the image bucket | Their own |

```
A1 → A2 → A3 → A4 → A5
B1 → B2 → B3 → { B4, B5 }        B5 → { B6, B7 }
C1 needs A3, B2        C2 needs C1        C3 needs A3
C4 needs B3, C1 (its image part: B4, C2)  C5 needs A5, C1, C3
L1 needs C1            Q1 needs C1, C3    R1 needs C1, C2, C3
L2, Q2, R2 need A5 and their own core     X1 needs A5, C1
E1 needs B6, B7, C4, L1, Q1, R1           E2 needs everything above
```

At most four agents are busy at once: the shell (A), the backend (B), sync on the phone (C),
then one per mini app once A5 and C1 are in.

## 11. Risks and what was rejected

**Risks**

| Risk | Why it matters | What limits it |
|---|---|---|
| The camera cannot be run before TestFlight | It is the one screen no test here executes | Sequential capture with the plainest API, one file, the flow's logic in pure Swift, a stand-in camera for every other check, and the paid simulator run for the permission path |
| "Partner answered" is late without APNs | Background refresh is at iOS's discretion | Scheduled reminders carry the day; the app catches up in seconds when opened; v1 already registers device tokens, so the key alone turns push on |
| The demo server and the real one drift apart | Tests and snapshots would lie | One set of fixtures replayed against both; the localhost live test in every relevant PR |
| Images in Postgres | About 125 MB a year for one couple against a free database | Small HEIC files, a per-space cap with a warning at 80 percent, and a storage interface whose bucket implementation is a server-only switch |
| Whole-file JSON on the phone | Fine at v1 sizes, not at fifty thousand records | One file per collection; `Records` is the only code that touches them |
| The strict sealed rule leaves holes in history | A missed day stays locked for the one who missed it | It is the rule that was asked for. Loosening it is one optional "opens at" time on a sealed record; left out until the couple asks |
| Identity is a shared invite | Partners could impersonate each other on purpose | Stated plainly in 5.1, visible in Devices, removed by 5.2 before anyone else joins |
| SwiftUI targets compile only on the Mac, which has 5 GB free | A build that fills the disk stops everything | One derived-data folder, cleaned by the script; snapshot PNGs overwritten, not accumulated |
| The switcher button is placed by each mini app | One could forget it | `MiniAppBar` makes it the default and the contract check fails a root without it |
| Keeping the old bundle identifier | The name in App Store Connect still says InstaDuck | Invisible to the couple; changing it later costs one owner visit and a re-join |
| A two-week horizon for scheduled moments | A phone that has not synced for 14 days stops being nudged | Opening the app once restores it; anyone that absent is not playing |

**Turned down, with the reason**

- Per-mini-app tables and endpoints: every mini app would rebuild an outbox, a cursor and a
  fuzz suite.
- Moving likes, comments and captions onto records: risk without a visible gain.
- CRDTs; CloudKit; Firebase or Supabase: section 3.1.
- WebSockets or server-sent events for live reveals: long-lived connections on Hobby
  functions for two people; a five-second poll while someone is watching is enough.
- SQLite, GRDB or SwiftData on the phone: section 3.12.
- A phone-computed shared moment; a server push at the moment: section 6.2.
- Enrolment tokens now: section 5.2.
- A new bundle identifier now: section 1.4.
- Numbered migrations: section 4.2.
- Images as base64 in records; phones as the only archive: section 4.4.
- Both cameras at once in v1: more ways to fail on the one screen that cannot be tested here.
- A floating shell button; a shell tab bar; an edge gesture: section 2.3.
- Generic navigation restoration across launches: section 2.3.
- An architecture framework (TCA and the like): `@Observable` models with pure reducers
  already give testable state with no dependency to fetch or learn.
- Views in the app target: the compiler would no longer keep mini apps apart, and the app
  would not be a shell.
- Golden PNGs in git: tens of megabytes that change with every OS font tweak; hashes say what
  changed and a reader looks at it.
- A runtime plug-in system (web views or scripts loaded at run time) for other couples' mini
  apps: App Review, security and quality all argue against it. Extending Pond means adding a
  Swift module to a fork or a pull request and shipping your own build, which section 8 makes
  a five-file job.
