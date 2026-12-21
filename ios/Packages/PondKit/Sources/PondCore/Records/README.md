# Records

The Swift client of the records primitive: small JSON objects a couple's two phones share
through the backend. The wire contract is `docs/RECORDS.md`; this folder is its client, an
in-memory server that follows the same contract, and a test world built from both.

A mini app uses three things: `RecordCollection` to say what it keeps, `Records` to read and
write it, and `PondWorld` to test it on two phones without a network.

## Worked example

This is `Tests/PondCoreTests/Records/RecordsExampleTests.swift`, which runs with every
`swift test`. When one changes, change the other.

Say what the mini app keeps, once, as constants:

```swift
struct GroceryItem: Codable, Equatable, Sendable {
    var name: String
    var done = false
}

struct DailyPhoto: Codable, Equatable, Sendable {
    var photo: String      // a media id
    var caption: String
}

enum Grocery {
    /// One list for the space: either member adds, ticks and removes.
    static let items = RecordCollection<GroceryItem>("grocery.items")
}

enum Daily {
    /// One photo per member per day, hidden from the other until both have posted.
    static let photos = RecordCollection<DailyPhoto>("daily.photos", ownership: .own, rule: .sealed)
}
```

A shared list on two phones:

```swift
let world = PondWorld()
let mine = world.phone(0).records, theirs = world.phone(1).records

mine.put(GroceryItem(name: "Oat milk"), in: Grocery.items, key: "3f0c1a52-8f0e-4a43-9a53-0c2f3f6f1d11")
mine.all(Grocery.items).map(\.isPending)              // [true]: on screen and on disk, not yet sent
await world.settle()
theirs.all(Grocery.items).map(\.value?.name)          // ["Oat milk"]

theirs.update(in: Grocery.items, key: theirs.all(Grocery.items)[0].key) { $0.done.toggle() }
await world.settle()
mine.all(Grocery.items)[0].value?.done                // true

mine.delete(from: Grocery.items, key: mine.all(Grocery.items)[0].key)
await world.settle()
theirs.all(Grocery.items).isEmpty                     // true
```

A gated pair, with a photo:

```swift
let today = "2026-12-20"
let photo = Attachment(data: jpegBytes, contentType: "image/jpeg")
mine.put(
    DailyPhoto(photo: photo.id, caption: "Lunch"), in: Daily.photos, key: today,
    notify: Notify(title: "Theo", body: "posted today's photo", link: "pond://daily"),
    attachments: [photo]
)
await world.settle()

// The other member sees that there is a photo, and when, and nothing else.
let sealed = theirs.get(Daily.photos, key: today, of: mine.me)
sealed?.isSealed                                      // true
sealed?.value                                         // nil

theirs.put(DailyPhoto(photo: Attachment.newID(), caption: "Desk"), in: Daily.photos, key: today)
await world.settle()

// Both have posted: each reads the other's.
theirs.get(Daily.photos, key: today, of: mine.me)?.value?.caption   // "Lunch"
try await theirs.media(photo.id)?.data                               // the bytes

// A sealed record is written once: a second post loses and says so.
mine.put(DailyPhoto(photo: photo.id, caption: "A better one"), in: Daily.photos, key: today)
await world.settle()
mine.get(Daily.photos, key: today)?.value?.caption    // "Lunch"
mine.failures.map(\.kind)                             // [.conflict]
```

## What a mini app can rely on

- **Reading is synchronous and observable.** `all`, `mine`, `of` and `get` return at once from
  memory. A SwiftUI view that calls them is drawn again when those records change.
- **Writing never waits and never fails for want of a network.** `put`, `update` and `delete`
  show at once, are on disk before they return, and are sent in the order they were made. Until
  the server confirms one, the record is `isPending`.
- **Nothing is dropped, in silence or otherwise.** An edit the server did not take is in
  `failures` (and on the record as `failure`) with the value the member wrote: a `conflict` when
  the other version won, a rejection otherwise. `isSpaceFull` is the rejection to tell the member
  about; the others are bugs to log. A failure stays until the mini app calls `dismiss` or
  `retry` (send the same edit again, as made now), or the member edits the record again. The
  list has no limit, so dismiss what the member has seen.
- **A server in trouble costs time, not edits.** While requests fail, the outbox waits and the
  phone tries again after 2 s, 4 s, 8 s and so on up to every 5 minutes; reading goes on when
  only writing is broken. One edit is given up on (a failure with code `server_error`, so the
  edits behind it can go) only when the server has answered it alone with an error at least 8
  times over at least an hour while plain pulls worked.
- **Three kinds of record**, chosen per collection and never mixed: the space's (newest edit
  wins), written once (`rule: .once`), and sealed (`ownership: .own, rule: .sealed`: written
  once, hidden from the other member until they have written theirs with the same gate, which
  is the key unless `put` is given another).
- **Photos** go along as `attachments` and are mentioned in the value by id. They are uploaded
  before the record. `media(_:)` returns the bytes, from the phone when it has them.
- **`status`** is one value for a "saved" line: idle, waiting, syncing, offline, rate limited,
  needs update, refused. **`hurry()`** syncs every 5 seconds for 2 minutes, for a screen that
  waits for the other member; `relax()` ends it. Both return at once, so a view calls them
  from `onAppear` and `onDisappear`.
- **`update(in:key:default:)`** changes a record in place; with a `default` it creates the
  record when there is none.

## What to know before writing a model

The names here are the ones to use. `docs/design/lean.md`, section 3, sketched this API
before it was built, and some of its names differ (`mine(c, key)`, `of(member, c, key)`,
`shared(c, key)`): one record is `get(c, key:)` or `get(c, key:of:)`, and `mine(c)` and
`of(member, c)` return lists.

- **`all`, `mine` and `of` return every record that exists, readable or not.** A record's
  `value` is nil for three reasons, and a list has to tell them apart: `isSealed` (the other
  member posted and this one has not: show "post yours to see it"), `needsUpdate` (a newer
  build wrote it: show "Update Pond"), and neither (the stored value does not decode as the
  type: a bug, leave the record out).
- **`status` and `isHurrying` are worked out from the clock when they are read.** A view is
  drawn again when records change, when a sync starts or ends, and when `hurry` begins or
  ends, not as time passes. The end of a rate limit starts a sync, and the end of the two
  minutes of `hurry` is an event of its own (up to 5 seconds late), so neither is shown
  longer than it lasts. To count down to `rateLimited(until:)`, the view needs its own timer.
- **`hurry` does not shorten the wait of a failing sync.** While the phone is offline or the
  server is failing, its ticks keep to the backoff (up to 5 minutes), so a screen that waits
  for the other member can lag by that much after the network is back. The shell calls
  `sync()`, which goes at once, when the app comes to the front and when the network returns.
- **A failure belongs to the member's last edit of a record.** When the member edits the
  record again, the failure is gone; `retry` and `dismiss` remove it too.
- **`failure.value(in: collection)`** is what the member wrote in the edit that failed, as
  the collection's type. `failure.entry.value` is the same as raw JSON.
- **A conflict can be about an edit that was stored for a moment.** When the answer to a
  write is lost and the other member changes the record before the phone sends it again, the
  second try loses and is reported as a conflict, although the first had gone through.
  Nothing is lost or doubled. Word the message as "changed by the other member after you",
  not as "your change was not saved".
- **Who the other member is, and what time it is, come from outside.** `Records` knows `me`
  and the owner and author of each record. The space's members and a clock are handed to a
  model by the shell (`MiniAppContext`).

## Changing a value's shape

Add optional fields only. A phone on an older build keeps the fields it does not know when it
writes a record, so nothing a newer build added is erased. When an older build must not touch
the records at all, raise the collection's `version`: older builds then get `needsUpdate` on
those records, read no value, and their writes to them are refused on the phone.

Values are JSON objects of at most 60,000 bytes. Do not put secrets in them: both members and
the server can read them. `docs/RECORDS.md`, section 8, has every rule.

## The parts

| File | What it is |
|---|---|
| `RecordCollection.swift` | `RecordCollection<Value>` and `Record<Value>`: what a mini app declares and reads. |
| `Records.swift` | The `@MainActor @Observable` facade mini apps use. |
| `RecordSync.swift` | The actor that syncs: outbox order, retries, backoff, uploads, `hurry`. Section 7 of the contract. |
| `RecordsState.swift` | What a phone keeps (cursor, held records, outbox, failures) and every change to it, as a value. |
| `RecordsAPI.swift` | The transport: `RecordsAPI`, `HTTPRecordsAPI`, and `InMemoryRecordsAPI` with a network a test can break. |
| `Devices.swift` | The device routes of section 4 as plain calls. The enrollment flow is the shell's. |
| `InMemoryRecordsServer.swift` | The server of the contract in memory, with limits a test can lower and a clock it supplies. |
| `PondWorld.swift` | One in-memory server, a phone per member, a clock the test moves. |
| `RecordWire.swift`, `JSONValue.swift` | The wire types and the JSON value they carry. |

On disk a phone keeps `records/<member>/_sync.json` (cursor, outbox, failures) and one file
per collection of what the server last sent. The files of records are written before the
cursor, and the cursor on disk moves only when all of them were written, so the cursor on
disk is never ahead of the files. An edit is in `_sync.json` before `put` returns, whatever
happens to the other files.

A launch uses the files only when they and the cursor are a state the phone was in.
Otherwise it starts over as after a reset: nothing held, a new epoch, the outbox and the
failures kept, and a pull from 0. That is the case when

- a file the sync document lists is missing, unreadable or of another epoch;
- a file is newer than the cursor stands for: the app was killed between a file and the
  sync document, or another file could not be written. Each file carries a `mark`, the
  newest `seq` the phone had heard of when it wrote the file, and the sync document carries
  the mark that goes with its cursor. The next pull would bring the two level, except after
  the server's data was put back from a backup: the server answers a reset only to a cursor
  ahead of its own, and a cursor that is behind the files might not be.

Files are therefore never used with a cursor of 0. They could not be corrected from there:
a pull from 0 says nothing of deleted records.

Starting over does not make the phone new for notifications. `_sync.json` keeps the cursor
the phone had until the pull from 0 has ended, and only records newer than that are
announced: what the other member wrote while the app was closed, and nothing the delta had
brought before. It is the cursor and not the mark: a record the phone was sent only in a
result has not been announced yet. A phone announces nothing at all until it has pulled the
whole space once (`docs/RECORDS.md`, section 7.6).

The sync document lists a collection only once its file has been written, so a file a killed
app left behind is never read as that collection's. A collection that became empty keeps a
file with no records, because "these were deleted" is also something the server said.

## For the shell

- One `RecordSync` per signed-in member, one `Records` over it. Call `sync()` on launch, on
  coming to the front and when the network comes back; every edit starts a sync by itself.
  `sync()` goes at once; `syncIfDue()` (what edits, timers and `hurry` use) keeps to the wait
  of a failing sync.
- `engine.takeNotices()` returns the notifications that became due (each once).
- `status == .refused(...)`: fix the session (enroll a device, ask who is holding the phone),
  then `engine.setAPI(...)`. Nothing was dropped meanwhile.
- `status == .needsUpdate`: show "Update Pond". Edits are kept for the updated build.

## Testing with PondWorld

Nothing is sent until `settle()` or a phone's `sync()`, so the test decides who talks to the
server when. A phone can go offline (`isOffline`), lose a request or a reply
(`dropNextRequest()`, `dropNextReply()`), and be quit and reopened over the same disk
(`relaunch()`). Timers (retries, the end of a rate limit, `hurry`) fire only in
`advance(by:)`. `world.server.limits` lowers the server's limits, and
`world.server.snapshot()` with `restore(_:)` puts its data back as a database backup would.

The scenarios of `docs/conformance/records.json` run against the in-memory server in
`RecordsConformanceTests`, and against a deployed backend with:

```
POND_LIVE_URL=https://… POND_LIVE_INVITE=<space>.<secret> swift test --filter RecordsLiveConformanceTests
```
