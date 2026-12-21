# Conformance scenarios for records

`records.json` is `docs/RECORDS.md` written as scripted scenarios: "as Theo send this, expect
that; as Iris pull, expect the other thing". Three runners execute the same file, and an
implementation conforms when every scenario it can run passes:

| Runner | Where | Runs against |
|---|---|---|
| Backend | `backend/test/records-conformance.test.ts` (vitest) | the Hono app on PGlite, once with `recordsNeedDevice` off and once with it on |
| In-memory | the Swift package's tests | the Swift in-memory server the client's own tests use |
| Live | the Swift package's live check | a deployed backend, in a space kept for this |

The first two prove the two implementations agree with the contract, and so with each other. The
third proves the deployment does what the tests saw.

This page is the definition of the file's format. `scripts/check_conformance_format.py` checks a
file against it (standard library only, exit code 1 on any problem):

```
python3 scripts/check_conformance_format.py
```

When the contract changes, the scenarios change in the same commit. A rule nobody can break
without a scenario failing is the aim: after adding a scenario, break the rule in an
implementation and watch the scenario fail.

## The file

```json
{
  "format": 1,
  "contract": "docs/RECORDS.md",
  "scenarios": [
    {
      "name": "gate/implies-once",
      "proves": "A gate makes the record once even when the mutation does not say so.",
      "needs": ["clock"],
      "steps": [ ... ]
    }
  ]
}
```

| Field | Meaning |
|---|---|
| `format` | `1`. A runner refuses a file with another number. |
| `contract` | `docs/RECORDS.md`. |
| `name` | Unique. Lower-case words joined by `/`; the first word is the group. |
| `proves` | One line, ending in a full stop: what is true if this scenario passes. |
| `needs` | Optional. What a runner must be able to do to run the scenario (below). Left out when nothing is needed. |
| `steps` | In order. The first step whose expectation fails fails the scenario; the rest are not run. |

No other fields exist, at any level: a runner that meets one it does not know stops with an
error instead of skipping it.

## What a runner can do

| Capability | Meaning |
|---|---|
| `fresh` | Every scenario gets a new space that nothing has written to, so its hourly budgets are untouched. |
| `clock` | The runner sets the server's clock and can move it forward exactly. |
| `http` | The runner speaks HTTP: it chooses the `Authorization` and `X-Member` headers, sees reply headers, and can use the device routes. |
| `header-auth` | The server takes the invite form on the record and media routes (`recordsNeedDevice` is off). |
| `device-only` | The server refuses the invite form there (`recordsNeedDevice` is on). |

| Runner | Has |
|---|---|
| Backend | `fresh`, `clock`, `http`, and `header-auth` in one pass, `device-only` in the other |
| In-memory | `fresh`, `clock` |
| Live | `http`, and whichever of `header-auth` and `device-only` the deployment is |

A scenario is **run** when the runner has everything in its `needs`, and **skipped** otherwise.
A runner reports how many it ran and how many it skipped; a skipped scenario has not passed.
With this file: the backend runs 63 of 64 in each pass, the in-memory runner 54, the live
runner 58.

## Before and after a scenario

A space has two members. The scenarios call them **a** and **b**: the first and the second member
of the space, by position.

Before each scenario the runner:

1. Gets a space: a new one (`fresh`), or the kept one. Nothing else may write to the space while
   a scenario runs.
2. Has a **standard credential** for each member. With `http`: a device token, from one
   `POST /v1/devices` per member (name `conformance a` or `conformance b`, platform `test`),
   made per space; the live runner makes them once per run and removes them at the end. Without
   `http`: the member itself, however the implementation under test names a caller (device `""`).
3. Chooses the scenario's **namespace**: `t` followed by eight random characters from
   `0-9a-z`, for example `t3k9x0a2b`. Every collection a scenario writes is inside it, so
   scenarios do not see each other's records, or last week's.
4. Chooses nine random lower-case UUIDs, `{uuid1}` to `{uuid9}`, for media ids and strangers.
5. Makes the **setup write**: as a, one sync request with `since` = any cursor the runner has
   for this space (0 if none) and the single mutation

   ```json
   { "id": "setup", "op": "put", "collection": "conformance.setup", "key": "<namespace>", "value": { "v": 1 } }
   ```

   following `more` to the end. The last `cursor` is saved as the variable `start`. After this
   write the counter is at least 1, so "pull since `start`" is never a pull from 0 (which would
   leave tombstones out).

After each scenario, passed or failed, a runner **without** `fresh` leaves the space as it found
it: as a and then as b, it pulls from 0 to the end and deletes every live record whose collection
starts with the namespace, and the setup record, that the member can address (the space's
records as a; each member's own as that member), in requests of at most 50. This keeps pulls from
0 short on a space that is used run after run. Tombstones stay; they cost nothing.

One live run spends about 1,150 of the space's 3,000 write units, 28 of its 60 uploads and at
most 17 of its 20 enrollments for the hour. Run it at most once per clock hour per space. The
scenarios that would not fit (`rate/...`) need `fresh`, and the format check adds up the rest.

## Templates

Before a step is used, these are replaced in **every string value** inside it (not in keys):

| Template | Becomes |
|---|---|
| `{ns}` | the scenario's namespace |
| `{uuid1}` ... `{uuid9}` | the scenario's UUIDs |
| `{repeat:C:N}` | the character `C` (a letter or digit) written `N` times |
| `{i}` | only inside `generate.mutation`: the number of the copy, from 1 |

## Steps

Every step is an object with `do`. Every step except `wait` has `as`. `times` (an integer above
1, optional, on `sync` and `media.*` steps) repeats the step that many times, checking it each
time.

### `as`: who sends the request

| `as` | Sent with | Needs |
|---|---|---|
| `"a"`, `"b"` | the member's standard credential | |
| `"nobody"` | no `Authorization` header | `http` |
| `{ "invite": null }` | the space's invite, no `X-Member` | `http` |
| `{ "invite": "a" }`, `{ "invite": "b" }` | the invite and that member's id as `X-Member` | `http` |
| `{ "invite": "<text>" }` | the invite and that text as `X-Member` | `http` |
| `{ "device": "<name>" }` | the token of a device this scenario enrolled under that name | `http` |
| `{ "device": "<name>", "member": "a" }` | the same, plus an `X-Member` header (`"a"`, `"b"` or text), to show it is ignored | `http` |
| `{ "wrong": "invite" }` | the space id with a wrong secret (43 times `x`), and a's id as `X-Member` | `http` |
| `{ "wrong": "device", "device": "<name>" }` | the space id and that device's id with a wrong secret | `http` |
| `{ "bearer": "<text>" }` | `Authorization: Bearer <text>`, nothing else | `http` |

The invite form on a `sync` or `media` step is answered differently by the two server settings,
so such a scenario also needs `header-auth` or `device-only` (unless the expected answer is
`not_member`, which is the same in both).

### `sync`

`POST /v1/records/sync`.

| Field | Meaning |
|---|---|
| `since` | An integer, `"$var:NAME"`, or `"$plus:NAME:N"` (the saved number plus N). |
| `limit` | Optional integer, sent as `limit`. |
| `mutations` | Optional list of mutations, sent as they are (after templates). |
| `generate` | Optional `{ "count": N, "mutation": { ... } }`: N more mutations after `mutations`, each the given one with `{i}` replaced by 1 to N. |
| `body` | Instead of the four fields above: the whole request body, sent as it is, whatever JSON it is. If it is an object whose `since` is a `$var` or `$plus` string, that one string is replaced. Used for wrong envelopes and unknown fields. |
| `drain` | Optional `true`: while the reply says `more`, pull again as the same caller with the returned cursor (and the same `limit`), no mutations. The expectations then apply to the combined reply: `records` of all replies in the order received, `cursor` and `more` of the last, everything else of the first. |
| `expect` | Optional (below). Without it the request must still be answered `200` and pass the checks every reply gets. |

`expect`:

| Field | Meaning |
|---|---|
| `status` | The HTTP status. Default 200. |
| `error` | Given exactly when `status` is 400 or more: the `error.code` of the envelope. The runner also checks the envelope has a string `message`. |
| `reply` | A pattern for the reply object (below). |
| `counts` | `{ "records": N }` and/or `{ "results": N }`: how many entries the reply has, when listing them would be noise. |

Before `reply` and `counts` are looked at, the reply's `records` are **reduced to the records
whose collection starts with the namespace**. What else lives in the space, the setup record
included, is none of the scenario's business.

### `media.put`, `media.get`, `media.delete`

`PUT`, `GET` and `DELETE /v1/media/<id>`.

| Field | Meaning |
|---|---|
| `id` | The media id, put in the path percent-encoded. `{uuid1}` to `{uuid9}`, or something that is not a UUID on purpose. |
| `collection`, `key`, `gate` | `media.put` only. Query parameters; each is left off the URL when the field is absent. |
| `type` | `media.put` only. The `Content-Type` header; no such header when absent. |
| `body` | `media.put` only. `{ "fill": B, "size": N }`: N bytes, each with the value B (0 to 255). |
| `expect.status`, `expect.error` | As for `sync`. Default status 200, so `201` and `204` are written out. |
| `expect.reply` | `media.put` only: a pattern for the JSON reply. |
| `expect.type`, `expect.body` | `media.get` only, and required when it succeeds: the exact `Content-Type`, and the bytes as `{ fill, size }`. |
| `expect.headers` | `media.get` only, needs `http`: `{ "lower-case-name": "exact value" }`. |

### `wait`

`{ "do": "wait", "ms": N }`. A runner with `clock` moves the server's clock forward by exactly N
milliseconds and takes no real time. A runner without it sleeps for N milliseconds. A wait longer
than 2,000 ms therefore needs `clock`; shorter ones are written so that the scenario is true on
either kind of clock (the edit after the wait is later, by 50 ms or by whatever the sleep really
took).

A runner with `clock` starts each scenario at any time it likes and does not move the clock
except in `wait`: within a scenario, two requests without a `wait` between them happen in the
same millisecond.

### `device.enroll`, `device.list`, `device.update`, `device.remove`

All need `http`.

| Step | Request | Fields |
|---|---|---|
| `device.enroll` | `POST /v1/devices` | `member` (`"$a"`, `"$b"`, or text sent as it is), `name`, `platform`, optional `build`, optional `save`. With `save` (the step must expect `201`) the runner remembers the device's id and token under that name. On every `201` it also checks the token is `<space id>.<device id>.<43 base64url characters>`. |
| `device.list` | `GET /v1/devices` | `expect.reply` is `{ "devices": [patterns] }`; each pattern has `"id": "$device:NAME"` and is matched against the listed device with that id, which must be there. Other devices in the list are not looked at. `expect.without` is a list of names that must **not** be listed. On a `200` the runner also checks that exactly one listed device has `current: true`. |
| `device.update` | `PATCH /v1/devices/me` | `body`, sent as it is. |
| `device.remove` | `DELETE /v1/devices/<id>` | `device` (a saved name) or `id` (text, for ids that are wrong on purpose). |

A scenario that enrolls a device removes it before it ends (expecting `204`), unless it needs
`fresh`.

## Patterns

A pattern is JSON that the actual JSON must match:

- **An object** matches an object that has every field of the pattern, each matching. Fields the
  pattern does not mention are not looked at. To say a field must not be there, use `"$absent"`.
- **`value` and `notify`** are the exception: when the pattern for one of these two fields is
  not an operator, the actual field must be **equal** to it as JSON, no more and no less (objects
  with the same keys in any order, arrays in order, numbers numerically, so `1` equals `1.0`).
- **A list** matches a list of the same length, entry by entry.
- **`reply.records`** is matched differently: the (reduced) reply must hold exactly as many
  records as the pattern lists, and each pattern is matched against the record with the same
  `collection`, `owner` and `key`. So every record pattern says those three outright, and the
  order in which patterns are written does not matter (the order of the reply is checked
  separately, below).
- **A number, boolean, `null`, or a string that does not start with `$`** matches itself.
- **A string that starts with `$`** is an operator. An expected string can therefore not start
  with `$`.

| Operator | Matches |
|---|---|
| `$any` | anything, but the field must be present |
| `$absent` | the field is not there |
| `$int` | an integer, 0 or more |
| `$a`, `$b` | the member's id |
| `$save:NAME` | anything present; the value is saved as NAME (saving again replaces it) |
| `$var:NAME` | a value equal to the saved one |
| `$plus:NAME:N` | the saved number plus N |
| `$gt:NAME`, `$gt:7` | an integer greater than the saved number, or than the number written |
| `$device:NAME` | the id of the device enrolled under that name |

Variables live for one scenario. `start` exists from the beginning. A step's `$save` operators
all take effect before its other operators are checked, so one reply can save a value in
`results` and compare it in `records`. A step saves a name at most once.

## What a runner checks on every reply

Without being asked, on every `200` from `sync` (each page, when draining), before reducing
`records`:

- `cursor`, `minBuild` and `now` are integers; `more` and `reset` are booleans.
- `results` has one entry per mutation sent, with the same ids in the same order.
- In a reset reply: `cursor` is 0, `more` is `false`, `records` is empty.
- Otherwise: `cursor >= since`; every record has `since < seq <= cursor`; records are in order
  of (`seq`, `collection`, `owner`, `key`), compared as bytes, with no two the same.
- A sealed record has no `value` and is not deleted. A tombstone has no `value` and no `notify`.
  A record that is neither has a `value`.
- No field of a record is `null`.

And on every refusal (status 400 or more): the body is the error envelope, with `code` and
`message` strings.

## What the scenarios cover

| Group | What it pins down |
|---|---|
| `pull` | A pull with nothing new. |
| `owner` | Rule 1: owned records, one per member, apart from the space's. |
| `shared` | Either member writes the space's record. |
| `newest` | The newer edit wins, in both orders of arrival; ties; `age` to the millisecond and its clamp; the same-writer exception. |
| `retry` | A repeat is `unchanged` and takes no `seq`; values compare as JSON; a stale retry cannot undo the other member. |
| `once`, `rules` | Rule 3: the stored record comes back with `conflict`; deleted stays deleted; a record's rules are fixed when it is created. |
| `gate` | Rule 2 from both sides: the stub carries `notify` and no `value`; the reveal arrives in the reply to the second post; a gate implies once; what does and does not open a seal; deletes. |
| `delete` | Each kind of delete: applied, of nothing, of a tombstone, older, of the other member's record; tombstones in a pull from 0. |
| `order`, `interleave` | Mutations of one request in order; one `seq` per applied mutation; two members taking turns. |
| `notify`, `value`, `unknown-fields` | What is stored and returned, and what is ignored. |
| `paging`, `reset` | `limit`, `more`, cursors that chain, one `seq` never split; a cursor from the future. |
| `limits`, `invalid` | 50 mutations; 65,536 bytes; every wrong collection, key, flag, age, gate, notify and envelope. |
| `media` | Upload then record; the same id again with the same and with other bytes; sealed then readable; who may delete; removal with the record; refusals; the weekly sweep; cache headers. |
| `rate` | The write budget and the upload budget, to the last unit. |
| `auth`, `devices` | The two credential forms on each kind of route, before and after devices are required; enrolling, listing, updating, removing; the writer is the device. |

What they **cannot** reach, because it needs a number lowered or two requests at once, and what
the backend's own tests therefore cover (RECORDS.md, section 9.2): the 50,000-record quota, the
two media quotas, the 4,000,000-byte body, the 1,000,000-byte page budget, the removal of the
21st device, the enrollment budget, `minBuild` above 0, `GET /admin/stats`, and two requests
racing for one record.
