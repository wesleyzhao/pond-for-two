"""Tests for ios/ci_scripts/ci_post_clone.sh. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

Xcode Cloud runs that script right after its clone, and only Xcode Cloud can run it for real.
So what matters about it is held here, without Xcode: it is executable (Xcode Cloud skips a
script that is not), it stops at the first failing command or unset variable, it turns automatic
package resolution back on before it resolves the packages, and every way it can fail ends the
build with an error. It runs in a copy of ios/ in a temp folder, with this repository's real
project.yml, and with stand-ins for xcodegen, xcodebuild, defaults and brew that write down how
they were called.
"""

import os
import shutil
import stat
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = "ios/ci_scripts/ci_post_clone.sh"
COMMIT = "0123456789abcdef0123456789abcdef01234567"

STUBS = {
    "xcodegen": '#!/bin/sh\necho "xcodegen $*" >> "$STUB_LOG"\n'
                '[ "${STUB_XCODEGEN:-ok}" = ok ] || { echo "xcodegen: bad spec" >&2; exit 1; }\n'
                'mkdir -p Pond.xcodeproj\n',
    "xcodebuild": '#!/bin/sh\necho "xcodebuild $*" >> "$STUB_LOG"\n'
                  '[ "${STUB_XCODEBUILD:-ok}" = ok ] || { echo "xcodebuild: could not resolve" >&2; exit 74; }\n'
                  'resolved=Pond.xcodeproj/project.xcworkspace/xcshareddata/swiftpm\n'
                  'mkdir -p "$resolved" && echo "{}" > "$resolved/Package.resolved"\n',
    "defaults": '#!/bin/sh\necho "defaults $*" >> "$STUB_LOG"\n',
    "brew": '#!/bin/sh\necho "brew $*" >> "$STUB_LOG"\n'
            'printf \'#!/bin/sh\\necho "xcodegen $*" >> "$STUB_LOG"\\nmkdir -p Pond.xcodeproj\\n\' > "$STUB_BIN/xcodegen"\n'
            'chmod +x "$STUB_BIN/xcodegen"\n',
}


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as f:
        return f.read()


def commands(text):
    """The script's lines that are not comments or blank, without leading spaces."""
    return [line.strip() for line in text.splitlines() if line.strip() and not line.strip().startswith("#")]


class ScriptTextTests(unittest.TestCase):
    def test_it_is_executable_in_git_and_on_disk(self):
        self.assertTrue(os.stat(os.path.join(ROOT, SCRIPT)).st_mode & stat.S_IXUSR)
        try:
            staged = subprocess.run(["git", "-C", ROOT, "ls-files", "-s", "--", SCRIPT],
                                    capture_output=True, text=True, check=True).stdout
        except (OSError, subprocess.CalledProcessError):
            self.skipTest("not a git checkout")
        if not staged:
            self.skipTest("not tracked yet")
        self.assertTrue(staged.startswith("100755 "), staged)

    def test_strict_options_come_before_any_command(self):
        text = read(SCRIPT)
        self.assertTrue(text.startswith("#!/bin/sh\n"))
        first = commands(text)[0]
        self.assertTrue(first.startswith("set -") and "e" in first and "u" in first, first)

    def test_it_parses(self):
        subprocess.run(["sh", "-n", os.path.join(ROOT, SCRIPT)], check=True)

    def test_automatic_resolution_is_turned_back_on_before_the_resolve(self):
        lines = commands(read(SCRIPT))
        resolve = next(i for i, line in enumerate(lines) if "-resolvePackageDependencies" in line)
        for setting in ("IDEDisableAutomaticPackageResolution", "IDEPackageOnlyUseVersionsFromResolvedFile"):
            written = [i for i, line in enumerate(lines)
                       if line.startswith("defaults write com.apple.dt.Xcode " + setting + " -bool NO")]
            self.assertTrue(written and written[0] < resolve, setting)
            # And for the resolve itself, on its command line (it goes on over the next line).
            self.assertIn("-" + setting + "=NO", lines[resolve] + " " + lines[resolve + 1])


class RunTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.work, True)
        self.ios = os.path.join(self.work, "ios")
        os.makedirs(os.path.join(self.ios, "ci_scripts"))
        shutil.copy2(os.path.join(ROOT, SCRIPT), os.path.join(self.ios, "ci_scripts"))
        shutil.copy(os.path.join(ROOT, "ios/project.yml"), self.ios)
        self.bin = os.path.join(self.work, "bin")
        os.makedirs(self.bin)
        for name, body in STUBS.items():
            path = os.path.join(self.bin, name)
            with open(path, "w") as f:
                f.write(body)
            os.chmod(path, 0o755)
        self.log = os.path.join(self.work, "log.txt")

    def run_script(self, without=(), **env):
        for name in without:
            os.remove(os.path.join(self.bin, name))
        full_env = {"PATH": self.bin + ":/usr/bin:/bin", "STUB_LOG": self.log, "STUB_BIN": self.bin,
                    "CI_COMMIT": COMMIT, "POND_BUILD_NUMBER": "202612201829"}
        full_env.update(env)
        result = subprocess.run([os.path.join(self.ios, "ci_scripts", "ci_post_clone.sh")],
                                capture_output=True, text=True, env=full_env, cwd=self.work)
        calls = []
        if os.path.exists(self.log):
            with open(self.log) as f:
                calls = f.read().splitlines()
        return result, calls

    def project(self):
        with open(os.path.join(self.ios, "project.yml")) as f:
            return f.read()

    def test_a_good_run_fills_in_project_yml_then_generates_and_resolves(self):
        result, calls = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        project = self.project()
        self.assertIn('    CURRENT_PROJECT_VERSION: "202612201829"\n', project)
        self.assertIn('        CFBundleVersion: "202612201829"\n', project)
        self.assertIn('        POND_SOURCE_COMMIT: "' + COMMIT + '"\n', project)
        self.assertFalse(os.path.exists(os.path.join(self.ios, "project.yml.bak")))
        self.assertEqual([c.split()[0] for c in calls], ["xcodegen", "defaults", "defaults", "xcodebuild"])
        self.assertIn("-resolvePackageDependencies", calls[-1])
        self.assertIn("Package.resolved written", result.stdout)

    def test_xcodegen_is_installed_when_the_machine_has_none(self):
        result, calls = self.run_script(without=["xcodegen"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls[0], "brew install xcodegen")

    def test_a_failing_tool_fails_the_step_and_stops_it(self):
        result, calls = self.run_script(STUB_XCODEGEN="fail")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("bad spec", result.stderr)
        self.assertFalse(any(c.startswith("xcodebuild") for c in calls))
        result, calls = self.run_script(STUB_XCODEBUILD="fail")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("Package.resolved written", result.stdout)

    def test_bad_inputs_fail_with_an_error_before_anything_runs(self):
        for env, message in (({"CI_COMMIT": "main; rm -rf /"}, "CI_COMMIT is not a commit id"),
                             ({"CI_COMMIT": "a b"}, "CI_COMMIT is not a commit id"),
                             ({"POND_BUILD_NUMBER": "12a"}, "the build number must be digits only")):
            result, calls = self.run_script(**env)
            self.assertEqual(result.returncode, 1, env)
            self.assertIn("error: " + message, result.stderr)
            self.assertEqual(calls, [])

    def test_a_project_yml_without_the_lines_it_fills_in_fails(self):
        with open(os.path.join(self.ios, "project.yml"), "w") as f:
            f.write(self.project().replace('POND_SOURCE_COMMIT: ""', "POND_SOURCE_COMMIT: x"))
        result, calls = self.run_script()
        self.assertEqual(result.returncode, 1)
        self.assertIn("error: project.yml no longer has the line this script fills in", result.stderr)
        self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()
