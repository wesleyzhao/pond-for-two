# Shared by the scripts next door (source it, do not run it). Reads which app this repository
# holds from testflight.json at its top, moves to the folder with the Xcode project, makes the
# project with XcodeGen when there is a project.yml, and leaves:
#   ROOT        the top of the repository
#   APP_NAME    the app's name            SCHEME   the scheme to build
#   IOS_DIR     the project's folder, relative to ROOT (the current directory from here on)
#   CONTAINER   the xcodebuild arguments that name the project or workspace
say() { echo "==> $*"; }
fail() { say "$*"; exit 1; }

# After every update Xcode refuses to work until its license is accepted again, and python3,
# which comes with it, refuses too. Said here, before anything fails for a reason that hides it.
if [ "$(uname)" = Darwin ] && xcrun --sdk iphoneos --show-sdk-version 2>&1 | grep -qi "license"; then
  fail "Xcode was updated and asks for its license again. Open Terminal and run: sudo xcodebuild -license accept"
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
[ -f "$ROOT/testflight.json" ] || fail "There is no testflight.json at the top of the repository ($ROOT)."

# conf <key> [default]: one value from testflight.json.
conf() {
  python3 -c '
import json, sys
try:
    value = json.load(open(sys.argv[1])).get(sys.argv[2])
except (OSError, ValueError):
    value = None
print(value if isinstance(value, str) and value.strip() else sys.argv[3])' "$ROOT/testflight.json" "$1" "${2:-}"
}

APP_NAME="$(conf name)"
[ -n "$APP_NAME" ] || fail "testflight.json has to say the app's \"name\"."
SCHEME="$(conf scheme "$APP_NAME")"
IOS_DIR="$(conf iosDir ios)"
cd "$ROOT/$IOS_DIR" || fail "testflight.json says the project is in $IOS_DIR, which does not exist."

# make_project <log file>: runs XcodeGen if this app uses it, then finds the project.
make_project() {
  if [ -f project.yml ]; then
    local xcodegen brew candidate
    xcodegen="$(command -v xcodegen || true)"
    for candidate in /opt/homebrew/bin/xcodegen /usr/local/bin/xcodegen; do
      [ -n "$xcodegen" ] || { [ -x "$candidate" ] && xcodegen="$candidate"; }
    done
    if [ -z "$xcodegen" ]; then
      brew="$(command -v brew || true)"
      [ -n "$brew" ] || { [ -x /opt/homebrew/bin/brew ] && brew=/opt/homebrew/bin/brew; }
      [ -n "$brew" ] || fail "XcodeGen is missing and so is Homebrew. Install XcodeGen (brew install xcodegen) and run this again."
      say "Installing XcodeGen"
      "$brew" install xcodegen > "$1.install" 2>&1 || fail "Could not install XcodeGen. See $1.install"
      xcodegen="$(dirname "$brew")/xcodegen"
    fi
    say "Generating the Xcode project"
    "$xcodegen" generate > "$1" 2>&1 || fail "XcodeGen failed. See $1"
  fi
  local workspace project
  workspace="$(ls -d ./*.xcworkspace 2> /dev/null | head -1)"
  project="$(ls -d ./*.xcodeproj 2> /dev/null | head -1)"
  if [ -n "$workspace" ]; then CONTAINER=(-workspace "$workspace")
  elif [ -n "$project" ]; then CONTAINER=(-project "$project")
  else fail "There is no Xcode project or workspace in $IOS_DIR."
  fi
}
