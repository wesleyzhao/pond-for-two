#!/bin/bash
# Checks scripts/snapshots_local.sh without Xcode: its arguments, what it hands to xcodebuild,
# how it ends when the build fails, a test fails or no picture comes out, that it never hands
# back a picture of an earlier run, and that an earlier run's pictures are gone from the output
# folder after every run that could read its command line. A stub xcodegen and a stub
# xcodebuild stand in for the real ones, in a copy of the tree in a temp folder.
#
#   scripts/test_snapshots_local.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

TREE="$WORK/tree"
STUBS="$WORK/stubs"
mkdir -p "$TREE/scripts" "$TREE/ios" "$STUBS"
cp "$HERE/snapshots_local.sh" "$TREE/scripts/"
echo "name: Pond" > "$TREE/ios/project.yml"

cat > "$STUBS/xcodegen" <<'STUB'
#!/bin/bash
# Makes the project folder, or fails when told to.
[ "${STUB_XCODEGEN:-ok}" = ok ] || { echo "xcodegen: bad spec"; exit 1; }
mkdir -p Pond.xcodeproj
echo "generated"
STUB

cat > "$STUBS/xcodebuild" <<'STUB'
#!/bin/bash
# Writes its arguments one per line to $STUB_ARGS, then behaves as $STUB_MODE says. Like the
# app, it keeps the pictures of earlier runs in its directory; nothing here empties it.
printf '%s\n' "$@" > "$STUB_ARGS"
shots="$STUB_SHOTS"
announce() { echo "2026-01-01 10:00:00.000 Pond[1:2] POND_SNAPSHOT_DIR=$shots"; }
pictures() { mkdir -p "$shots"; echo new > "$shots/feed.png"; echo new > "$shots/shell-launch.png"; }
case "${STUB_MODE:-ok}" in
  ok) pictures; announce; echo "** TEST SUCCEEDED **" ;;
  # Narrowed with -only-testing: one test ran and took one picture.
  one) mkdir -p "$shots"; echo new > "$shots/feed.png"; announce; echo "** TEST SUCCEEDED **" ;;
  testfail)
    pictures; announce
    echo "Test Case '-[PondSnapshotTests test_profile]' failed (1.0 seconds)."
    echo "** TEST FAILED **"; exit 65 ;;
  buildfail) echo "$PWD/Pond/Thing.swift:3:1: error: cannot find 'x' in scope"; echo "** BUILD FAILED **"; exit 65 ;;
  # The app started and said where it writes, then the run ended before any test.
  earlyfail) announce; echo "Pond (1234) encountered an error (The test runner crashed before any test ran)"; echo "** TEST FAILED **"; exit 65 ;;
  nopng) mkdir -p "$shots"; announce; echo "** TEST SUCCEEDED **" ;;
  noline) echo "** TEST SUCCEEDED **" ;;
esac
STUB
chmod +x "$STUBS/xcodegen" "$STUBS/xcodebuild"

export STUB_ARGS="$WORK/args.txt"
export STUB_SHOTS="$WORK/app documents/snapshots"
PASSED=0
FAILED=0

# Pictures as an earlier run left them, in a folder: old.png and a feed.png that is not this
# run's. Dated in the past, as an earlier run's files are.
leave_old_pictures() {
  mkdir -p "$1"
  echo old > "$1/old.png"
  echo old > "$1/feed.png"
  touch -t 202001010000 "$1/old.png" "$1/feed.png"
}

# run <expected exit status> <name> <command...>: output goes to $WORK/out.txt. The app's
# directory starts with an earlier run's pictures in it.
run() {
  local expected="$1" name="$2" status=0
  shift 2
  rm -f "$STUB_ARGS"
  rm -rf "$STUB_SHOTS"
  leave_old_pictures "$STUB_SHOTS"
  "$@" > "$WORK/out.txt" 2>&1 || status=$?
  if [ "$status" -eq "$expected" ]; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    echo "FAIL $name: exit $status, expected $expected"
    sed 's/^/    /' "$WORK/out.txt"
  fi
}

# check <name> <command...>: the command must succeed.
check() {
  local name="$1"
  shift
  if "$@"; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    echo "FAIL $name"
  fi
}

has_arg() { grep -qxF -- "$1" "$STUB_ARGS"; }
said() { grep -qF -- "$1" "$WORK/out.txt"; }
not() { ! "$@"; }
# pictures_in <folder>: the names of its PNGs, sorted, on one line.
pictures_in() {
  local file names=""
  for file in "$1"/*.png; do
    [ -e "$file" ] && names="$names${file##*/} "
  done
  echo "$names"
}
# holds <folder> <names in sorted order...>: the folder's PNGs are exactly these, and each is
# this run's.
holds() {
  local folder="$1" file
  shift
  [ "$(pictures_in "$folder")" = "$(printf '%s ' "$@")" ] || { echo "    $folder holds: $(pictures_in "$folder")"; return 1; }
  for file in "$@"; do
    [ "$(cat "$folder/$file")" = new ] || { echo "    $folder/$file is an earlier run's"; return 1; }
  done
}
# holds_no_picture <folder>
holds_no_picture() {
  [ -z "$(pictures_in "$1")" ] || { echo "    $1 holds: $(pictures_in "$1")"; return 1; }
}

SCRIPT="$TREE/scripts/snapshots_local.sh"
STUBBED="$STUBS:$PATH"

# A command line that cannot be read, and --help, stop before anything is built or touched:
# the output folder is then not known for certain.
mkdir -p "$TREE/snapshots" "$WORK/named"
echo kept > "$TREE/snapshots/earlier.png"
echo kept > "$WORK/named/earlier.png"
run 2 "unknown option" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" "$SCRIPT" --out "$WORK/named" --nope
check "unknown option: named" said "Unknown argument: --nope"
check "unknown option: xcodebuild not called" not test -e "$STUB_ARGS"
check "unknown option: the folder named before it is as it was" test -f "$WORK/named/earlier.png"
check "unknown option: the default folder is as it was" test -f "$TREE/snapshots/earlier.png"
run 2 "--out without a value" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" "$SCRIPT" --out
check "--out without a value: the default folder is as it was" test -f "$TREE/snapshots/earlier.png"
run 0 "--help" env -u APPLE_TEAM_ID PATH="$STUBBED" "$SCRIPT" --help
check "--help: explains the result" said "How to read the result"
check "--help: the default folder is as it was" test -f "$TREE/snapshots/earlier.png"
rm -f "$TREE/snapshots/earlier.png"

# Once the options are read, an earlier run's pictures and logs go before anything else is
# looked at: the team id, the tree, the tools.
mkdir -p "$TREE/ios/build"
leave_old_pictures "$TREE/snapshots"
echo "earlier test log" > "$TREE/ios/build/snapshots-test.log"
run 2 "no team" env -u APPLE_TEAM_ID PATH="$STUBBED" "$SCRIPT"
check "no team: says what is missing" said "APPLE_TEAM_ID is not set"
check "no team: xcodebuild not called" not test -e "$STUB_ARGS"
check "no team: no picture" holds_no_picture "$TREE/snapshots"
check "no team: the earlier test log is gone" not test -e "$TREE/ios/build/snapshots-test.log"
leave_old_pictures "$WORK/empty-team"
run 2 "empty team" env APPLE_TEAM_ID= PATH="$STUBBED" "$SCRIPT" --out "$WORK/empty-team"
check "empty team: no picture" holds_no_picture "$WORK/empty-team"
leave_old_pictures "$TREE/snapshots"
echo "earlier test log" > "$TREE/ios/build/snapshots-test.log"
mv "$TREE/ios/project.yml" "$WORK/project.yml"
run 1 "no project.yml" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" "$SCRIPT"
mv "$WORK/project.yml" "$TREE/ios/project.yml"
check "no project.yml: says so" said "There is no ios/project.yml"
check "no project.yml: xcodebuild not called" not test -e "$STUB_ARGS"
check "no project.yml: no picture" holds_no_picture "$TREE/snapshots"
check "no project.yml: the earlier test log is gone" not test -e "$TREE/ios/build/snapshots-test.log"
# A tree with no ios folder at all gets no ios/build made in it.
mkdir -p "$WORK/bare/scripts"
cp "$HERE/snapshots_local.sh" "$WORK/bare/scripts/"
leave_old_pictures "$WORK/bare/snapshots"
run 1 "no ios folder" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" "$WORK/bare/scripts/snapshots_local.sh"
check "no ios folder: no picture" holds_no_picture "$WORK/bare/snapshots"
check "no ios folder: none is made" not test -e "$WORK/bare/ios"
# The output folder cannot be made: a file is in its place.
echo "a file" > "$WORK/not-a-folder"
run 1 "output folder cannot be made" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" "$SCRIPT" --out "$WORK/not-a-folder/shots"
check "output folder cannot be made: says so" said "Could not make the output folder"
check "output folder cannot be made: xcodebuild not called" not test -e "$STUB_ARGS"

# A good run: the defaults, and what xcodebuild is asked to do. Both the output folder and
# the app's directory hold an earlier run's pictures; only this run's come back.
leave_old_pictures "$TREE/snapshots"
echo keep > "$TREE/snapshots/notes.txt"
run 0 "good run" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=ok "$SCRIPT"
check "good run: this run's two pictures and no other" holds "$TREE/snapshots" feed.png shell-launch.png
check "good run: other files stay" test -f "$TREE/snapshots/notes.txt"
check "good run: lists the pictures" said "    feed.png"
check "good run: does not list an earlier run's" not said "old.png"
check "good run: counts them" said "2 snapshots in"
check "good run: made the project in ios" test -d "$TREE/ios/Pond.xcodeproj"
for wanted in test -project ./Pond.xcodeproj -scheme PondSnapshots -destination \
  "platform=macOS,arch=arm64,variant=Designed for iPad" -derivedDataPath "$TREE/ios/build/snapshots" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration -skipPackagePluginValidation \
  -skipMacroValidation DEVELOPMENT_TEAM=TEAM123 CODE_SIGN_STYLE=Automatic; do
  check "good run: xcodebuild got $wanted" has_arg "$wanted"
done

# The folders can be moved, and anything after -- goes to xcodebuild.
run 0 "options" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" "$SCRIPT" \
  --out "$WORK/my shots" --derived-data "$WORK/dd" -- -only-testing:PondSnapshotTests/PondSnapshotTests/test_feed
check "options: pictures in --out" holds "$WORK/my shots" feed.png shell-launch.png
check "options: derived data moved" has_arg "$WORK/dd"
check "options: extra argument passed on" has_arg "-only-testing:PondSnapshotTests/PondSnapshotTests/test_feed"

# A run narrowed to one test. The first test, which empties the app's directory, did not run,
# so the directory still holds every earlier picture next to the one new one.
leave_old_pictures "$WORK/narrow"
run 0 "one test" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=one "$SCRIPT" \
  --out "$WORK/narrow" -- -only-testing:PondSnapshotTests/PondSnapshotTests/test_feed
check "one test: the one new picture and no other" holds "$WORK/narrow" feed.png
check "one test: counts it" said "1 snapshots in"
check "one test: does not list an earlier run's" not said "old.png"
# The marker is a new file every run. An earlier run's marker is removed, not written over:
# writing over a file that is already empty is not certain to move its time on every file
# system, and a marker with the earlier run's time would let that run's pictures through.
# The earlier marker here has a second name, so that it can still be looked at afterwards:
# written over, it would be empty and dated now; removed, it is as it was.
echo "earlier run" > "$WORK/earlier-marker"
touch -t 201901010000 "$WORK/earlier-marker"
rm -f "$TREE/ios/build/snapshots-started"
ln "$WORK/earlier-marker" "$TREE/ios/build/snapshots-started"
leave_old_pictures "$WORK/remade"
run 0 "earlier marker" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=one "$SCRIPT" --out "$WORK/remade"
check "earlier marker: it was removed, not written over" test "$(cat "$WORK/earlier-marker")" = "earlier run"
check "earlier marker: its time did not move" test "$WORK/earlier-marker" -ot "$STUB_SHOTS/old.png"
check "earlier marker: a new one was made" test "$TREE/ios/build/snapshots-started" -nt "$STUB_SHOTS/old.png"
check "earlier marker: the one new picture and no other" holds "$WORK/remade" feed.png
# --out names the app's own directory: its earlier pictures go, this run's stay where they are.
run 0 "out is the app's directory" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=one "$SCRIPT" --out "$STUB_SHOTS"
check "out is the app's directory: the one new picture and no other" holds "$STUB_SHOTS" feed.png
check "out is the app's directory: counts it" said "1 snapshots in"
run 0 "relative folders" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" \
  bash -c 'cd "$1" && shift && exec "$@"' _ "$WORK" "$SCRIPT" --out rel-out --derived-data rel-dd
check "relative folders: --out is relative to where it was run" holds "$WORK/rel-out" feed.png shell-launch.png
check "relative folders: derived data too" has_arg "$WORK/rel-dd"

# Failures. Each starts with an earlier run's pictures in the output folder and in the app's
# directory, and none of them may come back.
leave_old_pictures "$WORK/failed"
run 1 "a test fails" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=testfail "$SCRIPT" --out "$WORK/failed"
check "a test fails: this run's pictures are still copied, and no other" holds "$WORK/failed" feed.png shell-launch.png
check "a test fails: the test is named" said "test_profile]' failed"
leave_old_pictures "$WORK/broken"
run 1 "the build fails" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=buildfail "$SCRIPT" --out "$WORK/broken"
check "the build fails: the error is shown without the folder" said "Pond/Thing.swift:3:1: error: cannot find 'x' in scope"
check "the build fails: no picture" holds_no_picture "$WORK/broken"
leave_old_pictures "$WORK/early"
run 1 "fails before any test" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=earlyfail "$SCRIPT" --out "$WORK/early"
check "fails before any test: no picture" holds_no_picture "$WORK/early"
check "fails before any test: lists none" not said "snapshots in"
check "fails before any test: says the run failed" said "The build or a test failed"
leave_old_pictures "$TREE/snapshots"
run 1 "no picture" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=nopng "$SCRIPT"
check "no picture: says so" said "This run produced no PNG"
check "no picture: an earlier run's are not handed back" holds_no_picture "$TREE/snapshots"
run 1 "no directory line" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_MODE=noline "$SCRIPT"
check "no directory line: says so" said "no POND_SNAPSHOT_DIR line"
leave_old_pictures "$TREE/snapshots"
echo "earlier test log" > "$TREE/ios/build/snapshots-test.log"
run 1 "xcodegen fails" env APPLE_TEAM_ID=TEAM123 PATH="$STUBBED" STUB_XCODEGEN=bad "$SCRIPT"
check "xcodegen fails: says so" said "XcodeGen failed"
check "xcodegen fails: xcodebuild not called" not test -e "$STUB_ARGS"
check "xcodegen fails: no picture" holds_no_picture "$TREE/snapshots"
check "xcodegen fails: the earlier test log is gone" not test -e "$TREE/ios/build/snapshots-test.log"
# Only where the script cannot find a real XcodeGen in Homebrew's folders either.
if [ ! -x /opt/homebrew/bin/xcodegen ] && [ ! -x /usr/local/bin/xcodegen ]; then
  mkdir -p "$WORK/only-xcodebuild"
  cp "$STUBS/xcodebuild" "$WORK/only-xcodebuild/"
  leave_old_pictures "$TREE/snapshots"
  run 1 "xcodegen missing" env APPLE_TEAM_ID=TEAM123 PATH="$WORK/only-xcodebuild:/usr/bin:/bin" "$SCRIPT"
  check "xcodegen missing: says so" said "XcodeGen is missing"
  check "xcodegen missing: no picture" holds_no_picture "$TREE/snapshots"
fi

echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
