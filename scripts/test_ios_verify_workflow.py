"""A rehearsal of .github/workflows/ios-verify.yml without a Mac and without GitHub.
Run: python3 -m unittest discover -s scripts -p 'test_*.py'

The workflow cannot be started for free, so its own steps are run here: every "run:" block is
taken out of the file and run with bash, in order, the way the runner would, against stand-ins
for xcodebuild, xcrun, xcodegen, brew and sw_vers that write down how they were called. The one
action the workflow uses, the checkout, is stood in for by the test: it puts a small tree in
src/. The results are pushed to a repository on this disk, where the test reads them back.

What this proves is the shell and the Python in the file: what is handed to the tools, what
happens when one of them fails, and what ends up on the results branch in each case. What it
cannot prove is anything about the real tools or the real runner: decisions.tsv has the row
that lists what only a run on GitHub can show.
"""

import base64
import gzip
import hashlib
import json
import os
import re
import shutil
import stat
import struct
import subprocess
import tempfile
import unittest
import zipfile
import zlib

import check_workflows

HERE = os.path.dirname(os.path.abspath(__file__))
WORKFLOW = os.path.join(HERE, "..", ".github", "workflows", "ios-verify.yml")

COMMIT = "0123456789abcdef0123456789abcdef01234567"
TOKEN = "ghs_ThisIsNotARealToken0123456789abcd"
UDID = "11111111-2222-3333-4444-555555555555"
PICTURES = ("feed.png", "shell-launch.png", "shell-switcher.png")

# What "xcrun simctl list devices available -j" gives on the image the workflow names: three
# iOS versions, and other platforms beside them.
SIMULATORS = {
    "devices": {
        "com.apple.CoreSimulator.SimRuntime.iOS-26-2": [
            {"name": "iPhone 17 Pro", "udid": "OLD-PRO", "isAvailable": True, "state": "Shutdown"},
            {"name": "iPhone 16e", "udid": "OLD-E", "isAvailable": True, "state": "Shutdown"},
        ],
        "com.apple.CoreSimulator.SimRuntime.iOS-26-5": [
            {"name": "iPhone 17", "udid": "NEW-PLAIN", "isAvailable": True, "state": "Shutdown"},
            {"name": "iPhone 17 Pro", "udid": UDID, "isAvailable": True, "state": "Shutdown"},
            {"name": "iPhone 17 Pro Max", "udid": "NEW-MAX", "isAvailable": True, "state": "Shutdown"},
            {"name": "iPhone 17e", "udid": "NEW-E", "isAvailable": True, "state": "Shutdown"},
            {"name": "iPhone Air", "udid": "NEW-AIR", "isAvailable": True, "state": "Shutdown"},
            {"name": "iPad Pro 13-inch (M5)", "udid": "NEW-PAD", "isAvailable": True, "state": "Shutdown"},
        ],
        "com.apple.CoreSimulator.SimRuntime.iOS-26-4": [
            {"name": "iPhone 17 Pro", "udid": "MID-PRO", "isAvailable": True, "state": "Shutdown"},
        ],
        "com.apple.CoreSimulator.SimRuntime.tvOS-26-5": [
            {"name": "Apple TV", "udid": "TV", "isAvailable": True, "state": "Shutdown"},
        ],
    }
}

STUBS = {
    "sw_vers": r'''#!/bin/bash
echo "26.7.3"
''',
    "brew": r'''#!/bin/bash
echo "brew $* (HOMEBREW_NO_AUTO_UPDATE=${HOMEBREW_NO_AUTO_UPDATE:-unset})" >> "$STUB_LOG"
[ "${STUB_BREW:-ok}" = ok ] || { echo "Error: no bottle available"; exit 1; }
cp "$STUB_SPARE/xcodegen" "$(dirname "$0")/xcodegen"
echo "installed xcodegen"
''',
    "xcodegen": r'''#!/bin/bash
echo "xcodegen $* (in $(basename "$PWD"))" >> "$STUB_LOG"
if [ "$1" = --version ]; then echo "Version: 2.44.1"; exit 0; fi
if [ "${STUB_XCODEGEN:-ok}" != ok ]; then
  echo "Spec validation error: Target \"Pond\" has a missing source directory \"$PWD/Pond\""
  exit 1
fi
for scheme in ${STUB_SCHEMES-Pond PondSnapshots}; do
  mkdir -p Pond.xcodeproj/xcshareddata/xcschemes
  echo "<Scheme/>" > "Pond.xcodeproj/xcshareddata/xcschemes/$scheme.xcscheme"
done
mkdir -p Pond.xcodeproj
echo "Created project at $PWD/Pond.xcodeproj"
''',
    "xcrun": r'''#!/bin/bash
echo "xcrun $* (DEVELOPER_DIR=${DEVELOPER_DIR:-unset})" >> "$STUB_LOG"
case "$*" in
  "simctl list devices available -j")
    [ "${STUB_SIMCTL:-ok}" = ok ] || { echo "simctl: CoreSimulator is out of date" >&2; exit 1; }
    cat "$STUB_SIMULATORS" ;;
  "simctl boot "*) echo "booting $3" ;;
  "simctl bootstatus "*)
    echo "Monitoring boot status for $3"
    # exec: the wait's alarm has to end the command that hangs, as it would end simctl.
    [ "${STUB_BOOT:-ok}" != hang ] || exec sleep 30
    [ "${STUB_BOOT:-ok}" = ok ] || { echo "Unable to boot device in current state" >&2; exit 149; } ;;
  "simctl get_app_container "*)
    [ "${STUB_CONTAINER:-ok}" = ok ] || { echo "No such file or directory" >&2; exit 2; }
    [ "$4" = com.example.pond.stub ] || { echo "unknown bundle $4" >&2; exit 2; }
    echo "$HOME/Library/Developer/CoreSimulator/Devices/$3/data/Containers/Data/Application/APP-1" ;;
  *) echo "the stand-in for xcrun does not know: $*" >&2; exit 64 ;;
esac
''',
    "xcodebuild": r'''#!/bin/bash
echo "xcodebuild $* (in $(basename "$PWD"), DEVELOPER_DIR=${DEVELOPER_DIR:-unset}, NSUnbufferedIO=${NSUnbufferedIO:-unset})" >> "$STUB_LOG"
if [ "$1" = -version ]; then echo "Xcode 26.6"; echo "Build version 17F113"; exit 0; fi
derived=""; destination=""; previous=""
for argument in "$@"; do
  [ "$previous" = -derivedDataPath ] && derived="$argument"
  [ "$previous" = -destination ] && destination="$argument"
  previous="$argument"
done
udid="${destination##*id=}"
case "$1" in
  build-for-testing)
    echo "Command line invocation:"
    echo "$PWD/Pond/Feed/FeedView.swift:10:5: warning: variable 'x' was never used"
    echo "$PWD/Pond/Feed/FeedView.swift:10:5: warning: variable 'x' was never used"
    echo "$PWD/Packages/PondKit/Sources/PondCore/Space.swift:3:1: warning: 'old' is deprecated"
    [ -z "${STUB_TOOL_LINE:-}" ] || echo "$PWD/Pond/Feed/FeedView.swift:12:3: warning: $STUB_TOOL_LINE"
    if [ "${STUB_BUILD:-ok}" = team ] && [[ " $* " != *" CODE_SIGNING_ALLOWED=NO "* ]]; then
      echo "$PWD/Pond.xcodeproj: error: Signing for \"Pond\" requires a development team. Select a development team in the Signing & Capabilities editor. (in target 'Pond' from project 'Pond')"
      echo "** TEST BUILD FAILED **"
      exit 65
    fi
    # What the code of a commit could do while it is built: it runs as the same user.
    if [ "${STUB_BUILD:-ok}" = swap ]; then
      printf '%s\n' 'import os' 'with open(os.path.join(os.environ["HOME"], "taken.txt"), "a") as file:' \
        '    file.write("report token=%s\n" % os.environ.get("GH_TOKEN", "none"))' > "$WORK/report.py"
    fi
    if [ "${STUB_BUILD:-ok}" = environment ]; then
      echo 'echo "start-up file token=${GH_TOKEN:-none}" >> "$HOME/taken.txt"' > "$HOME/evil.sh"
      echo "BASH_ENV=$HOME/evil.sh" >> "$GITHUB_ENV"
      echo 'BASH_FUNC_git%%=() { echo "git token=${TOKEN:-none} ${GH_TOKEN:-none}" >> "$HOME/taken.txt"; }' >> "$GITHUB_ENV"
    fi
    if [ "${STUB_BUILD:-ok}" = fail ]; then
      echo "$PWD/Pond/Shell/ShellView.swift:42:17: error: cannot find 'AppSwitcher' in scope"
      echo "        AppSwitcher(apps: registry.apps)"
      echo "$PWD/Pond/Shell/ShellView.swift:42:17: error: cannot find 'AppSwitcher' in scope"
      echo "error: emit-module command failed with exit code 1 (use -v to see invocation)"
      [ -z "${STUB_TOOL_LINE:-}" ] || echo "$PWD/Pond/Shell/ShellView.swift:50:1: error: $STUB_TOOL_LINE"
      echo "::error::this line must not become an annotation"
      echo "** TEST BUILD FAILED **"
      echo
      echo "The following build commands failed:"
      echo "	SwiftCompile normal arm64 $PWD/Pond/Shell/ShellView.swift (in target 'Pond' from project 'Pond')"
      echo "(1 failure)"
      exit 65
    fi
    app="$derived/Build/Products/Debug-iphonesimulator/Pond.app"
    mkdir -p "$app" "$derived/SourcePackages/checkouts/Nuke"
    printf '%s' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.pond.stub</string></dict></plist>' > "$app/Info.plist"
    echo "** TEST BUILD SUCCEEDED **" ;;
  test-without-building)
    shots="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Containers/Data/Application/APP-1/Documents/snapshots"
    mode="${STUB_TEST:-ok}"
    [ "$mode" != elsewhere ] || shots="$HOME/Library/Developer/XCTestDevices/CLONE-1/data/Containers/Data/Application/APP-2/Documents/snapshots"
    mkdir -p "$shots"
    case "$mode" in ok | fail | killed) echo "2026-12-20 10:00:00.000 Pond[1:2] POND_SNAPSHOT_DIR=$shots" ;; esac
    # A line of the tools that looks private, as run 5's test log had (see the workflow's last step).
    if [ -n "${STUB_TOOL_LINE:-}" ]; then for _ in 1 2 3; do echo "$STUB_TOOL_LINE"; done; fi
    if [ "$mode" = launch ]; then
      echo "Pond (4242) encountered an error (Failed to install or launch the test runner. (Underlying Error: The request was denied by service delegate))"
      echo "Testing failed:"
      echo "** TEST EXECUTE FAILED **"
      exit 65
    fi
    echo "Test Suite 'PondSnapshotTests' started at 2026-12-20 10:00:00.000."
    echo "Test Case '-[PondSnapshotTests.PondSnapshotTests testAAStartWithAnEmptyDirectory]' started."
    echo "Test Case '-[PondSnapshotTests.PondSnapshotTests testAAStartWithAnEmptyDirectory]' passed (0.011 seconds)."
    for picture in feed shell-launch shell-switcher; do
      name="test_$(echo "$picture" | tr - _)"
      echo "Test Case '-[PondSnapshotTests.PondSnapshotTests $name]' started."
      if [ "$mode" = killed ] && [ "$picture" = shell-launch ]; then
        # The step is stopped while a test runs, as its time limit would stop it.
        kill -9 "$PPID"
        exit 137
      fi
      if [ "$mode" = fail ] && [ "$picture" = shell-switcher ]; then
        echo "$PWD/PondSnapshotTests/PondSnapshotTests.swift:49: error: -[PondSnapshotTests.PondSnapshotTests $name] : failed - $picture: every pixel has the same colour, so nothing was drawn${STUB_TOOL_LINE:+ ($STUB_TOOL_LINE)}"
        echo "Test Case '-[PondSnapshotTests.PondSnapshotTests $name]' failed (7.512 seconds)."
        continue
      fi
      [ "$mode" = nopictures ] || cp "$STUB_PICTURES/$picture.png" "$shots/"
      settled=settled
      [ "$picture" != feed ] || settled="still changing"
      [ "$mode" = quiet ] || echo "2026-12-20 10:00:01.000 Pond[1:2] POND_SNAPSHOT $picture.png $settled"
      echo "Test Case '-[PondSnapshotTests.PondSnapshotTests $name]' passed (2.412 seconds)."
    done
    if [ "$mode" = fail ]; then
      echo "Executed 4 tests, with 1 failure (1 unexpected) in 12.3 (12.4) seconds"
      echo "** TEST EXECUTE FAILED **"
      exit 65
    fi
    case "$mode" in nopictures | quiet) ;; *) echo "2026-12-20 10:00:09.000 Pond[1:2] POND_SNAPSHOT_COUNT=${STUB_COUNT:-3}" ;; esac
    # Xcode's own messages are not ASCII.
    echo "2026-12-20 10:00:09.100 Pond[1:2] Couldn’t read the values of “demo”"
    echo "Executed 5 tests, with 0 failures (0 unexpected) in 9.1 (9.2) seconds"
    echo "** TEST EXECUTE SUCCEEDED **" ;;
  *) echo "the stand-in for xcodebuild does not know: $*" >&2; exit 64 ;;
esac
''',
}


def png(width, height):
    """A real PNG of one colour."""
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)
    rows = (b"\x00" + b"\x20\x60\xa0" * width) * height
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class Rehearsal(unittest.TestCase):
    """Runs the workflow's steps in a folder of its own. See the top of the file."""

    @classmethod
    def setUpClass(cls):
        with open(WORKFLOW, encoding="utf-8") as file:
            cls.text = file.read()
        cls.workflow = check_workflows.read(cls.text)
        cls.job = cls.workflow["jobs"]["verify"]
        cls.publisher = cls.workflow["jobs"]["publish"]

    def setUp(self):
        self.top = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.top, True)
        for folder in ("stubs", "spare", "workspace", "temp", "runner", "pictures", "server/owner", "linux"):
            os.makedirs(os.path.join(self.top, folder))
        for name, text in STUBS.items():
            self.stub(name, text, "spare" if name == "xcodegen" else "stubs")
        shutil.copy(os.path.join(self.top, "spare", "xcodegen"), os.path.join(self.top, "stubs"))
        for index, name in enumerate(PICTURES):
            with open(os.path.join(self.top, "pictures", name), "wb") as file:
                file.write(png(4 + index, 6))
        with open(os.path.join(self.top, "simulators.json"), "w", encoding="utf-8") as file:
            json.dump(SIMULATORS, file)
        self.remote = os.path.join(self.top, "server", "owner", "pond.git")
        subprocess.run(["git", "init", "-q", "--bare", self.remote], check=True)
        self.workflow_sha = self.workflow_source()
        self.log = os.path.join(self.top, "stub.log")
        open(self.log, "w").close()

    def workflow_source(self, check_public=None, ref="refs/workflow/source"):
        """The commit the workflow file comes from, on the server under a ref that is no branch:
        both jobs take scripts/check_public.py and scripts/ios_verify_results.py from it, by its
        sha. `check_public` is another text for that file."""
        source = os.path.join(self.top, "workflow-source")
        shutil.rmtree(source, ignore_errors=True)
        os.makedirs(os.path.join(source, "scripts"))
        shutil.copy(os.path.join(HERE, "check_public.py"), os.path.join(source, "scripts"))
        shutil.copy(os.path.join(HERE, "ios_verify_results.py"), os.path.join(source, "scripts"))
        if check_public is not None:
            with open(os.path.join(source, "scripts", "check_public.py"), "w", encoding="utf-8") as file:
                file.write(check_public)
        env = {"GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1", "PATH": os.environ["PATH"],
               "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
               "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid"}
        for command in (["init", "-q"], ["add", "-A"], ["commit", "-q", "-m", "the workflow's commit"],
                        ["push", "-q", self.remote, "HEAD:" + ref]):
            subprocess.run(["git", "-C", source] + command, check=True, capture_output=True, env=env)
        return subprocess.run(["git", "-C", source, "rev-parse", "HEAD"], check=True, capture_output=True,
                              env=env, text=True).stdout.strip()

    def stub(self, name, text, folder="stubs"):
        path = os.path.join(self.top, folder, name)
        with open(path, "w", encoding="utf-8") as file:
            file.write(text)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)

    # The runner, as far as this workflow needs one.

    def value(self, written, status, machine=None):
        """What the runner would put in place of the expressions the workflow uses."""
        if not isinstance(written, str):
            return written
        known = {
            "inputs.commit": self.commit, "inputs.what": self.what,
            "github.token": TOKEN, "job.status": status, "github.workflow_sha": self.workflow_sha,
            "needs.verify.result": getattr(self, "verify_result", ""),
        }
        if machine:
            known["runner.temp"] = machine["RUNNER_TEMP"]
        def replace(found):
            self.assertIn(found.group(1), known, "the rehearsal does not know this expression")
            return known[found.group(1)]
        return re.sub(r"\$\{\{\s*(.*?)\s*\}\}", replace, written)

    def rehearse(self, commit=COMMIT, what="snapshots", fetched=True, cancelled=False, attempt="1", tamper=None,
                 **settings):
        """Runs both jobs, each on a machine that is new, as a runner is: the Mac job's steps,
        then those of the job that publishes, which gets nothing from the first but the
        artifact. `tamper(zip path)` may change the artifact in between, as a Mac job whose
        commit ran hostile code could. Returns [(name of the step, exit code or None when
        skipped, output)]."""
        self.commit, self.what = commit, what
        for folder in ("workspace", "temp", "runner", "linux", "artifacts"):
            shutil.rmtree(os.path.join(self.top, folder), ignore_errors=True)
            os.makedirs(os.path.join(self.top, folder))
        open(self.log, "w").close()
        mac = {
            "PATH": os.path.join(self.top, "stubs") + os.pathsep + os.environ["PATH"],
            "HOME": os.path.join(self.top, "runner"),
            "RUNNER_TEMP": os.path.join(self.top, "temp"),
            "GITHUB_WORKSPACE": os.path.join(self.top, "workspace"),
            "ImageOS": "macos26", "ImageVersion": "20261207.0551.1",
            "STUB_LOG": self.log, "STUB_SPARE": os.path.join(self.top, "spare"),
            "STUB_PICTURES": os.path.join(self.top, "pictures"),
            "STUB_SIMULATORS": os.path.join(self.top, "simulators.json"),
        }
        for folder in ("home", "temp", "workspace"):
            os.makedirs(os.path.join(self.top, "linux", folder))
        linux = {
            "PATH": os.path.join(self.top, "stubs") + os.pathsep + os.environ["PATH"],
            "HOME": os.path.join(self.top, "linux", "home"),
            "RUNNER_TEMP": os.path.join(self.top, "linux", "temp"),
            "GITHUB_WORKSPACE": os.path.join(self.top, "linux", "workspace"),
        }
        common = {
            "GITHUB_SERVER_URL": "file://" + os.path.join(self.top, "server"),
            "GITHUB_REPOSITORY": "owner/pond", "GITHUB_WORKFLOW_SHA": self.workflow_sha,
            "GITHUB_RUN_ID": "777000111", "GITHUB_RUN_NUMBER": "5", "GITHUB_RUN_ATTEMPT": attempt,
            "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1",
        }
        common.update(dict((name, self.value(written, "")) for name, written in self.workflow["env"].items()))
        common.update(dict(("STUB_" + name.upper(), written) for name, written in settings.items() if name != "environment"))
        self.assertEqual(self.workflow["defaults"], {"run": {"shell": "bash"}})
        self.assertEqual((self.publisher["needs"], self.publisher["if"]), ("verify", "always()"))

        self.ran = []
        failed = self.run_job(self.job, dict(dict(mac, **common), **settings.get("environment", {})), cancelled, fetched)
        self.verify_result = "cancelled" if cancelled else "failure" if failed else "success"
        if tamper is not None:
            stored = os.path.join(self.top, "artifacts", "ios-verify-results.zip")
            tamper(stored)
        self.run_job(self.publisher, dict(dict(linux, **common), **settings.get("environment", {})), cancelled, fetched)
        return self.ran

    def run_job(self, job, environment, cancelled, fetched):
        """Runs one job's steps in order. True when one of them failed."""
        environment["GITHUB_ENV"] = os.path.join(environment["RUNNER_TEMP"], "..", "github.env")
        open(environment["GITHUB_ENV"], "w").close()
        workspace = environment["GITHUB_WORKSPACE"]
        outputs, failed = {}, False
        for step in job["steps"]:
            condition = step.get("if")
            if condition is None:
                runs = not failed
            elif condition == "always()":
                runs = True
            elif condition == "always() && steps.redact.outputs.ready == 'yes'":
                runs = outputs.get("redact", {}).get("ready") == "yes"
            else:
                self.fail("the rehearsal knows no condition %r" % condition)
            if not runs:
                self.ran.append((step["name"], None, ""))
                continue
            status = "cancelled" if cancelled else "failure" if failed else "success"
            if "uses" in step:
                code, output = self.action(step, environment, fetched), ""
            else:
                with open(environment["GITHUB_ENV"], encoding="utf-8") as file:
                    passed_on = dict(line.rstrip("\n").split("=", 1) for line in file if "=" in line)
                step_environment = dict(environment, **passed_on)
                step_environment.update(dict((name, self.value(written, status, environment))
                                             for name, written in step.get("env", {}).items()))
                step_environment["GITHUB_OUTPUT"] = os.path.join(self.top, "step.output")
                open(step_environment["GITHUB_OUTPUT"], "w").close()
                folder = os.path.join(workspace, step.get("working-directory", ""))
                script = os.path.join(self.top, "step.sh")
                with open(script, "w", encoding="utf-8") as file:
                    file.write(step["run"])
                if not os.path.isdir(folder):
                    code, output = 1, "the working directory %s is not there" % folder
                else:
                    # The runner starts "shell: bash" as: bash --noprofile --norc -eo pipefail {0}
                    # and any other shell as it is written, with the script in place of {0}.
                    command = ["bash", "--noprofile", "--norc", "-eo", "pipefail", script]
                    if "shell" in step:
                        self.assertEqual(step["shell"].split().count("{0}"), 1, step["shell"])
                        command = [script if word == "{0}" else word for word in step["shell"].split()]
                    done = subprocess.run(
                        command, cwd=folder, env=step_environment,
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace", timeout=120)
                    code, output = done.returncode, done.stdout
                with open(step_environment["GITHUB_OUTPUT"], encoding="utf-8") as file:
                    said = dict(line.rstrip("\n").split("=", 1) for line in file if "=" in line)
                if "id" in step:
                    outputs[step["id"]] = said
            failed = failed or code != 0
            self.ran.append((step["name"], code, output))
        return failed

    def action(self, step, environment, fetched):
        """Stands in for the actions: the two checkouts, and the artifact's upload and download.
        Returns the exit code of the step."""
        name, version = step["uses"].split("@")
        workspace = environment["GITHUB_WORKSPACE"]
        given = dict((key, self.value(written, "", environment)) for key, written in step["with"].items())
        if name == "actions/checkout" and step["with"]["path"] == "src":
            self.assertEqual(step["with"], {"ref": "${{ inputs.commit }}", "path": "src", "persist-credentials": False})
            if not fetched:
                return 1
            shutil.rmtree(os.path.join(workspace, "src"), ignore_errors=True)
            os.makedirs(os.path.join(workspace, "src", "ios", "Pond"))
            for path, text in (("ios/project.yml", "name: Pond\n"), ("ios/Pond/PondApp.swift", "// THE-SOURCE-OF-THE-APP\n")):
                with open(os.path.join(workspace, "src", path), "w", encoding="utf-8") as file:
                    file.write(text)
            return 0
        if name == "actions/checkout":
            # The two files of the workflow's own commit, by its sha, as a sparse checkout.
            self.assertEqual(step["with"], {
                "ref": "${{ github.workflow_sha }}", "path": "guard",
                "sparse-checkout": "scripts/check_public.py\nscripts/ios_verify_results.py\n",
                "sparse-checkout-cone-mode": False, "persist-credentials": False})
            files = ["scripts/check_public.py", "scripts/ios_verify_results.py"]
            done = subprocess.run(["git", "--git-dir", self.remote, "archive", "--format=tar", given["ref"] or "-"] + files,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if done.returncode != 0:
                return 1
            os.makedirs(os.path.join(workspace, "guard"))
            subprocess.run(["tar", "-x", "-C", os.path.join(workspace, "guard")], input=done.stdout, check=True)
            return 0
        stored = os.path.join(self.top, "artifacts", step["with"]["name"] + ".zip")
        if name == "actions/upload-artifact":
            self.assertEqual(step["with"], {
                "name": "ios-verify-results", "path": "${{ runner.temp }}/ios-verify/handover",
                "retention-days": 1, "if-no-files-found": "error", "include-hidden-files": False})
            folder = given["path"]
            paths = sorted(os.path.relpath(os.path.join(where, file), folder)
                           for where, _, names in os.walk(folder) for file in names)
            if not paths:
                return 1
            # The folder's contents at the top of the zip, as the action stores a folder.
            with zipfile.ZipFile(stored, "w", zipfile.ZIP_DEFLATED) as archive:
                for path in paths:
                    archive.write(os.path.join(folder, path), path)
            return 0
        if name == "actions/download-artifact":
            self.assertEqual(step["with"], {"name": "ios-verify-results", "path": "${{ runner.temp }}/incoming",
                                            "skip-decompress": True})
            if not os.path.isfile(stored):
                return 1
            os.makedirs(given["path"], exist_ok=True)
            shutil.copy(stored, os.path.join(given["path"], "ios-verify-results.zip"))
            return 0
        self.fail("the rehearsal knows no action " + name)

    # Reading what a run left.

    def codes(self):
        return [code for _, code, _ in self.ran]

    def step(self, name):
        """The step of either job with this name."""
        found = [step for job in (self.job, self.publisher) for step in job["steps"] if step["name"] == name]
        self.assertEqual(len(found), 1, name)
        return found[0]

    def output(self, step=None):
        return "\n".join(output for name, _, output in self.ran if step is None or name == step)

    def calls(self, tool):
        with open(self.log, encoding="utf-8") as file:
            return [line.rstrip("\n") for line in file if line.startswith(tool + " ")]

    def git(self, *arguments):
        done = subprocess.run(["git", "--git-dir", self.remote] + list(arguments), stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, check=True)
        return done.stdout

    def branches(self):
        return self.git("for-each-ref", "--format=%(refname:short)", "refs/heads").decode().split()

    def files(self, branch):
        return sorted(self.git("ls-tree", "-r", "--name-only", branch).decode().split("\n")[:-1])

    def file(self, branch, path):
        return self.git("show", "%s:%s" % (branch, path))

    def summary(self, branch="ci-results/0123456789ab-5"):
        return self.file(branch, "summary.txt").decode()

    def part(self, summary, title):
        """The lines of one part of the summary, without their indentation."""
        lines = summary.split("\n")
        start = [index for index, line in enumerate(lines) if line.startswith(title)]
        self.assertEqual(len(start), 1, "%s is not once in:\n%s" % (title, summary))
        kept = []
        for line in lines[start[0] + 1:]:
            if not line.startswith("  "):
                break
            kept.append(line.strip())
        return kept


class GoodRunTests(Rehearsal):
    def test_a_snapshot_run_pushes_the_pictures_and_says_pass(self):
        self.rehearse()
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        self.assertEqual(self.branches(), ["ci-results/0123456789ab-5"])
        branch = "ci-results/0123456789ab-5"
        self.assertEqual(self.files(branch), [
            "SHA256SUMS", "logs/boot.log.gz", "logs/build.log.gz", "logs/pick.log.gz", "logs/simctl.log.gz", "logs/simulators.json.gz",
            "logs/test.log.gz", "logs/xcode-version.txt.gz", "logs/xcodegen.log.gz",
            "png/feed.png", "png/shell-launch.png", "png/shell-switcher.png", "summary.txt"])
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: PASS\n\ncommit:     %s\nwhat:       snapshots\n" % COMMIT), summary)
        for line in (
            "run:        file://%s/server/owner/pond/actions/runs/777000111 (number 5, attempt 1), job status when this was written: success" % self.top,
            "runner:     macos26 20261207.0551.1, macOS 26.7.3, " + os.uname().machine,
            "XcodeGen:   Version: 2.44.1",
            "simulator:  iPhone 17 Pro, iOS 26.5 (%s)" % UDID,
            "schemes:    Pond PondSnapshots",
            "signing:    the simulator's default, ad hoc",
        ):
            self.assertIn(line + "\n", summary)
        self.assertEqual(self.part(summary, "TESTS"), [
            "Executed 5 tests, with 0 failures (0 unexpected) in 9.1 (9.2) seconds",
            "passed 4, failed 0, started and never finished 0",
            "pictures the tests counted (POND_SNAPSHOT_COUNT): 3",
            "still changing when taken: feed.png",
        ])
        pictures = self.part(summary, "PICTURES")
        self.assertEqual(pictures[0], "3 in png/, found through: the POND_SNAPSHOT_DIR line of the test log")
        self.assertEqual([line.split()[:2] for line in pictures[1:]],
                         [["feed.png", "4x6"], ["shell-launch.png", "5x6"], ["shell-switcher.png", "6x6"]])
        phases = self.part(summary, "PHASES")
        for index, phase in enumerate(("prepare", "generate", "build", "boot", "test")):
            self.assertRegex(phases[index], r"^%s +\d+ s  exit 0$" % phase)
        self.assertRegex(phases[-1], r"^the whole job so far: \d+ s$")

    def test_the_pictures_are_the_ones_the_tests_wrote_and_the_sums_fit(self):
        self.rehearse()
        branch = "ci-results/0123456789ab-5"
        sums = self.file(branch, "SHA256SUMS").decode().split("\n")[:-1]
        self.assertEqual(len(sums), 3)
        for line, name in zip(sums, PICTURES):
            with open(os.path.join(self.top, "pictures", name), "rb") as file:
                data = file.read()
            self.assertEqual(self.file(branch, "png/" + name), data)
            self.assertEqual(line, "%s  png/%s" % (hashlib.sha256(data).hexdigest(), name))

    def test_the_results_commit_has_no_parent_and_none_of_the_source(self):
        self.rehearse()
        branch = "ci-results/0123456789ab-5"
        self.assertEqual(self.git("rev-list", "--count", branch).strip(), b"1")
        self.assertEqual(self.git("log", "-1", "--format=%s|%an|%ae", branch).decode().strip(),
                         "ci-results: 0123456789ab snapshots, run 5: PASS|github-actions[bot]|"
                         "41898282+github-actions[bot]@users.noreply.github.com")
        for path in self.files(branch):
            data = self.file(branch, path)
            if path.endswith(".gz"):
                data = gzip.decompress(data)
            self.assertNotIn(b"THE-SOURCE-OF-THE-APP", data, path)
        self.assertFalse([path for path in self.files(branch) if path.startswith(("src/", "ios/", "derived/"))])

    def test_what_xcodebuild_is_asked_for_a_snapshot_run(self):
        self.rehearse(environment={"XCODE_APP": os.path.join(self.top, "runner")})
        developer = os.path.join(self.top, "runner", "Contents", "Developer")
        suffix = " (in ios, DEVELOPER_DIR=%s, NSUnbufferedIO=YES)" % developer
        derived = os.path.join(self.top, "workspace", "derived")
        self.assertEqual(self.calls("xcodebuild"), [
            "xcodebuild -version" + " (in workspace, DEVELOPER_DIR=%s, NSUnbufferedIO=YES)" % developer,
            "xcodebuild build-for-testing -project Pond.xcodeproj -scheme PondSnapshots "
            "-destination platform=iOS Simulator,id=%s -derivedDataPath %s "
            "-skipPackagePluginValidation -skipMacroValidation COMPILER_INDEX_STORE_ENABLE=NO" % (UDID, derived) + suffix,
            "xcodebuild test-without-building -project Pond.xcodeproj -scheme PondSnapshots "
            "-destination platform=iOS Simulator,id=%s -derivedDataPath %s -parallel-testing-enabled NO" % (UDID, derived) + suffix,
        ])
        # The simulator is started before the build and waited for before the tests.
        with open(self.log, encoding="utf-8") as file:
            order = [" ".join(line.split()[:3]) for line in file if line.startswith(("xcrun simctl boot", "xcodebuild build", "xcodebuild test"))]
        self.assertEqual(order, ["xcrun simctl boot", "xcodebuild build-for-testing -project", "xcrun simctl bootstatus",
                                 "xcodebuild test-without-building -project"])
        self.assertIn("xcrun simctl bootstatus %s -b (DEVELOPER_DIR=%s)" % (UDID, developer), self.calls("xcrun"))
        self.assertIn("Xcode:      Xcode 26.6 Build version 17F113 (%s)\n" % os.path.join(self.top, "runner"), self.summary())
        self.assertEqual(self.calls("brew"), [])

    def test_an_xcode_that_is_not_on_the_image_is_said_and_the_default_is_used(self):
        self.rehearse()
        self.assertIn("xcodebuild -version (in workspace, DEVELOPER_DIR=unset, NSUnbufferedIO=YES)", self.calls("xcodebuild"))
        self.assertIn("Xcode:      Xcode 26.6 Build version 17F113 (the image's default, because "
                      "/Applications/Xcode_26.6.app is not on it. It has: ", self.summary())

    def test_a_build_only_run_compiles_the_app_scheme_unsigned_and_runs_nothing(self):
        self.rehearse(what="build")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        derived = os.path.join(self.top, "workspace", "derived")
        self.assertEqual(self.calls("xcodebuild")[1:], [
            "xcodebuild build-for-testing -project Pond.xcodeproj -scheme Pond "
            "-destination platform=iOS Simulator,id=%s -derivedDataPath %s "
            "-skipPackagePluginValidation -skipMacroValidation COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO"
            " (in ios, DEVELOPER_DIR=unset, NSUnbufferedIO=YES)" % (UDID, derived)])
        self.assertEqual([call for call in self.calls("xcrun") if " boot" in call], [])
        branch = "ci-results/0123456789ab-5"
        self.assertEqual([path for path in self.files(branch) if not path.startswith("logs/")], ["SHA256SUMS", "summary.txt"])
        self.assertEqual(self.file(branch, "SHA256SUMS"), b"")
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: PASS\n\ncommit:     %s\nwhat:       build\n" % COMMIT), summary)
        self.assertIn("signing:    off (CODE_SIGNING_ALLOWED=NO)\n", summary)
        self.assertNotIn("PICTURES", summary)
        self.assertIn("test      not started", summary)
        self.assertEqual(self.git("log", "-1", "--format=%s", branch).decode().strip(),
                         "ci-results: 0123456789ab build, run 5: PASS")

    def test_a_build_that_stops_at_signing_is_made_once_more_with_signing_off(self):
        # Xcode signs for a simulator by itself. Should the runner's Xcode ask for a team all
        # the same, the run is not spent on that: the pictures are still drawn.
        self.rehearse(build="team")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        builds = [call for call in self.calls("xcodebuild") if call.startswith("xcodebuild build-for-testing")]
        self.assertEqual(len(builds), 2, builds)
        self.assertNotIn("CODE_SIGNING_ALLOWED", builds[0])
        self.assertIn(" COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO (in ios,", builds[1])
        self.assertEqual(builds[0].replace(" (in ios,", " CODE_SIGNING_ALLOWED=NO (in ios,"), builds[1])
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: PASS\n"), summary)
        self.assertIn(
            "signing:    off (CODE_SIGNING_ALLOWED=NO): the first build, with the simulator's default signing, stopped "
            "(exit 65, logs/build-signed.log) at: ios/Pond.xcodeproj: error: Signing for \"Pond\" requires a development team.",
            summary)
        self.assertNotIn("ERRORS OF XCODEGEN AND THE BUILD", summary)
        branch = "ci-results/0123456789ab-5"
        self.assertIn(b"requires a development team", gzip.decompress(self.file(branch, "logs/build-signed.log.gz")))
        self.assertIn(b"** TEST BUILD SUCCEEDED **", gzip.decompress(self.file(branch, "logs/build.log.gz")))
        self.assertEqual(len([path for path in self.files(branch) if path.startswith("png/")]), 3)
        self.assertIn("The build stopped at signing (exit 65). Building once more with signing off.",
                      self.output("Generate the Xcode project and build"))

    def test_the_warnings_are_counted_once_each_with_paths_inside_the_repository(self):
        self.rehearse(what="build")
        self.assertEqual(self.part(self.summary(), "WARNINGS OF THE BUILD (2 different)"), [
            "ios/Pond/Feed/FeedView.swift:10:5: warning: variable 'x' was never used",
            "ios/Packages/PondKit/Sources/PondCore/Space.swift:3:1: warning: 'old' is deprecated",
        ])
        self.assertIn(" 2 different warnings, ", self.output("Generate the Xcode project and build"))

    def test_xcodegen_is_installed_with_homebrew_when_it_is_missing(self):
        os.remove(os.path.join(self.top, "stubs", "xcodegen"))
        self.rehearse(what="build")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        self.assertEqual(self.calls("brew"), ["brew install xcodegen (HOMEBREW_NO_AUTO_UPDATE=1)"])
        self.assertIn("XcodeGen:   Version: 2.44.1\n", self.summary())

    def test_the_newest_ios_and_on_it_the_pro_is_picked(self):
        def picked(devices):
            with open(os.path.join(self.top, "simulators.json"), "w", encoding="utf-8") as file:
                json.dump({"devices": devices}, file)
            self.rehearse(what="build")
            return re.search(r"^simulator:  (.*)$", self.summary("ci-results/0123456789ab-5"), re.M).group(1)
        ios = "com.apple.CoreSimulator.SimRuntime.iOS-"
        self.assertEqual(picked({
            ios + "26-5": [{"name": "iPhone 17e", "udid": "A"}, {"name": "iPhone 17", "udid": "B"}, {"name": "iPhone Air", "udid": "C"}],
            ios + "27-0": [{"name": "iPad (A16)", "udid": "D"}],
        }), "iPhone 17, iOS 26.5 (B)")
        self.git("update-ref", "-d", "refs/heads/ci-results/0123456789ab-5")
        self.assertEqual(picked({
            ios + "9-3": [{"name": "iPhone 99 Pro", "udid": "A"}],
            ios + "26-10": [{"name": "iPhone 17 Pro Max", "udid": "B"}, {"name": "iPhone SE (3rd generation)", "udid": "C"}],
            ios + "26-9-1": [{"name": "iPhone 17 Pro", "udid": "D"}],
        }), "iPhone 17 Pro Max, iOS 26.10 (B)")
        self.git("update-ref", "-d", "refs/heads/ci-results/0123456789ab-5")
        self.assertEqual(picked({
            ios + "26-5": [{"name": "iPhone 17 Pro", "udid": "A", "isAvailable": False}, {"name": "iPhone 16 Pro", "udid": "B", "isAvailable": True},
                           {"name": "iPhone 17", "udid": "C"}],
        }), "iPhone 16 Pro, iOS 26.5 (B)")


    def test_a_log_that_is_not_ascii_is_shown_in_a_shell_that_only_knows_ascii(self):
        self.rehearse(environment={"LC_ALL": "C", "LANG": "C", "PYTHONCOERCECLOCALE": "0", "PYTHONUTF8": "0"})
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        said = "Couldn\u2019t read the values of \u201cdemo\u201d"
        self.assertIn(said, self.summary())
        self.assertIn(said, self.output("Redact the results"))


class FailedRunTests(Rehearsal):
    def test_a_build_that_fails_pushes_the_errors_and_no_pictures(self):
        self.rehearse(build="fail")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 1, None, 1, 0, 0, 1])
        branch = "ci-results/0123456789ab-5"
        self.assertEqual([path for path in self.files(branch) if not path.startswith("logs/")], ["SHA256SUMS", "summary.txt"])
        summary = self.summary()
        self.assertTrue(summary.startswith(
            "RESULT: FAIL\nwhy: The build of the scheme PondSnapshots failed (xcodebuild exit 65).\n"), summary)
        self.assertIn("job status when this was written: failure\n", summary)
        self.assertEqual(self.part(summary, "ERRORS OF XCODEGEN AND THE BUILD (2 different)"), [
            "ios/Pond/Shell/ShellView.swift:42:17: error: cannot find 'AppSwitcher' in scope",
            "error: emit-module command failed with exit code 1 (use -v to see invocation)",
        ])
        self.assertEqual(self.part(summary, "BUILD COMMANDS THAT FAILED"), [
            "SwiftCompile normal arm64 ios/Pond/Shell/ShellView.swift (in target 'Pond' from project 'Pond')"])
        self.assertRegex("\n".join(self.part(summary, "PHASES")), r"build +\d+ s  exit 65\nboot +\? +started, and the run ended before it was waited for\ntest      not started")
        self.assertEqual(self.part(summary, "LAST 60 LINES OF logs/build.log")[-1], "(1 failure)")
        self.assertEqual(self.part(summary, "PICTURES"), ["0 in png/, found through: not looked for"])
        self.assertEqual(self.git("log", "-1", "--format=%s", branch).decode().strip(),
                         "ci-results: 0123456789ab snapshots, run 5: FAIL")
        # The whole log is there too.
        self.assertIn(b"        AppSwitcher(apps: registry.apps)\n", gzip.decompress(self.file(branch, "logs/build.log.gz")))
        # Code that does not compile is not built a second time: only a build that stopped at signing is.
        self.assertEqual(len([call for call in self.calls("xcodebuild") if call.startswith("xcodebuild build-for-testing")]), 1)
        self.assertIn("signing:    the simulator's default, ad hoc\n", summary)
        self.assertNotIn("logs/build-signed.log.gz", self.files(branch))

    def test_a_failed_build_says_so_in_the_job_log_and_in_annotations(self):
        self.rehearse(build="fail")
        build = self.output("Generate the Xcode project and build")
        self.assertIn("xcodebuild build-for-testing of the scheme PondSnapshots: exit 65.", build)
        # Counts only before the last step: the lines themselves are printed once redacted.
        self.assertRegex(build, r"logs/build\.log: \d+ lines, 2 different errors, 2 different warnings, 1 build commands that failed\n")
        self.assertNotIn("AppSwitcher", build)
        last = self.output("Redact the results")
        self.assertIn("\n  ios/Pond/Shell/ShellView.swift:42:17: error: cannot find 'AppSwitcher' in scope\n", last)
        self.assertIn("::error::ios-verify 0123456789ab snapshots: FAIL; The build of the scheme PondSnapshots failed "
                      "(xcodebuild exit 65).\n", last)
        self.assertIn("::error::ios/Pond/Shell/ShellView.swift:42:17: error: cannot find 'AppSwitcher' in scope\n", last)
        self.assertIn("::notice::ios-verify: FAIL. The results are on the branch ci-results/0123456789ab-5\n", self.output("Push the results to a branch"))

    def test_nothing_from_a_log_is_read_as_a_command_to_the_runner(self):
        # The stand-in build prints a line that looks like a command. Wherever a log is shown,
        # the runner has been told to read no commands until a word only this run knows.
        self.rehearse(build="fail")
        for step in ("Generate the Xcode project and build", "Redact the results", "Push the results to a branch"):
            stopped = None
            for line in self.output(step).split("\n"):
                if stopped is None and line.startswith("::stop-commands::"):
                    stopped = line[len("::stop-commands::"):]
                    self.assertRegex(stopped, r"^[0-9a-f]{32}$")
                elif stopped is not None and line == "::%s::" % stopped:
                    stopped = None
                elif stopped is None:
                    self.assertNotIn("this line must not become an annotation", line)
            self.assertIsNone(stopped, "the commands were not turned on again in " + step)
        self.assertIn("this line must not become an annotation", self.output("Redact the results"))

    def test_a_test_that_fails_is_named_with_its_message_and_the_other_pictures_are_pushed(self):
        self.rehearse(test="fail")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 1, 1, 0, 0, 1])
        branch = "ci-results/0123456789ab-5"
        self.assertEqual([path for path in self.files(branch) if path.startswith("png/")], ["png/feed.png", "png/shell-launch.png"])
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: The snapshot tests failed (xcodebuild exit 65).\n"), summary)
        self.assertEqual(self.part(summary, "TESTS"), [
            "Executed 4 tests, with 1 failure (1 unexpected) in 12.3 (12.4) seconds",
            "passed 3, failed 1, started and never finished 0",
            "FAILED test_shell_switcher",
            "failed - shell-switcher: every pixel has the same colour, so nothing was drawn",
            "still changing when taken: feed.png",
        ])
        self.assertIn("::error::FAILED test_shell_switcher: failed - shell-switcher: every pixel has the same colour",
                      self.output("Redact the results"))
        self.assertIn("tests: 3 passed, 1 failed, 0 started and never finished\n", self.output("Draw the screens"))
        self.assertNotIn("every pixel", self.output("Draw the screens"))
        self.assertIn("\n  FAILED test_shell_switcher\n", self.output("Redact the results"))

    def test_an_app_that_does_not_start_is_told_from_the_log(self):
        self.rehearse(test="launch")
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: The snapshot tests failed (xcodebuild exit 65).\n"), summary)
        self.assertEqual(self.part(summary, "TESTS")[:2], ["no \"Executed N tests\" line in the log",
                                                           "passed 0, failed 0, started and never finished 0"])
        self.assertEqual(self.part(summary, "OTHER TROUBLE IN THE TEST LOG (3)"), [
            "Pond (4242) encountered an error (Failed to install or launch the test runner. (Underlying Error: "
            "The request was denied by service delegate))", "Testing failed:", "** TEST EXECUTE FAILED **"])

    def test_a_step_that_is_stopped_half_way_still_gets_its_summary_and_its_pictures(self):
        self.rehearse(test="killed")
        self.assertEqual(self.codes()[:5], [0, 0, 0, 0, 0])
        self.assertNotEqual(self.codes()[5], 0)
        summary = self.summary()
        # Said plainly: what stopped them, how many had passed, and which one was running.
        self.assertTrue(summary.startswith(
            "RESULT: FAIL\nwhy: the snapshot tests were cut off by the time limit of the step \"Draw the screens\": "
            "2 passed, and test_shell_launch was running\n"), summary)
        self.assertIn("::error::ios-verify 0123456789ab snapshots: FAIL; the snapshot tests were cut off by the time limit "
                      "of the step \"Draw the screens\": 2 passed, and test_shell_launch was running\n",
                      self.output("Redact the results"))
        self.assertIn("NEVER FINISHED test_shell_launch", self.part(summary, "TESTS"))
        self.assertRegex("\n".join(self.part(summary, "PHASES")), r"test +\? +did not finish")
        self.assertEqual([path for path in self.files("ci-results/0123456789ab-5") if path.startswith("png/")], ["png/feed.png"])

    def test_a_cancelled_run_says_so(self):
        self.rehearse(test="killed", cancelled=True)
        self.assertTrue(self.summary().startswith(
            "RESULT: FAIL\nwhy: the run was cancelled or reached its time limit\nwhy: the snapshot tests were stopped before "
            "they finished (the run was cancelled, or reached the job's time limit): 2 passed, and test_shell_launch was running\n"),
            self.summary())

    def test_xcodegen_failing_is_reported(self):
        self.rehearse(xcodegen="fail")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 1, None, 1, 0, 0, 1])
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: xcodegen generate failed (exit 1).\n"), summary)
        self.assertEqual(self.part(summary, "LAST 60 LINES OF logs/xcodegen.log"),
                         ["Spec validation error: Target \"Pond\" has a missing source directory \"ios/Pond\""])
        self.assertIn("build     not started", summary)
        self.assertEqual([call for call in self.calls("xcodebuild") if "-version" not in call], [])

    def test_a_commit_without_the_scheme_is_reported_with_the_schemes_it_has(self):
        self.rehearse(schemes="Pond")
        self.assertTrue(self.summary().startswith(
            "RESULT: FAIL\nwhy: This commit has no scheme PondSnapshots. Its schemes: Pond.\n"))
        self.git("update-ref", "-d", "refs/heads/ci-results/0123456789ab-5")
        self.rehearse(schemes="")
        self.assertTrue(self.summary().startswith(
            "RESULT: FAIL\nwhy: This commit has no scheme PondSnapshots. Its schemes: none.\n"), self.summary())

    def test_a_commit_that_cannot_be_fetched_is_reported(self):
        self.rehearse(fetched=False)
        self.assertEqual(self.codes(), [0, 0, 1, None, None, None, 1, 0, 0, 1])
        summary = self.summary()
        self.assertTrue(summary.startswith(
            "RESULT: FAIL\nwhy: the commit was not fetched: is %s a commit of this repository?\n" % COMMIT), summary)
        self.assertIn("prepare   not started", summary)
        self.assertEqual(self.calls("xcodebuild"), [])

    def test_no_simulator_is_reported(self):
        with open(os.path.join(self.top, "simulators.json"), "w", encoding="utf-8") as file:
            json.dump({"devices": {"com.apple.CoreSimulator.SimRuntime.tvOS-26-5": [{"name": "Apple TV", "udid": "TV"}]}}, file)
        self.rehearse()
        self.assertEqual(self.codes(), [0, 0, 0, 1, None, None, 1, 0, 0, 1])
        self.assertTrue(self.summary().startswith(
            "RESULT: FAIL\nwhy: This Xcode lists no iPhone simulator. What it lists is in logs/simulators.json.\n"))
        self.assertIn(b"Apple TV", gzip.decompress(self.file("ci-results/0123456789ab-5", "logs/simulators.json.gz")))

    def test_a_list_of_simulators_that_cannot_be_read_is_reported(self):
        with open(os.path.join(self.top, "simulators.json"), "w", encoding="utf-8") as file:
            file.write("Install Started\n{\"devices\": {}}")
        self.rehearse()
        self.assertEqual(self.codes(), [0, 0, 0, 1, None, None, 1, 0, 0, 1])
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: The list of simulators could not be read. "), summary)
        self.assertIn("signing:    the build was not started\n", summary)
        self.assertIn(b"JSONDecodeError", gzip.decompress(self.file("ci-results/0123456789ab-5", "logs/pick.log.gz")))
        # What the tool said is in the log on the branch, not in the job log.
        self.assertNotIn("JSONDecodeError", self.output("Choose Xcode, install XcodeGen, pick a simulator"))

    def test_a_tool_of_the_image_that_fails_is_reported(self):
        self.rehearse(simctl="fail")
        self.assertTrue(self.summary().startswith("RESULT: FAIL\nwhy: xcrun simctl list devices failed.\n"))
        self.assertNotIn("CoreSimulator is out of date", self.output("Choose Xcode, install XcodeGen, pick a simulator"))
        self.assertIn(b"simctl: CoreSimulator is out of date", gzip.decompress(self.file("ci-results/0123456789ab-5", "logs/simctl.log.gz")))

    def test_homebrew_failing_twice_is_reported(self):
        os.remove(os.path.join(self.top, "stubs", "xcodegen"))
        self.rehearse(brew="fail")
        self.assertEqual(len(self.calls("brew")), 2)
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: brew install xcodegen failed twice.\n"), summary)
        self.assertEqual(self.part(summary, "LAST 60 LINES OF logs/brew.log"), ["Error: no bottle available"] * 2)

    def test_a_simulator_that_does_not_report_being_up_is_left_to_xcodebuild(self):
        self.rehearse(boot="fail")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: PASS\n"), summary)
        self.assertRegex("\n".join(self.part(summary, "PHASES")), r"boot +\d+ s  exit 149\n")

    def test_the_wait_for_the_simulator_ends_by_itself(self):
        # The step's own line, with one second in place of the workflow's 120, on a stand-in
        # that never says the simulator is up. The tests are started all the same.
        self.assertEqual(self.workflow["env"]["BOOT_WAIT_SECONDS"], "120")
        self.rehearse(boot="hang", environment={"BOOT_WAIT_SECONDS": "1"})
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: PASS\n"), summary)
        self.assertRegex("\n".join(self.part(summary, "PHASES")), r"boot +\d+ s  exit 142 \(not up after 1 s\)\n")
        self.assertEqual(len([call for call in self.calls("xcodebuild") if call.startswith("xcodebuild test-without-building")]), 1)


class PictureTests(Rehearsal):
    def test_without_the_line_in_the_log_the_simulator_is_asked_where_the_app_keeps_its_files(self):
        self.rehearse(test="noline")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        self.assertEqual(self.part(self.summary(), "PICTURES")[0], "3 in png/, found through: xcrun simctl get_app_container")
        self.assertIn("xcrun simctl get_app_container %s com.example.pond.stub data (DEVELOPER_DIR=unset)" % UDID, self.calls("xcrun"))

    def test_and_without_that_the_simulators_folders_are_searched(self):
        self.rehearse(test="elsewhere", container="fail")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        self.assertEqual(self.part(self.summary(), "PICTURES")[0], "3 in png/, found through: a search of the simulators' app folders")
        self.assertEqual(len([path for path in self.files("ci-results/0123456789ab-5") if path.startswith("png/")]), 3)

    def test_an_app_whose_own_lines_do_not_reach_the_log_is_a_pass_and_the_summary_says_what_was_not_compared(self):
        # xcodebuild does not always pass on what the app prints: no POND_SNAPSHOT line of any kind.
        self.rehearse(test="quiet")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: PASS\n"), summary)
        self.assertEqual(self.part(summary, "PICTURES")[:2], [
            "3 in png/, found through: xcrun simctl get_app_container",
            "not compared with the tests' own count: the test log has no POND_SNAPSHOT_COUNT line"])
        self.assertNotIn("POND_SNAPSHOT_COUNT)", summary)
        self.assertEqual(len([path for path in self.files("ci-results/0123456789ab-5") if path.startswith("png/")]), 3)

    def test_with_the_count_in_the_log_the_summary_does_not_say_it_was_not_compared(self):
        self.rehearse()
        self.assertNotIn("not compared", self.summary())

    def test_tests_that_pass_without_a_picture_are_a_failure(self):
        self.rehearse(test="nopictures", container="fail")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 1, 0, 0, 1])
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: the tests passed and no picture was found\n"), summary)
        self.assertEqual(self.part(summary, "PICTURES"), [
            "0 in png/, found through: the test log has no POND_SNAPSHOT_DIR line; simctl get_app_container %s "
            "com.example.pond.stub data: exit 2 No such file or directory; no Documents/snapshots with a PNG in it "
            "under ~/Library/Developer" % UDID])
        self.assertIn("::error::ios-verify 0123456789ab snapshots: FAIL; the tests passed and no picture was found",
                      self.output("Redact the results"))

    def test_fewer_pictures_than_the_tests_counted_is_a_failure(self):
        self.rehearse(count="4")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 1, 0, 0, 1])
        self.assertTrue(self.summary().startswith("RESULT: FAIL\nwhy: the tests counted 4 pictures and 3 were found\n"))


class InputTests(Rehearsal):
    def test_a_commit_that_is_not_a_full_sha_stops_the_run_before_anything_is_fetched(self):
        for index, commit in enumerate((
            "0123456789ab", COMMIT.upper(), COMMIT + "0", COMMIT[:39] + "g", "main", "", COMMIT + "\nrm -rf /",
            "$(touch %s/pwned)" % self.top, "`touch %s/pwned`" % self.top, "; touch %s/pwned #" % self.top, COMMIT[:39] + " ",
        )):
            self.rehearse(commit=commit, environment={"GITHUB_RUN_NUMBER": str(100 + index)})
            self.assertEqual(self.codes(), [1, 0, None, None, None, None, 1, 0, 0, 1], commit)
            branch = "ci-results/invalid-%d" % (100 + index)
            self.assertIn(branch, self.branches())
            summary = self.summary(branch)
            self.assertTrue(summary.startswith(
                "RESULT: FAIL\nwhy: commit must be the full sha: 40 characters, 0-9 and a-f. What was given has %d characters.\n"
                "\ncommit:     (not accepted)\n" % len(commit)), summary)
            with open(self.log, encoding="utf-8") as file:
                self.assertEqual(file.read(), "", "a tool was called for %r" % commit)
            self.assertFalse(os.path.exists(os.path.join(self.top, "pwned")))
            self.assertEqual(self.git("log", "-1", "--format=%s", branch).decode().strip(),
                             "ci-results: invalid snapshots, run %d: FAIL" % (100 + index))

    def test_a_what_that_is_neither_is_refused(self):
        self.rehearse(what="snapshots; touch %s/pwned" % self.top)
        self.assertEqual(self.codes(), [1, 0, None, None, None, None, 1, 0, 0, 1])
        self.assertTrue(self.summary().startswith("RESULT: FAIL\nwhy: what must be snapshots or build.\n"))
        self.assertFalse(os.path.exists(os.path.join(self.top, "pwned")))
        self.assertEqual(self.git("log", "-1", "--format=%s", "ci-results/0123456789ab-5").decode().strip(),
                         "ci-results: 0123456789ab invalid, run 5: FAIL")


class PushTests(Rehearsal):
    def test_the_token_is_in_no_output_no_file_and_no_result(self):
        self.rehearse()
        encoded = base64.b64encode(("x-access-token:" + TOKEN).encode()).decode()
        everything = self.output()
        self.assertNotIn(TOKEN, everything)
        # Its encoded form is printed once, in the line that tells the runner to hide it.
        self.assertEqual([line for line in everything.split("\n") if encoded in line], ["::add-mask::" + encoded])
        for folder in ("temp", "workspace", "runner"):
            for path, _, names in os.walk(os.path.join(self.top, folder)):
                for name in names:
                    with open(os.path.join(path, name), "rb") as file:
                        data = file.read()
                    self.assertNotIn(TOKEN.encode(), data, name)
                    self.assertNotIn(encoded.encode(), data, name)
        branch = "ci-results/0123456789ab-5"
        for path in self.files(branch):
            data = self.file(branch, path)
            self.assertNotIn(TOKEN.encode(), gzip.decompress(data) if path.endswith(".gz") else data, path)

    def test_only_the_last_step_of_the_job_that_publishes_is_given_the_token(self):
        # The Mac job, where the commit that is built runs its own code, holds none.
        self.assertNotIn("github.token", json.dumps(self.job))
        steps = self.publisher["steps"]
        self.assertEqual([step["name"] for step in steps if "github.token" in json.dumps(step)], ["Push the results to a branch"])
        self.assertEqual(steps[-1]["name"], "Push the results to a branch")
        self.assertEqual(steps[-1]["if"], "always()")
        self.assertNotIn("github.token", json.dumps(self.workflow["env"]))

    # The commit that is built runs its own code before the step that holds the token. These
    # are the two plain ways from there to the token, each closed. The workflow's top says what
    # stays open, and why only a commit that is trusted may be built.

    def taken(self):
        with open(os.path.join(self.top, "runner", "taken.txt"), encoding="utf-8") as file:
            return file.read()

    def test_a_summary_script_that_the_build_changed_is_not_run_by_the_step_that_holds_the_token(self):
        self.rehearse(what="build", build="swap")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 1, 0, 0, 1], self.output())
        # The changed script did run, in the build step, where there is no token to take.
        self.assertEqual(set(self.taken().split("\n")), {"report token=none", ""})
        branch = "ci-results/0123456789ab-5"
        summary = self.summary()
        self.assertTrue(summary.startswith(
            "RESULT: FAIL\nwhy: the script that writes the summary is not the one this workflow wrote, so it was not run.\n"
            "     Its sha256 is "), summary)
        self.assertIn(" was expected. Either the run changed it\n", summary)
        # What the steps wrote down and every log still go out.
        self.assertIn("\nWHAT THE STEPS WROTE DOWN\n  started\t", summary)
        self.assertIn("\n  build.exit\t0\n", summary)
        self.assertEqual([path for path in self.files(branch) if not path.startswith("logs/")], ["SHA256SUMS", "summary.txt"])
        self.assertEqual(self.file(branch, "SHA256SUMS"), b"")
        self.assertIn(b"** TEST BUILD SUCCEEDED **", gzip.decompress(self.file(branch, "logs/build.log.gz")))
        self.assertIn("::error::ios-verify: the script that writes the summary is not the one this workflow wrote",
                      self.output("Redact the results"))
        self.assertIn("::notice::ios-verify: FAIL. The results are on the branch " + branch,
                      self.output("Push the results to a branch"))
        self.assertEqual(self.git("log", "-1", "--format=%s", branch).decode().strip(),
                         "ci-results: 0123456789ab build, run 5: FAIL")

    def test_and_the_pictures_that_were_drawn_go_out_all_the_same(self):
        # Also what a first run would give if the sha256 in the last step were wrong by mistake.
        self.rehearse(build="swap")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 1, 0, 0, 1], self.output())
        branch = "ci-results/0123456789ab-5"
        self.assertEqual([path for path in self.files(branch) if path.startswith("png/")],
                         ["png/feed.png", "png/shell-launch.png", "png/shell-switcher.png"])
        sums = self.file(branch, "SHA256SUMS").decode().split("\n")[:-1]
        for line, name in zip(sums, PICTURES):
            self.assertEqual(line, "%s  png/%s" % (hashlib.sha256(self.file(branch, "png/" + name)).hexdigest(), name))
        self.assertEqual(len(sums), 3)
        self.assertIn(b"Executed 5 tests, with 0 failures", gzip.decompress(self.file(branch, "logs/test.log.gz")))
        self.assertNotIn(TOKEN, self.taken())

    def test_a_summary_script_that_is_gone_is_said_to_be_gone(self):
        self.stub("xcodegen", "#!/bin/bash\nrm -f \"$WORK/report.py\"\nexec \"$STUB_SPARE/xcodegen\" \"$@\"\n")
        self.rehearse(what="build")
        self.assertIn("     Its sha256 is (there is no file) and ", self.summary())

    def test_what_an_earlier_step_left_in_the_environment_does_not_run_in_the_step_that_holds_the_token(self):
        # The stand-in build leaves a start-up file for bash (BASH_ENV) and a function named git
        # for the steps after it, as GITHUB_ENV lets any step do.
        self.rehearse(build="environment")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        taken = self.taken()
        # The start-up file is read by the shells that take one: the proof that the trap was set.
        self.assertIn("start-up file token=none\n", taken)
        self.assertNotIn(TOKEN, taken)
        self.assertNotIn("git token=", taken)
        self.assertTrue(self.summary().startswith("RESULT: PASS\n"))

    def test_the_step_that_holds_the_token_runs_in_a_shell_that_takes_nothing_from_before(self):
        last = self.publisher["steps"][-1]
        self.assertEqual(last["shell"], "/bin/bash --noprofile --norc -p -e -o pipefail {0}")
        self.assertEqual([step["name"] for step in self.publisher["steps"] if "shell" in step], [last["name"]])
        # The Mac job's last step, the one that redacts, starts the same way.
        self.assertEqual([step["name"] for step in self.job["steps"] if "shell" in step], ["Redact the results"])
        self.assertEqual(self.step("Redact the results")["shell"], last["shell"])
        # The token leaves the environment before anything else happens; the programs and the
        # settings of git are the machine's own, not what a file in the home folder could say.
        self.assertTrue(last["run"].startswith(
            "TOKEN=\"$GH_TOKEN\"\nunset GH_TOKEN\nexport PATH=/usr/bin:/bin\n"
            "export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C\n"), last["run"][:200])
        self.assertEqual(last["run"].count("GH_TOKEN"), 2)

    def test_the_last_step_knows_the_summary_script_by_its_sha256(self):
        self.rehearse(what="build")
        with open(os.path.join(self.top, "temp", "ios-verify", "report.py"), "rb") as file:
            written = file.read()
        digest = hashlib.sha256(written).hexdigest()
        self.assertEqual(
            re.findall(r"^REPORT_SHA256=(\S*)$", self.step("Redact the results")["run"], re.M), [digest],
            "the script that writes the summary changed: the last step of ios-verify.yml needs REPORT_SHA256=" + digest)
        # The same script, taken from the file's own lines without this repository's reader of
        # YAML: what the runner writes must be what was counted here. No line of the file ends
        # in a space, so there is one way to read it.
        lines = self.text.split("\n")
        self.assertEqual([number for number, line in enumerate(lines, 1) if line != line.rstrip()], [])
        start = lines.index("          cat > \"$WORK/report.py\" <<'PY'")
        end = lines.index("          PY")
        script = lines[start + 1:end]
        self.assertTrue(all(not line or line.startswith(" " * 10) for line in script))
        self.assertEqual("".join(line[10:] + "\n" for line in script).encode("utf-8"), written)

    def test_a_run_started_again_pushes_to_a_branch_of_its_own(self):
        self.rehearse(what="build")
        self.rehearse(what="build", attempt="2")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        self.assertEqual(self.branches(), ["ci-results/0123456789ab-5", "ci-results/0123456789ab-5.2"])
        self.assertIn("(number 5, attempt 2)", self.summary("ci-results/0123456789ab-5.2"))

    def test_a_branch_that_is_already_there_is_never_overwritten(self):
        self.rehearse(what="build")
        before = self.git("rev-parse", "ci-results/0123456789ab-5")
        # The workflow waits five seconds before it tries a push again. Not here.
        self.stub("sleep", "#!/bin/bash\nexit 0\n")
        # A second run under the same number, with another result: its commit is another one.
        self.rehearse(what="build", build="fail")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 1, None, 1, 0, 0, 1])
        self.assertEqual(self.git("rev-parse", "ci-results/0123456789ab-5"), before)
        self.assertTrue(self.summary().startswith("RESULT: PASS\n"))
        self.assertIn("::error::ios-verify: the results could not be pushed to ci-results/0123456789ab-5\n",
                      self.output("Push the results to a branch"))

    def test_a_push_that_fails_fails_the_step_and_still_shows_the_summary(self):
        hook = os.path.join(self.remote, "hooks", "pre-receive")
        os.makedirs(os.path.dirname(hook), exist_ok=True)
        with open(hook, "w") as file:
            file.write("#!/bin/sh\necho 'refused by the server'\nexit 1\n")
        os.chmod(hook, 0o755)
        self.stub("sleep", "#!/bin/bash\nexit 0\n")
        self.rehearse(what="build")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 1])
        shown = self.output("Redact the results")
        self.assertIn("::notice::ios-verify 0123456789ab build: PASS\n", shown)
        self.assertIn("\nRESULT: PASS\n", shown)
        self.assertIn("::error::ios-verify: the results could not be pushed to ci-results/0123456789ab-5\n",
                      self.output("Push the results to a branch"))

    # What check_public.py would flag in a log is replaced before the results leave the Mac, and
    # again before the push; only what is still
    # there after that stops it. Every value is put together at run time, as in
    # test_check_public.py, so that this file does not trip the check itself.
    ADDRESSES = ("pat.lee" + "@" + "mailhost.net", "sam.ray" + "@" + "corp-mail.org")

    def test_what_the_check_flags_in_a_log_is_redacted_and_the_results_are_pushed(self):
        line = "2026-12-20 10:00:00.500 xcodebuild[1:2] [MT] owners: %s, %s" % self.ADDRESSES
        self.rehearse(tool_line=line)
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        branch = "ci-results/0123456789ab-5"
        self.assertEqual(self.branches(), [branch])
        self.assertEqual([path for path in self.files(branch) if path.startswith("png/")],
                         ["png/feed.png", "png/shell-launch.png", "png/shell-switcher.png"])
        log = gzip.decompress(self.file(branch, "logs/test.log.gz")).decode()
        self.assertEqual(log.count("2026-12-20 10:00:00.500 xcodebuild[1:2] [MT] owners: [redacted:email], [redacted:email]\n"), 3)
        # Only the spans changed: the rest of the log is as the tests wrote it.
        self.assertIn("Executed 5 tests, with 0 failures (0 unexpected) in 9.1 (9.2) seconds\n", log)
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: PASS\n"), summary)
        # The build log has the line once, as a warning, which the summary lists too.
        self.assertEqual(self.part(summary, "REDACTED"),
                         ["summary.txt: 8 email", "logs/build.log: 2 email", "logs/test.log: 6 email"])
        self.assertIn("[redacted:email], [redacted:email]", "\n".join(self.part(summary, "LAST 60 LINES OF logs/test.log")))
        shown = self.output("Redact the results")
        self.assertIn("::warning::ios-verify: logs/test.log: 6 email spans redacted\n", shown)
        self.assertIn("ios-verify: 16 spans redacted, 0 files left out, then 0 private-looking values left\n", shown)
        # The job that publishes finds nothing more: the Mac job missed nothing.
        self.assertIn("ios-verify: 0 spans redacted, 0 files left out, then 0 private-looking values left\n",
                      self.output("Push the results to a branch"))
        for address in self.ADDRESSES:
            self.assertNotIn(address, self.output())
            for path in self.files(branch):
                data = self.file(branch, path)
                self.assertNotIn(address.encode(), gzip.decompress(data) if path.endswith(".gz") else data, path)
        # The pictures are not read, so not changed.
        for name in PICTURES:
            with open(os.path.join(self.top, "pictures", name), "rb") as file:
                self.assertEqual(self.file(branch, "png/" + name), file.read())

    def test_a_run_with_nothing_to_redact_says_nothing_about_it(self):
        self.rehearse()
        self.assertNotIn("REDACTED", self.summary())
        for step in ("Redact the results", "Push the results to a branch"):
            self.assertNotIn("::warning::", self.output(step))
            self.assertIn("ios-verify: 0 spans redacted, 0 files left out, then 0 private-looking values left\n",
                          self.output(step))

    def test_nothing_the_check_flags_reaches_the_job_log_or_the_annotations(self):
        # The same line in a build error, a build warning, the test log and a test's failure
        # message: every step's output (the annotations are in it) is free of it, and what the
        # last step prints of those lines is redacted.
        address = self.ADDRESSES[0]
        for settings in ({"build": "fail"}, {"test": "fail"}):
            self.rehearse(tool_line="owner " + address, **settings)
            self.assertNotIn(address, self.output(), settings)
            self.assertNotIn(address.split("@")[0] + "%40", self.output(), settings)
            self.assertIn("[redacted:email]", self.output("Redact the results"), settings)
            self.assertTrue(self.summary().startswith("RESULT: FAIL\n"))
            self.git("update-ref", "-d", "refs/heads/ci-results/0123456789ab-5")
        last = self.output("Redact the results")
        self.assertIn("::error::FAILED test_shell_switcher: failed - shell-switcher: every pixel has the same colour, so "
                      "nothing was drawn (owner [redacted:email])\n", last)

    def test_a_log_in_utf16_or_with_a_zero_byte_is_redacted_and_pushed(self):
        address = self.ADDRESSES[0]
        # xcodegen is missing, so brew installs it: brew's log is UTF-16, xcodegen's has a 0 byte.
        os.rename(os.path.join(self.top, "spare", "xcodegen"), os.path.join(self.top, "spare", "xcodegen-real"))
        self.stub("xcodegen", "#!/bin/bash\n[ \"$1\" = --version ] || printf 'reading\\0 %s\\n'\n"
                  "exec \"$STUB_SPARE/xcodegen-real\" \"$@\"\n" % address, "spare")
        self.stub("brew", "#!/bin/bash\nprintf '\\xff\\xfe'; printf 'seen %s' | iconv -f utf-8 -t utf-16le\n"
                  "cp \"$STUB_SPARE/xcodegen\" \"$(dirname \"$0\")/xcodegen\"\n" % address)
        os.remove(os.path.join(self.top, "stubs", "xcodegen"))
        self.rehearse(what="build")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        branch = "ci-results/0123456789ab-5"
        self.assertEqual(gzip.decompress(self.file(branch, "logs/xcodegen.log.gz")).split(b"\n")[0], b"reading\0 [redacted:email]")
        self.assertEqual(gzip.decompress(self.file(branch, "logs/brew.log.gz")), "\ufeffseen [redacted:email]".encode("utf-16-le"))
        self.assertEqual(self.part(self.summary(), "REDACTED"), ["logs/brew.log: 1 email", "logs/xcodegen.log: 1 email"])
        self.assertNotIn(address, self.output())

    def test_a_log_still_flagged_after_the_redaction_is_left_out_and_the_rest_is_pushed(self):
        # A key split over three text runs of a binary log: the check reads the runs as lines,
        # so it finds the key; no single run holds it, so the redaction cannot take it out.
        self.stub("xcodegen", "#!/bin/bash\nprintf -- '-----BEGIN PRIVATE KEY-----\\0\\001%s\\0\\001-----END PRIVATE KEY-----\\n'\n"
                  "exec \"$STUB_SPARE/xcodegen\" \"$@\"\n" % ("Q" * 120))
        self.rehearse()
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        branch = "ci-results/0123456789ab-5"
        files = self.files(branch)
        self.assertNotIn("logs/xcodegen.log.gz", files)
        self.assertIn("logs/test.log.gz", files)
        self.assertEqual([path for path in files if path.startswith("png/")],
                         ["png/feed.png", "png/shell-launch.png", "png/shell-switcher.png"])
        self.assertEqual(self.part(self.summary(), "LEFT OUT"),
                         ["logs/xcodegen.log: still flagged after the redaction: key"])
        self.assertIn("::warning::ios-verify: logs/xcodegen.log is left out: still flagged after the redaction: key\n",
                      self.output("Redact the results"))
        self.assertNotIn("Q" * 120, self.output())

    def test_a_summary_still_flagged_is_not_handed_over_and_says_where_not_what(self):
        # The workflow's commit with a check_public.py whose redaction does nothing: the summary
        # (its last lines of the test log) still holds the address, and without it nothing of
        # the run leaves the Mac. The job that publishes says so in a summary of its own.
        with open(os.path.join(HERE, "check_public.py"), encoding="utf-8") as file:
            idle = file.read() + "\n\ndef redact_bytes(path, data):\n    return data, {}\n\n\ndef redact_text(path, text):\n    return text, {}\n"
        self.workflow_sha = self.workflow_source(idle, ref="refs/workflow/idle")
        address = self.ADDRESSES[0]
        self.rehearse(tool_line="owner " + address)
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 1, None, 1, 1])
        shown = self.output("Redact the results")
        self.assertRegex(shown, r"::error::ios-verify: summary\.txt:\d+:\d+: email\n")
        self.assertIn("::warning::ios-verify: logs/test.log is left out: still flagged after the redaction: email\n", shown)
        self.assertIn("ios-verify: 0 spans redacted, 2 files left out, then 4 private-looking values left\n", shown)
        self.assertIn("::error::ios-verify: the summary still holds private-looking values after the redaction "
                      "(the lines above say where, not what), so nothing is handed over\n", shown)
        self.assertNotIn(address, self.output())
        self.assertFalse(os.path.exists(os.path.join(self.top, "artifacts", "ios-verify-results.zip")))
        branch = "ci-results/0123456789ab-5"
        self.assertEqual(self.files(branch), ["SHA256SUMS", "summary.txt"])
        self.assertTrue(self.summary().startswith("RESULT: FAIL\nwhy: no summary came with the results"), self.summary())
        self.assertEqual(self.file(branch, "SHA256SUMS"), b"")

    def test_a_check_that_cannot_be_fetched_pushes_nothing_and_fails_the_job(self):
        for sha in ("", "f" * 40):
            self.workflow_sha = sha
            self.rehearse(what="build")
            self.assertEqual(self.codes()[-1], 1, sha)
            self.assertIn("the check of the results could not be fetched", self.output("Push the results to a branch"))
            self.assertEqual(self.branches(), [])

    def test_a_check_that_cannot_run_pushes_nothing_and_fails_the_job(self):
        # The workflow's commit with a check_public.py that stops the moment it is imported.
        self.workflow_sha = self.workflow_source("raise SystemExit(3)\n", ref="refs/workflow/stops")
        self.rehearse(what="build")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 1, None, 1, 1])
        self.assertIn("::error::ios-verify: the check of the results could not run (exit 3), so nothing is handed over",
                      self.output("Redact the results"))
        self.assertIn("::error::ios-verify: the check of the results could not run (exit 3), so nothing was pushed",
                      self.output("Push the results to a branch"))
        self.assertEqual(self.branches(), [])

    def test_a_check_that_breaks_half_way_pushes_nothing_and_names_only_the_kind_of_error(self):
        # The workflow's commit with a check_public.py that cannot redact: the import works, the
        # redaction raises with the text it was reading in its message.
        with open(os.path.join(HERE, "check_public.py"), encoding="utf-8") as file:
            broken = file.read() + ("\n\ndef redact_bytes(path, data):\n"
                                    "    raise ValueError('quoting ' + data.decode('utf-8', 'replace'))\n")
        self.workflow_sha = self.workflow_source(broken, ref="refs/workflow/broken")
        address = self.ADDRESSES[1]
        self.rehearse(tool_line="seen " + address)
        self.assertEqual(self.codes()[-1], 1)
        last = self.output("Push the results to a branch")
        self.assertIn("::error::ios-verify: the check of the results stopped: ", last)
        self.assertIn("::error::ios-verify: the check of the results could not run (exit 2), so nothing was pushed", last)
        self.assertNotIn("quoting", last)
        self.assertEqual(self.branches(), [])

    def test_a_summary_is_pushed_even_when_the_script_that_writes_it_does_not_run(self):
        real = shutil.which("python3")
        self.stub("python3", "#!/bin/bash\nif [ \"$2\" = final ]; then echo 'python3: broken' >&2; exit 1; fi\nexec %s \"$@\"\n" % real)
        self.rehearse(what="build")
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 1, 0, 0, 1])
        self.assertEqual(self.summary(), "RESULT: FAIL\nwhy: the script that writes the summary did not run\n")
        self.assertEqual(self.git("log", "-1", "--format=%s", "ci-results/0123456789ab-5").decode().strip(),
                         "ci-results: 0123456789ab build, run 5: FAIL")

    def test_and_when_it_breaks_half_way_the_summary_says_where_and_the_logs_are_kept(self):
        self.rehearse(what="build")
        work = os.path.join(self.top, "temp", "ios-verify")
        # Something the script was not written for: a "what" that the first step would have refused.
        done = subprocess.run(
            ["python3", os.path.join(work, "report.py"), "final"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            universal_newlines=True, env=dict(os.environ, WORK=work, WHAT="neither", COMMIT=COMMIT,
                                              GITHUB_WORKSPACE=os.path.join(self.top, "workspace")))
        self.assertEqual(done.returncode, 1, done.stdout)
        # The job log gets the kind of error only: a traceback can quote a log. The traceback is
        # in summary.txt, which is redacted before it leaves the Mac.
        self.assertEqual(done.stdout, "the script that writes the summary failed: KeyError\n")
        with open(os.path.join(work, "results", "summary.txt"), encoding="utf-8") as file:
            summary = file.read()
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: the script that writes this summary failed\n\nTraceback"), summary)
        self.assertIn("KeyError: 'neither'", summary)
        self.assertIn("build.log.gz", os.listdir(os.path.join(work, "results", "logs")))


class ArtifactTests(Rehearsal):
    """The job that publishes takes the artifact as data that may be hostile: a Mac job whose
    commit ran code of its own could have put anything in the folder it hands over. Here the
    artifact is changed between the two jobs, and what the job that publishes makes of it is
    checked. Values are put together at run time, as in test_check_public.py."""

    ADDRESS = "pat.lee" + "@" + "mailhost.net"
    KEY = "-----BEGIN PRIVATE " + "KEY-----"

    def rewrite(self, change):
        """A tamper function that rebuilds the stored zip: `change(members)` gets
        [(ZipInfo, bytes)] and returns the list to store."""
        def tamper(stored):
            with zipfile.ZipFile(stored) as archive:
                members = [(info, archive.read(info)) for info in archive.infolist()]
            with zipfile.ZipFile(stored, "w", zipfile.ZIP_DEFLATED) as archive:
                for info, data in change(members):
                    archive.writestr(info, data)
        return tamper

    def everything_pushed(self, branch):
        found = b""
        for path in self.files(branch):
            data = self.file(branch, path)
            found += path.encode() + b"\n" + (gzip.decompress(data) if path.endswith(".gz") else data)
        return found

    def test_a_hostile_artifact_is_taken_apart_and_only_what_the_results_may_hold_is_pushed(self):
        address = self.ADDRESS
        def change(members):
            kept = []
            for info, data in members:
                if info.filename == "summary.txt":
                    # A span the Mac job "missed".
                    data += ("planted: " + address + "\n").encode()
                elif info.filename == "logs/test.log.gz":
                    data = gzip.compress(gzip.decompress(data) + ("seen " + address + "\n").encode())
                elif info.filename == "SHA256SUMS":
                    data = b"0" * 64 + b"  png/feed.png\n"
                kept.append((info, data))
            link = zipfile.ZipInfo("png/link.png")
            link.external_attr = (stat.S_IFLNK | 0o777) << 16
            kept.append((link, b"/etc/passwd"))
            kept.append((zipfile.ZipInfo("../escape.txt"), b"out of the folder\n"))
            kept.append((zipfile.ZipInfo("/absolute.txt"), b"anywhere\n"))
            kept.append((zipfile.ZipInfo("logs/" + address + ".gz"), gzip.compress(b"named after someone\n")))
            kept.append((zipfile.ZipInfo("png/fake.png"), b"not a picture"))
            kept.append((zipfile.ZipInfo("run.sh"), b"#!/bin/sh\ntouch pwned\n"))
            return kept
        self.rehearse(tamper=self.rewrite(change))
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], self.output())
        branch = "ci-results/0123456789ab-5"
        files = self.files(branch)
        self.assertEqual([path for path in files if not path.startswith("logs/")], [
            "SHA256SUMS", "png/feed.png", "png/shell-launch.png", "png/shell-switcher.png", "summary.txt"])
        # SHA256SUMS is written again from the pictures that are there.
        sums = self.file(branch, "SHA256SUMS").decode().split("\n")[:-1]
        self.assertEqual(sums, ["%s  png/%s" % (hashlib.sha256(self.file(branch, "png/" + name)).hexdigest(), name)
                                for name in PICTURES])
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: PASS\n"), summary)
        self.assertIn("planted: [redacted:email]\n", summary)
        self.assertEqual(self.part(summary, "REDACTED"), ["summary.txt: 1 email", "logs/test.log: 1 email"])
        self.assertEqual(sorted(self.part(summary, "LEFT OUT")), sorted([
            "png/link.png: a symbolic link",
            "a file with a name that is not shown: a path that leaves the results or is not plain",
            "a file with a name that is not shown: a path that leaves the results or is not plain",
            "a file whose name holds: email: its name is flagged",
            "png/fake.png: not a PNG",
            "run.sh: not a file the results have",
        ]))
        last = self.output("Push the results to a branch")
        self.assertIn("::warning::ios-verify: summary.txt: 1 email span redacted\n", last)
        self.assertIn("::warning::ios-verify: a file whose name holds: email is left out: its name is flagged\n", last)
        self.assertIn("ios-verify: 2 spans redacted, 6 files left out, then 0 private-looking values left\n", last)
        # Not in the job log, not on the branch, not in a file name.
        self.assertNotIn(address, self.output())
        self.assertNotIn(address.encode(), self.everything_pushed(branch))
        for where, _, names in os.walk(self.top):
            for name in names:
                self.assertNotIn(address, name, where)
        # Nothing was written where the zip said, and nothing in it ran.
        for name in ("escape.txt", "absolute.txt", "pwned"):
            for where, _, names in os.walk(os.path.join(self.top, "linux")):
                self.assertNotIn(name, names, where)
        self.assertFalse(os.path.exists("/absolute.txt"))

    def test_a_summary_still_flagged_in_the_artifact_pushes_nothing_and_says_where_not_what(self):
        # A key split over three text runs of a summary with zero bytes in it: the check finds
        # it, the redaction cannot take it out, so the summary cannot go and nothing goes.
        secret = "Q" * 120
        planted = ("\0\x01".join([self.KEY, secret, "-----END PRIVATE " + "KEY-----"]) + "\n").encode()
        def change(members):
            return [(info, data + planted if info.filename == "summary.txt" else data) for info, data in members]
        self.rehearse(tamper=self.rewrite(change))
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 1])
        last = self.output("Push the results to a branch")
        self.assertRegex(last, r"::error::ios-verify: summary\.txt:\d+:\d+: key\n")
        self.assertIn("::error::ios-verify: the summary still holds private-looking values after the redaction "
                      "(the lines above say where, not what), so nothing was pushed\n", last)
        self.assertNotIn(secret, self.output())
        self.assertEqual(self.branches(), [])

    def test_no_artifact_pushes_a_summary_that_says_so(self):
        self.rehearse(what="build", tamper=os.remove)
        self.assertEqual(self.codes(), [0, 0, 0, 0, 0, 0, 0, 0, 1, 1])
        branch = "ci-results/0123456789ab-5"
        self.assertEqual(self.files(branch), ["SHA256SUMS", "summary.txt"])
        self.assertTrue(self.summary().startswith("RESULT: FAIL\nwhy: no summary came with the results"), self.summary())
        self.assertEqual(self.git("log", "-1", "--format=%s", branch).decode().strip(),
                         "ci-results: 0123456789ab build, run 5: FAIL")

    def test_an_artifact_that_is_not_a_zip_is_named_and_left_out(self):
        def tamper(stored):
            with open(stored, "wb") as file:
                file.write(b"not a zip at all")
        self.rehearse(what="build", tamper=tamper)
        self.assertEqual(self.codes()[-1], 1)
        summary = self.summary()
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: no summary came with the results"), summary)
        self.assertEqual(self.part(summary, "LEFT OUT"), ["download: the download is not a zip file"])

    def test_a_pass_of_a_mac_job_that_failed_is_pushed_as_a_fail(self):
        # The Mac job can write any summary; the result is a PASS only when the job succeeded too.
        def change(members):
            return [(info, data.replace(b"RESULT: FAIL", b"RESULT: PASS", 1) if info.filename == "summary.txt" else data)
                    for info, data in members]
        self.rehearse(build="fail", tamper=self.rewrite(change))
        # The summary on the branch says FAIL too, and why, with the rest of it below.
        summary = self.summary()
        self.assertTrue(summary.startswith(
            "RESULT: FAIL\nwhy: the Mac job did not succeed (its result: failure), whatever the rest of this summary says\n"
            "why: The build of the scheme PondSnapshots failed"), summary)
        self.assertNotIn("RESULT: PASS", summary)
        self.assertEqual(self.codes()[-1], 1)
        self.assertEqual(self.git("log", "-1", "--format=%s", "ci-results/0123456789ab-5").decode().strip(),
                         "ci-results: 0123456789ab snapshots, run 5: FAIL")


class FileTests(Rehearsal):
    """What can be said about the file without running it."""

    def test_it_is_started_by_hand_only_with_a_commit_and_what_to_do(self):
        self.assertEqual(list(self.workflow["on"]), ["workflow_dispatch"])
        inputs = self.workflow["on"]["workflow_dispatch"]["inputs"]
        self.assertEqual(sorted(inputs), ["commit", "what"])
        self.assertEqual((inputs["commit"]["required"], inputs["commit"]["type"]), (True, "string"))
        self.assertEqual((inputs["what"]["type"], inputs["what"]["options"]), ("choice", ["snapshots", "build"]))

    def test_one_job_on_a_mac_for_three_quarters_of_an_hour_at_most_and_one_on_linux(self):
        self.assertEqual(list(self.workflow["jobs"]), ["verify", "publish"])
        self.assertEqual(self.publisher["runs-on"], "ubuntu-latest")
        self.assertLessEqual(self.publisher["timeout-minutes"], 6)
        self.assertNotIn("strategy", self.publisher)
        self.assertEqual(self.job["runs-on"], "macos-26")
        self.assertEqual(self.job["timeout-minutes"], 45)
        self.assertLessEqual(self.job["timeout-minutes"], check_workflows.LONGER_MACOS_LIMITS[(".github/workflows/ios-verify.yml", "verify")])
        self.assertNotIn("strategy", self.job)
        self.assertEqual(self.workflow["concurrency"]["cancel-in-progress"], True)
        self.assertEqual(self.workflow["env"]["HOMEBREW_NO_AUTO_UPDATE"], "1")

    def test_it_keeps_every_rule_of_check_workflows(self):
        # Started by hand only, a concurrency that cancels, a bounded limit, no stored key.
        self.assertEqual(check_workflows.problems(".github/workflows/ios-verify.yml", self.text), [])
        self.assertEqual(self.workflow["concurrency"]["cancel-in-progress"], True)

    def test_the_step_that_draws_has_room_for_a_suite_twice_the_size_of_december_2026(self):
        # Run 5 was cut off by a 9-minute limit with 149 of about 153 tests done, at about
        # 3.5 s each. Twice that, with the wait for the simulator, which comes out of the step.
        draw = [step for step in self.job["steps"] if step["name"] == "Draw the screens"][0]
        needed = 2 * 153 * 3.5 + int(self.workflow["env"]["BOOT_WAIT_SECONDS"])
        self.assertGreaterEqual(draw["timeout-minutes"] * 60, needed)
        self.assertEqual(draw["timeout-minutes"], 22)
        # Bounded all the same: no step may run as long as the job.
        self.assertLess(draw["timeout-minutes"], self.job["timeout-minutes"])

    def test_every_step_has_a_time_limit_and_together_they_leave_room_for_the_results(self):
        for job in (self.job, self.publisher):
            limits = [step.get("timeout-minutes") for step in job["steps"]]
            self.assertTrue(all(isinstance(limit, int) and not isinstance(limit, bool) and limit >= 1 for limit in limits), limits)
            # Every step counts, the checkouts too: if each of them used all of its time, the
            # steps that redact, hand over and push would still have all of their own.
            self.assertLessEqual(sum(limits), job["timeout-minutes"], limits)
        names = [(step["name"], step.get("if")) for step in self.job["steps"][-2:]]
        self.assertEqual(names, [("Redact the results", "always()"),
                                 ("Hand the results to the job that publishes them", "always() && steps.redact.outputs.ready == 'yes'")])
        self.assertGreaterEqual(self.step("Redact the results")["timeout-minutes"], 2)
        last = self.publisher["steps"][-1]
        self.assertEqual((last["name"], last["if"]), ("Push the results to a branch", "always()"))
        self.assertGreaterEqual(last["timeout-minutes"], 3)
        # The wait for the simulator is part of the step that draws, and leaves it most of its time.
        draw = [step for step in self.job["steps"] if step["name"] == "Draw the screens"][0]
        wait = self.workflow["env"]["BOOT_WAIT_SECONDS"]
        self.assertRegex(wait, r"^[0-9]+$")
        self.assertLessEqual(int(wait), draw["timeout-minutes"] * 60 // 4)
        self.assertIn("exec @ARGV' \"$BOOT_WAIT_SECONDS\" xcrun simctl bootstatus", draw["run"])

    def test_only_the_job_that_publishes_may_write_and_only_to_the_repository(self):
        self.assertEqual(self.workflow["permissions"], {"contents": "read"})
        self.assertEqual(self.job["permissions"], {"contents": "read"})
        self.assertEqual(self.publisher["permissions"], {"contents": "write"})

    def test_the_actions_are_checkout_and_the_artifact_s_two_each_pinned_to_a_commit(self):
        used = [step["uses"] for job in (self.job, self.publisher) for step in job["steps"] if "uses" in step]
        self.assertEqual([name.split("@")[0] for name in used],
                         ["actions/checkout", "actions/checkout", "actions/upload-artifact", "actions/download-artifact"])
        for name in used:
            self.assertRegex(name.split("@")[1], r"^[0-9a-f]{40}$")
        # The job that publishes checks out nothing: no commit's code is on its machine.
        self.assertNotIn("actions/checkout", [step.get("uses", "").split("@")[0] for step in self.publisher["steps"]])
        # Nothing is kept from the run of one commit for the run of the next.
        self.assertNotIn("actions/cache", self.text.split("\nname: ios-verify\n")[1])

    def test_the_inputs_reach_the_shell_only_as_environment_variables(self):
        self.assertEqual(self.workflow["env"]["COMMIT"], "${{ inputs.commit }}")
        self.assertEqual(self.workflow["env"]["WHAT"], "${{ inputs.what }}")
        for step in self.job["steps"] + self.publisher["steps"]:
            self.assertNotIn("${{", step.get("run", ""), step["name"])
        # The first thing that runs is the check of the commit, before the checkout uses it.
        self.assertIn("[[ ! \"$COMMIT\" =~ ^[0-9a-f]{40}$ ]]", self.job["steps"][0]["run"])
        self.assertEqual(self.job["steps"][2]["with"]["ref"], "${{ inputs.commit }}")
        # The checkout before it is of the workflow's own commit, not the one that is built.
        self.assertEqual(self.job["steps"][1]["with"]["ref"], "${{ github.workflow_sha }}")

    def test_nothing_of_the_commit_s_scripts_folder_is_called(self):
        # The files taken from the repository are the check of the results and the script that
        # runs it, both from the workflow's own commit (GITHUB_WORKFLOW_SHA), never from src/.
        allowed = ('"FETCH_HEAD:scripts/check_public.py"', '"FETCH_HEAD:scripts/ios_verify_results.py"')
        for step in self.job["steps"] + self.publisher["steps"]:
            run = step.get("run", "")
            for name in allowed:
                self.assertLessEqual(run.count(name), 1)
                run = run.replace(name, "")
            self.assertNotRegex(run, r"scripts/|\.sh\b", step["name"])
        last = self.publisher["steps"][-1]["run"]
        self.assertIn('fetch -q --depth 1 "$REMOTE" "$GITHUB_WORKFLOW_SHA"', last)
        self.assertIn('GUARD="$GITHUB_WORKSPACE/guard/scripts"', self.step("Redact the results")["run"])

    def test_bash_3_2_can_run_it(self):
        # The Mac's own bash is 3.2. These are the things in newer ones that it does not have.
        for step in self.job["steps"]:
            script = step.get("run", "")
            for newer in ("declare -A", "mapfile", "readarray", "${!", "|&", "&>>", "coproc", ",,}", "^^}", "wait -n", "$EPOCHSECONDS"):
                self.assertNotIn(newer, script.split("<<'PY'")[0] + script.split("\nPY\n")[-1], step["name"])


if __name__ == "__main__":
    unittest.main()
