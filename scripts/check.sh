#!/bin/bash
# Every check that costs nothing, in one command. Run it before every pull request: this
# repository has no automatic CI, on purpose, so nothing else runs them for you.
#
#   scripts/check.sh                 # everything
#   scripts/check.sh backend swift   # only these groups
#
# The groups, in the order they run:
#   boundaries   scripts/check_boundaries.py: which Swift module may import which
#   public       scripts/check_public.py: no tracked file but decisions.tsv holds private-looking
#                data (home folders, e-mail addresses, real photo links and keys, precise
#                coordinates, team and app ids); decisions.tsv is filtered at export instead
#   scripts      the Python tests of the scripts themselves, in scripts/ and scripts/setup/;
#                scripts/check_conformance_format.py on docs/conformance/records.json; and
#                scripts/test_snapshots_local.sh, the snapshot script run against stand-ins
#                for xcodegen and xcodebuild
#   backend      npm run typecheck and npm test in backend/ (npm ci first, only when
#                node_modules is missing)
#   swift        swift test on ios/Packages/PondKit; /opt/swift/usr/bin is used when swift is not
#                on the PATH
#
# One line per check: PASS or FAIL, how long it took, and the check's own count when it prints
# one. A failure does not stop the run, so one run says everything that is wrong. The exit code
# is 1 when a check failed and 2 for a group that does not exist. The full output of every check
# is kept in build/check/ at the top of the repository (CHECK_LOGS names another folder). Each
# run first removes the logs of the run before it, and only those: nothing else in that folder
# is touched.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOGS="${CHECK_LOGS:-$ROOT/build/check}"
ALL="boundaries public scripts backend swift"
PACKAGE="ios/Packages/PondKit"
# Every log a run can write. They are removed by name before a run, so that a folder CHECK_LOGS
# points at keeps whatever else it holds.
LOG_NAMES="boundaries public scripts-tests setup-tests conformance-format snapshot-script backend-npm-ci backend-typecheck backend-test swift-test"

usage() { sed -n '2,/^set /p' "$0" | grep '^#' | sed -E 's/^# ?//'; }

WANTED=""
for group in "$@"; do
  case "$group" in
    -h | --help) usage; exit 0 ;;
    boundaries | public | scripts | backend | swift) WANTED="$WANTED $group" ;;
    *) echo "There is no group \"$group\". The groups are: $ALL"; exit 2 ;;
  esac
done
WANTED="${WANTED:- $ALL}"
wanted() { case " $WANTED " in *" $1 "*) return 0 ;; esac; return 1; }

mkdir -p "$LOGS" || { echo "Could not make the log folder $LOGS"; exit 2; }
for name in $LOG_NAMES; do
  rm -f "$LOGS/$name.log"
done
# Colour codes in a log make its last lines unreadable here.
export NO_COLOR=1

RAN=0
FAILED=""

report() {  # report <PASS|FAIL> <name> <seconds or -> <detail>
  RAN=$((RAN + 1))
  [ "$1" = PASS ] || FAILED="${FAILED:+$FAILED, }$2"
  printf '%s  %-26s %5s  %s\n' "$1" "$2" "$3" "$4"
}

# run <name> <log name> <pattern of the check's own summary line, or ''> <folder> <command...>
run() {
  local name="$1" log="$LOGS/$2.log" pattern="$3" folder="$4"
  shift 4
  local started=$SECONDS status detail=""
  (cd "$folder" && "$@") > "$log" 2>&1
  status=$?
  if [ -n "$pattern" ]; then
    detail="$(grep -E "$pattern" "$log" | tail -1 | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    # Without the path to this tree: it says nothing here and can use up the whole line.
    detail="${detail//"$ROOT/"/}"
    detail="${detail:0:90}"
  fi
  if [ "$status" -eq 0 ]; then
    report PASS "$name" "$((SECONDS - started))s" "$detail"
  else
    report FAIL "$name" "$((SECONDS - started))s" "${detail:+$detail; }see $log"
  fi
  return "$status"
}

# not_run <name> <why>: a check that could not even start is a failed check, not a skipped one.
not_run() { report FAIL "$1" "-" "$2"; }

echo "Checking:$WANTED. Full output goes to $LOGS"

if wanted boundaries; then
  run "boundaries" boundaries '^boundaries:' "$ROOT" python3 scripts/check_boundaries.py
fi

if wanted public; then
  if [ ! -f "$ROOT/scripts/check_public.py" ]; then
    not_run "public" "there is no scripts/check_public.py"
  else
    run "public" public '^public:' "$ROOT" python3 scripts/check_public.py
  fi
fi

if wanted scripts; then
  run "scripts tests" scripts-tests '^(Ran [0-9]+ tests?|FAILED \()' "$ROOT" \
    python3 -W error -m unittest discover -s scripts -p 'test_*.py'
  run "setup tests" setup-tests '^(Ran [0-9]+ tests?|FAILED \()' "$ROOT" \
    python3 -W error -m unittest discover -s scripts/setup -p 'test_*.py'
  if [ ! -f "$ROOT/scripts/check_conformance_format.py" ]; then
    not_run "conformance format" "there is no scripts/check_conformance_format.py"
  else
    run "conformance format" conformance-format ': (format ok|[0-9]+ problems?$|not JSON:)' "$ROOT" \
      python3 scripts/check_conformance_format.py
  fi
  if [ ! -f "$ROOT/scripts/test_snapshots_local.sh" ]; then
    not_run "snapshot script" "there is no scripts/test_snapshots_local.sh"
  else
    run "snapshot script" snapshot-script '^[0-9]+ passed, [0-9]+ failed$' "$ROOT" \
      bash scripts/test_snapshots_local.sh
  fi
fi

if wanted backend; then
  if ! command -v npm > /dev/null 2>&1; then
    not_run "backend typecheck" "npm is not on the PATH"
    not_run "backend test" "npm is not on the PATH"
  elif [ ! -d "$ROOT/backend/node_modules" ] && ! run "backend npm ci" backend-npm-ci '' "$ROOT/backend" npm ci; then
    not_run "backend typecheck" "not run: npm ci failed"
    not_run "backend test" "not run: npm ci failed"
  else
    run "backend typecheck" backend-typecheck '' "$ROOT/backend" npm run typecheck
    run "backend test" backend-test '^[[:space:]]*Tests[[:space:]]+[0-9]' "$ROOT/backend" npm test
  fi
fi

if wanted swift; then
  if ! command -v swift > /dev/null 2>&1 && [ -x /opt/swift/usr/bin/swift ]; then
    PATH="/opt/swift/usr/bin:$PATH"
  fi
  if [ ! -d "$ROOT/$PACKAGE" ]; then
    not_run "swift test" "there is no $PACKAGE"
  elif ! command -v swift > /dev/null 2>&1; then
    not_run "swift test" "swift is not on the PATH and not in /opt/swift/usr/bin"
  else
    run "swift test ${PACKAGE##*/}" swift-test 'Executed [0-9]+ tests?' "$ROOT" swift test --package-path "$PACKAGE"
  fi
fi

if [ -z "$FAILED" ]; then
  echo "All $RAN checks passed."
else
  echo "FAILED: $FAILED. $RAN checks ran; the logs are in $LOGS"
  exit 1
fi
