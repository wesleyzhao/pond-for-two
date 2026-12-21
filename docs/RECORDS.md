# Pond records: the wire contract

Every mini app in Pond keeps its data in **records**, and one endpoint moves them between the
phones: `POST /v1/records/sync`. This document is the whole contract for that endpoint and for the
three small things beside it: media bytes, devices, and the storage numbers an admin reads.

The backend and the Swift client (with its in-memory test server) are built from this page by
people who do not talk to each other. So everything that can be observed on the wire is decided
here: every field, status, limit, order and edge. If something observable is not on this page,
that is a defect in the page; section 10 says what to do then.

`docs/conformance/records.json` holds the same rules as scripted scenarios, and
`docs/conformance/README.md` says how to run them. An implementation is right when it passes them
and matches this page where they do not reach.

`docs/design/lean.md` (section 3) and `docs/design/platform.md` are where this design came from.
Where they and this page disagree, this page is right; section 9 lists each difference and why.
The decisions D2 and D3 of `docs/PLAN.md` are built in.

Contents: [0 Conventions](#0-conventions) · [1 Records](#1-records) ·
[2 Sync](#2-post-v1recordssync) · [3 Media](#3-media) · [4 Devices](#4-devices-and-credentials) ·
[5 Schema](#5-schema) · [6 Admin](#6-admin) · [7 Rules for clients](#7-rules-for-clients) ·
[8 Rules for values](#8-rules-for-values) · [9
Differences](#9-differences-from-the-design-documents) ·
[10 Questions](#10-questions-an-implementer-would-ask)

Three programs are named throughout:

- **the server**: `backend/`, the Hono app on Postgres.
- **the client**: the Swift code in the app that holds the outbox and the local copy.
- **the in-memory server**: the Swift test double the client's tests run against. It implements
  sections 1 to 3 with the same observable behaviour as the server. Section 2.6 says exactly what
  it may leave out.

## 0. Conventions

**Transport.** HTTPS. Request and reply bodies are JSON in UTF-8 unless a route says bytes. The
server parses a JSON body whatever the request's `Content-Type` says; clients send
`Content-Type: application/json`.

**Numbers.** "Integer" means a JSON number with no fraction and `0 <= n <= 9007199254740991`
(2^53 - 1) unless a field says otherwise. Clients write integers plainly (`1042`, never `1042.0`
or `1.042e3`). The server reads a whole number spelled with a fraction or an exponent as that
integer, because JavaScript's parser does; nothing depends on it.

**Time.** Every time is an integer, milliseconds since the Unix epoch, read from the server's
clock (`Deps.now`). Phones never send a time; they send an `age` (section 1.6).

**Ids.** Space, member, device and media ids are UUIDs. The server accepts them in any letter case
and always answers in lower case. Everything else that names something (collection, key, gate,
mutation id) is case-sensitive and compared byte for byte.

**Absent, not null.** A reply never contains `null` outside a record's `value`: an optional field
with nothing to say is left out. In a request, `null` is not the same as leaving the field out; it
is a wrong type and is refused like any other wrong type. The one exception is `pushToken` in
`PATCH /v1/devices/me`.

**Unknown fields** in a request body, in a mutation and in `notify` are ignored and not stored.
Unknown fields inside `value` are part of the value and are kept. Unknown query parameters are
ignored. Clients ignore fields in a reply that they do not know.

**Errors.** A request that fails as a whole is answered with the envelope the API already uses,
and nothing else in the body:

```json
{ "error": { "code": "invalid_request", "message": "body.since: must be a cursor from an earlier reply, or 0" } }
```

`code` is the contract. `message` is for people and logs: clients never parse it and its wording
may change. The codes used by the routes on this page:

| Status | Code | Meaning |
|---|---|---|
| 400 | `invalid_request` | The request is malformed. Sending it again unchanged will fail again. |
| 401 | `unauthorized` | No credential, or one the server does not know (wrong secret, unknown space, removed device, malformed token). |
| 403 | `not_member` | Invite form only: `X-Member` is present and is not a member of the space. |
| 403 | `forbidden` | The credential is good but may not do this (which case: see each route). |
| 403 | `device_required` | The route needs a device token and got the invite form. **New code.** |
| 403 | `sealed` | Media under a gate the caller has not opened. **New code.** |
| 404 | `not_found` | The media the request names is not there. |
| 404 | `no_route` | No such route (a wrong deployment, not a wrong request). |
| 409 | `conflict` | A media id is already used for other bytes. |
| 409 | `quota` | No room left for media. **New code.** |
| 413 | `too_large` | The body is over the route's size limit. **New code.** |
| 415 | `unsupported_type` | Media `Content-Type` is not an accepted one. **New code.** |
| 429 | `rate_limited` | The space spent its budget for this clock hour. |
| 500 | `internal` | The server failed. Nothing is known about whether the request was applied. |

The five new codes are added to `ErrorCode` in `backend/src/http.ts`. `too_large` and `quota` are
also used as the `code` of a rejected mutation (section 2.2), where they are not HTTP errors.

**Caching.** Every reply from the routes on this page carries `Cache-Control: no-store`, error
envelopes included, with one exception: a `200` from `GET /v1/media/:id` (section 3.2). The
simplest way to get this right is to set the header in `errorResponse` and in one middleware for
`/v1/records/*`, `/v1/media/*` and `/v1/devices*`.

**Order of checks.** When several things are wrong with one request, the answer is decided by the
first check that fails, in this order: the credential (`401`); `X-Member` names a member
(`403 not_member`); the route exists (`404 no_route`); the credential form the route needs
(`403 device_required`, then `403 forbidden`); then the route's own checks in the order its
section lists them. Everything under `/v1` sits behind the credential check, as it does in the
backend today, so an unknown path under `/v1` answers `401` without a good credential and
`404 no_route` only with one.

**Limits.** All in one place. Each is explained where it applies.

| What | Limit | Answer when over |
|---|---|---|
| Mutations in one request | 50 | `400 invalid_request` |
| Sync request body | 4,000,000 bytes | `413 too_large` |
| A value | 65,536 bytes (section 1.4) | mutation `rejected`, code `too_large` |
| Nesting inside a value | 32 levels | mutation `rejected`, code `invalid` |
| `collection`, `key`, `gate` | patterns in section 1.1 | mutation `rejected`, code `invalid` |
| Mutation `id` | pattern in section 2.1 | `400 invalid_request` |
| `notify` title, body, link | 100, 300, 500 UTF-16 code units | mutation `rejected`, code `invalid` |
| Live records in a space | 50,000 | mutation `rejected`, code `quota` |
| Bytes of live records held by a space | 20,000,000 for a trusted space, 5,000,000 for a public one (section 1.12) | mutation `rejected`, code `quota` |
| Bytes of live records held by all spaces | 100,000,000, of which the public spaces together may not fill the last 40,000,000 | mutation `rejected`, code `quota` |
| Writes by a space | 3,000 units per clock hour; a mutation costs 2, a media delete 1 (and each photo-feed write 1, as today) | `429 rate_limited` |
| Records in one reply | `limit` (1 to 500, default 500), and 1,000,000 bytes of values | `more: true` |
| A media object | 600,000 bytes | `413 too_large` |
| Media uploads by a space | 60 per clock hour | `429 rate_limited` |
| Media held by a space | 200,000,000 bytes for a trusted space, 25,000,000 for a public one | `409 quota` |
| Media held by all spaces | 350,000,000 bytes, of which the public spaces together may not fill the last 150,000,000 | `409 quota` |
| Media no record names | removed after 7 days | (silent) |
| Devices in a space | 20 | the least recently seen is removed |
| Enrollments by a space | 20 per clock hour | `429 rate_limited` |

A "clock hour" is the hour-aligned window `limitPerHour` already uses: it starts at
`now - (now % 3600000)`. A refused request has still spent its cost.

**Kinds of space.** Every space is `trusted` or `public` (`spaces.kind`; any other value counts as
public). A space made through `POST /v1/spaces`, which anyone can call, is public, and stays public
however old it gets. A space the operator made, and every space that existed before kinds did, is
trusted. A space that code from before kinds makes is public (the column's default). The operator can
change a space's kind at any time (`POST /admin/spaces/:id/kind`, backend/README.md); that is how
a real couple who joined through the app is given the trusted quotas. A public space has smaller
quotas of its own, and all public spaces together may fill the storage of all spaces only up to
its total less a **reserve**. So nothing strangers store can leave a trusted couple without room;
what they can do is fill the part the public spaces share, which then refuses every public space
that grows, until the operator makes room or marks a couple trusted.

The totals are checked in the statement that stores, against what is committed at that moment.
Public spaces that grow take turns at their pool (statement **public-turn**, section 2.4), so what
they hold together never passes it. A trusted space takes no turn, so when it stores at the same
moment as another space, each can see room the other is about to take, and the total over all
spaces can be passed by at most the writes in flight at once: 600,000 bytes for each upload, and
for each sync request up to 50 values of at most 65,536 bytes. A space's own quota is exact: the
writes of one space are taken one after the other.

The numbers of this table are the server's defaults. The operator can change the quotas by
environment variables (backend/README.md, "Limits"); the statements in this page print the
defaults. A client never relies on a number from this table, only on the codes.

## 1. Records

### 1.1 Identity

A record is identified by four things: **(space, collection, owner, key)**.

| Part | What it is |
|---|---|
| space | The caller's space. Never on the wire: the credential decides it. |
| `collection` | `<miniapp>.<name>`, for example `lift.days`. Must match `^[a-z][a-z0-9]{1,23}\.[a-z][a-z0-9-]{0,39}$`. Nothing is registered on the server: any name that matches works. |
| `owner` | A member id (lower-case UUID), or the empty string `""` for a record that belongs to the space. On the wire `owner` is always a string and always present. |
| `key` | Chosen by the client: a day (`2026-12-20`), a slot (`w0d1`), a UUID. Must match `^[A-Za-z0-9._:/-]{1,120}$`. |

So under one collection and key there can be up to three records in a couple's space: the
space's, Theo's and Iris's. They are unrelated to each other except through a gate.

A client never sends `owner`. It sends `own`: `true` addresses the caller's own record (owner =
the caller's member id), `false` or absent addresses the space's record (owner = `""`).

A `gate`, when a record has one, is a string that must match the key pattern
`^[A-Za-z0-9._:/-]{1,120}$`.

Keys, gates and collections are compared as bytes. A client that uses a UUID as a key writes it in
lower case.

Reserved names: collections that start with `conformance.` and mini-app parts that match
`^t[0-9a-z]{8}$` (for example `t3k9x0a2b.things`) are used by the conformance runners. No mini app
uses them.

### 1.2 The three rules

1. **Owner.** Only its owner writes an owned record. This needs no check: a write with
   `own: true` can only ever address the caller's own record. Any member can write a record of
   the space. Every member can *read* every record of the space, owned or not, except as rule 2
   says.
2. **Gate.** A record with a gate is read in full by its owner, and by any member who has a
   record of their own **in the same collection with the same gate** (under any key; a deleted
   one counts). Every other member receives it **sealed**: everything except `value`
   (section 1.9). Only an owned record can have a gate.
3. **Once.** A `once` record is written one time. A later write with a different value is
   refused and answered with the stored record. A gate implies once: a record with a gate is
   always `once`, whatever the mutation said. (Otherwise a member could post a blank, read the
   other's answer, then edit their own.)

`gate` and `once` are **fixed when the record is created**, that is, when the first put for that
identity is applied. They never change afterwards, not even by deleting the record and writing it
again.

### 1.3 The record on the wire

This one shape is used everywhere a record appears in a reply (`records`, and `record` inside a
result).

| Field | Type | Present | Meaning |
|---|---|---|---|
| `collection` | string | always | |
| `owner` | string | always | Member id, or `""` for the space's record. |
| `key` | string | always | |
| `gate` | string | only when the record has a gate | |
| `once` | boolean | always | `true` for every record with a gate. |
| `deleted` | boolean | always | `true`: this is a tombstone. |
| `sealed` | boolean | always | `true`: rule 2 hides the value from this caller. Never `true` on a tombstone. |
| `value` | object | exactly when `deleted` and `sealed` are both `false` | As it was written (section 1.4). |
| `notify` | object | when the record is not deleted and was last written with one | `{ "title", "body", "link" }`. Also present on a sealed record: it is the teaser. |
| `by` | string | always | Member id of whoever made the stored edit (the last applied put or delete). |
| `at` | integer | always | Time of the stored edit (section 1.6). Never decreases for a record. |
| `seq` | integer | always | The space counter's value when the record was last written or sent again (section 1.8). At least 1. |

A tombstone is `{ collection, owner, key, gate?, once, deleted: true, sealed: false, by, at, seq }`:
it has no `value` and no `notify`, for every caller, sealed or not.

A sealed record (the "stub") is
`{ collection, owner, key, gate, once: true, deleted: false, sealed: true, notify?, by, at, seq }`.

The order of the fields in the JSON is not part of the contract.

### 1.4 The value

- A JSON **object**. Arrays, strings, numbers, booleans and `null` are refused at the top level
  (`rejected`, `invalid`). `{}` is allowed.
- **Opaque.** The server never looks inside: not at `"v"`, not at media ids.
- **Size.** At most 65,536 bytes, measured as the UTF-8 length of the value written as compact
  JSON the way JavaScript's `JSON.stringify` writes it: no whitespace; strings escape only `"`,
  `\` and the characters below U+0020 (as `\b \f \n \r \t` or `\u00xx`); everything else,
  including `/` and non-ASCII text, is written literally; numbers in their shortest form that
  reads back the same. Over the limit: `rejected`, `too_large`.
- **Depth.** At most 32 levels of objects and arrays, counting the value itself as level 1.
  `{"a":{"b":1}}` has 2 levels; `{"a":[]}` has 2. Deeper: `rejected`, `invalid`.
- **Text.** No string and no object key, at any depth, may contain U+0000 or a surrogate that is
  not half of a pair. Otherwise: `rejected`, `invalid`. (Postgres cannot store the first and
  silently rewrites the second.)
- **What comes back.** The value is stored as `jsonb` and comes back *equal*, not identical: the
  order of an object's keys is not kept; a number comes back as the same number, possibly written
  differently (`1.0` as `1`, `1e3` as `1000`); if a key appears twice in one object, the last one
  is kept. Section 8 turns this into rules for mini apps.
- **Equality.** Two values are equal when they are equal as JSON data: objects with the same keys
  and equal values in any order, arrays with equal elements in the same order, numbers that are
  numerically equal (`1` equals `1.0`), strings with the same code points, `true`, `false`, `null`.
  This is Postgres `jsonb` equality; the in-memory server implements the same.

### 1.5 notify

Optional on a put. When present it must be an object with exactly these three strings, or the
mutation is `rejected`, `invalid`:

| Field | Length (UTF-16 code units, not trimmed) |
|---|---|
| `title` | 1 to 100 |
| `body` | 1 to 300 |
| `link` | 1 to 500 |

The same text rule as for values applies (no U+0000, no lone surrogate). Other fields in `notify`
are dropped. The server does not look at what `link` says.

`notify` is stored with the record and **replaced by every applied put**: a put without `notify`
clears it. A put that is `unchanged` or `conflict` does not touch it. A delete clears it.
The server sends no notifications itself; `notify` is what the other phone shows when the record
reaches it (section 7.6).

### 1.6 The time of an edit

The phone does not send a clock time. It sends `age`: how many milliseconds ago, by its own
reckoning, the user made the edit. The server computes

```
t = now - min(round(age), now)
```

where `now` is the server's clock when it starts processing the request (one value for the whole
request, the same one returned as `now` in the reply) and `round` rounds half up
(`Math.round`). So:

- `age` is a finite JSON number, `>= 0`, fractions allowed. Absent means 0. Negative, not a
  number, `null`, or too large to be a finite double (`1e999`): `rejected`, `invalid`.
- There is no upper bound. An age larger than the clock gives `t = 0`, never a negative time.
- Two phones never need to agree about what time it is; each only needs to count milliseconds
  between making an edit and sending it.

### 1.7 What a mutation does

A mutation is a `put` or a `delete` for one identity. The server takes them one at a time, in the
order of the request, each seeing the result of the ones before it. Each ends in exactly one
status:

| Status | Meaning | The space counter |
|---|---|---|
| `applied` | Stored. | goes up by exactly 1 |
| `unchanged` | What the mutation asks for is already so. Nothing was written. | does not move |
| `conflict` | Refused because of what is stored (rule 3, or a newer edit). Nothing was written. | does not move |
| `rejected` | Will never be accepted as sent. `code` says why: `invalid`, `too_large` or `quota`. Nothing was written. | does not move |

"The writer" below means the pair (member id, device id) of the caller; a caller using the invite
form has the device id `""`. "Stored" is the row with the mutation's identity, if any; "live"
means stored and not deleted.

**A put**, with `t` from section 1.6. First the checks that need no database, in this order (the
first that fails decides the message; the code is `invalid` unless said):

1. `op` is `"put"` or `"delete"`.
2. `collection` is a string matching its pattern.
3. `key` is a string matching its pattern.
4. `own`, if present, is a boolean.
5. `age`, if present, is a number `>= 0`.
6. `gate`, if present, is a string matching its pattern.
7. If `gate` is present, `own` is `true`.
8. `once`, if present, is a boolean.
9. `value` is present and is an object.
10. `value` obeys the depth and text rules.
11. `notify`, if present, is valid.
12. `value` is at most 65,536 bytes (code `too_large`).

Then, with the mutation's **effective once** = (`once` is `true`) or (`gate` is present), the first
row of this table that matches decides:

| # | Stored record | And | Status |
|---|---|---|---|
| 1 | none | the space already has 50,000 live records, or the record would take the space or all spaces over their bytes (section 1.12) | `rejected`, `quota` |
| 2 | none | | `applied`: the record is created with the mutation's gate and effective once |
| 3 | `once` | it is live, the mutation is effectively once, the gates are the same (both absent, or equal), and the values are equal | `unchanged` |
| 4 | `once` | anything else (other value, other gate, mutation not once, or the record is deleted) | `conflict` |
| 5 | not `once` | the mutation is effectively once | `rejected`, `invalid` (the rules of a record are fixed) |
| 6 | not `once`, live | the values are equal | `unchanged` |
| 7 | not `once` | stored `at` is greater than `t`, and the stored edit was not made by this writer | `conflict` |
| 8 | not `once`, deleted | the space already has 50,000 live records | `rejected`, `quota` |
| 9 | not `once` | the mutation grows what the space holds and would take it or all spaces over their bytes (section 1.12) | `rejected`, `quota` |
| 10 | not `once` | | `applied` |

When a put is applied:

- `value` becomes the mutation's value; `notify` becomes the mutation's notify, or nothing;
  `deleted` becomes `false`.
- `at` becomes `max(stored at, t)` (just `t` for a new record), so it never goes back.
- `by` becomes the caller's member id; the writer is remembered.
- `gate` and `once` are set on creation (row 2) and never changed after.
- The space counter goes up by 1 and the record's `seq` becomes the new counter value.
- **The gate bump.** If the mutation has a gate and created the record (row 2), every *live*
  record of *another owner* in the same collection with the same gate also gets that same new
  `seq`. Nothing else about those records changes. This is what makes the other member's sealed
  record arrive again, now readable, in the caller's next delta (in fact in the reply to this very
  request).

Notes on the table, each of which a scenario pins down:

- Row 7 is "the newer edit wins". A tie (`stored at == t`) is not a conflict: the one that arrives
  later is applied.
- Row 7's exception: an edit from the **same writer** as the stored edit is applied even when its
  `t` is older. The same phone's requests arrive in the order the user made the edits (section
  7.3), but `t` is "server clock on arrival minus age", and a first request held up by a cold start
  can get a later `t` than the second. Without the exception the user's own newer edit would lose
  to their older one. Two devices of one member are two writers.
- Row 6 comes before row 7: sending the stored value again is `unchanged` however old the
  mutation says it is, and whoever sends it. `notify` and `age` are not compared: a retry with a
  different notify is still `unchanged` and the stored notify stays.
- Row 4: a deleted `once` record stays deleted. Every later put gets `conflict` and the tombstone.
- Rows 5 and 9 on a deleted record: a record that was not `once` can be written again after a
  delete (if the edit is not older, row 7), and it is still not `once` and still has no gate.
- Row 3 needs the mutation to be effectively once: a put without `once` on a stored `once` record
  is `conflict` even when the value is equal. Clients always send the same flags for the same
  record, so this does not happen in practice; the rule keeps the table total.

**A delete.** The checks are 1 to 5 above. `gate`, `once`, `value` and `notify` on a delete are
ignored like unknown fields. Then:

| # | Stored record | And | Status |
|---|---|---|---|
| 1 | none | | `unchanged`, and nothing is stored: a delete never creates a tombstone |
| 2 | deleted | | `unchanged` |
| 3 | live | stored `at` is greater than `t`, and the stored edit was not made by this writer | `conflict` |
| 4 | live | | `applied` |

When a delete is applied:

- `deleted` becomes `true`; the stored value becomes `{}`; `notify` is cleared.
- `at` becomes `max(stored at, t)`; `by` becomes the caller; the writer is remembered.
- `gate` and `once` stay.
- The space counter goes up by 1 and the record's `seq` becomes the new value. There is **no gate
  bump** on a delete.
- **Media goes with it** (section 3.5): media uploaded for this collection and key is deleted, by
  every uploader when the record is the space's, by the owner only when the record is owned.

A delete works the same on a `once` or gated record as on any other: `once` forbids rewriting, not
removing. A member can only ever delete the space's records and their own (rule 1), never the
other member's.

A deleted gated record still counts as "the caller has a record under that gate" for rule 2: a
member who posted, read the other's answer and then deleted their own keeps reading the other's.

### 1.8 seq and the space counter

Every space has a counter, `spaces.seq`, a `bigint` that starts at 0.

- An applied mutation adds exactly 1 to it, in the same database transaction that writes the
  record, and the record written (and the records the gate bump sends again) take the new value as
  their `seq`.
- Nothing else changes the counter. `unchanged`, `conflict`, `rejected`, pulls, media and devices
  do not move it.
- So within a space `seq` values are handed out in the order writes are committed, with no gaps
  that could later be filled: once a reader has seen the counter at N, no record will ever appear
  with a `seq` of N or less that the reader has not been sent. **A cursor never skips a row.**
- Several records share a `seq` only through the gate bump: the record a gated put created and
  the other owners' records it revealed.

A **cursor** is a value of the space counter. `since` in a request is the cursor of the previous
reply; 0 means "I have nothing".

### 1.9 Who sees what

For a caller with member id `me`, a record is **sealed** when all of these hold:

- it has a gate,
- its owner is not `me`,
- it is not deleted,
- and there is no record (live or deleted) in the same space and collection with the same gate
  whose owner is `me`.

A sealed record is sent without `value` and with `sealed: true`. Everything else is sent as it is.
The member who made a record always reads it in full. A record of the space is never sealed (it
cannot have a gate).

This is decided when the reply is built, from what is stored at that moment. A record sent sealed
is sent again in full after the caller posts under the gate, because the gate bump gave it a new
`seq`.

### 1.10 The pull

Every reply to a sync request carries the **delta**: the records that changed after `since`, as
the caller may see them. With `C` = the space counter after this request's mutations:

1. **Candidates** are the stored records with `seq > since`, except that tombstones are left out
   when `since` is 0 (a phone with nothing has nothing to delete).
2. They are **ordered** by `seq`, then `collection`, then `owner`, then `key`, each compared as
   bytes, ascending. (So the space's record, owner `""`, sorts before owned ones.)
3. The **page** is the first `limit` candidates in that order (`limit` from the request, default
   500), then cut down by the **byte budget**: walking the page in order, a candidate is kept
   while the values of the candidates before it add up to less than 1,000,000 bytes. The first
   candidate is always kept. Sealed records and tombstones count 0 bytes; any other counts the
   byte length of its value as Postgres prints it (`octet_length(value::text)`).
4. **Records with one seq stay together.** With `last` = the `seq` of the last candidate kept by
   step 3, the reply's `records` are *all* candidates with `seq <= last`, in order. So a reply can
   hold more than `limit` records, by at most the size of one gate group minus one.
5. `more` is `true` when a candidate with `seq > last` exists, else `false`. When there are no
   candidates at all, `records` is empty and `more` is `false`.
6. `cursor` is `last` when `more` is `true`, and `C` when `more` is `false`.

A client keeps asking with the returned cursor while `more` is `true`. Each record changed after
`since` is delivered once along that chain, unless it changes again meanwhile (then it is delivered
again with its new `seq`, which is harmless: the client keeps the one with the higher `seq`).

Things that follow, and that an implementer should not be surprised by:

- `cursor >= since` always, except in a reset reply.
- Every record in `records` has `since < seq <= cursor`.
- The reply to a request with mutations contains the records those mutations wrote (they have
  `seq > since`), unless paging cut them off. The client does not depend on that: `results`
  carries each one too.
- A pull from 0 that needs several pages uses `since > 0` from the second page on, so later pages
  can contain tombstones, including tombstones of records the phone never had. The client ignores
  a tombstone for a record it does not hold.
- The byte budget exists because the host limits a reply to about 4.5 MB: 500 records of 64 KB
  would be 32 MB. With it a reply's values stay under 1,000,000 bytes plus one value plus one
  gate group.

### 1.11 Reset

If the database is ever restored from an older copy, the phones may hold cursors from a future
the server no longer has. The server detects that and says so:

- Let `B` = the space counter **before** this request's mutations are applied. If `since > B`, the
  reply is a **reset reply**: `reset: true`, `cursor: 0`, `more: false`, `records: []`.
- The mutations are still applied as usual and `results` is as usual. (`B` is read before them so
  that a phone's own writes cannot push the counter past its stale cursor and hide the problem.)
- On a reset reply the client handles `results` as always, then drops everything it holds from
  the server (records and cursor), **keeps its outbox**, and pulls again from 0 (section 7.2).

In every other reply `reset` is `false`.

A restore that leaves the counter *ahead* of a phone's cursor cannot be seen this way (the phone
simply receives what is there from its cursor on). That is accepted: see section 10.

### 1.12 Quotas and rate limits

- **Write budget.** Before anything is applied, a sync request with `n >= 1` mutations spends
  `2 * n` units from the space's `writes:<spaceId>` bucket (the bucket the photo feed's writes
  already use), limit 3,000 per clock hour. If the bucket is then over 3,000 the whole request is
  answered `429 rate_limited` and **no mutation is applied**. The units stay spent. Every mutation
  in the list counts, including ones that will turn out `unchanged`, `conflict` or `rejected`.
  A request with no mutations spends nothing and is never rate limited.
- **Live records.** A space holds at most 50,000 live (not deleted) records. A put that would
  create a record, or bring a deleted one back, when the space already has 50,000 is `rejected`
  with code `quota`. Tombstones do not count. Puts to live records and deletes always work.
- **Record bytes.** The bytes of a live record are the length of its value plus its notify, as
  JSON text the way Postgres prints `jsonb`. `spaces.record_bytes` holds the sum for a space: an
  applied put adds what it grows the record by (what it shrinks it by is taken off), an applied
  delete takes off the record's bytes, and it never goes below 0 (records from before the column
  existed were never added). A put that grows it is `rejected` with code `quota` when the space
  would then hold more than 20,000,000 bytes (5,000,000 for a public space), or all spaces
  together more than 100,000,000, or, for a public space, all public spaces together more than
  60,000,000: the last 40,000,000 are kept for the trusted spaces (section 0, kinds of space).
  A put that does not grow is never refused for bytes; deletes always work. Code from before the
  count (after a rollback) leaves it too high or too low; `POST /admin/recount` counts it again.
- Units are counted per space, not per member or device.

### 1.13 Ordering guarantees

- Mutations of one request are applied in list order; a later one sees the effect of an earlier
  one (put then delete of the same record in one request: both `applied`, two seqs).
- A request is applied atomically: either every mutation's outcome is committed and the reply
  describes it, or (on a `5xx` or a lost connection) the client cannot know, and the outcome is
  either all of them or none. It is never a part.
- Requests of one space that carry mutations are applied one after the other (section 2.4).
  Requests from one phone are applied in the order they arrive; a phone sends one at a time
  (section 7.3).
- `results[i]` answers `mutations[i]`.
- `records` is ordered as section 1.10 says.

### 1.14 Sending something twice

There is no stored list of mutation ids. Doing a mutation again is safe because of what it says:

- A put whose value is what is stored: `unchanged` (rows 3 and 6). No new `seq`, cursor unmoved,
  the stored record is returned.
- A delete of something deleted or absent: `unchanged`.
- A put that was applied, was then overwritten by the other member, and is now sent again by the
  first phone's retry: its `t` is older than the stored edit and the writer differs, so it is
  `conflict`, not applied a second time. Both phones end with the newer value.
- The same retry when it was the *same writer* who overwrote it (two edits from one phone, the
  first sent twice): the outbox is strictly ordered (section 7.3), so the retry of the first is
  always followed by the second, and the end state is the second edit.

The mutation `id` is only a label that ties a result to its mutation within one request and
reply. It need not be unique across requests and the server does not remember it.

### 1.15 minBuild

Every sync reply carries `minBuild`, an integer, 0 unless the server's environment variable
`MIN_BUILD` is set to a positive integer (read at start; anything else counts as 0). A client
whose build number is lower shows "Update Pond" and stops sending mutations (section 7.7). The
server does not enforce it: it does not know the caller's build when deciding a request.

## 2. POST /v1/records/sync

One round trip pushes the phone's outbox and pulls what changed. A request with no mutations is a
plain pull.

### 2.1 Request

Headers: `Authorization` (section 4), and `X-Member` with the invite form. Body: a JSON object.

| Field | Type | Required | Meaning |
|---|---|---|---|
| `since` | integer | yes | The `cursor` of the previous reply, or 0 for "everything". |
| `limit` | integer, 1 to 500 | no, default 500 | The page size of section 1.10. The app never sends it; tests do. |
| `mutations` | array of 0 to 50 mutations | no, default `[]` | Oldest first. |

A mutation is a JSON object:

| Field | Type | Required | Meaning |
|---|---|---|---|
| `id` | string matching `^[A-Za-z0-9._:-]{1,64}$` | yes | Names this mutation in the reply. No two mutations of one request have the same id. The app uses a UUID. |
| `op` | `"put"` or `"delete"` | yes | |
| `collection` | string, pattern of section 1.1 | yes | |
| `key` | string, pattern of section 1.1 | yes | |
| `own` | boolean | no, default `false` | `true`: the caller's own record. `false`: the space's record. |
| `age` | number, `>= 0` | no, default 0 | Milliseconds since the user made the edit (section 1.6). |
| `gate` | string, pattern of section 1.1 | no; put only | Needs `own: true`. Implies `once`. |
| `once` | boolean | no, default `false`; put only | |
| `value` | object (section 1.4) | yes for a put | |
| `notify` | object (section 1.5) | no; put only | |

What is wrong with the **envelope** fails the whole request with `400 invalid_request`: the body is
not JSON or not an object; `since` is missing or not an integer; `limit` is present and not an
integer from 1 to 500; `mutations` is present and not an array, or has more than 50 entries; an
entry is not an object, or has no `id` matching the pattern; two entries have the same `id`.
These are checked in that order.

What is wrong **inside a mutation** (anything else) rejects that mutation alone: it gets a result
with `status: "rejected"`, and the others are applied as if it were not there. The split is this
way round because a result needs an `id` to be addressed to.

### 2.2 Reply

`200` with a JSON object. Every field is always present.

| Field | Type | Meaning |
|---|---|---|
| `cursor` | integer | Send this as `since` next time (section 1.10). 0 in a reset reply. |
| `more` | boolean | `true`: there is more after `cursor`; ask again now. |
| `reset` | boolean | `true`: the server does not know the cursor it was sent (section 1.11). |
| `minBuild` | integer | Section 1.15. |
| `now` | integer | The server's clock for this request, the one `age` was subtracted from. |
| `results` | array of results | One per mutation, in the order of the request. `[]` for a plain pull. |
| `records` | array of records (section 1.3) | The delta, ordered as section 1.10 says. |

A result:

| Field | Type | Present | Meaning |
|---|---|---|---|
| `id` | string | always | The mutation's `id`. |
| `status` | `"applied"`, `"unchanged"`, `"conflict"` or `"rejected"` | always | Section 1.7. |
| `code` | `"invalid"`, `"too_large"` or `"quota"` | only when `rejected` | Why. |
| `message` | string | only when `rejected` | For people and logs. Names the field, like `collection: must be <miniapp>.<name>`. |
| `record` | record (section 1.3) | `applied`: always. `conflict`: always. `unchanged`: when a record is stored (that is, always for a put, and for a delete of a tombstone; not for a delete of nothing). `rejected`: never. | The record with the mutation's identity **as it is stored after this mutation**. |

The `record` of a result is always the caller's own record or the space's, so it is never sealed:
it has `sealed: false` and, unless it is a tombstone, its `value`.

When a later mutation of the same request changes the same record again, the earlier result's
`record` shows the state after the earlier mutation, not the final one.

### 2.3 Requests that fail as a whole

Checked in this order. In every case except `500`, nothing was applied.

| # | Status | Code | When |
|---|---|---|---|
| 1 | 401 | `unauthorized` | Section 4.2. |
| 2 | 403 | `not_member` | Invite form, `X-Member` present and not a member of the space. |
| 3 | 403 | `device_required` | Invite form, once records need a device token (section 4.3). |
| 4 | 403 | `forbidden` | Invite form without `X-Member`. |
| 5 | 413 | `too_large` | The body is longer than 4,000,000 bytes. (Above about 4.5 MB the host answers `413` itself, without the envelope. Clients go by the status.) |
| 6 | 400 | `invalid_request` | The envelope is wrong (section 2.1). Costs nothing from the write budget. |
| 7 | 429 | `rate_limited` | The write budget is spent (section 1.12). |
| 8 | 500 | `internal` | The server failed. The mutations were applied all together or not at all; the client cannot tell which and sends the request again (section 1.14). |

### 2.4 How the server applies a request

In this order:

1. Resolve the credential into a caller (section 4.2) and require a member.
2. Read the clock once: `now`. It is the one value the rest of the request uses: the hour of the
   write budget, the time ages are subtracted from, and the `now` of the reply (section 1.6).
   Read the body. Longer than 4,000,000 bytes: `413`.
3. Parse it and check the envelope: `400`.
4. If there are `n >= 1` mutations, spend `2 * n` from `writes:<spaceId>` with `limitPerHour`
   (limit 3,000): `429`.
5. Check each mutation on its own (the twelve checks of section 1.7). One that fails gets its
   `rejected` result here and takes no further part.
6. Run **one** database transaction, a fixed list of statements (the only kind the Neon HTTP
   driver offers, and one database round trip):
   - statement **lock**, when the request has at least one mutation;
   - the two statements **public-turn** with key 506001, when at least one mutation that passed step 5 is a put;
   - for each mutation that passed step 5, in order, statement **put** or statement **delete**;
   - statement **delta**.
7. Build the reply from the rows.

The transaction runs at Postgres's default isolation, `READ COMMITTED`, and that matters.

Statement **lock**: `$1` is the space id.

```sql
select seq from spaces where id = $1 for no key update
```

Statements **public-turn**: `$1` is the space id, `<key>` 506001 for records, 506002 for media.

```sql
select set_config('lock_timeout', '5s', true) from spaces where id = $1 and kind is distinct from 'trusted'
select pg_advisory_xact_lock(<key>) from spaces where id = $1 and kind is distinct from 'trusted'
```

For a trusted space they find no row and do nothing. For a public one they make the transaction
wait, at most 5 seconds, until no other public space is growing the same pool, and hold that
until it ends. Because the statements that check the pool come after, under `READ COMMITTED`
they see what the public space before it stored. The space's own row lock comes first, and no
one holding the turn waits for another space's row, so the two never wait for each other in a
circle. A wait that runs out fails the request with `500`, and the client sends it again.

Statement **lock** does two jobs. Its row is `B`, the counter before this request's writes, which decides `reset`
(section 1.11). And it makes requests with mutations wait for each other, one space at a time:
under `READ COMMITTED` each later statement of the transaction sees everything the request before
it committed. Without it, two phones writing one record at the same moment would each decide from
a snapshot that does not contain the other's write. A plain pull takes no lock: its single
statement reads one consistent snapshot, and the counter and the records in it agree.

The lock is `for no key update`, not `for update`, on purpose. It is the lock an update of `seq`
takes anyway, so requests with mutations still wait for each other. It does not block statements
that only need the space row to go on existing: an insert into `media`, `likes`, `comments` or
`devices` checks its foreign key with a key-share lock, which `for update` would make wait. With
`for update` a media upload (its sweep holds old media rows, then its insert waits for the space
row) and a sync (holds the space row, then its delete waits for those media rows) could wait for
each other, and Postgres would end one of them with a deadlock error.

Statement **put**: `$1` space id, `$2` collection, `$3` owner (the caller's member id when `own`,
else `''`), `$4` key, `$5` gate or null, `$6` effective once, `$7` the value as JSON text
(`JSON.stringify`), `$8` notify as JSON text of exactly `{title, body, link}` or null, `$9` the
edit's time `t`, `$10` the caller's member id, `$11` the caller's device id or `''`.

```sql
with existing as (
  select gate, once, deleted, value, notify, edited_at, edited_by, edited_device, seq
  from records
  where space_id = $1 and collection = $2 and owner = $3 and key = $4
),
growth as (
  select octet_length($7::jsonb::text) + coalesce(octet_length($8::jsonb::text), 0)
         - coalesce((select case when deleted then 0
                                 else octet_length(value::text) + coalesce(octet_length(notify::text), 0) end
                     from existing), 0) as bytes
),
verdict as (
  select case
    when e.seq is null then
      case when (select count(*) from records where space_id = $1 and not deleted) >= 50000
           then 'quota'
           when (select bytes from growth) > 0
         and ((select record_bytes from spaces where id = $1) + (select bytes from growth)
                > case when (select kind is distinct from 'trusted' from spaces where id = $1) then 5000000 else 20000000 end
              or (select coalesce(sum(record_bytes), 0) from spaces) + (select bytes from growth) > 100000000
              or (select kind is distinct from 'trusted' from spaces where id = $1)
                 and (select coalesce(sum(record_bytes), 0) from spaces where kind is distinct from 'trusted') + (select bytes from growth)
                     > 60000000) then 'full'
           else 'applied' end
    when e.once then
      case when not e.deleted and $6::boolean and e.gate is not distinct from $5::text
                and e.value = $7::jsonb
           then 'unchanged' else 'conflict' end
    when $6::boolean then 'invalid'
    when not e.deleted and e.value = $7::jsonb then 'unchanged'
    when e.edited_at > $9::bigint
         and not (e.edited_by = $10::text and e.edited_device = $11::text) then 'conflict'
    when e.deleted
         and (select count(*) from records where space_id = $1 and not deleted) >= 50000
      then 'quota'
    when (select bytes from growth) > 0
         and ((select record_bytes from spaces where id = $1) + (select bytes from growth)
                > case when (select kind is distinct from 'trusted' from spaces where id = $1) then 5000000 else 20000000 end
              or (select coalesce(sum(record_bytes), 0) from spaces) + (select bytes from growth) > 100000000
              or (select kind is distinct from 'trusted' from spaces where id = $1)
                 and (select coalesce(sum(record_bytes), 0) from spaces where kind is distinct from 'trusted') + (select bytes from growth)
                     > 60000000) then 'full'
    else 'applied'
  end as status
  from (select 1) one left join existing e on true
),
clock as (
  update spaces set seq = seq + 1, record_bytes = greatest(0, record_bytes + (select bytes from growth))
  where id = $1 and (select status from verdict) = 'applied'
  returning seq
),
written as (
  insert into records (space_id, collection, owner, key, gate, once, value, notify, deleted,
                       edited_at, edited_by, edited_device, seq)
  select $1, $2, $3, $4, $5::text, $6::boolean, $7::jsonb, $8::jsonb, false,
         $9::bigint, $10::text, $11::text, clock.seq
  from clock
  on conflict (space_id, collection, owner, key) do update set
    value = excluded.value, notify = excluded.notify, deleted = false,
    edited_at = greatest(records.edited_at, excluded.edited_at),
    edited_by = excluded.edited_by, edited_device = excluded.edited_device, seq = excluded.seq
  returning gate, once, deleted, value, notify, edited_at, edited_by, seq
),
revealed as (
  update records r set seq = clock.seq
  from clock
  where r.space_id = $1 and r.collection = $2 and r.gate = $5::text
    and r.owner <> $3 and not r.deleted
  returning 1
)
select v.status, s.gate, s.once, s.deleted, s.value, s.notify, s.edited_at, s.edited_by, s.seq
from verdict v
left join (
  select gate, once, deleted, value, notify, edited_at, edited_by, seq from written
  union all
  select gate, once, deleted, value, notify, edited_at, edited_by, seq from existing
  where (select status from verdict) in ('unchanged', 'conflict')
) s on true
```

It returns exactly one row. `status` is `applied`, `unchanged`, `conflict`, `quota`, `full` or
`invalid`; the last three become `rejected`, `full` with the code `quota` and the others with
their own. The other columns are the stored record after the mutation, or all null when there is
nothing to show (`quota`, `full`, `invalid`). `growth` is how many bytes the put adds to what the
space holds (less than 0 when it shrinks a record), and `clock` adds it to `spaces.record_bytes`
(section 1.12). The `on conflict` branch
leaves `gate` and `once` alone on purpose. `revealed` is the gate bump: `$5` is null unless the
mutation has a gate, and a mutation with a gate is only ever `applied` when it creates the
record.

Statement **delete**: `$1` space id, `$2` collection, `$3` owner, `$4` key, `$5` the edit's time
`t`, `$6` the caller's member id, `$7` the caller's device id or `''`.

```sql
with existing as (
  select gate, once, deleted, value, notify, edited_at, edited_by, edited_device, seq
  from records
  where space_id = $1 and collection = $2 and owner = $3 and key = $4
),
verdict as (
  select case
    when e.seq is null or e.deleted then 'unchanged'
    when e.edited_at > $5::bigint
         and not (e.edited_by = $6::text and e.edited_device = $7::text) then 'conflict'
    else 'applied'
  end as status
  from (select 1) one left join existing e on true
),
clock as (
  update spaces set seq = seq + 1,
    record_bytes = greatest(0, record_bytes
      - (select octet_length(value::text) + coalesce(octet_length(notify::text), 0) from existing))
  where id = $1 and (select status from verdict) = 'applied'
  returning seq
),
written as (
  update records r set deleted = true, value = '{}'::jsonb, notify = null,
    edited_at = greatest(r.edited_at, $5::bigint), edited_by = $6::text,
    edited_device = $7::text, seq = clock.seq
  from clock
  where r.space_id = $1 and r.collection = $2 and r.owner = $3 and r.key = $4
  returning r.gate, r.once, r.deleted, r.value, r.notify, r.edited_at, r.edited_by, r.seq
),
swept as (
  delete from media m
  where m.space_id = $1 and m.collection = $2 and m.key = $4
    and ($3 = '' or m.owner::text = $3) and exists (select 1 from written)
  returning 1
)
select v.status, s.gate, s.once, s.deleted, s.value, s.notify, s.edited_at, s.edited_by, s.seq
from verdict v
left join (
  select gate, once, deleted, value, notify, edited_at, edited_by, seq from written
  union all
  select gate, once, deleted, value, notify, edited_at, edited_by, seq from existing
  where (select status from verdict) in ('unchanged', 'conflict')
) s on true
```

One row again; `status` is `applied`, `unchanged` or `conflict`, and the record columns are all
null for a delete of nothing.

From a put's or delete's row, the result's `record` is built as: `collection` and `key` from the
mutation, `owner` = `$3`, `gate` (left out when null), `once`, `deleted`, `sealed: false`,
`value` (left out when `deleted`), `notify` (left out when null or `deleted`), `by` = `edited_by`,
`at` = `edited_at`, `seq`.

Statement **delta**: `$1` space id, `$2` the caller's member id, `$3` `since`, `$4` `limit`.

```sql
with head as (
  select r.seq, r.collection, r.owner, r.key,
         case when r.deleted or v.sealed then 0 else octet_length(r.value::text) end as bytes
  from records r
  cross join lateral (
    select (r.gate is not null and r.owner <> $2 and not r.deleted and not exists (
      select 1 from records m
      where m.space_id = r.space_id and m.collection = r.collection
        and m.gate = r.gate and m.owner = $2)) as sealed
  ) v
  where r.space_id = $1 and r.seq > $3::bigint and not (r.deleted and $3::bigint = 0)
  order by r.seq, r.collection, r.owner, r.key
  limit $4::int
),
ranked as (
  select seq, coalesce(sum(bytes) over (order by seq, collection, owner, key
                                        rows between unbounded preceding and 1 preceding), 0) as before
  from head
),
cut as (select max(seq) as last from ranked where before < 1000000)
select s.seq as counter,
       (select last from cut) as last,
       exists (select 1 from records x
               where x.space_id = $1 and x.seq > (select last from cut)
                 and not (x.deleted and $3::bigint = 0)) as more,
       coalesce((
         select json_agg(json_build_object(
                  'collection', r.collection, 'owner', r.owner, 'key', r.key, 'gate', r.gate,
                  'once', r.once, 'deleted', r.deleted, 'sealed', v.sealed,
                  'value', case when r.deleted or v.sealed then null else r.value end,
                  'notify', case when r.deleted then null else r.notify end,
                  'by', r.edited_by, 'at', r.edited_at, 'seq', r.seq)
                order by r.seq, r.collection, r.owner, r.key)
         from records r
         cross join lateral (
           select (r.gate is not null and r.owner <> $2 and not r.deleted and not exists (
             select 1 from records m
             where m.space_id = r.space_id and m.collection = r.collection
               and m.gate = r.gate and m.owner = $2)) as sealed
         ) v
         where r.space_id = $1 and r.seq > $3::bigint and r.seq <= (select last from cut)
           and not (r.deleted and $3::bigint = 0)), '[]'::json) as records
from spaces s where s.id = $1
```

One row: `counter` is `C`; `last` is null when there are no candidates; `more`; and `records` is
the page as JSON, in order. Each record still has `gate`, `value` and `notify` as null where they
do not apply: the server drops those three fields when null before sending (only at the top level
of a record, never inside a value). The text columns are declared `collate "C"` (section 5), which
is what makes `order by` compare bytes.

The reply is then:

- `B` = the **lock** row's `seq` when the request had mutations, else `counter`.
- If `since > B`: `{ cursor: 0, more: false, reset: true, minBuild, now, results, records: [] }`.
- Else: `{ cursor: more ? last : counter, more, reset: false, minBuild, now, results, records }`.

Postgres returns `bigint` columns as strings through the Neon driver; `counter`, `last`,
`edited_at` and `seq` are parsed with the existing `dbInt`.

If **delta** returns no row, the space was deleted after the credential was checked: answer
`401 unauthorized`.

How the body's length is found is the server's choice (a `Content-Length` over the limit may be
refused without reading; otherwise the bytes read are counted); the answer is the same.

### 2.5 Worked examples

The space is Theo (`0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01`) and Iris
(`e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02`). Its counter stands at 1040 when the examples begin, and
they follow one another: each starts from the state the one before left. Every reply below was
produced by running these exact requests against an implementation of the statements above.
Values come back with their keys in another order; that is section 1.4 at work.

**Example 1. A plain pull.** Theo sends:

```json
{ "since": 1040 }
```

Reply `200`:

```json
{
  "cursor": 1040,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786000000,
  "results": [],
  "records": []
}
```

Nothing changed after 1040, so the cursor is the counter, still 1040.

**Example 2. A put.** Theo sends:

```json
{
  "since": 1040,
  "mutations": [
    { "id": "6f1c0e3a-52b7-4d0e-9a51-7e7f6f0f8a11", "op": "put", "collection": "lift.days",
      "key": "w0d1", "own": true,
      "value": { "v": 1, "date": "2026-12-20", "note": "felt strong", "ex": {}, "add": [], "log": [] },
      "age": 5400 } ]
}
```

Reply `200`:

```json
{
  "cursor": 1041,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786000000,
  "results": [
    { "id": "6f1c0e3a-52b7-4d0e-9a51-7e7f6f0f8a11", "status": "applied",
      "record": { "collection": "lift.days", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
        "key": "w0d1", "once": false, "deleted": false, "sealed": false,
        "value": { "v": 1, "ex": {}, "add": [], "log": [], "date": "2026-12-20",
          "note": "felt strong" },
        "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797785994600, "seq": 1041 } } ],
  "records": [
    { "collection": "lift.days", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "key": "w0d1",
      "once": false, "deleted": false, "sealed": false,
      "value": { "v": 1, "ex": {}, "add": [], "log": [], "date": "2026-12-20", "note": "felt strong" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797785994600, "seq": 1041 } ]
}
```

The counter went from 1040 to 1041 and the record took it as its `seq`. `at` is `now` minus the
5,400 ms of `age`. The record is in `results` and, because its `seq` is after `since`, also in
`records`.

**Example 3. A retry.** Theo sends:

```json
{
  "since": 1040,
  "mutations": [
    { "id": "6f1c0e3a-52b7-4d0e-9a51-7e7f6f0f8a11", "op": "put", "collection": "lift.days",
      "key": "w0d1", "own": true,
      "value": { "v": 1, "date": "2026-12-20", "note": "felt strong", "ex": {}, "add": [], "log": [] },
      "age": 9400 } ]
}
```

Reply `200`:

```json
{
  "cursor": 1041,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786004000,
  "results": [
    { "id": "6f1c0e3a-52b7-4d0e-9a51-7e7f6f0f8a11", "status": "unchanged",
      "record": { "collection": "lift.days", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
        "key": "w0d1", "once": false, "deleted": false, "sealed": false,
        "value": { "v": 1, "ex": {}, "add": [], "log": [], "date": "2026-12-20",
          "note": "felt strong" },
        "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797785994600, "seq": 1041 } } ],
  "records": [
    { "collection": "lift.days", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "key": "w0d1",
      "once": false, "deleted": false, "sealed": false,
      "value": { "v": 1, "ex": {}, "add": [], "log": [], "date": "2026-12-20", "note": "felt strong" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797785994600, "seq": 1041 } ]
}
```

The reply to example 2 was lost, so the phone sends the same mutation again four seconds later,
with the `since` it still has. The value is what is stored: `unchanged`, same `seq`, same `at`,
and the counter did not move. The record is in `records` only because the phone asked from 1040.

**Example 4. A newer-wins conflict, part 1: the edit that will stay.** Iris sends:

```json
{
  "since": 1041,
  "mutations": [
    { "id": "a1", "op": "put", "collection": "grocery.items",
      "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09",
      "value": { "v": 1, "name": "Oat milk", "done": true }, "age": 800 } ]
}
```

Reply `200`:

```json
{
  "cursor": 1042,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786064000,
  "results": [
    { "id": "a1", "status": "applied",
      "record": { "collection": "grocery.items", "owner": "",
        "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09", "once": false, "deleted": false,
        "sealed": false, "value": { "v": 1, "done": true, "name": "Oat milk" },
        "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786063200, "seq": 1042 } } ],
  "records": [
    { "collection": "grocery.items", "owner": "", "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09",
      "once": false, "deleted": false, "sealed": false,
      "value": { "v": 1, "done": true, "name": "Oat milk" },
      "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786063200, "seq": 1042 } ]
}
```

A record of the space (`owner` is `""`), written by Iris: `by` is her id.

**Example 5. A newer-wins conflict, part 2: an older edit arrives late.** Theo sends:

```json
{
  "since": 1041,
  "mutations": [
    { "id": "b7", "op": "put", "collection": "grocery.items",
      "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09",
      "value": { "v": 1, "name": "Oat milk (2 cartons)", "done": false }, "age": 95000 } ]
}
```

Reply `200`:

```json
{
  "cursor": 1042,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786094000,
  "results": [
    { "id": "b7", "status": "conflict",
      "record": { "collection": "grocery.items", "owner": "",
        "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09", "once": false, "deleted": false,
        "sealed": false, "value": { "v": 1, "done": true, "name": "Oat milk" },
        "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786063200, "seq": 1042 } } ],
  "records": [
    { "collection": "grocery.items", "owner": "", "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09",
      "once": false, "deleted": false, "sealed": false,
      "value": { "v": 1, "done": true, "name": "Oat milk" },
      "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786063200, "seq": 1042 } ]
}
```

Theo renamed the item 95 seconds ago while offline. That is `now - 95000 = 1797785999000`,
before the stored edit (`1797786063200`), and the stored edit is not his: `conflict`. Nothing was
written, the counter stays at 1042, and `record` is what is stored. His phone drops its edit and
shows Iris's.

**Example 6. A once conflict, part 1: the first write.** Theo sends:

```json
{
  "since": 1042,
  "mutations": [
    { "id": "c1", "op": "put", "collection": "questions.days", "key": "2026-12-20", "once": true,
      "value": { "v": 1, "question": "q-014", "pack": "starters",
        "text": "What small thing made you smile this week?" } } ]
}
```

Reply `200`:

```json
{
  "cursor": 1043,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786095000,
  "results": [
    { "id": "c1", "status": "applied",
      "record": { "collection": "questions.days", "owner": "", "key": "2026-12-20", "once": true,
        "deleted": false, "sealed": false,
        "value": { "v": 1, "pack": "starters",
          "text": "What small thing made you smile this week?", "question": "q-014" },
        "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797786095000, "seq": 1043 } } ],
  "records": [
    { "collection": "questions.days", "owner": "", "key": "2026-12-20", "once": true, "deleted": false,
      "sealed": false,
      "value": { "v": 1, "pack": "starters", "text": "What small thing made you smile this week?",
        "question": "q-014" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797786095000, "seq": 1043 } ]
}
```

Both phones pick today's question when they open. Theo's gets there first.

**Example 7. A once conflict, part 2: the second write.** Iris sends:

```json
{
  "since": 1042,
  "mutations": [
    { "id": "c2", "op": "put", "collection": "questions.days", "key": "2026-12-20", "once": true,
      "value": { "v": 1, "question": "q-201", "pack": "starters",
        "text": "Which meal would you eat every day?" } } ]
}
```

Reply `200`:

```json
{
  "cursor": 1043,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786097000,
  "results": [
    { "id": "c2", "status": "conflict",
      "record": { "collection": "questions.days", "owner": "", "key": "2026-12-20", "once": true,
        "deleted": false, "sealed": false,
        "value": { "v": 1, "pack": "starters",
          "text": "What small thing made you smile this week?", "question": "q-014" },
        "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797786095000, "seq": 1043 } } ],
  "records": [
    { "collection": "questions.days", "owner": "", "key": "2026-12-20", "once": true, "deleted": false,
      "sealed": false,
      "value": { "v": 1, "pack": "starters", "text": "What small thing made you smile this week?",
        "question": "q-014" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797786095000, "seq": 1043 } ]
}
```

Iris's phone picked another question. The record is `once`: `conflict`, however new her edit is,
and `record` is the question both phones now show.

**Example 8. A sealed pair, part 1: Iris answers first.** Iris sends:

```json
{
  "since": 1043,
  "mutations": [
    { "id": "d1", "op": "put", "collection": "questions.answers", "key": "2026-12-20", "own": true,
      "gate": "2026-12-20", "value": { "v": 1, "question": "q-014", "text": "The heron by the pond." },
      "notify": { "title": "Iris", "body": "answered today's question",
        "link": "pond://questions/2026-12-20" },
      "age": 1200 } ]
}
```

Reply `200`:

```json
{
  "cursor": 1044,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786397000,
  "results": [
    { "id": "d1", "status": "applied",
      "record": { "collection": "questions.answers", "owner": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02",
        "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false,
        "sealed": false,
        "value": { "v": 1, "text": "The heron by the pond.", "question": "q-014" },
        "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
          "title": "Iris" },
        "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786395800, "seq": 1044 } } ],
  "records": [
    { "collection": "questions.answers", "owner": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02",
      "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false, "sealed": false,
      "value": { "v": 1, "text": "The heron by the pond.", "question": "q-014" },
      "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
        "title": "Iris" },
      "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786395800, "seq": 1044 } ]
}
```

Iris's view of her own record: in full. The mutation did not say `once`; the gate made it so.

**Example 9. A sealed pair, part 2: Theo pulls before he has answered.** Theo sends:

```json
{ "since": 1043 }
```

Reply `200`:

```json
{
  "cursor": 1044,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797786417000,
  "results": [],
  "records": [
    { "collection": "questions.answers", "owner": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02",
      "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false, "sealed": true,
      "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
        "title": "Iris" },
      "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786395800, "seq": 1044 } ]
}
```

Theo's view of the same record: `sealed`, no `value`, but with `notify` (his phone can say
"Iris answered today's question") and with `by`, `at` and `seq`.

**Example 10. A sealed pair, part 3: Theo answers.** Theo sends:

```json
{
  "since": 1044,
  "mutations": [
    { "id": "d2", "op": "put", "collection": "questions.answers", "key": "2026-12-20", "own": true,
      "gate": "2026-12-20",
      "value": { "v": 1, "question": "q-014", "text": "Your terrible pun at breakfast." },
      "notify": { "title": "Theo", "body": "answered today's question",
        "link": "pond://questions/2026-12-20" },
      "age": 700 } ]
}
```

Reply `200`:

```json
{
  "cursor": 1045,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797787017000,
  "results": [
    { "id": "d2", "status": "applied",
      "record": { "collection": "questions.answers", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
        "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false,
        "sealed": false,
        "value": { "v": 1, "text": "Your terrible pun at breakfast.", "question": "q-014" },
        "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
          "title": "Theo" },
        "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797787016300, "seq": 1045 } } ],
  "records": [
    { "collection": "questions.answers", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
      "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false, "sealed": false,
      "value": { "v": 1, "text": "Your terrible pun at breakfast.", "question": "q-014" },
      "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
        "title": "Theo" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797787016300, "seq": 1045 },
    { "collection": "questions.answers", "owner": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02",
      "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false, "sealed": false,
      "value": { "v": 1, "text": "The heron by the pond.", "question": "q-014" },
      "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
        "title": "Iris" },
      "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786395800, "seq": 1045 } ]
}
```

One applied mutation, one step of the counter: 1045. Theo's new record has it, and so does
Iris's record, which the gate bump sends again. It arrives in this same reply, now in full, with
its `at` unchanged. Two records share `seq` 1045; they are ordered by owner.

**Example 11. A sealed pair, part 4: Iris pulls.** Iris sends:

```json
{ "since": 1044 }
```

Reply `200`:

```json
{
  "cursor": 1045,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797787037000,
  "results": [],
  "records": [
    { "collection": "questions.answers", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
      "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false, "sealed": false,
      "value": { "v": 1, "text": "Your terrible pun at breakfast.", "question": "q-014" },
      "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
        "title": "Theo" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797787016300, "seq": 1045 },
    { "collection": "questions.answers", "owner": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02",
      "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false, "sealed": false,
      "value": { "v": 1, "text": "The heron by the pond.", "question": "q-014" },
      "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
        "title": "Iris" },
      "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786395800, "seq": 1045 } ]
}
```

Iris's view after: Theo's answer in full (she has a record under the gate), and her own again
with its new `seq`. Her phone shows a notification for Theo's record and none for her own (`by`
is her).

**Example 12. A delete, part 1.** Theo sends:

```json
{
  "since": 1045,
  "mutations": [
    { "id": "e1", "op": "delete", "collection": "grocery.items",
      "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09", "age": 300 } ]
}
```

Reply `200`:

```json
{
  "cursor": 1046,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797787057000,
  "results": [
    { "id": "e1", "status": "applied",
      "record": { "collection": "grocery.items", "owner": "",
        "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09", "once": false, "deleted": true,
        "sealed": false, "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797787056700,
        "seq": 1046 } } ],
  "records": [
    { "collection": "grocery.items", "owner": "", "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09",
      "once": false, "deleted": true, "sealed": false, "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
      "at": 1797787056700, "seq": 1046 } ]
}
```

The record becomes a tombstone: `deleted`, no `value`, no `notify`, a new `seq`, and `by` and `at`
of the delete.

**Example 13. A delete, part 2: the other phone.** Iris sends:

```json
{ "since": 1045 }
```

Reply `200`:

```json
{
  "cursor": 1046,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797787077000,
  "results": [],
  "records": [
    { "collection": "grocery.items", "owner": "", "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09",
      "once": false, "deleted": true, "sealed": false, "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
      "at": 1797787056700, "seq": 1046 } ]
}
```

Iris's phone receives the tombstone and removes the item.

**Example 14. A reset.** Iris sends:

```json
{
  "since": 5000,
  "mutations": [
    { "id": "f1", "op": "put", "collection": "grocery.items",
      "key": "7c2d9e4f-1a3b-4c5d-8e6f-0a1b2c3d4e5f",
      "value": { "v": 1, "name": "Lemons", "done": false } } ]
}
```

Reply `200`:

```json
{
  "cursor": 0,
  "more": false,
  "reset": true,
  "minBuild": 0,
  "now": 1797787077000,
  "results": [
    { "id": "f1", "status": "applied",
      "record": { "collection": "grocery.items", "owner": "",
        "key": "7c2d9e4f-1a3b-4c5d-8e6f-0a1b2c3d4e5f", "once": false, "deleted": false,
        "sealed": false, "value": { "v": 1, "done": false, "name": "Lemons" },
        "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797787077000, "seq": 1047 } } ],
  "records": []
}
```

Suppose the database was restored from a backup and Iris's phone still holds cursor 5000. The
counter was 1046 before this request, and 5000 is past it: `reset`, cursor 0, no records. Her
mutation was applied all the same (`seq` 1047). Her phone handles the result, forgets what it
held, keeps its outbox and pulls from 0:

**Example 15. Paging, page 1.** Iris sends:

```json
{ "since": 0, "limit": 2 }
```

Reply `200`:

```json
{
  "cursor": 1043,
  "more": true,
  "reset": false,
  "minBuild": 0,
  "now": 1797787077000,
  "results": [],
  "records": [
    { "collection": "lift.days", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "key": "w0d1",
      "once": false, "deleted": false, "sealed": false,
      "value": { "v": 1, "ex": {}, "add": [], "log": [], "date": "2026-12-20", "note": "felt strong" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797785994600, "seq": 1041 },
    { "collection": "questions.days", "owner": "", "key": "2026-12-20", "once": true, "deleted": false,
      "sealed": false,
      "value": { "v": 1, "pack": "starters", "text": "What small thing made you smile this week?",
        "question": "q-014" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797786095000, "seq": 1043 } ]
}
```

A pull from 0 with a page of 2 (the app uses the default, 500). The grocery item deleted in
example 12 is not here: a pull from 0 leaves tombstones out, and `seq` 1042 no longer belongs to
any record. `more` is `true`, so the cursor is the last `seq` sent, 1043.

**Example 16. Paging, page 2.** Iris sends:

```json
{ "since": 1043, "limit": 2 }
```

Reply `200`:

```json
{
  "cursor": 1045,
  "more": true,
  "reset": false,
  "minBuild": 0,
  "now": 1797787077000,
  "results": [],
  "records": [
    { "collection": "questions.answers", "owner": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
      "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false, "sealed": false,
      "value": { "v": 1, "text": "Your terrible pun at breakfast.", "question": "q-014" },
      "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
        "title": "Theo" },
      "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", "at": 1797787016300, "seq": 1045 },
    { "collection": "questions.answers", "owner": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02",
      "key": "2026-12-20", "gate": "2026-12-20", "once": true, "deleted": false, "sealed": false,
      "value": { "v": 1, "text": "The heron by the pond.", "question": "q-014" },
      "notify": { "body": "answered today's question", "link": "pond://questions/2026-12-20",
        "title": "Iris" },
      "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", "at": 1797786395800, "seq": 1045 } ]
}
```

The two answers share `seq` 1045 and travel together.

**Example 17. Paging, page 3.** Iris sends:

```json
{ "since": 1045, "limit": 2 }
```

Reply `200`:

```json
{
  "cursor": 1047,
  "more": false,
  "reset": false,
  "minBuild": 0,
  "now": 1797787077000,
  "results": [],
  "records": [
    { "collection": "grocery.items", "owner": "", "key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09",
      "once": false, "deleted": true, "sealed": false, "by": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
      "at": 1797787056700, "seq": 1046 },
    { "collection": "grocery.items", "owner": "", "key": "7c2d9e4f-1a3b-4c5d-8e6f-0a1b2c3d4e5f",
      "once": false, "deleted": false, "sealed": false,
      "value": { "v": 1, "done": false, "name": "Lemons" }, "by": "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02",
      "at": 1797787077000, "seq": 1047 } ]
}
```

`since` is no longer 0, so this page does contain the tombstone at 1046; a phone that never held
that record ignores it. `more` is `false`, so the cursor is the counter, 1047, and the phone is up
to date.

### 2.6 The in-memory server

The Swift test double implements sections 1, 2 and 3 so that the client's tests and the
conformance scenarios get the same answers from it as from the server. Precisely:

- It is driven at the level of this contract: a caller (a member id and a device id, `""` by
  default), a request as JSON, and back a status and a JSON reply (or bytes, for media). It has no
  credentials and no devices: it never answers `401`, `403 not_member`, `403 device_required`
  or the `403 forbidden` of the credential-form check. The `403 forbidden` of section 3.3
  (a member deleting another member's upload) is a rule about members, and it does answer that.
- Its clock is supplied by the test.
- It implements every rule of section 1, the envelope checks of section 2.1, the write and media
  budgets, the quotas, reset, paging by `limit` with records of one `seq` kept together, and all
  of section 3 including the sweep.
- It may leave out: the 4,000,000-byte body limit (it has no body), the 1,000,000-byte page
  budget, `Cache-Control`, the quotas of record bytes (it has no Postgres to measure with) and
  the reserves the public spaces may not fill, and the smaller quotas of public spaces.
- It measures a value's size with its own compact serialisation, which can differ from the
  server's by a few bytes (Foundation escapes `/`, for one). It must accept what is at most
  60,000 bytes and refuse what is over 70,000 by the server's measure; in between either answer is
  acceptable from the in-memory server, and no scenario looks there.
- Its limits are properties a test can lower, so that the 50,000-record quota and the media
  quotas can be tested with small numbers.

## 3. Media

Photos a record refers to are stored as bytes in Postgres, in the `media` table, and served by
the API. A media object is identified by (space, id), where the id is a UUID the client makes up.
The bytes never change while the id exists. A deleted id can be uploaded again with other bytes
(the server keeps no memory of deleted ids), so a client makes a new UUID for every upload and
never uploads under an id it has used before; that is what lets a phone keep a fetched copy for
ever.

The caller for all three routes is a member, with the same credentials as for records
(section 4.3).

### 3.1 PUT /v1/media/:id

```
PUT /v1/media/7d0e4b1a-3c59-4f6e-a0b7-2f1c9d8e6a45?collection=daily.posts&key=2026-12-20&gate=2026-12-20
Content-Type: image/heic

<the bytes>
```

| Part | Rule |
|---|---|
| `:id` | A UUID, chosen by the client at random. |
| `collection` | Query parameter, required, the collection pattern. |
| `key` | Query parameter, required, the key pattern. |
| `gate` | Query parameter, optional, the key pattern. `gate=` with nothing after it is invalid. |
| `Content-Type` | Exactly `image/heic` or `image/jpeg`, after trimming spaces and ignoring letter case. No parameters: `image/jpeg; q=1` is refused. The server does not look at the bytes. |
| Body | The raw bytes, 1 to 600,000 of them. |

`collection`, `key` and `gate` must be the ones of the record that will name the media
(section 3.4); the uploader is the caller.

Checked in this order:

| # | Status | Code | When |
|---|---|---|---|
| 1 | 401, 403 | | As for sync: rows 1 to 4 of section 2.3. |
| 2 | 400 | `invalid_request` | `:id` is not a UUID. |
| 3 | 400 | `invalid_request` | `collection` or `key` is missing or does not match; `gate` is present and does not match. |
| 4 | 429 | `rate_limited` | The space has made more than 60 uploads this clock hour. Every request that gets this far spends 1 from `media:<spaceId>`, whatever happens to it next. |
| 5 | 415 | `unsupported_type` | The content type is not one of the two. |
| 6 | 400 | `invalid_request` | The body is empty. |
| 7 | 413 | `too_large` | The body is longer than 600,000 bytes. |
| 8 | 409 | `conflict` | The id is already used in this space for other bytes. |
| 9 | 409 | `quota` | The id is new and storing it would take the space over 200,000,000 bytes of media (25,000,000 for a public space), or all spaces together over 350,000,000, or, for a public space, all public spaces together over 200,000,000 (section 0, kinds of space). |

Success:

- `201` `{ "id": "<id, lower case>", "size": <bytes> }`: stored.
- `200` with the same body: this id already holds **these same bytes** (same SHA-256). Nothing is
  changed: the first upload's uploader, collection, key, gate and content type stay, whatever
  this request said and whoever sent it. This is what makes an upload safe to send twice.

Storing is one transaction of five statements: the two statements **public-turn** of section 2.4
with key 506002 (`$1` the space id), then these three. With `$1` = `now - 604800000`:

Statement **media-sweep**:

```sql
delete from media m
where m.created_at < $1
  and not exists (
    select 1 from records r
    where r.space_id = m.space_id and r.collection = m.collection and r.key = m.key
      and r.owner in ('', m.owner::text) and not r.deleted)
```

Statement **media-insert**: `$1` space id, `$2` media id, `$3` the caller's member id, `$4`
collection, `$5` key, `$6` gate or null, `$7` content type (lower case), `$8` size, `$9` SHA-256
of the bytes in lower-case hex, `$10` the bytes, `$11` `now`.

```sql
insert into media (space_id, id, owner, collection, key, gate, content_type, size, sha256, body, created_at)
select $1, $2, $3, $4, $5, $6, $7, $8::int, $9, decode($10, 'base64'), $11
where (select coalesce(sum(size), 0) from media where space_id = $1) + $8::int
      <= case when (select kind is distinct from 'trusted' from spaces where id = $1) then 25000000 else 200000000 end
  and (select coalesce(sum(size), 0) from media) + $8::int <= 350000000
  and (not (select kind is distinct from 'trusted' from spaces where id = $1)
       or (select coalesce(sum(m.size), 0) from media m join spaces s on s.id = m.space_id where s.kind is distinct from 'trusted') + $8::int
          <= 200000000)
on conflict (space_id, id) do nothing
returning id
```

Statement **media-check**: `$1` space id, `$2` media id.

```sql
select sha256, size from media where space_id = $1 and id = $2
```

Then: **media-insert** returned a row: `201`. Else **media-check** returned no row: `409 quota`.
Else its `sha256` differs from this upload's: `409 conflict`. Else `200` with the stored `size`.

Here the bytes cross to the database as base64 text (`$10`) and are decoded there, which works
the same on PGlite and through the Neon HTTP driver. How the bytes cross is the server's own
business; a binary parameter is as good if both drivers take it.

### 3.2 GET /v1/media/:id

| # | Status | Code | When |
|---|---|---|---|
| 1 | 401, 403 | | As for sync: rows 1 to 4 of section 2.3. |
| 2 | 400 | `invalid_request` | `:id` is not a UUID. |
| 3 | 404 | `not_found` | The space has no media with this id. |
| 4 | 403 | `sealed` | The media has a gate and the caller may not read it yet. |

The caller may read a media object when **any** of these holds:

- it has no gate;
- the caller uploaded it;
- the caller has a record of their own (live or deleted, under any key) in the media's
  collection with the media's gate.

That is rule 2 of section 1.2, with the media's uploader in the place of the record's owner.

`200`: the body is the bytes, with

```
Content-Type: image/heic            (as uploaded)
Content-Length: 184213
Cache-Control: private, max-age=31536000, immutable
```

The server sends no `ETag`, ignores `If-None-Match` and `Range`, and always answers with the
whole body. Reads are not rate limited.

Statement **media-read**: `$1` space id, `$2` media id, `$3` the caller's member id.

```sql
with found as (
  select m.content_type, m.body,
         (m.gate is null or m.owner = $3::uuid or exists (
            select 1 from records r
            where r.space_id = m.space_id and r.collection = m.collection
              and r.gate = m.gate and r.owner = $3::text)) as readable
  from media m where m.space_id = $1 and m.id = $2)
select content_type, readable, case when readable then encode(body, 'base64') end as body
from found
```

### 3.3 DELETE /v1/media/:id

| # | Status | Code | When |
|---|---|---|---|
| 1 | 401, 403 | | As for sync: rows 1 to 4 of section 2.3. |
| 2 | 400 | `invalid_request` | `:id` is not a UUID. |
| 3 | 429 | `rate_limited` | Spends 1 from `writes:<spaceId>` (the budget of section 1.12). |
| 4 | 403 | `forbidden` | The media exists and another member uploaded it. |

`204` with no body when the media was deleted, and also when there was nothing with that id.

Statement **media-delete**: `$1` space id, `$2` media id, `$3` the caller's member id.

```sql
with gone as (
  delete from media where space_id = $1 and id = $2 and owner = $3::uuid returning 1)
select exists (select 1 from gone) as deleted,
       exists (select 1 from media where space_id = $1 and id = $2) as existed
```

`existed` is read from the snapshot before the delete. `403` when `existed and not deleted`.

### 3.4 What "a record names this media" means

The server never reads a value, so it cannot know which media ids a record mentions. Instead each
media row carries an address given at upload: its **collection**, **key** and **gate**, and its
**owner** (the member who uploaded it).

> A record **names** a media object when the record is live, is in the same space, has the same
> collection and the same key, and its owner is `""` or the media's uploader.

So media uploaded by Iris for `daily.posts` / `2026-12-20` is named by Iris's record there
and by the space's record there, and not by Theo's. Consequences:

- The media is uploaded **before** the record exists. It must be (section 7.4).
- Any number of media objects can have the same address: a post with a back photo and a selfie
  uploads two.
- The media's gate is whatever the upload said. The server does not compare it with the record's
  gate. A client that leaves it off for a gated record has uploaded a photo that either member
  can fetch by id; ids only travel inside values, so the seal on the record still hides it, but
  the rule for clients is: same collection, same key, same gate as the record.
- Inside the value, a media object is referred to by its id as a lower-case UUID string
  (section 8).

### 3.5 When media is removed

1. **With its record.** An applied delete of a record removes, in the same statement, every media
   object with that collection and key whose uploader is the record's owner, or any uploader when
   the record is the space's (statement **delete**, `swept`).
2. **When no record names it.** On every upload that reaches the database, the first statement
   (**media-sweep**) deletes, in all spaces, media with `created_at < now - 604800000` (7 days)
   that no record names. It runs before the quota check, so the room it frees counts. Media
   exactly 7 days old stays; one millisecond older goes.
3. **By its uploader**, with `DELETE`.
4. With the space or the member, through the foreign keys.

A put that replaces a record's value does not remove media the old value mentioned: while a live
record is at that address, everything uploaded for the address stays.

## 4. Devices and credentials

Until now a request named its member in an `X-Member` header that nothing proves. A device token
replaces that: it is issued to one member's device, and the server derives the member from it.

### 4.1 The two credential forms

| Form | Headers | Who it is |
|---|---|---|
| **Invite** | `Authorization: Bearer <spaceId>.<secret>` and, optionally, `X-Member: <memberId>` | The space, and whichever member the header claims. |
| **Device** | `Authorization: Bearer <spaceId>.<deviceId>.<secret>` | The space and the member the device was enrolled for. `X-Member` is ignored completely: it is not read, not even to check that it is well formed. |

The `Authorization` header must match `^Bearer (\S+)$`. The token is split on `.`:

- two parts, `<uuid>.<non-empty>`: the invite form;
- three parts, `<uuid>.<uuid>.<non-empty>`: the device form;
- anything else: `401 unauthorized`.

Secrets are 32 random bytes written as base64url without padding (43 characters, so no dots).
The server keeps only `sha256(secret)` in lower-case hex, for invites and for devices, and
compares digests in constant time.

### 4.2 From credential to caller

Every `/v1/*` route starts by resolving the credential into

```ts
interface Caller { spaceId: string; memberId: string | null; deviceId: string | null }
```

**Invite form** (unchanged from today):

1. Look up the space. Unknown space, or the secret's digest differs: `401 unauthorized`.
2. If `X-Member` is present and is not the id of a member of this space (which includes not being
   a UUID at all): `403 not_member`.
3. Caller = `{ spaceId, memberId: <X-Member, lower case> or null, deviceId: null }`.

**Device form**:

1. Look up the device row by (space id, device id). No row, or the secret's digest differs:
   `401 unauthorized`. A removed device has no row, so a removed device gets `401` like any
   unknown token.
2. Caller = `{ spaceId, memberId: <the device's member>, deviceId }`.
3. If the device's `seen_at` is older than `now - 3600000`, set it to `now`. So a device costs at
   most one extra write an hour.

For records, "the writer" (section 1.7) is `(memberId, deviceId ?? '')`.

### 4.3 Which route takes which form

| Route | Invite, no `X-Member` | Invite with `X-Member` | Device |
|---|---|---|---|
| `POST /v1/spaces` | (no credential at all, as today) | | |
| `GET /v1/space` | yes | yes | yes |
| `POST /v1/devices` | yes | yes | `403 forbidden` |
| `GET /v1/devices`, `PATCH /v1/devices/me`, `DELETE /v1/devices/:id` | `403 device_required` | `403 device_required` | yes |
| Photo routes (`/v1/manifest`, `/v1/social` and everything else that exists today) | as today (`403 forbidden` where a member is needed) | yes | yes |
| `POST /v1/records/sync`, `/v1/media/:id`, **now** | `403 forbidden` | yes | yes |
| `POST /v1/records/sync`, `/v1/media/:id`, **once the app enrolls devices (PR 9)** | `403 device_required` | `403 device_required` | yes |

- The photo routes accept both forms for good.
- The change in the last two rows is one setting in `Deps`: `recordsNeedDevice`, `false` until
  PR 9 turns it on where the production `Deps` are built. It is a setting and not a constant so
  that the server's tests run the scenarios both ways. When it is `true`, the check for the form
  comes before the check for a member, so the invite form gets `device_required` with or without
  `X-Member`. An invite whose `X-Member` is a stranger still gets `not_member` first (section 0,
  order of checks).
- The conformance scenarios cover both settings: a runner says which one its server has
  (`header-auth` or `device-only`).

### 4.4 POST /v1/devices

Enrolls a device for a member. Needs the invite form; `X-Member` is not needed and, when present,
only has to pass the membership check of section 4.2.

Request body:

| Field | Type | Required | Rule |
|---|---|---|---|
| `member` | string | yes | UUID of the member this device belongs to. |
| `name` | string | yes | For people: "Theo's iPhone". Trimmed of leading and trailing white space, then 1 to 60 UTF-16 code units; no U+0000, no lone surrogate. Stored trimmed. |
| `platform` | string | yes | Matches `^[a-z0-9-]{1,20}$`. The app sends `ios`. |
| `build` | integer | no, default 0 | The app's build number. |

Checked in this order:

| # | Status | Code | When |
|---|---|---|---|
| 1 | 401 | `unauthorized` | Section 4.2. |
| 2 | 403 | `not_member` | `X-Member` present and not a member. |
| 3 | 403 | `forbidden` | The credential is a device token: enrolling needs the invite. |
| 4 | 400 | `invalid_request` | Body not a JSON object; then `member`, `name`, `platform`, `build` in that order. |
| 5 | 429 | `rate_limited` | More than 20 enrollments by this space this clock hour (`enroll:<spaceId>`, cost 1). |
| 6 | 403 | `not_member` | `member` is not a member of this space. |

`201`:

```json
{
  "device": {
    "id": "c2a7f0de-6b1d-4e0b-9f57-0a4f2f6f3b90",
    "member": "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01",
    "name": "Theo's iPhone",
    "platform": "ios",
    "build": 202612200512,
    "createdAt": 1797786000000,
    "seenAt": 1797786000000,
    "current": true
  },
  "token": "5d0c3c1e-8a52-4f0b-9a57-6c2f3f1b7e10.c2a7f0de-6b1d-4e0b-9f57-0a4f2f6f3b90.pX3…43 characters"
}
```

- The server makes the device id (random UUID) and the secret. The token is returned this once
  and can never be read again.
- `current` is `true` here: the device described is the one the returned token belongs to.
- **Not idempotent.** Every successful call makes a new device. A phone that lost the reply
  enrolls again; the row it never used can be removed in Settings, or falls off the end as below.
- **At most 20 devices in a space.** After the insert, in the same transaction, if the space has
  more than 20 devices, all but the 20 most recently seen are deleted (order: `seen_at`
  descending, then `created_at` descending, then `id` ascending). Enrollment is never refused for
  being the 21st: a couple locked out by old rows would have no way back in.

Statement **device-enroll**: `$1` new device id, `$2` space id, `$3` `member` (lower case), `$4`
SHA-256 of the secret in hex, `$5` name (trimmed), `$6` platform, `$7` build, `$8` `now`.

```sql
insert into devices (id, space_id, member_id, secret_hash, name, platform, build, created_at, seen_at)
select $1, $2, m.id, $4, $5, $6, $7, $8, $8 from members m where m.space_id = $2 and m.id = $3
returning id, member_id, name, platform, build, created_at, seen_at
```

No row: `403 not_member` (check 6).

Statement **device-evict**: `$1` space id.

```sql
delete from devices where space_id = $1 and id in (
  select id from devices where space_id = $1 order by seen_at desc, created_at desc, id offset 20)
```

### 4.5 GET /v1/devices

Device form only. `200`:

```json
{ "devices": [ { "id": "…", "member": "…", "name": "Theo's iPhone", "platform": "ios",
                 "build": 202612200512, "createdAt": 1797786000000, "seenAt": 1797789600000,
                 "current": true } ] }
```

All devices of the space, both members', ordered by `createdAt` ascending, then `id`. `current`
is `true` for the caller's own device and `false` for the others. A device object is always these
eight fields; the secret and the push token are never returned.

### 4.6 PATCH /v1/devices/me

Device form only. Changes the caller's own device. Body:

| Field | Type | Rule |
|---|---|---|
| `name` | string | As in 4.4. |
| `build` | integer | |
| `pushToken` | string or `null` | 1 to 200 printable ASCII characters without spaces (`^[\x21-\x7e]{1,200}$`), or `null` to clear it. Stored in `devices.push_token`; nothing reads it yet. |

At least one of the three must be present, or `400 invalid_request`; then they are checked in the
order of the table. Fields left out keep their value. Every successful call also sets `seen_at`
to `now`. `200`: `{ "device": { … } }`, the eight fields, `current: true`.

The app calls it after an update, when its build number differs from the one the server has.

### 4.7 DELETE /v1/devices/:id

Device form only. **Either member's device may remove any device of the space**, its own
included. `400 invalid_request` when `:id` is not a UUID; otherwise `204` with no body, whether
or not there was such a device in this space.

The row is deleted. From then on the removed device's token gets `401 unauthorized` on every
route. Records it wrote are untouched. Not rate limited.

### 4.8 What else is true of devices

- Rotating the invite (`POST /admin/spaces/:id/invite`) does not sign devices out: they have
  their own secrets.
- Removing a member removes their devices (foreign key).
- A device token and the invite are different secrets: the token cannot enroll devices, and the
  invite cannot (after PR 9) read or write records.
- Not built now, on purpose: push (the nullable `push_token` column is the whole of it), an
  announcement when a device enrolls, and approval of a new device by an existing one.
- Only the methods and paths listed on this page exist. Anything else under `/v1` is
  `404 no_route`.

### 4.9 On the phone

The app starts using device tokens in PR 9; until then it uses the invite form. From PR 9:

- The invite and the device token are kept in the Keychain, behind a `SecretStore` protocol
  (`KeychainSecretStore` with `kSecAttrAccessibleAfterFirstUnlock`, so background refresh can read
  them; `FileSecretStore` in tests and on Linux). Neither is written to the session document or to
  any other plain file.
- The app enrolls once, when the user answers "Who's holding this phone?": `POST /v1/devices`
  with that member, the device's name, `platform: "ios"` and its build number. It stores the
  token and uses it for every request from then on, the photo routes included. It sends no
  `X-Member` with a device token.
- On `401` for a device token it enrolls again once with the invite and the same member
  (section 7.5).
- After an update it sends its new build number with `PATCH /v1/devices/me`.
- Settings lists the space's devices (`GET /v1/devices`) with a Remove button
  (`DELETE /v1/devices/:id`).

## 5. Schema

This block stands, as it is, in `backend/src/db/schema.sql`. It was appended to the end of that
file, and what was added later comes after it. It keeps the file's rules: only
`create ... if not exists` and `alter table ... add column if not exists`; no procedural blocks;
every statement ends with `;` at the end of a line and no other line does (the migration splits
on that). It has been applied on PGlite to a database holding today's schema, and then the whole
file twice more, without error.

```sql
-- Records (docs/RECORDS.md). A space's counter hands out seq, so a cursor never skips a row.
alter table spaces add column if not exists seq bigint not null default 0;

create table if not exists devices (
  id uuid primary key,
  space_id uuid not null references spaces (id) on delete cascade,
  member_id uuid not null references members (id) on delete cascade,
  secret_hash text not null,
  name text not null,
  platform text not null,
  build bigint not null default 0,
  push_token text,
  created_at bigint not null,
  seen_at bigint not null
);

create index if not exists devices_by_space on devices (space_id, created_at);

-- owner is '' for the space's record, else a member id. The "C" collation makes order by
-- compare bytes, which is the order the contract promises.
create table if not exists records (
  space_id uuid not null references spaces (id) on delete cascade,
  collection text collate "C" not null,
  owner text collate "C" not null default '',
  key text collate "C" not null,
  gate text collate "C",
  once boolean not null default false,
  value jsonb not null,
  notify jsonb,
  deleted boolean not null default false,
  edited_at bigint not null,
  edited_by text not null,
  edited_device text not null default '',
  seq bigint not null,
  primary key (space_id, collection, owner, key)
);

create index if not exists records_by_seq on records (space_id, seq);

create index if not exists records_by_gate on records (space_id, collection, gate, owner) where gate is not null;

-- collection, key and gate are the address of the record a media object was uploaded for.
create table if not exists media (
  space_id uuid not null references spaces (id) on delete cascade,
  id uuid not null,
  owner uuid not null references members (id) on delete cascade,
  collection text collate "C" not null,
  key text collate "C" not null,
  gate text collate "C",
  content_type text not null,
  size int not null,
  sha256 text not null,
  body bytea not null,
  created_at bigint not null,
  primary key (space_id, id)
);

create index if not exists media_by_record on media (space_id, collection, key);
```

What each column is for, where the name does not say it:

| Column | Meaning |
|---|---|
| `spaces.seq` | The space counter of section 1.8. |
| `devices.secret_hash` | `sha256(secret)` in lower-case hex. The secret itself is never stored. |
| `devices.build` | `bigint`, because build numbers are timestamps like `202612200512`. |
| `devices.push_token` | Nullable; set by `PATCH /v1/devices/me`; nothing reads it yet. |
| `devices.seen_at` | Last time the token was used, refreshed at most hourly (section 4.2). |
| `records.owner` | `''` or a member id as text. Text, not `uuid`, so that it can be part of the primary key without nulls. |
| `records.once` | `true` for every record with a gate. |
| `records.value` | `{}` on a tombstone. |
| `records.edited_at`, `edited_by`, `edited_device` | The stored edit: its time (`at` on the wire), the member who made it (`by`), and that member's device id as text, `''` for the invite form. Together the last two are "the writer". |
| `records.seq` | Section 1.8. |
| `media.owner` | The member who uploaded it. |
| `media.sha256` | Lower-case hex of the bytes; decides "same bytes" in section 3.1. |
| `media.size` | `octet_length(body)`, kept so that quotas need not touch the bytes. |

`records_by_seq` serves the delta; `records_by_gate` serves the seal check and the gate bump;
`media_by_record` serves the removal of media with its record.

## 6. Admin

### GET /admin/stats

So that "how full is the database" is a number someone can read. Behind the admin token like the
other `/admin` routes: `Authorization: Bearer <ADMIN_TOKEN>`, else `401 unauthorized`. No body, no
parameters.

`200`:

```json
{
  "now": 1797787077000,
  "limits": { "liveRecords": 50000, "mediaBytesPerSpace": 200000000, "mediaBytesTotal": 350000000,
              "publicMediaBytesPerSpace": 25000000, "mediaBytesReserved": 150000000,
              "recordBytesPerSpace": 20000000, "publicRecordBytesPerSpace": 5000000,
              "recordBytesTotal": 100000000, "recordBytesReserved": 40000000 },
  "total": { "spaces": 1, "records": 7, "liveRecords": 6, "recordBytes": 1163,
             "media": 2, "mediaBytes": 201345, "devices": 2 },
  "spaces": [
    { "id": "5d0c3c1e-8a52-4f0b-9a57-6c2f3f1b7e10", "name": "Theo & Iris", "seq": 1047,
      "records": 7, "liveRecords": 6, "recordBytes": 1163,
      "media": 2, "mediaBytes": 201345, "devices": 2 }
  ]
}
```

| Field | Meaning |
|---|---|
| `now` | The server's clock. |
| `limits` | The three quotas, so the reader need not look them up. |
| `spaces` | Every space, also one with no records, ordered by its creation time, then id. |
| `spaces[].seq` | The space counter. |
| `spaces[].records` | Rows in `records`, tombstones included. |
| `spaces[].liveRecords` | Rows that are not deleted: the number the 50,000 quota looks at. |
| `spaces[].recordBytes` | Sum over all the space's rows of `octet_length(value::text)` plus `octet_length(notify::text)` where there is one. This is the size as Postgres prints the JSON, a fair measure of what is stored and a little more than the compact size of section 1.4. |
| `spaces[].media` | Rows in `media`. |
| `spaces[].mediaBytes` | Sum of `size`: the number the media quotas look at. |
| `spaces[].devices` | Rows in `devices`. |
| `total` | `spaces` is the number of spaces; every other field is the sum of the field of the same name over all spaces. |

All numbers are integers. Statement **stats**:

```sql
select s.id, s.name, s.seq,
       coalesce(r.records, 0) as records,
       coalesce(r.live, 0) as live_records,
       coalesce(r.bytes, 0) as record_bytes,
       coalesce(m.media, 0) as media,
       coalesce(m.bytes, 0) as media_bytes,
       coalesce(d.devices, 0) as devices
from spaces s
left join (
  select space_id, count(*) as records, count(*) filter (where not deleted) as live,
         sum(octet_length(value::text) + coalesce(octet_length(notify::text), 0)) as bytes
  from records group by space_id) r on r.space_id = s.id
left join (
  select space_id, count(*) as media, sum(size) as bytes from media group by space_id
) m on m.space_id = s.id
left join (
  select space_id, count(*) as devices from devices group by space_id
) d on d.space_id = s.id
order by s.created_at, s.id
```

The move of photos out of Postgres (lean.md, "Path to scale") is triggered when
`total.mediaBytes` passes 250,000,000.

## 7. Rules for clients

What the Swift client does with all of the above. The server cannot check most of this; the
scenarios in `docs/conformance/` and the client's own tests do.

### 7.1 What a client keeps

Per space **and member** (the delta is a member's view: what is sealed for Theo is not for
Iris), all of it on disk:

- `cursor`: an integer, 0 at first.
- **held records**: the wire records last received, by identity (collection, owner, key).
- the **outbox**: an ordered list of mutations not yet answered. Each entry has the fields of
  section 2.1 except `age`, plus the phone's clock time when the user made the edit, plus the
  media it needs uploaded (section 7.4).
- **parked** mutations: ones the server will never take, with the code and message, for the
  mini app and for debugging.
- for `notify` (section 7.6): the notifications already shown, whether the phone has ever pulled
  the whole space, and, while it pulls everything again, the cursor it had before.

What a mini app sees for an identity is the newest outbox entry for it if there is one (a put's
value, or "gone" for a delete), otherwise the held record. A held record never overwrites an edit
that is still in the outbox; the edit's result decides.

If the phone changes member or space, the held records and cursor of the old one are not used
for the new one, and an outbox entry is only ever sent as the member who made it.

### 7.2 Handling a reply

On a `200`, in this order:

1. **Results**, in order, each matched to its outbox entry by `id`:

   | Status | The client |
   |---|---|
   | `applied` | removes the entry from the outbox and merges `record`. |
   | `unchanged` | does the same. `record` may be absent (a delete of something that never existed). |
   | `conflict` | removes the entry, merges `record` (it is what won), and tells the mini app that this edit was not applied. It never sends the entry again. |
   | `rejected` | removes the entry, parks it with `code` and `message`, and tells the mini app. `quota` is shown to the user ("This space is full"); `invalid` and `too_large` are bugs in the app and are logged. |

   A reply whose `results` does not have exactly one entry per mutation sent, with the same ids
   in the same order, is treated as a reply that does not decode (section 7.5). A `status` the
   build does not know (a later server's) leaves the entry in the outbox; the client stops sending
   mutations and shows "Update Pond", as for `minBuild`. A `code` it does not know is handled as
   `invalid`.

   After `conflict` or `rejected`, for each media object the client uploaded for that entry whose
   id does not appear as a string anywhere in the merged `record`'s value, it sends
   `DELETE /v1/media/:id` once and ignores the answer. (The weekly sweep is the backstop.)

2. If `reset` is `true`: forget every held record, set `cursor` to 0, **keep the outbox**, and
   sync again at once. The outbox entries will be answered against the restored server like any
   others.
3. Otherwise **merge** each of `records` in order, then set `cursor` to the reply's `cursor`.
   If `more` is `true`, sync again at once (the next request may carry outbox entries too).
4. Compare `minBuild` (section 7.7).

**Merging** a record `R` with what is held for its identity, `H`:

- No `H`: hold `R`, unless `R.deleted` (a tombstone for something not held is ignored).
- `R.seq >= H.seq`: `R` replaces `H`; if `R.deleted`, the identity is simply no longer held.
- `R.seq < H.seq`: ignore `R`.

A sealed record is held like any other: the mini app can tell the other member has posted, and
when (`at`), and cannot show what. It is replaced when the full record arrives with a higher
`seq`.

The reply to a request never needs to be matched against anything but the request that caused
it; the client has at most one sync request in flight (section 7.3).

### 7.3 The outbox

- **Strict order.** Entries are sent in the order the user made them, across all collections. A
  request carries the first entries of the outbox, without skipping any: at most 50, and fewer
  when their encoded JSON would pass 1,000,000 bytes (but always at least one).
- **One request at a time.** The client does not start a sync request while another is in
  flight. This and the strict order are what the same-writer rule of section 1.7 relies on.
- **`age`** is computed when the request is built: the phone's clock now minus the clock time
  stored with the entry, in milliseconds, never less than 0. A retry recomputes it.
- **Retries resend the same entries**, same `id`, same content, at the head of the outbox. This
  is always safe (section 1.14).
- **Coalescing.** A new put may replace an earlier outbox entry instead of being appended only
  when all of these hold: the earlier entry is a put for the same identity; it is not `once` and
  has no gate; it is not part of a request that is in flight; and no later entry for that identity
  exists. The entry keeps its place and its `id` and takes the new value, notify and time.
  Nothing else is ever merged, reordered or dropped locally.
- **Lower-case UUIDs** in keys, and one spelling of a key for one thing.
- The same record is always written with the same `own`, `gate` and `once`.
- A value the client measures at more than 60,000 bytes of compact JSON is refused locally and
  never queued (the server's limit is 65,536 by its own measure; section 1.4).

### 7.4 Attachments

A mutation whose value mentions media ids is not sent until every one of them has been uploaded
with `PUT /v1/media/:id` and answered `200` or `201`.

- The client makes the id (random UUID, lower case), and uploads with the **same collection,
  key and gate** as the mutation.
- The outbox does not skip an entry that is waiting for its uploads: it stops there (strict
  order).
- An upload is safe to repeat. `409 conflict` means the id was used for other bytes: a bug; the
  entry is parked. `409 quota`, `413`, `415`, `400`: the entry is parked with that code. `429`:
  wait as in section 7.5. Anything else: try again later.
- To show media: `GET /v1/media/:id`, cached on disk by id for ever (the bytes never change).
  `404`: show a placeholder and do not ask again until the record changes. `403 sealed`: the
  record should not have been readable; treat as `404`.

### 7.5 When the request fails

For `POST /v1/records/sync`. In every case the outbox is kept unless the row says otherwise.

| Answer | The client |
|---|---|
| `400 invalid_request` | (a bug, or a build the server no longer understands) If the request had more than one mutation, sends them again one per request. A request with exactly one mutation that gets `400`: parks that entry as `invalid`. A plain pull that gets `400` is treated like `5xx`. |
| `401 unauthorized` | With a device token: enrolls again once with the invite (`POST /v1/devices`, same member) and retries with the new token. If the invite gets `401` too, or the client is using the invite form: the existing "invite stopped working" flow. Nothing is dropped. |
| `403 not_member` | The session is wrong, not the request: asks again who is holding the phone. Nothing is dropped. |
| `403 device_required` | The server no longer takes the invite form for records: enrolls a device and retries. A build that cannot enroll shows "Update Pond" and stops syncing. |
| `403 forbidden` | A bug (the invite form without `X-Member`). Treated like `5xx`. |
| `413` (with or without the envelope) | Halves the number of mutations and retries. A request with exactly one mutation that gets `413`: parks that entry as `too_large`. |
| `429 rate_limited` | Sends no mutations until the next clock hour by the phone's clock, plus a random delay of up to 60 seconds. Plain pulls are free and continue. |
| `5xx`, no answer, a reply that does not decode, `404 no_route`, any other `4xx` without the envelope | Tries again with backoff: 2 s, doubling to at most 5 minutes, reset by the next success. |

A reply that does not decode is never half-applied: the client applies a reply only after all of
it has decoded.

When the client syncs (on launch, on a change, on a timer) is the shell's business and not part
of this contract; lean.md, "The Swift side", says.

### 7.6 notify

`notify` is what the receiving phone may show as a local notification. For a record that arrives
through the delta (not through a result), the client shows it when all of these hold:

- the record has `notify` and is not deleted (a sealed record qualifies: that is the teaser);
- `by` is not this phone's member;
- the phone had pulled the whole space once before this record arrived: at some time it has
  received a reply with `more: false` that was not a reset reply. Everything up to and including
  that reply is history and is not announced, however many pages and launches it takes (a new
  phone does not announce history);
- if the phone is pulling again what it had before: the record's `seq` is higher than the
  cursor the phone had before (below);
- it has not already shown one for the same `<collection>/<owner>/<key>@<at>`. That string is the
  notification's identity. A record sent again by the gate bump has the same `at`, so it does not
  announce twice.

**The first pull is not "a pull from 0".** In a space nobody has written to, the cursor is still
0 after a phone's first pull, and its next pull starts at 0 too. That one is not its first: the
first record ever written is announced to a phone that had pulled the empty space, and is history
to a phone that had never pulled.

**Pulling again what it had does not make a phone new.** A phone pulls again what it had
before in two cases. It **starts over** when it gets a reset reply (section 1.11) or when a
launch cannot use what it has on disk: it then holds nothing and pulls from 0. And a launch can
find a cursor on disk that is behind what the phone had been told, because it could not save
what it received. For both, the phone keeps on disk how far the delta had brought it, which is
the cursor it had (no record of a delta has a `seq` above the cursor of its reply, section 1.10),
and does not forget it when it forgets what it held. Until the pull that follows has ended with
`more: false`, a record is announced only when its `seq` is above that number. So what the other
member wrote while the app was closed is announced, and what the phone had before is not
announced again, whether it had announced it the first time or not. A phone that starts over
again before that pull has ended keeps the higher of the two numbers. A phone that starts over
before its first pull has ended is still in its first pull and announces nothing.

A record the phone was sent only in a result does not move that number, although the phone holds
it. It has not arrived through the delta, so it has not been announced, and the delta brings it
later with a `seq` above the cursor the phone had. It is announced then, whether or not the phone
started over in between. (Example: this member's put of a record written once loses, the result
carries the other member's record, and paging cuts that record off the delta of the same reply.)

That number is written to disk together with the list of notifications already shown, so a
record the phone received and was killed before it could note is announced after the next
launch. That the phone has pulled everything once is kept on disk too, and is never undone.

After a reset the numbers are those of the restored database, so a record written after the
restore can have a `seq` at or below the cursor the phone had in the history that was lost. Such
a record is not announced when it arrives in the pull that follows the reset. That is accepted:
history announced as news is worse than one notice missed. Once that pull has ended, every record
in the delta is news again, whatever its `seq`.

Everything else about notifications (permission, wording, where a tap goes) belongs to the
shell.

### 7.7 minBuild

If the app's build number is less than `minBuild`, the client shows "Update Pond", stops sending
mutations, and keeps its outbox for the updated build. It keeps pulling. The build number is the
same integer the app sends as `build` when it enrolls.

### 7.8 Mixed builds

One phone will often run an older build than the other. The rules that keep that safe
(lean.md section 3, restated because both sides must hold them):

1. **Fields are only ever added** at the top level of a value. None is renamed or given a new
   meaning. Decoders ignore what they do not know.
2. **An old build does not erase what a new build added.** The client keeps each value as raw
   JSON. When a mini app writes a record, the client lays the newly encoded value over the held
   one and keeps the top-level keys the build's type did not produce. (This is why the server
   stores unknown fields inside `value` faithfully.)
3. **A breaking change raises `"v"`** inside the value. A build that knows only a lower `v`
   treats the record as present but unreadable, shows "Update Pond to see this", and never writes
   that identity.
4. **Last resort:** `minBuild`.
5. The server never migrates a mini app's data. Values are opaque to it.

## 8. Rules for values

For whoever writes a mini app. The server enforces only the ones marked (server).

1. A value is a JSON object (server) with a top-level `"v"`: a positive integer, the version of
   this collection's shape, starting at 1. The server does not look at it.
2. Changes are additive (section 7.8). `v` goes up only when an older build must not touch the
   record.
3. At most 65,536 bytes (server); keep well under: the client refuses over 60,000.
4. At most 32 levels of nesting (server).
5. Text is valid Unicode without U+0000, in strings and in keys (server).
6. Do not depend on the order of an object's keys, and never repeat a key in one object. Use an
   array where order matters.
7. Integers stay within plus or minus 9007199254740991. Other numbers are IEEE doubles. A double
   with no fraction may come back written as an integer (`1.0` as `1`): decode numbers by the
   type the field should have, not by how they are spelled.
8. `null` is allowed inside a value and is kept.
9. Media is referred to by its id, a lower-case UUID string, anywhere in the value. The bytes are
   uploaded first, for the record's collection, key and gate (sections 3.4 and 7.4).
10. Times inside a value are the phone's and are for display. Nothing orders or resolves by
    them: the server's `at` does that.
11. Writing the value that is already stored changes nothing (`unchanged`, no new `seq`, the other
    phone is not told). To make the other phone see something, change something.
12. Choose the rules of a collection once and write every record of it the same way: shared or
    owned, with or without `once`, gated or not, and what the gate is (for the daily photo and the
    daily question: the day, `2026-12-20`).
13. No secrets in values. Both members and the server can read them.
14. Collection names are `<miniapp>.<name>`. `conformance.*` and mini-app parts of the form
    `t` plus eight lower-case letters or digits are taken (section 1.1).

## 9. Differences from the design documents

### 9.1 Where this page departs from lean.md and platform.md

| Topic | The design said | This page says | Why |
|---|---|---|---|
| Where `seq` comes from | lean: a global sequence and a lock on the space row. | The space's own counter, `spaces.seq`, bumped in the write's statement. The lock stays, as the first statement. | PLAN D2. Cursors are exact per space and a restore can be detected. The lock is still needed so that each mutation decides from committed data (section 2.4). |
| Restore | lean: not handled. | `reset` (section 1.11). | PLAN D2. |
| The conflict rule | lean: the newer edit wins, "without its same-author exception". | The newer edit wins, **except** that a writer's own later request is never refused for being older (section 1.7, row 7). The writer is the member and device, not the member alone. | An edit's time is the server's clock on arrival minus `age`. A first request delayed by a cold start can get a later time than the second edit sent right after it, and without the exception the user's own newer edit would be dropped. Per device, so two phones of one member are still ordered by time. |
| Fields of a record on the wire | lean: `collection, owner, key, gate, value, deleted, sealed, notify, at`. | Adds `once`, `by` and `seq`; `deleted` and `sealed` are always present. | `by`: a phone must know a shared record was written by the other member (to notify, to attribute). `seq`: the merge rule of section 7.2. `once`: so a client can tell why a put was refused. Always-present booleans: one decoding path. |
| Fields of the reply | lean: `cursor, more, minBuild, results, records`. | Adds `reset` and `now`. | D2; `now` lets a client see the clock `age` was applied to. |
| Results | lean: `record` only on `conflict`. | `record` on `applied`, `unchanged` and `conflict`; `message` on `rejected`. | The client learns `at` and `seq` of its own write without waiting for the delta, which paging may cut. |
| `limit` in the request | lean: none (500 fixed). | Optional, 1 to 500. | So paging can be tested with five records. The app does not send it. |
| Page size | lean: 500 records, `limit 501`. | `limit` records and 1,000,000 bytes of values; records of one `seq` are never split. | 500 values of 64 KB do not fit a reply. A page boundary inside a gate group would lose records for a cursor-based reader. |
| Changing `gate` or `once` | lean: silent. | Fixed at creation; an attempt is `rejected`, `invalid` (or `conflict` on a `once` record). | Otherwise rule 3 could be removed by rewriting the record without it. |
| The gate bump | lean: on every applied put with a gate, all other owners' rows. | Only when the gated put creates the record, and only live rows. | A gated record is `once`, so that is the only time it is applied; tombstones need no reveal. |
| Tombstones | lean: `deleted` flag, value kept. | A delete empties the value and clears notify; tombstones are left out of a pull from 0. | A deleted answer should not stay in the database; a new phone has nothing to delete. |
| Media removed with its record | lean: when the record `(collection, owner, key)` is deleted. | For the space's record: every uploader's media at that collection and key. For an owned record: the owner's. | A shared record (a grocery item with a photo) can carry media from either member. |
| Media refusals | lean: `413`, `409 conflict`, `409 quota`, `403 sealed`, `404`. | Adds `415 unsupported_type`, `400` for an empty body or a bad address, and `204` for deleting what is not there. | Decided cases instead of undefined ones. |
| Whole-request errors | lean: today's codes. | Adds `413 too_large` and `403 device_required`. | The host's body limit; PLAN D3. |
| Devices | lean: later. platform 5.1: now, with an announcement record. | Now, without the announcement and without push (section 4). | PLAN D3. |
| Device limit | platform: none. | 20 per space; the least recently seen is removed. | An unbounded table behind a route that only needs the invite. |
| Removed devices | platform: not said. | The row is deleted; the token gets `401`. | One answer for every token the server does not know; the client's reaction (enroll again) is the same. |

### 9.2 What changes in code that exists today

For the backend (PR 5):

- `http.ts`: five codes join `ErrorCode` (`too_large`, `quota`, `sealed`, `device_required`,
  `unsupported_type`). `errorResponse` adds `Cache-Control: no-store`.
- `auth.ts`: `Caller` gains `deviceId: string | null`; `spaceAuth` learns the three-part token
  (section 4.2). `requireMember` is unchanged and now also passes for a device token.
- `deps.ts`: `minBuild?: number` (from the environment variable `MIN_BUILD`, default 0) and
  `recordsNeedDevice?: boolean` (default `false`).
- `schema.sql`: the block of section 5 is appended.
- `app.ts`: registers the record, media and device routes and `GET /admin/stats`.
- Nothing about the photo routes changes, except that they accept a device token.

The backend's own tests cover what the conformance scenarios cannot reach (they are listed in
`docs/conformance/README.md`): the 50,000-record quota, the two media quotas, the 4,000,000-byte
body, the 1,000,000-byte page budget, the removal of the 21st device, the enrollment budget,
`minBuild`, `GET /admin/stats`, and two requests racing for one record. Keeping the limits in one
exported object that the routes read lets those tests lower them.

For the Swift client (PR 6): everything is new code. `APIError` needs no new cases: the new
codes arrive as `.server(status:code:message:)`, and section 7.5 says what to do for each, which
for sync is not the same as `isRejection`.

## 10. Questions an implementer would ask

This page was read twice against the grain, once as the person writing the backend and once as
the person writing the Swift client, and every question that came up was answered in the text
above. The ones most likely to be asked again:

**Backend**

- *Can I skip the lock when `spaces.seq` is updated anyway?* No. The update takes the same row
  lock, but only after the statement has read the stored record from its snapshot. Section 2.4.
- *Is a mutation that fails its own checks charged to the write budget?* Yes: `2 * n` for the `n`
  entries of the list, before anything is looked at. A request refused with `400` is not charged.
- *Does `unchanged` compare notify?* No. Value only (and gate and once for a `once` record).
- *What is in `record` when the same request changes the record again later?* The state after
  that mutation, not the final state.
- *Do I look inside values to find media?* Never. Section 3.4.
- *What if the id of an upload exists with the same bytes but another address?* `200`, nothing
  changes. The first upload's address stays.
- *Is the sweep per space?* No, all spaces, on every upload that reaches the database.
- *Is `X-Member` checked when a device token is used?* It is not read at all.
- *Does a device token work on the photo routes?* Yes, always.
- *What does a removed device get?* `401 unauthorized`, like a token never issued.
- *What is the exact wording of messages?* Not part of the contract.

**Swift client and in-memory server**

- *Is `owner` missing or `""` for a shared record?* Always present; `""`.
- *Can I rely on a reply containing the records my mutations wrote?* No; use `results`.
- *What do I do with a tombstone for a record I never had?* Ignore it.
- *The same record came in `results` and in `records`.* Merge both; the higher `seq` stays, equal
  replaces.
- *My value's keys came back in another order, and `1.0` as `1`.* Section 1.4; compare as JSON.
- *Does a reset drop my outbox?* No. Only what came from the server.
- *What is the mutation id for?* Matching results to entries of one request. Reuse it on retry.
- *Must the in-memory server measure 65,536 bytes exactly as Node does?* No: section 2.6.
- *How does the in-memory server know the device?* The test passes one; the default is `""`, so
  each member is one writer.
- *When do I notify?* Section 7.6.

**Open questions: none.** Limits of the design that are accepted, not open:

- **A restore is only detected when the phone's cursor is ahead of the space's counter.** If
  enough is written after a restore for the counter to pass a phone's old cursor first, that
  phone is not told and keeps what it held, including records the restored database no longer
  has, until those identities change again. For two people and a daily backup this is rare, and a
  reinstall (a pull from 0) repairs it.
- **Public spaces share one pool.** Strangers can fill the part of the storage the public spaces
  share, and every public space that grows is then refused. The trusted spaces are not touched;
  `GET /admin/spaces` shows how full the pool is, and the operator marks real couples trusted.
- **Tombstones are kept for ever.** They are small (`{}`), do not count against the quota, and
  are not sent to a new phone on its first page.
- **A phone cannot tell an unknown device token from a removed one**, by design.
- **The member is only as proven as the invite** until PR 9: with the invite form anyone holding
  the invite can claim either seat. Device tokens bind a token to a seat, and enrolling still
  needs only the invite.

If an implementer meets a case this page does not decide: stop, decide it here, add a scenario to
`docs/conformance/records.json`, and only then write the code. An implementation never decides
alone, because the other one will decide differently.
