# Making Pond public

Why: GitHub's standard runners, the Macs included, cost nothing in a public repository. In
this private one every Mac minute costs money (`README.md` has the prices). Public, the two
hand-started workflows (`ios-verify.yml` for a commit's screens, `testflight.yml` for an upload)
run for free, and Xcode Cloud is no longer needed.

This repository cannot itself be made public. The tree at `main` holds nothing private any more
(`scripts/check_public.py` sees to that, as the `public` check of `scripts/check.sh`), but its
history and the refs GitHub keeps for old pull requests still do, and neither can be rewritten
away on GitHub's side. So the public repository is a new one: a copy of one commit's tree with a
single commit of its own, made by `scripts/export_public.py`. After the switch it is the only
home of the code. This repository is archived and kept only for its history.

The licence is MIT (`LICENSE`, "the Pond contributors").

## What the export does

```sh
python3 scripts/export_public.py ~/pond-public \
  --name "Pond" --email "<id>+<name>@users.noreply.github.com" \
  --commit origin/main --date 2027-01-01T00:00:00Z
```

- It reads the files the commit tracks out of git, never the working folder, so nothing
  untracked, ignored or half-edited goes along.
- It leaves out results, scratch and build folders, the setup helper's notes, key and
  certificate files, logs and `.env` files, and anything the commit's own `.gitignore` ignores.
  Every path it leaves out is printed. Today that list is empty.
- It writes `decisions.tsv` through `scripts/public_scrub_decisions.py`.
- It runs every rule of `scripts/check_public.py` over every file it wrote, `decisions.tsv`
  included. One finding and it stops, removes what it wrote, and prints where the finding is
  (never the value).
- It refuses an export without `LICENSE` at its top (checked after everything it leaves out).
- It makes a new git repository there with one commit on `main`. The address must be a GitHub
  noreply address, and the name "Pond" or "Pond contributors" unless `--allow-name` is given;
  there is no default. The message names the source commit by its first 12 characters. No
  reflog is written, so no local user or host name ends up in it. It adds no remote and pushes
  nothing. The source repository is only read.
- It installs the pre-push hook (below) in the new repository, so its first push is checked.

The same commit, name, address and date give the same commit id, so an export can be made again
and compared. Run `scripts/check.sh` inside the export before it goes anywhere.

`check_public.py` finds values by their shape. A real person's first name has no shape it can
find, so read names in new text yourself.

## The switch, by hand

1. **Before exporting, merged here and live:**
   - the backend hardening (branch `harden-public-backend`: ceilings and reserves a stranger
     cannot use up). Once the source is public, anyone can read exactly how the live backend
     answers, so it must be merged, deployed to `pond-api` and checked live BEFORE the
     repository is made public, not after.
   - (done) the second job for `ios-verify.yml`'s results push: the Mac job, where the built
     commit's code runs, may only read; the push is a job of its own on Linux that gets only
     the results, as an artifact.
2. **Export** `main` as above and run `scripts/check.sh` inside the export.
3. **Make the repository.** Create a new, empty repository on GitHub, private at first. Add it
   as the only remote of the exported folder, run
   `python3 scripts/pre_push.py --verify-installed` there, and push `main`. Set the settings
   below, read the pushed tree once on GitHub, then make it public (Settings, General, Danger
   Zone).
4. **Archive this one** (Settings, General, Archive) once the three things below point at the
   new repository. Do not delete it: its history is the only record of the decisions before
   the export.

## Settings of the public repository

- Actions, General, "Fork pull request workflows from outside collaborators": require approval
  for all outside collaborators.
- Actions, General, "Workflow permissions": read repository contents (read-only). A
  workflow's own `permissions:` still decides what its token may do: `ios-verify.yml` asks for
  read, and for write in its one job that publishes (for its results branch); `testflight.yml`
  for read.
- Code security: secret scanning on, and push protection on.

## What is pointed at the new repository afterwards

Nothing moves by itself; until each is done it still works against the old repository.

1. **The four Actions secrets** that `testflight.yml` reads: `ASC_KEY_ID`, `ASC_ISSUER_ID`,
   `ASC_PRIVATE_KEY` and `APPLE_TEAM_ID`. Secrets do not travel with the code. They are stored
   again in the new repository from the owner's Mac, once, because the key file is only there:
   the `gh secret set` lines under "The four secrets" in `README.md`, with the new repository's
   name. Then delete them from the old one.
2. **The Vercel project's Git link.** In Vercel, the project's Settings, Git: disconnect the old
   repository and connect the new one. Keep the Root Directory `backend` (`backend/README.md`)
   and the same production branch, and check that the next push to it makes a deployment.
3. **This tooling's remotes.** Every clone the agents work in, and the repository their
   sessions are started on, move to the new repository by a FRESH clone of it, with the hook
   installed. Never `git remote set-url` on a clone of the private repository: it keeps the
   private history and branches, and a push from it could publish them. (The hook refuses a
   clone with another remote, or with remote-tracking branches the remote does not have, and
   reads every commit the remote does not have; a fresh clone is still the rule.) Old clones
   of the private repository are deleted, not repointed.

No longer needed: Xcode Cloud and the `testflight` branch it builds from. The testflight
workflow on a free GitHub Mac does the same upload. Xcode Cloud's step,
`ios/ci_scripts/ci_post_clone.sh`, is on `main` and goes along with the export, tested by
`scripts/test_ci_post_clone.py`, so Xcode Cloud can be pointed at the new repository later if
it is wanted. It is optional: nothing depends on it. Old `ci-results/*` branches are not
exported; delete them as `README.md` says.

## What else is public

Not only the code. In a public repository anyone can also read:

- every branch, the `ci-results/*` branches included: `ios-verify.yml` pushes a run's summary,
  logs and screenshots there. It has two jobs. The Mac job builds the commit and runs its code,
  so it may only read the repository. Its step "Redact the results" takes the workflow's own
  commit's `check_public.py` and `ios_verify_results.py` (fetched before the commit is), copies
  only what the results may hold, unpacks the gzipped logs, and in every file but the pictures
  replaces each span the check would flag by `[redacted:<rule>]` (`check_public.redact_bytes`:
  the same rules, no second set; again until nothing changes; UTF-16 and UTF-32 logs in their
  own encoding, a binary log in its text runs). `summary.txt` gets a `REDACTED` part with how
  many per file and rule, never the text. A log still flagged after that, or a file whose name
  is flagged, is left out and named under `LEFT OUT` (a flagged name by its rule only). Then the
  check runs over all of it, and only a clean folder is handed on.
- every Actions artifact, for as long as it is kept. The Mac job hands its redacted results to
  the second job as the artifact `ios-verify-results`, kept one day; anyone signed in to GitHub
  can download it meanwhile. It is the same redacted folder the branch gets, before the second
  pass.
- that second job, on Linux, is the only one that may write. It never checks out or runs the
  commit, and takes the artifact as data that may be hostile: the zip is read member by member
  (no link, no `..` or absolute path, no flagged name, only `summary.txt`, `png/*.png` that are
  PNGs and `logs/*.gz`, within sizes and a count), then redacted and checked again with the
  workflow's own commit's scripts, and `SHA256SUMS` is written from the pictures that are there.
  Only a summary that is still not clean, or a check that cannot be fetched or run, pushes
  nothing and fails the job, and even then the job log and annotations say which file and rule,
  never the text. So a log the tools fill with address-shaped text (run 5's test log had 638
  such spans) does not cost the pictures and the summary of a paid run. The screenshots are of
  the made-up couple; pictures are not read by the check, so keep it that way.
- every Actions run's log and annotations. `ios-verify.yml` prints no line of a build or test
  log before its step "Redact the results" (xcodebuild writes to its log files only; the steps
  print counts), and that step prints the summary's short form and the annotations only after
  the same redaction, a line still flagged after it replaced by the rules that flag it.
- every Actions run's log and annotations, of `testflight.yml` too. Those print no key
  (`README.md` says what stands in their place), but anything a build prints is in them.
- every pull request, issue and comment.

## Working in the public repository

Every push is published at once: a branch's as much as `main`'s, and GitHub keeps what was
pushed even after a force-push over it. So the check of private values has to pass before ANY
push, not only before a merge.

- **Install the pre-push hook** in every fresh clone, and check it:

  ```sh
  python3 scripts/pre_push.py --install
  python3 scripts/pre_push.py --verify-installed
  ```

  `--install` makes the hooks folder when there is none and writes one self-contained file
  there (the hook with `check_public.py` in it), shared by every worktree of the clone and
  depending on none of them. Run it again after either file changes; `--verify-installed`
  fails when the hook is missing, not executable, out of date or does not work. Before each
  push the hook asks the remote what it has and runs every rule of `check_public.py` over
  everything else the push would send: every new file (`decisions.tsv` included, which is
  published as it is from now on, and text inside binary or UTF-16 files), and every new
  commit's and tag's author, committer and message. One finding, or a check that cannot run,
  refuses the push and says where, never the value. Never push with `--no-verify`. (It is not
  for this private repository: here `decisions.tsv` still holds raw values, so it would
  refuse.)
- **Day to day:** work on a branch; run `scripts/check.sh` (the Linux gate) before every push;
  a second agent reviews the change; merge to `main`; then start the TestFlight upload by hand
  from `main` (Actions, `testflight`, Run workflow, or `gh workflow run testflight.yml --ref
  main -f what=upload`). `ios-verify.yml` draws a commit's screens the same way when they are
  wanted.
- **The workflow rules stay.** No workflow runs on a pull request, a push, a tag or a schedule;
  each is started by a person. Only `testflight.yml` may read a stored key. Free minutes do not
  change either rule: in a public repository anyone can open a pull request, and a workflow
  that ran on one would run a stranger's code. `scripts/check_workflows.py` already enforces
  both for every file in `.github/workflows`, and its tests are part of `scripts/check.sh`.
- **First changes in the new repository:** take `decisions.tsv` out of `check_public.py`'s
  `SKIP` (it is now published as it is, and the export left it clean), and update the price
  notes in `README.md`.
