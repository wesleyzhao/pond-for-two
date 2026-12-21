#!/usr/bin/env python3
"""Holds ios/Pond/Design/Tokens.swift to the tables of docs/design/visual.md.

The app's views cannot be compiled or drawn on Linux, so nothing here looks at a screen. What
can be checked without one is that every colour the design page gives as a pair of values is
written in the tokens file with exactly those values, and that no other Swift file of the app
writes a colour of its own. Run with the other script tests: scripts/check.sh scripts
"""

import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAGE = os.path.join(ROOT, "docs/design/visual.md")
APP = os.path.join(ROOT, "ios/Pond")
TOKENS = os.path.join(APP, "Design/Tokens.swift")
THEME = os.path.join(APP, "Design/Theme.swift")

# The two files that may hold a colour's values. Theme.swift is the photo feed's, from before
# the tokens; the page leaves Like and Link there.
HOLDERS = {TOKENS, THEME}
# The photo feed was drawn before the tokens and the page keeps it "as it is today": the
# made-up photos of its demo are painted from numbers. Everything else is held to the rule.
AS_TODAY = os.path.join(APP, "MiniApps/InstaDuck") + os.sep

HEX = r"`#([0-9A-Fa-f]{6})`"
# | Fill | `#EEEEF0` | `#2C2C2E` | Secondary button ... | asset `Fill` |
SHARED_ROW = re.compile(r"^\|\s*(\w+)\s*\|\s*" + HEX + r"\s*\|\s*" + HEX + r"\s*\|.*\|\s*asset `(\w+)`[^|]*\|\s*$")
# | Ripple (`daily`) | accent | `#07766F` | `#4FD3C9` | `RippleAccent` |   and   | | fill | ...
TINT_ROW = re.compile(r"^\|[^|]*\|\s*(accent|fill|wash|onWash)\s*\|\s*" + HEX + r"\s*\|\s*" + HEX + r"\s*\|\s*`(\w+)`\s*\|\s*$")

# What a colour written outside the tokens looks like.
LITERALS = [
    (re.compile(r"0x[0-9A-Fa-f]{6}\b"), "a hex value"),
    (re.compile(r"\b(?:UI)?Color\(\s*(?:red|white|hue|displayP3Red)\s*:"), "a colour built from numbers"),
    (re.compile(r"#colorLiteral"), "a colour literal"),
    (re.compile(r"\"#[0-9A-Fa-f]{6}\""), "a hex string"),
]


def read(path):
    with open(path, encoding="utf-8-sig") as file:
        return file.read()


def lower_first(name):
    return name[0].lower() + name[1:]


def shared_tokens(page):
    """{token name as Swift writes it: (light, dark)} for the rows of section 2 kept as assets."""
    found = {}
    for line in page.splitlines():
        match = SHARED_ROW.match(line)
        if match:
            found[lower_first(match.group(4))] = (match.group(2).upper(), match.group(3).upper())
    return found


def tints(page):
    """{"ripple": {"accent": (light, dark), ...}, ...} from section 3's table."""
    found = {}
    for line in page.splitlines():
        match = TINT_ROW.match(line)
        if not match:
            continue
        role, light, dark, asset = match.groups()
        suffix = role[0].upper() + role[1:]
        if not asset.endswith(suffix):
            raise AssertionError("the asset %s does not end in its role %s" % (asset, suffix))
        found.setdefault(lower_first(asset[: -len(suffix)]), {})[role] = (light.upper(), dark.upper())
    return found


def declared(source, name):
    """(light, dark) of `static let <name> = Color(light: 0x.., dark: 0x..)`, or None."""
    match = re.search(
        r"static let %s = Color\(light: 0x([0-9A-Fa-f]{6}), dark: 0x([0-9A-Fa-f]{6})\)" % re.escape(name), source)
    return (match.group(1).upper(), match.group(2).upper()) if match else None


def declared_tint(source, name):
    """{role: (light, dark)} of `static let <name> = PondTint(...)`, or None."""
    match = re.search(r"static let %s = PondTint\((.*?)\n    \)" % re.escape(name), source, re.S)
    if not match:
        return None
    roles = re.findall(r"(\w+): Color\(light: 0x([0-9A-Fa-f]{6}), dark: 0x([0-9A-Fa-f]{6})\)", match.group(1))
    return {role: (light.upper(), dark.upper()) for role, light, dark in roles}


def swift_files(top):
    for folder, _, names in os.walk(top):
        for name in sorted(names):
            if name.endswith(".swift"):
                yield os.path.join(folder, name)


def without_comments(text):
    """The source with // comments and /* */ blocks blanked, line numbers kept."""
    text = re.sub(r"/\*.*?\*/", lambda found: "\n" * found.group(0).count("\n"), text, flags=re.S)
    return "\n".join(re.sub(r"//.*$", "", line) for line in text.split("\n"))


class TokensFollowThePage(unittest.TestCase):
    def setUp(self):
        self.page = read(PAGE)
        self.tokens = read(TOKENS)

    def test_the_page_still_has_the_tables_this_reads(self):
        # A rewrite of the page that these patterns no longer match must not pass as "0 wrong".
        self.assertGreaterEqual(len(shared_tokens(self.page)), 8)
        found = tints(self.page)
        self.assertEqual(sorted(found), ["deepEnd", "paddle", "pond", "ripple"])
        for name, roles in found.items():
            self.assertEqual(sorted(roles), ["accent", "fill", "onWash", "wash"], name)

    def test_every_shared_colour_has_the_pages_two_values(self):
        for name, values in sorted(shared_tokens(self.page).items()):
            self.assertEqual(declared(self.tokens, name), values, "PondColor.%s" % name)

    def test_like_has_its_dark_value(self):
        match = re.search(r"^\|\s*Like\s*\|\s*" + HEX + r"\s*\|\s*" + HEX, self.page, re.M)
        self.assertIsNotNone(match, "the page's Like row")
        self.assertEqual(declared(read(THEME), "like"), (match.group(1).upper(), match.group(2).upper()))

    def test_every_tint_has_the_pages_values_in_every_role(self):
        for name, roles in sorted(tints(self.page).items()):
            self.assertEqual(declared_tint(self.tokens, name), roles, "PondTint.%s" % name)

    def test_the_switcher_and_veil_numbers_are_the_pages(self):
        for needle in [
            "static let switcher = Animation.spring(response: 0.32, dampingFraction: 0.86)",
            "static let switcherScale: CGFloat = 0.92",
            "static let switcherRise: CGFloat = 12",
            "static let opacity: Double = 0.94",
            "static let solidBelowTiles: CGFloat = 60",
            "static let fade: CGFloat = 50",
            "static let app: CGFloat = 44",
            "static let tile: CGFloat = 22",
        ]:
            self.assertIn(needle, self.tokens)


class ColoursAreWrittenOnce(unittest.TestCase):
    def test_no_view_writes_a_colour_of_its_own(self):
        found = []
        for path in swift_files(APP):
            if path in HOLDERS or path.startswith(AS_TODAY):
                continue
            for number, line in enumerate(without_comments(read(path)).split("\n"), start=1):
                for pattern, what in LITERALS:
                    if pattern.search(line):
                        found.append("%s:%d: %s; name a token from Design/Tokens.swift" % (
                            os.path.relpath(path, ROOT), number, what))
        self.assertEqual(found, [])

    def test_the_patterns_catch_what_they_are_for(self):
        for line in [
            "let ink = Color(red: 0.1, green: 0.2, blue: 0.3)",
            "UIColor(white: 0.5, alpha: 1)",
            "Color(light: 0x0A5C90, dark: 0x74BEEF)",
            'Color(hex: "#0A5C90")',
            "#colorLiteral(red: 0, green: 0, blue: 0, alpha: 1)",
        ]:
            self.assertTrue(any(pattern.search(line) for pattern, _ in LITERALS), line)
        for line in ["PondColor.fill", "tint.wash", ".frame(width: 0x10)", "Color(.systemBackground)"]:
            self.assertFalse(any(pattern.search(line) for pattern, _ in LITERALS), line)


if __name__ == "__main__":
    unittest.main()
