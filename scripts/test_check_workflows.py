"""Tests for scripts/check_workflows.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

The first test is the guard itself: every workflow file of this repository keeps the rules, so
scripts/check.sh fails when one stops keeping them. The rest try the guard: a small workflow
that keeps every rule passes, and the same workflow with one rule broken is reported, once for
each rule. The reader of the YAML is tried on what it reads and on what it must refuse.
"""

import contextlib
import io
import os
import shutil
import tempfile
import unittest

import check_workflows as tool

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

GOOD = """\
# A workflow that keeps every rule.
name: example
on:
  workflow_dispatch:
    inputs:
      commit:
        description: "Which commit"
        required: true
        type: string
permissions:
  contents: read
concurrency:
  group: example-${{ inputs.commit }}
  cancel-in-progress: true
env:
  COMMIT: ${{ inputs.commit }}
jobs:
  mac:
    runs-on: macos-26
    timeout-minutes: 30
    steps:
      - name: Say which
        run: |
          echo "building $COMMIT"
  linux:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ inputs.commit }}
      - run: echo done
"""


def broken(old, new):
    """GOOD with one place changed."""
    assert old in GOOD, old
    return GOOD.replace(old, new, 1)


class ThisRepositoryTests(unittest.TestCase):
    def test_every_workflow_of_this_repository_keeps_the_rules(self):
        _, found = tool.check(ROOT)
        self.assertEqual(found, [])

    def test_only_testflight_yml_may_read_a_stored_key(self):
        # The list of exceptions holds exactly one file, the TestFlight upload. Whoever adds a
        # file to it changes this line too, so the exception is written down twice and cannot
        # slip in.
        self.assertEqual(tool.MAY_READ_STORED_KEYS, frozenset({"testflight.yml"}))

    def test_any_other_workflow_of_this_repository_that_reads_a_stored_key_is_refused(self):
        text = broken("COMMIT: ${{ inputs.commit }}", "COMMIT: ${{ secrets.APPLE_KEY }}")
        self.assertEqual(tool.problems(".github/workflows/testflight.yml", text), [])
        for name in ("ios-verify.yml", "ship.yml", "testflight.yaml", "testflight-2.yml", "TestFlight.yml"):
            found = tool.problems(".github/workflows/" + name, text)
            self.assertEqual(len(found), 1, (name, found))
            self.assertIn("a stored key is read", found[0])
        # ios-verify.yml as it is reads no stored key, and would be refused if it did.
        with open(os.path.join(ROOT, ".github", "workflows", "ios-verify.yml")) as f:
            verify = f.read()
        self.assertIsNone(tool.STORED_KEY.search(verify))

    def test_the_reader_agrees_with_a_yaml_library_where_there_is_one(self):
        try:
            import yaml
        except ImportError:
            self.skipTest("PyYAML is not installed. Nothing here installs it")
        files = tool.workflow_files(ROOT)
        for path in files:
            with open(path, encoding="utf-8") as file:
                text = file.read()
            theirs = yaml.safe_load(text)
            # YAML 1.1 reads the key "on" as the value true.
            if True in theirs:
                theirs["on"] = theirs.pop(True)
            self.assertEqual(tool.read(text), theirs, path)


class RuleTests(unittest.TestCase):
    def assertReported(self, text, *fragments):
        found = tool.problems("w.yml", text)
        self.assertTrue(found, "nothing was reported")
        for fragment in fragments:
            self.assertTrue(any(fragment in problem for problem in found), "%r is not in %r" % (fragment, found))
        return found

    def test_a_workflow_that_keeps_every_rule_passes(self):
        self.assertEqual(tool.problems("w.yml", GOOD), [])

    def test_each_way_to_write_the_one_trigger_passes(self):
        mapping = "on:\n  workflow_dispatch:\n    inputs:\n      commit:\n        description: \"Which commit\"\n        required: true\n        type: string\n"
        for written in ("on: workflow_dispatch\n", "on: [workflow_dispatch]\n", "on:\n  - workflow_dispatch\n", "\"on\":\n  workflow_dispatch:\n"):
            self.assertEqual(tool.problems("w.yml", broken(mapping, written)), [], written)

    def test_a_trigger_that_starts_a_run_by_itself_is_reported(self):
        for trigger in ("push", "pull_request", "pull_request_target", "schedule", "workflow_run"):
            found = self.assertReported(
                broken("on:\n  workflow_dispatch:", "on:\n  %s:\n  workflow_dispatch:" % trigger),
                "the trigger %s starts a run without a person" % trigger)
            self.assertEqual(len(found), 1, found)
            self.assertIn("w.yml:4:", found[0])

    def test_every_form_of_a_forbidden_trigger_is_reported(self):
        head = "on:\n  workflow_dispatch:\n    inputs:\n      commit:\n        description: \"Which commit\"\n        required: true\n        type: string\n"
        for written in ("on: push\n", "on: [workflow_dispatch, push]\n", "on:\n  - workflow_dispatch\n  - push\n",
                        "on:\n  push:\n    branches: [main]\n"):
            self.assertReported(broken(head, written), "the trigger push starts a run without a person")

    def test_a_forbidden_trigger_is_reported_at_its_own_line_under_on(self):
        # The word is also in a comment above and in a script below: neither is the line meant.
        text = broken("echo \"building $COMMIT\"", "git push origin \"$COMMIT\"")
        text = text.replace("# A workflow that keeps every rule.", "# A workflow with a push in it.")
        for written in ("  push:\n", "  \"push\":\n", "  'push':\n", "  push :\n"):
            found = self.assertReported(text.replace("on:\n  workflow_dispatch:", "on:\n%s  workflow_dispatch:" % written),
                                        "the trigger push starts a run without a person")
            self.assertEqual(len(found), 1, found)
            self.assertIn("w.yml:4:", found[0], written)
        head = "on:\n  workflow_dispatch:\n    inputs:\n      commit:\n        description: \"Which commit\"\n        required: true\n        type: string\n"
        for written, line in (("on: push\n", 3), ("on: [workflow_dispatch, push]\n", 3), ("on:\n- workflow_dispatch\n- push\n", 5)):
            found = self.assertReported(text.replace(head, written), "the trigger push starts a run without a person")
            self.assertIn("w.yml:%d: the trigger push" % line, "\n".join(found), written)

    def test_any_other_trigger_is_reported_too(self):
        self.assertReported(broken("on:\n  workflow_dispatch:", "on:\n  workflow_call:\n  workflow_dispatch:"),
                            "the trigger workflow_call is not allowed")
        self.assertReported(broken("on:\n  workflow_dispatch:", "on:\n  issue_comment:\n  workflow_dispatch:"),
                            "the trigger issue_comment is not allowed")

    def test_a_workflow_nobody_can_start_by_hand_is_reported(self):
        head = "on:\n  workflow_dispatch:\n    inputs:\n      commit:\n        description: \"Which commit\"\n        required: true\n        type: string\n"
        self.assertReported(broken(head, "on: push\n"), "workflow_dispatch is not among the triggers")
        self.assertReported(broken(head, ""), "there is no \"on:\"")
        # A YAML library would read this key as "on". GitHub does not, and neither does this.
        self.assertReported(broken("on:\n  workflow_dispatch:", "true:\n  workflow_dispatch:"), "there is no \"on:\"")

    def test_an_on_with_nothing_in_it_is_reported(self):
        head = "on:\n  workflow_dispatch:\n    inputs:\n      commit:\n        description: \"Which commit\"\n        required: true\n        type: string\n"
        for written in ("on: {}\n", "on: []\n", "\"on\": {}\n"):
            found = self.assertReported(broken(head, written), "w.yml:3: workflow_dispatch is not among the triggers")
            self.assertEqual(len(found), 1, found)
        # With no value at all it is the other message, once.
        found = self.assertReported(broken(head, "on:\n"), "there is no \"on:\"")
        self.assertEqual(len(found), 1, found)

    def test_no_concurrency_is_reported(self):
        self.assertReported(
            broken("concurrency:\n  group: example-${{ inputs.commit }}\n  cancel-in-progress: true\n", ""),
            "there is no top-level concurrency with a group")
        self.assertReported(broken("  group: example-${{ inputs.commit }}\n", ""),
                            "there is no top-level concurrency with a group")

    def test_a_concurrency_that_does_not_cancel_is_reported(self):
        for written in ("cancel-in-progress: false", "cancel-in-progress: \"true\"",
                        "cancel-in-progress: ${{ inputs.commit == '' }}"):
            self.assertReported(broken("cancel-in-progress: true", written), "does not say \"cancel-in-progress: true\"")
        self.assertReported(broken("  cancel-in-progress: true\n", ""), "does not say \"cancel-in-progress: true\"")

    def test_a_concurrency_inside_a_job_does_not_count(self):
        text = broken("concurrency:\n  group: example-${{ inputs.commit }}\n  cancel-in-progress: true\n", "")
        text = text.replace("    runs-on: macos-26\n", "    runs-on: macos-26\n    concurrency:\n      group: x\n      cancel-in-progress: true\n")
        self.assertReported(text, "there is no top-level concurrency with a group")

    def test_a_job_without_a_time_limit_is_reported(self):
        self.assertReported(broken("    timeout-minutes: 30\n", ""), "the job mac has no timeout-minutes that is a plain number")
        self.assertReported(broken("    timeout-minutes: 15\n", ""), "the job linux has no timeout-minutes")
        self.assertReported(broken("timeout-minutes: 30", "timeout-minutes: ${{ inputs.commit }}"), "the job mac has no timeout-minutes")
        self.assertReported(broken("timeout-minutes: 30", "timeout-minutes: \"30\""), "the job mac has no timeout-minutes")

    def test_a_time_limit_that_is_too_long_is_reported(self):
        self.assertReported(broken("timeout-minutes: 30", "timeout-minutes: 31"),
                            "the job mac may run 31 minutes. The limit is 30 on macOS")
        self.assertReported(broken("timeout-minutes: 15", "timeout-minutes: 16"),
                            "the job linux may run 16 minutes. The limit is 15 on a runner that is not macOS")
        self.assertReported(broken("timeout-minutes: 15", "timeout-minutes: 0"), "the job linux may run 0 minutes")

    def test_only_the_job_of_ios_verify_yml_may_run_longer_on_a_mac_and_still_bounded(self):
        # The one exception, written down twice like the one for stored keys: that exact path
        # and its one job, verify.
        self.assertEqual(tool.LONGER_MACOS_LIMITS, {(".github/workflows/ios-verify.yml", "verify"): 45})
        path = ".github/workflows/ios-verify.yml"
        verify = broken("timeout-minutes: 30", "timeout-minutes: 45").replace("  mac:\n", "  verify:\n")
        self.assertEqual(tool.problems(path, verify), [])
        self.assertIn("the job verify may run 46 minutes. The limit is 45 on macOS",
                      "\n".join(tool.problems(path, verify.replace("timeout-minutes: 45", "timeout-minutes: 46"))))
        # Another path, the same name elsewhere, or another job of that file: 30.
        for name in ("ios-verify.yml", "w.yml", ".github/workflows/testflight.yml", ".github/workflows/ios-verify.yaml",
                     "sub/.github/workflows/ios-verify.yml", ".github/workflows/iOS-verify.yml"):
            self.assertIn("the job verify may run 45 minutes. The limit is 30 on macOS",
                          "\n".join(tool.problems(name, verify)), name)
        other = broken("timeout-minutes: 30", "timeout-minutes: 45")
        self.assertIn("the job mac may run 45 minutes. The limit is 30 on macOS", "\n".join(tool.problems(path, other)))
        # Not on Linux: there the limit stays 15 for every job.
        linux = verify.replace("timeout-minutes: 15", "timeout-minutes: 16")
        self.assertIn("the job linux may run 16 minutes. The limit is 15", "\n".join(tool.problems(path, linux)))

    def test_ios_verify_yml_s_job_that_publishes_gets_no_exception(self):
        # The file as it is: a Mac job of 45 minutes and the job that publishes on Linux. The
        # one that publishes may not go to a Mac or past the usual limits: the 45 is verify's.
        path = ".github/workflows/ios-verify.yml"
        with open(os.path.join(ROOT, path)) as f:
            text = f.read()
        self.assertEqual(tool.problems(path, text), [])
        publish = text.split("\n  publish:\n", 1)
        self.assertEqual(len(publish), 2)
        self.assertIn("    runs-on: ubuntu-latest\n", publish[1])
        on_a_mac = publish[0] + "\n  publish:\n" + publish[1].replace("runs-on: ubuntu-latest", "runs-on: macos-26", 1) \
            .replace("timeout-minutes: 6\n", "timeout-minutes: 45\n", 1)
        self.assertIn("the job publish may run 45 minutes. The limit is 30 on macOS", "\n".join(tool.problems(path, on_a_mac)))
        longer = text.replace("    timeout-minutes: 6\n", "    timeout-minutes: 16\n", 1)
        self.assertIn("the job publish may run 16 minutes. The limit is 15", "\n".join(tool.problems(path, longer)))

    def test_the_limits_themselves_pass(self):
        self.assertEqual(tool.problems("w.yml", broken("runs-on: macos-26", "runs-on: macos-latest")), [])
        self.assertEqual(tool.problems("w.yml", broken("timeout-minutes: 30", "timeout-minutes: 1")), [])

    def test_a_time_limit_on_the_steps_is_not_one_on_the_job(self):
        text = broken("    timeout-minutes: 30\n", "").replace("      - name: Say which\n", "      - name: Say which\n        timeout-minutes: 5\n")
        self.assertReported(text, "the job mac has no timeout-minutes")

    def test_any_other_runner_is_reported(self):
        for runner in ("windows-latest", "ubuntu-24.04", "ubuntu-latest-16-cores", "self-hosted", "macos-26-xlarge",
                       "macos-latest-large", "macos-15-intel", "xcode-27", "${{ inputs.commit }}"):
            self.assertReported(broken("runs-on: ubuntu-latest", "runs-on: " + runner),
                                "the job linux runs on %s. Allowed: ubuntu-latest, macos-latest, macos-<number>" % runner)

    def test_a_runner_that_is_not_one_name_is_reported(self):
        self.assertReported(broken("runs-on: ubuntu-latest", "runs-on: [self-hosted, macOS]"),
                            "the job linux does not name one runner in runs-on")
        self.assertReported(broken("    runs-on: ubuntu-latest\n", "    runs-on:\n      group: big\n"),
                            "the job linux does not name one runner in runs-on")
        self.assertReported(broken("    runs-on: ubuntu-latest\n", ""), "the job linux does not name one runner in runs-on")

    def test_a_job_that_calls_another_workflow_is_reported(self):
        text = GOOD[:GOOD.index("  linux:")] + "  linux:\n    uses: ./.github/workflows/other.yml\n"
        self.assertReported(text, "the job linux calls another workflow")

    def test_a_matrix_on_a_mac_is_reported(self):
        text = broken("    runs-on: macos-26\n", "    runs-on: macos-26\n    strategy:\n      matrix:\n        xcode: [a, b]\n")
        self.assertReported(text, "the macOS job mac has a strategy")
        # On Linux it multiplies little, and is left alone.
        text = broken("    runs-on: ubuntu-latest\n", "    runs-on: ubuntu-latest\n    strategy:\n      matrix:\n        node: [a, b]\n")
        self.assertEqual(tool.problems("w.yml", text), [])

    def test_a_stored_key_is_reported_with_its_line(self):
        for written in ("${{ secrets.APPLE_KEY }}", "${{ secrets['APPLE_KEY'] }}", "${{ secrets .APPLE_KEY }}"):
            found = self.assertReported(broken("COMMIT: ${{ inputs.commit }}", "COMMIT: " + written), "a stored key is read")
            self.assertEqual(len(found), 1, found)
            self.assertIn("w.yml:16:", found[0])
        # In a script and in a comment as well: the whole text is read.
        self.assertReported(broken("echo \"building $COMMIT\"", "echo secrets.X"), "w.yml:24: a stored key is read")
        self.assertReported(broken("# A workflow that keeps every rule.", "# uses secrets.X later"), "w.yml:1: a stored key is read")

    def test_every_way_to_reach_the_stored_keys_is_reported(self):
        # All of them at once, the word alone, and in capitals: GitHub reads those the same.
        for written in ("${{ toJSON(secrets) }}", "${{ toJSON( secrets ) }}", "${{ secrets }}", "${{ SECRETS.APPLE_KEY }}",
                        "${{ Secrets['APPLE_KEY'] }}", "${{ format('{0}', secrets) }}", "${{ fromJSON(toJSON(secrets)).APPLE_KEY }}",
                        "${{ inputs.commit || secrets.APPLE_KEY }}"):
            found = self.assertReported(broken("COMMIT: ${{ inputs.commit }}", "COMMIT: " + written), "a stored key is read")
            self.assertEqual(len(found), 1, (written, found))
            self.assertIn("w.yml:16:", found[0])
        # Handing every stored key to a workflow that is called.
        text = GOOD[:GOOD.index("  linux:")] + "  linux:\n    uses: ./.github/workflows/other.yml\n    secrets: inherit\n"
        self.assertReported(text, "w.yml:27: a stored key is read", "the job linux calls another workflow")

    def test_a_longer_word_with_secrets_in_it_is_not_a_stored_key(self):
        for written in ("MY_SECRETS_FILE", "nosecrets", "secretsmanager"):
            self.assertEqual(tool.problems("w.yml", broken("COMMIT: ${{ inputs.commit }}", "COMMIT: " + written)), [], written)

    def test_a_file_on_the_list_may_read_a_stored_key(self):
        text = broken("COMMIT: ${{ inputs.commit }}", "COMMIT: ${{ secrets.APPLE_KEY }}")
        before = tool.MAY_READ_STORED_KEYS
        self.addCleanup(setattr, tool, "MAY_READ_STORED_KEYS", before)
        tool.MAY_READ_STORED_KEYS = frozenset(["ship.yml"])
        self.assertEqual(tool.problems(".github/workflows/ship.yml", text), [])
        self.assertReported(text, "a stored key is read")

    def test_the_token_a_job_gets_by_itself_is_not_a_stored_key(self):
        self.assertEqual(tool.problems("w.yml", broken("COMMIT: ${{ inputs.commit }}", "COMMIT: ${{ github.token }}")), [])

    def test_an_input_pasted_into_a_script_is_reported(self):
        for pasted in ("${{ inputs.commit }}", "${{ github.event.inputs.commit }}", "${{github.event.head_commit.message}}",
                       "${{ github.head_ref }}", "${{ env.COMMIT }}"):
            self.assertReported(broken("echo \"building $COMMIT\"", "echo \"building %s\"" % pasted),
                                "the run block of step 1 (Say which) of the job mac contains \"${{\"")
        # The one-line form of run: counts too.
        self.assertReported(broken("- run: echo done", "- run: echo ${{ inputs.commit }}"),
                            "the run block of step 2 (no name) of the job linux contains \"${{\"")

    def test_an_input_handed_over_outside_a_script_passes(self):
        # GOOD already has it under env:, with: and in the concurrency group.
        text = broken("      - name: Say which\n", "      - name: Say which\n        env:\n          WHAT: ${{ inputs.commit }}\n")
        self.assertEqual(tool.problems("w.yml", text), [])

    def test_a_file_that_cannot_be_read_does_not_pass(self):
        for text, said in (
            ("on: &anchor workflow_dispatch\n", "line 1: a value this reader does not read"),
            ("on: {workflow_dispatch: {}}\n", "line 1: a value this reader does not read"),
            ("on: workflow_dispatch\njobs:\n\tmac: 1\n", "line 3: a tab at the start of the line"),
            ("on: workflow_dispatch\nname: a\n  b\n", "line 3: a value that goes on over several lines"),
            ("on: workflow_dispatch\non: push\n", "line 2: the key \"on\" is there twice"),
            ("on: workflow_dispatch\n---\non: push\n", "line 2: more than one document"),
            ("on: workflow_dispatch\njobs:\n    a: 1\n  b: 2\n", "line 4: the indentation of this line fits none of the keys above it"),
            ("just words\n", "line 1: expected \"key: value\""),
            ("on: workflow_dispatch\n  jobs: 1\n", "line 2: a value that goes on over several lines"),
            ("jobs:\n  a: 1\nb: 2\n c: 3\n", "line 4: a value that goes on over several lines"),
            ("on: \"a \\\"b\\\"\"\n", "line 1: a quoted value this reader does not read"),
            ("- a\n- b\n", "this is not a workflow"),
            ("", "this is not a workflow"),
        ):
            found = tool.problems("w.yml", text)
            self.assertEqual(len(found), 1, (text, found))
            self.assertIn(said, found[0], text)

    def test_empty_jobs_are_reported(self):
        self.assertReported(GOOD[:GOOD.index("jobs:")] + "jobs:\n", "there are no jobs")
        self.assertReported(GOOD[:GOOD.index("jobs:")], "there are no jobs")
        self.assertReported(GOOD[:GOOD.index("  linux:")] + "  linux:\n", "the job linux is empty")
        self.assertReported(GOOD[:GOOD.index("    steps:\n      - uses")], "the job linux has no steps")


class ReaderTests(unittest.TestCase):
    def test_what_it_reads(self):
        text = (
            "# a comment\n"
            "name: example   # and one after a value\n"
            "\n"
            "on:\n"
            "  workflow_dispatch:\n"
            "numbers: [1, two, \"3\", 'four, five']\n"
            "empty: []\n"
            "nothing:\n"
            "flag: true\n"
            "quoted: \"a # that is not a comment: really\"\n"
            "list:\n"
            "- a\n"
            "- name: step\n"
            "  run: |\n"
            "    echo one   # stays\n"
            "\n"
            "    if true; then\n"
            "      echo \"${{ x }}\"\n"
            "    fi\n"
            "- folded: >-\n"
            "    one\n"
            "    two\n"
            "  after: 7\n"
            "deep:\n"
            "  deeper:\n"
            "    - x: 1\n"
            "      y: [a]\n"
            "    -\n"
            "      z: 2\n"
        )
        self.assertEqual(tool.read(text), {
            "name": "example",
            "on": {"workflow_dispatch": None},
            "numbers": [1, "two", "3", "four, five"],
            "empty": [],
            "nothing": None,
            "flag": True,
            "quoted": "a # that is not a comment: really",
            "list": [
                "a",
                {"name": "step", "run": "echo one   # stays\n\nif true; then\n  echo \"${{ x }}\"\nfi\n"},
                {"folded": "one two\n", "after": 7},
            ],
            "deep": {"deeper": [{"x": 1, "y": ["a"]}, {"z": 2}]},
        })

    def test_the_key_on_stays_a_key(self):
        self.assertEqual(list(tool.read("on: push\n")), ["on"])
        self.assertEqual(list(tool.read("'on': push\n")), ["on"])


class TreeTests(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.root, True)

    def write(self, path, text):
        path = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as file:
            file.write(text)

    def run_main(self):
        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            code = tool.main(["--root", self.root])
        return code, said.getvalue().splitlines()

    def test_a_tree_without_workflows_passes(self):
        self.assertEqual(self.run_main(), (0, ["workflows: 0 files checked, no problems"]))

    def test_every_workflow_file_is_checked(self):
        self.write(".github/workflows/good.yml", GOOD)
        self.write(".github/workflows/bad.yaml", broken("on:\n  workflow_dispatch:", "on:\n  push:\n  workflow_dispatch:"))
        self.write(".github/workflows/worse.yml", broken("timeout-minutes: 30", "timeout-minutes: 45"))
        code, said = self.run_main()
        self.assertEqual(code, 1)
        self.assertEqual(said, [
            ".github/workflows/bad.yaml:4: the trigger push starts a run without a person. Only workflow_dispatch is allowed",
            ".github/workflows/worse.yml:18: the job mac may run 45 minutes. The limit is 30 on macOS",
            "workflows: 3 files checked, 2 problems",
        ])

    def test_only_what_github_reads_as_a_workflow_is_checked(self):
        self.write(".github/workflows/good.yml", GOOD)
        self.write(".github/workflows/README.md", "on: push\n")
        self.write(".github/workflows/old/unused.yml", "on: push\n")
        self.write(".github/dependabot.yml", "on: push\n")
        self.assertEqual(self.run_main(), (0, ["workflows: 1 file checked, no problems"]))


if __name__ == "__main__":
    unittest.main()
