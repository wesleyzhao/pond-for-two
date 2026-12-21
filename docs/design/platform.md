# Pond architecture, platform lens

Author's lens: the mini-app SDK and the data layer are the product; the four v1 mini apps are its
first customers. Every platform feature below names the v1 mini app that needs it. Where a
feature had no v1 customer it was cut and is listed in section 11.

Grounding: this was written after reading `/home/user/pond` at commit `878bff4` (the InstaDuck
import: `ios/Packages/InstaDuckCore`, `ios/InstaDuck`, `backend/`, `docs/ARCHITECTURE.md`,
`decisions.tsv`) and the workout web app's checkout (`public/index.html`, `api/docs.js`,
`NOTES.md`, `tests/fixtures`). Nothing in either repository was changed.

Decisions already recorded by the coordinator in the working copy of `decisions.tsv`
(2026-12-20T06:59Z) are taken as given: Pond is a **separate TestFlight app** with bundle id
`com.wesleyzhao.pond`; its backend is the Vercel project `pond-api` (`pond-api.vercel.app`,
root `backend/`) with its own database; the repository has no workflow files; the invite
is injected at build time from a file kept off git; code reaches the Mac as a git archive.
Consequence used throughout: **no shipped build has ever called `pond-api`**, so nothing here
carries a compatibility burden, and the standalone InstaDuck app keeps its own backend.

The design in one paragraph: Pond is one Swift package with a pure platform target (`PondKit`),
a pure core and a thin SwiftUI target per mini app, and a forty-line app target. A mini app is one
type that conforms to `MiniAppCore` (pure: manifest, model, record types, demo data) and one
that conforms to `MiniApp` (SwiftUI: root view, settings view, snapshot cases). All new mini-app
data is **records**: small JSON documents in one Postgres table, synced by one endpoint
(`POST /v1/sync`) with an outbox, exact cursors, compare-and-set revisions and a server-enforced
**seal** ("you get a stub of your partner's record until you have written your own for the same
key"). Images go through a content-addressed blob endpoint that stores in Postgres on day one
and can hand out object-storage upload URLs later without a new app build. Notifications are
values that pure models return; the platform schedules them locally. A new mini app needs no
backend code, no migration and no networking code. InstaDuck keeps its own tested manifest and
social endpoints untouched.

Working names (ids are final, display names are placeholders for the owner to change in one
string each): `photos` "InstaDuck", `daily` "Daily Duck", `questions` "Deep End", `lift` "Lift".

Platform features and the v1 mini app that pays for each:

| Platform feature | v1 customer |
|---|---|
| Records with an outbox and exact cursors | Daily, Questions, Lift (all their data), the shell (its preferences) |
| Seal: a stub until you have written yours | Daily (the photo), Questions (the answer) |
| `edit: anyone` and compare-and-set with a per-type merge | Lift (a day edited on two devices), Questions (pinning the day's question), every app's shared settings, the shell's app order |
| Blobs | Daily (two images a day each) |
| Planned local notifications | Daily (the moment), Questions (the evening reminder), Lift (rest is over) |
| Announcements of the partner's records | Daily, Questions; Photos keeps its own Activity |
| Badge and launcher line | all four |
| Deep links | notification taps for Daily and Questions; `pond://join/...` for invites |
| Content channel | Questions (packs) |
| Device tokens | the seal (who is asking), later push |
| Demo couple on an in-memory server | demo mode, every snapshot, every Linux test of every app |

---

## 1. Modules

### 1.1 Layout

One SwiftPM package, `ios/Pond`, replaces `ios/Packages/InstaDuckCore`. One package (not one per
mini app) because the app then depends on exactly one product, `xcodegen`'s `project.yml` never
changes when a mini app is added, and `swift test --package-path ios/Pond` on Linux is the one
command that tests everything pure.

```
ios/
  project.yml                 app target + hosted snapshot tests + UI smoke tests
  App/                        PondApp.swift (@main, about 40 lines), Assets.xcassets, fonts, PrivacyInfo
  SnapshotTests/              hosted unit tests: render every registered snapshot case to PNG
  UITests/                    XCUITest smoke walk (idle Mac, or one paid CI run if the owner adds it)
  Pond/                       THE package
    Package.swift
    Sources/
      PondKit/                pure   the platform: space, session, HTTP, store, records, blobs,
                                     notifications-as-values, shell state, demo/fake server
      PondTestKit/            pure   test helpers: TestCouple, MiniAppContract, golden schemas
                                     (no XCTest import: checks throw, so any test target can use them)
      PondUI/                 SwiftUI design system + SDK views (scaffold, switcher button, blob image)
      PondShell/              SwiftUI the shell: onboarding, launcher, settings, registry
      PhotosCore/  PhotosUI/         InstaDuck (was InstaDuckCore + ios/InstaDuck/Features)
      DailyCore/   DailyUI/          once-a-day photo
      QuestionsCore/ QuestionsUI/    daily question
      LiftCore/    LiftUI/           workout log
    Tests/
      PondKitTests/ PhotosCoreTests/ DailyCoreTests/ QuestionsCoreTests/ LiftCoreTests/
spec/sync-vectors.json        the sync contract as executable vectors (run by backend AND Swift fake)
backend/                      see section 4
docs/ARCHITECTURE.md  docs/MINI_APPS.md  docs/SYNC.md
```

`Package.swift` declares mini apps from one list, so adding one is one line (each `*Core` has a
`Resources` directory, which the scaffold creates):

```swift
// swift-tools-version: 5.9
import PackageDescription

let miniApps = [
    "Photos",
    "Daily",
    "Questions",
    "Lift",
]

var targets: [Target] = [
    .target(name: "PondKit"),
    .target(name: "PondTestKit", dependencies: ["PondKit"]),
    .testTarget(name: "PondKitTests", dependencies: ["PondKit", "PondTestKit"]),
]
var products: [Product] = [.library(name: "PondKit", targets: ["PondKit"])]
var dependencies: [Package.Dependency] = []

for name in miniApps {
    targets.append(.target(name: "\(name)Core", dependencies: ["PondKit"], resources: [.process("Resources")]))
    targets.append(.testTarget(name: "\(name)CoreTests", dependencies: [.target(name: "\(name)Core"), "PondTestKit"]))
}

// SwiftUI targets exist only where SwiftUI does. On Linux the manifest simply has no UI targets,
// so `swift build` and `swift test` cover every pure target and nothing else.
#if canImport(Darwin)
dependencies.append(.package(url: "https://github.com/kean/Nuke", from: "12.8.0"))
targets.append(.target(name: "PondUI", dependencies: ["PondKit", .product(name: "NukeUI", package: "Nuke")]))
for name in miniApps {
    targets.append(.target(name: "\(name)UI", dependencies: [.target(name: "\(name)Core"), "PondUI"]))
}
targets.append(.target(name: "PondShell",
                      dependencies: ["PondUI"] + miniApps.map { Target.Dependency.target(name: "\($0)UI") }))
products.append(.library(name: "PondShell", targets: ["PondShell"]))
#endif

let package = Package(name: "Pond", platforms: [.iOS(.v18), .macOS(.v15)],
                      products: products, dependencies: dependencies, targets: targets)
```

### 1.2 Dependency rules

```
App ──► PondShell ──► <X>UI ──► <X>Core ──► PondKit        (arrows are "may import")
                 └──► PondUI ──────────────► PondKit
```

- `PondKit` and every `*Core` import Foundation and Observation only. That is not a convention:
  they are the only targets that exist on Linux, so an `import SwiftUI` there breaks the Linux
  build the agents run on every change.
- A mini app never imports another mini app (`DailyCore` cannot see `PhotosCore`); SwiftPM
  refuses the import because the target does not declare the dependency. Anything two mini apps
  need moves down into `PondKit` or `PondUI`.
- `*UI` targets contain views and adapters to Apple frameworks (camera, haptics, image
  decoding) and no decisions. A view reads an `@Observable` model and calls its methods.
- `PondShell` is the only target that knows the list of mini apps.

### 1.3 What happens to `InstaDuckCore`

It is renamed to `PhotosCore` and loses everything that is about the space rather than about
photos. Mapping of the existing files (paths relative to
`ios/Packages/InstaDuckCore/Sources/InstaDuckCore/`):

| Today | Goes to | Notes |
|---|---|---|
| `Social/Session.swift` (`Invite`, `Session`) | `PondKit/Space/Invite.swift`, `Credential.swift` | `Session` becomes `Credential` (section 5) |
| `Social/Member.swift` (`MemberID`, `Member`, `Space`) | `PondKit/Space/` | `avatarKey` becomes `String?`; `PhotosCore` adds `var avatarPhoto: PhotoKey?` |
| `Model/Photo.swift`: `DayStamp` only | `PondKit/Time/DayStamp.swift` | `PhotoKey`, `Coordinate`, `Photo` stay in `PhotosCore` |
| `Support/SeededRandom.swift` | `PondKit/Support/` | the daily moment and question order use it |
| `Store/Store.swift`: `Store`, `Document`, `PendingJoin`, `.session`, `.space`, `.pendingJoin` | `PondKit/Store/` | |
| `Store/Store.swift`: `CachedManifest`, `StorySeen`, `StoryDeal`, `Settings` and their documents | `PhotosCore/Store+Photos.swift` | |
| `API/HTTPTransport.swift` | `PondKit/HTTP/` | unchanged |
| `API/APIClient.swift`: `space`, `updateSpace`, `updateMember`, `createSpace`, `SpacePatch`, `MemberPatch`, `SpaceDraft`, `CreatedSpace`, `APIError` | `PondKit/API/PondAPI.swift` | plus `enroll`, `devices`, `sync`, blobs |
| `API/APIClient.swift`: manifest, social, albums | `PhotosCore/API/PhotosAPI.swift` | same methods, same wire format |
| `API/HTTPAPIClient.swift` | split: `PondKit/HTTP/SpaceHTTP.swift` (root, auth header, `exchange`/`checked`/`decode`, `segment`) and `PhotosCore/API/HTTPPhotosAPI.swift` | |
| `App/AppEnvironment.swift` | `PondKit/Shell/PondEnvironment.swift` | `manifestMaxAge` moves to `PhotosModel` |
| `App/AppModel.swift` (846 lines) | **deleted**, split in two (below) | |
| `Social/SyncEngine.swift`, `SocialState.swift`, `SocialDelta.swift`, `PendingMutation.swift`, `Comment.swift` | `PhotosCore/Social/` | **unchanged** (section 3.9) |
| `Feed/`, `Library/`, `Stories/`, `Search/`, `Model/Manifest.swift`, `Support/ImageURL.swift` | `PhotosCore/` | unchanged |
| `Demo/DemoAPIClient.swift`, `DemoContent.swift` | `PhotosCore/Demo/` (`DemoPhotosAPI`); the made-up couple itself (`DemoContent.space`, `.session`, `.me`) moves to `PondKit/Demo/DemoCouple.swift` | |

The split of `AppModel`:

- **`PondKit/Session/SessionModel.swift`** takes everything that answers "which space, which
  person, is this phone still let in": `Phase` and `JoinError` (lines 10-26), `start`,
  `retryLaunch`, `join`, `invite(in:)`, `createSpace`, `choose`, `useAnotherSpace`,
  `returnToSpaceSetAside`, `switchMember`, `leaveSpace`, `stopUsingRejectedInvite`,
  `askAgainWhoIsHoldingThePhone`, `lookUp` (lines 94-299), the space refresh and the
  unauthorized / not-member handling out of `loadRemote` (lines 446-490), `me`, `partner`,
  `member(_:)`, `inviteCode`, `updateSpace`, `updateMe` (lines 713-742). New in it: device
  enrollment and the Keychain (section 5).
- **`PondKit/Shell/ShellModel.swift`** takes the lifecycle: `setActive` and the polling loop
  (lines 562-598) become the shell's heartbeat, which ticks the record engine and every enabled
  mini app.
- **`PhotosCore/PhotosModel.swift`** keeps the rest, about 450 lines: library and manifest
  loading with the ETag and the follow-up rule, `adopt`, the feed, stories, impressions, the
  visit, the social engine and its per-member "seats", likes/saves/comments/captions, activity,
  album add/remove/rescan. It conforms to `MiniAppModel`. Its `badge` is today's
  `unreadActivityCount`.

The 262 tests move with their subjects: `AppModelLaunchTests` and the joining half of
`AppModelTests` become `PondKitTests/SessionModelTests`; `AppModelRefreshTests`,
`AppModelSocialTests`, `AppModelRaceTests` become `PhotosCoreTests/PhotosModel*Tests` and build
their model through a `TestCouple` context; the engine, feed, library, story, search, social and
store tests move unchanged apart from the module name.

### 1.4 The app target shrinks to a shell

`ios/InstaDuck/` (5,542 lines) empties into the package:

| Today (`ios/InstaDuck/`) | Goes to |
|---|---|
| `App/InstaDuckApp.swift` | `ios/App/PondApp.swift`: builds `PondEnvironment` from Info.plist, shows `PondShell.ShellView`, forwards `scenePhase`, registers the background refresh task and the notification delegate |
| `App/AppConfig.swift` | `PondShell/PondEnvironment+Bundle.swift` |
| `App/RootView.swift` (`RootView`, `LaunchView`, `UnreachableView`) | `PondShell/ShellView.swift` |
| `Features/Onboarding/WelcomeView.swift`, `ChooseMemberView.swift` | `PondShell/Onboarding/` (reworded for Pond; the album link becomes optional) |
| `Features/Settings/SettingsView.swift` | split: `youSection`, `inviteSection`, `aboutSection` to `PondShell/Settings/`; `feedSection`, `albumsSection` and their helpers to `PhotosUI/PhotosSettings.swift` |
| `Features/Profile/EditProfileView.swift` | `PondShell/Settings/` (it edits the space and the member) |
| `App/MainTabView.swift`, `Router.swift`, `PostSource+Content.swift` | `PhotosUI/` as `PhotosRootView`, `PhotosRouter` |
| every other `Features/*` | `PhotosUI/` |
| `Design/Theme.swift`, `Styles.swift`, `Format.swift`, `Components/AvatarView.swift` | `PondUI/` |
| `Components/PhotoImage.swift`, `MediaCarousel.swift`, `PostGrid.swift`, `DemoPhotoView.swift`, `HeartBurst.swift` | `PhotosUI/` |
| `ios/InstaDuckUITests/` | `ios/UITests/` |

Views that today read `@Environment(AppModel.self)` (26 of them) read
`@Environment(PhotosModel.self)`; the handful of calls that were about the space
(`model.switchMember()`, `model.leaveSpace()`, `model.inviteCode`, `model.updateSpace`,
`model.updateMe` in `SettingsView`, `EditProfileView`, `ProfileView`, `PostCell`) go through
`@Environment(SessionModel.self)`.

Pond is its own app: bundle id `com.wesleyzhao.pond`, display name "Pond", its own
`testflight.json` entry, as already decided. It is a fresh install on both phones, so there is
no on-disk migration from the InstaDuck app to write or test: each phone answers "Who's holding
this phone?" once and is enrolled (section 5). The feed keeps the name InstaDuck inside Pond.

---

## 2. Mini-app contract

### 2.1 The pure half (`PondKit`), what an author implements in `<Name>Core`

```swift
public struct MiniAppID: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String          // ^[a-z][a-z0-9-]{1,23}$ ; "pond" is the shell's own
}

public struct MiniAppManifest: Hashable, Sendable {
    public let id: MiniAppID             // also the namespace of its records, files, links and notifications
    public let title: String             // "Deep End"
    public let symbol: String            // SF Symbol on the launcher tile
    public let tint: UInt32              // 0xRRGGBB
    public let blurb: String             // one line in Settings > Mini apps
}

/// The whole pure side of a mini app. An enum with static members; never instantiated.
public protocol MiniAppCore {
    associatedtype Model: MiniAppModel
    static var manifest: MiniAppManifest { get }
    /// Every record type the app stores. Drives the contract tests and the golden schema files.
    static var records: [any AnyRecordType.Type] { get }
    @MainActor static func makeModel(_ context: MiniAppContext) -> Model
    /// Fills a made-up couple's space with this app's data: demo mode, snapshots and tests share it.
    @MainActor static func seedDemo(_ couple: DemoCouple) async
}

/// The app's state while a member is signed in. One per session: created when the session opens
/// (so badges, the launcher line and notifications work for apps that were never opened) and
/// released when the member switches or the space is left. No state survives in statics.
@MainActor
public protocol MiniAppModel: AnyObject, Observable {
    /// Things waiting for this member. Shown on the launcher tile; the sum over the other apps
    /// is the dot on the switcher button.
    var badge: Int { get }
    /// One line under the title in the launcher ("Iris answered. Your turn.").
    var status: String? { get }
    /// Once, before anything else: load local state. No network.
    func start() async
    /// The app came on screen or left it.
    func setOnScreen(_ onScreen: Bool)
    /// The platform has just synced records; do whatever else is due (Photos checks its manifest).
    func refresh(_ reason: RefreshReason) async
    /// A notification tap or `pond://<id>/...`. Return false when the link means nothing here.
    func open(_ link: PondLink) -> Bool
    /// Local notifications this app wants pending, as of `now`. Called after every change.
    func plannedNotifications(now: Date) -> [PlannedNotification]
    /// What to tell the member about records another member wrote that this phone had not seen.
    func announcements(for arrivals: [Arrival]) -> [Announcement]
}
// Every requirement has a default (0, nil, no-op, false, []). A model that only stores and
// shows records implements none of them.

public enum RefreshReason: Sendable { case opened, tick, pulled, background }

public struct PondLink: Hashable, Codable, Sendable {      // pond://questions/day/2026-12-20
    public let app: MiniAppID
    public let path: [String]
    public let query: [String: String]
    public init(_ app: MiniAppID, _ path: String..., query: [String: String] = [:])
    public init?(url: URL)
    public var url: URL { get }
}

public struct PlannedNotification: Hashable, Sendable {
    public let key: String        // stable within the app ("moment.2026-12-21"); the platform prefixes the app id
    public let fireAt: Date
    public let title: String
    public let body: String
    public let link: PondLink?
}

public struct Announcement: Hashable, Sendable {
    public let key: String        // announced at most once per phone
    public let title: String
    public let body: String
    public let link: PondLink?
}

/// A record of this app that another member wrote and this phone had not seen in this revision.
public struct Arrival: Sendable {
    public let id: RecordID
    public let kind: RecordKind
    public let author: MemberID
    public let authorName: String
    public let isNew: Bool        // the first revision of this record this phone has seen
    public let isSealed: Bool     // a stub: the partner wrote something this member may not read yet
    public let isDeleted: Bool
    public func value<T: AnyRecordType>(_ type: T.Type) -> T?   // nil for another kind, a stub or a tombstone
}
```

What the platform hands a model. This is the only door to the outside world, which is what
makes a model constructible in any state by a test:

```swift
@MainActor
public final class MiniAppContext {
    public let app: MiniAppID
    public let people: People             // @Observable: me, partner, members (names, avatars)
    public let records: RecordSpace       // this app's records only (section 3)
    public let blobs: BlobStore           // images and other bytes (section 4.4)
    public let local: Store               // files private to this member, this app, this phone
    public let clock: PondClock           // now(), the space's home time zone, today as a DayStamp
    public let content: ContentClient     // JSON shipped from the server with a bundled fallback (4.6)
    public let backend: Backend           // .live(SpaceHTTP) or .demo(DemoCouple); only Photos uses it
    public let shell: ShellActions        // showSwitcher(), open(_: PondLink), refreshNow() async
}
```

An author cannot name another app's records, files or notification keys: the context is built
by the shell with the app's id baked in, and no API takes an app id.

### 2.2 The SwiftUI half (`PondUI`), implemented in `<Name>UI`

```swift
public protocol MiniApp {
    associatedtype Core: MiniAppCore
    associatedtype Root: View
    associatedtype Settings: View = EmptyView
    /// The app's whole UI. Owns its own navigation (stack, tabs, sheets).
    @MainActor @ViewBuilder static func root(_ model: Core.Model) -> Root
    /// A section pushed from Pond's Settings, under the app's icon and title.
    @MainActor @ViewBuilder static func settings(_ model: Core.Model) -> Settings
    /// Every state of every screen worth looking at. The hosted snapshot test renders all of them.
    @MainActor static var snapshots: [SnapshotCase<Core.Model>] { get }
}

public struct SnapshotCase<Model> {
    public init(_ name: String,
                arrange: @escaping @MainActor (DemoCouple) async -> Void = { _ in },
                @ViewBuilder view: @escaping @MainActor (Model) -> some View)
}
```

Registration is one line in the only file that knows all mini apps:

```swift
// PondShell/Registry.swift
public let miniApps: [any MiniApp.Type] = [
    PhotosApp.self,       // first = the default home
    DailyApp.self,
    QuestionsApp.self,
    LiftApp.self,
]
```

The shell checks at start that ids are unique and well formed (a precondition, so the first
snapshot run catches a mistake).

### 2.3 Lifetimes

| Thing | Lives | Why |
|---|---|---|
| `MiniAppModel` | from session open to session close, for every enabled app | badge, launcher line and notifications must work for apps not yet opened |
| the app's root view | from first open until session close, kept mounted while another app is on screen | this is "keeps each one's place": scroll offsets, navigation stacks and sheets are simply still there |
| records, outbox, blobs cache | on disk per member; survive relaunch | offline |
| `context.local` files | on disk per member and app | an app's own preferences (Lift's last viewed week) |

The existing `MainTabView` already keeps unselected tabs alive with
`.opacity(0).allowsHitTesting(false).accessibilityHidden(true)` inside a `ZStack`, building each
on first use. The shell does exactly that one level up, with mini apps instead of tabs.

### 2.4 The switcher

**Where the button lives.** At the leading edge of the top bar of every root screen of every
mini app: a 30-point circular Pond glyph with a small dot when another mini app has a badge.
Same place in every app, so it becomes muscle memory. Pushed screens show their back button
there instead; you switch from a root, as you leave any app from its home.

- New mini apps get it without doing anything by building their roots with
  `PondScaffold(title:) { ... }` from `PondUI`, which draws the top bar (button, title, trailing
  actions) in the house style.
- InstaDuck draws its own header (`FeedView.swift` line 199, the wordmark menu). It places
  `PondSwitcherButton()` to the left of the wordmark, and in the headers of its Search, Places
  and Profile roots.
- Hard to get wrong: `PondSwitcherButton` sets a SwiftUI preference. If a mini app's visible
  root does not set it, the shell overlays the button itself at the top-leading safe area, so a
  member can never be trapped, and the hosted snapshot test fails for that case with "root
  screen has no switcher button".

**What it opens.** A sheet (medium detent, expandable) titled with the couple's name and day
count: a two-column grid of large tiles, one per enabled mini app in the couple's order. A tile
shows the app's symbol on its tint, its title, its `status` line and its badge. The current app
is marked. Tapping a tile dismisses the sheet and cross-fades (0.25 s) to that app exactly where
it was left. Under the grid: "Edit" (reorder, turn off) and a gear (Settings). A soft haptic on
open and on switch.

**"Opens in the photo feed".** A cold launch always shows the first enabled mini app in the
couple's order, which is Photos by default, and Photos' own launch state is its Home feed: the
launch screen hands over to the feed exactly as today (`LaunchView` matches the launch screen).
Nothing of Pond is on screen except the small button. A warm return shows whatever was on
screen. A notification tap or a `pond://` link opens its target app instead.

**Enable, disable, reorder.** Stored in one shared record, so both phones agree:

```jsonc
// app "pond", kind "prefs", id "space", edit "anyone"
{ "order": ["photos", "daily", "questions", "lift"], "off": [], "homeTimeZone": "America/Los_Angeles" }
```

Ids this build does not know are kept in place (the partner may be on a newer build); apps
missing from `order` are appended. At least one app stays on. An app that is off has no model,
no pending notifications and no tile; its records keep syncing in raw form, so turning it back
on restores everything. The shell eats its own cooking here: preferences are a record type like
any other.

**Pure core.** All of this is `ShellModel` in `PondKit` (active app, slots, order, badges, link
routing, heartbeat), tested on Linux; `PondShell` only draws it.

```swift
@MainActor @Observable
public final class ShellModel {
    public let session: SessionModel
    public private(set) var slots: [MiniAppSlot]      // enabled apps in order; model + whether its view was built
    public private(set) var activeID: MiniAppID?
    public var isSwitcherShown = false
    public var badgeElsewhere: Int { get }
    public init(environment: PondEnvironment, apps: [any MiniAppCore.Type])
    public func start() async
    public func activate(_ id: MiniAppID)
    public func open(_ link: PondLink)
    public func setActive(_ active: Bool)             // scene phase: starts and stops the heartbeat
    public func setOrder(_ order: [MiniAppID], off: Set<MiniAppID>)
    public func backgroundRefresh() async             // BGAppRefreshTask body
}
```

---

## 3. Data and sync

### 3.1 Decision

**One generic replicated-records primitive for every new mini app; InstaDuck's manifest and
social endpoints stay as they are.** A hybrid, with a hard line: per-app tables and endpoints
exist only where the server must do work that is specific to the app (scraping Google Photos).
Everything else is records.

Rejected: per-mini-app tables and endpoints as the norm. Each new app would then need a
migration, routes, zod schemas, backend tests, a Swift API protocol, an HTTP client, a demo
fake and an outbox of its own: eight places to be wrong, and "other couples extend it" would
mean "other couples run database migrations". The existing social sync shows the cost: 221
lines of routes, 487 of tests, and `SyncEngine` + `SocialState` + `SocialDelta` +
`PendingMutation` on the client, for five kinds of row.

### 3.2 A record

```
(space, app, kind, id)  →  author, edit, seal, v, rev, seq, body, blobs, deleted, createdAt, updatedAt
```

| Field | Meaning | Set by |
|---|---|---|
| `app`, `kind`, `id` | which mini app, which collection, which record. `id` is chosen by the client (`^[A-Za-z0-9._:-]{1,96}$`), so creating is idempotent | client |
| `author` | the member who created it | server, from the device token |
| `edit` | `"author"` (only the author may change or delete it) or `"anyone"` (any member may) | client at creation; then fixed |
| `seal` | optional key. A record with a seal is readable by another member only while that member has a live record of the same `app`/`kind`/`seal` | client at creation; then fixed |
| `v` | version of the body's shape, as written | client |
| `rev` | 1, 2, 3 ... one per accepted change | server |
| `seq` | position in the space's change log | server |
| `body` | a JSON object, at most 64 KB. The server never looks inside | client |
| `blobs` | sha256 of every blob the body refers to, at most 8 | client |
| `deleted` | a tombstone; deletes are writes, so they sync | client |

Two policies cover every v1 need. Private-to-author records and per-field ACLs have no v1
customer and are not built.

### 3.3 The endpoint

`POST /v1/sync`, authenticated with a device token (section 5). One round trip sends the outbox
and pulls what changed, for all mini apps at once.

```jsonc
// request
{ "since": 1041,                  // cursor from the last reply; 0 = everything
  "limit": 500,
  "writes": [                     // at most 50, applied in order
    { "op": "5b1e6c0e-…",         // client UUID, one per write attempt: makes a retry recognisable
      "app": "questions", "kind": "answer", "id": "2026-12-20.6f0c…",
      "base": 0,                  // the rev this write was made from; 0 = I believe it does not exist
      "v": 1, "edit": "author", "seal": "2026-12-20",
      "blobs": [],
      "deleted": false,
      "body": { "day": "2026-12-20", "question": "q-014", "prompt": "…", "text": "…" } } ] }

// reply 200
{ "results": [                    // one per write, same order
    { "op": "5b1e6c0e-…", "status": "ok", "rev": 1 }
    // { "op": "…", "status": "conflict", "current": { …the record as this member may see it… } }
    // { "op": "…", "status": "rejected", "code": "forbidden" | "policy_changed" | "newer_version"
    //                                  | "blob_missing" | "invalid" | "too_large" | "quota", "message": "…" }
  ],
  "cursor": 1047, "more": false, "reset": false, "serverTime": 1797700001234,
  "records": [
    { "app": "questions", "kind": "answer", "id": "2026-12-20.9a41…", "author": "9a41…",
      "edit": "author", "seal": "2026-12-20", "v": 1, "rev": 1, "seq": 1046,
      "createdAt": 1797700000100, "updatedAt": 1797700000100, "deleted": false,
      "sealed": true },                                   // a stub: no body, no blobs
    { "app": "questions", "kind": "answer", "id": "2026-12-20.6f0c…", "author": "6f0c…",
      "edit": "author", "seal": "2026-12-20", "v": 1, "rev": 1, "seq": 1047,
      "createdAt": …, "updatedAt": …, "deleted": false,
      "sealed": false, "blobs": [], "body": { … } } ] }
```

A whole-request failure (401, 429, 5xx, transport) leaves the outbox as it was. A per-write
`rejected` never blocks the writes after it, which is the rule the existing engine already
follows ("one the server refuses outright is dropped so it cannot block the rest").

### 3.4 Server rules for one write

```
shape invalid, body over 64 KB           → rejected invalid / too_large
any blob in write.blobs not stored       → rejected blob_missing    (a record can never point at missing bytes)
row = the record at (space, app, kind, id)
no row                                   → insert, author = caller, rev 1 (base is not consulted)  → ok
row.op == write.op                       → nothing changes (a retry of a lost reply)     → ok, row.rev
row.edit == "author" && caller ≠ author  → rejected forbidden
write.edit ≠ row.edit || seal differs    → rejected policy_changed
write.v < row.v                          → rejected newer_version   (an old build may not overwrite a newer shape)
write.base ≠ row.rev                     → conflict, with the current record
otherwise                                → body, v, blobs, deleted replaced; rev + 1; new seq; op remembered → ok
```

- **Idempotency**: the client-chosen id makes creation idempotent, and `op` makes a repeated
  update a no-op that does not even move `seq`, so retries never look like news to the partner
  (the property `setReaction` already guarantees for likes).
- **Conflict rule**: compare-and-set on `rev`. The server never merges. On `conflict` the client
  asks the record's type to merge (`static func merge(mine:theirs:) -> Self?`); the default
  returns `mine` (last writer wins, made explicit by resending on the new revision), Lift's day
  log returns a field-by-field merge, and a type that returns `nil` gives up its write and takes
  the server's. That last one is "first writer wins", which is how the questions app pins the
  day's question and how a game will append moves, with no extra server feature.
- **Deletes**: `deleted: true` through the same path. Tombstones are kept (they are tiny) and
  are left out of a full pull (`since = 0`).

### 3.5 Exact cursors

The existing social sync draws `seq` from a global sequence, so a row can commit after a higher
`seq` has already been read; the app papers over that with a full pull at every cold start and
foreground. That does not scale to a year of workout logs. Records fix the cause: `seq` comes
from a per-space counter that is bumped inside the write's own transaction, which locks the
space row until commit. Within a space, commit order equals `seq` order, so "everything with
`seq > since`" never misses a row and incremental pulls are exact.

```sql
-- one write; $12 = base, $13 = op
with clock as (update spaces set seq = seq + 1 where id = $1 returning seq)
insert into records (space_id, app, kind, id, author, edit, seal, body, v, blobs, deleted,
                     rev, seq, op, created_at, updated_at)
select $1, $2, $3, $4, $5, $6, $7, $8::jsonb, $9, $10, $11, 1, clock.seq, $13, $14, $14 from clock
on conflict (space_id, app, kind, id) do update set
  body = excluded.body, v = excluded.v, blobs = excluded.blobs, deleted = excluded.deleted,
  rev = records.rev + 1, seq = excluded.seq, op = excluded.op, updated_at = excluded.updated_at
where records.rev = $12 and records.op <> excluded.op
  and (records.edit = 'anyone' or records.author = $5)
  and records.edit = excluded.edit and records.seal is not distinct from excluded.seal
  and records.v <= excluded.v
returning rev, seq;
```

No row returned means "not applied"; one follow-up read of the row classifies it by the table in
3.4. All writes of a request and the seal bumps (3.6) run in one `db.transaction([...])`, which
is the fixed-statement-list form Neon's HTTP driver supports (`src/db/db.ts`).

`reset: true` is the reply when `since` is ahead of the space's counter (the database was
restored): the client drops its copy of the server state, keeps its outbox and pulls from 0.
The current engine's "cursor went backwards" branch does the same.

Pages: ordered by `seq, app, kind, id`, at most `limit` rows and about 1 MB of bodies, never cut
between rows with the same `seq`; `more: true` means ask again with the new cursor.

### 3.6 The seal: server-enforced "not until you have posted yours"

Needed by Daily (the photo) and Questions (the answer). It is one generic rule, so neither app
has server code.

- Reading. For the caller `me`, a record is sealed when
  `seal is not null and author <> me and not exists (a live record with the same space, app,
  kind, seal and author = me)`. A sealed record is sent as a stub: who, when, `rev`, `sealed:
  true`; no `body`, no `blobs`. That is exactly what the UI needs to say "Iris answered at
  9:02. Answer to see hers", and it is all the phone ever holds.
- Unsealing. When the caller writes a record with a seal, the same transaction gives the other
  members' records under that seal a new `seq`:

  ```sql
  with clock as (update spaces set seq = seq + 1 where id = $1 returning seq)
  update records r set seq = clock.seq from clock
  where r.space_id = $1 and r.app = $2 and r.kind = $3 and r.seal = $4 and r.author <> $5;
  ```

  They therefore reappear in the delta of that very reply, now with bodies. No per-member
  visibility table, no second cursor. If the caller later deletes their record the same bump
  re-sends the partner's as a stub and the client drops the body.
- Blobs. A blob is fetched by its sha256, and a stub carries no hashes, so the partner's photo
  cannot be requested before the record is unsealed (section 4.4).
- What it does and does not stop. The server will not hand the content to a phone that has not
  posted, whatever the client code does. It trusts the device token for who is asking (section
  5 covers what that is worth). "Posted" means "a live record exists": a member who writes an
  empty answer with a modified client has, as far as the rule goes, answered. The honest app
  cannot produce one, and the partner sees it.

Author-only editing is implied for sealed types (the SDK fixes it), so a sealed record is never
the subject of a conflict with someone who cannot read it.

### 3.7 The client: `RecordEngine` and typed collections

The engine is `SyncEngine` generalised, with the same shape and the same guarantees: an actor,
one per signed-in member, state = what the server last said + an outbox, the view is always
"server with pending applied on top", persisted after every change, sync calls never overlap.

```swift
public actor RecordEngine {
    public nonisolated let snapshots: AsyncStream<RecordSnapshot>   // newest wins
    public init(me: MemberID, api: any PondAPI, store: Store, now: @escaping @Sendable () -> Date)
    public func write(_ write: PendingWrite) -> RecordSnapshot     // applied at once, queued, saved
    public func sync() async throws                                // one POST /v1/sync, repeated while `more`
    public func pullEverythingNext()
}

public struct RecordSnapshot: Sendable, Equatable {    // a value: what one member sees right now
    public func raw(app: MiniAppID, kind: RecordKind) -> [RawRecord]
    public var pendingCount: Int
}
```

Outcome handling, the existing outbox rule extended by one case:

| Outcome | Engine does |
|---|---|
| `ok` | drops the pending write; the record itself arrives in the same reply |
| `conflict` | decodes `current`, calls the type's `merge(mine:theirs:)`; non-nil and different from theirs → requeue on `current.rev` with a new `op`; `nil` or equal → drop mine |
| `rejected` | drops the write (its local effect disappears because the view is server + pending) and emits a `Rejection` the shell shows as a toast |
| transport, 5xx, 429, 401 | stays queued, tried again next sync (unchanged from `SyncEngine.flush`) |

Two pending writes to the same record collapse into the later one, keeping the earlier `base`
(the role `PendingMutation.Action.supersedes` plays today). A pending write that references
blobs is sent only after `BlobStore` has uploaded them. Persistence is JSON files through
`Store`, split so a like on one app does not rewrite a year of another: `records-<member>-<app>.json`,
`outbox-<member>.json`, and `records-<member>.json` holding the cursor, written last (a crash
in between only makes the next pull overlap, and applying a record twice is harmless).

What authors actually touch is typed:

```swift
public protocol AnyRecordType: Codable, Equatable, Sendable {
    static var kind: RecordKind { get }                 // "answer"; unique within the app
    static var version: Int { get }                     // bump when the encoded shape changes
    static var edit: EditRule { get }                   // .author or .anyone. No default: choose.
    static var samples: [Self] { get }                  // at least one: round-trip, golden schema, demo
    /// Bring a body written by an older build up to `version`. Default: unchanged.
    static func upgrade(_ body: JSONValue, from version: Int) throws -> JSONValue
    /// Both changed the same revision. Default: mine. `nil`: take theirs.
    static func merge(mine: Self, theirs: Self) -> Self?
    /// Every blob the body refers to. Default: none.
    var blobs: [BlobRef] { get }
}
/// Readable by the partner as soon as it syncs.
public protocol RecordType: AnyRecordType {}
/// The partner gets a stub until they have written their own for the same `sealKey`.
public protocol SealedRecordType: AnyRecordType { var sealKey: String { get } }
extension SealedRecordType { public static var edit: EditRule { .author } }

public struct Stored<Value>: Identifiable {
    public let id: RecordID
    public let author: MemberID
    public let createdAt: Date, updatedAt: Date
    public let isPending: Bool            // not confirmed by the server yet
    public let value: Value
}
public enum Sealable<Value> { case visible(Value), sealed }

@MainActor @Observable
public final class RecordSpace {          // one per mini app; reads are tracked by SwiftUI
    public func open<T: RecordType>(_ type: T.Type) -> Collection<T>
    public func sealed<T: SealedRecordType>(_ type: T.Type) -> SealedCollection<T>
    public var needsNewerBuild: Bool { get }   // some record here was written by a newer Pond
}

public struct Collection<T: RecordType> {
    public var all: [Stored<T>] { get }                        // live records, oldest first
    public subscript(id: RecordID) -> Stored<T>? { get }
    public func by(_ author: MemberID) -> [Stored<T>]
    @discardableResult public func put(_ value: T, id: RecordID = .new()) -> RecordID
    public func delete(_ id: RecordID)
}

public struct SealedCollection<T: SealedRecordType> {
    public var all: [Stored<Sealable<T>>] { get }
    public func mine(_ sealKey: String) -> Stored<T>?
    public func theirs(_ sealKey: String) -> [Stored<Sealable<T>>]
    public func put(_ value: T)             // id is "<sealKey>.<me>": one per member per key, by construction
    public func withdraw(_ sealKey: String)
}
```

The made-up couple that demo mode, snapshots and tests all use (`PondKit/Demo`); `TestCouple`
in `PondTestKit` is the same thing plus assertions that throw:

```swift
@MainActor public final class DemoCouple {
    public init(now: Date = DemoCouple.defaultDay)   // two phones on a FakePondServer, both enrolled
    public let me: DemoPhone, partner: DemoPhone
    public var now: Date                              // the clock both phones read
    public func sync() async                          // both phones, until no outbox has anything left
    public func clear<A: MiniAppCore>(_ app: A.Type) async
}
@MainActor public final class DemoPhone {
    public func context(for app: MiniAppID) -> MiniAppContext
    public func model<A: MiniAppCore>(_ app: A.Type) -> A.Model
    public func goOffline()
    public func goOnline()
}
```

Why this is hard to wire wrongly:

- `put` is synchronous on the main actor: the snapshot changes before it returns, so the screen
  reacts at once, and the write is on disk before the next line runs. There is no "remember to
  call sync", no completion to forget.
- A sealed type can only be read as `Sealable<T>`; the compiler makes the author handle
  `.sealed`. A sealed record's id is derived, so "two answers for one day" cannot be expressed.
- `edit` has no default and seals are a different protocol, so the policy is a visible decision
  in the type, made once, not an argument someone can pass differently at one call site.
- Blobs are uploaded before the record that names them, by the engine, and the server refuses a
  record whose blobs are missing.
- Time comes from `context.clock`, so tests and snapshots control it.

### 3.8 Schema evolution with one phone on an older build

The server never interprets a body, so it never blocks a change. The rules live in the SDK and
are enforced by tests rather than by remembering:

1. **Additive changes** (a new optional field) keep `version`. Old builds ignore the field.
   To stop an old build from erasing it, the engine keeps the raw body and re-emits unknown
   keys when it rewrites a record: `put` encodes the typed value and overlays it on the stored
   JSON object.
2. **Shape changes** bump `version` and implement `upgrade(_:from:)`. Bodies are upgraded when
   read, and rewritten only when next edited.
3. **A record with `v` above this build's `version`** is never passed to `upgrade`. If it still
   decodes it is shown read-only; if not it is counted in `needsNewerBuild`, and the shell
   shows one "Update Pond to see everything" row. Either way this build will not write over it,
   and the server refuses with `newer_version` if a buggy build tries.
4. **A change of meaning** gets a new `kind`. Old kinds are never repurposed.
5. **Golden schemas**: `MiniAppContract` (in `PondTestKit`) encodes every type's `samples` and
   compares with `Tests/<X>CoreTests/Schemas/<kind>.v<version>.json`. Changing the encoded
   shape without bumping `version` fails on Linux; the golden files of old versions stay
   forever and must still decode through `upgrade`. This is the whole compatibility test suite,
   and a new mini app gets it by listing its types.
6. **A floor**: `GET /v1/space` gains `"minBuild": <int>` (an environment variable, 0 by
   default). A build below it shows "Update Pond" instead of syncing. Insurance for a mistake
   the rules above did not prevent; it costs one line.

Unknown `app` or `kind` values (the partner uses a mini app this build does not have) are stored
raw and ignored. Nothing is lost when the build that knows them arrives.

### 3.9 What happens to the existing likes/comments/captions sync

**Left alone.** `SyncEngine`, `SocialState`, `SocialDelta`, `PendingMutation`, the `/v1/social`,
`/v1/likes`, `/v1/saves`, `/v1/comments`, `/v1/captions` routes and the `reactions`, `comments`,
`captions` tables move into the Photos module unchanged. Pond's database is new, so nothing
forces this; the reasons are cost and risk. They are correct and heavily tested (487 lines of
backend tests, state, engine and fuzz tests in Swift, a live two-phone test), saves are private
to their member (a visibility records do not have and no other v1 app needs), and rewriting
them is two or three days that change nothing a person can see. New features that look similar
(a comment under a daily photo, a reply to an answer) are records from the start. Moving the
old social data onto records is possible later (a like is an author-edited record, a caption an
`anyone` record with a time-based `merge`) and is deliberately not in the plan. The cost of
this choice is stated plainly: Photos runs a second, older sync beside the platform's until
someone decides it is worth unifying.

---

## 4. Backend

### 4.1 Module layout

```
backend/
  api/index.ts                 unchanged: the one Vercel function
  public/content/<app>/*.json  static JSON a mini app ships without a build (4.6)
  src/
    app.ts                     buildApp: error shape, admin routes, mounts platform then photos
    deps.ts                    Deps gains `blobs: BlobBackend`
    db/                        db.ts, neon.ts, pglite.ts, migrate.ts, schema.sql
    platform/
      auth.ts                  (from src/auth.ts) invites AND device tokens → Caller
      http.ts                  (from src/http.ts) errors, zod helpers, limitPerHour
      spaces.ts, routes/spaces.ts   (moved) plus minBuild in GET /v1/space
      devices.ts               POST/GET/DELETE /v1/devices
      sync.ts                  POST /v1/sync: writes, seal bumps, deltas, stubs
      blobs.ts                 POST /v1/blobs, PUT/GET /v1/blobs/:sha256, BlobBackend, postgresBlobs
    photos/                    the only mini app with server code
      google/  manifest/  routes/manifest.ts  routes/social.ts  preview.ts     (all moved, unchanged)
  test/
    sync.test.ts  seal.test.ts  devices.test.ts  blobs.test.ts  vectors.test.ts  migrate.test.ts
    (existing tests move beside their subjects' new paths, unchanged)
```

Routing stays one Hono app behind one function and one rewrite (`vercel.json`). No `/v2`: the
new routes are additions beside the existing ones. The project is `pond-api`
(`pond-api.vercel.app`), which builds when `backend/` changes; `POST /admin/migrate` follows
every deploy as today.

### 4.2 Schema and migrations

Keep the one idempotent `schema.sql` run by `POST /admin/migrate`. With records, a new mini app
changes no schema, so migrations become rare events owned by the platform, and "additive,
idempotent, run on every deploy" is enough machinery. Rejected: numbered migration files with a
bookkeeping table. They earn their keep when schema changes are frequent and destructive; this
design's point is that they are neither.

Rules, enforced by `test/migrate.test.ts`: statements are `create ... if not exists` or
`alter table ... add column if not exists`; nothing is dropped or renamed in place; the test
applies a frozen copy of the schema deployed today (`test/fixtures/schema-2026-12-20.sql`),
then the current file twice, then runs a smoke of old and new routes.

Additions:

```sql
alter table spaces add column if not exists seq bigint not null default 0;

create table if not exists devices (
  id uuid primary key,
  space_id uuid not null references spaces (id) on delete cascade,
  member_id uuid not null references members (id) on delete cascade,
  secret_hash text not null,
  name text not null,
  platform text not null,
  build int not null default 0,
  push_token text,
  created_at bigint not null,
  seen_at bigint not null,
  revoked_at bigint
);
create index if not exists devices_by_space on devices (space_id);

create table if not exists records (
  space_id uuid not null references spaces (id) on delete cascade,
  app text not null,
  kind text not null,
  id text not null,
  author uuid not null references members (id) on delete cascade,
  edit text not null check (edit in ('author', 'anyone')),
  seal text,
  body jsonb not null,
  v int not null,
  blobs text[] not null default '{}',
  deleted boolean not null default false,
  rev int not null,
  seq bigint not null,
  op uuid not null,
  created_at bigint not null,
  updated_at bigint not null,
  primary key (space_id, app, kind, id)
);
create index if not exists records_by_seq on records (space_id, seq);
create index if not exists records_by_seal on records (space_id, app, kind, seal, author) where seal is not null;

create table if not exists blobs (
  space_id uuid not null references spaces (id) on delete cascade,
  sha256 text not null,
  type text not null,
  size int not null,
  data bytea,               -- null once the bytes live in object storage
  location text,            -- the object key when data is null
  created_by uuid not null references members (id) on delete cascade,
  created_at bigint not null,
  primary key (space_id, sha256)
);
```

### 4.3 Reading the delta

```sql
select r.app, r.kind, r.id, r.author, r.edit, r.seal, r.v, r.rev, r.seq, r.deleted,
       r.created_at, r.updated_at, s.sealed,
       case when s.sealed then null else r.body end  as body,
       case when s.sealed then null else r.blobs end as blobs
from records r
cross join lateral (
  select r.seal is not null and r.author <> $2 and not exists (
    select 1 from records m
    where m.space_id = r.space_id and m.app = r.app and m.kind = r.kind
      and m.seal = r.seal and m.author = $2 and not m.deleted) as sealed) s
where r.space_id = $1 and r.seq > $3 and not (r.deleted and $3 = 0)
order by r.seq, r.app, r.kind, r.id
limit $4;
```

The seal is decided in SQL from the caller's member id, in one statement, so there is no code
path that has the body in hand and forgets to strip it.

### 4.4 Media: upload, storage, serving

Constraints: Vercel Blob is paused on this account; free tiers only; a function request body is
limited to 4.5 MB; the database is 0.5 GB; two users on day one.

**Decision: bytes in Postgres on day one, behind an upload-ticket protocol that lets the server
move them to object storage later without a new app build.**

```
POST /v1/blobs            { "sha256": "<hex>", "size": 213044, "type": "image/jpeg" }
   → { "status": "stored" }                                       already there: nothing to send
   → { "status": "upload", "method": "PUT",
       "url": "https://pond-api.vercel.app/v1/blobs/<hex>",       today: this API. Later: a presigned object-store URL.
       "headers": { "content-type": "image/jpeg" } }
PUT  /v1/blobs/:sha256    raw bytes. The server checks size ≤ 1 MB, type in an allowlist, and that
                          sha256(bytes) is the path. 201, or 200 if it was already stored.
GET  /v1/blobs/:sha256    the bytes. Cache-Control: private, max-age=31536000, immutable.
                          Later: 302 to a presigned URL when the bytes live in object storage.
```

- The client always asks for a ticket and follows it, adding its own `Authorization` only when
  the URL is on the API's origin. Day one and "later" are the same client code.
- Content addressing gives idempotent uploads (a retry is "stored"), free deduplication, and a
  cache that never needs invalidating: the phone keeps every blob on disk, keyed by hash, and
  the image it just took is put in that cache before the upload starts, so its own photo shows
  offline.
- Access: a device token of the space plus knowledge of the hash. Hashes of a sealed record are
  not sent (3.6).
- Sizes: the app resizes to 1440 px on the long edge and encodes JPEG at 0.75, about 200 to
  300 KB. The daily photo is two images per person per day, so about 1 MB a day for the couple:
  roughly a year of headroom in 0.5 GB next to everything else. `GET /v1/space` reports
  `"storage": { "blobBytes": n, "limit": 314572800 }`; a space is refused new blobs at 300 MB
  (`quota`), and Settings shows usage from 70%.
- Driver detail: bytes cross to Postgres as base64 text (`decode($1, 'base64')`,
  `encode(data, 'base64')`), which behaves the same on Neon's HTTP driver and on PGlite.
- Housekeeping: `POST /admin/blobs/sweep` deletes blobs older than a week that no live record
  lists in `blobs`. This is why `blobs` is a column and not buried in the body.

**The path to scale** is `BlobBackend` (`has`, `put`, `get` or `presign`). The second
implementation is any S3-compatible store. Neon now documents S3-style Object Storage with 5 GB
per project on the free plan and presigned URLs, which would keep everything in one account;
it is offered in four regions (us-east-1, us-east-2, eu-central-1, ap-southeast-1) and the
`instaduck` database was created in a US West region, so it is **not assumed**: checking
whether this project can use it is a later task, and Cloudflare R2 (10 GB free) is the
alternative if the owner is willing to create an account. Switching is an environment variable
plus a copy script; phones notice nothing.

Rejected: base64 images inside record bodies (they would ride along in every sync, cannot be
cached separately and blow the body limit); Vercel Blob (paused); requiring an object store on
day one (owner clicks, a new account, and nothing two users need).

### 4.5 Rate limiting

`limitPerHour` (`src/http.ts`) stays the mechanism, with these buckets:

| Bucket | Budget per hour | Charged |
|---|---|---|
| `writes:<space>` (shared with likes and comments, as today) | 3,000 | 1 per record write + 1 per KB of body |
| `blobs:<space>` | 120 | 1 per upload ticket that answers `upload` |
| `enroll:<space>` | 20 | 1 per `POST /v1/devices` |
| existing space-creation, album and refresh buckets | unchanged | |

Plus standing caps per space: 300 MB of blobs, 20,000 live records, 25 MB of record bodies
(checked with one aggregate when a sync carries writes; a few thousand small rows). Reads are
not counted, as `GET /v1/social` is not today. Space creation is public, so every cap is per
space and creation itself stays at 5 an hour per address and 30 overall.

### 4.6 Content a mini app ships from the server

`backend/public/content/<app>/<name>.json` is served statically by Vercel (files in `public/`
win over the catch-all rewrite, as `robots.txt` already does), with an ETag, without auth.
`context.content.json(name, bundled:)` returns the cached or bundled copy at once and refreshes
in the background. Customer: question packs, so new questions reach both phones with a deploy
and no TestFlight build. It is 30 lines of client and zero lines of server code.

### 4.7 What a new mini app adds on the server

**Nothing.** No route, no table, no schema file, no test. Optionally one JSON file under
`public/content/<id>/`. A mini app that genuinely needs server work (as Photos needs the
scraper) adds a directory `src/<app>/` with a `register<App>Routes(app, deps)` and its own
tables, mounted in `app.ts`; `context.backend` gives it authorized HTTP. That is the exception,
it is documented as such, and none of the three new v1 apps needs it.

---

## 5. Identity and security

### 5.1 Now

1. **Device tokens.** Today any request names its member in an `X-Member` header that nothing
   proves. A seal enforced against a header the client fills in is not much of a seal, and push
   will need a row per device anyway, so devices arrive now.
   ```
   POST   /v1/devices     auth: invite.  { "member": "<uuid>", "name": "Theo's iPhone", "platform": "ios", "build": 12 }
                          → 201 { "device": { "id", "member", "name", "createdAt" }, "token": "<spaceId>.<deviceId>.<secret>" }
   GET    /v1/devices     auth: device.  → { "devices": [{ "id", "member", "name", "build", "createdAt", "seenAt", "current" }] }
   DELETE /v1/devices/:id auth: device.  → 204   (either member may remove any device of the space)
   PATCH  /v1/devices/me  auth: device.  { "build": 13, "pushToken": "…" }
   ```
   The server stores `sha256(secret)` and compares in constant time, as it does for invites.
   `spaceAuth` learns the three-part token and yields `Caller { spaceId, memberId, deviceId }`.
   End state, reached before the first TestFlight build: **every member route requires a device
   token and `X-Member` no longer exists.** The invite alone opens exactly three things:
   `GET /v1/space`, `POST /v1/devices` and (with no credential at all) `POST /v1/spaces`. During
   the build-out the old routes accept either form for a few pull requests so that each one is
   green on its own (pull request 3 adds devices, 4 moves the client, 12 deletes the header
   form); since no shipped build ever used the header against `pond-api`, deleting it breaks
   nobody.
2. **The invite becomes an enrollment code.** It still opens `GET /v1/space` (to ask who is
   holding the phone) and `POST /v1/devices`, and nothing new. Rotating a leaked invite
   (`POST /admin/spaces/:id/invite`) no longer signs the phones out.
3. **Enrollment is visible.** Enrolling writes a record (`pond` / `event`, body
   `{ "type": "device_joined", "name": … }`) authored by the claimed member. The shell
   announces it on the other phones ("A new device joined as Theo: iPhone") and lists devices
   in Settings with a Remove button. Anyone holding the invite can still claim either seat, as
   today; the difference is that it can no longer be done quietly. For two people who share a
   home that is the right amount of security for no effort.
4. **Secrets in the Keychain.** `SecretStore` (protocol in `PondKit`): `KeychainSecretStore`
   (`#if canImport(Security)`, `kSecAttrAccessibleAfterFirstUnlock` so background refresh can
   read it) on device, `FileSecretStore` in tests and on Linux. It holds the invite (the
   Profile screen still shows it to share) and the device token. The `session` document that
   keeps the invite in a plain JSON file today (`Store.Document.session`) is deleted from the
   code; Pond is a fresh install, so there is nothing to migrate.
5. **Near-zero owner effort.** The owner's build carries the invite, injected at build time
   from a file kept off git (as already set up), so each phone shows "Who's holding this
   phone?" once: one tap, which enrolls the device. On a 401 for a device token the app
   re-enrolls once with its invite; if the invite is refused too, the existing "invite stopped
   working" flow takes over.
6. **Other couples** use what exists: "Start a space" on the welcome screen
   (`POST /v1/spaces`, public, rate limited), now with the album link optional (Photos shows
   "Add a shared album" as its empty state), and the invite shared through the share sheet as
   `pond://join/<invite>` (a custom URL scheme needs no domain and no owner clicks). A build
   without an injected invite (the build setting is renamed `POND_INVITE`, was
   `INSTADUCK_INVITE`, and stays empty in git) opens on the welcome screen, which is what any
   other couple's install does. Developers who fork set `POND_API_URL` and deploy `backend/` to their own free Vercel + Neon;
   `docs/MINI_APPS.md` says how.

### 5.2 Later (designed for, not built)

- **Seat lock**: a space setting under which a new device for a seat that already has one must
  be approved from an existing device of that seat. One column and one screen when wanted.
- **Sign in with Apple** to bind a seat to a person; device rows gain an `apple_sub`.
- **Invite hygiene**: one-time or expiring invites once builds no longer carry one.
- **Universal links** (need a domain and an association file).
- **End-to-end encryption** of record bodies. The server already treats bodies as opaque, which
  is the property that makes it possible; key exchange between two phones is its own project.

---

## 6. Notifications

Mini apps never touch `UNUserNotificationCenter`. They return values from pure code; the
platform does the rest. So every notification decision is a Linux unit test.

### 6.1 The daily moment, same instant on both phones, no server

Both phones compute it. The shared record `daily` / `settings` holds a random `seed` (created
by whichever phone opens Daily first; the type's `merge` returns `nil`, so both converge on the
first one written) and a window. In pure Swift:

```
moment(day) = start of `day` in the space's home time zone
            + windowStart + (SplitMix64(seed ^ fnv1a(day)) mod (windowEnd - windowStart)) minutes
```

`DailyModel.plannedNotifications(now:)` returns the moments of the next 14 days as absolute
instants. Both phones hold the same seed, so both fire at the same instant wherever each phone
is, offline included. The home time zone is in `pond`/`prefs`, set by the first phone and
editable. The time is knowable by reading the record, which nobody will do; a server-chosen
time would need a push server, which is what does not exist.

### 6.2 Scheduling

`NotificationPlanner` (pure) takes every app's planned notifications, prefixes keys with the app
id, keeps the 48 soonest (iOS allows 64 pending per app), and diffs against what is pending to
produce add and remove commands. `PondShell` owns the thin adapter to
`UNUserNotificationCenter`. The plan is recomputed after every record change, on foreground, on
background refresh and on a time-zone or clock change, so "today's question is waiting" at
20:00 disappears the moment the member answers. Permission is requested by the shell, once, the
first time the member opens a mini app that has something planned, after a one-screen
explanation; a mini app cannot ask.

Also served by the same hook: Lift's "rest is over" when the app is in the background.

### 6.3 "Your partner answered / posted" without push

Three layers, all from `announcements(for:)`:

1. **App open**: the heartbeat syncs every 20 s (today's `pollInterval`). New records from the
   partner become an in-app banner, unless that mini app is on screen, and move badges.
2. **App closed**: `BGAppRefreshTask` (`UIBackgroundModes: fetch`, no entitlement, no owner
   clicks). When iOS grants time, `ShellModel.backgroundRefresh()` opens the session without
   views, syncs once, turns arrivals into immediate local notifications, replans, and asks for
   the next slot. iOS decides when; for an app opened daily that is typically a few times a
   day. A persisted `announcedThrough` cursor makes each arrival announce once.
3. **The moment and the reminders themselves** bring people into the app, where layer 1 takes
   over. For a daily ritual this is acceptable on day one: the nudge to post is exact, the news
   that the partner posted may lag.

### 6.4 The APNs path later

1. The owner creates one APNs key (the single click in the Apple developer site) and gives it to
   Vercel as three environment variables.
2. A build adds the push entitlement and sends its token with `PATCH /v1/devices/me` (the column
   exists from day one).
3. A write may carry `"notify": { "title", "body", "link" }`, composed by the writer's model
   from the same `Announcement` it already produces. After committing, the sync handler sends it
   to the other members' devices through `Deps.background` (`waitUntil`). No per-app server
   code, no cron (Hobby cron runs once a day, useless for this), and the copy never contains
   sealed content because the model that wrote it decides the words.
4. The daily moment stays local even then: it is exact and works offline.

Not in v1 because the key does not exist and because adding an entitlement to the unsigned
archive + cloud-signing flow (`decisions.tsv`, 2026-12-20T04:48Z) is a risk better taken alone.

---

## 7. The mini apps

### 7.0 Photos (`photos`, "InstaDuck"), the mini app that already exists

Unchanged in behaviour. `Photos: MiniAppCore` wraps `PhotosModel`; `PhotosApp: MiniApp` returns
today's tab view as its root and the feed and album sections of today's settings as its settings.
`badge` is the unread activity count, `status` is "3 new photos" or the newest activity, and
`refresh(.tick)` runs the social sync and, when due, the manifest check that `loadRemote` runs
today. It is the one mini app that uses `context.backend` (manifest, social, albums) and stores
no records. A second photo source later (Apple Photos) is a second producer of `Manifest`
entries inside `PhotosCore`: the feed, stories and search are built from a manifest and do not
care where it came from. Photos picked on one phone would reach the other as blobs, with their
sha256 as the photo key, so likes and comments attach exactly as they do to Google's keys.

### 7.1 Daily photo (`daily`, "Daily Duck")

Once a day, at the shared moment, both phones buzz. The app opens on the camera: back photo,
then front (both at once where `AVCaptureMultiCamSession` is supported, one after the other
elsewhere, "choose a photo" as the last resort). You see your own post immediately and a
blurred card "Iris posted 4 min late. Post yours to see it" for the partner's until yours
exists; then both, as a tappable picture-in-picture pair, with emoji reactions and comments. A
day runs from its moment to the next one. History is a calendar grid of pairs. `status`: "Time
for today's photo" / "Iris posted. Your turn." / "Both in. 12-day streak." `badge`: 1 while
today's is missing after the moment.

```swift
struct DailySettings: RecordType {                 // kind "settings", id "settings", edit .anyone, merge → nil on create
    var seed: UInt64
    var windowStart: Int, windowEnd: Int           // minutes after midnight, home time zone (540 ... 1320)
    var startDay: DayStamp
}
struct DailyPost: SealedRecordType {               // kind "post", id "<day>.<me>", sealKey = day
    var day: DayStamp
    var takenAt: Date
    var lateBy: Int                                // seconds after the moment
    var back: BlobRef, front: BlobRef?             // { sha256, type, size, w, h }
    var caption: String?
    var retakes: Int
    var blobs: [BlobRef] { [back] + (front.map { [$0] } ?? []) }
}
struct DailyReaction: RecordType {                 // kind "reaction", id "<postID>.<me>", edit .author
    var post: RecordID; var emoji: String
}
struct DailyComment: RecordType {                  // kind "comment", id uuid, edit .author
    var post: RecordID; var text: String
}
```

Pure: `DailyClock` (moment of a day, current open day, lateness), `DailyModel` (today's state
machine: before moment / waiting for me / posted, sealed / both; history; streak),
notifications. UI-only: `CameraView` behind a `CapturePair` callback that hands two `Data` to
`model.post(back:front:)`; snapshots use a fake that returns bundled images.

### 7.2 Questions (`questions`, "Deep End")

One question a day. Each writes an answer alone; the screen shows "Iris has answered" (a
stub) but never her words until yours is in, then both side by side with room for a reply.
History is a scrolling journal by day; packs (Everyday, Memories, Dreams, Us at Home, Deep
Water, Just for Fun) can be switched on and off. All question text is written for Pond.
`status`: "Today's question is waiting" / "Iris answered. Your turn." / "You both answered."

```swift
struct QuestionsSettings: RecordType {             // kind "settings", id "settings", edit .anyone
    var packs: [String]                            // enabled pack ids
    var remindAt: Int                              // minutes after midnight, default 20:00
    var seed: UInt64
}
struct QuestionOfDay: RecordType {                 // kind "day", id "<day>", edit .anyone, merge → nil
    var day: DayStamp; var question: String; var pack: String
    var prompt: String                             // the text as asked, so history survives pack edits
    var style: Style                               // .text, .choice([String]), .scale(1...5)
}
struct Answer: SealedRecordType {                  // kind "answer", id "<day>.<me>", sealKey = day
    var day: DayStamp; var question: String
    var text: String?; var choice: Int?
}
struct Reply: RecordType {                         // kind "reply", id uuid, edit .author
    var day: DayStamp; var text: String
}
```

The day's question is pinned by a record so two phones with different pack versions cannot
disagree: whoever opens the day first writes `QuestionOfDay` (picked by `QuestionPicker`, a pure
function of settings, seed, catalog and what was already asked); the other phone's attempt
conflicts and `merge` returns `nil`, so it adopts the first. The catalog is
`QuestionsCore/Resources/packs.json`, refreshed from `public/content/questions/packs.json`.

### 7.3 Workout log (`lift`, "Lift")

A native port of `workout-web-app`: the 16-week, three-day program in its full and scaled
variants, per-set logging, the set/rest timer, last week's sets beside this week's, suggested
weights from maxes, the day's earlier sets and last time. Each member has their own log and can
open the partner's read-only ("Iris: week 3, day 2 done yesterday, 31 sets").

```swift
struct LiftSettings: RecordType {                  // kind "settings", id "<me>", edit .author
    var variant: Variant                           // .full, .scaled
    var maxes: [String: Double]                    // squat, bench, clean, deadlift, cleanpull
    var bodyweight: Double?; var round: Double; var unit: String; var rest: Int
    var renames: [String: String]                  // the scaled side's exercise renames
}
struct LiftDay: RecordType {                       // kind "day", id "<me>.w<week>d<day>", edit .author
    var date: DayStamp?; var note: String
    var ex: [String: ExerciseLog]                  // "p0"... planned, "a<id>" added
    var add: [AddedExercise]
    var log: [TimerEntry]                          // set and rest intervals
    static func merge(mine: LiftDay, theirs: LiftDay) -> LiftDay?   // the port of mergeDay()
}
struct ExerciseLog: Codable { var note: String; var c: Int; var done: Bool; var nm: String?; var sets: [SetLog] }
struct SetLog: Codable { var id: String; var pi: Int?; var w: String; var r: String; var done: Bool; var note: String }
```

The record body is the web app's day document field for field (a real day is about 13 KB, hence
the 64 KB body limit), which makes three things cheap: the importer, the merge and the golden
tests.

- **Program**: `LiftCore/Resources/program.full.json` and `program.scaled.json`, exported once
  from the page's embedded `#prog` JSON and its scaling function `for<Name>()` by a node script kept in
  `tools/lift/`. The scaled variant is exported, not re-derived in Swift: the derivation is
  thirty lines of regular expressions whose faithful port would be all risk and no value.
- **Logic** (pure): `Targets` (`target`, `maxFor`, `bwPct`, `roundW`), `Suggest` (`daySuggest`,
  `lastW`, `suggestW`), `LastTime`, `LiftTimer` (idle / set / rest; local, not synced),
  `LiftDay.merge`. Each is checked against **golden outputs produced by the original
  JavaScript**: `tools/lift/golden.mjs` loads the page in jsdom (as `tests/client.mjs` already
  does), runs the functions over `tests/fixtures/sample-days.json` and the program, and writes
  expected JSON that the Swift tests must reproduce.
- **Import**: Lift's settings offer "Bring in my Sprint Lift Log": the member types the
  passphrase they already know, picks which side is theirs, and `LegacyImporter` (pure, tested
  on the fixtures) reads `GET /api/docs?p=w|e` and writes `LiftDay` / `LiftSettings` records.
  The web app is left running and untouched; there is no two-way bridge.
- **Sync** is the platform's. The page's hand-rolled dirty list, batching, retry and `hist`
  backup table are not ported: the outbox, compare-and-set and the engine's raw-body retention
  replace them.

### 7.4 Games later

A turn-based game is records: `match` (`edit .anyone`, `merge → nil`, so a stale move is
refused and the loser replays on the new state) or an append-only `move` with id
`<match>.<n>` (first writer wins); hidden hands are a sealed type; "your turn" is `badge` and
an `Announcement`. No platform change is needed, which is the test this design was held to.

---

## 8. Extension guide in brief

A shared grocery list, end to end. No backend change.

**Step 1. Scaffold.** `scripts/new_miniapp.sh Groceries` adds `"Groceries",` to the list in
`ios/Pond/Package.swift` and `GroceriesApp.self,` to `PondShell/Registry.swift`, and creates the
four directories below from a template that already compiles and passes its tests.

**Step 2. Core** (`ios/Pond/Sources/GroceriesCore/Groceries.swift`), pure Swift:

```swift
import Foundation
import Observation
import PondKit

public struct GroceryItem: RecordType {
    public static let kind: RecordKind = "item"
    public static let version = 1
    public static let edit: EditRule = .anyone             // either of us may tick it off
    public static let samples = [GroceryItem(name: "Oat milk", done: false)]
    public var name: String
    public var done: Bool
}

public enum Groceries: MiniAppCore {
    public static let manifest = MiniAppManifest(
        id: "groceries", title: "Groceries", symbol: "cart.fill", tint: 0x34A853,
        blurb: "One list for the two of you")
    public static let records: [any AnyRecordType.Type] = [GroceryItem.self]
    public static func makeModel(_ context: MiniAppContext) -> GroceriesModel { GroceriesModel(context) }
    public static func seedDemo(_ couple: DemoCouple) async {
        let list = couple.partner.context(for: manifest.id).records.open(GroceryItem.self)
        list.put(GroceryItem(name: "Oat milk", done: false))
        list.put(GroceryItem(name: "Lemons", done: true))
        await couple.sync()
    }
}

@MainActor @Observable
public final class GroceriesModel: MiniAppModel {
    private let items: Collection<GroceryItem>
    private let me: MemberID

    public init(_ context: MiniAppContext) {
        items = context.records.open(GroceryItem.self)
        me = context.people.me.id
    }

    public var toBuy: [Stored<GroceryItem>] { items.all.filter { !$0.value.done } }
    public var bought: [Stored<GroceryItem>] { items.all.filter { $0.value.done } }
    public var badge: Int { toBuy.filter { $0.author != me }.count }
    public var status: String? { toBuy.isEmpty ? "Nothing to buy" : "\(toBuy.count) to buy" }

    public func add(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        items.put(GroceryItem(name: name, done: false))
    }
    public func toggle(_ item: Stored<GroceryItem>) {
        var value = item.value
        value.done.toggle()
        items.put(value, id: item.id)
    }
    public func remove(_ item: Stored<GroceryItem>) { items.delete(item.id) }

    public func announcements(for arrivals: [Arrival]) -> [Announcement] {
        arrivals.compactMap { arrival in
            guard arrival.isNew, let item = arrival.value(GroceryItem.self) else { return nil }
            return Announcement(key: arrival.id.rawValue, title: "Groceries",
                                body: "\(arrival.authorName) added \(item.name)",
                                link: PondLink("groceries"))
        }
    }
}
```

That is the whole feature: offline writes, sync, conflict handling, the partner's badge, the
launcher line and a notification when the partner adds something.

**Step 3. UI** (`Sources/GroceriesUI/GroceriesApp.swift`):

```swift
import GroceriesCore
import PondUI
import SwiftUI

public enum GroceriesApp: MiniApp {
    public typealias Core = Groceries
    public static func root(_ model: GroceriesModel) -> some View { GroceriesScreen(model: model) }
    public static var snapshots: [SnapshotCase<GroceriesModel>] {
        [SnapshotCase("list") { GroceriesScreen(model: $0) },
         SnapshotCase("empty", arrange: { await $0.clear(Groceries.self) }) { GroceriesScreen(model: $0) }]
    }
}

struct GroceriesScreen: View {
    let model: GroceriesModel
    @State private var draft = ""
    var body: some View {
        PondScaffold(title: "Groceries") {                 // top bar with the switcher button
            List {
                Section {
                    TextField("Add an item", text: $draft).onSubmit { model.add(draft); draft = "" }
                    ForEach(model.toBuy) { item in
                        Button(item.value.name) { model.toggle(item) }
                    }
                    .onDelete { $0.map { model.toBuy[$0] }.forEach(model.remove) }
                }
                if !model.bought.isEmpty {
                    Section("Bought") {
                        ForEach(model.bought) { item in
                            Button { model.toggle(item) } label: { Text(item.value.name).strikethrough() }
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
```

**Step 4. Test on Linux** (`Tests/GroceriesCoreTests/GroceriesTests.swift`). `TestCouple` is two
phones against the in-memory server that obeys the same vectors as the real one:

```swift
@MainActor final class GroceriesTests: XCTestCase {
    func testContract() throws { try MiniAppContract.check(Groceries.self) }   // ids, policies, round-trips, golden schemas

    func testAnItemAddedOfflineReachesThePartnerAndCanBeTickedThere() async throws {
        let couple = TestCouple()
        let mine = couple.me.model(Groceries.self), theirs = couple.partner.model(Groceries.self)
        couple.me.goOffline()
        mine.add("Oat milk")
        XCTAssertEqual(mine.toBuy.map(\.value.name), ["Oat milk"])          // shown at once
        couple.me.goOnline()
        await couple.sync()
        XCTAssertEqual(theirs.badge, 1)
        theirs.toggle(theirs.toBuy[0])
        await couple.sync()
        XCTAssertTrue(mine.toBuy.isEmpty)
    }
}
```

`swift test --package-path ios/Pond --filter Groceries`, a few seconds.

**Step 5. See it on the Mac.** `scripts/snapshots.sh groceries` builds for "My Mac (Designed for
iPad)", renders `list` and `empty` at 393 x 852 in light and dark to
`ios/build/snapshots/groceries/*.png`, about 3 s per screen, with no simulator and without
touching the keyboard.

**Step 6. Server.** Nothing. `backend/` is not opened.

`docs/MINI_APPS.md` is this section expanded: the contract, the two record policies and when to
use each, sealed types, blobs, notifications, schema rules, the checklist
(`MiniAppContract.check`, one snapshot per state, switcher button present), and the exception
path for an app that needs its own server module.

---

## 9. Verification

| Layer | Where | What | Cost |
|---|---|---|---|
| Sync contract | `spec/sync-vectors.json` | About 40 scenarios (create, retry with the same `op`, conflict, forbidden, policy change, newer version, seal and unseal, delete re-seals, blob missing, pagination, reset). Each is a list of requests as member A or B with the expected reply. Run by `backend/test/vectors.test.ts` against the real handlers on PGlite **and** by `PondKitTests/FakeServerVectorTests` against `FakePondServer`. One file keeps the real server and the fake every Swift test relies on from drifting apart | free, Linux |
| Backend | `cd backend && npm run typecheck && npm test` | existing 245 tests unchanged, plus sync, seal (a property test: random interleavings of two members never return a body the rule forbids), devices, blobs, migrate-from-today's-schema | free, Linux, under a minute |
| Platform, pure | `swift test --package-path ios/Pond` | `RecordEngine` (outbox, crash and resume from disk, conflict and merge, a fuzz test in the style of `SocialSyncFuzzTests`), `SessionModel` (the moved launch/join tests plus enrollment and re-enrollment), `ShellModel`, `NotificationPlanner`, SHA-256 against known vectors | free, Linux |
| Each mini app, pure | same command | `MiniAppContract.check`, golden schemas, two-phone scenarios through `TestCouple`, Lift against JavaScript golden outputs | free, Linux |
| Real client against real server | `scripts/verify.sh live` | starts `npm run dev` (PGlite) in the container and runs `LiveTests` with `POND_LIVE_URL`: two real engines over real HTTP do every app's core flow, including blob upload and the seal. Then the same against the deployed backend in a throwaway space (`POST /admin/spaces`, new `DELETE /admin/spaces/:id` afterwards) | free |
| Every screen | `scripts/snapshots.sh` on the owner's Mac, on a git archive of `ios/` and `scripts/` (never a checkout) | the hosted test iterates `miniApps` and their `snapshots`, plus the shell's own (welcome, who is holding the phone, launcher, settings, update needed). For each: seed a `DemoCouple` at a fixed date, `arrange`, host in a 393 x 852 window with iPhone safe-area insets, light and dark (largest Dynamic Type for one case per app), `drawHierarchy`, write PNG. Fails on a render error, a blank image, or a root without the switcher button. The agent reads the PNGs from the Mac and looks at every one that changed (a hash list in `ios/build` says which) | free, about 3 s a screen, no keyboard or mouse |
| Compile | same run | the snapshot build is the SwiftUI compile check for every change to a `*UI` target | free |
| Navigation and gestures | `ios/UITests` (XCUITest, demo mode) | a walk: launch into the feed, open the switcher, visit each mini app, post in each, come back and find the feed where it was. On the Mac only when the owner says it is idle | free |
| **The paid CI run** | one `workflow_dispatch` macOS job, only if the owner adds the workflow file | The repository has no workflows by decision, and nothing here adds one on its own. The release pull request contains the file as a proposal for a person to accept: the same UI walk on an iPhone simulator, screenshots returned in the job log (`scripts/ci/export_screenshots.py`). It is the only place a true iPhone runtime exists short of the phones (safe areas, keyboard, sheet detents). If the owner declines, the UI walk runs on the idle Mac and the phones are the final check | zero or one run |
| On the phones | TestFlight | the camera (dual capture cannot run anywhere else), local notifications at the moment, background refresh | the owner's two phones |

`scripts/verify.sh` (backend typecheck and tests, Swift tests, vectors, live local) is the gate
an agent runs before every pull request and pastes into it. UI pull requests add the snapshot
run.

---

## 10. Build order

Each line is one pull request with its own verification. "Files" is the ownership that makes
parallel work safe.

| # | Pull request | Depends on | Files | Verified by |
|---|---|---|---|---|
| 1 | **Move to the Pond layout, no behaviour change.** `git mv` the core to `ios/Pond/Sources/PhotosCore`, every view to `PhotosUI` for now (onboarding and settings included), app target becomes `ios/App`; display name Pond; `project.yml`, `testflight.json`, scripts | - | `ios/**`, scripts | 262 tests pass on Linux under the new module name; the Mac builds for "My Mac (Designed for iPad)" |
| 2 | **Hosted snapshot harness.** `ios/SnapshotTests` (renderer, iPhone-size host, PNG writer), `scripts/snapshots.sh`; every existing InstaDuck screen as a case in a plain list (the list becomes `MiniApp.snapshots` in 6) | 1 | `ios/SnapshotTests`, `scripts/snapshots.sh`, `project.yml` (test target) | PNG of every existing screen, read one by one |
| 3 | **Backend platform.** Move files into `platform/` and `photos/` (first commit, moves only); `devices`, `records`, `blobs` tables; `/v1/devices`, `/v1/sync`, `/v1/blobs`; auth accepts device tokens; `spec/sync-vectors.json`; `DELETE /admin/spaces/:id` | - | `backend/**`, `spec/` | 245 old tests untouched and green; new sync, seal, device, blob, vector and migrate tests |
| 4 | **PondKit: space and session.** Extract `Invite`, `Member`, `Space`, `Store`, HTTP, `PondAPI`, `SessionModel`, `PondEnvironment` out of `PhotosCore`; `AppModel` becomes `PhotosModel` + `SessionModel`; device enrollment, `SecretStore` (Keychain), the `session` file document removed | 1 | `PondKit/{Space,Session,HTTP,Store,API}`, `PhotosCore` | moved tests green; new enrollment and re-enrollment tests; snapshots unchanged |
| 5 | **PondKit: records.** `RecordEngine`, `RecordSnapshot`, `RecordSpace`, typed collections, `BlobStore`, `FakePondServer`, `DemoCouple`, `PondTestKit` (`TestCouple`, `MiniAppContract`), SHA-256, `LiveTests` | 3 (vectors), 4 | `PondKit/{Records,Blobs,Demo}`, `PondTestKit` | vectors pass against the fake; engine unit and fuzz tests; `verify.sh live` against the local backend |
| 6 | **Shell and contract.** `MiniAppCore`, `MiniAppModel`, `MiniAppContext`, `ShellModel`, `PondLink`, prefs record; `PondShell` (ShellView, launcher, onboarding and settings moved and split, registry); `PondScaffold`, `PondSwitcherButton`; Photos becomes the first mini app; three placeholder mini apps registered ("Coming soon" roots) so later work never touches `Package.swift` or `Registry.swift` | 4, 5 | `PondKit/{MiniApp,Shell}`, `PondUI`, `PondShell`, `PhotosUI` headers | `ShellModel` tests; snapshots of launcher, settings, feed with the button; the Mac build launches into the feed |
| 7 | **Notifications.** `PlannedNotification`, `Announcement`, `NotificationPlanner`, the `UNUserNotificationCenter` adapter, background refresh, in-app banner, deep links from taps | 6 | `PondKit/Notifications`, `PondShell/Notifications`, `ios/App` | planner tests; banner snapshot |
| 8 | **Questions.** Core, UI, six original packs, content file | 6 (7 for the adapter only) | `QuestionsCore`, `QuestionsUI`, `backend/public/content/questions` | contract, golden schemas, two-phone seal scenarios; snapshots of every state |
| 9 | **Daily photo.** Core, UI, camera, blob image | 6 | `DailyCore`, `DailyUI` | as 8, plus moment and lateness tests, upload-before-record test; snapshots with the fake camera |
| 10 | **Lift.** Program export, golden generator, Core, UI, importer | 6 | `LiftCore`, `LiftUI`, `tools/lift` | Swift equals JavaScript golden outputs; merge tests; snapshots |
| 11 | **Extension guide and scaffold.** `docs/MINI_APPS.md`, `docs/SYNC.md`, `docs/ARCHITECTURE.md` rewritten, `scripts/new_miniapp.sh`, the Groceries example as the template (generated into a temporary copy and tested, not registered) | 6 | `docs/`, `scripts/` | the scaffold's output builds and passes on Linux |
| 12 | **Deploy and tighten.** Remove the `X-Member` form from `spaceAuth` (every member route now needs a device token; the test harness enrolls two devices when it creates a space); push so `pond-api` builds; `POST /admin/migrate`; create the couple's space; live two-phone tests against production in a throwaway space. Optional and one-off: copy the couple's likes, comments and captions from the InstaDuck backend by reading `/v1/social?since=0` there and replaying it here as each member | 4, 5 | `backend/src/platform/auth.ts`, `backend/test/support/harness.ts` | backend tests green without the header; `verify.sh live` against `pond-api.vercel.app` |
| 13 | **Release candidate.** UI walk on the idle Mac; the proposed `workflow_dispatch` file for the one paid run, if the owner accepts it; fix what they find; `scripts/testflight_local.sh` from the Mac | 7-12 | `ios/UITests`; the workflow file only as a proposal | walk screenshots; build processed on TestFlight; first run on both phones |

```
1 ──┬── 2
    └── 4 ──┐
3 ──────────┴── 5 ──┬── 12  deploy and tighten
                    └── 6 ──┬── 7
                            ├── 8  ┐
                            ├── 9  │ four agents,
                            ├── 10 │ in parallel
                            └── 11 ┘
2, 7, 8, 9, 10, 11, 12 ──── 13  release candidate
```

Parallel from the start: 1 and 3 (different top-level directories). After 1: 2 and 4. After 6:
8, 9, 10 and 11 by four agents, each inside directories nobody else touches, because 6
pre-registered their targets. 7 runs beside them; the apps code against the pure notification
types that 6 already defines.

---

## 11. Risks and what was rejected

### Risks

| Risk | Why it matters | What contains it |
|---|---|---|
| Dual-camera capture cannot run in the container, on the Mac or in CI | the daily photo's core interaction is first exercised on a real phone | capture is one thin view behind a two-`Data` callback; sequential capture and "choose a photo" fallbacks; everything after capture is pure and tested; first TestFlight build is the test |
| Photos in a 0.5 GB database | about a year at 1 MB a day, less if Neon counts write-ahead history | quota and usage reporting from day one; upload tickets make the move to object storage a server-only change |
| A member can still claim the other seat with the invite | the seal is only as strong as the identity | device tokens make it explicit and visible (announcement, device list); seat lock is designed and one screen away |
| Background refresh is at iOS's discretion | "your partner posted" may arrive late when the app is closed | the daily moment and reminders are exact; the APNs path needs one owner click and no redesign |
| The Swift fake server diverges from the real one | every Linux mini-app test would be testing a fiction | one vectors file run against both; live tests of the real pair |
| "Designed for iPad" on the Mac is not an iPhone | safe areas, keyboard and sheets can differ | snapshot host imposes iPhone insets; one paid run on a real iPhone simulator if the owner allows it; the owner's phones |
| JSON-file persistence of records | rewriting a file per change gets slow with tens of thousands of records | files are split per app; a couple produces a few thousand records a year; `Store` is the single seam for SQLite later |
| Opaque bodies mean no server-side queries | a future app that needs aggregation across spaces or search cannot use records alone | the documented exception path (a server module, as Photos has) |
| Compare-and-set with "mine wins" after a lost reply | a retried write can land after a partner's newer one | exact `op` match covers the common case; types where order matters implement `merge` or return `nil` |
| Schema discipline depends on authors | an unversioned shape change corrupts the partner's view | golden schema files fail the Linux build; server refuses older `v` over newer; `minBuild` as the last resort |
| The big-bang move in pull requests 1 and 4 | 12,000 lines change paths | moves and logic changes are separate commits; 262 tests and the snapshot of every screen bracket them |
| Public space creation plus blob storage | someone could fill the database | per-space quotas and hourly budgets; creation limits stay; an admin sweep exists |

### Rejected

- **Per-mini-app tables and endpoints as the norm** (section 3.1): eight places to change per
  app, and extension would require backend and migration skills.
- **Rewriting likes, comments and captions onto records now** (3.9): risk to the one working,
  shipped feature for no v1 gain.
- **CRDTs** (Automerge, Yjs): two people, small documents, one server that orders everything.
  Compare-and-set plus a per-type merge function is enough and is twenty lines.
- **Firebase, Supabase, CloudKit**: a second account and SDKs that do not build on Linux
  (Firebase, CloudKit); CloudKit sharing between two Apple IDs needs entitlements and cannot
  express "sealed until both" without server logic; Supabase's row security could express the
  seal but trades the tested Hono + Neon stack for a new one.
- **WebSockets or server-sent events** for live updates: Vercel functions on Hobby, two users,
  a 20-second poll while the app is open.
- **A server-side schema registry per record kind** (zod per app): real value only against a
  hostile partner; it would make "no backend change" false. It can be added later as an
  optional file without changing the protocol.
- **Private (author-only) visibility and per-field permissions**: no v1 customer.
- **Numbered migrations** (4.2).
- **One Swift package per mini app**: more manifests, more `project.yml` edits, nothing gained
  over targets, which already enforce the boundaries.
- **Mini apps as web views or scripts loaded at runtime**: would ship without TestFlight, but
  gives up the native feel that is the brief. The content channel covers the cases where
  shipping from the server pays (question packs).
- **Shell-drawn permanent chrome** (a Pond bar above every app): breaks "exactly as if they had
  opened an Instagram-style app". The button is in each app's own header, with a checked
  fallback.
- **A server-chosen daily moment or a cron-driven push**: needs a push server that does not
  exist; Hobby cron runs once a day.
- **Vercel Blob, or an object store required on day one** (4.4).
- **Storing the invite in a JSON file** (today's `session` document): replaced by the Keychain.
- **Keeping `X-Member`** beside device tokens for good: two ways to say who you are, one of them unproven. It exists only between pull requests 3 and 12.
- **XCUITest as the main UI check**: it takes over the owner's Mac; snapshots of model-driven
  views cover states exhaustively and cost seconds.
- **A state-management framework** (TCA and the like): `@Observable` models that are pure
  functions of records, local files and a clock are already testable in any state.
- **Porting the web app's own sync** (dirty list, batching, `hist` table) into Lift: the
  platform's outbox replaces it.
- **Automatic CI on push**: the container runs every Linux check for free and the Mac runs the
  rest. The repository has no workflow files and this plan adds none without a person.
