#!/bin/bash
# Runs the app's UI tests on an iPhone simulator on this Mac and saves every screenshot the tests
# attach to <iosDir>/build/shots. Costs nothing. Needs Xcode with an iOS simulator runtime
# installed (xcodebuild -downloadPlatform iOS, about 9 GB; nothing here fetches it for you).
#
#   scripts/ui_tests_local.sh
#   scripts/ui_tests_local.sh -only-testing:PondUITests/SmokeTests        # extra xcodebuild arguments
#   TEST_RUNNER_POND_REAL=1 scripts/ui_tests_local.sh                     # a variable for the tests:
#       xcodebuild hands every TEST_RUNNER_<NAME> to the tests as <NAME>
#
# Which app is said by testflight.json at the top of the repository.
# Lines that start with "==> " are progress; full logs are in <iosDir>/build.
set -uo pipefail
. "$(dirname "$0")/setup/app.sh"

mkdir -p build
make_project build/xcodegen.log

# An iPhone simulator: one that exists, or a new one on the newest iOS runtime installed.
pick() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
phones = [(runtime, d) for runtime, group in devices.items() if "iOS" in runtime for d in group if d["name"].startswith("iPhone")]
phones.sort(key=lambda entry: ([int(n) for n in entry[0].split("iOS-")[-1].split("-")], "Pro" in entry[1]["name"] and "Max" not in entry[1]["name"]))
print(phones[-1][1]["udid"] if phones else "")'
}
UDID="$(pick)"
if [ -z "$UDID" ]; then
  RUNTIME="$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
found = [r for r in json.load(sys.stdin)["runtimes"] if r.get("isAvailable") and r.get("platform", "iOS") == "iOS" and "iOS" in r["identifier"]]
found.sort(key=lambda r: [int(n) for n in r["version"].split(".")])
print(found[-1]["identifier"] if found else "")')"
  [ -n "$RUNTIME" ] || fail "Xcode has no iOS simulator. Install it with: xcodebuild -downloadPlatform iOS"
  TYPE="$(xcrun simctl list devicetypes -j | python3 -c '
import json, sys
types = [t["identifier"] for t in json.load(sys.stdin)["devicetypes"] if t["name"].startswith("iPhone") and "Pro" in t["name"] and "Max" not in t["name"]]
print(types[-1] if types else "")')"
  [ -n "$TYPE" ] || fail "Xcode lists no iPhone to simulate."
  UDID="$(xcrun simctl create "$APP_NAME iPhone" "$TYPE" "$RUNTIME")" || fail "Could not create a simulator."
fi
DESTINATION="platform=iOS Simulator,id=$UDID"
say "Simulator $(xcrun simctl list devices | grep "$UDID" | sed -E 's/ \([0-9A-F-]{36}\).*//; s/^ +//')"

say "Building the app and its tests"
xcodebuild build-for-testing "${CONTAINER[@]}" -scheme "$SCHEME" -destination "$DESTINATION" \
  -derivedDataPath build -clonedSourcePackagesDirPath build/SourcePackages \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO > build/build.log 2>&1 \
  || { grep -E "(error|fatal error)[: ]" build/build.log | sed -E "s#$PWD/##" | sort -u | head -40; fail "The build failed. See $IOS_DIR/build/build.log"; }

say "Running the UI tests (several minutes)"
rm -rf build/ui.xcresult build/shots
xcodebuild test-without-building "${CONTAINER[@]}" -scheme "$SCHEME" \
  -destination "$DESTINATION" -derivedDataPath build -resultBundlePath build/ui.xcresult \
  -parallel-testing-enabled NO ${@+"$@"} > build/test.log 2>&1
STATUS=$?
grep -E "(Test Case .*(passed|failed)|error:|XCTAssert|Executed [0-9]+ tests|\*\* TEST)" build/test.log | sed -E "s#$PWD/##" | head -200

if [ -d build/ui.xcresult ]; then
  python3 "$ROOT/scripts/export_screenshots.py" build/ui.xcresult build/shots 720 > build/shots.log 2>&1 \
    && say "Screenshots: $(ls build/shots/*.jpg 2>/dev/null | wc -l | tr -d ' ') in $IOS_DIR/build/shots" \
    || say "The screenshots could not be exported. See $IOS_DIR/build/shots.log"
fi
[ "$STATUS" -eq 0 ] && say "All UI tests passed" || fail "Some UI tests failed. See $IOS_DIR/build/test.log"
