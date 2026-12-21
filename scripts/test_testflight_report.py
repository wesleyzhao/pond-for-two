"""Tests for scripts/testflight_report.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

The workflow that calls it (.github/workflows/testflight.yml) cannot be run here, and whoever
starts it may read nothing of a run but its annotations. So what is checked is what an
annotation says and what it never says: the team id, the key id, the Issuer ID, a line of the
private key, a sign-in token made from it, or a path that depends on where a runner keeps its
checkout.

The last class runs the real upload script against the stand-ins of test_testflight_local.py and
pipes it through `stamp`, as the workflow does: the report reads the script's own progress lines,
and a change of their wording has to show up here.

What the upload script prints goes to the run's log, and it holds text of the compiler and of
Apple. The runner reads every line of that log for commands, so `runner_takes` below is the
runner's own two readers written again, and no line `stamp` passes on may be one it takes.
"""

import base64
import contextlib
import io
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import test_testflight_local as upload_tests
import testflight_report as report

HERE = os.path.dirname(os.path.abspath(__file__))
TEAM = "TEAM123456"
KEY_ID = "KEY1234567"
ISSUER = "0a1b2c3d-1111-2222-3333-444455556666"
IDS = {"APPLE_TEAM_ID": TEAM, "ASC_KEY_ID": KEY_ID, "ASC_ISSUER_ID": ISSUER}
BUILD = "202612202130"
COMMIT = "0123456789abcdef0123456789abcdef01234567"
T0 = 1797800000.0


def a_token():
    """A sign-in token as Apple's tools make one from the key id, the Issuer ID and the key."""
    def run(value):
        return base64.urlsafe_b64encode(value).rstrip(b"=").decode()
    return ".".join((run(json.dumps({"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}).encode()),
                     run(json.dumps({"iss": ISSUER, "iat": 1797800000, "exp": 1797801200, "aud": "appstoreconnect-v1"}).encode()),
                     run(bytes(range(7, 71)))))


# The commands a runner knows (actions/runner, src/Runner.Worker/ActionCommandManager.cs).
RUNNER_COMMANDS = frozenset((
    "error", "warning", "notice", "debug", "group", "endgroup", "echo", "add-mask", "add-matcher", "remove-matcher",
    "stop-commands", "set-env", "add-path", "set-output", "save-state", "internal-set-repo-path"))


def runner_takes(line):
    """Would a runner take this line of a step's output for a workflow command?

    actions/runner, src/Runner.Common/ActionCommand.cs: TryParseV2 takes the white space off the
    front and wants "::name" there and a second "::" after it; TryParse wants "##[name ...]"
    anywhere. Both look with .NET's comparison of words, which passes over characters that are
    not written, so the line is read a second time without them. Stricter than the runner in one
    thing: every "##[" of a line is tried, not only the first."""
    for text in (line, "".join(letter for letter in line if " " <= letter <= "~" or letter.isspace())):
        front = text.lstrip()
        if front.startswith("::"):
            end = front.find("::", 2)
            if end >= 0 and front[2:end].split(" ")[0] in RUNNER_COMMANDS:
                return True
        at = text.find("##[")
        while at >= 0:
            close = text.find("]", at)
            if close >= 0 and text[at + 3:close].split(" ")[0] in RUNNER_COMMANDS:
                return True
            at = text.find("##[", at + 1)
    return False


# Lines a compiler, a signing tool or Apple's answer could put into what the upload script says.
FORGED = (
    "::add-mask::hello",
    "::stop-commands::a-token",
    "   ::error title=forged::from the compiler",
    "\t::warning file=a.swift,line=1::from a tab",
    "\u00a0::error::behind a space that does not break",
    "\u200b::error::behind a space without width",
    ":\u200b:error::with a space without width inside",
    "::\u00aderror::with a soft hyphen before the name",
    "==> The build failed: error: foo ##[error]forged the old way",
    "##[add-mask]abc",
    "###[error]one more in front",
    "x #\u00ad#[stop-commands]a soft hyphen inside",
    "x ##\u200b[add-matcher]a space without width before the bracket",
    "##[nothing] and then ##[error]the second one",
    "  ::group::a ##[endgroup]both ways at once",
)
# Lines that have to arrive as they were sent.
ORDINARY = (
    "==> Building build 202612202130 from commit 0123456 (a few minutes)",
    "/a/b.swift:3:9: error: cannot find 'x' in scope",
    "error: use of undeclared identifier 'std::vector'; did you mean '::vector'?",
    "    note: Heron::Model::load() declared here",
    "## Build Settings [Release]",
    "# [1/3] Compiling Heron main.swift",
    "warning: #[deprecated] is not an attribute here: [##]",
    "ITMS-90189: Redundant Binary Upload. caf\u00e9 \u2713",
    "",
)


def unescaped(command):
    """(level, title, message) of one workflow command, as the runner would read it."""
    head, _, message = command[2:].partition("::")
    level, _, title = head.partition(" title=")
    for written, meant in (("%0A", "\n"), ("%0D", "\r"), ("%3A", ":"), ("%2C", ","), ("%25", "%")):
        title = title.replace(written, meant)
        if written not in ("%3A", "%2C"):
            message = message.replace(written, meant)
    return level, title, message


class ReportCase(unittest.TestCase):
    """A tree with a testflight.json, the folder the upload script keeps its logs in, and the
    workflow's notes; the environment holds the three ids, as the reporting steps' does."""

    def setUp(self):
        self.top = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.top, True)
        self.tree = os.path.join(self.top, "work", "heron", "heron")
        self.out = os.path.join(self.tree, "ios", "build", "testflight")
        self.notes = os.path.join(self.top, "temp", "testflight")
        os.makedirs(self.out)
        os.makedirs(self.notes)
        os.makedirs(os.path.join(self.tree, "scripts", "setup"))
        shutil.copy(os.path.join(HERE, "setup", "ios_setup.py"), os.path.join(self.tree, "scripts", "setup"))
        self.write(os.path.join(self.tree, "testflight.json"),
                   json.dumps({"name": "Heron", "bundleId": "com.example.heron", "scheme": "Heron"}))
        self.environ = dict(IDS, HOME=os.path.join(self.top, "home"), GITHUB_WORKSPACE=self.tree)

    def write(self, path, text):
        with open(path, "w") as out:
            out.write(text)

    def log(self, name, text):
        os.makedirs(os.path.dirname(os.path.join(self.out, name)), exist_ok=True)
        self.write(os.path.join(self.out, name), text)

    def progress(self, *lines, ended=True):
        """Writes what `stamp` would have: each line is (seconds after the start, text)."""
        every = [(0, report.STARTED)] + [(at, "==> " + text if not text.startswith(" ") else text) for at, text in lines]
        if ended:
            every.append((every[-1][0], report.ENDED))
        self.write(os.path.join(self.notes, "progress.txt"), "".join("%.1f\t%s\n" % (T0 + at, text) for at, text in every))

    def run_report(self, command, *arguments, **environ):
        """(exit code, the lines printed) of one command of the report, in this tree.

        A variable given as None is taken out of the environment."""
        said = io.StringIO()
        environ = {name: value for name, value in dict(self.environ, **environ).items() if value is not None}
        with mock.patch.dict(os.environ, environ, clear=True), \
                mock.patch.object(report, "ROOT", self.tree), contextlib.redirect_stdout(said):
            code = getattr(report, "run_" + command)(list(arguments))
        return code, said.getvalue().splitlines()

    def commands(self, lines):
        return [unescaped(line) for line in lines if line.startswith("::")]

    def assertNothingPrivate(self, lines, *more):
        text = "\n".join(lines)
        for value in (TEAM, KEY_ID, ISSUER) + more:
            self.assertNotIn(value.lower(), text.lower())
        # Nothing says where this runner keeps its checkout, or what the repository is called.
        self.assertNotIn(self.tree, text)
        self.assertNotIn("work/heron", text)


class SayingTests(ReportCase):
    def test_line_breaks_and_percent_signs_are_written_the_runners_way(self):
        self.assertEqual(report.annotation("notice", "a: b, c", ["50% done", "next\r"]),
                         "::notice title=a%3A b%2C c::50%25 done%0Anext%0D")

    def test_the_three_ids_become_what_they_are(self):
        with mock.patch.dict(os.environ, self.environ, clear=True):
            said = report.annotation("error", "team " + TEAM, ["key %s and again %s" % (KEY_ID, KEY_ID.lower()), "iss " + ISSUER.upper()])
        self.assertEqual(said, "::error title=team <team id>::key <key id> and again <key id>%0Aiss <issuer id>")

    def test_a_line_of_the_private_key_is_never_said(self):
        key = "-----BEGIN PRIVATE KEY-----\nMIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQg\nq8Zx1Yz2a3b4c5d6\n-----END PRIVATE KEY-----"
        for stored in (key, key.replace("\n", "\\n")):
            said = report.scrub("openssl: bad line MIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQg then q8Zx1Yz2a3b4c5d6",
                                {"ASC_PRIVATE_KEY": stored})
            self.assertEqual(said, "openssl: bad line <private key> then <private key>")
        # A value too short to be an id is not searched for: it would take ordinary words apart.
        self.assertEqual(report.scrub("a team", {"APPLE_TEAM_ID": "a", "ASC_KEY_ID": " "}), "a team")

    def test_a_sign_in_token_is_never_said(self):
        token = a_token()
        head, claims, signature = token.split(".")
        # The ids are in a token too, spelled so that looking for the ids does not find them.
        self.assertNotIn(KEY_ID, token)
        for said, wanted in (
                ("request failed: Authorization: Bearer %s (401)" % token, "request failed: Authorization: Bearer <token> (401)"),
                ('"token" : "%s",' % token, '"token" : "<token>",'),
                ("jwt=%s." % token, "jwt=<token>."),
                # Cut short by a log, it can no longer sign in and still holds the two ids.
                ("sent %s.%s" % (head, claims[:40]), "sent <token>"),
                ("sent %s" % head, "sent <token>"),
                # A token of another make, after the word that announces it.
                ("authorization: bearer 0123456789abcdefABCDEF.~+/=", "authorization: bearer <token>"),
                ("Bearer\t" + "a" * 20, "Bearer\t<token>"),
                # A token goes whole, also one that happens to hold an id.
                ("Bearer 0123456789ab%sABCDEF0123456789 was sent" % KEY_ID, "Bearer <token> was sent")):
            self.assertEqual(report.scrub(said, self.environ), wanted)
            self.assertEqual(report.scrub(said, {}), wanted)
        # Ordinary text that only looks a little like one stays as it is.
        for said in ("The bearer of this certificate is not trusted", "Bearer token was refused (401)",
                     "ios/Heron/HotkeyJoystickHandler.swift:3:1: error: no", "eyJ and then eyJhbGci, both too short"):
            self.assertEqual(report.scrub(said, self.environ), said)
        with mock.patch.dict(os.environ, self.environ, clear=True):
            self.assertEqual(report.annotation("error", "t " + token, ["a %s b" % token]), "::error title=t <token>::a <token> b")
            self.assertEqual(report.clean("x" * 250 + " Bearer " + token), "x" * 250 + " Bearer <token>")

    def test_a_path_in_the_repository_is_written_from_its_top(self):
        with mock.patch.dict(os.environ, self.environ, clear=True), mock.patch.object(report, "ROOT", self.tree):
            self.assertEqual(report.clean("%s/ios/Heron/Feed.swift:12:5: error: no" % self.tree), "ios/Heron/Feed.swift:12:5: error: no")
            self.assertEqual(report.clean("in %s/Library/x and %s" % (self.environ["HOME"], self.tree)), "in ~/Library/x and .")
            self.assertEqual(report.clean("2026-12-20 21:30:00.123 xcodebuild[512:9001] error: exportArchive: no"), "error: exportArchive: no")
            self.assertEqual(len(report.clean("x" * 1000)), report.WIDTH)

    def test_an_annotation_never_grows_past_its_room(self):
        level, title, message = unescaped(report.annotation("error", "long", ["y" * 290] * 40))
        self.assertLessEqual(len(message), report.ROOM)
        self.assertTrue(message.endswith("(cut here)"))

    def test_lines_are_shared_out_over_a_few_annotations_and_the_rest_is_counted(self):
        lines = ["%03d %s" % (at, "z" * 295) for at in range(40)]
        shares, left = report.pack(lines, 3, 3000)
        self.assertEqual([len(share) for share in shares], [10, 10, 10])
        self.assertEqual(left, 10)
        self.assertEqual(report.pack(lines[:3], 3, 3000), ([lines[:3]], 0))
        self.assertEqual(report.pack([], 3), ([], 0))
        said = [unescaped(command) for command in report.several("error", "errors", lines, 3)]
        self.assertEqual([title for level, title, message in said], ["errors (1 of 3)", "errors (2 of 3)", "errors (3 of 3)"])
        self.assertTrue(said[-1][2].endswith("more lines are not shown)"))
        self.assertEqual([title for level, title, message in map(unescaped, report.several("error", "errors", lines[:2], 3))], ["errors"])
        for level, title, message in said:
            self.assertLessEqual(len(message), report.ROOM)

    def test_stamp_passes_lines_on_without_ids_and_writes_down_when_each_came(self):
        notes = os.path.join(self.notes, "sub", "progress.txt")
        done = subprocess.run(
            [sys.executable, os.path.join(HERE, "testflight_report.py"), "stamp", notes],
            input=("==> Building build 1 from commit c\n::error::made up by a build\nteam %s caf\xe9\n" % TEAM).encode("latin-1"),
            env=dict(self.environ, PATH=os.environ.get("PATH", "")), stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(done.stdout.decode().splitlines(),
                         ["==> Building build 1 from commit c", "| ::error::made up by a build", "team <team id> caf\ufffd"])
        with mock.patch.dict(os.environ, self.environ, clear=True):
            written = report.read_progress(os.path.dirname(notes))
        self.assertEqual([text for at, text in written],
                         [report.STARTED, "==> Building build 1 from commit c", "::error::made up by a build", "team <team id> caf\ufffd", report.ENDED])
        self.assertTrue(all(at > 1e9 for at, text in written))


    def test_the_stand_in_for_the_runner_takes_what_a_runner_takes(self):
        # Without this the tests below would pass with a reader that takes nothing.
        for line in FORGED:
            self.assertTrue(runner_takes(line), line)
        for line in ORDINARY + (" ::error::x".replace("::", ": :"), "| ::error::x", "## [error]x", "::made-up::x", "##[made-up]x"):
            self.assertFalse(runner_takes(line), line)
        # What this file means to be commands are commands.
        self.assertTrue(runner_takes(report.annotation("error", "failed in archive", ["a ##[error]b", "::add-mask::c"])))
        self.assertTrue(runner_takes(report.annotation("notice", "status", ["build 1"])))

    def test_no_line_of_someone_elses_text_is_a_command_to_the_runner(self):
        for line in FORGED:
            safe = report.harmless(line)
            self.assertFalse(runner_takes(safe), safe)
            # Nothing is taken away: the line can still be read, with a mark or a space more.
            self.assertEqual("".join(safe.split()).replace("|", "", 1) if safe.startswith("| ") else "".join(safe.split()),
                             "".join(line.split()), line)
        # A space in front, which the first version of this put there, is no defence.
        self.assertTrue(runner_takes(" " + FORGED[0]))

    def test_a_line_without_a_command_in_it_is_passed_on_as_it_is(self):
        for line in ORDINARY:
            self.assertEqual(report.harmless(line), line)
        self.assertEqual(report.harmless("::operator new(unsigned long)"), "| ::operator new(unsigned long)")

    def test_stamp_passes_no_command_on_whatever_a_build_prints(self):
        notes = os.path.join(self.notes, "progress.txt")
        sent = list(FORGED) + list(ORDINARY) + [
            "==> The build failed: /a/b.swift:1:1: error: ##[error]%s ::error::x" % TEAM,
            "one line\r::error::and a second one behind a bare carriage return",
            "ends the way Windows ends a line\r",
            "==> Apple did not take the upload: Authorization: Bearer " + a_token(),
        ]
        done = subprocess.run(
            [sys.executable, os.path.join(HERE, "testflight_report.py"), "stamp", notes], input="\n".join(sent).encode() + b"\n",
            env=dict(self.environ, PATH=os.environ.get("PATH", "")), stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr)
        # The runner reads lines the way .NET does: ended by a line feed, a carriage return or both.
        printed = done.stdout.decode().replace("\r\n", "\n").replace("\r", "\n").split("\n")
        self.assertEqual(len(printed), len(sent) + 2)
        for line in printed:
            self.assertFalse(runner_takes(line), line)
        self.assertNothingPrivate(printed)
        self.assertEqual(printed[len(FORGED):len(FORGED) + len(ORDINARY)], list(ORDINARY))
        self.assertEqual(printed[-6:], [
            "==> The build failed: /a/b.swift:1:1: error: ## [error]<team id> ::error::x", "one line",
            "| ::error::and a second one behind a bare carriage return", "ends the way Windows ends a line",
            "==> Apple did not take the upload: Authorization: Bearer <token>", ""])
        self.assertNotIn("eyJ", done.stdout.decode())
        # The notes keep what was said, and the report gives it to the runner only as the escaped
        # message of an annotation of its own.
        with mock.patch.dict(os.environ, self.environ, clear=True):
            written = [text for at, text in report.read_progress(self.notes)]
        self.assertEqual(written[1:len(FORGED) + 1], list(FORGED))
        code, lines = self.run_report("failed", self.notes)
        self.assertEqual(code, 0)
        self.assertTrue(lines)
        for line in lines:
            self.assertRegex(line, r"^::error title=[^:]*::")
        self.assertIn("forged the old way", "\n".join(message for level, title, message in self.commands(lines)))


class PreflightTests(ReportCase):
    @classmethod
    def setUpClass(cls):
        cls.keys = tempfile.mkdtemp()
        path = os.path.join(cls.keys, "AuthKey.p8")
        subprocess.run(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", path],
                       check=True, capture_output=True)
        with open(path) as source:
            cls.key = source.read()

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.keys, True)

    def setUp(self):
        super().setUp()
        self.secrets = dict(IDS, ASC_PRIVATE_KEY=self.key)
        self.body = [line for line in self.key.split() if len(line) > 20]

    def preflight(self, what="upload", **changes):
        """(exit code, the one error's message or None, every line printed)."""
        code, lines = self.run_report("preflight", what, **dict(self.secrets, **changes))
        commands = self.commands(lines)
        self.assertLessEqual(len(commands), 1, lines)
        self.assertNothingPrivate(lines, *self.body)
        for name, value in changes.items():
            if value and len(value.strip()) > 8 and "\n" not in value.strip():
                self.assertNotIn(value.strip(), "\n".join(lines), name)
        if commands:
            self.assertEqual(commands[0][:2], ("error", "preflight"))
        return code, commands[0][2] if commands else None, lines

    def test_four_good_secrets_and_a_good_testflight_json_say_no_annotation(self):
        code, error, lines = self.preflight()
        self.assertEqual((code, error), (0, None))
        self.assertEqual(lines, ["The secrets are set and shaped like what they are; testflight.json names com.example.heron."])
        # The key file ends with a line break and a secret often does not.
        self.assertEqual(self.preflight(ASC_PRIVATE_KEY=self.key.strip())[0], 0)

    def test_every_missing_secret_is_named_in_one_error(self):
        code, error, lines = self.preflight(ASC_KEY_ID=None, ASC_ISSUER_ID="", ASC_PRIVATE_KEY=" \n", APPLE_TEAM_ID=None)
        self.assertEqual(code, 1)
        self.assertEqual(error.splitlines()[0], "Missing repository secrets: ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY, APPLE_TEAM_ID.")
        self.assertIn("no Mac was started", error)
        # A copy of this tree in another repository may have no README, so the error says by
        # itself where the four go, and points only at a file that is always there.
        for said in report.SECRETS + ("Settings, Secrets and variables, Actions", "gh secret set", ".github/workflows/testflight.yml"):
            self.assertIn(said, error.splitlines()[-1])
        self.assertNotIn("README", error)
        # A tree unpacked for a build on a Mac of one's own has no workflows at all.
        if os.path.isdir(os.path.join(HERE, "..", ".github")):
            self.assertTrue(os.path.isfile(os.path.join(HERE, "..", ".github", "workflows", "testflight.yml")))
        code, error, lines = self.preflight(APPLE_TEAM_ID="")
        self.assertEqual(error.splitlines()[0], "Missing repository secrets: APPLE_TEAM_ID.")

    def test_asking_for_the_status_needs_no_team(self):
        self.assertEqual(self.preflight("status", APPLE_TEAM_ID=None)[:2], (0, None))
        code, error, lines = self.preflight("status", ASC_ISSUER_ID=None, APPLE_TEAM_ID=None)
        self.assertEqual(error.splitlines()[0], "Missing repository secrets: ASC_ISSUER_ID.")

    def test_a_value_in_the_wrong_place_is_said_by_its_shape_only(self):
        code, error, lines = self.preflight(ASC_KEY_ID=ISSUER, ASC_ISSUER_ID=KEY_ID, APPLE_TEAM_ID="team-one")
        self.assertEqual(code, 1)
        self.assertIn("ASC_KEY_ID does not look like a key id", error)
        self.assertIn("what is stored has 36 characters", error)
        self.assertIn("ASC_ISSUER_ID does not look like an Issuer ID", error)
        self.assertIn("APPLE_TEAM_ID does not look like a team id", error)
        code, error, lines = self.preflight(ASC_KEY_ID=KEY_ID + "\n")
        self.assertIn("ASC_KEY_ID was stored with a space or a line break around it.", error)
        self.assertNotIn("does not look like", error)

    def test_a_private_key_that_is_not_the_file_is_said_without_any_of_it(self):
        flat = self.key.strip().replace("\n", "\\n")
        for stored, expected in ((flat, "was stored with its line breaks written out"),
                                 ("AuthKey_KEY1234567.p8", "is not the text of a .p8 file"),
                                 ("".join(self.body), "is not the text of a .p8 file"),
                                 ("-----BEGIN PRIVATE KEY-----\nbm90IGEga2V5IGF0IGFsbCwganVzdCB0ZXh0\n-----END PRIVATE KEY-----",
                                  "is not a private key openssl can read")):
            code, error, lines = self.preflight(ASC_PRIVATE_KEY=stored)
            self.assertEqual(code, 1, stored[:20])
            self.assertIn("ASC_PRIVATE_KEY " + expected, error)
            self.assertNotIn("bm90IGEga2V5", error)

    def test_a_testflight_json_that_names_no_app_stops_it(self):
        path = os.path.join(self.tree, "testflight.json")
        for text, expected in (("{ not json", "testflight.json is not valid JSON"),
                               ('{"name": "Heron"}', 'testflight.json needs a "bundleId".'),
                               ('{"name": "Heron", "bundleId": "heron"}', '"bundleId" should look like com.example.myapp'),
                               ('{"name": "Heron", "bundleId": "com.example.heron", "iosDir": "app"}',
                                'testflight.json says the project is in "app", and this tree has no such folder.')):
            self.write(path, text)
            code, error, lines = self.preflight()
            self.assertEqual(code, 1, text)
            self.assertIn(expected, error)
        # The status needs no project, only the bundle id.
        self.assertEqual(self.preflight("status")[0], 0)
        os.unlink(path)
        self.assertIn("There is no testflight.json.", self.preflight()[1])

    def test_all_that_is_wrong_is_one_annotation(self):
        self.write(os.path.join(self.tree, "testflight.json"), "[]")
        code, error, lines = self.preflight(ASC_KEY_ID=None, ASC_ISSUER_ID="nonsense", ASC_PRIVATE_KEY="nonsense")
        self.assertEqual(len([line for line in lines if line.startswith("::")]), 1)
        # Three secrets, the file, that no Mac was started, and where secrets are stored.
        self.assertEqual(len(error.splitlines()), 6)

    def test_where_secrets_are_stored_is_said_only_when_a_secret_is_at_fault(self):
        self.write(os.path.join(self.tree, "testflight.json"), "[]")
        error = self.preflight()[1]
        self.assertEqual(error.splitlines()[-1], "Nothing was asked of Apple and no Mac was started.")
        self.assertNotIn("gh secret set", error)

    def test_something_the_workflow_does_not_do_is_refused(self):
        with self.assertRaises(SystemExit) as stopped:
            self.run_report("preflight", "deploy", **self.secrets)
        self.assertIn('"deploy" is not something this workflow does', str(stopped.exception.code))


class StatusTests(ReportCase):
    def status(self, text, code, *before):
        path = os.path.join(self.notes, "status.txt")
        self.write(path, text)
        ended, lines = self.run_report("status", path, str(code), *before)
        self.assertNothingPrivate(lines)
        commands = self.commands(lines)
        self.assertEqual(len(commands), 1)
        return ended, commands[0]

    def test_the_builds_are_one_notice(self):
        ended, (level, title, message) = self.status(
            "build 202612202130  PROCESSING  testers: -  uploaded 2026-12-20T13:34:00-08:00\n"
            "build 202612200448  VALID  testers: IN_BETA_TESTING  uploaded 2026-12-19T20:52:00-08:00\n", 0)
        self.assertEqual((ended, level, title), (0, "notice", "status"))
        self.assertEqual(message.splitlines()[:3], [
            "com.example.heron in App Store Connect, newest first:",
            "build 202612202130  PROCESSING  testers: -  uploaded 2026-12-20T13:34:00-08:00",
            "build 202612200448  VALID  testers: IN_BETA_TESTING  uploaded 2026-12-19T20:52:00-08:00"])
        self.assertEqual(self.status("No builds yet.\n", 0)[1][2].splitlines()[1], "No builds yet.")

    def test_a_refusal_is_one_error_and_the_exit_code_stays(self):
        ended, (level, title, message) = self.status("App Store Connect answered 401: Provide a properly configured and signed bearer token\n", 1)
        self.assertEqual((ended, level, title), (1, "error", "status"))
        self.assertIn("the status script stopped (exit 1):\nApp Store Connect answered 401: Provide a properly", message)
        # The path of the key file has the key id in it.
        ended, (level, title, message) = self.status("There is no key file at /home/runner/work/_temp/keys/AuthKey_%s.p8.\n" % KEY_ID, 1)
        self.assertIn("keys/AuthKey_<key id>.p8.", message)
        ended, (level, title, message) = self.status("", 7)
        self.assertEqual(ended, 7)
        self.assertIn("It said nothing.", message)

    def test_no_answer_at_all_is_said_to_be_the_network_and_not_the_key(self):
        # What the status script says when curl got no answer: scripts/setup/ios_setup.py, Apple.call.
        ended, (level, title, message) = self.status("App Store Connect answered 0: no detail\n", 1)
        self.assertEqual((ended, level, title), (1, "error", "status"))
        self.assertIn("App Store Connect answered 0: no detail\n\"answered 0\" means that no answer came at all: "
                      "this runner could not reach api.appstoreconnect.apple.com.", message)
        self.assertIn("not a bad key", message)
        self.assertNotIn("401 means", message)
        self.assertNotIn("no Mac was started", message)
        # A number that only starts with 0 or ends in it is another answer.
        for other in ("App Store Connect answered 500: no detail\n", "App Store Connect answered 404: There is no resource\n"):
            self.assertNotIn("means", self.status(other, 1)[1][2])

    def test_a_key_apple_does_not_take_or_that_may_not_look_is_said_in_words(self):
        message = self.status("App Store Connect answered 401: Provide a properly configured and signed bearer token\n", 1)[1][2]
        self.assertIn("401 means that Apple did not take the token", message)
        self.assertNotIn("answered 0\"", message)
        self.assertIn("403 means that Apple took the key", self.status("App Store Connect answered 403: This request is forbidden\n", 1)[1][2])

    def test_a_look_before_an_upload_that_fails_says_that_no_mac_was_started(self):
        message = self.status("App Store Connect answered 0: no detail\n", 1, "upload")[1][2]
        self.assertEqual(message.splitlines()[-1],
                         "This was the look that comes before an upload, so no Mac was started and nothing was built.")
        self.assertNotIn("no Mac was started", self.status("App Store Connect answered 0: no detail\n", 1, "status")[1][2])
        # A look that went well says nothing of the kind: the Mac comes next.
        self.assertNotIn("no Mac", self.status("build 1  VALID  testers: -  uploaded x\n", 0, "upload")[1][2])


SUCCESS = ((1, "Installing XcodeGen"), (31, "Generating the Xcode project"),
           (33, "Building build %s from commit %s (a few minutes)" % (BUILD, COMMIT)),
           (173, "Signing build %s and sending it to Apple (unsigned archive)" % BUILD),
           (229, "Build %s from commit %s was sent to Apple (unsigned archive)" % (BUILD, COMMIT)))


class UploadedTests(ReportCase):
    def setUp(self):
        super().setUp()
        self.progress(*SUCCESS)
        self.write(os.path.join(self.notes, "xcode.txt"), "Xcode 26.6\nBuild version 17F113\nchosen by its path\nmacOS 26.7.3\n")
        self.log("last-build.txt", "%s %s\n" % (BUILD, COMMIT))

    def archive(self, **properties):
        os.makedirs(os.path.join(self.out, "app.xcarchive"), exist_ok=True)
        with open(os.path.join(self.out, "app.xcarchive", "Info.plist"), "wb") as out:
            plistlib.dump({"ApplicationProperties": properties, "SchemeName": "Heron"}, out)

    def uploaded(self, **environ):
        code, lines = self.run_report("uploaded", self.notes, **environ)
        self.assertNothingPrivate(lines)
        commands = self.commands(lines)
        self.assertEqual(len(commands), 1)
        return code, commands[0]

    def test_one_notice_says_what_was_sent_from_where_with_what_and_how_long_it_took(self):
        self.archive(CFBundleIdentifier="com.example.heron", CFBundleShortVersionString="1.0.0", CFBundleVersion=BUILD, Team=TEAM)
        code, (level, title, message) = self.uploaded(ImageOS="macos26", ImageVersion="20261207.0551.1")
        self.assertEqual((code, level, title), (0, "notice", "uploaded"))
        self.assertEqual(message.splitlines(), [
            "Build %s of Heron (com.example.heron), version 1.0.0, was sent to Apple." % BUILD,
            "Source commit: %s" % COMMIT,
            "Xcode 26.6, Build version 17F113, chosen by its path, macOS 26.7.3, runner image macos26 20261207.0551.1",
            "Took 3 min 49 s: 33 s to make the project, 2 min 20 s to build, 56 s to sign and send.",
            "The script's last line: Build %s from commit %s was sent to Apple (unsigned archive)" % (BUILD, COMMIT),
            "Apple still has to process it, which this run does not wait for: start the workflow again with what=status to see where it stands.",
        ])

    def test_what_cannot_be_read_is_said_and_stops_nothing(self):
        os.unlink(os.path.join(self.notes, "xcode.txt"))
        os.unlink(os.path.join(self.notes, "progress.txt"))
        self.log("app.xcarchive/Info.plist", "com.example.heron")
        code, (level, title, message) = self.uploaded()
        self.assertEqual((code, level), (0, "notice"))
        self.assertEqual(message.splitlines()[:4], [
            "Build %s of Heron (com.example.heron), version not read from the archive, was sent to Apple." % BUILD,
            "Source commit: %s" % COMMIT, "Xcode version not recorded", "How long it took was not recorded."])

    def test_the_app_in_the_archive_is_asked_when_the_archive_does_not_say(self):
        self.archive()
        app = os.path.join(self.out, "app.xcarchive", "Products", "Applications", "Heron.app")
        os.makedirs(app)
        with open(os.path.join(app, "Info.plist"), "wb") as out:
            plistlib.dump({"CFBundleIdentifier": "com.example.heron", "CFBundleShortVersionString": "2.1", "CFBundleVersion": BUILD},
                          out, fmt=plistlib.FMT_BINARY)
        self.assertEqual(self.uploaded()[1][2].splitlines()[0],
                         "Build %s of Heron (com.example.heron), version 2.1, was sent to Apple." % BUILD)

    def test_an_app_with_another_build_number_inside_is_said(self):
        self.archive(CFBundleIdentifier="com.example.heron", CFBundleShortVersionString="1.0.0", CFBundleVersion="7")
        self.assertIn("The app inside says build 7, not %s." % BUILD, self.uploaded()[1][2])

    def test_without_last_build_txt_it_is_an_error(self):
        for text in (None, "", "202612202130\n", "a b c\n"):
            os.unlink(os.path.join(self.out, "last-build.txt")) if os.path.exists(os.path.join(self.out, "last-build.txt")) else None
            if text is not None:
                self.log("last-build.txt", text)
            code, (level, title, message) = self.uploaded()
            self.assertEqual((code, level, title), (1, "error", "uploaded"))
            self.assertIn("ios/build/testflight/last-build.txt does not hold a build number and a commit", message)


COMPILE = """CompileSwift normal arm64 {tree}/ios/Heron/Feed.swift (in target 'Heron' from project 'Heron')
    cd {tree}/ios
    /Applications/Xcode_26.6.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend -c -Werror=unsafe {tree}/ios/Heron/ErrorView.swift
{tree}/ios/Heron/Feed.swift:12:5: error: cannot find 'refresh' in scope
    refresh()
    ^~~~~~~
{tree}/ios/Heron/Feed.swift:40:9: warning: variable 'x' was never used
{tree}/ios/build/testflight/derived/SourcePackages/checkouts/Nuke/Sources/Nuke/ImagePipeline.swift:7:1: error: no such module 'Missing'
{tree}/ios/Heron/Feed.swift:12:5: error: cannot find 'refresh' in scope
error: DEVELOPMENT_TEAM {team} has no account for key {key}
** ARCHIVE FAILED **


The following build commands failed:
\tCompileSwift normal arm64 {tree}/ios/Heron/Feed.swift (in target 'Heron' from project 'Heron')
\tSwiftCompile normal arm64 Compiling\\ Feed.swift (in target 'Heron' from project 'Heron')
(2 failures)
"""


class FailedTests(ReportCase):
    def setUp(self):
        super().setUp()
        self.write(os.path.join(self.notes, "xcode.txt"), "Xcode 26.6\nBuild version 17F113\nchosen by its path\nmacOS 26.7.3\n")

    def failed(self):
        code, lines = self.run_report("failed", self.notes)
        self.assertEqual(code, 0)
        self.assertNothingPrivate(lines)
        commands = self.commands(lines)
        self.assertEqual(len(commands), len(lines))
        # GitHub keeps ten annotations of one level from one step.
        self.assertLessEqual(len(commands), 10)
        for level, title, message in commands:
            self.assertEqual(level, "error")
            self.assertLessEqual(len(message), 4000)
        return commands

    def archive_failure(self):
        self.progress((2, "Generating the Xcode project"), (4, "Building build %s from commit %s (a few minutes)" % (BUILD, COMMIT)),
                      (95, "The build failed: cannot find 'refresh' in scope See %s/archive-unsigned.log" % self.out))
        self.log("xcodegen.log", "Created project at %s/ios/Heron.xcodeproj\n" % self.tree)
        self.log("archive-unsigned.log", COMPILE.format(tree=self.tree, team=TEAM, key=KEY_ID))

    def test_a_build_that_fails_says_the_phase_the_script_and_the_machine(self):
        self.archive_failure()
        level, title, message = self.failed()[0]
        self.assertEqual(title, "failed in archive")
        self.assertEqual(message.splitlines(), [
            "Phase that failed: archive (building the app (xcodebuild archive)).",
            "Took 1 min 35 s: 4 s to make the project, 1 min 31 s to build.",
            "Xcode 26.6, Build version 17F113, chosen by its path, macOS 26.7.3",
            "Logs it left in ios/build/testflight: xcodegen.log, archive-unsigned.log.",
            "What the upload script said, with the time since it started:",
            "+0:02  ==> Generating the Xcode project",
            "+0:04  ==> Building build %s from commit %s (a few minutes)" % (BUILD, COMMIT),
            "+1:35  ==> The build failed: cannot find 'refresh' in scope See ios/build/testflight/archive-unsigned.log",
        ])

    def test_each_error_is_said_once_with_its_path_from_the_top_of_the_repository(self):
        self.archive_failure()
        commands = self.failed()
        self.assertEqual([title for level, title, message in commands], ["failed in archive", "errors", "last lines of archive-unsigned.log"])
        self.assertEqual(commands[1][2].splitlines(), [
            "[archive-unsigned.log]",
            "ios/Heron/Feed.swift:12:5: error: cannot find 'refresh' in scope",
            "ios/build/testflight/derived/SourcePackages/checkouts/Nuke/Sources/Nuke/ImagePipeline.swift:7:1: error: no such module 'Missing'",
            "error: DEVELOPMENT_TEAM <team id> has no account for key <key id>",
            "** ARCHIVE FAILED **",
            "The following build commands failed:",
            "CompileSwift normal arm64 ios/Heron/Feed.swift (in target 'Heron' from project 'Heron')",
            "SwiftCompile normal arm64 Compiling\\ Feed.swift (in target 'Heron' from project 'Heron')",
            "[xcodegen.log]",
            "Created project at ios/Heron.xcodeproj",
        ])
        tail = commands[2][2].splitlines()
        self.assertEqual(tail[-1], "(2 failures)")
        self.assertEqual(tail[0], "CompileSwift normal arm64 ios/Heron/Feed.swift (in target 'Heron' from project 'Heron')")

    def refused(self, said):
        self.progress((2, "Generating the Xcode project"), (4, "Building build %s from commit %s (a few minutes)" % (BUILD, COMMIT)),
                      (120, "Signing build %s and sending it to Apple (unsigned archive)" % BUILD),
                      (150, "Apple did not take the unsigned archive: " + said),
                      (150, "Building again with a development signature"),
                      (190, "No development signature: No Accounts"),
                      (190, "Apple did not take the upload. Logs are in %s (export-*.log)." % self.out))
        self.log("archive-unsigned.log", "** ARCHIVE SUCCEEDED **\n")
        self.log("export-unsigned.log", "2026-12-20 21:32:00.100 xcodebuild[700:8000] [MT] IDEDistribution: Created bundle\n"
                 "error: exportArchive: %s\nError Domain=IDEFoundationErrorDomain Code=1 \"%s\" UserInfo={team=%s}\n** EXPORT FAILED **\n" % (said, said, TEAM))
        self.log("archive-development.log", "error: No Accounts: Add a new account in Accounts settings.\n** ARCHIVE FAILED **\n")
        self.log("export-unsigned.xcdistributionlogs/IDEDistribution.standard.log",
                 "".join("2026-12-20 21:32:%02d.000 xcodebuild[700:8000] [MT] IDEDistribution: error: step %d of issuer %s\n" % (at, at, ISSUER) for at in range(30)))
        return self.failed()

    def test_a_refused_signature_is_the_export_phase(self):
        commands = self.refused("No profiles for 'com.example.heron' were found")
        self.assertEqual([title for level, title, message in commands], ["failed in export", "errors", "last lines of export-unsigned.log"])
        self.assertIn("Phase that failed: export (signing the app for distribution", commands[0][2])
        errors = commands[1][2].splitlines()
        self.assertEqual(errors[:4], [
            "[export-unsigned.log]",
            "error: exportArchive: No profiles for 'com.example.heron' were found",
            "Error Domain=IDEFoundationErrorDomain Code=1 \"No profiles for 'com.example.heron' were found\" UserInfo={team=<team id>}",
            "** EXPORT FAILED **"])
        self.assertIn("[archive-development.log]", errors)
        self.assertIn("error: No Accounts: Add a new account in Accounts settings.", errors)
        # Of Xcode's own long log only the last ten errors, and after everything else.
        at = errors.index("[export-unsigned.xcdistributionlogs/IDEDistribution.standard.log]")
        self.assertEqual(errors[at + 1:], ["[MT] IDEDistribution: error: step %d of issuer <issuer id>" % step for step in range(20, 30)])
        self.assertEqual(commands[2][2].splitlines()[0], "[MT] IDEDistribution: Created bundle")

    def test_a_token_in_a_log_reaches_no_annotation(self):
        token = a_token()
        self.progress((2, "Generating the Xcode project"), (4, "Building build 1 from commit c (a few minutes)"),
                      (120, "Signing build 1 and sending it to Apple (unsigned archive)"),
                      (150, "Apple did not take the upload: 401 for Bearer " + token))
        self.log("export-unsigned.log", "error: exportArchive: Upload failed\n    Authorization = \"Bearer %s\";\n** EXPORT FAILED **\n" % token)
        self.log("export-unsigned.xcdistributionlogs/IDEDistribution.standard.log",
                 "2026-12-20 21:32:00.000 xcodebuild[700:8000] [MT] IDEDistribution: error: 401 for request with token %s\n" % token)
        commands = self.failed()
        self.assertEqual([title for level, title, message in commands], ["failed in upload", "errors", "last lines of export-unsigned.log"])
        said = "\n".join(message for level, title, message in commands)
        self.assertEqual(said.count("<token>"), 3)
        for part in token.split("."):
            self.assertNotIn(part, said)
        self.assertNotIn("eyJ", said)

    def test_a_refused_upload_is_the_upload_phase(self):
        for said in ("The bundle version must be higher than the previously uploaded version.",
                     "Upload failed", "ITMS-90189: Redundant Binary Upload."):
            commands = self.refused(said)
            self.assertEqual(commands[0][1], "failed in upload", said)
            self.assertIn("Phase that failed: upload (sending the app to Apple", commands[0][2])

    def test_a_try_apple_took_is_not_the_failing_log(self):
        self.progress((2, "Generating the Xcode project"), (4, "Building build 1 from commit c (a few minutes)"),
                      (120, "Signing build 1 and sending it to Apple (unsigned archive)"), ended=False)
        self.log("export-unsigned.log", "Progress 40%: Upload in progress\n")
        commands = self.failed()
        self.assertEqual(commands[0][1], "failed in upload")
        self.assertIn("The upload script did not end by itself: it was stopped", commands[0][2])
        self.assertEqual([title for level, title, message in commands], ["failed in upload", "last lines of export-unsigned.log"])
        self.log("export-unsigned.log", "Uploaded Heron\n** EXPORT SUCCEEDED **\n")
        self.assertEqual([title for level, title, message in self.failed()], ["failed in upload"])

    def test_a_project_that_cannot_be_made_is_the_xcodegen_phase(self):
        self.progress((1, "Installing XcodeGen"), (40, "Generating the Xcode project"),
                      (41, "XcodeGen failed. See %s/xcodegen.log" % self.out))
        self.log("xcodegen.log.install", "==> Pouring xcodegen--2.44.1.arm64_tahoe.bottle.tar.gz\n")
        self.log("xcodegen.log", "Loaded project:\n  Name: Heron\nSpec validation error: Target \"Heron\" has a missing source directory \"%s/ios/Heron\"\n" % self.tree)
        commands = self.failed()
        self.assertEqual([title for level, title, message in commands], ["failed in xcodegen", "errors", "last lines of xcodegen.log"])
        self.assertIn('Spec validation error: Target "Heron" has a missing source directory "ios/Heron"', commands[1][2].splitlines())
        self.progress((1, "XcodeGen is missing and so is Homebrew. Install XcodeGen (brew install xcodegen) and run this again."))
        self.assertEqual(self.failed()[0][1], "failed in xcodegen")
        self.progress((1, "Installing XcodeGen"), (9, "Could not install XcodeGen. See %s/xcodegen.log.install" % self.out))
        os.unlink(os.path.join(self.out, "xcodegen.log"))
        self.assertEqual([title for level, title, message in self.failed()][-1], "last lines of xcodegen.log.install")

    def test_a_script_that_stops_at_once_or_never_starts_is_the_setup_phase(self):
        shutil.rmtree(self.out)
        self.progress((0, "There is no key file at %s/keys/AuthKey_%s.p8." % (self.top, KEY_ID)))
        commands = self.failed()
        self.assertEqual([title for level, title, message in commands], ["failed in setup"])
        self.assertIn("Logs it left in ios/build/testflight: none.", commands[0][2])
        self.assertIn("keys/AuthKey_<key id>.p8.", commands[0][2].splitlines()[-1])
        os.unlink(os.path.join(self.notes, "progress.txt"))
        os.unlink(os.path.join(self.notes, "xcode.txt"))
        (level, title, message), = self.failed()
        self.assertEqual(title, "failed in setup")
        self.assertIn("The upload script said nothing: it never started, or the step before it failed.", message)
        self.assertIn("Xcode version not recorded", message)
        self.assertIn("How long it took was not recorded.", message)

    def test_what_is_not_a_progress_line_is_passed_on_too(self):
        self.progress((1, " scripts/testflight_local.sh: line 40: conf: command not found"), (2, "Generating the Xcode project"))
        self.assertEqual(self.failed()[0][2].splitlines()[-2:],
                         ["+0:01   scripts/testflight_local.sh: line 40: conf: command not found", "+0:02  ==> Generating the Xcode project"])

    def test_a_very_long_log_still_fits_what_github_keeps(self):
        self.progress((2, "Generating the Xcode project"), (4, "Building build 1 from commit c (a few minutes)"),
                      (900, "The build failed: many things See %s/archive-unsigned.log" % self.out))
        self.log("archive-unsigned.log", "".join(
            "%s/ios/Heron/File%d.swift:%d:1: error: %s %s\n" % (self.tree, at, at, "long words " * 60, KEY_ID) for at in range(500)))
        commands = self.failed()
        titles = [title for level, title, message in commands]
        self.assertEqual(titles, ["failed in archive", "errors (1 of 3)", "errors (2 of 3)", "errors (3 of 3)",
                                  "last lines of archive-unsigned.log (1 of 2)", "last lines of archive-unsigned.log (2 of 2)"])
        errors = "\n".join(message for level, title, message in commands[1:4]).splitlines()
        self.assertEqual(errors[1][:60], "ios/Heron/File0.swift:0:1: error: long words long words long")
        # About forty lines: what three annotations hold of lines this long.
        self.assertGreater(len(errors), 30)
        self.assertLessEqual(len(errors), 42)
        # Of the log's end the very last line is there, and the lines that give way are the first.
        tail = "\n".join(message for level, title, message in commands[4:]).splitlines()
        self.assertEqual(tail[-1][:24], "ios/Heron/File499.swift:")
        self.assertGreater(len(tail), 20)
        self.assertNotIn("are not shown", "\n".join(tail))

    def test_when_the_script_said_too_much_its_last_lines_are_the_ones_kept(self):
        self.progress(*[(at, " line %d %s" % (at, "said " * 80)) for at in range(1, 40)] + [(40, "The build failed: at last")])
        (level, title, message), = self.failed()
        said = message.splitlines()
        self.assertEqual(said[-1], "+0:40  ==> The build failed: at last")
        self.assertRegex(said[5], r"^\(\d+ earlier lines are not shown\)$")
        self.assertLessEqual(len(message), report.ROOM)
        self.assertNotIn("(cut here)", message)


class WithTheRealScriptTests(upload_tests.UploadScriptCase):
    """The upload script itself, piped through `stamp` the way the workflow pipes it."""

    def setUp(self):
        super().setUp()
        shutil.copy(os.path.join(HERE, "testflight_report.py"), os.path.join(self.tree, "scripts"))
        self.notes = os.path.join(self.top, "temp", "testflight")
        self.environ = {name: value for name, value in os.environ.items()
                        if name not in ("SOURCE_COMMIT", "BUILD_NUMBER") and not name.startswith(("ASC_", "STUB_", "GIT_", "GITHUB_"))}
        self.environ.update(
            PATH=self.stubs + os.pathsep + self.environ.get("PATH", ""), HOME=self.top, STUB_LOG=self.log,
            PLISTBUDDY=os.path.join(self.stubs, "PlistBuddy"), BUILD_NUMBER=BUILD, SOURCE_COMMIT=COMMIT,
            ASC_KEY_ID=KEY_ID, ASC_ISSUER_ID=ISSUER, APPLE_TEAM_ID=TEAM, ASC_KEY_PATH=self.key,
            GITHUB_WORKSPACE=self.tree, NOTES=self.notes, PYTHON=sys.executable,
            GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_SYSTEM=os.devnull)

    def step(self, script, **changes):
        done = subprocess.run(["/bin/bash", "--noprofile", "--norc", "-eo", "pipefail", "-c", script],
                              env=dict(self.environ, **changes), cwd=self.tree, text=True, timeout=120,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        return done.returncode, done.stdout.splitlines()

    def send(self, **changes):
        return self.step('/bin/bash scripts/testflight_local.sh 2>&1 | "$PYTHON" scripts/testflight_report.py stamp "$NOTES/progress.txt"', **changes)

    def report(self, command):
        code, lines = self.step('"$PYTHON" scripts/testflight_report.py %s "$NOTES"' % command)
        for line in lines:
            self.assertTrue(line.startswith("::"), line)
            for value in (TEAM, KEY_ID, ISSUER, self.tree):
                self.assertNotIn(value, line)
        return code, [unescaped(line) for line in lines]

    def test_a_build_apple_takes_ends_well_and_is_reported(self):
        code, lines = self.send()
        self.assertEqual(code, 0, lines)
        self.assertEqual(lines[-1], "==> Build %s from commit %s was sent to Apple (unsigned archive)" % (BUILD, COMMIT))
        code, ((level, title, message),) = self.report("uploaded")
        self.assertEqual((code, level, title), (0, "notice", "uploaded"))
        said = message.splitlines()
        self.assertEqual(said[0], "Build %s of Heron (com.example.heron), version not read from the archive, was sent to Apple." % BUILD)
        self.assertEqual(said[1], "Source commit: %s" % COMMIT)
        self.assertRegex(said[3], r"^Took \d+ s: \d+ s to make the project, \d+ s to build, \d+ s to sign and send\.$")

    def test_the_step_fails_when_the_script_fails_and_the_phase_is_read_from_its_own_words(self):
        for changes, phase, error in (
                ({"STUB_ARCHIVE": "fail"}, "archive", "x.swift:1:8: error: no such module 'Nope'"),
                ({"STUB_EXPORT": "fail"}, "export", "error: exportArchive: No profiles for 'x' were found"),
                ({"STUB_EXPORT": "fail", "STUB_REFUSAL": "The bundle version must be higher than the previously uploaded version."},
                 "upload", "error: exportArchive: The bundle version must be higher than the previously uploaded version."),
                ({"ASC_KEY_PATH": os.path.join(self.top, "keys", "AuthKey_%s.p8" % KEY_ID)}, "setup", None)):
            shutil.rmtree(self.notes, True)
            shutil.rmtree(self.out, True)
            code, lines = self.send(**changes)
            self.assertEqual(code, 1, lines)
            self.assertNotIn(KEY_ID, "\n".join(lines))
            code, commands = self.report("failed")
            self.assertEqual(code, 0)
            self.assertEqual(commands[0][1], "failed in " + phase, lines)
            if error:
                self.assertIn(error, commands[1][2].splitlines())
                self.assertEqual(commands[-1][1], "last lines of %s-unsigned.log" % ("archive" if phase == "archive" else "export"))

    def test_a_project_xcodegen_cannot_make_is_the_xcodegen_phase(self):
        with open(os.path.join(self.stubs, "xcodegen"), "w") as out:
            out.write("#!/bin/bash\necho 'Spec validation error: no targets'\nexit 1\n")
        code, lines = self.send()
        self.assertEqual(code, 1, lines)
        code, commands = self.report("failed")
        self.assertEqual([title for level, title, message in commands], ["failed in xcodegen", "errors", "last lines of xcodegen.log"])
        self.assertEqual(commands[1][2].splitlines(), ["[xcodegen.log]", "Spec validation error: no targets"])


if __name__ == "__main__":
    unittest.main()
