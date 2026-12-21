# Pond backend

Vercel Functions (TypeScript, Hono) + Postgres. Two things live here:

- **The photo feed (InstaDuck).** Scrapes the couple's shared Google Photos albums into a
  manifest and stores likes, saves, comments and captions. Its contract with the app is
  [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md).
- **Records, media and devices**, which every other mini app uses. Their contract is
  [`docs/RECORDS.md`](../docs/RECORDS.md), and [`docs/conformance/`](../docs/conformance/) holds
  the same rules as scenarios that this server, the Swift in-memory server and a deployed backend
  are all run against.

```
api/index.ts          the one Vercel function: wires env, Neon, waitUntil into the app
src/app.ts            buildApp(deps): routes, auth, error shape. No Vercel, no globals.
src/auth.ts           the two credentials (invite + X-Member, device token) resolved into a caller
src/budget.ts         how long a run may ask Google, all from the function's 60 seconds
src/google/           share-page + batchexecute scraper (parser.ts is pure)
src/manifest/         places.ts and build.ts are pure; service.ts scrapes, stores, guards refreshes and
                      keeps what an unfinished read of a large album had read
src/records/rules.ts  the limits, the checks of a sync request and a mutation (pure), the rules as SQL
src/records/stats.ts  the numbers behind GET /admin/stats
src/routes/           manifest, social, space endpoints; records (sync), media, devices
src/db/schema.sql     idempotent schema, applied by the production build and by POST /admin/migrate
scripts/migrate.ts    applies the schema to DATABASE_URL; the production build runs it
test/support/         a synthetic Google Photos, the test harness, and the conformance runner
```

## Run and test

Node 22.

```sh
npm install
npm run typecheck
npm test                      # vitest, Postgres in-process (PGlite), no network
npm run dev                   # http://localhost:8787, PGlite in a temp dir, real Google
FAKE_GOOGLE=1 npm run dev     # same, against a synthetic album whose link is printed
```

`npm run dev` reads `PORT` (8787) and `ADMIN_TOKEN` (`dev-admin-token`) and migrates on start.
It keeps its database in a new temp folder each time, so every start is an empty server: create
a space as below (`API=http://localhost:8787`, `ADMIN_TOKEN=dev-admin-token`). `MIN_BUILD=<n>`
sets the `minBuild` of sync replies, and `RECORDS_NEED_DEVICE=1` makes records and media refuse
the invite, as they will once the app enrolls devices.

`npm test` runs every scenario of `docs/conformance/records.json` against the app twice, once
for each of those two settings (`test/records-conformance.test.ts`). `test/contract.test.ts`
holds the SQL and the worked examples printed in `docs/RECORDS.md` against the code, so neither
can be edited alone.

Check the scraper against a real album. It prints counts only, never URLs or photo data:

```sh
npm run scrape -- '<share url>' ['<share url>' …]
```

## Create a space

```sh
curl -X POST "$API/admin/spaces" -H "Authorization: Bearer $ADMIN_TOKEN" -H 'Content-Type: application/json' \
  -d '{"name":"Theo & Iris","members":[{"name":"Theo"},{"name":"Iris"}],"albumUrls":["<share url>"]}'
```

The reply is `{ "space": { "id", "members": [{ "id", … }], … }, "invite": "<spaceId>.<secret>" }`.
The invite is shown once; only its hash is stored. Paste it into the app.

Add `"invite": "<spaceId>.<secret>"` to the body to make the space answer to an invite that
already exists instead of a new one. That is how a preview (below) becomes the real thing: create
the space in the database with the invite from `PREVIEW_SEED`, and every phone that joined the
preview, and every build that has the invite built in, carries on as the same people in the same
space. A second space with the same invite is `409 conflict`. Requests then carry
`Authorization: Bearer <invite>` and `X-Member: <member id>`:

```sh
curl "$API/v1/manifest" -H "Authorization: Bearer $INVITE" -H "X-Member: $MEMBER"
```

The first manifest request scrapes every album (a few seconds per thousand photos). Later ones
are served from the database and refreshed in the background once they are 15 minutes old.

An album that cannot be scraped (unshared or deleted in Google Photos, or Google failing for it)
does not hold back the others: the manifest is built from the albums that could be read, the
failing one keeps the photos it had and its error is recorded in `albums.last_error`. An album
appears in the manifest once one scrape of it has finished. Only when no album at all could be
read does a refresh fail; a stale manifest is then tried again two minutes later. When a details
call fails half way through a large album, the details that did arrive are kept, so the next
attempt only asks for the rest.

### Limits

The source is public, and creating a space is public, so everything a space can make the server
do or hold is capped, and so is how many spaces strangers can make. Hourly limits answer
`429 rate_limited` until the next full hour; the album cap answers `409 conflict` and the storage
quotas `409 quota` (a media upload) or a mutation `rejected` with code `quota` (records). The
daily count of `POST /v1/spaces` answers `429 daily_limit`, and its ceiling of spaces ever made
`503 spaces_closed`: the app on TestFlight reads only the status, and words a 429 as "too many
tries, wait an hour" and other refusals as "we couldn't set up your space, try again in a few
minutes"; a full day is too many tries, a closed route is nothing the person did.

| What | Limit |
|---|---|
| `POST /v1/spaces` | 5 spaces made an hour per address and 30 over all addresses together; 20 made in the last 24 hours per address; 200 made through this route ever; 30 tries an hour per address, whether they made a space or not, and 300 tries over all addresses that name an album |
| Albums in a space | 5; one more is `409 conflict` |
| `POST`/`DELETE /v1/albums` | 10 changes made an hour per space; 30 tries an hour at adding an album, whether they added one or not |
| `POST /v1/manifest/refresh`, and attempts at a space's first manifest | 30 an hour per space |
| Likes, saves, comments and captions | 3,000 an hour per space; a comment or caption counts as 10 |
| Record mutations and media deletes | the same 3,000 an hour; a mutation counts as 2, a media delete as 1 |
| Records held | 50,000 live records per space; 20 MB of values per trusted space and 5 MB per public one; 100 MB over all spaces, of which the public spaces together may not fill the last 40 MB |
| Media uploads | 60 an hour per space |
| Media held | 200 MB per trusted space and 25 MB per public one; 350 MB over all spaces, of which the public spaces together may not fill the last 150 MB |
| `POST /v1/devices` | 20 an hour per space |

An **address** is the client's IPv4 address, or the /56 network of its IPv6 address, so that
picking a new address inside one's own network lifts no limit. The cost: a mobile network that
hands its subscribers /64s out of one /56 makes them share the per-address counts. The database
keeps only an HMAC of the address, keyed with `ADMIN_TOKEN`. The ceiling of spaces ever made
counts the spaces made through `POST /v1/spaces` only (column `spaces.created_from`).

**Trusted and public spaces.** A space made through `POST /v1/spaces`, which anyone can call, is
*public* until the operator says otherwise. A space made with `/admin/spaces`, and every space
from before this, is *trusted*. A public space gets the smaller quotas above, and all public spaces together may fill
the storage only up to the total less the **reserve**, so strangers can never leave a trusted
couple without room. What strangers can still do is fill the pool the public spaces share; every
public space that grows is then refused (`GET /admin/spaces` shows how full it is). When a real
couple made their space in the app, mark it trusted:

```sh
curl "$API/admin/spaces" -H "Authorization: Bearer $ADMIN_TOKEN"     # every space: kind, bytes, quota, the pools
curl -X POST "$API/admin/spaces/$SPACE/kind" -H "Authorization: Bearer $ADMIN_TOKEN" \
  -H 'Content-Type: application/json' -d '{"kind":"trusted"}'       # or "public"
```

Any kind but `trusted` counts as public, and the column takes only the two (a check constraint).
The migration that brought kinds made every space there at that moment trusted, once (it is
recorded in the table `schema_steps`, so migrating again never trusts a later space). A space
made by code from before kinds, still live while a deploy builds or live again after a rollback,
gets the column's default: public. `GET /admin/spaces` shows each space's `origin`: `app`,
`operator`, `before_kinds` (there before kinds, made trusted), or `older_code` (made by such
code: mark it trusted if it is a couple you know).

Public spaces that grow take turns at their pool: each such write takes a transaction-scoped
advisory lock (one for records, one for media) before it reads what the pool holds, so two of
them can never each see the same room. A trusted space never takes it and never waits for it.

The bytes of records are counted in `spaces.record_bytes` by every put and delete applied since
that column came, so records from before it are not counted. Code from before the count, live
again after a rollback, does not keep it either (its deletes do not take their bytes off): run
the recount once the current code is back.

```sh
curl -X POST "$API/admin/recount" -H "Authorization: Bearer $ADMIN_TOKEN"   # every space; or -d '{"space":"<id>"}', and "exact": true
```

It answers `{ spaces: [{ id, before, counted, after }] }`. By default it only lowers a count, to
what it counted: that fixes the drift a rollback leaves, and never takes room from a couple whose
records from before the count are not in it, so nobody who could write is refused after it. With
`"exact": true` it sets the count to what it counted, which can raise it. It is safe while couples
write: it takes the lock a sync takes, so no record of a space changes while that space is
counted. Media has no count to keep; its quotas are summed from the media themselves.

The public pool is exact: public spaces take turns at it (above). The total over all spaces is
checked against what is committed when a write is stored, so a trusted space writing at the same
moment as another space can pass it by what they hold between them (at most 600,000 bytes an
upload, 50 values of 64 KB a sync request). A space's own quota is exact.

`/admin/*` is not limited. The photo feed's numbers are constants next to the routes that use
them; the ones for records, media and devices are the `limits` object in `src/records/rules.ts`
and those of space creation the `spaceLimits` object in `src/routes/spaces.ts`.
`docs/RECORDS.md` section 0 lists the ones of records and media.

These can be changed without a code change, by an environment variable of the function. Each is
optional: unset, the default below holds, so production needs none of them. A value that is not a
whole number keeps the default and says so in the log. `0` is a value: `SPACES_MAX=0` closes
`POST /v1/spaces`, `MEDIA_BYTES_RESERVED=0` turns the reserve off. `GET /admin/stats` shows the
storage quotas in force.

| Variable | Default | What |
|---|---|---|
| `SPACES_PER_HOUR_PER_ADDRESS` | 5 | spaces made an hour from one address |
| `SPACES_PER_HOUR` | 30 | spaces made an hour from all addresses |
| `SPACE_TRIES_PER_HOUR_PER_ADDRESS` | 30 | requests to `POST /v1/spaces` an hour from one address |
| `SPACE_TRIES_PER_HOUR` | 300 | requests that name an album, an hour, from all addresses |
| `SPACES_PER_DAY_PER_ADDRESS` | 20 | spaces made from one address in the last 24 hours |
| `SPACES_MAX` | 200 | spaces made through `POST /v1/spaces` ever |
| `MEDIA_BYTES_PER_SPACE` | 200000000 | media one trusted space holds |
| `PUBLIC_MEDIA_BYTES_PER_SPACE` | 25000000 | media one public space holds |
| `MEDIA_BYTES_TOTAL` | 350000000 | media all spaces hold |
| `MEDIA_BYTES_RESERVED` | 150000000 | the part of the total the public spaces together may not fill |
| `RECORD_BYTES_PER_SPACE` | 20000000 | record values and notifies one trusted space holds |
| `PUBLIC_RECORD_BYTES_PER_SPACE` | 5000000 | the same for one public space |
| `RECORD_BYTES_TOTAL` | 100000000 | the same for all spaces |
| `RECORD_BYTES_RESERVED` | 40000000 | the part of the total the public spaces together may not fill |
| `LIVE_RECORDS_PER_SPACE` | 50000 | live records one space holds |

## Records, media and devices

`docs/RECORDS.md` is the whole contract; this is only the map.

| Request | What it does |
|---|---|
| `POST /v1/records/sync` | Pushes mutations and pulls what changed after a cursor, in one round trip |
| `PUT /v1/media/:id?collection=&key=&gate=` | Stores a photo (HEIC or JPEG, at most 600,000 bytes) for the record at that address |
| `GET /v1/media/:id` | The bytes, or `403 sealed` under a gate the caller has not opened |
| `DELETE /v1/media/:id` | Removes the caller's own upload |
| `POST /v1/devices` | Enrolls a device for a member and returns its token, once. Needs the invite |
| `GET /v1/devices`, `PATCH /v1/devices/me`, `DELETE /v1/devices/:id` | List, update and remove devices. Need a device token |
| `GET /admin/stats` | Records, media bytes and devices per space and in total, behind the admin token |
| `GET /admin/spaces` | Every space's kind, record and media bytes against its quota, and how full the pools are |
| `POST /admin/spaces/:id/kind` | `{ "kind": "trusted" }` or `"public"` (Limits, above) |
| `POST /admin/recount` | Counts `record_bytes` again from the records, for one space or all (Limits, above) |

A request is made as a member in one of two ways:

```sh
# The invite, and a header that says who is holding the phone (nothing proves it):
curl "$API/v1/social" -H "Authorization: Bearer $INVITE" -H "X-Member: $MEMBER"

# A device token, which the server issued to one member's device:
curl -X POST "$API/v1/devices" -H "Authorization: Bearer $INVITE" -H 'Content-Type: application/json' \
  -d '{"member":"'"$MEMBER"'","name":"Theo'"'"'s iPhone","platform":"ios","build":1}'
curl -X POST "$API/v1/records/sync" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"since":0,"mutations":[{"id":"m1","op":"put","collection":"lift.days","key":"w0d1","own":true,"value":{"v":1}}]}'
```

- Every existing route takes both, for good. Records and media take both for now; when
  `recordsNeedDevice` is turned on in `api/index.ts` (with the app build that enrolls devices)
  they answer `403 device_required` to the invite.
- A sync request with mutations is one database transaction of a fixed list of statements: a
  lock on the space's row, one statement per mutation, and the pull. The SQL is in
  `src/records/rules.ts` and, word for word, in the contract.
- Photos are bytes in Postgres for now. `storeMedia` and `loadMedia` in `src/routes/media.ts` are
  the only code that touches them, so moving to object storage replaces those two bodies.
  `GET /admin/stats` says when: at 250 MB of `total.mediaBytes`.
- `MIN_BUILD` (optional, a positive integer) is sent as `minBuild` with every sync reply; an app
  with a lower build number stops writing and asks to be updated.

## Deploy

1. Vercel project with **Root Directory** `backend`, framework preset **Other**, Node.js 22.
   `vercel.json` pins region `sfo1`, routes every path to `api/index.ts`, serves `public/` and
   ships `schema.sql` with the function.
2. Environment variables:

   | Name | Value |
   |---|---|
   | `DATABASE_URL` | Neon connection string (`postgresql://…`). Queries go over Neon's HTTP driver. |
   | `ADMIN_TOKEN` | Random string, at least 24 characters. Guards `/admin/*`. |
   | `MIN_BUILD` | Optional. The lowest app build that may still write records. |

   The function refuses to start without `ADMIN_TOKEN` and one of `DATABASE_URL` or
   `PREVIEW_SEED` (below).
3. Nothing else: **the production build migrates the database.** The build command in
   `vercel.json` runs `npm run migrate` (`scripts/migrate.ts`) when `VERCEL_ENV` is `production`,
   and the build log then says `migrate: <n> of <m> statements applied, the rest were in place`.
   A statement whose table, column, index or sequence is already there is not run at all, so a
   deploy that brings no new schema takes no lock; what does run waits at most 3 seconds for a
   lock (`lock_timeout`), so a deploy that would stall live requests fails instead. A production build without
   `DATABASE_URL`, or whose migration fails, fails, and the deployment that was live stays live.
   Every other build (a preview, a branch) prints `not a production build: the schema is left
   alone` and never opens the database. `DATABASE_URL` must therefore be available to the
   **build** of the Production environment, not only to the function.

   The schema file only ever adds (`create … if not exists`, `alter table … add column if not
   exists`; `test/migrate.test.ts` enforces it and applies the file to a database from before),
   so the code that is still live keeps working while the new one is being built, and running the
   file again changes nothing. To run it by hand:

   ```sh
   DATABASE_URL='postgresql://…' npm run migrate
   curl -X POST "$API/admin/migrate" -H "Authorization: Bearer $ADMIN_TOKEN"   # the same, through the function
   ```

### Preview without a database

To try the app against real albums before the database exists, leave `DATABASE_URL` unset and
set `PREVIEW_SEED` to one space as JSON:

```json
{ "invite": "<uuid>.<secret, 32+ characters>",
  "space": { "name": "Theo & Iris", "members": [{ "name": "Theo" }, { "name": "Iris" }], "albumUrls": ["<share url>"] } }
```

The function then keeps Postgres in its own memory (`src/preview.ts`). The space, its people and
the invite are the same after every restart, and photos and places are the real thing, but
**likes, comments and edits are lost whenever the function restarts**, and two warm copies of
the function do not see each other's. The same goes for anything else written later: a space
made with `POST /v1/spaces` or `/admin/spaces`, an added album. `DATABASE_URL` wins when both are
set; remove `PREVIEW_SEED` once it is.

- The invite of a preview is the one in `PREVIEW_SEED`. `POST /admin/spaces/:id/invite` answers
  `409 conflict` there, because a rotated invite would be undone by the next restart: change the
  seed and redeploy instead.
- The `cursor` of `GET /v1/social` starts at the clock on every start, so a phone that kept its
  cursor across a restart still receives what is written afterwards.

## What the API adds to the architecture doc

The doc leaves these open; this is what the server does.

| Request | Reply |
|---|---|
| `PUT`/`DELETE /v1/likes/:photoKey` | `{ photo, member, on, at }` |
| `PUT`/`DELETE /v1/saves/:photoKey` | `{ photo, on, at }` |
| `PUT /v1/comments/:id` | the comment, `201` when created, `200` on a retry |
| `DELETE /v1/comments/:id` | the tombstone: `deleted: true`, `text: ""` |
| `PUT`/`DELETE /v1/comments/:id/like` | `{ comment, member, on }` |
| `PUT /v1/captions/:photoKey` | `{ photo, text, member, at }`, or `409 conflict` (below) |
| `PATCH /v1/space` | the space, as in `GET /v1/space` |
| `PATCH /v1/members/:id` | `{ id, name, handle, avatarKey }` |
| `POST /v1/albums` | `{ album: { id, title, count }, version }` after scraping it |
| `DELETE /v1/albums/:id` | `{ version }` — the album and its photos leave the space |
| `POST /v1/manifest/refresh` | `{ version, generatedAt, failed: [{ id, title, error }] }` |
| `POST /admin/migrate` | `{ statements, ran, steps }`: the schema's statements, how many of them were not yet in place and ran, and the one-time steps (`src/db/migrate.ts`) that ran |
| `GET /admin/stats` | `{ now, limits, total, spaces: [{ id, name, seq, records, liveRecords, recordBytes, media, mediaBytes, devices }] }` |
| `POST /admin/spaces/:id/invite` | `{ invite }` — a new invite; the old one stops working |

- Replies use the same object shapes as `GET /v1/social`.
- UUIDs are accepted in any case and always returned in lower case.
- `GET /v1/space` works without `X-Member`, so a phone that only has the invite can list the
  members and ask who is holding it. Every other route here needs it, or a device token.
- Everything under `/v1` except creating a space sits behind the credential: a path there that is
  not one of the API's is `401` without a good credential and `404 no_route` with one.
- A comment id is written once. Sending the same comment again returns it; a different comment
  under a used id is `409 conflict`. A deleted comment stays deleted.
- Repeating a write changes nothing, so it does not appear again in `GET /v1/social?since=`.
- `anniversary` is `YYYY-MM-DD` or `null`; `{ "anniversary": null }` takes the date away again.
  Handles are 1-30 letters, digits, dots or underscores.
- A caption may carry `age`: `{ "text": "…", "age": 5400000 }`, the milliseconds since it was
  typed by the phone's own count (absent means just now). A caption that was typed before the
  other member's current one is refused with `409 conflict` instead of replacing it, which is
  what happens to a write that sat in an outbox or is sent again after a lost reply. A member's
  own later write always lands, and `at` is when the caption was typed.
- `GET /v1/manifest` sends a strong `ETag` over the bytes it serves. It is not the `version`:
  the version names the photo list alone, while the tag also changes when an album is added,
  removed or renamed.
- `POST /v1/manifest/refresh` answers `200` when at least one album could be scraped. `failed`
  lists the others with the scraper's failure kind as `error` (`album_not_found`,
  `sign_in_required`, `http_error`, …); those ids are what `DELETE /v1/albums/:id` takes. When
  no album could be scraped it answers with the first failure, as `GET /v1/manifest` does for a
  first manifest.
- `POST /v1/albums` does not keep a new album whose first scrape fails. `DELETE /v1/albums/:id`
  asks Google nothing, keeps likes and comments (they belong to photo keys), answers `404` for an
  album the space does not have, and `{ "version": null }` when no manifest was built yet.
- Names, bios, comments and captions are trimmed. A NUL character or a lone surrogate (half an
  emoji) is `invalid_request`: Postgres cannot store either unchanged.
- Error codes: `invalid_request` 400, `invalid_album_url` 400, `unauthorized` 401, `forbidden` 403,
  `not_member` 403 (the invite is right, the `X-Member` is not in the space), `not_found` 404,
  `no_route` 404 (the path is not one of the API's), `conflict` 409, `rate_limited` 429,
  `daily_limit` 429 and `spaces_closed` 503 (`POST /v1/spaces`, see Limits),
  `google_unavailable` 502, `internal` 500. Records, media and devices add `device_required` 403,
  `sealed` 403, `quota` 409, `too_large` 413 and `unsupported_type` 415.
- Every error reply carries `Cache-Control: no-store`.
- A neighbour within 3 hours lends a photo its `place`, never its `lat`/`lng`.
