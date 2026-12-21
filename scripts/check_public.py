#!/usr/bin/env python3
"""Fails when a tracked file holds data that looks private, before the repository goes public.

    python3 scripts/check_public.py              # every file git tracks here
    python3 scripts/check_public.py --root DIR   # another tree (git ls-files there, or a walk)

decisions.tsv is not read: branches append to it and merge by union, so it is never edited in
place. The export runs scripts/public_scrub_decisions.py over it instead.

What counts as private-looking (see RULES):

  home        /Users/<name>, /home/<name> (also with JSON's \\/ slashes) or C:\\Users\\<name>
              (but the sandbox's /home/user and the CI runner's /home/runner)
  email       an e-mail address (its @ also as %40 or \\u0040) that is not noreply, example.*,
              *.invalid or *.test, nor an image named at a screen scale (name@2x.png); not
              read in licence texts and font files, which carry their authors' addresses
  photos      a Google Photos short link (photos.app.goo.gl or goo.gl/photos), a key given to
              PhotoKey(...), share or photo address, an AF1Qip... key, a photo's dedup key
              ("key": 20 to 40 base64url characters of mixed case and digits, quoted or not) or
              a googleusercontent.com picture address, that is not one of the made-up fixtures
              below (or starts with FAKE or EXAMPLE)
  coordinate  a latitude or longitude with five or more decimals: after lat, lng, latitude,
              longitude or coordinate (the value may be on the next line), two in a row
              ("lat, lng", a tab, ; or one space between), or one with its hemisphere (N, S,
              E, W)
  team id     ten capitals and digits after "team", "team id", teamID, TeamIdentifier,
              APPLE_TEAM_ID or DEVELOPMENT_TEAM (a quote, ":", "=", "(" or "is" may stand
              between), or in a plist's <key>TeamIdentifier</key>; Vercel team_ ids
  app id      nine or ten digits after "app id" or "Apple ID"; an apps.apple.com/.../id<digits>
              address or a testflight.apple.com/join/<code> link
  host id     Vercel deployment and project ids (dpl_..., prj_...)
  device      "<Name>'s iPhone" (or iPad, Mac), or a host name like <Name>s-MacBook-Pro, for a
              name that is not one of the made-up people
  couple      "<Name> & <Name>" (an album or space title) for names that are not made up and
              are not both common words (NOT_PEOPLE: "Signing & Capabilities").
              "<Name> and <Name>" is not checked: prose is full of it ("Swift and Python").
  key         a PEM private key block

redact_bytes (and redact_text) replace every span the rules find by [redacted:<rule>] and count
them by rule, so that a log can be published without what it should not hold; ios-verify.yml
does that to its results before it runs the check over them.

Each finding is printed as path:line:column: rule, WITHOUT the value, so that this check's own
output never repeats what it found. The exit code is 1 when there is a finding. This file names
no private value: everything below is a shape or a value that is made up on purpose.

Every file is read (see decode_text) but pictures (PNG, JPEG, GIF, WebP, HEIC): UTF-16 and
UTF-32 text is decoded, and any other file with a 0 byte gives its printable runs.
Standard library only.
"""

import argparse
import bisect
import itertools
import os
import re
import subprocess
import sys

SKIP = {"decisions.tsv"}

# Third-party licence texts carry their authors' public contact addresses.
LICENCE = re.compile(r"(^|/)(LICEN[CS]E[^/]*|[^/]*-OFL\.txt|OFL\.txt)$")
# So do font files, in their name table: the designer's address, public on purpose.
FONT = re.compile(r"\.(?:ttf|otf|woff2?)$", re.IGNORECASE)

# Made-up values the tests and docs use on purpose. Keep these short and obviously fake.
# "runner" is the GitHub Actions runner's home (/home/runner/work/_temp), public on purpose.
MADE_UP_HOME_NAMES = {"someone", "username", "you", "me", "user", "runner"}
# Windows' own profiles, which are no one's.
WINDOWS_PROFILES = {"Public", "Default", "All Users", "Default User"}
MADE_UP_EMAILS = {"person.name@mail-host.net"}
# "kT4wq" is the made-up link typed into the link-an-album field in NoAlbumSnapshots.
MADE_UP_SHORT_LINKS = {"", "x", "demo", "demoSecondAlbum", "fake1", "fakeUnknown", "kT4wq"}
MADE_UP_PHOTO_KEYS = {"AF1Qip", "AF1Qip_a-b"}
MADE_UP_PHOTO_KEY_PREFIXES = ("AF1QipFAKE", "AF1QipEXAMPLE")
MADE_UP_PREFIXES = ("FAKE", "EXAMPLE", "fake", "example")
MADE_UP_COORDINATES = {"12.3456789", "-98.7654321"}
MADE_UP_TEAM_IDS = {"TEAM123456", "AB12CD34EF", "9Z8Y7X6W5V"}
MADE_UP_APP_IDS = {"1234567890", "123456789"}
MADE_UP_HOST_IDS = {"AbCdEf123456", "abcdefABCDEF123456"}
MADE_UP_PEOPLE = {"Juno", "Miles", "Theo", "Iris", "Test", "Alex", "Sam", "Ada", "Bo", "Robin",
                  "Tom", "Jerry"}
# Words that may stand on either side of " & " besides those people.
# Each one is a common word, never a given name: a pair of them is a heading or an Xcode pane.
NOT_PEOPLE = {"Ducks", "Geese", "Terms", "Conditions", "Tips", "Tricks", "Questions", "Answers", "Codable", "Decodable", "Encodable", "Sendable", "Equatable",
              "Hashable", "Identifiable", "Comparable", "Signing", "Capabilities", "Research",
              "Development", "Black", "White", "Build", "Settings", "Privacy", "Security", "Sales",
              "Marketing", "Health", "Fitness", "Photo", "Video", "Notes", "Reminders", "Safety"}

# A name starts with a letter, digit or _, so a pattern like /Users/[A-Z...] is not one.
# The slash after Users or home may be escaped as JSON writes it (\\/Users\\/<name>).
HOME = re.compile(r"/(?:Users|home)\\{0,2}/(?P<v>[A-Za-z0-9_][A-Za-z0-9._-]*)")
# C:\Users\<name>, also with the backslashes doubled as in JSON or a string literal.
WINDOWS_HOME = re.compile(r"(?<![A-Za-z])[A-Za-z]:(?:\\{1,2}|/)Users(?:\\{1,2}|/)(?P<v>[A-Za-z0-9_][A-Za-z0-9._-]*)")
# The @ may also be written %40 (in an address) or \\u0040 (a JSON or Swift escape).
AT = r"(?:@|%40|\\{1,2}u0040|\\{1,2}u\{40\})"
IMAGE_AT_SCALE = re.compile(r"[1-9]x\.(?:png|jpe?g|pdf|heic|gif|svg)")
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+" + AT + r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
SHORT_LINK = re.compile(r"(?:photos\.app\.goo\.gl|goo\.gl/photos)/(?P<v>[A-Za-z0-9_-]*)")
PHOTO_PAGE = re.compile(r"photos\.google\.com/(?:u/\d+/)?(?:share|photo|album)/(?P<v>[A-Za-z0-9_-]+)")
PHOTO_KEY_QUERY = re.compile(r"photos\.google\.com/[^\s\"'`]*[?&]key=(?P<v>[A-Za-z0-9_-]{16,})")
PHOTO_KEY = re.compile(r"(?<![A-Za-z0-9])AF1Qip[A-Za-z0-9_-]*")
# A photo's dedup key as the manifest carries it: 20 to 40 base64url characters after "key".
DEDUP_KEY = re.compile(r"\bkey[\"']?\s*[:=]\s*[\"'](?P<v>[A-Za-z0-9_-]{20,40})[\"']")
# The same key with no quotes around it, as YAML or a log line writes it: key: <value>, then a
# space, a comma, a closing bracket or the end of the line. Not ?key= or &key=: an address.
DEDUP_KEY_BARE = re.compile(r"(?<![?&])\bkey\s*[:=]\s*(?P<v>[A-Za-z0-9_-]{20,40})(?=[\s,}\]]|$)")
# A key passed straight to the PhotoKey type, labelled or not.
PHOTO_KEY_CALL = re.compile(r"\bPhotoKey\(\s*(?:[a-z]\w*:\s*)?[\"'](?P<v>[A-Za-z0-9_-]{20,40})[\"']")
UUID = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
PHOTO_URL = re.compile(r"googleusercontent\.com/(?:pw/|p/)?(?P<v>[A-Za-z0-9_-]{24,})")
NUMBER = r"-?\d{1,3}\.\d{5,}"
COORD_AFTER_WORD = re.compile(
    r"(?i:\b(?:lat|lng|lon|long|latitude|longitude|coordinates?)\b)[^0-9\n-]{0,24}(?P<v>" + NUMBER + r")"
    r"(?:[^0-9\n-]{1,24}(?P<w>" + NUMBER + r"))?")
COORD_PAIR = re.compile(r"(?<![\d.])(?P<v>" + NUMBER + r")(?:\s*,\s*|\t+|\s*;\s*)(?P<w>" + NUMBER + r")(?![\d.])")
# Two with only one space between ("geo <lat> <lng>"). NUMBER asks five or more decimals of each,
# so "1.5 2.25" is not one; see _coord_space_pair for SVG transforms.
COORD_SPACE_PAIR = re.compile(r"(?<![\d.])(?P<v>" + NUMBER + r") (?P<w>" + NUMBER + r")(?![\d.])")
# A binary rounding left-over like 170.19999999999993 or 59.120000000000005: a computed value
# (an SVG transform, a test's expected double), never a place someone read off a map.
FLOAT_NOISE = re.compile(r"\.\d*(?:0{6,}|9{6,})\d{0,3}$")
# Pretty-printed JSON: "lat": on one line and the value alone on the next.
COORD_NEXT_LINE = re.compile(
    r"(?i:\b(?:lat|lng|lon|long|latitude|longitude|coordinates?)\b)[^0-9\n-]{0,24}\r?\n[ \t]{0,40}(?P<v>"
    + NUMBER + r")(?P<w>)")
# A coordinate with its hemisphere: <lat>° N, <lng> E.
COORD_HEMISPHERE = re.compile(r"(?<![\d.])(?P<v>\d{1,3}\.\d{5,})\s*(?:°|\u00b0|deg)?\s*[NSEW]\b")
# "team", "team id", "teamID", "TeamIdentifier", APPLE_TEAM_ID or DEVELOPMENT_TEAM, then an
# optional closing quote, a separator or a short word (is, was, of), then the value.
TEAM_LEAD = (r"(?<![A-Za-z])(?i:team(?:[ _-]?id(?:entifier)?)?|development_team)[\"'`]?"
             r"\s*(?:[:=(]|(?i:is|was|of)\b)?\s*[\"'`]?")
TEAM_ID = re.compile(TEAM_LEAD + r"(?P<v>[A-Z0-9]{10})(?![A-Za-z0-9])")
# A property list or provisioning profile: <key>TeamIdentifier</key> then <string> (maybe in an
# <array>), over line breaks.
TEAM_ID_PLIST = re.compile(
    r"(?i:<key>\s*team(?:id|identifier)?\s*</key>)\s*(?:<array>\s*)?<string>\s*(?P<v>[A-Z0-9]{10})\s*</string>")
VERCEL_ID = re.compile(r"\b(?:team|dpl|prj)_(?P<v>[A-Za-z0-9]{8,})")
APP_ID = re.compile(r"(?i:\bapp(?:le)?[ _-]?id)[\"']?\s*[:=]?\s*[\"']?(?P<v>\d{9,10})\b")
# An App Store or TestFlight address of one app.
APP_STORE_URL = re.compile(r"\b(?:apps|itunes)\.apple\.com/[^\s\"'`)]*?/id(?P<v>\d{6,})")
TESTFLIGHT_URL = re.compile(r"\btestflight\.apple\.com/join/(?P<v>[A-Za-z0-9]{6,})")
DEVICE = re.compile(r"\b(?P<v>[A-Z][a-z]+)['\u2019]s (?:iPhone|iPad|Mac(?:Book)?)\b")
# The host name macOS and iOS give a device: <Name>s-MacBook-Pro, <Name>-iPhone, <Name>s-iMac.
DEVICE_HOST = re.compile(
    r"\b(?P<v>[A-Z][a-z]+?)s?-(?:MacBook(?:-Pro|-Air)?|iPhone|iPad|iMac|Mac-mini|Mac-Studio)\b")
# A whole key: its body (lines, or "\n" escapes in a string) holds 100 or more base64 characters.
# A stub that is only a key's fixed header, as tests use, is not one.
COUPLE = re.compile(r"\b(?P<v>[A-Z][a-z]+) (?:&|&amp;) (?P<w>[A-Z][a-z]+)\b")
PRIVATE_KEY = re.compile(
    r"-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----(?P<body>(?:\\n|\s|[A-Za-z0-9+/=])*?)-----END")


def _home(m, path):
    return m.group("v") not in MADE_UP_HOME_NAMES


def _windows_home(m, path):
    return m.group("v") not in MADE_UP_HOME_NAMES and m.group("v") not in WINDOWS_PROFILES


def _email(m, path):
    address = re.sub(AT, "@", m.group(0))
    lower = address.lower()
    if "noreply" in lower or "no-reply" in lower or address in MADE_UP_EMAILS:
        return False
    domain = lower.rsplit("@", 1)[1]
    # An image file at a screen scale, as asset catalogs name them: icon@2x.png is no address.
    if IMAGE_AT_SCALE.fullmatch(domain):
        return False
    labels = domain.split(".")
    if labels[-1] in ("invalid", "test", "example", "localhost") or "example" in labels:
        return False
    return not LICENCE.search(path) and not FONT.search(path)


def _short_link(m, path):
    return m.group("v") not in MADE_UP_SHORT_LINKS


def _photo_id(value):
    if value.startswith("AF1Qip"):
        return value not in MADE_UP_PHOTO_KEYS and not value.startswith(MADE_UP_PHOTO_KEY_PREFIXES)
    return len(value) >= 16


def _photo_page(m, path):
    return _photo_id(m.group("v"))


def _photo_key(m, path):
    return _photo_id(m.group(0))


def _dedup_key(m, path):
    value = m.group("v")
    if UUID.match(value) or value.startswith(MADE_UP_PREFIXES):
        return False
    return bool(re.search(r"[a-z]", value) and re.search(r"[A-Z]", value) and re.search(r"\d", value))


def _photo_key_call(m, path):
    return not m.group("v").startswith(MADE_UP_PREFIXES + MADE_UP_PHOTO_KEY_PREFIXES)


def _photo_url(m, path):
    return not m.group("v").startswith(MADE_UP_PREFIXES)


def _key_query(m, path):
    return True


def _is_coordinate(value):
    return bool(value) and value not in MADE_UP_COORDINATES and abs(float(value)) <= 180


def _coord_after_word(m, path):
    return _is_coordinate(m.group("v")) or _is_coordinate(m.group("w"))


def _coord_pair(m, path):
    lat, lng = float(m.group("v")), float(m.group("w"))
    if abs(lat) > 90 or abs(lng) > 180 or (abs(lat) < 1 and abs(lng) < 1):
        return False  # not a place on earth, or matrix and colour constants
    return _is_coordinate(m.group("v")) or _is_coordinate(m.group("w"))


def _coord_space_pair(m, path):
    if FLOAT_NOISE.search(m.group("v")) or FLOAT_NOISE.search(m.group("w")):
        return False
    return _coord_pair(m, path)


def _team_id(m, path):
    value = m.group("v")
    if "TEAM" in value or value.startswith(MADE_UP_PREFIXES):
        return False  # a test's label, like NOTEDTEAM1
    return bool(re.search(r"\d", value) and re.search(r"[A-Z]", value)) and value not in MADE_UP_TEAM_IDS


def _store_url(m, path):
    return m.group("v") not in MADE_UP_APP_IDS


def _testflight_url(m, path):
    return not m.group("v").startswith(MADE_UP_PREFIXES)


def _vercel_id(m, path):
    value = m.group("v")
    return bool(re.search(r"\d", value) and re.search(r"[A-Za-z]", value)) and value not in MADE_UP_HOST_IDS


def _app_id(m, path):
    return m.group("v") not in MADE_UP_APP_IDS


def _device(m, path):
    return m.group("v") not in MADE_UP_PEOPLE


def _couple(m, path):
    known = MADE_UP_PEOPLE | NOT_PEOPLE
    return m.group("v") not in known or m.group("w") not in known


def _private_key(body):
    return len(re.sub(r"\\n|[^A-Za-z0-9+/=]", "", body)) >= 100


# (rule, pattern, is this match a finding?)
RULES = [
    ("home", HOME, _home),
    ("home", WINDOWS_HOME, _windows_home),
    ("email", EMAIL, _email),
    ("photos", SHORT_LINK, _short_link),
    ("photos", PHOTO_PAGE, _photo_page),
    ("photos", PHOTO_KEY_QUERY, _key_query),
    ("photos", PHOTO_KEY, _photo_key),
    ("photos", DEDUP_KEY, _dedup_key),
    ("photos", DEDUP_KEY_BARE, _dedup_key),
    ("photos", PHOTO_KEY_CALL, _photo_key_call),
    ("photos", PHOTO_URL, _photo_url),
    ("coordinate", COORD_AFTER_WORD, _coord_after_word),
    ("coordinate", COORD_PAIR, _coord_pair),
    ("coordinate", COORD_SPACE_PAIR, _coord_space_pair),
    ("coordinate", COORD_HEMISPHERE, lambda m, path: _is_coordinate(m.group("v"))),
    ("team id", TEAM_ID, _team_id),
    ("host id", VERCEL_ID, _vercel_id),
    ("app id", APP_ID, _app_id),
    ("app id", APP_STORE_URL, _store_url),
    ("app id", TESTFLIGHT_URL, _testflight_url),
    ("device", DEVICE, _device),
    ("device", DEVICE_HOST, _device),
    ("couple", COUPLE, _couple),
]

WHOLE_TEXT_RULES = [
    ("key", PRIVATE_KEY, lambda m: _private_key(m.group("body"))),
    ("team id", TEAM_ID_PLIST, lambda m: _team_id(m, None)),
    ("coordinate", COORD_NEXT_LINE, lambda m: _coord_after_word(m, None)),
]


def _words(*words):
    """Where in a text any of these words is (case as written)."""
    def find(text):
        for word in words:
            at = text.find(word)
            while at >= 0:
                yield at
                at = text.find(word, at + 1)
    return find


def _shape(pattern):
    found = re.compile(pattern)
    return lambda text: (m.start() for m in found.finditer(text))


# The letters other than A to Z that re, ignoring case, takes for one of them: dotted and dotless
# I, long s and the Kelvin sign.
_FOLDS_TO_ASCII = "\u0130\u0131\u017f\u212a"


def _words_any_case(*words):
    """Where any of these words (in small letters) is, in any case, as re's (?i:) finds them:
    found in text.lower() when that is as long as the text and has none of the letters above,
    else with re itself."""
    slow = _shape("(?i:" + "|".join(re.escape(word) for word in words) + ")")
    def find(text):
        lowered = text.lower()
        if len(lowered) != len(text) or any(letter in text for letter in _FOLDS_TO_ASCII):
            return slow(text)
        return _words(*words)(lowered)
    return find


# For each pattern of RULES, a piece that every match of it holds, found over the whole text in
# one pass: only the lines where it is are then read with the pattern itself, one by one, as
# before. Reading every line with every pattern took about 4 s for 10 MB of build log, which a
# large log of a run cannot afford several times over. A piece is plain text, or a shape
# without anchors, lookarounds, \s or "." (so it never runs past the end of a line); where
# a pattern ignores case, so does its piece, with the same re rules (U+212A is a K to both).
# A pattern missing here is read on every line. test_check_public.py holds the old way of
# reading and checks that both find the same, on every file here and on made-up texts.
_PHOTOS_PAGE = _words("photos.google.com/")
_KEY = _words("key")
_DECIMALS = _shape(r"\.\d{5}")
PIECES = {
    HOME: _words("/Users", "/home"),
    WINDOWS_HOME: _words("Users"),
    EMAIL: _words("@", "%40", "u0040", "u{40}"),
    SHORT_LINK: _words("goo.gl"),
    PHOTO_PAGE: _PHOTOS_PAGE,
    PHOTO_KEY_QUERY: _PHOTOS_PAGE,
    PHOTO_KEY: _words("AF1Qip"),
    DEDUP_KEY: _KEY,
    DEDUP_KEY_BARE: _KEY,
    PHOTO_KEY_CALL: _words("PhotoKey("),
    PHOTO_URL: _words("googleusercontent.com/"),
    COORD_AFTER_WORD: _words_any_case("lat", "lng", "lon", "coordinate"),
    COORD_PAIR: _DECIMALS,
    COORD_SPACE_PAIR: _DECIMALS,
    COORD_HEMISPHERE: _DECIMALS,
    TEAM_ID: _words_any_case("team"),
    VERCEL_ID: _words("team_", "dpl_", "prj_"),
    APP_ID: _shape(r"(?i:app(?:le)?[ _-]?id)"),
    APP_STORE_URL: _words("apple.com/"),
    TESTFLIGHT_URL: _words("testflight.apple.com/join/"),
    DEVICE: _shape("['\u2019]s (?:iPhone|iPad|Mac)"),
    DEVICE_HOST: _shape(r"-(?:MacBook|iPhone|iPad|iMac|Mac-mini|Mac-Studio)"),
    COUPLE: _words(" & ", " &amp; "),
}


# A pattern of WHOLE_TEXT_RULES whose every match STARTS with its piece: it is tried only where
# the piece is, which gives what finditer gives (no match starts anywhere else).
WHOLE_TEXT_PIECES = {
    COORD_NEXT_LINE: PIECES[COORD_AFTER_WORD],
}


def _whole_text_matches(pattern, text):
    piece = WHOLE_TEXT_PIECES.get(pattern)
    if piece is None:
        yield from pattern.finditer(text)
        return
    end = 0
    for at in sorted(piece(text)):
        if at >= end:
            m = pattern.match(text, at)
            if m:
                yield m
                end = max(m.end(), at + 1)


def find_spans(path, text):
    """[(start, end, line, column, rule)] for every finding in one file's text: where in `text`
    the whole match runs (start and end offsets), and where scan_text says it is. The one place
    the rules are applied: scan_text and redact_bytes both use it. A pattern of RULES is applied
    to each line apart (without its line break), on the lines that hold its piece (PIECES)."""
    lines = text.splitlines(True)
    starts = list(itertools.accumulate(map(len, lines), initial=0))
    found, lines_of = [], {}
    for index, (rule, pattern, is_finding) in enumerate(RULES):
        piece = PIECES.get(pattern)
        if piece is None:
            numbers = range(len(lines))
        else:
            if piece not in lines_of:
                lines_of[piece] = sorted(set(bisect.bisect_right(starts, at) - 1 for at in piece(text)))
            numbers = lines_of[piece]
        for number in numbers:
            line = lines[number]
            body = line.splitlines()[0] if line.splitlines() else ""
            for m in pattern.finditer(body):
                if is_finding(m, path):
                    found.append((number, index, m.start(), m.end(), rule))
    found.sort()
    spans = [(starts[number] + start, starts[number] + end, number + 1, start + 1, rule)
             for number, _, start, end, rule in found]
    # Shapes that can span lines.
    for rule, pattern, is_finding in WHOLE_TEXT_RULES:
        for m in _whole_text_matches(pattern, text):
            if is_finding(m):
                line = text.count("\n", 0, m.start()) + 1
                column = m.start() - (text.rfind("\n", 0, m.start()) + 1) + 1
                spans.append((m.start(), m.end(), line, column, rule))
    return spans


def scan_text(path, text):
    """[(line, column, rule)] for one file's text; one finding per rule and place."""
    return sorted(set((line, column, rule) for _, _, line, column, rule in find_spans(path, text)))


REDACTED = "[redacted:%s]"
# Replacing a span can make a match that was not there: the marker ends in "]", a word boundary
# where there was none ("<number>Apple ID <digits>"). So the text is redacted again until nothing
# changes, this many times at most; what is still there after that is left for the check.
REDACT_PASSES = 8


def _redact_once(path, text):
    merged = []
    for start, end, _, _, rule in sorted(find_spans(path, text)):
        if merged and start < merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], end)
        else:
            merged.append([start, end, rule])
    counts, parts, at = {}, [], 0
    for start, end, rule in merged:
        parts += [text[at:start], REDACTED % rule]
        counts[rule] = counts.get(rule, 0) + 1
        at = end
    parts.append(text[at:])
    return "".join(parts), counts


def redact_text(path, text):
    """(text, {rule: count}): `text` with every span find_spans finds replaced by
    [redacted:<rule>], again and again until no span is left (REDACT_PASSES at most). Spans that
    overlap are replaced together, under the rule of the first."""
    total = {}
    for _ in range(REDACT_PASSES):
        text, counts = _redact_once(path, text)
        if not counts:
            break
        for rule, count in counts.items():
            total[rule] = total.get(rule, 0) + count
    return text, total


def _redact_runs(path, data, pattern, codec):
    """Redacts the text runs of a binary file in place; the bytes between them are kept."""
    total, parts, at = {}, [], 0
    for m in pattern.finditer(data):
        text, counts = redact_text(path, m.group(0).decode(codec))
        if not counts:
            continue
        parts += [data[at:m.start()], text.encode(codec)]
        at = m.end()
        for rule, count in counts.items():
            total[rule] = total.get(rule, 0) + count
    parts.append(data[at:])
    return b"".join(parts), total


def redact_bytes(path, data):
    """(bytes, {rule: count}) for any file but a picture (None): what the check reads in it,
    redacted, in the same encoding. UTF-8 text keeps its bytes that are not UTF-8
    (surrogateescape). UTF-16 and UTF-32 (with or without a byte order mark) are decoded and
    encoded again. Any other file with a 0 byte has its printable runs redacted in place, the
    same runs decode_text gives the check. A shape the check finds across two runs (a key, a
    coordinate on the next line) is not touched here: the check that follows still finds it."""
    if _is_image(data):
        return None
    for bom, codec in ((b"\xff\xfe\x00\x00", "utf-32-le"), (b"\x00\x00\xfe\xff", "utf-32-be"),
                       (b"\xff\xfe", "utf-16-le"), (b"\xfe\xff", "utf-16-be")):
        if data.startswith(bom):
            try:
                text = data[len(bom):].decode(codec, errors="surrogatepass")
            except UnicodeDecodeError:
                break
            text, counts = redact_text(path, text)
            return bom + text.encode(codec, errors="surrogatepass"), counts
    if b"\0" not in data:
        text, counts = redact_text(path, data.decode("utf-8", errors="surrogateescape"))
        return text.encode("utf-8", errors="surrogateescape"), counts
    codec = _utf16_or_32(data)
    if codec:
        try:
            text = data.decode(codec, errors="surrogatepass")
        except UnicodeDecodeError:
            codec = None
        else:
            text, counts = redact_text(path, text)
            return text.encode(codec, errors="surrogatepass"), counts
    data, counts = _redact_runs(path, data, PRINTABLE_RUN, "ascii")
    data, more = _redact_runs(path, data, PRINTABLE_RUN_UTF16, "utf-16-le")
    for rule, count in more.items():
        counts[rule] = counts.get(rule, 0) + count
    return data, counts


def tracked_files(root):
    try:
        out = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True, check=True)
        return [p for p in out.stdout.decode("utf-8").split("\0") if p]
    except (OSError, subprocess.CalledProcessError):
        files = []
        for folder, dirs, names in os.walk(root):
            dirs[:] = [d for d in dirs if d not in (".git", "node_modules", ".build", "build")]
            for name in names:
                files.append(os.path.relpath(os.path.join(folder, name), root))
        return sorted(files)


# Pictures, by their first bytes: skipped whole, cheaply. Every other file is read as text.
IMAGE_MAGIC = (b"\x89PNG\r\n\x1a\n", b"\xff\xd8\xff", b"GIF87a", b"GIF89a")
# Bytes of text in a binary file, as the strings tool finds them: runs of 4 or more printable
# ASCII characters, and the same in UTF-16 (each followed by a 0 byte).
PRINTABLE_RUN = re.compile(rb"[\t\x20-\x7e]{4,}")
PRINTABLE_RUN_UTF16 = re.compile(rb"(?:[\t\x20-\x7e]\x00){4,}")


def _is_image(data):
    if data.startswith(IMAGE_MAGIC):
        return True
    # WebP, and HEIC/HEIF/AVIF (an ISO media file whose brand is a picture's).
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return True
    return data[4:8] == b"ftyp" and data[8:12] in (b"heic", b"heix", b"mif1", b"msf1", b"avif")


def _utf16_or_32(data):
    """The codec of text in UTF-16 or UTF-32 without a byte order mark, or None."""
    sample = data[:8192]
    if len(sample) < 8:
        return None
    for width, names in ((4, ("utf-32-le", "utf-32-be")), (2, ("utf-16-le", "utf-16-be"))):
        usable = len(sample) - len(sample) % width
        units = [sample[i:i + width] for i in range(0, usable, width)]
        # Little-endian ASCII text: the first byte of each unit is set and the rest are 0.
        le = sum(1 for u in units if u[0] and not any(u[1:]))
        be = sum(1 for u in units if u[-1] and not any(u[:-1]))
        if le >= 0.6 * len(units):
            return names[0]
        if be >= 0.6 * len(units):
            return names[1]
    return None


def decode_text(data):
    """The text a file's bytes hold, for the rules: None only for a picture.

    UTF-8 as it is. UTF-16 and UTF-32 (with a byte order mark or plainly shaped like it, as
    Apple's .strings files can be) are decoded. Any other file with a 0 byte in it gives its
    printable runs, one to a line, so that a value hidden in a binary file is still found."""
    if _is_image(data):
        return None
    for bom, codec in ((b"\xff\xfe\x00\x00", "utf-32-le"), (b"\x00\x00\xfe\xff", "utf-32-be"),
                       (b"\xff\xfe", "utf-16-le"), (b"\xfe\xff", "utf-16-be")):
        if data.startswith(bom):
            return data[len(bom):].decode(codec, errors="replace")
    if b"\0" not in data:
        return data.decode("utf-8", errors="replace")
    codec = _utf16_or_32(data)
    if codec:
        return data.decode(codec, errors="replace")
    runs = [m.group(0).decode("ascii") for m in PRINTABLE_RUN.finditer(data)]
    runs += [m.group(0).decode("utf-16-le") for m in PRINTABLE_RUN_UTF16.finditer(data)]
    return "\n".join(runs)


def read_text(full):
    try:
        with open(full, "rb") as f:
            data = f.read()
    except OSError:
        return None
    return decode_text(data)


def check(root):
    """[(path, line, column, rule)] for every tracked text file but decisions.tsv."""
    findings = []
    for path in tracked_files(root):
        if path in SKIP:
            continue
        text = read_text(os.path.join(root, path))
        if text is None:
            continue
        findings.extend((path, line, column, rule) for line, column, rule in scan_text(path, text))
    return findings


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    args = parser.parse_args(argv)
    root = os.path.abspath(args.root)
    findings = check(root)
    for path, line, column, rule in findings:
        print(f"{path}:{line}:{column}: {rule}")
    files = len([p for p in tracked_files(root) if p not in SKIP])
    if findings:
        print(f"public: {len(findings)} private-looking value{'s' if len(findings) != 1 else ''} in {files} files")
        return 1
    print(f"public: clean, {files} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
