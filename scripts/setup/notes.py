#!/usr/bin/env python3
"""The three values every build after the first needs, which the setup helper wrote down:
which key, which issuer, which team.

Both scripts that talk to Apple after the first build read them here, so the two cannot come to
disagree about where a value is kept: scripts/testflight_status.py imports this file, and
scripts/testflight_local.sh runs it and reads the lines it prints.

A value in the environment wins. One that is missing there is looked for in the helper's notes:

    ASC_KEY_ID, ASC_ISSUER_ID   config.json in the helper's work folder, then
                                ~/.appstoreconnect/setup.json, which the helper writes for every
                                app of the team
    APPLE_TEAM_ID               config.json in the work folder, then status.json next to it: the
                                helper used to keep the team only there

    python3 scripts/setup/notes.py --work <the helper's work folder>

prints one NAME=value line for each value the environment does not have and the notes do. That
is for the upload script to read, not for a person or a log: the values are no secrets, but they
are nobody else's business either.
"""
import argparse
import json
import os
import re
import sys

# Where the notes are when nobody says: next to the helper, where it keeps them without --work.
DEFAULT_WORK = os.path.dirname(os.path.abspath(__file__))

# The name in the environment, and the name the helper's notes use for the same value.
NAMES = (("ASC_KEY_ID", "key_id"), ("ASC_ISSUER_ID", "issuer"), ("APPLE_TEAM_ID", "team_id"))

# A value from a file ends up as one line of output and as an argument of xcodebuild, so only one
# plain word is taken for one. All three are letters, digits and dashes when Apple makes them.
PLAIN = re.compile(r"[A-Za-z0-9._-]{1,64}\Z")


def read(path):
    """What one file of notes says; nothing when it is missing, damaged or not a set of names."""
    try:
        with open(path) as source:
            notes = json.load(source)
    except (OSError, ValueError):
        return {}
    return notes if isinstance(notes, dict) else {}


def known(work, environ=None, home=None):
    """{name in the environment: value} for each of the three values that is known."""
    environ = os.environ if environ is None else environ
    config = read(os.path.join(work, "config.json"))
    team = read(os.path.join(home or os.path.expanduser("~"), ".appstoreconnect", "setup.json"))
    places = {"key_id": (config, team), "issuer": (config, team),
              "team_id": (config, read(os.path.join(work, "status.json")))}
    found = {}
    for name, note in NAMES:
        if environ.get(name):
            found[name] = environ[name]
            continue
        for notes in places[note]:
            value = notes.get(note)
            if isinstance(value, str) and PLAIN.match(value):
                found[name] = value
                break
    return found


def main():
    options = argparse.ArgumentParser(description="Prints, for the upload script, the values the setup helper wrote down.")
    options.add_argument("--work", default=DEFAULT_WORK, help="folder with the setup helper's notes (default: next to this file)")
    chosen = options.parse_args()
    for name, value in known(chosen.work).items():
        # What the environment says is the caller's already, and need not be one plain word.
        if not os.environ.get(name):
            print("%s=%s" % (name, value))


if __name__ == "__main__":
    sys.exit(main())
