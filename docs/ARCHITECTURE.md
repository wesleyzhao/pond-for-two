# InstaDuck architecture

A private photo feed for two people, generated from shared Google Photos albums.

```
Google Photos shared albums
        │  (server scrapes: share page + batchexecute RPCs)
        ▼
backend/  Vercel Functions (TypeScript, Hono) + Postgres (Neon)
        │  GET /v1/manifest   photos, dates, places
        │  /v1/social …       likes, comments, saves, captions
        ▼
ios/Packages/InstaDuckCore   pure Swift: models, feed + story engines, social state, API client
        ▼
ios/InstaDuck                SwiftUI app
```

Why the scraper is on the server: Google's page format is the most brittle dependency.
A server fix ships in a minute; an app fix needs a new TestFlight build. The app caches the
last good manifest, so a broken scrape never empties the feed.

## Identity and auth

- A **space** is one couple. It has members (two for now) and one or more albums.
- The app holds an **invite** string `<spaceId>.<secret>`. Every request sends
  `Authorization: Bearer <spaceId>.<secret>` and `X-Member: <memberId>`. Neither part contains
  a dot, and both use only Bearer-token characters (`A-Z a-z 0-9 - _ ~ + / =`).
- The server stores only `sha256(secret)`. Compare in constant time.
- `GET /v1/space` needs only the invite, not `X-Member`: a phone that is joining calls it to
  list the members and ask which one is holding it.
- **Trusted and public spaces.** Anyone can call `POST /v1/spaces`, and the source is public, so
  a space made that way is *public* for good: it gets small storage quotas, and all public spaces
  together share one pool that stops short of the database's total by a reserve. A space the
  operator made, and every space from before this rule (made trusted once, by the migration), is
  *trusted*: it has the larger quotas
  and the reserve, so nothing strangers store can leave it without room. The operator moves a
  real couple from public to trusted (or back) with `POST /admin/spaces/:id/kind`, and sees every
  space's kind and usage in `GET /admin/spaces`. Anything else, a space older code makes
  included, is public. Public spaces that grow take turns (an advisory lock), so the pool is
  never passed even by writes at the same moment. Strangers can fill the public pool and so hold
  back other public spaces; that is the accepted limit. The numbers are in `backend/README.md`
  ("Limits") and `docs/RECORDS.md` section 0.
- Photos are identified by `key`, Google's content dedup key. It is the same when one photo
  sits in two albums. Social data attaches to photo keys, never to feed posts.

## Manifest

`GET /v1/manifest` → `200` with a strong `ETag` over the body (opaque; it also changes when the
album list changes), or `304` when `If-None-Match` matches.

```jsonc
{
  "version": "3f9c…",            // hash of the photo list
  "generatedAt": 1797700000000,   // ms since epoch
  "albums": [{ "id": "AF1Qip…", "title": "Juno & Miles", "count": 240 }],  // "loading": true while the album is only partly here
  "photos": [{
    "key": "EXAMPLEphotoKey000000000001",
    "url": "https://lh3.googleusercontent.com/pw/AP1…",  // append =w1080 etc.
    "w": 3024, "h": 4032,
    "t": 1688512500000,     // taken at, ms UTC
    "tz": 7200000,          // offset of the place it was taken, ms
    "added": 1793620800000, // added to the album, ms
    "lat": 48.86, "lng": 2.29,               // optional
    "place": "Paris, France",                 // optional, normalised
    "live": 3000                              // optional, motion clip ms
  }]
}
```

Photos are unique by `key` and sorted by `t` ascending. The server serves the stored
manifest immediately and refreshes it in the background when it is older than 15 minutes.

### Large albums and a slow Google

The function may run for 60 seconds (`FUNCTION_LIMIT_MS` in `backend/src/budget.ts`), and every
limit comes from that number. A refresh in the background stops asking Google after 45 seconds.
A request the app waits for (the first manifest, a forced refresh, a new album) stops after 12,
because the app hangs up after 20. Each single request to Google is aborted after 20 seconds, or
at the refresh's limit when that comes first, so a connection that hangs cannot hold the function.

An album too large for that is read over several refreshes. When the time runs out, or Google
fails in the middle, what was read is kept in `album_checkpoints`: the items, the details and the
token of the last page. The next refresh reads that last page once more and goes on behind it.
The stored album, which the manifest is built from, is only replaced by a read that reached the
end, so the last whole read is served until then. While a read is unfinished, every
`GET /v1/manifest` is answered at once from what is stored and has the read go on in the
background; the app asks again 20 seconds after its first answer, on every pull to refresh, and
every 10 minutes while it is open.

An album that was never read whole has nothing to serve yet. Its photos are shown as far as they
were read, and its entry in `albums` says `"loading": true` until the read is whole. Until then
photos are only added, never taken back. The current app ignores the field and shows what it gets.
When Google is so slow that only the album page arrives while the app waits, the first manifest
holds that page. When not even that arrives, the app gets `502 google_unavailable`, and the same
run reads on behind that answer until its 45 seconds are over, so a later request finds a manifest.

One limit is known. When every answer from Google takes 15 seconds or more, a read that continues
cannot fit the album page, the last kept page and one new page into its 45 seconds, so a large
album stops growing. The feed keeps what it has, and after three days the read starts over.

What was kept is thrown away, and the album read from its first page, when it is more than three
days old, when Google refuses the token (an answer without the page, or a `400`), when the last
page no longer ends where the kept list ends (the album changed in the part already read), or
when the album holds more photos than the list accounts for. Any other failure leaves what was
kept as it is and only fails that refresh: a `429` for asking too often says nothing about the
token. When two refreshes go on from the same row at once, each save names the revision it went
on from, so only the first lands and no page is kept twice.

Two things here were only tried against the fake Google of the tests, not the real Google Photos:

- Whether a page token is still accepted minutes or days later, and what Google answers when it
  is not. If tokens do not last, an album that needs more than one run starts over every time and
  never becomes whole, and the feed keeps what it has.
- Whether a token stands for a position in the album, as the fake's does. Reading the last kept
  page again only notices a change in the part already read if it does. If a token follows a
  photo instead, a photo that left that part stays in the result of this read, and a photo
  swapped for another there goes unnoticed. The next read of the album starts from its first page
  and puts that right.

### Album links

A person pastes what Google Photos gave them: the short link from the Photos app
(`https://photos.app.goo.gl/<id>`), the long one from a browser
(`https://photos.google.com/share/<album>?key=<key>`), or either inside the sentence a share
sheet writes around it. `backend/src/google/link.ts` finds the link in the text and takes only
the album id and the key from it, or the short id. Extra parameters, `/u/1/`, `http://`, spaces
and a full stop or bracket behind the link do no harm. Only those two hosts are ever asked: the
address the server fetches is written from a fixed host name and the ids, never from the text.

A short link is asked for without following its redirect. Google answers a browser on a Mac with
a script page that holds no album address, and everyone else with the redirect, so the server
asks as a browser on Windows, then at the address that page sends a desktop browser to
(`?_imcp=1`), then as no browser at all. Where the redirect leads is held to the same rules as a
pasted long link, and the long form is what gets stored.

The error code says whose fault it was, because the app words the two differently. Text that
holds no album link, a `404` for a short link and a `404` for an album are the link's fault:
`400 invalid_album_url`. A short link that is never redirected, a sign-in wall, a page that does
not parse and a Google that is slow are not: `502 google_unavailable`.

Creating a space and adding an album are each counted twice by the hour. What is made is held to
a small number: 5 spaces per address and 30 over all addresses, 10 album changes per space. One
is taken from that at the moment of writing, after Google has opened the links, by a statement
that only counts up while there is room, and is put back if the write fails. So a try that
failed on the link or on Google never touches it, tries that run at the same moment are not
turned away for what the others may yet make, and they cannot make more than the number between
them. A request that finds the number already made is refused before Google is asked. Tries are
held to a larger number whether they failed or not: 30 per address and 300 in all for a new
space, 30 per space for a new album. That is what keeps a script from having the server ask
Google without end. Both answer `429 rate_limited` until the next full hour.

### Scraping (backend/src/google)

1. `GET <share url>` with a desktop Chrome User-Agent. Parse `AF_initDataCallback({key: 'ds:1', … data:<json>, sideChannel`.
   `data[1]` = first 300 items, `data[2]` = continuation token, `data[3]` = album
   (`[0]` id, `[1]` title, `[19]` auth key, `[21]` item count).
2. Item: `[0]` item id, `[1]` `[url, width, height, …]`, `[2]` taken ms, `[3]` dedup key,
   `[4]` tz offset ms, `[5]` added ms, last element is a dict; key `"146008172"` = `[null, motionMs]`.
3. More pages: RPC `snAcKc` with args `[albumId, token, null, authKey]` until the token is empty.
4. Details: RPC `fDcn4b` with args `[itemId, null, authKey]`, 40 calls per batchexecute request.
   Result `[0]`: `[2]` filename, `[9]` `[[lat*1e7, lng*1e7], …]` or null, `[13][2][0][1][0][0]` place name.
   Details never change for an item, so they are cached per item id and fetched only for new items.
5. batchexecute: `POST https://photos.google.com/_/PhotosUi/data/batchexecute?rpcids=…&source-path=/share/<albumId>&f.sid=<FdrFJe>&bl=<cfb2h>&hl=en&rt=c`,
   body `f.req=[[[rpcid, JSON(args), null, "generic" | "<n>"], …]]`. `FdrFJe` and `cfb2h` come from
   `window.WIZ_global_data` in the page and change between requests. Responses are lines; the ones
   starting with `[[` contain `["wrb.fr", rpcid, "<json string>", …]` entries.

Every index access is validated. A page that fails validation keeps the previous manifest
and records the error; an album is never replaced by part of itself.

### Places

Google returns names like `Rome, Metropolitan City of Rome Capital, Italy` or
`Changning District, Shanghai, China`. The server normalises to `City, Region`
(`Rome, Italy`, `Shanghai, China`, `Chicago, IL`) and fills photos without a location from
located neighbours in the same moment (within 3 hours).

## Social

All social rows carry a `seq` from one global sequence, bumped on every write. Deletes are
soft so they sync.

`GET /v1/social?since=<cursor>` → changes with `seq > since`:

```jsonc
{
  "cursor": 1042,
  "likes":        [{ "photo": "<key>", "member": "<id>", "on": true, "at": 1797700000000 }],
  "saves":        [{ "photo": "<key>", "on": true, "at": … }],            // caller's own only
  "comments":     [{ "id": "<uuid>", "photo": "<key>", "member": "<id>", "text": "…", "at": …, "deleted": false }],
  "commentLikes": [{ "comment": "<uuid>", "member": "<id>", "on": true }],
  "captions":     [{ "photo": "<key>", "text": "…", "member": "<id>", "at": … }]
}
```

The client does a full pull (`since=0`) on every cold start and incremental pulls after, so a
row missed by out-of-order commits is repaired at the next launch.

Writes are idempotent:

| Method | Path | Body |
|---|---|---|
| `PUT` / `DELETE` | `/v1/likes/:photoKey` | |
| `PUT` / `DELETE` | `/v1/saves/:photoKey` | |
| `PUT` | `/v1/comments/:id` | `{ "photo": "<key>", "text": "…" }` (id is a client UUID) |
| `DELETE` | `/v1/comments/:id` | author only |
| `PUT` / `DELETE` | `/v1/comments/:id/like` | |
| `PUT` | `/v1/captions/:photoKey` | `{ "text": "…", "age": <ms since it was typed, optional> }` (empty text clears); `409` when the other member's current caption is newer than this one |

Comment ids are lowercase UUIDs. Write responses carry nothing the app reads.

The app applies a write to its own state first and keeps it in an outbox until the server
answers. A transport error, `5xx`, `429` or `401` leaves it queued for the next sync; any other
`4xx` means the server will never take it, so the app drops it and undoes the local effect.

Space and members:

| Method | Path | Notes |
|---|---|---|
| `GET` | `/v1/space` | `{ id, name, handle, bio, avatarKey, anniversary, members: [{ id, name, handle, avatarKey }] }` |
| `PATCH` | `/v1/space` | any of `name, handle, bio, avatarKey, anniversary` |
| `PATCH` | `/v1/members/:id` | any of `name, handle, avatarKey` |
| `POST` | `/v1/spaces` | public, rate limited; the space it makes is a public space. `{ name, members: [{ name }], albumUrls: [] }` → `{ space, invite }` |
| `POST` | `/v1/albums` | `{ url }` adds an album to the caller's space (`409` at five albums) |
| `DELETE` | `/v1/albums/:id` | removes an album from the space, returns `{ "version": "…" }` |
| `POST` | `/v1/manifest/refresh` | forces a re-scrape, returns `{ version, generatedAt, failed: [{ id, title, error }], unfinished: [{ id, title }] }`; an album that cannot be read keeps its last known photos and is listed under `failed`; one too large to read while the app waits is listed under `unfinished`; this route starts nothing in the background, the read goes on when the app next asks for `GET /v1/manifest` |

`anniversary` is `"YYYY-MM-DD"` or `null`. A `PATCH` only changes the fields it carries.

Errors are `{ "error": { "code": "…", "message": "…" } }` with a matching HTTP status.

## Feed

Built on device from the manifest (`InstaDuckCore`), so it works offline and reacts instantly.

- **Moment**: consecutive photos, split on a gap over 3 hours or a move over 20 km.
- **Post**: 1 to 10 photos. A moment becomes one post, or several when it has more than 10 photos.
- **Timeline** mode: every post, newest first. Every photo appears exactly once.
- **For You** mode: new photos first, then "on this day", then a weighted daily mix, then a
  "caught up" marker, then everything else. The order is a pure function of
  (day, part of day, pull-to-refresh count, what was seen recently), so it changes through
  the day and across days but never reshuffles under the reader's thumb.
- **Stories**: 5 to 8 reels per day (on this day, trips, places, months), regenerated daily.

## Ripple (`daily`)

One photo a day, together. Nothing on the server is Ripple's own: it is five record
collections and the media route, as every mini app has them (`docs/RECORDS.md`).

```
records  daily.posts     one sealed post per member per day, key "2026-12-20", two photo ids
         daily.settings  the couple's window, one shared record (version 2)
         daily.moments   each day's moment once fixed, key "2026-12-20", {"minute": 812}, written once
         daily.notes     notes and hearts under a revealed pair, one record each
         daily.start     the day the space's first Ripple is, written once by the first phone
media    the back and front photo of a post, uploaded with the post (Records.put attachments)
```

- **DailyCore** (`ios/Packages/PondKit/Sources/DailyCore`, tested on Linux) holds every rule:
  the moment (`DailySchedule`, in the space's time zone), the round and its phases
  (`DailyPhase`), what the root shows (`DailyBoard`), the history and its numbers
  (`DailyHistory`, `DailyStats`, `DailyMonth`), the camera's steps (`DailyCapture`) and every
  word the screens show (`DailyWords`). `DailyModel` is the mini app's model behind the shell's
  seam (`MiniAppModel`): it reads the records, writes posts, notes, hearts and the window, and
  gives the switcher its badge and line.
- **The views** (`ios/Pond/MiniApps/Daily`) draw what DailyCore says. The camera is
  AVFoundation's plain wide camera, back then front; where there is none (the simulator, the
  pictures) a stand-in draws the photos. Photos are made small enough on the phone
  (`DailyPhotoSizing`) before they are posted.
- **Offline and refusals**: a post waits in the outbox with its photos and goes when the phone
  is online. A post the server refuses comes back as "Not sent"; the phone keeps its own copy
  of the two photos (`DailyOutgoing`), because the records layer drops an upload's bytes when it
  parks a write, and "Try again" posts it again under the same photo ids. A `quota` refusal is
  its own state, "This space is full", with no "Try again": the phone sends it again by itself
  every 30 minutes while its round is open, in case room was made, and lets it and its photos
  go when the round closes; that day then says "Your photo wasn't sent. It couldn't be sent:
  the space was full." A refused post whose failure is dismissed on another screen loses
  its kept photos too.
- **Photos**: the back photo's long edge is 1280 px and at most 240 KB, the front one's 720 px
  and at most 120 KB, so a post is at most 360 KB and a day of both members' posts at most
  720 KB (the 200 MB a space holds is 277 such days; about 590 at the usual 170 KB a post).
  The camera's step and caption are one stored document, which names each photo's id; each
  photo is its own document under that id, written once, after the step, off the main
  thread. Typing a caption writes no photo, and a photo whose id is not the one the step
  names (an app killed mid-write) sends the camera back to the start. A capture whose round has closed is never posted into
  it: review offers only "Retake".
- **Seen and hurry**: a pair counts as seen, and the waiting screen hurries the records' sync,
  only while Ripple is the current mini app, the app is active and the root is on screen
  (`DailyModel.isSeen`, fed by `setActive` and `setInFront`). Nothing runs after `stop()`.
- **Fixed moments**: the window decides only days whose moment is not written down yet. A phone
  writes a day's minute to `daily.moments` (rule "once": the first write is kept, nothing ever
  rewrites it) as soon as the moment has come or is within the hour, and before it writes a
  window change, also for every day the new window would bring within the hour
  (`DailySchedule.daysToFix`). So no change, from either phone, concurrent or late, moves a
  round that has opened on any phone that has synced. A day has its own key and one more
  key per member of the space (`YYYY-MM-DD.<member>`). Of the records that count, the one
  the server stamped first decides the day (`DailyMomentRecords`); a record that arrives
  later never takes over a day already fixed, and one still on its way decides only until a
  stamped one arrives. Equal stamps go by key, the day's first. A record that does not
  count (an older build whose clock ran ahead wrote it) decides nothing and, once the server has stamped
  it, the next key is written, so one wrong clock never leaves a day that cannot be fixed;
  only both phones' clocks wrong for the same day could. A malformed record
  that counts is ignored on its own, and its day is not written again. A phone never fixes a
  day more than one day after the latest time it has heard from the server (the server's
  clock in its last reply, or a stamp on a record it has pulled), whatever its own clock
  says, and before its first sync it fixes nothing: the window decides. So a clock that runs
  ahead spends no key of a day to come. A record counts only when the server's time says it was written no earlier than the
  start of the day before its day (`DailyFixedMoment.counts`), so a phone whose clock ran
  ahead does no lasting harm. The reader's own clock plays no part: a phone whose clock runs
  behind still shows the moment the server holds. The window is version 2, so a build without fixed
  moments reads it as "update" and never writes one. A newer window makes this build show
  "Update Pond" instead of a moment; a newer fixed moment does so only while its day is
  yesterday, today or tomorrow (`DailyModel.needsUpdate`). A start record this build cannot
  read gives the first day from the record's server time.
- **Clocks off by more than a day** (accepted limits; no photo is revealed early, nothing is lost):
  a phone that has not heard from the server for days fixes nothing, so a window changed there moves its rounds on that phone until it syncs, and a post it took goes into the round the synced moments give;
  a clock far behind shows rounds late on that phone and fixes days only as its clock reaches them, so the partner's phone, or the window, fixes them first;
  a clock far ahead shows rounds early on that phone and fixes no day ahead; a post taken there is filed under the day its clock gave and stays sealed until the partner posts for that day.
- **Placing a post**: a post is held on the phone until the phone has heard from the server
  no more than a minute before the photo was taken; then it goes into the round its own time
  falls in, under the moments as known then, with its lateness worked out again. A phone
  that guessed the wrong round offline (a window changed there) so posts into the round both
  phones agree on. A day keeps the first post taken for it: a later one held for the same
  day is not sent, its photos go, and that day says "A second photo wasn't sent: this day
  already had yours." (`DailyRoundView.secondNotSent`).
- **The week on the root** is the seven days that end today, today last, whatever the
  phone's first weekday; the month grid follows the phone's first weekday. A post the server
  refused still shows its photo in its day's cell, and counts for nothing else.
- **Not here yet**: the notifications for the moment, the reminder and the partner's post are
  planned by `DailyModel.notifications(from:)` and wait for the shell to schedule them (PLAN,
  pull request 9). Whether the partner has joined is a closure the shell will fill once
  devices exist; until then a space with two members counts as joined.
