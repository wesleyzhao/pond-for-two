"""Tests for the TestFlight setup helper. Run: python3 -m unittest discover -s scripts/setup -p 'test_*.py'

Apple and the Mac's own tools are replaced by `FakeMac`; the token signature is
checked with the real openssl.
"""

import base64
import json
import os
import shutil
import stat
import subprocess
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from unittest import mock

import ios_setup as tool
import notes

ISSUER = "69a6de70-03db-47e3-e053-5b8c7c11a4d1"
WRONG_ISSUER = "11111111-2222-3333-4444-555555555555"
KEY_ID = "ABC123DEFG"
HEAD = "0123456789abcdef0123456789abcdef01234567"
# Deliberately not the app this repository ships: the helper has to work for any.
POND = {
    "name": "Duck Pond", "bundleId": "com.example.duckpond", "repo": "someone/duck-pond", "nameIfTaken": "Duck Pond Two",
    "checklist": [{
        "id": "database", "title": "Create the database", "lines": ["Make one <b>here</b>."],
        "actions": [{"label": "Open the host", "url": "https://example.com/db"}], "tick": "I created the database",
    }],
}


def pond(**changes):
    return tool.App(dict(POND, **changes))


PEM = "-----BEGIN PRIVATE KEY-----\nMIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQg\n-----END PRIVATE KEY-----\n"


class FakeJob:
    """Any long-running command: the lines it prints, its exit code, and what it changes when it ends."""

    def __init__(self, lines, code, on_done=None):
        self.stdout, self.returncode, self.on_done = iter(lines), code, on_done

    def wait(self):
        if self.on_done:
            self.on_done()


class FakeMac(tool.Mac):
    """A Mac and an Apple account that change as time (sleeps) passes."""

    def __init__(self, home):
        self.home = home
        self.ticks = 0
        self.events = {}            # tick -> callable
        self.paste = ""
        self.opened = []
        self.commands = []          # every argv, to prove nothing secret is on a command line
        self.stdin = []
        self.bundles, self.apps, self.groups, self.testers = [], [], [], []
        self.users = [{"id": "u1", "attributes": {"username": "one@example.com", "firstName": "One", "lastName": "Person"}}]
        self.bundle_refusal = None
        self.tester_refusal = None
        self.xcode = True
        self.license = True
        self.sdk = "18.5\n"         # what xcrun says the iPhone SDK is; empty when Xcode has none
        self.builds = []            # what Apple lists for the uploaded build
        self.uploads = []           # the environment each build ran with
        self.upload_lines, self.upload_code = ["noise\n", "==> Building\n", "==> Build was sent to Apple\n"], 0
        self.head = HEAD            # what git says the tree's commit is, when the tree is a checkout
        self.changed = ""           # git status --porcelain there

    def sleep(self, seconds):
        self.ticks += 1
        if self.ticks > 400:
            raise AssertionError("the setup is waiting for something that never happens")
        action = self.events.pop(self.ticks, None)
        if action:
            action()

    def clipboard(self):
        return self.paste

    def open(self, url):
        self.opened.append(url)

    def sign(self, key_path, message):
        # A structurally valid DER signature; the real one is covered by TokenTests.
        return bytes([0x30, 6, 2, 1, 5, 2, 1, 7])

    def start(self, args, env=None, cwd=None):
        self.commands.append(args)
        if args[0] == "/bin/bash":
            self.uploads.append({"env": dict(env), "cwd": cwd, "script": args[1]})
            return FakeJob(self.upload_lines, self.upload_code)
        raise AssertionError("unexpected command %r" % (args,))

    def run(self, args, stdin=None, env=None, timeout=120):
        self.commands.append(args)
        self.stdin.append(stdin)
        if args[0] == "curl" and tool.ASC in args[-1]:
            return 0, self.apple(args, stdin), ""
        if args == ["xcodebuild", "-version"]:
            return (0, "Xcode 16.4\nBuild version 16F6\n", "") if self.xcode else (1, "", "xcode-select: error")
        if args[:2] == ["xcrun", "--sdk"]:
            if not self.license:
                return 69, "", ("You have not agreed to the Xcode license agreements. Please run 'sudo xcodebuild -license' "
                                "from within a Terminal window to review and agree to the Xcode and Apple SDKs license.\n")
            return (0, self.sdk, "") if self.sdk else (1, "", "xcodebuild: error: SDK \"iphoneos\" cannot be located\n")
        # The only two things git is ever asked. A pull or a fetch would land on the line below.
        if args[:3] == ["git", "-C", os.path.join(self.home, "repo")] and args[3:] == ["rev-parse", "HEAD"]:
            return (0, self.head + "\n", "") if self.head else (128, "", "fatal: not a git repository\n")
        if args[:3] == ["git", "-C", os.path.join(self.home, "repo")] and args[3:] == ["status", "--porcelain"]:
            return 0, self.changed, ""
        raise AssertionError("unexpected command %r" % (args,))

    # -- App Store Connect ---------------------------------------------------------

    def apple(self, args, config):
        assert "Authorization: Bearer " in config
        method, url = args[args.index("-X") + 1], args[-1]
        path = url[len(tool.ASC):]
        body = None
        if "--data-binary" in args:
            with open(args[args.index("--data-binary") + 1][1:]) as source:
                body = json.load(source)
        token = config.split("Bearer ")[1].split('"')[0]
        claims = json.loads(base64.urlsafe_b64decode(token.split(".")[1] + "=="))
        if claims["iss"] != ISSUER:
            return self.answer(401, {"errors": [{"detail": "bad credentials"}]})
        if path.startswith("/v1/apps?limit=1"):
            return self.answer(200, {"data": []})
        if path.startswith("/v1/bundleIds?"):
            return self.answer(200, {"data": self.bundles})
        if path == "/v1/bundleIds" and method == "POST":
            if self.bundle_refusal:
                return self.answer(409, {"errors": [{"detail": self.bundle_refusal}]})
            created = {"id": "b1", "attributes": dict(body["data"]["attributes"], seedId="TEAM123456")}
            self.bundles.append(created)
            return self.answer(201, {"data": created})
        if path.startswith("/v1/apps?filter[bundleId]"):
            return self.answer(200, {"data": self.apps})
        if path.startswith("/v1/apps/app1/betaGroups"):
            return self.answer(200, {"data": self.groups})
        if path == "/v1/betaGroups" and method == "POST":
            created = {"id": "g1", "attributes": body["data"]["attributes"]}
            self.groups.append(created)
            return self.answer(201, {"data": created})
        if path.startswith("/v1/users"):
            return self.answer(200, {"data": self.users})
        if path.startswith("/v1/builds?"):
            assert "filter[app]=app1" in path
            return self.answer(200, {"data": [build for build in self.builds if "filter[version]=%s&" % build["attributes"]["version"] in path]})
        if path == "/v1/betaTesters" and method == "POST":
            if self.tester_refusal:
                return self.answer(422, {"errors": [{"detail": self.tester_refusal}]})
            self.testers.append(body["data"]["attributes"]["email"])
            return self.answer(201, {"data": {"id": "t"}})
        raise AssertionError("unexpected Apple call %s %s" % (method, path))

    @staticmethod
    def answer(status, body):
        return "%s\n%d" % (json.dumps(body), status)


class MacCase(unittest.TestCase):
    """A Mac nothing has been set up on yet, with the tree to build on it."""

    def setUp(self):
        self.home = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.home, True)
        self.work = os.path.join(self.home, "work")
        self.repo = os.path.join(self.home, "repo")
        os.makedirs(self.work)
        os.makedirs(os.path.join(self.home, "Downloads"))
        os.makedirs(os.path.join(self.repo, "scripts"))
        with open(os.path.join(self.repo, "scripts", "testflight_local.sh"), "w") as out:
            out.write("#!/bin/bash\n")
        self.mac = FakeMac(self.home)

    def download_key(self, name="AuthKey_%s.p8" % KEY_ID):
        with open(os.path.join(self.home, "Downloads", name), "w") as out:
            out.write(PEM)

    def app_exists(self):
        self.mac.apps.append({"id": "app1", "attributes": {"bundleId": POND["bundleId"], "name": "Duck Pond"}})

    def apple_finishes(self, setup, state="VALID"):
        self.mac.builds.append({"id": "build1", "attributes": {"version": setup.build, "processingState": state}})

    def new_setup(self):
        return tool.Setup(pond(), self.repo, self.mac, self.work)

    def states(self, setup):
        return {step["id"]: step["state"] for step in setup.status()["steps"]}


class SetupTests(MacCase):
    def test_the_whole_setup_from_an_untouched_mac(self):
        setup = self.new_setup()
        self.mac.events = {
            2: self.download_key,
            4: lambda: setattr(self.mac, "paste", WRONG_ISSUER),
            7: lambda: setattr(self.mac, "paste", ISSUER),
            12: self.app_exists,
            14: lambda: self.apple_finishes(setup),
        }
        setup.run()

        self.assertEqual(setup.failed, "")
        self.assertTrue(setup.finished)
        states = self.states(setup)
        self.assertEqual(states.pop("database"), "todo")
        self.assertEqual(set(states.values()), {"done"})

        kept = os.path.join(self.home, ".appstoreconnect", "private_keys", "AuthKey_%s.p8" % KEY_ID)
        with open(kept) as source:
            self.assertEqual(source.read(), PEM)
        self.assertEqual(stat.S_IMODE(os.stat(kept).st_mode), 0o600)
        self.assertEqual(os.listdir(os.path.join(self.home, "Downloads")), [])

        self.assertEqual(self.mac.testers, ["one@example.com"])
        self.assertTrue(self.mac.groups[0]["attributes"]["hasAccessToAllBuilds"])
        self.assertEqual(self.mac.bundles[0]["attributes"]["identifier"], "com.example.duckpond")
        self.assertEqual(self.mac.groups[0]["attributes"]["name"], "Duck Pond")
        self.assertEqual(len(self.mac.uploads), 1)

        # Nothing but this Mac and Apple took part, and only the helper's notes are left behind.
        self.assertEqual({os.path.basename(argv[0]) for argv in self.mac.commands} - {"curl", "xcodebuild", "xcrun", "bash"}, set())
        self.assertEqual(sorted(os.listdir(self.work)), ["config.json", "setup.log", "status.json"])

    def test_nothing_secret_reaches_a_command_line_or_the_files_it_leaves(self):
        self.download_key()
        self.mac.paste = ISSUER
        self.app_exists()
        setup = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(setup)}
        setup.run()
        self.assertTrue(setup.finished)
        for argv in self.mac.commands:
            line = " ".join(argv)
            self.assertNotIn("PRIVATE KEY", line)
            self.assertNotIn("Bearer", line)
            self.assertNotIn("eyJ", line)
        for name in ("status.json", "config.json", "setup.log"):
            with open(os.path.join(self.work, name)) as source:
                text = source.read()
            self.assertNotIn("PRIVATE KEY", text)
            self.assertNotIn("eyJ", text)
            self.assertNotIn("example.com", text)

    def test_a_second_run_needs_nothing_from_the_person(self):
        self.download_key()
        self.mac.paste = ISSUER
        self.app_exists()
        first = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(first)}
        first.run()
        self.mac.paste = "something else entirely"
        self.mac.ticks, self.mac.builds = 0, []
        again = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(again)}
        again.run()
        self.assertTrue(again.finished)
        self.assertEqual(len(self.mac.bundles), 1)
        self.assertEqual(len(self.mac.groups), 1)
        self.assertEqual(self.mac.uploads[-1]["env"]["ASC_ISSUER_ID"], ISSUER)

    def test_a_key_from_another_team_does_not_block_the_right_one(self):
        self.download_key("AuthKey_OLDKEY0001.p8")
        self.mac.paste = ISSUER

        def right_key_arrives():
            self.download_key()

        real = self.mac.apple

        def only_the_new_key(args, config):
            token = config.split("Bearer ")[1].split('"')[0]
            header = json.loads(base64.urlsafe_b64decode(token.split(".")[0] + "=="))
            if header["kid"] != KEY_ID:
                return self.mac.answer(401, {})
            return real(args, config)

        self.mac.apple = only_the_new_key
        self.app_exists()
        setup = self.new_setup()
        self.mac.events = {3: right_key_arrives, 6: lambda: self.apple_finishes(setup)}
        setup.run()
        self.assertTrue(setup.finished)
        self.assertEqual(self.mac.uploads[-1]["env"]["ASC_KEY_ID"], KEY_ID)
        # The other team's key is left exactly where it was.
        self.assertEqual(os.listdir(os.path.join(self.home, "Downloads")), ["AuthKey_OLDKEY0001.p8"])

    def test_a_key_chosen_on_the_page_and_a_pasted_issuer_work_without_downloads_or_clipboard(self):
        self.app_exists()
        setup = self.new_setup()
        self.assertFalse(setup.offer_key("notes.txt", PEM.encode()))
        self.assertFalse(setup.offer_key("AuthKey_%s.p8" % KEY_ID, b"not a key"))
        self.assertFalse(setup.offer_issuer("not an id"))
        self.mac.events = {
            2: lambda: setup.offer_key("AuthKey_%s (1).p8" % KEY_ID, PEM.encode()),
            3: lambda: setup.offer_issuer("  %s\n" % ISSUER.upper()),
            6: lambda: self.apple_finishes(setup),
        }
        setup.run()
        self.assertTrue(setup.finished)
        self.assertEqual(self.states(setup)["processing"], "done")

    def test_a_team_with_several_people_only_adds_the_ones_chosen(self):
        self.download_key()
        self.mac.paste = ISSUER
        self.app_exists()
        self.mac.users.append({"id": "u2", "attributes": {"username": "two@example.com", "firstName": "Two", "lastName": "Person"}})
        setup = self.new_setup()
        seen = {}

        def choose():
            seen["people"] = setup.status()["people"]
            setup.choose(["u2"])

        self.mac.events = {6: choose, 8: lambda: self.apple_finishes(setup)}
        setup.run()
        self.assertTrue(setup.finished)
        self.assertEqual([person["name"] for person in seen["people"]], ["One Person", "Two Person"])
        self.assertNotIn("example.com", json.dumps(seen["people"]))
        self.assertEqual(self.mac.testers, ["two@example.com"])
        self.assertEqual(setup.status()["people"], [])

    def test_failing_to_add_a_tester_is_a_warning_not_a_stop(self):
        self.download_key()
        self.mac.paste = ISSUER
        self.app_exists()
        self.mac.tester_refusal = "Tester cannot be added."
        setup = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(setup)}
        setup.run()
        self.assertTrue(setup.finished)
        self.assertEqual(self.states(setup)["testers"], "warn")
        self.assertEqual(len(self.mac.uploads), 1)

    def test_an_app_id_taken_by_someone_else_stops_with_apples_words(self):
        self.download_key()
        self.mac.paste = ISSUER
        self.mac.bundle_refusal = "An App ID with Identifier 'com.example.duckpond' is not available."
        setup = self.new_setup()
        setup.run()
        self.assertFalse(setup.finished)
        self.assertIn("not available", setup.failed)
        self.assertEqual(self.states(setup)["bundle"], "error")
        self.assertEqual(self.mac.uploads, [])


class BuildHereTests(MacCase):
    """The ending, on a Mac that has the key and an account that has the app."""

    def setUp(self):
        super().setUp()
        self.download_key()
        self.mac.paste = ISSUER
        self.app_exists()

    def test_it_builds_uploads_and_waits_for_apple(self):
        setup = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(setup)}
        setup.run()
        self.assertEqual(setup.failed, "")
        self.assertTrue(setup.finished)
        states = self.states(setup)
        self.assertEqual(states.pop("database"), "todo")
        self.assertEqual(set(states.values()), {"done"})

        (upload,) = self.mac.uploads
        kept = os.path.join(self.home, ".appstoreconnect", "private_keys", "AuthKey_%s.p8" % KEY_ID)
        self.assertEqual(upload["cwd"], self.repo)
        self.assertEqual(upload["script"], os.path.join(self.repo, "scripts", "testflight_local.sh"))
        for name, value in (("ASC_KEY_ID", KEY_ID), ("ASC_ISSUER_ID", ISSUER), ("ASC_KEY_PATH", kept),
                            ("APPLE_TEAM_ID", "TEAM123456"), ("BUILD_NUMBER", setup.build)):
            self.assertEqual(upload["env"][name], value)
        self.assertRegex(setup.build, r"^20\d{10}$")
        self.assertNotIn("PRIVATE KEY", json.dumps(upload["env"]))
        self.assertIn(setup.build, setup.step("processing")["detail"])
        self.assertEqual(setup.step("xcode")["detail"], "Xcode 16.4 can build for iPhone (iOS 18.5 SDK).")
        with open(os.path.join(self.work, "status.json")) as source:
            self.assertEqual(json.load(source)["build"], setup.build)

    def test_the_notes_hold_what_every_later_build_needs(self):
        setup, env = self.built()
        with open(os.path.join(self.work, "config.json")) as source:
            self.assertEqual(json.load(source)["team_id"], "TEAM123456")
        # Read back the way the upload script and the status script read them, with nothing in
        # the environment: the same three values the first build was given.
        found = notes.known(self.work, environ={}, home=self.home)
        self.assertEqual(found, {name: env[name] for name in ("ASC_KEY_ID", "ASC_ISSUER_ID", "APPLE_TEAM_ID")})
        # The team stays known when the next run of the helper starts status.json afresh.
        self.new_setup().save_status()
        with open(os.path.join(self.work, "status.json")) as source:
            self.assertIsNone(json.load(source)["team_id"])
        self.assertEqual(notes.known(self.work, environ={}, home=self.home), found)

    def built(self):
        """Runs the whole setup; returns it and the environment the build script was given."""
        setup = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(setup)}
        with mock.patch.dict(os.environ):
            os.environ.pop("SOURCE_COMMIT", None)
            setup.run()
        self.assertEqual(setup.failed, "")
        (upload,) = self.mac.uploads
        return setup, upload["env"]

    def test_a_checkout_is_built_as_it_stands_and_its_commit_goes_with_the_build(self):
        os.makedirs(os.path.join(self.repo, ".git"))
        setup, env = self.built()
        self.assertEqual(env["SOURCE_COMMIT"], HEAD)
        asked = [argv[3:] for argv in self.mac.commands if argv[0] == "git"]
        self.assertEqual(asked, [["rev-parse", "HEAD"], ["status", "--porcelain"]])  # no pull, no fetch
        with open(os.path.join(self.work, "config.json")) as source:
            self.assertEqual(json.load(source)["commit"], HEAD)
        with open(os.path.join(self.work, "status.json")) as source:
            self.assertEqual(json.load(source)["commit"], HEAD)
        with open(os.path.join(self.work, "setup.log")) as source:
            self.assertIn("building %s from %s" % (setup.build, HEAD), source.read())

    def test_a_checkout_with_changes_is_not_passed_off_as_its_commit(self):
        os.makedirs(os.path.join(self.repo, ".git"))
        self.mac.changed = " M ios/project.yml\n"
        self.assertEqual(self.built()[1]["SOURCE_COMMIT"], HEAD + "-dirty")

    def test_a_tree_without_history_says_its_commit_in_a_file(self):
        with open(os.path.join(self.repo, "SOURCE_COMMIT"), "w") as out:
            out.write(HEAD + "\n")
        setup, env = self.built()
        self.assertEqual(env["SOURCE_COMMIT"], HEAD)
        self.assertEqual(setup.commit, HEAD)
        self.assertFalse(any(argv[0] == "git" for argv in self.mac.commands))

    def test_a_tree_that_does_not_say_leaves_the_commit_to_the_script(self):
        setup, env = self.built()
        self.assertNotIn("SOURCE_COMMIT", env)
        self.assertIsNone(setup.commit)
        self.assertFalse(any(argv[0] == "git" for argv in self.mac.commands))

    def test_a_commit_file_that_is_not_one_plain_word_is_not_believed(self):
        for text in ("", "\n", "$(rm -rf ~)\n", "x" * 65):
            with open(os.path.join(self.repo, "SOURCE_COMMIT"), "w") as out:
                out.write(text)
            self.assertIsNone(self.new_setup().source_commit(), text)
        os.makedirs(os.path.join(self.repo, ".git"))
        self.mac.head = ""
        self.assertIsNone(self.new_setup().source_commit())

    def test_no_simulator_is_asked_about_and_nothing_is_downloaded(self):
        # A Mac with Xcode and not one simulator runtime builds: the archive is for a real iPhone.
        # FakeMac knows no simctl and no download, so either would stop the run as unexpected.
        setup = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(setup)}
        setup.run()
        self.assertEqual(setup.failed, "")
        asked = [argv for argv in self.mac.commands if argv[0] in ("xcodebuild", "xcrun")]
        self.assertEqual(asked, [["xcodebuild", "-version"], ["xcrun", "--sdk", "iphoneos", "--show-sdk-version"]])
        for argv in self.mac.commands:
            self.assertNotIn("-downloadPlatform", argv)
            self.assertNotIn("simctl", argv)

    def test_an_xcode_without_the_iphone_sdk_says_so(self):
        self.mac.sdk = ""
        setup = self.new_setup()
        setup.run()
        self.assertFalse(setup.finished)
        self.assertIn("not set up for iPhone apps", setup.failed)
        self.assertEqual(self.states(setup)["xcode"], "error")
        self.assertEqual(self.mac.uploads, [])

    def test_a_mac_without_xcode_says_so(self):
        self.mac.xcode = False
        setup = self.new_setup()
        setup.run()
        self.assertFalse(setup.finished)
        self.assertIn("Install Xcode", setup.failed)
        self.assertEqual(self.states(setup)["xcode"], "error")
        self.assertEqual(self.mac.uploads, [])

    def test_an_xcode_that_updated_itself_asks_for_its_license_in_plain_words(self):
        self.mac.license = False
        setup = self.new_setup()
        setup.run()
        self.assertFalse(setup.finished)
        self.assertIn("sudo xcodebuild -license accept", setup.failed)
        self.assertEqual(self.states(setup)["xcode"], "error")
        self.assertEqual(self.mac.uploads, [])

    def test_the_license_is_named_even_when_xcodebuild_itself_is_what_refuses(self):
        real = self.mac.run

        def refuses(args, stdin=None, env=None, timeout=120):
            if args == ["xcodebuild", "-version"]:
                self.mac.commands.append(args)
                return 69, "", "You have not agreed to the Xcode license agreements.\n"
            return real(args, stdin, env, timeout)

        self.mac.run = refuses
        setup = self.new_setup()
        setup.run()
        self.assertIn("sudo xcodebuild -license accept", setup.failed)
        self.assertNotIn("Install Xcode", setup.failed)

    def test_a_failed_build_stops_with_the_builds_own_last_words(self):
        self.mac.upload_lines, self.mac.upload_code = ["==> Building\n", "==> The build failed: no such module. See /x/archive.log\n"], 1
        setup = self.new_setup()
        setup.run()
        self.assertFalse(setup.finished)
        self.assertIn("no such module", setup.failed)
        self.assertEqual(self.states(setup)["upload"], "error")
        self.assertEqual(self.states(setup)["processing"], "todo")
        self.assertIsNone(setup.build)

    def test_apple_rejecting_or_dawdling_is_a_warning_because_the_upload_is_done(self):
        setup = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(setup, "INVALID")}
        setup.run()
        self.assertTrue(setup.finished)
        self.assertEqual(self.states(setup)["processing"], "warn")
        self.assertIn("rejected", setup.step("processing")["detail"])

        self.mac.ticks, self.mac.builds = 0, []
        slow = self.new_setup()
        with mock.patch.object(FakeMac, "sleep", lambda mac, seconds: None):
            slow.run()
        self.assertTrue(slow.finished)
        self.assertEqual(self.states(slow)["processing"], "warn")
        self.assertIn("still processing", slow.step("processing")["detail"])

    def test_two_threads_reporting_progress_at_once_do_not_trip_over_the_status_file(self):
        setup = self.new_setup()
        failures = []

        def report(step_id):
            try:
                for number in range(300):
                    setup.set(step_id, "active", "progress %d" % number)
                    setup.remember(**{step_id: number})
            except Exception as error:
                failures.append(error)

        threads = [threading.Thread(target=report, args=(step_id,)) for step_id in ("xcode", "key", "upload")]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        self.assertEqual(failures, [])
        with open(os.path.join(self.work, "status.json")) as source:
            self.assertEqual(set(json.load(source)["details"].values()), {"progress 299"})
        with open(os.path.join(self.work, "config.json")) as source:
            self.assertEqual(json.load(source), {"xcode": 299, "key": 299, "upload": 299})


class AnyAppTests(MacCase):
    """The same helper, a second app."""

    def test_the_next_app_on_the_same_mac_is_not_asked_for_the_key_again(self):
        self.download_key()
        self.mac.paste = ISSUER
        self.app_exists()
        first = self.new_setup()
        self.mac.events = {3: lambda: self.apple_finishes(first)}
        first.run()

        self.mac.paste = "nothing useful"
        self.mac.apps.append({"id": "app1", "attributes": {"bundleId": "com.example.heron", "name": "Heron"}})
        other_work = os.path.join(self.home, "heron-work")
        os.makedirs(other_work)
        self.mac.ticks, self.mac.builds = 0, []
        heron = tool.Setup(tool.App({"name": "Heron", "bundleId": "com.example.heron", "repo": "someone/heron"}), self.repo, self.mac, other_work)
        self.mac.events = {3: lambda: self.apple_finishes(heron)}
        heron.run()

        self.assertEqual(heron.failed, "")
        self.assertTrue(heron.finished)
        self.assertEqual([step["id"] for step in heron.status()["steps"]],
                         ["key", "bundle", "app", "testers", "xcode", "upload", "processing"])
        self.assertEqual(heron.open_checklist(), [])
        self.assertEqual([bundle["attributes"]["identifier"] for bundle in self.mac.bundles], ["com.example.duckpond", "com.example.heron"])
        with open(os.path.join(self.home, ".appstoreconnect", "setup.json")) as source:
            self.assertEqual(json.load(source), {"issuer": ISSUER, "key_id": KEY_ID})

    def test_the_steps_speak_of_the_app_they_are_for(self):
        steps = {step["id"]: step for step in tool.steps_for(tool.App({"name": "Tom & Jerry", "bundleId": "com.example.tj"}))}
        words = " ".join(steps["app"]["lines"])
        self.assertIn("Name: <b>Tom &amp; Jerry</b>", words)
        self.assertIn("<b>Tom &amp; Jerry - com.example.tj</b>", words)
        self.assertIn("SKU: <b>tomjerry</b>", words)
        self.assertEqual(steps["upload"]["title"], "Build Tom & Jerry and send it to Apple")
        self.assertIn("use <b>Duck Pond Two</b>", " ".join({s["id"]: s for s in tool.steps_for(pond())}["app"]["lines"]))

    def test_notes_left_by_the_first_app_still_count(self):
        with open(os.path.join(self.work, "config.json"), "w") as out:
            json.dump({"database": True, "issuer": ISSUER, "key_id": KEY_ID}, out)
        setup = self.new_setup()
        self.assertEqual(setup.step("database")["state"], "done")
        self.assertEqual(setup.issuer, ISSUER)


class ConfigTests(unittest.TestCase):
    def test_what_is_left_out_has_a_sensible_value(self):
        app = tool.App({"name": "Duck Pond", "bundleId": "com.example.duckpond"})
        self.assertEqual((app.sku, app.scheme, app.ios_dir, app.repo, app.name_if_taken, app.checklist),
                         ("duckpond", "Duck Pond", "ios", None, None, []))

    def test_mistakes_are_named(self):
        for values, word in (
            ({"bundleId": "com.example.x"}, '"name"'),
            ({"name": "X"}, '"bundleId"'),
            ({"name": "X", "bundleId": "not a bundle id"}, "com.example.myapp"),
            ({"name": "X", "bundleId": "com.example.x", "repo": "just-a-name"}, "owner/name"),
            ({"name": "X", "bundleId": "com.example.x", "checklist": [{"id": "key", "title": "Mine"}]}, "one of the setup's own"),
            ({"name": "X", "bundleId": "com.example.x", "checklist": [{"id": "Bad Id", "title": "Mine"}]}, '"id"'),
            ([], "one JSON object"),
        ):
            with self.assertRaises(tool.BadConfig) as raised:
                tool.App(values)
            self.assertIn(word, str(raised.exception))

    def test_it_is_read_from_the_file_at_the_top_of_the_repository(self):
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder, True)
        path = os.path.join(folder, tool.CONFIG_NAME)
        with self.assertRaises(tool.BadConfig):
            tool.App.load(path)
        with open(path, "w") as out:
            out.write("{ not json")
        with self.assertRaises(tool.BadConfig):
            tool.App.load(path)
        with open(path, "w") as out:
            json.dump(POND, out)
        self.assertEqual(tool.App.load(path).bundle_id, "com.example.duckpond")

    def test_this_repositorys_own_file_is_valid(self):
        root = tool.checkout_around(os.path.abspath(tool.__file__))
        self.assertIsNotNone(root)
        app = tool.App.load(os.path.join(root, tool.CONFIG_NAME))
        self.assertTrue(app.name and app.bundle_id)


class CheckoutTests(unittest.TestCase):
    def test_the_helper_knows_when_it_sits_in_the_repository(self):
        here = os.path.abspath(tool.__file__)
        self.assertEqual(tool.checkout_around(here), os.path.dirname(os.path.dirname(os.path.dirname(here))))
        self.assertIsNone(tool.checkout_around("/tmp/elsewhere/ios_setup.py"))


class TokenTests(unittest.TestCase):
    def test_the_token_is_a_valid_es256_jwt(self):
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder, True)
        key, public = os.path.join(folder, "AuthKey_X.p8"), os.path.join(folder, "public.pem")
        subprocess.run(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", key],
                       check=True, capture_output=True)
        subprocess.run(["openssl", "pkey", "-in", key, "-pubout", "-out", public], check=True, capture_output=True)
        for _ in range(8):  # r and s vary in length from one signature to the next
            token = tool.Apple(tool.Mac(), "KEYID12345", ISSUER, key).token()
            header, claims, signature = token.split(".")
            raw = base64.urlsafe_b64decode(signature + "==")
            self.assertEqual(len(raw), 64)
            r, s = int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big")

            def integer(value):
                data = value.to_bytes((value.bit_length() + 8) // 8, "big")
                return bytes([2, len(data)]) + data

            body = integer(r) + integer(s)
            der = os.path.join(folder, "signature.der")
            with open(der, "wb") as out:
                out.write(bytes([0x30, len(body)]) + body)
            checked = subprocess.run(["openssl", "dgst", "-sha256", "-verify", public, "-signature", der],
                                     input=("%s.%s" % (header, claims)).encode(), capture_output=True)
            self.assertEqual(checked.returncode, 0, checked.stdout)
            decoded = json.loads(base64.urlsafe_b64decode(claims + "=="))
            self.assertEqual(decoded["aud"], "appstoreconnect-v1")
            self.assertEqual(decoded["iss"], ISSUER)
            self.assertLessEqual(decoded["exp"] - decoded["iat"], 1200)

    def test_an_unreadable_key_gives_no_token(self):
        self.assertIsNone(tool.Apple(tool.Mac(), "K", ISSUER, "/nonexistent/key.p8").token())


class PageTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.home, True)
        self.setup = tool.Setup(pond(), self.home, FakeMac(self.home), self.home)
        self.server, self.url = tool.serve(self.setup)
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def fetch(self, path, data=None, host=None):
        request = urllib.request.Request(self.url.rstrip("/") + path, data=data, method="POST" if data is not None else "GET")
        if host:
            request.add_header("Host", host)
        try:
            with urllib.request.urlopen(request, timeout=5) as reply:
                return reply.status, reply.read()
        except urllib.error.HTTPError as error:
            return error.code, b""

    def test_the_page_and_its_status(self):
        code, page = self.fetch("/")
        self.assertEqual(code, 200)
        self.assertNotIn(b"Duck", page)  # the page itself is the same for every app; the name comes with the status
        code, body = self.fetch("/status")
        status = json.loads(body)
        self.assertEqual(status["app"], "Duck Pond")
        self.assertEqual([step["id"] for step in status["steps"]],
                         ["database", "key", "bundle", "app", "testers", "xcode", "upload", "processing"])
        self.assertNotIn(b"GitHub", page)

    def test_the_handoff_says_what_a_person_at_the_browser_has_to_do(self):
        text = tool.handoff(self.setup, self.url, "python3 ios_setup.py --work /somewhere")
        self.assertIn(self.url, text)
        self.assertIn("python3 ios_setup.py --work /somewhere", text)
        self.assertNotIn("GitHub", text)
        self.assertIn("1. **Create the database**", text)
        self.assertIn("Open https://example.com/db", text)
        self.assertIn("- Make one **here**.", text)
        self.assertIn('tick "I created the database"', text)
        self.assertIn("Bundle ID: choose **Duck Pond - com.example.duckpond**", text)
        self.assertIn("Users and Access > Integrations", text)
        self.assertNotIn("Register the app's ID", text)  # automatic steps are not anyone's job
        self.assertNotIn("<", text.replace("<b>", ""))
        self.setup.tick("database")
        self.assertIn("**Create the database** (already done)", tool.handoff(self.setup, self.url, "x"))

    def test_only_the_address_it_was_opened_on_works(self):
        port = self.server.server_address[1]
        for url in ("http://127.0.0.1:%d/" % port, "http://127.0.0.1:%d/status" % port, "http://127.0.0.1:%d/guess/status" % port):
            with self.assertRaises(urllib.error.HTTPError):
                urllib.request.urlopen(url, timeout=5)
        self.assertEqual(self.fetch("/status", host="evil.example")[0], 404)
        self.assertEqual(self.fetch("/tick", data=b"", host="evil.example")[0], 404)
        self.assertEqual(self.setup.step("database")["state"], "todo")

    def test_the_page_can_tick_the_database_and_hand_over_the_key(self):
        self.assertEqual(self.fetch("/tick", data=b"")[0], 404)
        self.assertEqual(self.fetch("/tick?id=key", data=b"")[0], 404)  # only the app's own checklist can be ticked
        self.assertEqual(self.setup.step("database")["state"], "todo")
        self.assertEqual([step["id"] for step in self.setup.open_checklist()], ["database"])
        self.assertEqual(self.fetch("/tick?id=database", data=b"")[0], 204)
        self.assertEqual(self.setup.step("database")["state"], "done")
        self.assertEqual(self.setup.open_checklist(), [])
        self.assertTrue(tool.Setup(pond(), self.home, FakeMac(self.home), self.home).step("database")["state"] == "done")
        self.assertEqual(self.fetch("/issuer", data=ISSUER.encode())[0], 204)
        self.assertEqual(self.setup.issuer, ISSUER)
        self.assertEqual(self.fetch("/key?name=AuthKey_%s.p8" % KEY_ID, data=PEM.encode())[0], 204)
        self.assertTrue(os.path.exists(os.path.join(self.home, ".appstoreconnect", "private_keys", "AuthKey_%s.p8" % KEY_ID)))
        self.assertEqual(self.fetch("/people", data=b'["u1"]')[0], 204)
        self.assertEqual(self.setup.chosen, ["u1"])
        self.assertEqual(self.fetch("/people", data=b"not json")[0], 400)


if __name__ == "__main__":
    unittest.main()
