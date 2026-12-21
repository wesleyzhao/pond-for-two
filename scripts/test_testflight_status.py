"""Tests for scripts/testflight_status.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

Apple is replaced by a stand-in that answers two questions (which app, which builds) and
remembers which key it was asked with. What is checked is where the script takes the key id and
the issuer from: the same notes, through the same file (scripts/setup/notes.py), as the upload
script.
"""

import contextlib
import io
import json
import os
import shutil
import tempfile
import unittest
from unittest import mock

import testflight_status as status

HERE = os.path.dirname(os.path.abspath(__file__))
NOTED = {"key_id": "NOTEDKEY01", "issuer": "0a1b2c3d-1111-2222-3333-444455556666", "team_id": "NOTEDTEAM1"}
TEAM_WIDE = {"key_id": "TEAMKEY002", "issuer": "9f8e7d6c-aaaa-bbbb-cccc-ddddeeeeffff"}
TYPED = {"ASC_KEY_ID": "TYPEDKEY04", "ASC_ISSUER_ID": "5e5e5e5e-4444-4444-4444-121212121212"}
BUILD = {
    "id": "build1", "attributes": {"version": "202612201829", "processingState": "VALID",
                                   "uploadedDate": "2026-12-20T18:40:00-08:00", "expired": False},
    "relationships": {"buildBetaDetail": {"data": {"id": "detail1"}}},
}
DETAIL = {"id": "detail1", "type": "buildBetaDetails", "attributes": {"internalBuildState": "IN_BETA_TESTING"}}


class FakeApple:
    """App Store Connect with one app and one build; `made` keeps what each was created with."""

    made = []

    def __init__(self, mac, key_id, issuer, key_path):
        FakeApple.made.append((key_id, issuer, key_path))

    def call(self, method, path, body=None):
        if path.startswith("/v1/apps?filter[bundleId]=com.example.heron&"):
            return 200, {"data": [{"id": "app1"}]}
        if path.startswith("/v1/builds?filter[app]=app1&"):
            return 200, {"data": [BUILD], "included": [DETAIL]}
        raise AssertionError("unexpected Apple call %s %s" % (method, path))


class StatusCase(unittest.TestCase):
    """A Mac's home folder with a key file for each key id, and a work folder for the helper's notes."""

    def setUp(self):
        self.home = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.home, True)
        self.work = os.path.join(self.home, "work")
        self.keys = os.path.join(self.home, ".appstoreconnect", "private_keys")
        os.makedirs(self.work)
        os.makedirs(self.keys)
        for key_id in (NOTED["key_id"], TEAM_WIDE["key_id"], TYPED["ASC_KEY_ID"]):
            with open(self.key_file(key_id), "w") as out:
                out.write("not a real key\n")
        FakeApple.made = []

    def key_file(self, key_id):
        return os.path.join(self.keys, "AuthKey_%s.p8" % key_id)

    def note(self, name, value, folder=None):
        with open(os.path.join(folder or self.work, name), "w") as out:
            out.write(value if isinstance(value, str) else json.dumps(value))

    def team_notes(self, value):
        self.note("setup.json", value, os.path.dirname(self.keys))

    def credentials(self, **environment):
        """What the script would ask Apple with, on this Mac, with only these variables set."""
        with mock.patch.dict(os.environ, dict(environment, HOME=self.home), clear=True):
            return status.credentials(self.work)

    def refused(self, **environment):
        with self.assertRaises(SystemExit) as stopped:
            self.credentials(**environment)
        return str(stopped.exception.code)


class CredentialsTests(StatusCase):
    def test_the_helpers_notes_are_enough(self):
        self.note("config.json", NOTED)
        self.assertEqual(self.credentials(), (NOTED["key_id"], NOTED["issuer"], self.key_file(NOTED["key_id"])))

    def test_the_team_notes_fill_in_what_the_work_folder_lacks(self):
        self.team_notes(TEAM_WIDE)
        self.assertEqual(self.credentials(), (TEAM_WIDE["key_id"], TEAM_WIDE["issuer"], self.key_file(TEAM_WIDE["key_id"])))
        self.note("config.json", {"issuer": NOTED["issuer"]})
        self.assertEqual(self.credentials()[:2], (TEAM_WIDE["key_id"], NOTED["issuer"]))
        self.note("config.json", NOTED)
        self.assertEqual(self.credentials()[:2], (NOTED["key_id"], NOTED["issuer"]))

    def test_the_environment_wins_over_the_notes(self):
        self.note("config.json", NOTED)
        self.team_notes(TEAM_WIDE)
        self.assertEqual(self.credentials(**TYPED), (TYPED["ASC_KEY_ID"], TYPED["ASC_ISSUER_ID"], self.key_file(TYPED["ASC_KEY_ID"])))
        self.assertEqual(self.credentials(ASC_ISSUER_ID=TYPED["ASC_ISSUER_ID"])[:2], (NOTED["key_id"], TYPED["ASC_ISSUER_ID"]))
        self.assertEqual(self.credentials(ASC_KEY_PATH=self.key_file(TEAM_WIDE["key_id"]))[2], self.key_file(TEAM_WIDE["key_id"]))

    def test_damaged_notes_say_nothing(self):
        # A list used to stop the script with a traceback.
        for text in ("{ not json", "[1, 2]", "null", json.dumps({"key_id": 12, "issuer": "two words"})):
            self.note("config.json", text)
            self.team_notes(text)
            self.assertIn("Set ASC_KEY_ID and ASC_ISSUER_ID, or point --work at the setup helper's folder.", self.refused(), text)
        self.team_notes(TEAM_WIDE)
        self.assertEqual(self.credentials()[:2], (TEAM_WIDE["key_id"], TEAM_WIDE["issuer"]))

    def test_nothing_found_says_both_ways_out(self):
        self.assertIn("Set ASC_KEY_ID and ASC_ISSUER_ID, or point --work", self.refused())
        self.assertIn("Set ASC_KEY_ID and ASC_ISSUER_ID, or point --work", self.refused(ASC_KEY_ID=TYPED["ASC_KEY_ID"]))

    def test_a_key_id_without_its_file_stops(self):
        self.note("config.json", NOTED)
        os.unlink(self.key_file(NOTED["key_id"]))
        self.assertIn("There is no key file at ", self.refused())


class WholeScriptTests(StatusCase):
    def said(self, *arguments):
        out = io.StringIO()
        with mock.patch.dict(os.environ, {"HOME": self.home}, clear=True), \
                mock.patch.object(status, "Apple", FakeApple), \
                mock.patch("sys.argv", ["testflight_status.py", "--bundle", "com.example.heron"] + list(arguments)), \
                contextlib.redirect_stdout(out):
            status.main()
        return out.getvalue()

    def test_it_lists_the_builds_with_what_the_helper_wrote_down(self):
        self.note("config.json", dict(NOTED, build="202612201829", commit=None))
        said = self.said("--work", self.work)
        self.assertEqual(said, "build 202612201829  VALID  testers: IN_BETA_TESTING  uploaded 2026-12-20T18:40:00-08:00\n")
        self.assertEqual(FakeApple.made, [(NOTED["key_id"], NOTED["issuer"], self.key_file(NOTED["key_id"]))])

    def test_without_a_work_folder_it_looks_where_the_upload_script_looks(self):
        # Next to the helper: testflight_local.sh has the same folder as its own default, and
        # test_testflight_local.py holds it to that. Only the folder's name is checked: on the
        # owner's Mac real notes can sit there, and a test has no business opening them.
        answer = (NOTED["key_id"], NOTED["issuer"], self.key_file(NOTED["key_id"]))
        with mock.patch.object(status, "credentials", return_value=answer) as asked:
            self.said()
        asked.assert_called_once_with(os.path.join(HERE, "setup"))


if __name__ == "__main__":
    unittest.main()
