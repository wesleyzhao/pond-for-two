#!/bin/bash
# Builds the app in this repository and sends it to TestFlight, on a Mac of your own, which costs
# nothing. There is one other way a build of this app reaches Apple, and it runs this same script:
# .github/workflows/testflight.yml, started by hand, on one of GitHub's Macs, which costs money.
#
#   scripts/testflight_local.sh --work <the setup helper's work folder>
#   ASC_KEY_ID=... ASC_ISSUER_ID=... APPLE_TEAM_ID=... scripts/testflight_local.sh
#
# It needs to know three things: the key id, the Issuer ID and the team id. Each is taken from the
# environment (ASC_KEY_ID, ASC_ISSUER_ID, APPLE_TEAM_ID) and, when it is not there, from the notes
# the setup helper (scripts/setup/ios_setup.py) left after the first build: config.json in its
# work folder, then ~/.appstoreconnect/setup.json for the key and the issuer, or status.json in
# the work folder for the team. --work says where that folder is (default: next to the helper,
# which is also where scripts/testflight_status.py looks). scripts/setup/notes.py does the
# reading. The values are never printed.
#
# Which app is said by testflight.json at the top of the repository. Needs an Xcode recent enough
# for Apple to accept its uploads (no simulator is needed), and an App Store Connect API key with
# Admin access at ASC_KEY_PATH (default: where Apple's tools look,
# ~/.appstoreconnect/private_keys/AuthKey_<key id>.p8). The setup helper runs this for the first
# build, with all of that in the environment.
#
# Two things are checked before anything is sent:
#   - the bundle id inside the app that was built equals "bundleId" in testflight.json;
#   - which commit the build is made from is written down: SOURCE_COMMIT in the environment,
#     else git when the tree is a checkout, else a file named SOURCE_COMMIT at the top of the tree
#     (a tree unpacked from a commit is not a git checkout and cannot say otherwise), else
#     "unknown". It is given to the build as POND_SOURCE_COMMIT and written, after the build
#     number, to last-build.txt.
# Also read: BUILD_NUMBER (default: the UTC time) and PLISTBUDDY (default: /usr/libexec/PlistBuddy;
# the tests put a stand-in there).
#
# Lines that start with "==> " are progress; everything else goes to logs in <iosDir>/build/testflight.
set -uo pipefail
# app.sh moves to the project's folder; a --work that is not a full path is meant from here.
STARTED_IN="$PWD"
. "$(dirname "$0")/setup/app.sh"

# first_errors <log>: what went wrong, short enough for a progress line. Xcode can name the team or
# the key in an error; a progress line never does, so each is replaced by what it is.
first_errors() {
  local text
  text="$(grep -E "error:|Error Domain|\*\* .* FAILED \*\*" "$1" | sed -E 's/^.*error: //' | sort -u | head -3 | tr '\n' ' ' | cut -c1-400)"
  text="${text//"$APPLE_TEAM_ID"/<team id>}"
  text="${text//"$ASC_KEY_ID"/<key id>}"
  text="${text//"$ASC_ISSUER_ID"/<issuer id>}"
  printf '%s' "$text"
}

USAGE="Usage: scripts/testflight_local.sh [--work <the setup helper's work folder>]"
WORK="$ROOT/scripts/setup"
while [ $# -gt 0 ]; do
  case "$1" in
    --work) [ -n "${2:-}" ] || fail "--work needs a folder. $USAGE"; WORK="$2"; shift 2 ;;
    --work=?*) WORK="${1#--work=}"; shift ;;
    -h | --help) say "$USAGE"; exit 0 ;;
    *) fail "Nothing was built: \"$1\" is not an option. $USAGE" ;;
  esac
done
case "$WORK" in /*) ;; *) WORK="$STARTED_IN/$WORK" ;; esac

# missing: the names of those of the three values that nobody has given yet.
missing() {
  local name list=""
  for name in ASC_KEY_ID ASC_ISSUER_ID APPLE_TEAM_ID; do
    [ -n "${!name:-}" ] || list="${list:+$list, }$name"
  done
  printf '%s' "$list"
}

# What the environment says wins, and when it says all three the notes are not opened at all.
# The lines read here are NAME=value, one plain word each and only for a name the environment
# does not have. They are never printed.
if [ -n "$(missing)" ]; then
  while IFS='=' read -r name value; do
    case "$name" in ASC_KEY_ID | ASC_ISSUER_ID | APPLE_TEAM_ID) printf -v "$name" '%s' "$value" ;; esac
  done < <(python3 "$ROOT/scripts/setup/notes.py" --work "$WORK")
fi
MISSING="$(missing)"
[ -z "$MISSING" ] || fail "Nothing was built. Not known: $MISSING. Set each one in the environment, or pass --work <the setup helper's work folder> to have it read from the helper's notes (looked in $WORK and ~/.appstoreconnect/setup.json)."
# The key id is not printed here either: the usual path is said with a placeholder in its place.
KEY="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8}"
[ -f "$KEY" ] || fail "There is no key file at ${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_<key id>.p8}."
BUILD="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
PLISTBUDDY="${PLISTBUDDY:-/usr/libexec/PlistBuddy}"
BUNDLE_ID="$(conf bundleId)"
[ -n "$BUNDLE_ID" ] || fail "testflight.json has to say the app's \"bundleId\"."

# one_word <text>: the first word of the text when it can stand for a commit (it becomes a build
# setting and one field of last-build.txt), otherwise nothing.
one_word() {
  local word
  word="$(printf '%s\n' "$1" | awk 'NR == 1 { print $1 }')"
  case "$word" in "" | *[!A-Za-z0-9._-]*) return 0 ;; esac
  [ "${#word}" -le 64 ] && printf '%s' "$word"
  return 0
}

# Which commit this build is made from. A checkout with files that are not its commit's is a
# different build, so it gets "-dirty" instead of that commit's name alone; when git cannot say
# whether anything changed, it counts as changed.
# A checkout is asked through git and its SOURCE_COMMIT file is not read: git ignores that file,
# so one left behind from an earlier build would name another commit and git status would not
# show it. The setup helper decides the same way.
COMMIT="$(one_word "${SOURCE_COMMIT:-}")"
if [ -z "$COMMIT" ] && [ -e "$ROOT/.git" ]; then
  COMMIT="$(one_word "$(git -C "$ROOT" rev-parse HEAD 2> /dev/null)")"
  if [ -n "$COMMIT" ]; then
    CHANGED="$(git -C "$ROOT" status --porcelain 2> /dev/null)" || CHANGED="unknown"
    [ -z "$CHANGED" ] || COMMIT="$COMMIT-dirty"
  fi
elif [ -z "$COMMIT" ] && [ -f "$ROOT/SOURCE_COMMIT" ]; then
  COMMIT="$(one_word "$(cat "$ROOT/SOURCE_COMMIT")")"
fi
COMMIT="${COMMIT:-unknown}"

OUT="$PWD/build/testflight"
mkdir -p "$OUT"
make_project "$OUT/xcodegen.log"

AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
ARCHIVE="$OUT/app.xcarchive"
COMMON=("${CONTAINER[@]}" -scheme "$SCHEME" -configuration Release -destination "generic/platform=iOS"
        -archivePath "$ARCHIVE" -derivedDataPath "$OUT/derived"
        DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CURRENT_PROJECT_VERSION="$BUILD" POND_SOURCE_COMMIT="$COMMIT")
APP=""

# How to export: the app's own ExportOptions.plist if it has one, otherwise the usual upload for
# internal TestFlight testing. Either way the team is filled in here.
if [ -f ExportOptions.plist ]; then
  cp ExportOptions.plist "$OUT/ExportOptions.plist"
else
  cat > "$OUT/ExportOptions.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>destination</key>
    <string>upload</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>manageAppVersionAndBuildNumber</key>
    <false/>
    <key>uploadSymbols</key>
    <true/>
    <key>testFlightInternalTestingOnly</key>
    <true/>
</dict>
</plist>
PLIST
fi
"$PLISTBUDDY" -c "Delete :teamID" "$OUT/ExportOptions.plist" > /dev/null 2>&1
"$PLISTBUDDY" -c "Add :teamID string $APPLE_TEAM_ID" "$OUT/ExportOptions.plist" > /dev/null

# limit <seconds> <command...>: stops a command that hangs, such as one waiting for a keychain
# prompt nobody is there to answer. Always call it with the output redirected.
limit() {
  local seconds="$1"; shift
  "$@" &
  local pid=$!
  ( exec > /dev/null 2>&1; sleep "$seconds"; kill -TERM "$pid" ) &
  local watchdog=$!
  wait "$pid"
  local status=$?
  pkill -P "$watchdog" 2> /dev/null
  kill "$watchdog" 2> /dev/null
  wait "$watchdog" 2> /dev/null
  return $status
}

# archive <name> <minutes> <build settings...>: builds the archive, log in archive-<name>.log.
archive() {
  local name="$1" minutes="$2"; shift 2
  rm -rf "$ARCHIVE"
  limit $((minutes * 60)) xcodebuild archive "${COMMON[@]}" "$@" > "$OUT/archive-$name.log" 2>&1 || return 1
  APP="$(ls -d "$ARCHIVE/Products/Applications/"*.app 2> /dev/null | head -1)"
  [ -n "$APP" ]
}

# same_app: stops unless the app in the archive is the one testflight.json names. The upload goes
# to whichever App Store Connect record has the built app's bundle id, while the setup helper and
# the status script go by testflight.json: a copy of this repository that renamed only one of the
# two would otherwise upload to the app it was copied from.
same_app() {
  local built
  built="$("$PLISTBUDDY" -c "Print :CFBundleIdentifier" "$APP/Info.plist" 2> /dev/null)"
  [ -n "$built" ] || fail "Nothing was sent: no bundle id could be read from $APP/Info.plist, so it cannot be compared with \"$BUNDLE_ID\" in testflight.json."
  [ "$built" = "$BUNDLE_ID" ] || fail "Nothing was sent: the app that was built has the bundle id \"$built\" but testflight.json says \"$BUNDLE_ID\". Make PRODUCT_BUNDLE_IDENTIFIER in the Xcode project and \"bundleId\" in testflight.json the same."
}

# send <name>: signs the archive for distribution and uploads it, log in export-<name>.log.
send() {
  rm -rf "$OUT/export"
  codesign -d --entitlements - "$APP" > "$OUT/entitlements-$1.txt" 2>&1 || true
  limit 720 xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
    -exportPath "$OUT/export" "${AUTH[@]}" > "$OUT/export-$1.log" 2>&1
  local status=$?
  # What was signed with what, and the detail of a refused export, are in files Xcode leaves behind.
  [ -f "$OUT/export/DistributionSummary.plist" ] && plutil -p "$OUT/export/DistributionSummary.plist" > "$OUT/summary-$1.txt" 2>&1
  local detail
  detail="$(grep -oE "/[^']*\.xcdistributionlogs" "$OUT/export-$1.log" | head -1)"
  [ -n "$detail" ] && [ -d "$detail" ] && cp -R "$detail" "$OUT/export-$1.xcdistributionlogs" 2> /dev/null
  return $status
}

# Apple already has this build number: the upload went through before, so signing again cannot help.
already_there() { grep -qiE "redundant binary|bundle version must be higher|has already been used" "$1"; }

# The upload is always signed for distribution by the export step, with a certificate Apple keeps
# for the team, so no certificate has to live on this machine. What differs between the two tries
# is how the archive itself is signed. Compiled code is reused, so the second try is short.
#   unsigned     no signature. Needs nothing from the Apple account or the keychain, so it goes
#                first; if this archive does not build, the code does not build.
#   development  Xcode's usual way. Needs a device registered to the team, and on a machine that
#                has never signed before it adds a development certificate to the account.
# (Signing "to run locally" is not a third way: Xcode refuses it for iOS devices.)
say "Building build $BUILD from commit $COMMIT (a few minutes)"
archive unsigned 20 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
  || fail "The build failed: $(first_errors "$OUT/archive-unsigned.log") See $OUT/archive-unsigned.log"
same_app

SENT=""
for way in unsigned development; do
  if [ "$way" = development ]; then
    say "Building again with a development signature"
    archive development 10 "${AUTH[@]}" CODE_SIGN_STYLE=Automatic \
      || { say "No development signature: $(first_errors "$OUT/archive-development.log")"; continue; }
    same_app
  fi
  say "Signing build $BUILD and sending it to Apple ($way archive)"
  if send "$way"; then SENT="$way"; break; fi
  say "Apple did not take the $way archive: $(first_errors "$OUT/export-$way.log")"
  if already_there "$OUT/export-$way.log"; then break; fi
done
[ -n "$SENT" ] || fail "Apple did not take the upload. Logs are in $OUT (export-*.log)."

echo "$BUILD $COMMIT" > "$OUT/last-build.txt"
say "Build $BUILD from commit $COMMIT was sent to Apple ($SENT archive)"
