# Pond

One iPhone app for a couple that hosts several mini apps. It opens in the photo feed, and one
button leads to the others.

| Mini app | What it is | State |
|---|---|---|
| `instaduck` | InstaDuck: an Instagram-style feed made from shared Google Photos albums, with stories, carousels, likes, comments and captions | working; this is what was imported |
| `daily` | One photo a day at the same surprise moment; your partner's stays hidden until you post yours | planned |
| `questions` | One question a day; the answers are revealed when both have answered | planned |
| `lift` | A 16-week training log, each partner on their own variant | planned |

Pond began as an import of InstaDuck (commit `878bff4`) and is an app of its own: bundle id
`com.wesleyzhao.pond`, its own TestFlight entry, its own backend (Vercel project `pond-api`).
InstaDuck stays installable and untouched.

Licence: MIT, see [`LICENSE`](LICENSE). How the public repository is made from this one, and how
work goes on there: [`docs/PUBLIC.md`](docs/PUBLIC.md).

## The plan and the decisions

- [`docs/PLAN.md`](docs/PLAN.md) is the plan of record: what was decided, the order things are
  built in, and how each step is checked. Where it disagrees with anything else, it wins.
- [`docs/design/`](docs/design) holds the proposals the plan was made from.
- [`decisions.tsv`](decisions.tsv) has one row per decision: when, what, why, the evidence and
  how it turned out.

## Layout

```
docs/                          the plan, the proposals, ARCHITECTURE.md (app and backend contract),
                               PUBLIC.md (how the public repository is made)
decisions.tsv                  the decision log
ios/Pond/                      the SwiftUI app (iOS 18+): Shell/ is the app around the mini apps,
                               MiniApps/<Name>/ holds each mini app's views, Design/ and
                               Components/ are shared by all
ios/Packages/PondKit/          everything that is not a view, as one Swift package: PondCore
                               (the space, the store, HTTP) and one target per mini app
                               (InstaDuckCore, DailyCore, QuestionsCore, LiftCore, GroceryCore).
                               Pure Swift; builds and is tested on Linux
ios/PondUITests/               UI tests against a made-up couple
ios/PondSnapshotTests/         draws each screen from the made-up couple into a PNG, for reading
ios/ci_scripts/                what Xcode Cloud would run after its clone: ci_post_clone.sh makes
                               the project (optional, see "Running the app")
backend/                       Vercel Functions and Postgres (backend/README.md)
design/icon/                   the source of the app icon
scripts/check.sh               every free check in one command
scripts/check_boundaries.py    which Swift module may import which
scripts/check_public.py        no tracked file holds private-looking data
scripts/public_scrub_decisions.py  the copy of decisions.tsv for a public export
scripts/export_public.py       one commit as a new one-commit repository, checked: how this
                               public repository was made (docs/PUBLIC.md is the record)
scripts/pre_push.py            the pre-push hook of the public repository (--install,
                               --verify-installed): no push publishes a private-looking value
scripts/check_workflows.py     what a GitHub Actions workflow here may and may not do
scripts/ios_verify_results.py  what ios-verify.yml does to a run's results before they leave a
                               machine (pictures taken apart, logs redacted, all checked)
scripts/snapshots_local.sh     renders every registered screen to a PNG on the owner's Mac
scripts/testflight_local.sh    builds and uploads to TestFlight: on the owner's Mac, or on one
                               of GitHub's when testflight.yml runs it
scripts/testflight_report.py   what testflight.yml says about a run, as annotations
scripts/setup/                 the one-time TestFlight setup helper (scripts/setup/README.md)
testflight.json                which app this repository holds
.github/workflows/ios-verify.yml   one commit built on a GitHub Mac, by hand only
.github/workflows/testflight.yml   an upload from a GitHub Mac, by hand only
```

Only `InstaDuckCore` and `PondCore` hold code so far; the other targets are placeholders until
their pull requests. `docs/design/lean.md`, section 1, says what goes where.

## Checking a change

```sh
scripts/check.sh                 # everything
scripts/check.sh backend swift   # only the groups named
```

Run it before every pull request. In order it runs:

| Group | What |
|---|---|
| `boundaries` | `scripts/check_boundaries.py`: a mini app's code imports `PondCore` and its own Core, never another mini app's; Core targets import no screen or device framework; in `ios/Pond/Shell` only `Registry.swift` imports a mini app's Core; what the app target shares outside `MiniApps` and `Shell` (`Design`, `Components`) imports no mini app's Core |
| `public` | `scripts/check_public.py`: no tracked file but `decisions.tsv` holds a home folder path, a personal e-mail address, a Google Photos link, key or picture address that is not a made-up fixture, a coordinate with five or more decimals, a signing team id, an app id, a hosting id, a device or couple name of people who are not made up, or a private key. `decisions.tsv` is left to `scripts/public_scrub_decisions.py`, which the public export runs over it |
| `scripts` | the Python tests of the scripts themselves, including the upload script run against stand-ins for Xcode's tools; `scripts/check_conformance_format.py` on `docs/conformance/records.json`; `scripts/test_snapshots_local.sh`, the snapshot script run against stand-ins for xcodegen and xcodebuild. Among the Python tests: `scripts/check_workflows.py` on every workflow file, the steps of `ios-verify.yml` run against stand-ins, and Xcode Cloud's `ios/ci_scripts/ci_post_clone.sh` run against stand-ins |
| `backend` | `npm run typecheck` and `npm test` in `backend/` (Postgres in-process, no network) |
| `swift` | `swift test` on `ios/Packages/PondKit` |

It prints one line per check with PASS or FAIL and the time it took, keeps the full output in
`build/check/`, goes on after a failure and exits non-zero if anything failed. It needs
Python 3, Node 22 and Swift 6 (on Linux it also looks for Swift in `/opt/swift/usr/bin`).

What it cannot check is anything that needs Xcode: that the app compiles, and what the screens
look like. That happens on the owner's Mac, or on one of GitHub's Macs started by hand (the next
sections); `docs/PLAN.md` says which pull requests need it.

## Two workflows, started by hand

Nothing on GitHub runs by itself: no workflow runs on a push, a pull request, a tag or a
schedule, and none is to be added that does. `scripts/check.sh`, run by whoever makes the
change, stays the check for every change. The owner's Mac stays the free way to compile the app
and draw its screens (`scripts/snapshots_local.sh`) and to send a build to Apple
(`scripts/testflight_local.sh`, see [`scripts/setup/README.md`](scripts/setup/README.md)).

For the days that Mac is shut there are two workflow files. Each runs only when a person
starts it, and does its Mac work on one of GitHub's Macs. The repository is public, so GitHub's
standard runners, the Macs included, cost nothing; the rules stay all the same (hand-started,
a time limit on every job, a run started again cancels the one still going), because a Mac
minute is still the scarcest thing this repository uses:

| File | What it is for | Stored keys |
|---|---|---|
| [`.github/workflows/ios-verify.yml`](.github/workflows/ios-verify.yml) | compiles one commit and, when asked, draws its screens on an iPhone simulator (next section) | none |
| [`.github/workflows/testflight.yml`](.github/workflows/testflight.yml) | sends a build to TestFlight with the same upload script the Mac runs ("Sending a build to TestFlight from GitHub's Macs" below) | the four App Store Connect secrets |

## Checking a commit on GitHub's Macs

`ios-verify.yml` builds one commit in a job on a GitHub Mac (the `macos-26` image, Xcode 26.6,
an iPhone simulator), then publishes the results from a second, short job on Linux. That can be
any commit of this repository, also one on a branch that does not have the workflow file. What the job does is chosen with `what`:

| `what` | The job |
|---|---|
| `snapshots` | builds the `PondSnapshots` scheme for the simulator and runs it: every registered screen is drawn into a PNG, which also proves that the app compiles |
| `build` | only compiles the app, the UI tests and the snapshot cases (`build-for-testing` of the `Pond` scheme) and runs nothing |

It reads no stored key and cannot sign for or upload to Apple; that is `testflight.yml`'s job.

**How long.** Free, as the repository is public, but not quick: the first run here took 23
minutes on the Mac (370 s to build, 807 s to draw 150 pictures) and 11 seconds to publish. The
Mac job is stopped after 45 minutes at the latest (the snapshot step alone may take 22, room
for a suite twice the size of December 2026's on a fast runner), the Linux job that publishes
after 6. Run `scripts/check.sh` on the commit first: what fails there fails on the Mac too,
only later.

**Starting it.** On GitHub: Actions > ios-verify > Run workflow, with the full 40-character
sha of the commit. Or with the REST API:

```sh
gh api -X POST repos/wesleyzhao/pond-for-two/actions/workflows/ios-verify.yml/dispatches \
  -f ref=main -f 'inputs[commit]=<the full 40-character sha>' -f 'inputs[what]=snapshots'
```

`ref` is the branch the workflow file is read from, not what is built. GitHub takes the call
only when the file is on the default branch. Starting the same `what` for the same commit
again cancels the run that is still going.

**Only for code you trust.** The Mac job runs the code of the commit it builds (the scripts
of the project file, the plugins of its packages, its tests), as the same user as every step
after it. So that job may only read the repository: nothing in it holds a token that can write.
The push is a second job, on Linux, that is given only the results, as an artifact, and never
checks out or runs the commit. It takes that artifact as data that may be hostile (below). What
the commit can still do is make its own results lie (wrong pictures, a wrong summary on its own
branch) and spend the Mac's minutes. So never start it for a sha from a fork, or from anyone
whose code you would not run on your own Mac: GitHub fetches such a sha like any other.

**The results.** Both jobs take `scripts/check_public.py` and `scripts/ios_verify_results.py`
as the workflow's own commit has them (`GITHUB_WORKFLOW_SHA`, never the built commit's), and
use them on the results before they leave their machine:

- The Mac job's step "Redact the results" runs whatever happened before it. It copies only what
  the results may hold into a new folder. Each picture is taken apart: only a whole PNG with
  nothing after its end, image data that is what its header says, and the chunks a picture
  needs (IHDR, PLTE, IDAT, IEND, sRGB, gAMA, cHRM, pHYs, sBIT) are kept; text chunks, Exif and
  the like are taken out, and a picture that is anything else is left out and named by why.
  With the logs unpacked first, it replaces every span the check would flag in every other
  file by `[redacted:<rule>]`, noting in
  `summary.txt` how many per file and rule; a log still flagged after that, or a file whose name
  is flagged, is left out and named (by the rule only, when it is the name). Then it runs the
  check over all of it. Only a clean folder is uploaded, as the artifact `ios-verify-results`,
  kept one day. No step prints a line of a log to the job log before that: the summary's short
  form and the annotations are printed by this step, redacted.
- The job that publishes downloads the artifact as the one zip it is and reads it member by
  member: only `summary.txt`, `png/<name>.png` and `logs/<name>.gz`, never a link, a `..` or
  absolute path, a flagged name, or past a size or a count; a second file of the same name is
  left out and named. It takes the pictures apart and redacts and checks everything again,
  writes `SHA256SUMS` itself from the pictures that are there, and calls the run a PASS only
  when the summary says so and the Mac job succeeded; otherwise `summary.txt` is made to start
  with `RESULT: FAIL` and a line that says why, the rest kept below. A summary that is still
  not clean, or a check that cannot be fetched or run, pushes nothing and fails the job; the
  job log says which file and rule, never the text. With no artifact at all, it pushes a
  summary that says so.

The job that publishes pushes one commit, without a parent and without the source, to a branch
of its own:
`ci-results/<first 12 of the sha>-<run number>`. A run that is started again under the same
number adds `.<attempt>`. On that branch:

- `summary.txt`: `RESULT: PASS` or `RESULT: FAIL` with the reason, the commit, Xcode, the
  simulator, how the build was signed, how long each phase took, the test counts, every failed
  test with its message, the errors of the build, up to 80 of its warnings, and the last 60
  lines of the log
- `png/`: the pictures, and `SHA256SUMS` of them, which is empty when there are none
- `logs/`: every log of the run, gzipped

```sh
git fetch origin 'refs/heads/ci-results/*:refs/remotes/origin/ci-results/*'
git show origin/ci-results/<first 12 of the sha>-<run number>:summary.txt
```

The pictures come from an iPhone simulator, not from "My Mac (Designed for iPad)" as those of
`scripts/snapshots_local.sh` do, so the two sets are not the same pixels. The result line and
the first errors are also written as annotations on the run, for when the branch is not there:
the push is refused when a ruleset or a branch protection rule covers `ci-results/*`.

Every step has a time limit of its own, and the limits of the Mac job's steps add up to 44
minutes, so a build or a test run that hangs is stopped with the minutes still there to redact
and hand over what there is. The step that redacts has 3 minutes: two logs of 95 MB each (the
largest the summary script packs is 100 MB) took about a minute on a Linux machine. A suite
cut off by its limit is said so in `summary.txt`: how many tests had passed and which one was
running.

**Removing old results.** A results branch is only there to be read, and it is public like
every branch here. Delete it when it has been read.

```sh
git push origin --delete ci-results/<first 12 of the sha>-<run number>

# all of them
for branch in $(git ls-remote --heads origin 'ci-results/*' | sed 's#.*refs/heads/##'); do
  git push origin --delete "$branch"
done
```

## Sending a build to TestFlight from GitHub's Macs

`.github/workflows/testflight.yml` runs `scripts/testflight_local.sh`, the script the owner's Mac
runs, on one of GitHub's Macs. It takes one input, `what`:

| `what` | Jobs | What happens |
|---|---|---|
| `upload` (the default) | `preflight` on Linux, then `upload` on a Mac | Linux first: are the four secrets there and shaped like what they are, does `testflight.json` name an app, does Apple take the key and know the app. Only then the Mac: build, sign, send. It does not wait for Apple to process the build |
| `status` | `status` on Linux | One look at the newest builds in App Store Connect (`scripts/testflight_status.py`), no waiting |

**How long.** Free, as the repository is public. The same upload of InstaDuck took 3 minutes
19 seconds; what Pond's takes is known after its first run. The Mac job is stopped after 30
minutes at the latest and its build step after 24. The Linux job takes seconds. A newer run takes
the place of an older one of the same kind, and a `status` run never stops an upload.

**Which Mac.** `macos-26`, the standard Apple silicon runner, by its name and not as
`macos-latest`: that label moves to the next macOS by itself, and an upload would change its
tools without anyone deciding so. Xcode 26.6 is chosen by its path while the image has it; when
it is gone the image's default Xcode builds. The annotation of a run says which Xcode it was
either way. Moving to a newer image or Xcode is a change of two lines in the workflow.

**The four secrets.** The workflow reads them from the repository's secrets (Settings, Secrets
and variables, Actions):

| Secret | What it is |
|---|---|
| `ASC_KEY_ID` | the id of the App Store Connect API key (`key_id` in the setup helper's `config.json`) |
| `ASC_ISSUER_ID` | the Issuer ID of the team's keys (`issuer` there) |
| `ASC_PRIVATE_KEY` | the whole text of the key file `AuthKey_<key id>.p8`, line breaks included |
| `APPLE_TEAM_ID` | the team id (`team_id` there) |

Pond's setup helper stores none of them: it lost its GitHub route when the code was imported
(InstaDuck's helper has one, `--ci`, for its own repository). A person stores them, once, either
on that Settings page or from the Mac that has the key, with GitHub's `gh` signed in:

```sh
work=~/projects/pond-build/work          # the helper's work folder
note() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$work/config.json" "$1"; }
gh secret set ASC_KEY_ID      --repo <owner>/<name> --body "$(note key_id)"
gh secret set ASC_ISSUER_ID   --repo <owner>/<name> --body "$(note issuer)"
gh secret set APPLE_TEAM_ID   --repo <owner>/<name> --body "$(note team_id)"
gh secret set ASC_PRIVATE_KEY --repo <owner>/<name> < ~/.appstoreconnect/private_keys/AuthKey_"$(note key_id)".p8
```

No value is printed, and the key goes from its file to GitHub without passing through a command
line. On the runner it is written to a file only for the step that needs it and removed again,
whatever happens.

**Starting it.** GitHub only offers a workflow that is on the default branch, so the file has to
be on `main` first; which branch is built is then chosen at the start.

- By hand: Actions, `testflight`, "Run workflow", pick the branch and `upload` or `status`.
- With `gh`: `gh workflow run testflight.yml --ref <branch> -f what=upload`
- With the REST API, which answers 204 and no run id, so the run is looked up next:

```sh
gh api -X POST repos/<owner>/<name>/actions/workflows/testflight.yml/dispatches -f ref=<branch> -f 'inputs[what]=upload'
gh api 'repos/<owner>/<name>/actions/workflows/testflight.yml/runs?event=workflow_dispatch&per_page=1' \
  --jq '.workflow_runs[0] | {id, display_title, status, conclusion, head_sha}'
```

**Reading the result.** Everything a run has to say is an annotation of one of its jobs, so it can
be read without the run's logs:

```sh
gh api repos/<owner>/<name>/actions/runs/<run id>/jobs \
  --jq '.jobs[] | {id, name, status, conclusion, steps: [.steps[] | {name, conclusion}]}'
gh api repos/<owner>/<name>/check-runs/<job id>/annotations --jq '.[] | {annotation_level, title, message}'
```

| Title | Level | Job | What it says |
|---|---|---|---|
| `status` | notice | `status` or `preflight` | the newest builds: number, Apple's processing state, what the testers have |
| `status` | failure | `status` or `preflight` | Apple did not take the key, does not know the app, or could not be reached from the runner ("answered 0", a failure of the network and not of the key); what it answered and what that means |
| `preflight` | failure | `status` or `preflight` | which secrets are missing or misshapen and where the four are stored, or what is wrong with `testflight.json`; no Mac was started |
| `uploaded` | notice | `upload` | the build number and the commit it was made from, the bundle id and version, which Xcode, and how long building and sending took |
| `failed in <phase>` | failure | `upload` | the phase (`setup`, `xcodegen`, `archive`, `export` or `upload`), the machine, and what the upload script said, with times |
| `errors` | failure | `upload` | the errors of the logs, each once, with paths from the top of the repository |
| `last lines of <log>` | failure | `upload` | the last 25 lines of the log of the step that failed |

The team id, the key id and the Issuer ID never appear: `<team id>`, `<key id>` and `<issuer id>`
stand where they would, and `<token>` where a sign-in token made from the key would, should a
tool ever print one. `scripts/testflight_report.py` writes all of it, and
`scripts/test_testflight_report.py` holds it to that. The same script passes the upload script's
lines on to the run's log, and changes any that the runner would take for a command of its own
(`::error::` at the start of a line, `##[error]` anywhere in it): what a compiler or Apple says is
text there, never an instruction.

**What a run takes in from outside.** Two things, each named by its commit so that neither can
change by itself on a machine that holds the key: `actions/checkout` (v7.0.1) in the workflow,
and Nuke (12.9.0) in `ios/project.yml`, which `scripts/test_ios_packages.py` holds to a commit.
XcodeGen comes from Homebrew, as on any Mac without it.

**Somewhere else.** The workflow names no repository and needs only `ios/`, `scripts/`,
`testflight.json` and its own file, so those four can be copied into another repository that has
the secrets and be started there. A file `SOURCE_COMMIT` at the top of such a copy says
which commit of this repository it is, and the build carries that instead of the other
repository's commit.

**The Mac route stays.** `scripts/testflight_local.sh` on the owner's Mac does the same; see
[`scripts/setup/README.md`](scripts/setup/README.md). TestFlight uploads otherwise go through
`testflight.yml`, started by hand. Xcode Cloud is not the route any more (below).

## The rules for every workflow

1. A Mac job runs only when it is started by hand (`workflow_dispatch`). Never on a push, never
   on a pull request, never on a schedule.
2. Everything that can be tested off a Mac is tested with `scripts/check.sh` first. A check
   that has to run on GitHub runs on `ubuntu-latest`.
3. Every workflow has a `concurrency` with `cancel-in-progress`, and every job a
   `timeout-minutes`.
4. Keep it simple. A stored key is read by `testflight.yml` alone, the one workflow that signs
   and uploads; every other workflow reads none.

`scripts/check_workflows.py` holds what of this a script can check, for every file in
`.github/workflows`; its top says exactly what. Its tests are part of `scripts/check.sh`, so a
workflow that breaks a rule fails the check before it can run.
`scripts/test_ios_verify_workflow.py` runs the steps of `ios-verify.yml` themselves, against
stand-ins for Xcode's tools, and `scripts/test_testflight_report.py` holds what `testflight.yml`
reports.

## Running the app

```sh
cd ios && xcodegen generate && open Pond.xcodeproj    # brew install xcodegen
```

The Xcode project is not committed: XcodeGen makes it from `ios/project.yml`. Builds reach
TestFlight through `testflight.yml` or the owner's Mac. Xcode Cloud is no longer the build route:
it still points at the older private repository Pond came from, and is optional. Should it be
pointed here, `ios/ci_scripts/ci_post_clone.sh` is what it runs right after its clone.
It writes the build number (the UTC time, as `scripts/testflight_local.sh` numbers builds) and
the commit into Xcode Cloud's copy of `project.yml`, runs `xcodegen generate`, then turns
automatic package resolution back on and resolves the packages once, because Xcode Cloud builds
with it off and a generated project carries no `Package.resolved`. It stops at the first
failure. Only Xcode Cloud runs it for real; `scripts/test_ci_post_clone.py` (part of
`scripts/check.sh`) runs it against stand-ins for xcodegen, xcodebuild, defaults and brew.

The launch argument `-demo 1` runs it with a made-up couple and no network; add
`-demoSignedOut 1` to start at "Who's holding this phone?". The backend's own setup is in
[`backend/README.md`](backend/README.md).
