"""Tests for scripts/testflight_local.sh. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

The script itself runs, in bash, on any machine: Xcode's tools (xcodebuild, xcodegen, codesign,
plutil, PlistBuddy) are replaced by small stand-ins that write down how they were called. What
is checked is what the script decides, which is the part that can send a build to the wrong
place: no test here says anything about Xcode.

The script is started with /bin/bash, as the setup helper starts it. On a Mac that is bash 3.2,
older than the bash of any other machine these tests run on: a change to the script has met the
bash that will run it only once these tests have passed on a Mac.
"""

import json
import os
import shutil
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = "202612200730"
COMMIT = "0123456789abcdef0123456789abcdef01234567"
OTHER_COMMIT = "fedcba9876543210fedcba9876543210fedcba98"

# Each stand-in adds one line to $STUB_LOG: its name and its arguments.
STUBS = {
    # An archive is a folder with an app in it. The app's Info.plist here is one line of text,
    # its bundle id, which is all the PlistBuddy below is ever asked for.
    "xcodebuild": r'''#!/bin/bash
echo "xcodebuild $*" >> "$STUB_LOG"
case " $* " in
  *" archive "*)
    path=""; prev=""
    for a in "$@"; do [ "$prev" = "-archivePath" ] && path="$a"; prev="$a"; done
    if [ "${STUB_ARCHIVE:-ok}" = fail ]; then echo "x.swift:1:8: error: no such module 'Nope'"; exit 65; fi
    mkdir -p "$path/Products/Applications/Stub.app"
    printf '%s' "${STUB_BUNDLE_ID-com.example.heron}" > "$path/Products/Applications/Stub.app/Info.plist"
    echo "** ARCHIVE SUCCEEDED **" ;;
  *" -exportArchive "*)
    if [ "${STUB_EXPORT:-ok}" = fail ]; then echo "error: exportArchive: ${STUB_REFUSAL:-No profiles for 'x' were found}"; exit 70; fi
    echo "** EXPORT SUCCEEDED **" ;;
  *) echo "unexpected xcodebuild call" >&2; exit 64 ;;
esac
''',
    "xcodegen": r'''#!/bin/bash
echo "xcodegen $*" >> "$STUB_LOG"
mkdir -p Stub.xcodeproj
''',
    "codesign": r'''#!/bin/bash
echo "codesign $*" >> "$STUB_LOG"
''',
    "plutil": r'''#!/bin/bash
echo "plutil $*" >> "$STUB_LOG"
''',
    "PlistBuddy": r'''#!/bin/bash
echo "PlistBuddy $*" >> "$STUB_LOG"
case "$2" in
  "Print :CFBundleIdentifier")
    [ -s "$3" ] || { echo 'Print: Entry, ":CFBundleIdentifier", Does Not Exist' >&2; exit 1; }
    cat "$3" ;;
  "Delete :teamID") exit 1 ;;
  "Add :teamID string "*) exit 0 ;;
  *) echo "unexpected PlistBuddy call" >&2; exit 64 ;;
esac
''',
}


class UploadScriptCase(unittest.TestCase):
    """A copy of the script in a small tree of its own, next to the stand-ins."""

    def setUp(self):
        self.top = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.top, True)
        self.tree = os.path.join(self.top, "tree")
        self.stubs = os.path.join(self.top, "stubs")
        self.log = os.path.join(self.top, "stub.log")
        os.makedirs(os.path.join(self.tree, "scripts", "setup"))
        os.makedirs(os.path.join(self.tree, "ios"))
        os.makedirs(self.stubs)
        shutil.copy(os.path.join(HERE, "testflight_local.sh"), os.path.join(self.tree, "scripts"))
        for name in ("app.sh", "notes.py"):
            shutil.copy(os.path.join(HERE, "setup", name), os.path.join(self.tree, "scripts", "setup"))
        self.write("testflight.json", '{"name": "Heron", "bundleId": "com.example.heron", "scheme": "Heron"}\n')
        self.write("ios/project.yml", "name: Heron\n")
        self.write(".gitignore", "build/\nios/*.xcodeproj\n")
        for name, text in STUBS.items():
            path = os.path.join(self.stubs, name)
            with open(path, "w") as out:
                out.write(text)
            os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        self.key = os.path.join(self.top, "AuthKey_KEY1234567.p8")
        with open(self.key, "w") as out:
            out.write("not a real key\n")
        self.out = os.path.join(self.tree, "ios", "build", "testflight")

    def write(self, name, text):
        with open(os.path.join(self.tree, name), "w") as out:
            out.write(text)

    def send(self, *arguments, **changes):
        """Runs the script; returns (exit code, what it printed, the stand-ins' calls).

        A change of None takes that variable out of the environment."""
        env = {name: value for name, value in os.environ.items()
               if name not in ("SOURCE_COMMIT", "BUILD_NUMBER") and not name.startswith(("ASC_", "STUB_", "GIT_"))}
        env.update(
            PATH=self.stubs + os.pathsep + env.get("PATH", ""), HOME=self.top, STUB_LOG=self.log,
            PLISTBUDDY=os.path.join(self.stubs, "PlistBuddy"), BUILD_NUMBER=BUILD,
            ASC_KEY_ID="KEY1234567", ASC_ISSUER_ID="issuer", APPLE_TEAM_ID="TEAM123456", ASC_KEY_PATH=self.key,
            # Whatever git settings this machine has must not decide what a test checkout says.
            GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_SYSTEM=os.devnull)
        env.update(changes)
        env = {name: value for name, value in env.items() if value is not None}
        if os.path.exists(self.log):
            os.unlink(self.log)
        done = subprocess.run(["/bin/bash", os.path.join(self.tree, "scripts", "testflight_local.sh")] + list(arguments),
                              env=env, cwd=self.top, text=True, timeout=120,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        calls = []
        if os.path.exists(self.log):
            with open(self.log) as source:
                calls = source.read().splitlines()
        return done.returncode, done.stdout, calls

    def last_build(self):
        try:
            with open(os.path.join(self.out, "last-build.txt")) as source:
                return source.read()
        except OSError:
            return None

    def git(self, *args):
        env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_SYSTEM=os.devnull)
        done = subprocess.run(
            ["git", "-C", self.tree, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
             "-c", "commit.gpgsign=false"] + list(args),
            env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
        self.assertEqual(done.returncode, 0, done.stdout)
        return done.stdout.strip()


def uploads(calls):
    return [call for call in calls if call.startswith("xcodebuild -exportArchive ")]


def archives(calls):
    return [call for call in calls if call.startswith("xcodebuild archive ")]


class BundleIdTests(UploadScriptCase):
    def test_the_app_testflight_json_names_is_built_and_sent(self):
        code, said, calls = self.send()
        self.assertEqual(code, 0, said)
        self.assertEqual(len(archives(calls)), 1)
        self.assertIn(" CODE_SIGNING_ALLOWED=NO ", archives(calls)[0] + " ")
        self.assertIn(" CURRENT_PROJECT_VERSION=%s " % BUILD, archives(calls)[0] + " ")
        self.assertEqual(len(uploads(calls)), 1)
        # The app is looked at after it is built and before it is sent.
        looked = [n for n, call in enumerate(calls) if call.startswith("PlistBuddy -c Print :CFBundleIdentifier ")]
        self.assertEqual(len(looked), 1)
        self.assertLess(calls.index(archives(calls)[0]), looked[0])
        self.assertLess(looked[0], calls.index(uploads(calls)[0]))
        self.assertTrue(calls[looked[0]].endswith("/app.xcarchive/Products/Applications/Stub.app/Info.plist"))
        self.assertIn("==> Build %s from commit unknown was sent to Apple (unsigned archive)" % BUILD, said)
        self.assertEqual(self.last_build(), "%s unknown\n" % BUILD)

    def test_an_app_with_another_bundle_id_is_never_sent(self):
        # A copy of the repository that renamed testflight.json but not the Xcode project.
        code, said, calls = self.send(STUB_BUNDLE_ID="com.example.old")
        self.assertNotEqual(code, 0)
        self.assertEqual(len(archives(calls)), 1)
        self.assertEqual(uploads(calls), [])
        self.assertFalse(any(call.startswith("codesign") for call in calls))
        self.assertIn('"com.example.old"', said)
        self.assertIn('"com.example.heron"', said)
        self.assertIn("Nothing was sent", said)
        self.assertNotIn("was sent to Apple", said)
        self.assertIsNone(self.last_build())

    def test_an_app_whose_bundle_id_cannot_be_read_is_never_sent(self):
        code, said, calls = self.send(STUB_BUNDLE_ID="")
        self.assertNotEqual(code, 0)
        self.assertEqual(uploads(calls), [])
        self.assertIn("no bundle id could be read", said)
        self.assertIn('"com.example.heron"', said)
        self.assertIsNone(self.last_build())

    def test_the_bundle_id_is_compared_whole(self):
        for close in ("com.example.heron.dev", "com.example.hero", "COM.EXAMPLE.HERON"):
            code, said, calls = self.send(STUB_BUNDLE_ID=close)
            self.assertNotEqual(code, 0, close)
            self.assertEqual(uploads(calls), [], close)

    def test_a_testflight_json_without_a_bundle_id_stops_before_building(self):
        self.write("testflight.json", '{"name": "Heron"}\n')
        code, said, calls = self.send()
        self.assertNotEqual(code, 0)
        self.assertEqual(calls, [])
        self.assertIn('"bundleId"', said)

    def test_a_development_archive_is_checked_too(self):
        # Apple refuses the unsigned archive, so the script builds a second one: that one is what
        # would be sent, and it is looked at as well.
        code, said, calls = self.send(STUB_EXPORT="fail")
        self.assertNotEqual(code, 0)
        self.assertEqual(len(archives(calls)), 2)
        self.assertEqual(len([call for call in calls if call.startswith("PlistBuddy -c Print :CFBundleIdentifier ")]), 2)
        self.assertIn("Apple did not take the upload", said)
        self.assertIsNone(self.last_build())

    def test_a_build_that_fails_sends_nothing(self):
        code, said, calls = self.send(STUB_ARCHIVE="fail")
        self.assertNotEqual(code, 0)
        self.assertEqual(uploads(calls), [])
        self.assertIn("The build failed: no such module 'Nope'", said)
        self.assertIsNone(self.last_build())


class SourceCommitTests(UploadScriptCase):
    def recorded(self, **changes):
        """Sends a build; returns the commit the build was told and the one written next to its number."""
        code, said, calls = self.send(**changes)
        self.assertEqual(code, 0, said)
        (archive,) = archives(calls)
        told = [word for word in archive.split() if word.startswith("POND_SOURCE_COMMIT=")]
        self.assertEqual(len(told), 1, archive)
        number, written = self.last_build().split()
        self.assertEqual(number, BUILD)
        self.assertEqual(told[0], "POND_SOURCE_COMMIT=" + written)
        return written

    def test_a_tree_that_says_nothing_is_recorded_as_unknown(self):
        self.assertEqual(self.recorded(), "unknown")

    def test_a_tree_without_history_says_its_commit_in_a_file(self):
        self.write("SOURCE_COMMIT", COMMIT + "\n")
        self.assertEqual(self.recorded(), COMMIT)

    def test_the_environment_is_believed_before_the_file(self):
        self.write("SOURCE_COMMIT", COMMIT + "\n")
        self.assertEqual(self.recorded(SOURCE_COMMIT=OTHER_COMMIT), OTHER_COMMIT)

    def test_an_empty_variable_is_not_an_answer(self):
        self.write("SOURCE_COMMIT", COMMIT + "\n")
        self.assertEqual(self.recorded(SOURCE_COMMIT=""), COMMIT)

    def test_only_one_plain_word_is_taken_for_a_commit(self):
        self.assertEqual(self.recorded(SOURCE_COMMIT="$(touch %s/made) x" % self.top), "unknown")
        self.assertFalse(os.path.exists(os.path.join(self.top, "made")))
        self.assertEqual(self.recorded(SOURCE_COMMIT="a" * 65), "unknown")
        self.write("SOURCE_COMMIT", "%s  built by hand\nsecond line\n" % COMMIT)
        self.assertEqual(self.recorded(), COMMIT)
        self.write("SOURCE_COMMIT", "two words; rm -rf\n")
        self.assertEqual(self.recorded(), "two")
        self.write("SOURCE_COMMIT", "\n")
        self.assertEqual(self.recorded(), "unknown")

    @unittest.skipUnless(shutil.which("git"), "needs git")
    def test_a_checkout_says_its_commit_itself_and_says_when_it_was_changed(self):
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "first")
        head = self.git("rev-parse", "HEAD")
        self.assertEqual(self.recorded(), head)
        # What the build leaves behind is ignored, so building twice does not make the tree look changed.
        self.assertEqual(self.recorded(), head)
        self.write("ios/project.yml", "name: Heron\n# edited\n")
        self.assertEqual(self.recorded(), head + "-dirty")
        self.git("checkout", "-q", "--", "ios/project.yml")
        self.write("ios/New.swift", "// not committed\n")
        self.assertEqual(self.recorded(), head + "-dirty")
        # Whoever names the commit outright is believed before git is asked.
        os.unlink(os.path.join(self.tree, "ios", "New.swift"))
        self.assertEqual(self.recorded(SOURCE_COMMIT=OTHER_COMMIT), OTHER_COMMIT)

    @unittest.skipUnless(shutil.which("git"), "needs git")
    def test_a_checkout_is_believed_before_a_file_left_in_it(self):
        # .gitignore lists SOURCE_COMMIT, as this repository's does, so git status does not show
        # the file: read first, it would name another commit with nothing to give it away.
        self.write(".gitignore", "build/\nios/*.xcodeproj\n/SOURCE_COMMIT\n")
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "first")
        head = self.git("rev-parse", "HEAD")
        self.write("SOURCE_COMMIT", OTHER_COMMIT + "\n")
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.assertEqual(self.recorded(), head)
        self.assertEqual(self.recorded(), head)
        # A checkout git cannot read says nothing; the file is still not taken for its word.
        # (The ceiling keeps git from finding some other checkout above the test's folder.)
        shutil.rmtree(os.path.join(self.tree, ".git"))
        os.mkdir(os.path.join(self.tree, ".git"))
        self.assertEqual(self.recorded(GIT_CEILING_DIRECTORIES=self.top), "unknown")


# What the setup helper wrote down. Nothing else in a test looks like these, so a test can say
# that none of them was printed.
NOTED = {"key_id": "NOTEDKEY01", "issuer": "0a1b2c3d-1111-2222-3333-444455556666", "team_id": "NOTEDTEAM1"}
# The same three, as the helper's notes for the whole team and its older notes have them.
TEAM_WIDE = {"key_id": "TEAMKEY002", "issuer": "9f8e7d6c-aaaa-bbbb-cccc-ddddeeeeffff"}
OLD_TEAM = "OLDTEAM003"
# And as a person would give them in the environment.
TYPED = {"ASC_KEY_ID": "TYPEDKEY04", "ASC_ISSUER_ID": "5e5e5e5e-4444-4444-4444-121212121212", "APPLE_TEAM_ID": "TYPEDTEAM4"}
NEVER_PRINTED = list(NOTED.values()) + list(TEAM_WIDE.values()) + [OLD_TEAM] + list(TYPED.values())
NAMES = {"ASC_KEY_ID": "key_id", "ASC_ISSUER_ID": "issuer", "APPLE_TEAM_ID": "team_id"}


class NotesTests(UploadScriptCase):
    """The key id, the Issuer ID and the team id, when the environment does not say all three."""

    def setUp(self):
        super().setUp()
        self.work = os.path.join(self.top, "work")
        os.makedirs(self.work)
        # A key file for every key id a test may end up with, where Apple's tools look.
        self.keys = os.path.join(self.top, ".appstoreconnect", "private_keys")
        os.makedirs(self.keys)
        for key_id in (NOTED["key_id"], TEAM_WIDE["key_id"], TYPED["ASC_KEY_ID"]):
            with open(os.path.join(self.keys, "AuthKey_%s.p8" % key_id), "w") as out:
                out.write("not a real key\n")

    def note(self, name, value, folder=None):
        """Writes one file of notes: JSON, unless the value is already text."""
        with open(os.path.join(folder or self.work, name), "w") as out:
            out.write(value if isinstance(value, str) else json.dumps(value, indent=1))

    def team_notes(self, value):
        self.note("setup.json", value, os.path.join(self.top, ".appstoreconnect"))

    def helper_notes(self):
        """config.json and status.json as the helper leaves them today, after a first build."""
        self.note("config.json", dict(NOTED, build="202612201829", commit=COMMIT, ticked=["database"]))
        self.note("status.json", {"steps": {"key": "done"}, "finished": True, "failed": "", "team_id": NOTED["team_id"]})

    def bare(self, *arguments, **changes):
        """Runs the script with none of the three values in the environment, and no key path."""
        env = dict(ASC_KEY_ID=None, ASC_ISSUER_ID=None, APPLE_TEAM_ID=None, ASC_KEY_PATH=None)
        env.update(changes)
        code, said, calls = self.send(*arguments, **env)
        for value in NEVER_PRINTED:
            self.assertNotIn(value, said)
        return code, said, calls

    def used(self, *arguments, **changes):
        """Sends a build; returns what it was signed and sent with, as the environment names them."""
        code, said, calls = self.bare(*arguments, **changes)
        self.assertEqual(code, 0, said)
        (archive,), (upload,) = archives(calls), uploads(calls)
        words = upload.split()
        teams = {word.split("=", 1)[1] for word in archive.split() if word.startswith("DEVELOPMENT_TEAM=")}
        teams |= {call.rsplit(" ", 2)[1] for call in calls if call.startswith("PlistBuddy -c Add :teamID string ")}
        self.assertEqual(len(teams), 1, calls)
        self.assertEqual(self.last_build().split()[0], BUILD)
        return {"ASC_KEY_ID": words[words.index("-authenticationKeyID") + 1],
                "ASC_ISSUER_ID": words[words.index("-authenticationKeyIssuerID") + 1],
                "APPLE_TEAM_ID": teams.pop(),
                "key file": os.path.basename(words[words.index("-authenticationKeyPath") + 1])}

    def stopped(self, *arguments, **changes):
        """Runs the script where it has to stop before building; returns the one line it said."""
        code, said, calls = self.bare(*arguments, **changes)
        self.assertNotEqual(code, 0, said)
        self.assertEqual(calls, [], said)
        self.assertIsNone(self.last_build())
        self.assertFalse(os.path.exists(self.out), "it stopped only after it began to build")
        (line,) = said.splitlines()
        self.assertTrue(line.startswith("==> "), line)
        return line

    def from_the_notes(self):
        return {"ASC_KEY_ID": NOTED["key_id"], "ASC_ISSUER_ID": NOTED["issuer"], "APPLE_TEAM_ID": NOTED["team_id"],
                "key file": "AuthKey_%s.p8" % NOTED["key_id"]}

    def test_one_command_is_enough_after_the_helpers_first_build(self):
        self.helper_notes()
        self.assertEqual(self.used("--work", self.work), self.from_the_notes())
        self.assertEqual(self.used("--work=" + self.work), self.from_the_notes())
        # A folder that is not a full path is meant from where the command was typed.
        self.assertEqual(self.used("--work", "work"), self.from_the_notes())

    def test_the_notes_are_looked_for_next_to_the_helper_when_nobody_says_where(self):
        beside = os.path.join(self.tree, "scripts", "setup")
        self.note("config.json", NOTED, beside)
        self.assertEqual(self.used(), self.from_the_notes())

    def test_notes_from_before_the_helper_kept_the_team_in_config_json(self):
        # What the first build of this app left: the team only in status.json.
        self.note("config.json", {"issuer": NOTED["issuer"], "key_id": NOTED["key_id"], "build": "202612201829", "commit": None})
        self.note("status.json", {"steps": {"key": "done"}, "finished": True, "team_id": OLD_TEAM, "app_id": "123"})
        self.assertEqual(self.used("--work", self.work), dict(self.from_the_notes(), APPLE_TEAM_ID=OLD_TEAM))

    def test_config_json_is_believed_before_the_other_notes(self):
        self.helper_notes()
        self.team_notes(TEAM_WIDE)
        self.note("status.json", {"team_id": OLD_TEAM})
        self.assertEqual(self.used("--work", self.work), self.from_the_notes())

    def test_each_value_is_taken_from_the_other_notes_when_config_json_lacks_it(self):
        self.team_notes(TEAM_WIDE)
        self.note("status.json", {"team_id": OLD_TEAM})
        elsewhere = {"ASC_KEY_ID": TEAM_WIDE["key_id"], "ASC_ISSUER_ID": TEAM_WIDE["issuer"], "APPLE_TEAM_ID": OLD_TEAM}
        for name, note in NAMES.items():
            self.note("config.json", {key: value for key, value in NOTED.items() if key != note})
            want = dict(self.from_the_notes(), **{name: elsewhere[name]})
            want["key file"] = "AuthKey_%s.p8" % want["ASC_KEY_ID"]
            self.assertEqual(self.used("--work", self.work), want, name)
        # And all three at once, from a work folder without a config.json.
        os.unlink(os.path.join(self.work, "config.json"))
        self.assertEqual(self.used("--work", self.work), dict(elsewhere, **{"key file": "AuthKey_%s.p8" % TEAM_WIDE["key_id"]}))

    def test_the_environment_wins_over_the_notes(self):
        self.helper_notes()
        self.team_notes(TEAM_WIDE)
        self.assertEqual(self.used("--work", self.work, **TYPED), dict(TYPED, **{"key file": "AuthKey_%s.p8" % TYPED["ASC_KEY_ID"]}))
        for name, value in TYPED.items():
            want = dict(self.from_the_notes(), **{name: value})
            want["key file"] = "AuthKey_%s.p8" % want["ASC_KEY_ID"]
            self.assertEqual(self.used("--work", self.work, **{name: value}), want, name)
        # A variable that is there but empty says nothing, as before.
        self.assertEqual(self.used("--work", self.work, APPLE_TEAM_ID=""), self.from_the_notes())

    def test_with_all_three_in_the_environment_the_notes_are_not_even_opened(self):
        # The helper's first build runs the script this way, and so did every build before --work.
        os.unlink(os.path.join(self.tree, "scripts", "setup", "notes.py"))
        self.note("config.json", "{ not json")
        code, said, calls = self.send("--work", self.work)
        self.assertEqual(code, 0, said)
        self.assertNotIn("notes.py", said)
        self.assertIn(" -authenticationKeyID KEY1234567 -authenticationKeyIssuerID issuer", uploads(calls)[0])
        self.assertIn(" DEVELOPMENT_TEAM=TEAM123456 ", archives(calls)[0])

    def test_nothing_found_stops_before_building_and_says_both_ways_out(self):
        for arguments in ((), ("--work", self.work), ("--work", os.path.join(self.top, "no-such-folder"))):
            line = self.stopped(*arguments)
            self.assertIn("ASC_KEY_ID, ASC_ISSUER_ID, APPLE_TEAM_ID", line)
            self.assertIn("in the environment", line)
            self.assertIn("--work <the setup helper's work folder>", line)
            self.assertIn(arguments[1] if arguments else os.path.join(self.tree, "scripts", "setup"), line)

    def test_only_what_is_missing_is_named(self):
        self.note("config.json", {"issuer": NOTED["issuer"], "key_id": NOTED["key_id"]})
        line = self.stopped("--work", self.work)
        self.assertIn("Not known: APPLE_TEAM_ID.", line)
        self.assertNotIn("ASC_", line)
        line = self.stopped("--work", os.path.join(self.top, "no-such-folder"), ASC_KEY_ID=TYPED["ASC_KEY_ID"])
        self.assertIn("Not known: ASC_ISSUER_ID, APPLE_TEAM_ID.", line)

    def test_damaged_notes_say_nothing(self):
        damaged = ("", "{ not json", "[1, 2]", '"just a word"', "null",
                   # A value that is not one plain word is not a value: it would become an argument.
                   json.dumps({"key_id": 12, "issuer": ["x"], "team_id": None}),
                   json.dumps({"key_id": "two words", "issuer": "$(touch %s/made)" % self.top, "team_id": "A\nASC_KEY_ID=x"}))
        for text in damaged:
            for name in ("config.json", "status.json"):
                self.note(name, text)
            self.team_notes(text)
            line = self.stopped("--work", self.work)
            self.assertIn("ASC_KEY_ID, ASC_ISSUER_ID, APPLE_TEAM_ID", line, text)
        self.assertFalse(os.path.exists(os.path.join(self.top, "made")))
        # A damaged config.json does not hide what the other notes say.
        self.team_notes(TEAM_WIDE)
        self.note("status.json", {"team_id": OLD_TEAM})
        self.assertEqual(self.used("--work", self.work)["APPLE_TEAM_ID"], OLD_TEAM)

    def test_what_is_not_an_option_stops_with_how_to_call_it(self):
        self.helper_notes()
        for arguments in (("--nope",), ("--work", self.work, "extra"), ("--work",), ("--work", ""), ("--work=",), (self.work,)):
            line = self.stopped(*arguments)
            self.assertIn("Usage: scripts/testflight_local.sh [--work <the setup helper's work folder>]", line, arguments)
        code, said, calls = self.bare("--help")
        self.assertEqual((code, calls), (0, []))
        self.assertIn("Usage: ", said)

    def test_a_missing_key_file_is_named_without_the_key_id(self):
        self.helper_notes()
        os.unlink(os.path.join(self.keys, "AuthKey_%s.p8" % NOTED["key_id"]))
        self.assertIn("There is no key file at %s." % os.path.join(self.keys, "AuthKey_<key id>.p8"), self.stopped("--work", self.work))
        # A key somewhere else is the caller's own path, said as given.
        self.assertIn("There is no key file at /nowhere/key.p8.", self.stopped("--work", self.work, ASC_KEY_PATH="/nowhere/key.p8"))

    def test_the_values_are_never_printed(self):
        # Every run in this class is checked for them (see bare); these are the runs with the most to say.
        self.helper_notes()
        self.team_notes(TEAM_WIDE)
        code, said, _ = self.bare("--work", self.work)
        self.assertEqual(code, 0, said)
        self.assertIn("was sent to Apple", said)
        # Xcode names the team, the key and the issuer in a refusal; what is passed on does not.
        refusal = 'No Account for Team "%(team_id)s" with key %(key_id)s of %(issuer)s' % NOTED
        code, said, calls = self.bare("--work", self.work, STUB_EXPORT="fail", STUB_REFUSAL=refusal)
        self.assertNotEqual(code, 0)
        self.assertEqual(len(uploads(calls)), 2)
        self.assertIn('No Account for Team "<team id>" with key <key id> of <issuer id>', said)

    def test_the_guards_hold_when_the_values_come_from_the_notes(self):
        self.helper_notes()
        code, said, calls = self.bare("--work", self.work, STUB_BUNDLE_ID="com.example.old")
        self.assertNotEqual(code, 0)
        self.assertEqual(uploads(calls), [])
        self.assertIn("Nothing was sent", said)
        self.assertIsNone(self.last_build())
        self.write("SOURCE_COMMIT", COMMIT + "\n")
        code, said, calls = self.bare("--work", self.work)
        self.assertEqual(code, 0, said)
        self.assertEqual(self.last_build(), "%s %s\n" % (BUILD, COMMIT))


if __name__ == "__main__":
    unittest.main()
