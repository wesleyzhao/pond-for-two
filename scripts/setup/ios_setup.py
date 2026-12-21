#!/usr/bin/env python3
"""One-time setup that gets an iOS app from its repository into TestFlight.

Which app is said by testflight.json at the top of the repository (see scripts/setup/README.md).
Run it on the Mac of the Apple Developer account holder, from a copy of the repository:

    python3 scripts/setup/ios_setup.py

It opens one local page with the few things only a signed-in person can do (create an
App Store Connect API key, create the app record, anything the app's own checklist adds) and
does everything else itself: it checks the key, registers the App ID, makes a TestFlight group,
checks that Xcode can build for iPhone, builds the app on this Mac, uploads it and waits for
Apple. No simulator is downloaded: an archive for a real iPhone needs none. The build still
fetches what the project itself needs: Xcode fetches the packages the project names, and
scripts/setup/app.sh installs XcodeGen with Homebrew when it is missing, and says so.

It always builds on this Mac, and it builds the tree it was started in exactly as that tree
stands: no code is fetched first. Which commit that is gets recorded with the build number.
Nothing is handed to GitHub: this helper stores no secret there and starts nothing there. (The
repository has two workflows, both started only by a person. .github/workflows/testflight.yml
builds and uploads on GitHub's Macs with secrets a person stored; the README at the top of the
repository says how. .github/workflows/ios-verify.yml compiles a commit for a simulator and reads
no stored key, so it cannot upload.)

The key and its Issuer ID belong to the Apple team, not to one app: once a key that works is on
this Mac, the setup of every later app skips that step.

Nothing secret is printed, logged or kept outside this Mac. The key file is moved from Downloads
to ~/.appstoreconnect/private_keys, where Apple's own tools look for it. Standard library only;
needs macOS (curl, openssl, pbpaste, open).
"""

import argparse
import base64
import http.server
import json
import os
import platform
import re
import secrets
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse

CONFIG_NAME = "testflight.json"
ASC = "https://api.appstoreconnect.apple.com"

UUID = re.compile(r"^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")
KEY_FILE = re.compile(r"^AuthKey_([A-Z0-9]{8,12})(?: ?\(\d+\))?\.p8$")
BUNDLE = re.compile(r"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$")
REPO = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
STEP_ID = re.compile(r"^[a-z][a-z0-9-]{0,30}$")
# What may stand for a commit in a build setting and in last-build.txt: one plain word.
COMMIT = re.compile(r"^[A-Za-z0-9._-]{1,64}$")


class BadConfig(Exception):
    """testflight.json is missing something or says something that cannot be right."""


class App:
    """What the setup needs to know about one app: testflight.json at the top of its repository.

        name         the name under the icon, and the name asked for in App Store Connect
        bundleId     for example com.example.myapp
        repo         the GitHub repository the code lives in, owner/name (nothing here calls GitHub)
        sku          App Store Connect's own label for the app (default: the name in lower case)
        nameIfTaken  a second name to offer when Apple says the first is taken
        iosDir       the folder with the Xcode project or XcodeGen's project.yml (default: ios)
        scheme       the scheme to build (default: the name)
        checklist    extra things only a person can do, shown as steps to tick off; each has
                     id, title, lines (HTML), optional actions [{label, url}] and optional tick
    """

    def __init__(self, values):
        if not isinstance(values, dict):
            raise BadConfig("%s must hold one JSON object." % CONFIG_NAME)

        def text(key, default=None):
            value = values.get(key, default)
            if not isinstance(value, str) or not value.strip():
                raise BadConfig('%s needs a "%s".' % (CONFIG_NAME, key))
            return value.strip()

        self.name = text("name")
        self.bundle_id = text("bundleId")
        if not BUNDLE.match(self.bundle_id):
            raise BadConfig('"bundleId" should look like com.example.myapp, not %s.' % self.bundle_id)
        self.repo = text("repo", "-")
        if self.repo == "-":
            self.repo = None
        elif not REPO.match(self.repo):
            raise BadConfig('"repo" should look like owner/name, not %s.' % self.repo)
        self.sku = text("sku", re.sub(r"[^a-z0-9]+", "", self.name.lower()) or "app")
        self.name_if_taken = text("nameIfTaken", "-")
        if self.name_if_taken == "-":
            self.name_if_taken = None
        self.ios_dir = text("iosDir", "ios")
        self.scheme = text("scheme", self.name)
        self.checklist = []
        for entry in values.get("checklist") or []:
            if not isinstance(entry, dict) or not STEP_ID.match(str(entry.get("id", ""))) or not entry.get("title"):
                raise BadConfig('Every "checklist" entry needs an "id" (lower-case letters, digits, dashes) and a "title".')
            if entry["id"] in BUILT_IN_IDS or entry["id"] in [step["id"] for step in self.checklist]:
                raise BadConfig('The checklist id "%s" is used twice or is one of the setup\'s own.' % entry["id"])
            self.checklist.append({
                "id": entry["id"], "title": str(entry["title"]), "who": "you",
                "lines": [str(line) for line in entry.get("lines") or []],
                "actions": [{"label": str(action["label"]), "url": str(action["url"])} for action in entry.get("actions") or []],
                "tick": str(entry.get("tick") or "Done"),
            })

    @classmethod
    def load(cls, path):
        try:
            with open(path) as source:
                return cls(json.load(source))
        except OSError:
            raise BadConfig("There is no %s." % path)
        except ValueError as error:
            raise BadConfig("%s is not valid JSON: %s" % (path, error))

    def web(self, text):
        """Safe to put inside the page's own HTML."""
        return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


class Mac:
    """Everything the setup asks of the machine, in one place so tests can replace it."""

    home = os.path.expanduser("~")

    def run(self, args, stdin=None, env=None, timeout=120):
        """Runs a command; returns (exit code, stdout, stderr) as text."""
        try:
            done = subprocess.run(
                args, input=stdin, env=env, timeout=timeout, text=True,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            return done.returncode, done.stdout, done.stderr
        except subprocess.TimeoutExpired:
            return 124, "", "timed out"
        except OSError as error:
            return 127, "", str(error)

    def sign(self, key_path, message):
        """ECDSA P-256 / SHA-256 signature of `message` in DER, or None when the key is unusable."""
        try:
            done = subprocess.run(
                ["openssl", "dgst", "-sha256", "-sign", key_path], input=message,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30,
            )
        except (OSError, subprocess.TimeoutExpired):
            return None
        return done.stdout if done.returncode == 0 and done.stdout else None

    def start(self, args, env=None, cwd=None):
        """Starts a long-running command whose combined output is read line by line."""
        return subprocess.Popen(
            args, env=env, cwd=cwd, text=True, stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )

    def clipboard(self):
        return self.run(["pbpaste"], timeout=5)[1].strip()

    def open(self, url):
        self.run(["open", url], timeout=10)

    def sleep(self, seconds):
        time.sleep(seconds)


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der):
    """An ECDSA signature as openssl writes it (DER: SEQUENCE of two INTEGERs) in the
    fixed 64-byte r||s form that JWT's ES256 wants."""

    def read(data, at):
        if data[at] != 0x02:
            raise ValueError("not an integer")
        length = data[at + 1]
        start = at + 2
        return int.from_bytes(data[start:start + length], "big"), start + length

    if not der or der[0] != 0x30:
        raise ValueError("not a DER signature")
    at = 3 if der[1] & 0x80 else 2
    r, at = read(der, at)
    s, _ = read(der, at)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


class Apple:
    """The slice of the App Store Connect API the setup needs."""

    def __init__(self, mac, key_id, issuer, key_path):
        self.mac, self.key_id, self.issuer, self.key_path = mac, key_id, issuer, key_path

    def token(self):
        now = int(time.time())
        header = b64url(json.dumps({"alg": "ES256", "kid": self.key_id, "typ": "JWT"}).encode())
        claims = b64url(json.dumps(
            {"iss": self.issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
        ).encode())
        der = self.mac.sign(self.key_path, ("%s.%s" % (header, claims)).encode())
        if der is None:
            return None
        return "%s.%s.%s" % (header, claims, b64url(der_to_raw(der)))

    def call(self, method, path, body=None):
        """Returns (HTTP status, decoded JSON). Status 0 means the request never got an answer."""
        token = self.token()
        if token is None:
            return 401, {}
        # The token goes to curl on stdin so it never shows in the process list.
        config = 'header = "Authorization: Bearer %s"\n' % token
        args = ["curl", "-sS", "-g", "--max-time", "40", "-X", method, "-K", "-",
                "-w", "\n%{http_code}"]
        scratch = None
        if body is not None:
            config += 'header = "Content-Type: application/json"\n'
            handle, scratch = tempfile.mkstemp(suffix=".json")
            with os.fdopen(handle, "w") as out:
                json.dump(body, out)
            args += ["--data-binary", "@" + scratch]
        args.append(ASC + path)
        try:
            code, out, _ = self.mac.run(args, stdin=config, timeout=60)
        finally:
            if scratch:
                os.unlink(scratch)
        if code != 0:
            return 0, {}
        text, _, status = out.rpartition("\n")
        try:
            return int(status), (json.loads(text) if text.strip() else {})
        except ValueError:
            return int(status) if status.isdigit() else 0, {}


def problem(reply):
    """Apple's own sentence about what went wrong, when it sent one."""
    errors = reply.get("errors") if isinstance(reply, dict) else None
    if errors:
        return errors[0].get("detail") or errors[0].get("title") or ""
    return ""


BUILT_IN_IDS = ("key", "bundle", "app", "testers", "xcode", "upload", "processing")


def steps_for(app):
    """The page's steps for one app: its own checklist, Apple's, then the build on this Mac."""
    name, bundle = app.web(app.name), app.web(app.bundle_id)
    taken = (" (if Apple says the name is taken, use <b>%s</b>; this name only shows in App Store Connect)"
             % app.web(app.name_if_taken)) if app.name_if_taken else " (if Apple says the name is taken, add a word; this name only shows in App Store Connect)"
    apple = [
        {
            "id": "key", "title": "Create an App Store Connect key", "who": "you",
            "lines": [
                "Click <b>Open App Store Connect</b> and sign in. You land on <b>Users and Access &rsaquo; Integrations &rsaquo; App Store Connect API</b>.",
                "If you see <b>Request Access</b>, click it, tick the box and submit.",
                "Under <b>Team Keys</b> click <b>Generate API Key</b> (or the blue <b>+</b>). Name: <b>%s</b>. Access: <b>Admin</b>. Click <b>Generate</b>." % name,
                "Click <b>Download</b> on the new key's row and confirm. It can only be downloaded once; leave it in Downloads.",
                "Click <b>Copy</b> next to <b>Issuer ID</b> at the top of the list. This page picks up both by itself (if macOS asks whether to allow reading Downloads or pasting, click <b>Allow</b>).",
            ],
            "actions": [{"label": "Open App Store Connect", "url": "https://appstoreconnect.apple.com/access/integrations/api"}],
        },
        {"id": "bundle", "title": "Register the app's ID with Apple", "who": "auto", "lines": [], "actions": []},
        {
            "id": "app", "title": "Create the app in App Store Connect", "who": "you",
            "lines": [
                "Click <b>Open Apps</b>, then the blue <b>+</b> and <b>New App</b>.",
                "Platforms: <b>iOS</b>. Name: <b>%s</b>%s." % (name, taken),
                "Primary Language: <b>English (U.S.)</b>. Bundle ID: choose <b>%s - %s</b>. SKU: <b>%s</b>. User Access: <b>Full Access</b>."
                % (name, bundle, app.web(app.sku)),
                "Click <b>Create</b>. This page notices when the app exists.",
            ],
            "actions": [{"label": "Open Apps", "url": "https://appstoreconnect.apple.com/apps"}],
        },
        {"id": "testers", "title": "Set up TestFlight for you", "who": "auto", "lines": [], "actions": []},
    ]
    # The ending: this Mac builds the app and uploads it.
    here = [
        {"id": "xcode", "title": "Check that Xcode can build for iPhone", "who": "auto", "lines": [], "actions": []},
        {"id": "upload", "title": "Build %s and send it to Apple" % app.name, "who": "auto", "lines": [], "actions": []},
        {"id": "processing", "title": "Wait for Apple to put it in TestFlight", "who": "auto", "lines": [], "actions": []},
    ]
    return [dict(step) for step in app.checklist] + apple + here


class Fatal(Exception):
    """A step cannot continue without a change this script cannot make."""


class Setup:
    def __init__(self, app, repo, mac=None, work=None):
        """`repo` is the tree to build on this Mac: a checkout, or a copy of one without its history."""
        self.app = app
        self.repo = repo
        self.mac = mac or Mac()
        self.work = work or os.path.dirname(os.path.abspath(__file__))
        self.key_dir = os.path.join(self.mac.home, ".appstoreconnect", "private_keys")
        # Which key works with which Issuer ID is true for the whole Apple team, so it is kept
        # next to the keys, where the setup of the next app finds it. Neither value is a secret.
        self.team_notes = os.path.join(self.mac.home, ".appstoreconnect", "setup.json")
        self.downloads = os.path.join(self.mac.home, "Downloads")
        self.lock = threading.Lock()
        self.files = threading.RLock()  # the page's thread (a tick) and the worker both write the notes
        self.steps = [dict(step, state="todo", detail="") for step in steps_for(app)]
        self.people = []
        self.chosen = None
        self.finished = False
        self.failed = ""
        self.tried = set()
        self.refusal = ""
        self.issuer = None
        self.apple = None
        self.team_id = self.app_id = None
        self.testers_added = 0
        self.build = None
        self.commit = None
        saved = self.read_json("config.json")
        team = self.read_team_notes()
        self.issuer = saved.get("issuer") or team.get("issuer")
        self.saved_key_id = saved.get("key_id") or team.get("key_id")
        ticked = set(saved.get("ticked") or []) | ({"database"} if saved.get("database") else set())  # the first app's notes
        for step in app.checklist:
            if step["id"] in ticked:
                self.set(step["id"], "done")

    # ---- state shared with the page -------------------------------------------------

    def step(self, step_id):
        return next(step for step in self.steps if step["id"] == step_id)

    def set(self, step_id, state=None, detail=None):
        with self.lock:
            step = self.step(step_id)
            if state is not None:
                step["state"] = state
            if detail is not None:
                step["detail"] = detail
        self.save_status()

    def status(self):
        with self.lock:
            return {
                "steps": [dict(step) for step in self.steps],
                "people": list(self.people), "finished": self.finished, "failed": self.failed,
                "build": self.build, "app": self.app.name,
            }

    def save_status(self):
        """A copy on disk (no secrets) so progress can be read without the page."""
        with self.files:  # read and written in one go, so an older picture never lands on a newer one
            status = self.status()
            brief = {
                "steps": {step["id"]: step["state"] for step in status["steps"]},
                "details": {step["id"]: step["detail"] for step in status["steps"] if step["detail"]},
                "finished": status["finished"], "failed": status["failed"],
                "team_id": self.team_id, "app_id": self.app_id, "testers_added": self.testers_added,
                "waiting_for_choice": bool(status["people"]) and self.chosen is None,
                "build": self.build, "commit": self.commit,
            }
            self.write_json("status.json", brief)

    def read_json(self, name):
        try:
            with open(os.path.join(self.work, name)) as source:
                return json.load(source)
        except (OSError, ValueError):
            return {}

    def write_json(self, name, value):
        path = os.path.join(self.work, name)
        with self.files:
            with open(path + ".tmp", "w") as out:
                json.dump(value, out, indent=1)
            os.replace(path + ".tmp", path)

    def log(self, message):
        with self.files:
            with open(os.path.join(self.work, "setup.log"), "a") as out:
                out.write("%s %s\n" % (time.strftime("%H:%M:%S"), message))

    def remember(self, **values):
        # `files` is always taken before `lock`, never the other way round.
        with self.files:
            saved = self.read_json("config.json")
            saved.update(values)
            self.write_json("config.json", saved)

    # ---- what the page can tell us --------------------------------------------------

    def read_team_notes(self):
        try:
            with open(self.team_notes) as source:
                notes = json.load(source)
            return notes if isinstance(notes, dict) else {}
        except (OSError, ValueError):
            return {}

    def remember_for_the_team(self, issuer, key_id):
        try:
            os.makedirs(os.path.dirname(self.team_notes), mode=0o700, exist_ok=True)
            with self.files:
                with open(self.team_notes + ".tmp", "w") as out:
                    json.dump({"issuer": issuer, "key_id": key_id}, out, indent=1)
                os.replace(self.team_notes + ".tmp", self.team_notes)
        except OSError as error:
            self.log("team notes: %s" % error)  # the next app asks for the Issuer ID again, nothing worse

    def open_checklist(self):
        """The app's own steps nobody has ticked yet."""
        return [step for step in self.steps if step.get("tick") and step["state"] != "done"]

    def tick(self, step_id):
        if step_id not in [step["id"] for step in self.app.checklist]:
            return False
        with self.files:
            ticked = self.read_json("config.json").get("ticked") or []
            self.remember(ticked=sorted(set(ticked) | {step_id}))
        self.set(step_id, "done", "Ticked.")
        return True

    def offer_issuer(self, text):
        text = text.strip()
        if UUID.match(text):
            self.issuer = text.lower()
            return True
        return False

    def offer_key(self, name, data):
        match = KEY_FILE.match(os.path.basename(name))
        if not match or b"PRIVATE KEY" not in data or len(data) > 4096:
            return False
        self.store_key(match.group(1), data)
        return True

    def choose(self, ids):
        self.chosen = list(ids)

    # ---- step 2: the key ------------------------------------------------------------

    def store_key(self, key_id, data):
        os.makedirs(self.key_dir, mode=0o700, exist_ok=True)
        path = os.path.join(self.key_dir, "AuthKey_%s.p8" % key_id)
        handle = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(handle, "wb") as out:
            out.write(data)
        return path

    def key_candidates(self):
        """(key id, path) for every key file on this Mac, the newest first."""
        found, blocked = [], False
        for folder in (self.key_dir, self.downloads):
            try:
                names = os.listdir(folder)
            except PermissionError:
                blocked = True
                continue
            except OSError:
                continue
            for name in names:
                match = KEY_FILE.match(name)
                path = os.path.join(folder, name)
                try:
                    if match and os.path.getsize(path) < 4096:
                        found.append((os.path.getmtime(path), match.group(1), path))
                except OSError:
                    continue
        found.sort(reverse=True)
        if self.saved_key_id:
            found.sort(key=lambda entry: entry[1] != self.saved_key_id)
        return [(key_id, path) for _, key_id, path in found], blocked

    def find_key(self):
        self.set("key", "active", "Waiting for the key file and the Issuer ID.")
        while True:
            candidates, blocked = self.key_candidates()
            if candidates:
                # Only once a key is here, so the clipboard is not read before there is a reason to.
                copied = self.mac.clipboard().lower()
                if UUID.match(copied) and copied != self.issuer:
                    self.issuer = copied
            untried = [(key_id, path) for key_id, path in candidates if (self.issuer, key_id) not in self.tried]
            if self.issuer and untried:
                self.set("key", detail="Checking the key with Apple\u2026")
                for key_id, path in untried:
                    apple = Apple(self.mac, key_id, self.issuer, path)
                    status, reply = apple.call("GET", "/v1/apps?limit=1")
                    self.log("key check %s -> %s" % (key_id, status))
                    if status == 200:
                        if os.path.dirname(path) != self.key_dir:
                            with open(path, "rb") as source:
                                apple.key_path = self.store_key(key_id, source.read())
                            os.unlink(path)
                        self.apple = apple
                        self.remember(issuer=self.issuer, key_id=key_id)
                        self.remember_for_the_team(self.issuer, key_id)
                        self.set("key", "done", "Key %s works. It now lives in ~/.appstoreconnect/private_keys." % key_id)
                        return
                    if status == 0 or status == 429 or status >= 500:
                        self.refusal = "Could not reach Apple. Trying again\u2026"
                        break
                    self.tried.add((self.issuer, key_id))
                    self.refusal = (
                        "Apple refused that key (%s). Create a new key with Admin access and download it." % (problem(reply) or "no access")
                        if status == 403 else
                        "Apple did not accept that Issuer ID with the key in Downloads. Click Copy next to Issuer ID again, or paste it below.")
                self.set("key", detail=self.refusal)
            elif not (self.issuer and candidates):
                parts = [
                    "Key file: found." if candidates else (
                        "Key file: macOS is not letting this page read Downloads; choose the file below."
                        if blocked else "Key file: not downloaded yet."),
                    "Issuer ID: copied." if self.issuer else "Issuer ID: not copied yet.",
                ]
                self.set("key", detail=" ".join(parts))
            self.mac.sleep(1.5)

    # ---- steps 3 to 5: Apple --------------------------------------------------------

    def ask(self, step_id, method, path, body=None, accept=(200, 201)):
        """An App Store Connect call that waits out network trouble and stops on a real refusal."""
        while True:
            status, reply = self.apple.call(method, path, body)
            self.log("%s %s -> %s" % (method, path.split("?")[0], status))
            if status in accept:
                return status, reply
            if status in (0, 429) or status >= 500:
                self.set(step_id, detail="Apple is not answering. Trying again\u2026")
                self.mac.sleep(5)
                continue
            raise Fatal(problem(reply) or "Apple answered %s." % status)

    def register_bundle(self):
        self.set("bundle", "active", "Asking Apple\u2026")
        query = "/v1/bundleIds?filter[identifier]=%s&limit=200" % self.app.bundle_id
        _, reply = self.ask("bundle", "GET", query)
        mine = [item for item in reply.get("data", []) if item["attributes"]["identifier"] == self.app.bundle_id]
        if not mine:
            body = {"data": {"type": "bundleIds", "attributes": {
                "identifier": self.app.bundle_id, "name": self.app.name, "platform": "IOS"}}}
            _, created = self.ask("bundle", "POST", "/v1/bundleIds", body)
            mine = [created["data"]]
        self.team_id = mine[0]["attributes"].get("seedId")
        if not self.team_id:
            raise Fatal("Apple did not say which team this App ID belongs to.")
        # Kept with the key id and the issuer, so that a later build finds all three in one file
        # (notes.py reads it). status.json has it too, but only until the next run starts.
        self.remember(team_id=self.team_id)
        self.set("bundle", "done", "%s is registered to team %s." % (self.app.bundle_id, self.team_id))

    def find_app(self):
        query = "/v1/apps?filter[bundleId]=%s&limit=200" % self.app.bundle_id
        while True:
            _, reply = self.ask("app", "GET", query)
            mine = [item for item in reply.get("data", []) if item["attributes"]["bundleId"] == self.app.bundle_id]
            if mine:
                self.app_id = mine[0]["id"]
                self.set("app", "done", "\u201c%s\u201d exists." % mine[0]["attributes"].get("name", self.app.name))
                return
            self.set("app", "active", "Waiting for the app to appear.")
            self.mac.sleep(4)

    def set_up_testers(self):
        self.set("testers", "active", "Making an internal TestFlight group\u2026")
        try:
            _, reply = self.ask("testers", "GET", "/v1/apps/%s/betaGroups?limit=200" % self.app_id)
            groups = [group for group in reply.get("data", []) if group["attributes"].get("isInternalGroup")]
            if groups:
                group_id = groups[0]["id"]
            else:
                body = {"data": {
                    "type": "betaGroups",
                    "attributes": {"name": self.app.name, "isInternalGroup": True, "hasAccessToAllBuilds": True},
                    "relationships": {"app": {"data": {"type": "apps", "id": self.app_id}}},
                }}
                _, created = self.ask("testers", "POST", "/v1/betaGroups", body)
                group_id = created["data"]["id"]
            _, reply = self.ask("testers", "GET", "/v1/users?limit=200")
            users = reply.get("data", [])
            if len(users) > 1:
                # A team with several people: only the ones picked on the page get the app.
                with self.lock:
                    self.people = [{
                        "id": user["id"],
                        "name": ("%s %s" % (user["attributes"].get("firstName", ""), user["attributes"].get("lastName", ""))).strip(),
                    } for user in users]
                self.set("testers", detail="Choose who should get the app in TestFlight.")
                while self.chosen is None:
                    self.mac.sleep(1)
                users = [user for user in users if user["id"] in self.chosen]
                with self.lock:
                    self.people = []
            for user in users:
                attributes = user["attributes"]
                body = {"data": {
                    "type": "betaTesters",
                    "attributes": {"email": attributes.get("username"), "firstName": attributes.get("firstName"),
                                   "lastName": attributes.get("lastName")},
                    "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group_id}]}},
                }}
                self.ask("testers", "POST", "/v1/betaTesters", body, accept=(201, 409))
                self.testers_added += 1
            self.set("testers", "done", "Builds will show up in the TestFlight app on your iPhone, signed in with the same Apple ID.")
        except Fatal as refusal:
            # Not worth stopping for: the build still uploads, and adding a tester by hand is two clicks.
            self.log("testers: %s" % refusal)
            self.set("testers", "warn", "Could not add you as a tester automatically (%s). After the first build arrives: "
                     "App Store Connect \u203a TestFlight \u203a Internal Testing \u203a + \u203a add yourself." % refusal)

    # ---- steps 6 to 8: build on this Mac ----------------------------------------------

    def prepare_xcode(self):
        """Xcode is installed, its license is accepted and it has the iPhone SDK. That is all an
        archive for generic/platform=iOS needs: no simulator runtime, so nothing is downloaded
        here (a runtime is about 9 GB, and only the UI tests on a simulator want one)."""
        self.set("xcode", "active", "Checking Xcode\u2026")
        code, out, complaint = self.mac.run(["xcodebuild", "-version"], timeout=60)
        self.stop_for_the_license(out + complaint)
        if code != 0:
            raise Fatal("Xcode is not installed, or has not been opened yet. Install Xcode from the App Store, "
                        "open it once, then run this again.")
        version = (out.splitlines() or ["Xcode"])[0].strip()
        code, sdk, complaint = self.mac.run(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], timeout=60)
        self.stop_for_the_license(sdk + complaint)
        if code != 0 or not sdk.strip():
            raise Fatal("Xcode is not set up for iPhone apps. Open Xcode once, let it finish installing, then run this again.")
        self.set("xcode", "done", "%s can build for iPhone (iOS %s SDK)." % (version, sdk.strip()))

    def stop_for_the_license(self, said):
        # Each new version of Xcode wants its license accepted again, by someone with the password.
        if "license" in said.lower():
            raise Fatal("Xcode was updated and asks for its license again. Open Terminal, run "
                        "sudo xcodebuild -license accept (it asks for this Mac's password), then run this again.")

    def source_commit(self):
        """The commit the tree being built was made from, or None when nothing says.

        A git checkout says it itself, with "-dirty" added when its files are not that commit's.
        A tree unpacked from an archive has no history: whoever unpacked it writes the commit
        into a file named SOURCE_COMMIT at its top."""
        if os.path.exists(os.path.join(self.repo, ".git")):
            code, out, _ = self.mac.run(["git", "-C", self.repo, "rev-parse", "HEAD"], timeout=20)
            commit = out.strip()
            if code != 0 or not COMMIT.match(commit):
                return None
            # A status git cannot give counts as changed: the build is not provably that commit.
            code, changed, _ = self.mac.run(["git", "-C", self.repo, "status", "--porcelain"], timeout=60)
            return commit + ("-dirty" if code != 0 or changed.strip() else "")
        try:
            with open(os.path.join(self.repo, "SOURCE_COMMIT")) as source:
                words = source.read(200).split()
        except (OSError, ValueError):
            return None
        return words[0] if words and COMMIT.match(words[0]) else None

    def build_and_upload(self):
        self.set("upload", "active", "Starting the build\u2026")
        script = os.path.join(self.repo, "scripts", "testflight_local.sh")
        if not os.path.isfile(script):
            raise Fatal("%s is missing. Is %s a copy of the repository?" % (script, self.repo))
        build = time.strftime("%Y%m%d%H%M", time.gmtime())
        # The key itself stays in its file; the build is only told where it is.
        env = dict(os.environ, ASC_KEY_ID=self.apple.key_id, ASC_ISSUER_ID=self.apple.issuer,
                   ASC_KEY_PATH=self.apple.key_path, APPLE_TEAM_ID=self.team_id, BUILD_NUMBER=build)
        # The tree is built as it stands. Nothing is pulled into it first: a pull that failed used
        # to be ignored, and the build then went ahead with whatever happened to be there.
        commit = self.source_commit()
        if commit:
            env["SOURCE_COMMIT"] = commit
        self.log("building %s from %s" % (build, commit or "a tree that does not say which commit it is"))
        job = self.mac.start(["/bin/bash", script], env, cwd=self.repo)
        last = ""
        for line in job.stdout:
            if line.startswith("==> "):
                last = line[4:].strip()
                self.log("upload: %s" % last)
                self.set("upload", detail=last)
        job.wait()
        if job.returncode != 0:
            raise Fatal(last or "The build stopped without saying why. Logs are in %s/ios/build/testflight." % self.repo)
        self.build, self.commit = build, commit
        self.remember(build=build, commit=commit)
        self.set("upload", "done", "Build %s was sent to Apple." % build)

    def wait_for_processing(self):
        """Apple takes 5 to 15 minutes to make an upload installable. Never fatal: the upload is done."""
        self.set("processing", "active", "Apple is processing build %s (usually 5 to 15 minutes)\u2026" % self.build)
        query = "/v1/builds?filter[app]=%s&filter[version]=%s&limit=1" % (self.app_id, self.build)
        state = None
        try:
            for _ in range(180):
                _, reply = self.ask("processing", "GET", query)
                builds = reply.get("data", [])
                state = builds[0]["attributes"].get("processingState") if builds else None
                if state in ("VALID", "FAILED", "INVALID"):
                    break
                self.set("processing", detail="Apple is processing build %s (usually 5 to 15 minutes)\u2026" % self.build)
                self.mac.sleep(10)
        except Fatal as refusal:
            self.log("processing: %s" % refusal)
            state = "UNKNOWN"
        if state == "VALID":
            self.set("processing", "done", "Build %s is in TestFlight. Open the TestFlight app on your iPhone." % self.build)
        elif state in ("FAILED", "INVALID"):
            self.set("processing", "warn", "Apple rejected build %s while processing it. The reason is in the email "
                     "Apple sent to the account holder." % self.build)
        else:
            self.set("processing", "warn", "Apple is still processing build %s. It appears in TestFlight by itself "
                     "when that finishes." % self.build)

    # ---- the whole thing ------------------------------------------------------------

    def run(self):
        current = "key"
        try:
            self.find_key()
            for current, action in (("bundle", self.register_bundle), ("app", self.find_app),
                                    ("testers", self.set_up_testers), ("xcode", self.prepare_xcode),
                                    ("upload", self.build_and_upload), ("processing", self.wait_for_processing)):
                action()
            with self.lock:
                self.finished = True
        except Fatal as refusal:
            self.log("stopped at %s: %s" % (current, refusal))
            with self.lock:
                self.failed = str(refusal)
            self.set(current, "error", str(refusal))
        except Exception as error:  # Shown on the page instead of dying silently in a thread.
            self.log("crashed at %s: %r" % (current, error))
            with self.lock:
                self.failed = "Unexpected problem: %s" % error
            self.set(current, "error", self.failed)
        finally:
            self.save_status()


PAGE = r"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Setup</title>
<style>
  :root { color-scheme: light dark; --ink:#111; --soft:#6b6b6b; --line:#e3e3e3; --card:#fff; --page:#fafafa; --go:#0a7; --blue:#0a66e0; --warn:#b26a00; --bad:#c62828; }
  @media (prefers-color-scheme: dark) { :root { --ink:#f2f2f2; --soft:#a0a0a0; --line:#2c2c2e; --card:#1c1c1e; --page:#000; --blue:#4a9bff; --go:#30d158; --warn:#ffb340; --bad:#ff6b6b; } }
  * { box-sizing: border-box; }
  body { margin:0; background:var(--page); color:var(--ink); font:16px/1.5 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif; }
  main { max-width: 680px; margin: 0 auto; padding: 44px 20px 80px; }
  h1 { font-size: 28px; line-height: 1.2; margin: 0 0 6px; letter-spacing: -0.02em; }
  .lead { color: var(--soft); margin: 0 0 28px; }
  .step { background: var(--card); border: 1px solid var(--line); border-radius: 14px; padding: 16px 18px; margin: 0 0 12px; }
  .head { display:flex; align-items:center; gap:12px; }
  .dot { flex:none; width:26px; height:26px; border-radius:50%; border:2px solid var(--line); display:grid; place-items:center; font-size:14px; font-weight:700; color:var(--soft); }
  .done .dot { background:var(--go); border-color:var(--go); color:#fff; }
  .warn .dot { background:var(--warn); border-color:var(--warn); color:#fff; }
  .error .dot { background:var(--bad); border-color:var(--bad); color:#fff; }
  .active .dot { border-color:var(--blue); color:var(--blue); }
  .title { font-weight:600; flex:1; }
  .tag { font-size:12px; color:var(--soft); border:1px solid var(--line); border-radius:999px; padding:1px 9px; white-space:nowrap; }
  .active .tag.you { color:#fff; background:var(--blue); border-color:var(--blue); }
  ol { margin:12px 0 4px; padding-left: 22px; } li { margin: 6px 0; }
  .detail { color:var(--soft); margin:8px 0 0 38px; font-size:14.5px; overflow-wrap:anywhere; }
  .error .detail { color:var(--bad); } .warn .detail { color:var(--warn); }
  .body { margin-left:38px; }
  a.button, button { display:inline-block; font:inherit; font-weight:600; color:#fff; background:var(--blue); border:0; border-radius:10px; padding:9px 16px; margin:10px 8px 2px 0; text-decoration:none; cursor:pointer; }
  button.plain { background:transparent; color:var(--blue); border:1px solid var(--line); }
  label.tick { display:flex; gap:10px; align-items:center; margin-top:12px; font-weight:600; cursor:pointer; }
  input[type=checkbox] { width:20px; height:20px; }
  input[type=text] { font:inherit; width:100%; max-width:360px; padding:8px 10px; border:1px solid var(--line); border-radius:8px; background:transparent; color:inherit; }
  .small { font-size:13.5px; color:var(--soft); margin-top:12px; }
  .end { border-color:var(--go); }
  .spin { display:inline-block; width:12px; height:12px; border:2px solid var(--line); border-top-color:var(--blue); border-radius:50%; animation:turn 0.9s linear infinite; vertical-align:-1px; margin-right:6px; }
  @keyframes turn { to { transform: rotate(360deg); } }
  @media (prefers-reduced-motion: reduce) { .spin { animation: none; } }
</style></head><body><main>
<h1 id="name">Setup</h1>
<p class="lead">A few short visits to pages only you can sign in to. Everything else happens by itself, and this page ticks things off as it sees them. Steps marked <b>You</b> need you.</p>
<div id="steps"></div>
<div id="end"></div>
</main>
<script>
const base = location.pathname.replace(/\/$/, "");
const post = (path, body) => fetch(base + path, { method: "POST", body: body || "" });
let last = "";
function draw(s) {
  const text = JSON.stringify(s);
  if (text === last) return;
  last = text;
  const open = document.activeElement && document.activeElement.id === "issuer" ? document.activeElement.value : null;
  const html = s.steps.map((step, i) => {
    const mark = { done: "\u2713", warn: "!", error: "!" }[step.state] || (i + 1);
    const mine = step.who === "you";
    const live = step.state === "active" || (step.tick && step.state === "todo");
    let body = "";
    if (live && step.lines.length) {
      body += "<ol>" + step.lines.map(l => "<li>" + l + "</li>").join("") + "</ol>";
      body += step.actions.map(a => `<a class="button" target="_blank" rel="noopener" href="${a.url}">${a.label}</a>`).join("");
      if (step.tick) body += `<label class="tick"><input type="checkbox" onchange="post('/tick?id=${step.id}')"> ${escapeHtml(step.tick)}</label>`;
      if (step.id === "key") body += `<div class="small">If nothing is picked up: paste the Issuer ID here <input id="issuer" type="text" placeholder="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" oninput="post('/issuer', this.value)"> or choose the downloaded key file <input type="file" accept=".p8" onchange="sendKey(this)"></div>`;
    }
    if (step.id === "testers" && s.people.length) {
      body += "<div>" + s.people.map(p => `<label class="tick"><input type="checkbox" class="person" value="${p.id}"> ${escapeHtml(p.name || "Unnamed")}</label>`).join("") +
        `<button onclick="pick()">Add to TestFlight</button><button class="plain" onclick="post('/people', '[]')">Skip</button></div>`;
    }
    const busy = step.state === "active" && !mine ? '<span class="spin"></span>' : "";
    return `<section class="step ${step.state}"><div class="head"><div class="dot">${mark}</div><div class="title">${escapeHtml(step.title)}</div>` +
      `<span class="tag ${mine ? "you" : ""}">${mine ? "You" : "Automatic"}</span></div>` +
      (body ? `<div class="body">${body}</div>` : "") +
      (step.detail ? `<div class="detail">${busy}${escapeHtml(step.detail)}</div>` : "") + "</section>";
  }).join("");
  document.getElementById("steps").innerHTML = html;
  if (open !== null) { const field = document.getElementById("issuer"); if (field) { field.value = open; field.focus(); } }
  const app = escapeHtml(s.app);
  document.title = s.app + " setup";
  document.getElementById("name").textContent = s.app + " setup";
  const unticked = s.steps.filter(step => step.tick && step.state !== "done").map(step => escapeHtml(step.title));
  const db = unticked.length === 0;
  const left = db ? "" : `Still to tick off above: ${unticked.join(", ")}. `;
  const phone = "On your iPhone, install <b>TestFlight</b> from the App Store and sign in with the same Apple ID";
  const words = [db ? "All done here." : `${app} is on its way to your iPhone.`, `${left}${phone}; ${app} is listed there as soon as Apple has processed build ${s.build || ""}. You can close this tab.`];
  document.getElementById("end").innerHTML = s.finished
    ? `<section class="step end"><div class="title">${words[0]}</div><div class="small">${words[1]}</div></section>`
    : "";
}
function escapeHtml(t) { return t.replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c])); }
function pick() { post("/people", JSON.stringify([...document.querySelectorAll(".person:checked")].map(b => b.value))); }
async function sendKey(input) { const file = input.files[0]; if (file) post("/key?name=" + encodeURIComponent(file.name), await file.arrayBuffer()); }
async function poll() {
  try { draw(await (await fetch(base + "/status", { cache: "no-store" })).json()); } catch (e) { /* the helper has finished and gone; keep what is shown */ }
  setTimeout(poll, 1200);
}
poll();
</script></body></html>
"""


def serve(setup, port=0):
    """The local page. Only this Mac can reach it, and only with the random path it was opened on."""
    gate = "/" + secrets.token_urlsafe(12)

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, code, body=b"", kind="text/plain"):
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def route(self):
            host = (self.headers.get("Host") or "").split(":")[0]
            parsed = urllib.parse.urlparse(self.path)
            if host not in ("127.0.0.1", "localhost") or not parsed.path.startswith(gate):
                return None, None
            return parsed.path[len(gate):] or "/", urllib.parse.parse_qs(parsed.query)

        def do_GET(self):
            path, _ = self.route()
            if path == "/":
                self.reply(200, PAGE.encode(), "text/html; charset=utf-8")
            elif path == "/status":
                self.reply(200, json.dumps(setup.status()).encode(), "application/json")
            else:
                self.reply(404)

        def do_POST(self):
            path, query = self.route()
            length = min(int(self.headers.get("Content-Length") or 0), 8192)
            body = self.rfile.read(length) if length else b""
            if path == "/tick":
                if not setup.tick((query.get("id") or [""])[0]):
                    return self.reply(404)
            elif path == "/issuer":
                setup.offer_issuer(body.decode("utf-8", "replace"))
            elif path == "/key":
                setup.offer_key((query.get("name") or [""])[0], body)
            elif path == "/people":
                try:
                    setup.choose([str(item) for item in json.loads(body or b"[]")])
                except ValueError:
                    return self.reply(400)
            else:
                return self.reply(404)
            self.reply(204)

    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, "http://127.0.0.1:%d%s/" % (server.server_address[1], gate)


def plain(html):
    """A step's line as text: the page's markup and entities turned back into words."""
    text = re.sub(r"</?b>", "**", html)
    text = re.sub(r"<[^>]+>", "", text)
    for entity, character in (("&rsaquo;", ">"), ("&#8984;", "Cmd-"), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">")):
        text = text.replace(entity, character)
    return text


def handoff(setup, url, command):
    """What to hand a helper who can click in this Mac's browser (another Claude session with
    browser control, or a person) when whoever started the setup cannot: the page's address and
    the steps that need a signed-in human, as text."""
    app = setup.app
    lines = [
        "# %s: the setup steps that need a browser" % app.name,
        "",
        "A setup helper for the iOS app %s (%s) is running on this Mac and is serving this page:" % (app.name, app.bundle_id),
        "",
        "    %s" % url,
        "",
        "The page shows each step, ticks it off by itself when it sees it done, and says what to",
        "click. The steps marked You need someone at the browser; that is what is asked of you.",
        "The owner signs in to Apple and anything else personally: never type or ask for",
        "passwords or sign-in codes. If the page is gone, start it again (it opens a new address):",
        "",
        "    %s" % command,
        "",
        "## Steps",
        "",
    ]
    number = 0
    for step in setup.steps:
        if step["who"] != "you":
            continue
        number += 1
        state = " (already done)" if step["state"] == "done" else ""
        lines.append("%d. **%s**%s" % (number, step["title"], state))
        for action in step["actions"]:
            lines.append("   Open %s" % action["url"])
        for line in step["lines"]:
            lines.append("   - %s" % plain(line))
        if step.get("tick"):
            lines.append("   - Then tick \"%s\" on the setup page." % step["tick"])
        lines.append("")
    lines += [
        "If a working App Store Connect key is already on this Mac, the key step ticks itself off",
        "and needs nothing. Progress is also written to %s," % os.path.join(setup.work, "status.json"),
        "so there is no need to report back.",
        "",
        "## Please do not",
        "",
        "- Buy, upgrade or accept anything that shows a price: stop and ask the owner.",
        "- Change code or open the key file.",
        "",
        "Done means the page shows its green box at the bottom.",
        "",
    ]
    return "\n".join(lines)


def checkout_around(path):
    """The tree this file sits in (scripts/setup/ inside it), or None for a lone copy."""
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(path))))
    return root if os.path.isfile(os.path.join(root, CONFIG_NAME)) else None


def main():
    options = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    options.add_argument("--repo", help="the tree to build on this Mac (default: the one this file is in)")
    options.add_argument("--config", help="the app's %s (default: at the top of that tree)" % CONFIG_NAME)
    options.add_argument("--work", help="folder for this helper's notes: status.json, config.json, setup.log (default: next to this file)")
    chosen = options.parse_args()
    if platform.system() != "Darwin":
        sys.exit("Run this on the Mac that is signed in to the Apple Developer account.")
    repo = os.path.abspath(chosen.repo) if chosen.repo else checkout_around(__file__)
    if not repo:
        sys.exit("Build what? Run this from a copy of the repository (%s at its top), or pass --repo." % CONFIG_NAME)
    config = chosen.config or os.path.join(repo, CONFIG_NAME)
    try:
        app = App.load(config)
    except BadConfig as problem_found:
        sys.exit(str(problem_found))
    if chosen.work:
        os.makedirs(chosen.work, exist_ok=True)
    setup = Setup(app, repo, work=chosen.work)
    server, url = serve(setup)
    setup.log("started")
    setup.save_status()
    command = " ".join(["python3", os.path.abspath(__file__)] + sys.argv[1:])
    with open(os.path.join(setup.work, "HANDOFF.md"), "w") as out:
        out.write(handoff(setup, url, command))
    setup.mac.open(url)
    print("%s setup is open in your browser: %s" % (app.name, url), flush=True)
    print("For someone else to do the clicking, hand them %s" % os.path.join(setup.work, "HANDOFF.md"), flush=True)
    worker = threading.Thread(target=setup.run, daemon=True)
    worker.start()
    worker.join()
    # Leave the page up long enough to show how it ended and to take what is left of the checklist.
    deadline = time.time() + 1800
    while time.time() < deadline and setup.open_checklist() and not setup.failed:
        time.sleep(2)
    time.sleep(20)
    server.shutdown()
    print("Setup %s." % ("stopped: " + setup.failed if setup.failed else "finished"), flush=True)


if __name__ == "__main__":
    main()
