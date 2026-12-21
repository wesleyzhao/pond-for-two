"""Which code of someone else's a build of the app takes in. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

A build is made on a machine that holds the team's App Store Connect key: the owner's Mac, or a
GitHub Mac (.github/workflows/testflight.yml). A Swift package fetched from outside is compiled
there, and its manifest and any build plugin of it are run there. So every such package in
XcodeGen's project.yml is named by one commit: a range of versions ("from:") takes whatever was
released since, and a version or a branch is a name its owner can move to other code. No
Package.resolved is committed that could hold the commit instead, because the Xcode project is
generated on every build.
"""

import json
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# Every way XcodeGen lets a package say which code it wants.
WAYS = ("revision", "from", "majorVersion", "minorVersion", "exactVersion", "version", "minVersion", "maxVersion", "branch")


def remote_packages(text):
    """{name: {key: value}} of the packages in a project.yml that come from a URL or from GitHub.

    Read by indentation, without a YAML library: the gate's Python has none."""
    found, inside, name = {}, False, None
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        depth = len(line) - len(line.lstrip())
        key, colon, value = line.strip().partition(":")
        if depth == 0:
            inside, name = key == "packages" and bool(colon), None
        elif inside and depth == 2:
            name = key
            found[name] = {}
        elif inside and name is not None:
            found[name][key] = value.split(" #")[0].strip().strip("\"'")
    return {name: keys for name, keys in found.items() if "url" in keys or "github" in keys}


class PackageTests(unittest.TestCase):
    def test_the_reader_finds_the_packages_from_outside_and_how_each_is_asked_for(self):
        self.assertEqual(remote_packages(
            "name: Heron\npackages:\n  # ours\n  Kit:\n    path: Packages/Kit\n  Nuke:\n    url: https://example.com/nuke\n"
            "    from: \"12.8.0\"   # a range\n  Yams:\n    github: jpsim/Yams\n    revision: 'abc'\ntargets:\n  Heron:\n    url: no\n"),
            {"Nuke": {"url": "https://example.com/nuke", "from": "12.8.0"}, "Yams": {"github": "jpsim/Yams", "revision": "abc"}})
        self.assertEqual(remote_packages("name: Heron\ntargets:\n  Heron:\n    type: application\n"), {})

    def test_every_package_from_outside_is_named_by_one_commit(self):
        try:
            with open(os.path.join(ROOT, "testflight.json"), encoding="utf-8") as source:
                folder = json.load(source).get("iosDir") or "ios"
            with open(os.path.join(ROOT, folder, "project.yml"), encoding="utf-8") as source:
                packages = remote_packages(source.read())
        except (OSError, ValueError, AttributeError):
            self.skipTest("this tree has no testflight.json or no XcodeGen project.yml")
        for name, keys in sorted(packages.items()):
            asked = sorted(key for key in keys if key in WAYS)
            self.assertEqual(asked, ["revision"], "%s in project.yml has to be named by a commit (revision:) and nothing else" % name)
            self.assertRegex(keys["revision"], r"^[0-9a-f]{40}$", "%s: revision has to be a full commit id" % name)


if __name__ == "__main__":
    unittest.main()
