# Pond: the plan

Pond is one iPhone app for a couple that hosts several mini apps. It opens in the photo feed
(InstaDuck); one button leads to the others. This file is the plan of record: what was decided,
in what order it is built, and how each step is checked. `decisions.tsv` records why.

## Where the design comes from

Three architects wrote independent proposals from the code as imported (commit `878bff4`):

- `docs/design/lean.md`: the smallest design that meets every requirement. **This is the base.**
  All of it is the design unless a line below says otherwise.
- `docs/design/platform.md`: the mini-app contract and the data layer as a product. Three ideas
  are taken from it (below).
- `docs/design/experience.md`: screens, flows, wording, names. It decides how things look and
  read wherever it does not contradict the two above.

Where a proposal and this file disagree, this file wins.

## Decisions that override the base

| # | Decision | Instead of | Why |
|---|---|---|---|
| D1 | Pond is a new app: bundle id `com.wesleyzhao.pond`, its own App Store Connect entry, its own backend at `https://pond-api.vercel.app` (Vercel project `pond-api`, with its own database) | lean §5 (item 5) and §11: keep InstaDuck's bundle id and backend | The owner chose a separate TestFlight app; InstaDuck stays installable and untouched |
| D2 | Records take their `seq` from a per-space counter (`spaces.seq`, bumped in the write's own transaction), and the reply says `reset: true` when the phone's cursor is ahead of the space's counter | lean §3: a global sequence plus `select ... for update` | platform §3.5. One statement, exact cursors, and a restored database is detected by the server, which the review showed the social sync cannot do |
| D3 | Devices arrive now: `POST/GET/DELETE /v1/devices`, a per-device token `<space>.<device>.<secret>`, and auth that derives the member from it. Photo routes accept the old form (invite + `X-Member`) and the new one; `/v1/records/sync` and `/v1/media` accept both until the app enrolls, then only device tokens (PR 9) | lean §5: later, with push | platform §5.1. Both code reviews rated the self-asserted member header high; a seal enforced against a header the client fills in is not much of a seal. No enrollment announcement record and no push yet |
| D4 | The schema is migrated by the build: Vercel's build command runs `scripts/migrate.ts`. `POST /admin/migrate` stays. A test applies today's schema, then the current file twice | lean §4: a manual call after each deploy | A step nobody has to remember, and no network path from the container is needed to finish a deploy |
| D5 | Question packs are bundled in `QuestionsCore` (`Resources/questions.v1.json`, 387 original questions in 9 packs; ids `warmup`, `memory`, `dreams`, `daily`, `deep`, `thanks`, `play`, `forever`, `spark`). The day's pinned record carries the question's text as well as its id. Details under "Deep End decisions" | lean §7.2 and experience §7.2: a static file on the backend fetched with an ETag; experience's five packs and ids | One fewer moving part in v1; history never changes when content does; an older build can show a question it does not have |
| D6 | The workout program and the port's rules come from the reviewed extraction in `docs/design/workout/` (program JSON for both variants and the porting spec) | lean §7.3 names the same approach | The extraction was checked against the web page by a second agent |

Everything else in lean stands, including: views stay in the one app target in per-mini-app
folders with a boundary script; the existing likes/comments/captions sync is not rewritten; three
record rules carried by the record (owner, gate, once); media bytes in Postgres behind two
functions; local notifications planned by pure code; `notify` on a record; the worked example
(`GroceryCore`); no golden screenshots; no automatic CI.

Points where the base needed a ruling:

- lean §5 items 1, 2 and 4 are in PR 9: the credential in the Keychain, `pond://join`, and
  `POND_INVITE` from an untracked xcconfig on the Mac. Against lean, that xcconfig is for debug
  builds only: a release build carries no invite. Item 3, the per-space quotas on records and
  media, is in PR 5. There is no `session.json` migration: Pond is a new bundle id and starts
  empty.
- lean §9's one paid run on a GitHub runner is dropped. No workflow file is added for it.
  `PondUITests` run on the Mac where they can, and not at all otherwise. (Changed on
  2026-12-20, see "How each step is checked" below: two workflows, the upload and a check of
  one commit on a GitHub Mac, each of which only a person can start.)
- The background task identifier is `com.wesleyzhao.pond.refresh` (lean §6 still shows the old
  app's name).
- What D3 closes: on records and media, a request can no longer claim to be the other person
  by changing the `X-Member` header. What it does not close: someone holding the invite can
  still enroll a new device as either person, and the photo routes keep the old form. Pond
  settings list the enrolled devices, which is how an extra phone would be noticed.

## Fixes from the code review that are part of this plan

All were confirmed by a second agent. Each is listed with the pull request that carries it.

| Finding | Fix | PR |
|---|---|---|
| The production invite was committed and built into every app | Removed at import; the invite lives in the Keychain; a build has none unless the Mac supplies one | 0, 9 |
| A fork that renames only `testflight.json` uploads to the old app | `testflight_local.sh` reads the bundle id from the built app and refuses to upload unless it equals `testflight.json` | 1 |
| The setup helper downloads a 9 GB simulator without asking | The download is removed from the default route | 1 |
| The Mac build uploads whatever is in the checkout | The build is made from a named commit and the commit is recorded with the build number | 1 |
| One 401 from anywhere deletes the only copy of the invite | Only the space check decides, and the invite is kept so the phone can ask again | 7 |
| One write the server keeps refusing blocks every later write | Attempts are counted; a write that keeps failing is parked and shown, in `RecordSync` from the start and in `SyncEngine` as a small change | 6, 7 |
| `AppModel` mixes the space layer with the photo feed | Split into `SpaceModel`, `ShellModel`, `InstaDuckModel` | 7 |
| A couple cannot be created without a Google Photos album | The album is optional at creation; linking is the photo feed's own empty state | 8 |
| Leaving a space does not stop its engines | Engines stop and their files are removed after the last write returns | 7 |
| A zero-width layout can crash image sizing | Guarded | 2 |
| Member identity is a header anyone with the invite can fill in | Device tokens (D3) | 5, 9 |
| No free check runs before a change is merged | `scripts/check.sh` | 1 |
| A scrape has no deadline; an album larger than one function run blocks refresh | A deadline and a checkpoint in the photos service | 12 |

Not in v1, said plainly: push notifications (needs an APNs key the owner creates), Apple Photos
as a source, external TestFlight testers, Sign in with Apple, moving media to object storage.

## Names

Ids are what code and data use and never change. Display names are one string each.

| id | Shown as | Line under the name | What it is |
|---|---|---|---|
| `instaduck` | InstaDuck | Your photos, like a feed | The photo feed from shared Google Photos albums |
| `daily` | Ripple | One photo a day, together | One photo a day at the same surprise moment; the partner's stays hidden until you post |
| `questions` | Deep End | One question a day | One question a day; answers are revealed when both have answered |
| `lift` | Paddle | Train together | The 16-week training log, each partner on their own variant |

## Experience decisions

`docs/design/experience.md` decides screens, flows and wording, with these choices where the
proposals differ:

| # | Decision | Instead of | Why |
|---|---|---|---|
| E1 | The Pond button sits at the top trailing corner of every root screen: each of InstaDuck's four tabs (Home, Search, Places, Profile) and the root of every other mini app. In the photo feed that is the slot to the right of the heart | experience §2.3: top leading, left of the wordmark | The feed must look exactly like the feed app it was; that corner is where such apps keep their second action, and the leading corner belongs to back buttons |
| E2 | The switcher is experience §2.3's: the current mini app scales back and the pond comes up over it as a grid of live tiles (name, one line of news, badge), with the couple's names, days together and a gear for Pond settings. Reordering and turning mini apps on or off lives in Pond settings under "Mini apps", not in the switcher; the record stays lean's `pond.settings/apps` | lean §2: a medium-height sheet with an Edit button | It reads as leaving one room for the hallway, and the tiles are the daily reason to open it |
| E3 | The daily moment and the day's question are decided on the phones (a pure seeded function for the moment; a write-once shared record for the question), not by server modules | experience §7.1, §7.2: `daily.moment` and `questions.day` written by the server | lean §6 and §7.2. No server code per mini app, and a phone that has been offline since yesterday still buzzes on time |
| E4 | Screens, phases and wording of Ripple, Deep End and Paddle follow experience §7.1 to §7.3: the locked partner card, the first-look reveal, "Lock in answer", notes and a heart under a revealed pair, the timer bar, the read-only partner view. Record shapes, keys and every timing constant stay lean's (on time means within 5 minutes; Ripple's reminder comes 2 hours after the moment; the default window is 10:00 to 21:00; Deep End sends one notification at the couple's chosen time, 08:00 by default). While a screen is waiting for the partner, it asks `Records` to sync every 5 seconds for up to 2 minutes (`hurry`), and screens read a sync `status` for their "saved" line; PR 6 adds both | lean §11, which left reactions on photos and answers out of v1 | These are the moments the apps exist for |
| E5 | Notes and hearts under a revealed pair are owned records (`daily.notes`, `questions.notes`), keyed by a UUID, with the day in the value | lean §11 (as E4) | Uses the three rules as they are |
| E6 | Paddle imports an existing log two ways: typing the web app's passphrase so the phone fetches it from the web app, or pasting the web app's backup | lean §7.3 (paste only), experience §7.3 (fetch only) | The fetch is one field for the owner; the paste works without the old site |

## Paddle decisions

`docs/design/workout/SPEC.md` describes what the workout web app does and what it gets wrong;
`docs/design/workout/program.json` is its whole program, checked against the page's own code.
Where the spec leaves a question open, this is the answer:

| # | Decision | Why |
|---|---|---|
| P1 | The app bundles the program without the 21 paper-sheet entries (`sheetLog`) and with neutral titles and notes ("Full", "Scaled"). Nothing in the bundle names a person; the step that writes the bundled file has a test that fails if `sheetLog` or either name survives | Other couples get a program, not one person's history |
| P2 | Each partner picks a variant, full or scaled, in Paddle's settings. The first run asks | The web app ties the variant to who is logged in |
| P3 | Weeks are shown as "Week 1" to "Week 16". With a start date set, each week also shows its real dates. The sheet's fixed labels ("May 6") are dropped | They do not match when anyone trains |
| P4 | Set ids come from the plan position (`p3.s0`); added sets get a UUID. One record per person per day, newest edit wins | Random ids are what doubled sets when two devices merged |
| P5 | A rename is a substitution: history follows the name shown. Renames are a list of (from week, name), so a second rename does not undo the first, and "Use original name" applies from this week on. Anyone can rename | Fixes the single-slot defect; matches the on-screen promise |
| P6 | History aliases are looked up on the normalised name both before and after the trailing "s" is stripped, so Bench Press links to Bench and Glute Ham Raises still links to Glute Hams | Fixes the dead alias without breaking the one that works |
| P7 | Units stay a label with their own rounding steps, as in the web app. No conversion | Nobody has asked for it and converting stored strings is lossy |
| P8 | When rest reaches its goal the phone posts a local notification, also when locked. Starting the first rest is a third moment that asks for notification permission, besides the first opening of Ripple or Deep End | The web app can only vibrate while open |
| P9 | Each partner can open the other's log read-only | Experience §7.3 |
| P10 | The web app's log comes over once (E6). Person `w` maps to full and `e` to scaled; neither source says whose log it is in the data itself, so both paths ask. Every stored position must exist in the program or the import stops and says which. The first stored set for each plan index becomes the planned set and takes its id from that index (P4); any further set with the same index, or with none, is an added set and gets a new UUID. The paper-sheet numbers are not imported: neither source carries them, and this repository does not keep them | Running both stores side by side would need two-way sync between differently keyed data |

## Deep End decisions

| # | Decision | Why |
|---|---|---|
| Q1 | A question is `open` (answered in 1 to 2,000 characters) or `pick` (two options; the answer is one of them plus an optional line of text). 69 of the 387 are picks | The file carries `kind` and `options`; the proposals describe only open questions |
| Q2 | Packs on by default: `warmup`, `memory`, `dreams`, `daily`, `deep`, `thanks`, `play` (302 questions). `forever` (for the engaged and newly married) and `spark` (flirtatious) are opt-in in Deep End's settings. The test is "the default packs hold at least 300 questions", replacing lean §7.2's 365 | Wedding questions should not reach every couple, and a couple chooses the flirtatious pack themselves |
| Q3 | `depth` runs 1 to 3. In a couple's first 14 question days only depth 1 and 2 are drawn. When every question in the enabled packs has been asked, the oldest come round again | Nobody opens with the hardest question; the app never runs out |

## Build order

"C" is checked in the container alone. "M" also needs a build and screenshots on the owner's Mac.
Every pull request is reviewed by an agent that did not write it before it is merged.

| # | Pull request | Touches | Check | After |
|---|---|---|---|---|
| 0 | Import of InstaDuck without workflows and without the invite (done, `878bff4`) | all | 262 + 246 tests | |
| 1 | **Baseline**: this plan, the proposals, decision log, `testflight.json` for Pond, `scripts/check.sh`, `scripts/check_boundaries.py`, upload-script guards, app icon | top level, `scripts/`, `docs/` | C | 0 |
| 2 | **Mechanical moves**: `Packages/InstaDuckCore` to `Packages/PondKit` with every target declared; `ios/InstaDuck` to `ios/Pond` with views under `MiniApps/InstaDuck`; target, scheme and display name "Pond"; bundle id; `PondCore` receives the files of lean §1 | `ios/` | C: 262 tests. M: build | 1 |
| 3 | **Snapshot harness**: `PondSnapshotTests`, `scripts/snapshots_local.sh`, every existing screen from the demo couple | `ios/project.yml`, `ios/PondSnapshotTests` | M: PNGs read one by one | 2 |
| 4 | **Records contract**: `docs/RECORDS.md` and `docs/conformance/records.json` | `docs/` | C: review | 1 |
| 5 | **Backend**: records, media, devices, build-time migration, admin stats | `backend/` | C: tests and conformance. Then deploy and live conformance | 4 |
| 6 | **PondCore records**: `RecordCollection`, `Records`, `RecordSync`, HTTP and in-memory servers, `PondWorld` | `Sources/PondCore/Records` | C: unit, fuzz, conformance | 2, 4 |
| 7 | **Split `AppModel`**: `SpaceModel`, `InstaDuckModel`, `MiniAppModel`, `MiniAppContext`, `ShellModel` | `Sources/PondCore`, `Sources/InstaDuckCore`, `ios/Pond` | C: the model tests, re-homed, plus a test for each review fix it carries. M: snapshots unchanged | 3, 6 |
| 8 | **Shell UI**: `ShellView`, `PondButton`, switcher, arrangement, Pond settings, onboarding without an album, placeholders for the three mini apps, `GroceryCore`, every Info.plist key later PRs need | `ios/Pond/Shell`, `project.yml` | C: shell tests. M: snapshots | 7 |
| 9 | **Notifications, background refresh, deep links, Keychain, device enrollment** | `PondCore`, `Shell/` adapters, `backend/` (device-only on new routes) | C. M: build | 8, 5 |
| 10a | **LiftCore** | `Sources/LiftCore`, `tools/lift` | C | 6 |
| 10b | **QuestionsCore** | `Sources/QuestionsCore` | C | 6 |
| 10c | **DailyCore** (done on branch `ripple`: phases, board, words, capture, `DailyModel`) | `Sources/DailyCore` | C | 6 |
| 11a | **Lift views** | `ios/Pond/MiniApps/Lift` | M | 8, 10a |
| 11b | **Questions views** | `ios/Pond/MiniApps/Questions` | M | 8, 10b |
| 11c | **Daily views**, camera, `MediaImage` (written on branch `ripple` before 9; not yet compiled or drawn on a Mac; notifications wait for 9) | `ios/Pond/MiniApps/Daily` | M | 8, 9, 10c |
| 12 | **Polish**: copy, empty and error states, accessibility pass, scrape deadline, `docs/EXTENDING.md`, `docs/ARCHITECTURE.md` rewritten | docs, assets, photos service | C, M | 11a-c |
| 13 | **Release**: `check.sh`, live two-phone tests, full snapshot review, TestFlight upload from the Mac, first-launch checklist | none | all | 12 |

```
0        -> 1
1        -> 2, 4
2        -> 3, 6 (6 also needs 4)
4        -> 5
3, 6     -> 7 -> 8 -> 9 (9 also needs 5)
6        -> 10a, 10b, 10c
8, 10a   -> 11a
8, 10b   -> 11b
8, 9, 10c -> 11c
11a, 11b, 11c -> 12 -> 13
```

## How each step is checked

| What | Command | Where |
|---|---|---|
| All Swift logic | `swift test --package-path ios/Packages/PondKit` | container |
| Backend | `npm run typecheck && npm test` in `backend/` | container |
| Swift and server agree on the record rules | `docs/conformance/records.json`, run by vitest against the app and by Swift against the in-memory server and a deployed backend | container |
| Folder boundaries | `scripts/check_boundaries.py` | container |
| All of the above | `scripts/check.sh` | container |
| It compiles; every state of every screen | `scripts/snapshots_local.sh` (builds for "My Mac (Designed for iPad)", renders each registered snapshot to PNG at iPhone size) | owner's Mac; a GitHub Mac when that one cannot be used, started by hand (`.github/workflows/ios-verify.yml`, an iPhone simulator) |
| The release build | `scripts/testflight_local.sh` | owner's Mac; a GitHub Mac when that one is shut, started by hand (`.github/workflows/testflight.yml`) |

The Mac never holds a checkout of this repository. A bare mirror is fetched, and only `ios/`,
`scripts/` and `testflight.json` of a named commit are unpacked into a build folder.

Nothing on GitHub runs by itself, on purpose: no workflow runs on a push, a pull request, a tag
or a schedule, so nothing can start a runner by itself. Since 2026-12-20 there are two
workflows, both started only by hand, for when the owner's Mac cannot be used:

- `.github/workflows/testflight.yml` sends a build to TestFlight from a GitHub Mac. It is the one
  workflow that reads stored keys (the four App Store Connect secrets).
- `.github/workflows/ios-verify.yml` compiles one commit on a GitHub Mac and, when asked, draws
  the snapshots on an iPhone simulator. It reads no stored key.

The repository is public, so a GitHub Mac costs nothing, but each stays hand-started. The README
says how to start each, how long it takes and where
its results land, and `scripts/check_workflows.py`, whose tests are in `scripts/check.sh`, keeps
every workflow to that (only `testflight.yml` is let through to read a stored key).
