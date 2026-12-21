#!/bin/bash
# Renders the app's screens to PNG files on this Mac, so that a person or an agent can look at
# them. No simulator and no CI: the app is built for "My Mac (Designed for iPad)" and the test
# bundle PondSnapshotTests, running inside it, draws each registered screen from the demo
# couple into a phone-sized window (393 x 852 points, 786 x 1704 pixels).
#
#   APPLE_TEAM_ID=<team id> scripts/snapshots_local.sh
#   APPLE_TEAM_ID=<team id> scripts/snapshots_local.sh --out /tmp/shots --derived-data /tmp/dd
#
#   --out DIR            where the PNGs are copied (default: snapshots/ at the top of the tree,
#                        which git ignores). PNGs already there are removed first, before
#                        anything is checked, generated or built.
#   --derived-data DIR   xcodebuild's build folder (default: <ios>/build/snapshots)
#   -- ARGS              passed to xcodebuild as they are
#
# Works from a checkout or from an exported tree that holds ios/ and scripts/. Needs Xcode,
# XcodeGen, and an Apple developer team for signing: its id in APPLE_TEAM_ID.
#
# How to read the result. One PNG per screen, named <area>-<screen>[-<state>].png. Nothing
# compares them with earlier pictures: open each one and look. The 59 points at the top and the
# 34 at the bottom are a phone's safe areas, left empty; the status bar is not drawn. The test
# log names any picture that failed (a view that drew nothing, a text field that was not found).
# The map's tiles come over the network; everything else is drawn from data in memory.
#
# Only this run's pictures are handed back. The app keeps its pictures between runs, and only
# a full run empties that folder (its first test does). So a new file is made before the build
# (the one an earlier run left is removed, not written over), and a picture is copied only when
# it is not older than that file. A run narrowed with -only-testing gives the pictures it took
# and no others; a run that fails before a picture is taken gives none.
#
# After any run that could read its command line, the output folder holds that run's pictures
# or none: its PNGs and the logs of an earlier run are removed as soon as the options are
# read, before the team id, the tree or the tools are looked at. Only a command line that
# cannot be read (an unknown option, an option without its value) and --help touch nothing,
# because the folder is then not known.
#
# Exit status: 0 when the build and every test passed and at least one PNG was copied,
# 2 for a wrong invocation (a command line that cannot be read, or no APPLE_TEAM_ID),
# 1 for everything else. Lines that start with "==> " are progress. The logs are in
# <ios>/build: snapshots-xcodegen.log and snapshots-test.log.
set -euo pipefail

say() { echo "==> $*"; }
fail() { say "$*"; exit 1; }
usage() {
  echo "usage: APPLE_TEAM_ID=<team id> $0 [--out DIR] [--derived-data DIR] [-- <xcodebuild arguments>]" >&2
}

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS_DIR="$ROOT/ios"
SCHEME="PondSnapshots"
DESTINATION="platform=macOS,arch=arm64,variant=Designed for iPad"
OUT="$ROOT/snapshots"
DERIVED=""
EXTRA=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --out)
      [ "$#" -ge 2 ] || { usage; exit 2; }
      OUT="$2"; shift 2 ;;
    --derived-data)
      [ "$#" -ge 2 ] || { usage; exit 2; }
      DERIVED="$2"; shift 2 ;;
    -h|--help)
      sed -n '2,/^set -euo/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'
      exit 0 ;;
    --)
      shift
      EXTRA=("$@")
      break ;;
    *)
      echo "Unknown argument: $1" >&2
      usage; exit 2 ;;
  esac
done

BUILD_DIR="$IOS_DIR/build"
[ -n "$DERIVED" ] || DERIVED="$BUILD_DIR/snapshots"
XCODEGEN_LOG="$BUILD_DIR/snapshots-xcodegen.log"
TEST_LOG="$BUILD_DIR/snapshots-test.log"
# Made before the build. A picture older than this file is from an earlier run.
MARKER="$BUILD_DIR/snapshots-started"

# What an earlier run left goes first, before any step that can fail for another reason than
# the output folder itself: whatever happens below, the output folder and the logs hold this
# run's results or nothing.
mkdir -p "$OUT" || fail "Could not make the output folder $OUT."
# Absolute, because the work below happens in the ios folder.
OUT="$(cd "$OUT" && pwd)" || fail "Could not open the output folder $OUT."
rm -f "$OUT"/*.png "$XCODEGEN_LOG" "$TEST_LOG" "$MARKER"

if [ -z "${APPLE_TEAM_ID:-}" ]; then
  echo "APPLE_TEAM_ID is not set. It is the Apple developer team that signs the build." >&2
  usage; exit 2
fi
[ -f "$IOS_DIR/project.yml" ] || fail "There is no ios/project.yml under $ROOT."

mkdir -p "$BUILD_DIR"
case "$DERIVED" in
  /*) ;;
  *) DERIVED="$PWD/$DERIVED" ;;
esac
# A new file every run: the earlier one was removed above. Writing over a file that is already
# empty is not certain to move its time on every file system.
: > "$MARKER"

XCODEGEN="$(command -v xcodegen || true)"
for candidate in /opt/homebrew/bin/xcodegen /usr/local/bin/xcodegen; do
  if [ -z "$XCODEGEN" ] && [ -x "$candidate" ]; then XCODEGEN="$candidate"; fi
done
[ -n "$XCODEGEN" ] || fail "XcodeGen is missing. Install it (brew install xcodegen) and run this again."
command -v xcodebuild > /dev/null || fail "xcodebuild is missing. Install Xcode and run this again."

cd "$IOS_DIR"
say "Generating the Xcode project"
"$XCODEGEN" generate > "$XCODEGEN_LOG" 2>&1 || fail "XcodeGen failed. See $XCODEGEN_LOG"
PROJECT=""
for candidate in ./*.xcodeproj; do
  if [ -d "$candidate" ]; then PROJECT="$candidate"; break; fi
done
[ -n "$PROJECT" ] || fail "XcodeGen made no Xcode project in $IOS_DIR."

say "Building the app and rendering the snapshots (a few minutes)"
STATUS=0
xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -destination "$DESTINATION" \
  -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  -skipPackagePluginValidation -skipMacroValidation \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic \
  ${EXTRA[@]+"${EXTRA[@]}"} > "$TEST_LOG" 2>&1 || STATUS=$?

if [ "$STATUS" -ne 0 ]; then
  # The first errors and the tests that failed, without the path to this folder in front.
  { grep -E "(error:|Test Case .* failed|\*\* (BUILD|TEST) FAILED)" "$TEST_LOG" || true; } \
    | sed -e "s#$PWD/##g" | awk '!seen[$0]++' | head -40
fi

# The tests say where they wrote: a line "POND_SNAPSHOT_DIR=<directory>" in the log.
# That directory can hold pictures of earlier runs: only a full run's first test empties it.
SOURCE="$(sed -n 's/^.*POND_SNAPSHOT_DIR=//p' "$TEST_LOG" | tail -1)"
COUNT=0
if [ -n "$SOURCE" ] && [ -d "$SOURCE" ]; then
  for file in "$SOURCE"/*.png; do
    [ -e "$file" ] || continue
    # Older than the marker: taken before this run began.
    if [ "$MARKER" -nt "$file" ]; then continue; fi
    # --out can name the app's own directory: the picture is then already where it belongs.
    [ "$file" -ef "$OUT/${file##*/}" ] || cp "$file" "$OUT/"
    COUNT=$((COUNT + 1))
  done
fi

if [ "$COUNT" -gt 0 ]; then
  say "$COUNT snapshots in $OUT"
  for file in "$OUT"/*.png; do
    echo "    $(basename "$file")"
  done
fi

[ "$STATUS" -eq 0 ] || fail "The build or a test failed (xcodebuild exit $STATUS). See $TEST_LOG"
[ -n "$SOURCE" ] || fail "The tests did not say where they wrote (no POND_SNAPSHOT_DIR line). See $TEST_LOG"
[ "$COUNT" -gt 0 ] || fail "This run produced no PNG in $SOURCE. See $TEST_LOG"
say "All snapshots rendered"
