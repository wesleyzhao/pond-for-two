"""Tests for scripts/check.sh. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

A copy of the script runs in a small tree of its own, with stand-ins for npm and swift that
write down how they were called. What is checked is what the script promises about itself: it
runs every group in order, it goes on after a failure, and a failure is never reported as a pass.
"""

import os
import re
import shutil
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))

STUBS = {
    "npm": r'''#!/bin/bash
echo "npm $* (in $(basename "$PWD"))" >> "$STUB_LOG"
case "$1" in
  ci) [ "${STUB_NPM_CI:-ok}" = ok ] || { echo "npm error network"; exit 1; }; mkdir -p node_modules ;;
  test) echo " Test Files  2 passed (2)"; echo "      Tests  7 passed (7)"; [ "${STUB_NPM_TEST:-ok}" = ok ] || exit 1 ;;
esac
''',
    "swift": r'''#!/bin/bash
echo "swift $*" >> "$STUB_LOG"
echo "Executed 5 tests, with 0 failures (0 unexpected) in 0.1 (0.1) seconds"
[ "${STUB_SWIFT:-ok}" = ok ] || exit 1
''',
}

# What the two scripts the "scripts" group runs directly print on their last line.
CONFORMANCE = "import sys\nprint('docs/conformance/records.json: format ok. 2 scenarios, 5 steps.')\n"
BAD_CONFORMANCE = ("import sys\nprint('scenario a/b: no steps', file=sys.stderr)\n"
                   "sys.exit('docs/conformance/records.json: 1 problem')\n")
SNAPSHOT_SCRIPT_TEST = "echo '3 passed, 0 failed'\n"
BAD_SNAPSHOT_SCRIPT_TEST = "echo 'FAIL good run: copied feed.png'\necho '2 passed, 1 failed'\nexit 1\n"

PASSING_TEST = "import unittest\n\n\nclass T(unittest.TestCase):\n    def test_it(self):\n        pass\n"
FAILING_TEST = "import unittest\n\n\nclass T(unittest.TestCase):\n    def test_it(self):\n        self.fail('on purpose')\n"


class CheckCase(unittest.TestCase):
    def setUp(self):
        self.top = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.top, True)
        self.tree = os.path.join(self.top, "tree")
        self.stubs = os.path.join(self.top, "stubs")
        self.logs = os.path.join(self.top, "logs")
        self.log = os.path.join(self.top, "stub.log")
        os.makedirs(self.stubs)
        for name, text in STUBS.items():
            path = os.path.join(self.stubs, name)
            with open(path, "w") as out:
                out.write(text)
            os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        os.makedirs(os.path.join(self.tree, "scripts", "setup"))
        shutil.copy(os.path.join(HERE, "check.sh"), os.path.join(self.tree, "scripts"))
        self.write("scripts/check_boundaries.py", "print('boundaries: 0 Swift files checked, no violations')\n")
        self.write("scripts/check_public.py", "print('public: clean, 3 files')\n")
        self.write("scripts/test_one.py", PASSING_TEST)
        self.write("scripts/setup/test_two.py", PASSING_TEST)
        self.write("scripts/check_conformance_format.py", CONFORMANCE)
        self.write("scripts/test_snapshots_local.sh", SNAPSHOT_SCRIPT_TEST)
        os.makedirs(os.path.join(self.tree, "backend", "node_modules"))
        os.makedirs(os.path.join(self.tree, "ios", "Packages", "PondKit"))

    def write(self, name, text):
        with open(os.path.join(self.tree, *name.split("/")), "w") as out:
            out.write(text)

    def check(self, *groups, **changes):
        """Runs the script; returns (exit code, the lines it printed, the stand-ins' calls)."""
        env = {name: value for name, value in os.environ.items() if not name.startswith("STUB_")}
        env.update(PATH=self.stubs + os.pathsep + env.get("PATH", ""), STUB_LOG=self.log, CHECK_LOGS=self.logs,
                   PYTHONDONTWRITEBYTECODE="1")
        env.update(changes)
        if os.path.exists(self.log):
            os.unlink(self.log)
        done = subprocess.run(["/bin/bash", os.path.join(self.tree, "scripts", "check.sh")] + list(groups),
                              env=env, cwd=self.top, text=True, timeout=120,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        calls = []
        if os.path.exists(self.log):
            with open(self.log) as source:
                calls = source.read().splitlines()
        return done.returncode, done.stdout.splitlines(), calls


def verdicts(said):
    """[(PASS or FAIL, the check's name)] in the order printed."""
    return [tuple(re.split(r" {2,}", line)[:2]) for line in said if line.startswith(("PASS  ", "FAIL  "))]


class CheckTests(CheckCase):
    def test_everything_runs_in_order_and_passes(self):
        code, said, calls = self.check()
        self.assertEqual(code, 0, said)
        self.assertEqual(verdicts(said), [
            ("PASS", "boundaries"), ("PASS", "public"), ("PASS", "scripts tests"), ("PASS", "setup tests"),
            ("PASS", "conformance format"), ("PASS", "snapshot script"),
            ("PASS", "backend typecheck"), ("PASS", "backend test"), ("PASS", "swift test PondKit")])
        self.assertEqual(said[-1], "All 9 checks passed.")
        self.assertEqual(calls, ["npm run typecheck (in backend)", "npm test (in backend)",
                                 "swift test --package-path ios/Packages/PondKit"])
        # Each line carries the check's own count, and the whole output is kept.
        lines = {name: line for line in said for _, name in verdicts([line])}
        self.assertIn("boundaries: 0 Swift files checked, no violations", lines["boundaries"])
        self.assertIn("public: clean, 3 files", lines["public"])
        self.assertIn("Ran 1 test in", lines["scripts tests"])
        self.assertIn("format ok. 2 scenarios, 5 steps.", lines["conformance format"])
        self.assertIn("3 passed, 0 failed", lines["snapshot script"])
        self.assertIn("Tests  7 passed (7)", lines["backend test"])
        self.assertIn("Executed 5 tests, with 0 failures", lines["swift test PondKit"])
        self.assertIn(self.logs, said[0])
        self.assertEqual(sorted(os.listdir(self.logs)), [
            "backend-test.log", "backend-typecheck.log", "boundaries.log", "conformance-format.log",
            "public.log", "scripts-tests.log", "setup-tests.log", "snapshot-script.log", "swift-test.log"])

    def test_a_failure_is_reported_and_the_rest_still_runs(self):
        self.write("scripts/check_boundaries.py", "import sys\nprint('x.swift:1: bad import')\nprint('boundaries: 1 violation in 1 Swift file')\nsys.exit(1)\n")
        self.write("scripts/setup/test_two.py", FAILING_TEST)
        code, said, calls = self.check()
        self.assertEqual(code, 1)
        self.assertEqual(verdicts(said), [
            ("FAIL", "boundaries"), ("PASS", "public"), ("PASS", "scripts tests"), ("FAIL", "setup tests"),
            ("PASS", "conformance format"), ("PASS", "snapshot script"),
            ("PASS", "backend typecheck"), ("PASS", "backend test"), ("PASS", "swift test PondKit")])
        self.assertEqual(len(calls), 3)
        self.assertEqual(said[-1], "FAILED: boundaries, setup tests. 9 checks ran; the logs are in %s" % self.logs)
        failed = [line for line in said if line.startswith("FAIL")]
        self.assertIn("boundaries: 1 violation in 1 Swift file; see %s" % os.path.join(self.logs, "boundaries.log"), failed[0])
        self.assertIn("FAILED (failures=1); see ", failed[1])
        with open(os.path.join(self.logs, "boundaries.log")) as source:
            self.assertIn("x.swift:1: bad import", source.read())

    def test_each_kind_of_failure_fails_the_run(self):
        for changes, name in (({"STUB_NPM_TEST": "fail"}, "backend test"), ({"STUB_SWIFT": "fail"}, "swift test PondKit")):
            code, said, _ = self.check(**changes)
            self.assertEqual(code, 1, name)
            self.assertEqual([check for verdict, check in verdicts(said) if verdict == "FAIL"], [name])
        self.write("scripts/test_one.py", "raise SyntaxError('does not even load')\n")
        code, said, _ = self.check("scripts")
        self.assertEqual(code, 1)
        self.assertEqual(verdicts(said), [
            ("FAIL", "scripts tests"), ("PASS", "setup tests"), ("PASS", "conformance format"), ("PASS", "snapshot script")])

    def test_private_looking_data_fails_the_public_check(self):
        self.write("scripts/check_public.py",
                   "import sys\nprint('docs/x.md:3:1: home')\nprint('public: 1 private-looking value in 3 files')\nsys.exit(1)\n")
        code, said, calls = self.check("public")
        self.assertEqual((code, verdicts(said), calls), (1, [("FAIL", "public")], []))
        self.assertIn("public: 1 private-looking value in 3 files; see %s" % os.path.join(self.logs, "public.log"), said[1])
        with open(os.path.join(self.logs, "public.log")) as source:
            self.assertIn("docs/x.md:3:1: home", source.read())
        os.unlink(os.path.join(self.tree, "scripts", "check_public.py"))
        code, said, _ = self.check("public")
        self.assertEqual((code, verdicts(said)), (1, [("FAIL", "public")]))
        self.assertTrue(any("there is no scripts/check_public.py" in line for line in said))

    def test_the_conformance_file_and_the_snapshot_script_are_checked(self):
        # Each is run as it is, from the top of the tree, and its own last line is shown.
        self.write("scripts/check_conformance_format.py",
                   "import os\nassert os.path.isdir('scripts'), os.getcwd()\n" + CONFORMANCE)
        self.write("scripts/test_snapshots_local.sh", '[ -d scripts ] || exit 1\n' + SNAPSHOT_SCRIPT_TEST)
        code, said, _ = self.check("scripts")
        self.assertEqual(code, 0, said)
        self.assertEqual([name for _, name in verdicts(said)],
                         ["scripts tests", "setup tests", "conformance format", "snapshot script"])
        self.assertEqual(said[-1], "All 4 checks passed.")

    def test_a_bad_conformance_file_or_a_failing_snapshot_script_fails_the_run(self):
        self.write("scripts/check_conformance_format.py", BAD_CONFORMANCE)
        self.write("scripts/test_snapshots_local.sh", BAD_SNAPSHOT_SCRIPT_TEST)
        code, said, _ = self.check("scripts")
        self.assertEqual(code, 1)
        self.assertEqual(verdicts(said), [
            ("PASS", "scripts tests"), ("PASS", "setup tests"), ("FAIL", "conformance format"), ("FAIL", "snapshot script")])
        failed = [line for line in said if line.startswith("FAIL")]
        self.assertIn("docs/conformance/records.json: 1 problem; see %s" % os.path.join(self.logs, "conformance-format.log"), failed[0])
        self.assertIn("2 passed, 1 failed; see %s" % os.path.join(self.logs, "snapshot-script.log"), failed[1])
        with open(os.path.join(self.logs, "conformance-format.log")) as source:
            self.assertIn("scenario a/b: no steps", source.read())
        with open(os.path.join(self.logs, "snapshot-script.log")) as source:
            self.assertIn("FAIL good run: copied feed.png", source.read())

    def test_the_path_to_the_tree_is_left_out_of_a_check_s_own_line(self):
        # The conformance check names an unreadable file by its full path. However long the
        # path to the tree is, the reason must still fit on the line.
        self.write("scripts/check_conformance_format.py",
                   "import os, sys\n"
                   "sys.exit('%s/docs/conformance/records.json: not JSON: Expecting value: line 1 column 1'"
                   " % os.environ['PWD'])\n")
        code, said, _ = self.check("scripts")
        self.assertEqual(code, 1)
        failed = [line for line in said if line.startswith("FAIL ")]
        self.assertEqual(len(failed), 1, said)
        self.assertIn("  docs/conformance/records.json: not JSON: Expecting value: line 1 column 1; see ", failed[0])

    def test_a_check_whose_script_is_missing_fails_it_is_not_skipped(self):
        os.unlink(os.path.join(self.tree, "scripts", "check_conformance_format.py"))
        os.unlink(os.path.join(self.tree, "scripts", "test_snapshots_local.sh"))
        code, said, _ = self.check("scripts")
        self.assertEqual(code, 1)
        self.assertEqual(verdicts(said), [
            ("PASS", "scripts tests"), ("PASS", "setup tests"), ("FAIL", "conformance format"), ("FAIL", "snapshot script")])
        self.assertTrue(any("there is no scripts/check_conformance_format.py" in line for line in said))
        self.assertTrue(any("there is no scripts/test_snapshots_local.sh" in line for line in said))
        self.assertEqual(said[-1], "FAILED: conformance format, snapshot script. 4 checks ran; the logs are in %s" % self.logs)

    def test_only_the_groups_asked_for_run(self):
        code, said, calls = self.check("backend", "swift")
        self.assertEqual(code, 0, said)
        self.assertEqual([name for _, name in verdicts(said)], ["backend typecheck", "backend test", "swift test PondKit"])
        self.assertEqual(said[-1], "All 3 checks passed.")
        code, said, calls = self.check("boundaries")
        self.assertEqual((code, verdicts(said), calls), (0, [("PASS", "boundaries")], []))
        # The order is the script's, whatever order they were named in.
        code, said, calls = self.check("swift", "boundaries")
        self.assertEqual([name for _, name in verdicts(said)], ["boundaries", "swift test PondKit"])

    def test_a_group_that_does_not_exist_runs_nothing(self):
        code, said, calls = self.check("backend", "bakend")
        self.assertEqual(code, 2)
        self.assertEqual((verdicts(said), calls), ([], []))
        self.assertIn('There is no group "bakend"', said[0])

    def test_dependencies_are_installed_only_when_they_are_missing(self):
        os.rmdir(os.path.join(self.tree, "backend", "node_modules"))
        code, said, calls = self.check("backend")
        self.assertEqual(code, 0, said)
        self.assertEqual(calls, ["npm ci (in backend)", "npm run typecheck (in backend)", "npm test (in backend)"])
        self.assertEqual([name for _, name in verdicts(said)], ["backend npm ci", "backend typecheck", "backend test"])
        code, said, calls = self.check("backend")
        self.assertEqual(calls, ["npm run typecheck (in backend)", "npm test (in backend)"])

    def test_an_install_that_fails_fails_what_needed_it(self):
        os.rmdir(os.path.join(self.tree, "backend", "node_modules"))
        code, said, calls = self.check("backend", "swift", STUB_NPM_CI="fail")
        self.assertEqual(code, 1)
        self.assertEqual(verdicts(said), [
            ("FAIL", "backend npm ci"), ("FAIL", "backend typecheck"), ("FAIL", "backend test"), ("PASS", "swift test PondKit")])
        self.assertEqual(calls, ["npm ci (in backend)", "swift test --package-path ios/Packages/PondKit"])
        self.assertTrue(any("not run: npm ci failed" in line for line in said))

    def test_no_package_at_all_is_a_failure_not_a_pass(self):
        os.rmdir(os.path.join(self.tree, "ios", "Packages", "PondKit"))
        code, said, calls = self.check("swift")
        self.assertEqual((code, calls), (1, []))
        self.assertEqual(verdicts(said), [("FAIL", "swift test")])
        self.assertTrue(any("there is no ios/Packages/PondKit" in line for line in said))

    def test_logs_of_an_earlier_run_do_not_linger(self):
        # With npm ci in it, the first run writes every log the script can write.
        os.rmdir(os.path.join(self.tree, "backend", "node_modules"))
        self.check()
        self.assertEqual(len(os.listdir(self.logs)), 10)
        code, said, _ = self.check("boundaries")
        self.assertEqual(os.listdir(self.logs), ["boundaries.log"])

    def test_nothing_else_in_the_log_folder_is_removed(self):
        # CHECK_LOGS can name any folder, one that holds other people's logs too.
        os.makedirs(os.path.join(self.logs, "kept"))
        for name in ("mine.log", "notes.txt", "boundaries.log.old", "kept/swift-test.log"):
            with open(os.path.join(self.logs, name), "w") as out:
                out.write("not this script's\n")
        self.check()
        code, said, _ = self.check("boundaries")
        self.assertEqual(code, 0, said)
        self.assertEqual(sorted(os.listdir(self.logs)), ["boundaries.log", "boundaries.log.old", "kept", "mine.log", "notes.txt"])
        self.assertEqual(os.listdir(os.path.join(self.logs, "kept")), ["swift-test.log"])
        with open(os.path.join(self.logs, "mine.log")) as source:
            self.assertEqual(source.read(), "not this script's\n")

if __name__ == "__main__":
    unittest.main()
