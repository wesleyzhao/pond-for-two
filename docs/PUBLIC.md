# How Pond became public

Pond's code has lived here, in a public repository, since 21 December 2026. An older private
repository holds its history before that; it is frozen and kept only for that history. This file
is the record of how the switch was made, what is public besides the code, and the rules for
working here, which still hold.

Why public: GitHub's standard runners, the Macs included, cost nothing in a public repository,
so the two hand-started workflows (`ios-verify.yml` for a commit's screens, `testflight.yml` for
an upload) run for free. Xcode Cloud is no longer the way builds reach TestFlight: that is
`testflight.yml`, started by hand (`README.md`).

The older repository could not itself be made public. Its tree held nothing private any more
(`scripts/check_public.py` saw to that, as the `public` check of `scripts/check.sh`), but its
history and the refs GitHub keeps for old pull requests still did, and neither can be rewritten
away on GitHub's side. So this repository is a new one: a copy of one commit's tree with a single
commit of its own, made by `scripts/export_public.py`, which stays here as the record of how.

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

## How the switch was made

The runbook's steps, in the order it set them:

1. **Before the export, merged and live:** the backend hardening (ceilings and reserves a
   stranger cannot use up), to be deployed and checked live before the code was public, since
   anyone can now read exactly how the live backend answers; and the second job of `ios-verify.yml`,
   so that the job where a built commit's code runs holds no token that can write.
2. **Export** of `main` as above, with `scripts/check.sh` run inside the export.
3. **The repository**: created empty on GitHub, private at first; the export pushed to it as
   its only remote after `python3 scripts/pre_push.py --verify-installed`; the settings below
   set; the pushed tree read once on GitHub; then made public.
4. **The older repository** frozen, not deleted: its history is the only record of the
   decisions before the export.

The first `ios-verify.yml` run here (`what=snapshots`, on the exported commit) passed end to
end and published its 150 pictures.

## Its settings

Set by hand by the owner; Settings on GitHub is where to check them.

- Actions, General, "Fork pull request workflows from outside collaborators": require approval
  for all outside collaborators.
- Actions, General, "Workflow permissions": read repository contents (read-only). A
  workflow's own `permissions:` still decides what its token may do: `ios-verify.yml` asks for
  read, and for write in its one job that publishes (for its results branch); `testflight.yml`
  for read.
- Code security: secret scanning on, and push protection on.

## What had to be pointed here afterwards

Nothing moved by itself: each of these is done by hand by the owner, and until it is done it
still works against the older repository. Check the one in question when in doubt.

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

Xcode Cloud: not needed and not the build route any more. It still points at the older private
repository and builds nothing from here. Its step, `ios/ci_scripts/ci_post_clone.sh`, came
along with the export, tested by `scripts/test_ci_post_clone.py`, so Xcode Cloud can be pointed
at this repository later if it is ever wanted. It is optional: nothing depends on it.

## What else is public

Not only the code. Anyone can also read:

- every branch, the `ci-results/*` branches included: `ios-verify.yml` pushes a run's summary,
  logs and screenshots there. It has two jobs. The Mac job builds the commit and runs its code,
  so it may only read the repository. Its step "Redact the results" takes the workflow's own
  commit's `check_public.py` and `ios_verify_results.py` (fetched before the commit is), copies
  only what the results may hold, takes each picture apart (a whole, plain PNG, kept with only
  the chunks a picture needs: no text chunk, no Exif), unpacks the gzipped logs, and in every
  other file replaces each span the check would flag by `[redacted:<rule>]` (`check_public.redact_bytes`:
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
  whole, plain PNGs and `logs/*.gz`, within sizes and a count), the pictures taken apart again,
  everything else redacted and checked again with the workflow's own commit's scripts, and
  `SHA256SUMS` written from the pictures that are there. `summary.txt` starts with
  `RESULT: PASS` only when the Mac job succeeded.
  Only a summary that is still not clean, or a check that cannot be fetched or run, pushes
  nothing and fails the job, and even then the job log and annotations say which file and rule,
  never the text. So a log the tools fill with address-shaped text (one test log once had 638
  such spans) does not cost the pictures and the summary of a run. The screenshots are of the
  made-up couple; what a picture shows is not read by the check, so keep it that way.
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
  refuses the push and says where, never the value. Never push with `--no-verify`.
- **Day to day:** work on a branch; run `scripts/check.sh` (the Linux gate) before every push;
  a second agent reviews the change; merge to `main`; then start the TestFlight upload by hand
  from `main` (Actions, `testflight`, Run workflow, or `gh workflow run testflight.yml --ref
  main -f what=upload`). `ios-verify.yml` draws a commit's screens the same way when they are
  wanted.
- **The workflow rules stay.** No workflow runs on a pull request, a push, a tag or a schedule;
  each is started by a person, every job and step has a time limit, and starting one again
  cancels the run still going. Only `testflight.yml` may read a stored key. Free minutes do not
  change these rules: in a public repository anyone can open a pull request, and a workflow
  that ran on one would run a stranger's code; and a Mac minute, free or not, is the scarcest
  thing the repository uses. `scripts/check_workflows.py` enforces them for every file in
  `.github/workflows`, and its tests are part of `scripts/check.sh`.
- **Still open from the switch:** take `decisions.tsv` out of `check_public.py`'s `SKIP` (it is
  published as it is, the export left it clean, and the pre-push hook already reads it).
