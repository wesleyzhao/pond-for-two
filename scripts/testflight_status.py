#!/usr/bin/env python3
"""Says where the TestFlight builds stand. Free: it only asks App Store Connect.

    python3 scripts/testflight_status.py                 # the latest builds
    python3 scripts/testflight_status.py --wait          # until the newest one is processed
    python3 scripts/testflight_status.py --wait 202612200512

Which app is said by testflight.json at the top of the repository (or --bundle). Run it on a
machine that has the App Store Connect key: the file is looked for at ASC_KEY_PATH, then in
~/.appstoreconnect/private_keys. The key id and issuer come from ASC_KEY_ID and ASC_ISSUER_ID,
or from the notes the setup helper left: its config.json (--work says in which folder), then
~/.appstoreconnect/setup.json, which it writes for every app of the team. scripts/setup/notes.py
does that reading, for this script and for the upload script alike.
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "setup"))
import notes  # noqa: E402
from ios_setup import CONFIG_NAME, App, Apple, BadConfig, Mac  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

DONE = ("VALID", "FAILED", "INVALID")


def credentials(work):
    """(key id, issuer, key path), from the environment first and the helper's notes second."""
    known = notes.known(work)
    key_id, issuer = known.get("ASC_KEY_ID"), known.get("ASC_ISSUER_ID")
    if not key_id or not issuer:
        sys.exit("Set ASC_KEY_ID and ASC_ISSUER_ID, or point --work at the setup helper's folder.")
    path = os.environ.get("ASC_KEY_PATH") or os.path.join(
        os.path.expanduser("~"), ".appstoreconnect", "private_keys", "AuthKey_%s.p8" % key_id)
    if not os.path.isfile(path):
        sys.exit("There is no key file at %s." % path)
    return key_id, issuer, path


def get(apple, path):
    status, reply = apple.call("GET", path)
    if status != 200:
        errors = reply.get("errors") or [{}]
        sys.exit("App Store Connect answered %s: %s" % (status, errors[0].get("detail") or errors[0].get("title") or "no detail"))
    return reply


def builds(apple, app_id, number=None, limit=5):
    """Newest first: [{number, state, testing, uploaded, expired}]."""
    path = "/v1/builds?filter[app]=%s&sort=-uploadedDate&limit=%d&include=buildBetaDetail" % (app_id, limit)
    if number:
        path += "&filter[version]=%s" % number
    reply = get(apple, path)
    details = {item["id"]: item["attributes"] for item in reply.get("included", []) if item["type"] == "buildBetaDetails"}
    found = []
    for build in reply.get("data", []):
        detail = (build.get("relationships", {}).get("buildBetaDetail", {}).get("data") or {}).get("id")
        found.append({
            "number": build["attributes"].get("version"),
            "state": build["attributes"].get("processingState"),
            "testing": details.get(detail, {}).get("internalBuildState"),
            "uploaded": build["attributes"].get("uploadedDate"),
            "expired": build["attributes"].get("expired"),
        })
    return found


def line(build):
    return "build %s  %s  testers: %s  uploaded %s%s" % (
        build["number"], build["state"], build["testing"] or "-", build["uploaded"], "  (expired)" if build["expired"] else "")


def main():
    options = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    options.add_argument("--bundle", help="bundle id of the app (default: the one in %s)" % CONFIG_NAME)
    options.add_argument("--work", default=notes.DEFAULT_WORK, help="folder with the setup helper's config.json")
    options.add_argument("--wait", nargs="?", const="", metavar="BUILD",
                         help="wait until this build number (default: the newest) has finished processing")
    options.add_argument("--minutes", type=int, default=30, help="how long --wait waits (default: %(default)s)")
    chosen = options.parse_args()

    if not chosen.bundle:
        try:
            chosen.bundle = App.load(os.path.join(ROOT, CONFIG_NAME)).bundle_id
        except BadConfig as trouble:
            sys.exit("%s Or pass --bundle." % trouble)
    apple = Apple(Mac(), *credentials(chosen.work))
    apps = get(apple, "/v1/apps?filter[bundleId]=%s&limit=1" % chosen.bundle).get("data", [])
    if not apps:
        sys.exit("No app with bundle id %s in App Store Connect." % chosen.bundle)
    app_id = apps[0]["id"]

    if chosen.wait is None:
        found = builds(apple, app_id)
        print("\n".join(line(build) for build in found) if found else "No builds yet.")
        return

    deadline = time.time() + chosen.minutes * 60
    last = None
    while True:
        found = builds(apple, app_id, chosen.wait or None, limit=1)
        now = line(found[0]) if found else "build %s  not listed yet" % (chosen.wait or "(none)")
        if now != last:
            print(now, flush=True)
            last = now
        if found and found[0]["state"] in DONE:
            sys.exit(0 if found[0]["state"] == "VALID" else 2)
        if time.time() > deadline:
            sys.exit(3)
        time.sleep(20)


if __name__ == "__main__":
    main()
