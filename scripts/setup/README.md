# TestFlight tools

What gets Pond from this repository into TestFlight, and keeps sending builds, with as few
clicks by a person as Apple allows. Everything here runs on the Mac of the Apple Developer
account holder. When that Mac is shut, the same upload script runs on one of GitHub's Macs
instead, only when someone starts it (free, as the repository is public): see "Sending a build to
TestFlight from GitHub's Macs" in the [README at the top](../../README.md). The other workflow
there, `ios-verify.yml`, only compiles a commit for a simulator when a person starts it, and
reads no Apple key.

Which app the repository holds is said by `testflight.json` at its top.

| File | What it does |
|---|---|
| `scripts/setup/ios_setup.py` | One-time setup: opens a page with the steps only a signed-in person can do, does the rest through Apple's API, then builds and uploads the first build |
| `scripts/testflight_local.sh` | Builds, signs and uploads. Every build that reaches Apple goes through it: the helper runs it, and so does the workflow on GitHub's Macs |
| `scripts/testflight_status.py` | Asks Apple where the builds stand (`--wait` until the newest is processed). Runs on Linux too: it needs `python3`, `openssl` and `curl` |
| `scripts/testflight_report.py` | Only the workflow uses it: checks the repository secrets before a Mac is started, and says what a run did as annotations, which can be read without the run's logs |
| `scripts/ui_tests_local.sh` | Runs the app's UI tests on a simulator and saves their screenshots, using `scripts/export_screenshots.py`. The one tool here that needs a simulator runtime; nothing installs one for you |
| `scripts/setup/app.sh` | Shared by the shell scripts: reads `testflight.json`, runs XcodeGen, finds the project |
| `scripts/setup/notes.py` | Shared by the upload and status scripts: reads the key id, the Issuer ID and the team id from the helper's notes |

## How the code reaches the Mac

The Mac does not hold a checkout of this repository. It keeps a bare mirror, and a build is made
from the files of one named commit, unpacked into a folder of their own. For example:

```sh
repo=~/projects/pond-build/repo.git
commit=<the full id of the commit to build>
git --git-dir "$repo" fetch origin
mkdir ~/projects/pond-build/"$commit"
git --git-dir "$repo" archive "$commit" ios scripts testflight.json | tar -x -C ~/projects/pond-build/"$commit"
echo "$commit" > ~/projects/pond-build/"$commit"/SOURCE_COMMIT
```

The last line matters. An unpacked tree has no history, so the file `SOURCE_COMMIT` at its top is
how a build knows which commit it is. A folder per commit also keeps each tree clean: unpacking
over an older tree would leave files behind that the new commit no longer has, and they would be
built too.

## The first build

On the Mac, in that tree:

```sh
python3 scripts/setup/ios_setup.py --work ~/projects/pond-build/work
```

`--work` is where the helper keeps its notes. Without it they sit next to the helper, inside a
tree that the next build replaces.

| Step | Who | What |
|---|---|---|
| App Store Connect key | a person, once per Apple team | Create a key with Admin access, download it, copy the Issuer ID. The helper finds both, checks them with Apple and moves the key to `~/.appstoreconnect/private_keys`. A later app on the same Mac skips this |
| App ID | the helper | Registers the bundle id and reads the Team ID from it |
| App record | a person | Apps, +, New App, four fields. Apple has no API for it; the page says what to type and notices when it exists |
| Testers | the helper | Makes an internal TestFlight group and adds the people picked on the page |
| Xcode | the helper | Checks that Xcode is installed, its license accepted and the iPhone SDK there. No simulator is downloaded |
| Build and upload | the helper | Runs `scripts/testflight_local.sh` on the tree as it stands. It fetches no code of this repository; Xcode fetches the packages the project names, and XcodeGen is installed with Homebrew when it is missing |
| Processing | the helper | Waits until Apple has processed the build |

Run it again at any time: it skips what is done. `--repo` names another tree to build and
`--config` another `testflight.json`.

## Every later build

One command, with nothing to type in, in the tree of the commit to build:

```sh
scripts/testflight_local.sh --work ~/projects/pond-build/work
python3 scripts/testflight_status.py --work ~/projects/pond-build/work --wait   # says when Apple has processed it
```

The key id, the Issuer ID and the team id come from the notes the helper left in that folder at
the first build: `config.json`, then `~/.appstoreconnect/setup.json` for the key and the issuer
and `status.json` for the team (an older helper kept the team only there).
`ASC_KEY_ID`, `ASC_ISSUER_ID` or `APPLE_TEAM_ID` in the environment wins over the notes, and
without `--work` both scripts look next to the helper. If a value is found nowhere, the upload
script stops before it builds and names it. It never prints the values.

Before anything is sent the script checks two things:

- **It is the right app.** After the build it reads `CFBundleIdentifier` from the built app and
  stops unless that equals `"bundleId"` in `testflight.json`, naming both. The upload goes to
  whichever App Store Connect record has the built app's bundle id, so a copy of this repository
  that renamed only one of the two would otherwise upload to the app it was copied from.
- **Which commit it is.** From `SOURCE_COMMIT` in the environment, else git when the tree is a
  checkout (with `-dirty` added when files differ from the commit; a `SOURCE_COMMIT` file in a
  checkout is not read), else the file `SOURCE_COMMIT` at the top of the tree, else `unknown`.
  The build gets it as the build setting `POND_SOURCE_COMMIT`, and
  `<iosDir>/build/testflight/last-build.txt` holds `<build number> <commit>` for the last build
  Apple took. The helper keeps the same pair in its `config.json`.

Logs are in `<iosDir>/build/testflight`. Lines that start with `==> ` are progress.

## When nobody is at the Mac

The helper writes `HANDOFF.md` next to its notes: the page's address and every step that needs a
browser, as text. A Claude session with browser control on that Mac can do all of it from one
sentence: "Read `<path>/HANDOFF.md` and do what it asks." The owner still signs in to Apple
personally. Progress is in `status.json` in the same folder, without secrets, for whoever
started the helper to read.

## testflight.json

```json
{
  "name": "Pond",
  "bundleId": "com.wesleyzhao.pond",
  "repo": "wesleyzhao/pond-for-two",
  "sku": "pond",
  "nameIfTaken": "Pond for Two",
  "iosDir": "ios",
  "scheme": "Pond"
}
```

Only `name` and `bundleId` are required. `scheme` is the Xcode scheme to build (default: the
name), `iosDir` the folder with the project or XcodeGen's `project.yml`, `sku` and `nameIfTaken`
what the page tells the person to type when creating the app record. `repo` says where the code
lives; nothing here calls GitHub. An optional `checklist` adds steps of the app's own to the
setup page, for things only a person can do: each has `id`, `title`, `lines` (HTML), optional
`actions` (`label`, `url`) and `tick`.

## What is kept where

- The App Store Connect key: `~/.appstoreconnect/private_keys/AuthKey_<id>.p8` on the Mac, mode
  0600, and nowhere else. It is never printed, logged or passed on a command line; the token
  made from it goes to `curl` on standard input.
- Which key and Issuer ID work, for the next app: `~/.appstoreconnect/setup.json` (not secret).
- The helper's notes for one app: `status.json`, `config.json`, `setup.log`, `HANDOFF.md` in its
  work folder. `config.json` has what every later build reads: the key id, the Issuer ID and the
  team id. None holds a secret, and `.gitignore` lists them for when they sit next to the
  helper.

## Things learned the hard way

- **Signing needs no certificate on the build machine.** The archive is built unsigned and the
  export step signs it with the certificate Apple keeps for the team (the API key needs Admin
  access). If Apple refuses that, the script tries a development-signed archive, which needs one
  device registered to the team. Signing "to run locally" (`CODE_SIGN_IDENTITY=-`) is refused by
  Xcode for iOS devices.
- **An upload needs no simulator.** `xcodebuild archive -destination generic/platform=iOS`
  succeeds on a Mac with no simulator runtime at all (seen with Xcode 27.3). The helper used to
  insist on a runtime and fetch 9 GB by itself; it no longer looks. Only
  `scripts/ui_tests_local.sh` wants one (`xcodebuild -downloadPlatform iOS`).
- **Apple only takes uploads from a current Xcode.** An older Mac can still run the setup and
  the status script.
- **Internal testers must be people on the App Store Connect team** (Users and Access, any
  role). The helper adds the ones picked on its page to a group that gets every build.
- **Build numbers** are the UTC time of the build (`YYYYMMDDHHMM`), so they stay in order
  without anyone counting.
- **Without a privacy manifest** Apple sends a warning for apps that use `UserDefaults` and
  similar APIs: add a `PrivacyInfo.xcprivacy` to the app.
- **Every Xcode update stops everything until a person accepts the license again**: `xcrun`,
  `git` and even `/usr/bin/python3` answer "You have not agreed to the Xcode license
  agreements". It takes the Mac's password, so only its owner can do it:
  `sudo xcodebuild -license accept` in Terminal. The scripts and the helper say so when they see
  it. On a Mac that builds unattended, update Xcode on purpose, at a moment when its owner is
  there.

## Tests

```sh
scripts/check.sh scripts
```

That runs the helper's tests (`scripts/setup/test_ios_setup.py`: Apple and the Mac's tools are
replaced by fakes, and the token signature is checked with the real openssl) and the upload
script's (`scripts/test_testflight_local.py`: the real script in bash, with stand-ins for
`xcodebuild`, `xcodegen`, `codesign`, `plutil` and `PlistBuddy`), and the status script's
(`scripts/test_testflight_status.py`, with a stand-in for Apple), and the workflow's reports
(`scripts/test_testflight_report.py`: what an annotation says and never says, and the real upload
script piped through it). All run on Linux.
