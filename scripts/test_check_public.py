"""Tests for scripts/check_public.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

Every value below is made up. A value that should be found is written from parts at run time
(see join), so that this file does not itself trip the check it tests; the made-up values the
check lets through are written out whole.
"""

import contextlib
import io
import os
import subprocess
import tempfile
import time
import unittest

import check_public as tool
import public_scrub_decisions as scrub

HERE = os.path.dirname(os.path.abspath(__file__))


def join(*parts):
    return "".join(parts)


def rules(text, path="some/file.txt"):
    return [rule for _, _, rule in tool.scan_text(path, text)]


class RuleTests(unittest.TestCase):
    def test_home_folders(self):
        self.assertEqual(rules(join("/Us", "ers/pat/projects/x")), ["home"])
        self.assertEqual(rules(join("/ho", "me/pat/x")), ["home"])
        for kept in ("/home/user/pond", "/Users/someone/x", "/Users/you", "a /Users/[A-Za-z]+ pattern",
                     "/Users/<name>/x"):
            self.assertEqual(rules(kept), [], kept)

    def test_email_addresses(self):
        self.assertEqual(rules(join("write to pat.lee", "@", "mailhost.net")), ["email"])
        for kept in ("noreply@anthropic.com", "1+x@users.noreply.github.com", "one@example.com",
                     "test@example.invalid", "a@b.test", "person.name@mail-host.net"):
            self.assertEqual(rules(kept), [], kept)

    def test_an_address_in_a_licence_file_is_its_author_s(self):
        address = join("font.author", "@", "studio.net")
        self.assertEqual(rules(address, "ios/Fonts/Some-OFL.txt"), [])
        self.assertEqual(rules(address, "LICENSE"), [])
        self.assertEqual(rules(address, "docs/notes.md"), ["email"])

    def test_google_photos_links_and_keys(self):
        self.assertEqual(rules(join("https://photos.app.goo.gl/", "Q3w7ErTy9Ui")), ["photos"])
        self.assertEqual(rules(join("https://photos.google.com/share/", "AF1Qip", "Qw3rTy7UiOp9AsDf")), ["photos", "photos"])
        self.assertEqual(rules(join("photos.google.com/share/x?key=", "Zx8Cv7Bn6Mq5Wr4Et3Yu")), ["photos"])
        self.assertEqual(rules(join('{"key": "', "Ab3dE5gH7jK9mN1pQ2rS4tU6v", '"}')), ["photos"])
        self.assertEqual(rules(join("https://lh3.googleusercontent.com/pw/", "AbC123dEf456GhI789jKl012")), ["photos"])
        for kept in ("https://photos.app.goo.gl/fake1", "https://photos.app.goo.gl/demo", "photos.app.goo.gl/",
                     "AF1QipFAKEALBUM", "AF1QipEXAMPLE0000000000", "AF1Qip_a-b", '"id": "AF1Qip…"',
                     "photos.google.com/share/<album>?key=<key>", "photos.google.com/share/x?key=k",
                     '"key": "EXAMPLEphotoKey000000000001"', '"key": "3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09"',
                     '"key":"k1"', "lh3.googleusercontent.com/pw/FAKE-located", "googleusercontent.com/pw/abc=w1080"):
            self.assertEqual(rules(kept), [], kept)

    def test_coordinates_with_five_or_more_decimals(self):
        self.assertEqual(rules(join('"lat": 45.', "52345, ", '"lng": -122.', "67891")), ["coordinate"])
        self.assertEqual(rules(join("CLLocationCoordinate2D(latitude: 51.", "50735, longitude: -0.", "12776)")),
                         ["coordinate"])
        self.assertEqual(rules(join("at 40.", "68925, -74.", "04450 on the map")), ["coordinate"])
        for kept in ('"lat": 48.86, "lng": 2.29', "lat: 12.3456789, lng: -98.7654321",
                     "[0.367322, 0.860646, -0.227968]", "takenAt: opensAt + 61.23456789",
                     "translate(-59.120000000000005 170.19999999999993)", "XCTAssertEqual(x, 0.30000000000000004)",
                     "latitude ?? 0, 40.443, accuracy: 0.001"):
            self.assertEqual(rules(kept), [], kept)

    def test_team_ids_and_hosting_ids(self):
        self.assertEqual(rules(join("DEVELOPMENT_TEAM=", "Q7W", "3E9R5T1")), ["team id"])
        self.assertEqual(rules(join("signing (team ", "Q7W", "3E9R5T1)")), ["team id"])
        self.assertEqual(rules(join("team_", "Qw3rTy7UiOp9AsDf")), ["host id"])
        self.assertEqual(rules(join("redeploy dpl_", "Qw3rTy7UiOp9")), ["host id"])
        for kept in ("DEVELOPMENT_TEAM=TEAM123456", 'DEVELOPMENT_TEAM="$APPLE_TEAM_ID"', "team ABCDEFGHIJ",
                     "(team AB12CD34EF)", "dpl_AbCdEf123456", "the build Q7W3E9R5T1 alone", "team_in_charge"):
            self.assertEqual(rules(kept), [], kept)

    def test_app_ids(self):
        self.assertEqual(rules(join("app id ", "6", "123456789")), ["app id"])
        self.assertEqual(rules(join('"apple_id": "', "6", '12345678"')), ["app id"])
        self.assertEqual(rules("app id 1234567890"), [])
        self.assertEqual(rules("build 202601010000"), [])

    def test_device_names_and_couples_of_people_not_made_up(self):
        self.assertEqual(rules(join("Pat", "'s iPhone")), ["device"])
        self.assertEqual(rules(join("Pat", "\u2019s MacBook")), ["device"])
        self.assertEqual(rules(join('"title": "Pat', ' & Lee"')), ["couple"])
        self.assertEqual(rules(join("Pat", " &amp; Lee")), ["couple"])
        for kept in ("Theo's iPhone", "Miles's iPhone", "Juno & Miles", "Juno &amp; Miles", "Theo & Iris",
                     "Codable & Sendable", "Ducks & Geese", "Hono + Neon"):
            self.assertEqual(rules(kept), [], kept)

    def test_private_keys_but_a_header_stub(self):
        body = "\n".join(["Ab3dE5gH7jK9mN1pQ2rS4tU6vWx8yZ0" * 2] * 3)
        block = join("-----BEGIN ", "PRIVATE KEY-----\n", body, "\n-----END PRIVATE KEY-----\n")
        self.assertEqual(rules("x\n" + block), ["key"])
        self.assertEqual(tool.scan_text("f", "x\n" + block)[0][:2], (2, 1))
        escaped = block.replace("\n", "\\n")
        self.assertEqual(rules('PEM = "' + escaped + '"'), ["key"])
        stub = '"-----BEGIN PRIVATE KEY-----\\nMIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQg\\n-----END PRIVATE KEY-----\\n"'
        self.assertEqual(rules(stub), [])

    def test_windows_home_folders(self):
        self.assertEqual(rules(join("C:", "\\Users\\pat\\Desktop")), ["home"])
        self.assertEqual(rules(join('"C:', '\\\\Users\\\\pat\\\\x"')), ["home"])
        self.assertEqual(set(rules(join("D:/Us", "ers/pat/x"))), {"home"})
        for kept in ("C:\\Users\\Public\\x", "C:\\Users\\someone\\x", "C:\\Users\\<name>"):
            self.assertEqual(rules(kept), [], kept)

    def test_the_ci_runner_home_is_public(self):
        self.assertEqual(rules("/home/runner/work/_temp/x.p8"), [])

    def test_more_photo_link_and_key_shapes(self):
        self.assertEqual(rules(join("https://goo.gl/photos/", "Q3w7ErTy9Ui")), ["photos"])
        self.assertEqual(rules(join('PhotoKey("', "Ab3dE5gH7jK9mN1pQ2rS4tU6v", '")')), ["photos"])
        self.assertEqual(rules(join('PhotoKey(raw: "', "Ab3dE5gH7jK9mN1pQ2rS4tU6v", '")')), ["photos"])
        for kept in ('PhotoKey("EXAMPLEphotoKey000000000001")', 'PhotoKey("k1")', "goo.gl/photos/demo"):
            self.assertEqual(rules(kept), [], kept)

    def test_more_coordinate_shapes(self):
        self.assertEqual(rules(join("45.", "52345\t-122.", "67891")), ["coordinate"])
        self.assertEqual(set(rules(join("at 45.", "52345\u00b0 N, 122.", "67891\u00b0 W"))), {"coordinate"})
        self.assertEqual(rules(join("45.", "52345 N")), ["coordinate"])
        for kept in ("48.86\u00b0 N, 2.29\u00b0 E", "version 1.23456 Notes", "0.123456\t0.654321"):
            self.assertEqual(rules(kept), [], kept)

    def test_team_ids_in_every_shape_the_check_names(self):
        value = join("Q7W", "3E9R5T1")
        for text in ('{"teamID": "' + value + '"}', "APPLE_TEAM_ID=" + value, "export APPLE_TEAM_ID='" + value + "'",
                     "the team id is " + value, "Team ID: " + value, "TeamIdentifier = " + value,
                     "team_id: " + value, 'DEVELOPMENT_TEAM = "' + value + '";'):
            self.assertEqual(rules(text), ["team id"], text)
        plist = "<dict>\n  <key>TeamIdentifier</key>\n  <array>\n    <string>" + value + "</string>\n  </array>\n"
        self.assertEqual(tool.scan_text("x.plist", plist), [(2, 3, "team id")])
        flat = "<key>TeamIdentifier</key>\n<string>" + value + "</string>"
        self.assertEqual(rules(flat), ["team id"])
        for kept in ('{"teamID": "TEAM123456"}', "APPLE_TEAM_ID=NOTEDTEAM1", "steam ID " + value,
                     "<key>TeamIdentifier</key><string>AB12CD34EF</string>", "team is ready"):
            self.assertEqual(rules(kept), [], kept)

    def test_app_store_and_testflight_addresses(self):
        self.assertEqual(rules(join("https://apps.apple.com/us/app/pond/id", "6", "123456789")), ["app id"])
        self.assertEqual(rules(join("https://testflight.apple.com/join/", "Qw3rTy7U")), ["app id"])
        for kept in ("https://apps.apple.com/app/id1234567890", "testflight.apple.com/join/EXAMPLE1",
                     "https://apps.apple.com/us/app/testflight"):
            self.assertEqual(rules(kept), [], kept)

    def test_device_host_names(self):
        self.assertEqual(rules(join("ssh ", "Pat", "s-MacBook-Pro.local")), ["device"])
        self.assertEqual(rules(join("Pat", "-iPhone")), ["device"])
        for kept in ("Junos-MacBook-Pro", "Theo-iPhone", "the-MacBook-Pro"):
            self.assertEqual(rules(kept), [], kept)

    def test_common_word_pairs_are_not_couples(self):
        for kept in ("Terms & Conditions", "Questions & Answers", "Tips & Tricks"):
            self.assertEqual(rules(kept), [], kept)

    def test_an_image_at_a_screen_scale_is_not_an_address(self):
        for kept in ('"filename" : "welcome-scene@2x.png"', "welcome-scene@3x.png", "icon@1x.jpg", "glyph@2x.pdf"):
            self.assertEqual(rules(kept), [], kept)
        # Only the scale and an image's extension make the exception: a real-looking domain is still found.
        self.assertEqual(rules(join("pat", "@", "2x.png.mailhost.net")), ["email"])
        self.assertEqual(rules(join("pat", "@", "2x.net")), ["email"])

    def test_the_link_typed_in_the_no_album_snapshot_is_made_up(self):
        self.assertEqual(rules("https://photos.app.goo.gl/kT4wq"), [])
        self.assertEqual(rules(join("https://photos.app.goo.gl/", "kT4wqX")), ["photos"])

    def test_an_email_with_its_at_escaped(self):
        for at in ("%40", "\\u0040", "\\\\u0040"):
            text = join("pat.lee", at, "mailhost.net")
            self.assertEqual(rules(text), ["email"], text)
        for kept in ("noreply%40anthropic.com", "one\\u0040example.com", "a%40b.test", "100%40 of it"):
            self.assertEqual(rules(kept), [], kept)

    def test_a_home_folder_with_json_escaped_slashes(self):
        self.assertEqual(rules(join('{"path": "\\/Us', 'ers\\/pat\\/x"}')), ["home"])
        self.assertEqual(rules(join('"\\/ho', 'me\\/pat"')), ["home"])
        for kept in ('"\\/Users\\/someone\\/x"', '"\\/home\\/user\\/pond"'):
            self.assertEqual(rules(kept), [], kept)

    def test_a_coordinate_pair_with_one_space_between(self):
        self.assertEqual(rules(join("geo 45.", "52345 -122.", "67891")), ["coordinate"])
        for kept in ("geo 45.52 -122.67", "scale 1.5 2.25", "geo 45.52345 -122.67",
                     "translate(-59.120000000000005 170.19999999999993)", "0.123456 0.654321",
                     "45.52345  -122.67891 with two spaces is a table, not this rule"):
            self.assertEqual(rules(kept), [], kept)

    def test_a_coordinate_on_the_line_after_its_word(self):
        text = join('{\n  "lat":\n    45.', '52345,\n  "lng":\n    -122.', '67891\n}')
        self.assertEqual(set(rules(text)), {"coordinate"})
        self.assertEqual(tool.scan_text("f.json", text)[0][:2], (2, 4))
        for kept in ('"lat":\n  48.86', '"lat": 0\n\n  45.52345 is two lines down',
                     join("a latitude\nand then 45.", "52345")):
            self.assertEqual(rules(kept), [], kept)

    def test_a_dedup_key_without_quotes(self):
        value = join("Ab3dE5gH7jK", "9mN1pQ2rS4tU6v")
        for text in ("key: " + value, "- key: " + value + ", day: 3", "{key=" + value + "}"):
            self.assertEqual(rules(text), ["photos"], text)
        for kept in ("key: EXAMPLEphotoKey000000000001", "key: 3f6a1b0c-9d2e-4f7a-8b1c-5e4d3c2b1a09",
                     "key: photoKeyForTheDay", "key: makeKey2ForTheDayNowX()", "key: k1"):
            self.assertEqual(rules(kept), [], kept)

    def test_ordinary_word_pairs_are_not_couples_but_people_still_are(self):
        for kept in ("Research & Development", "Black & White", "Signing & Capabilities",
                     "Privacy &amp; Security", "Build & Settings"):
            self.assertEqual(rules(kept), [], kept)
        # One common word does not make a pair of people ordinary.
        for text in (join("Pat", " & Lee"), join("Black", " & Lee"), join("Pat", " & White")):
            self.assertEqual(rules(text), ["couple"], text)

    def test_findings_carry_line_and_column(self):
        text = "clean\n  " + join("/Us", "ers/pat/x")
        self.assertEqual(tool.scan_text("f", text), [(2, 3, "home")])


class DecodeTests(unittest.TestCase):
    HOME = join("/Us", "ers/pat/x")

    def found(self, data, path="Pond/Localizable.strings"):
        text = tool.decode_text(data)
        return [] if text is None else [rule for _, _, rule in tool.scan_text(path, text)]

    def test_utf16_and_utf32_text_is_decoded_with_or_without_a_byte_order_mark(self):
        line = '"x" = "see %s";\n' % self.HOME
        for codec in ("utf-16", "utf-16-le", "utf-16-be", "utf-32", "utf-32-le", "utf-32-be"):
            self.assertEqual(self.found(line.encode(codec)), ["home"], codec)

    def test_text_after_a_zero_byte_and_inside_a_binary_file_is_read(self):
        self.assertEqual(self.found(b"\0" + self.HOME.encode()), ["home"])
        blob = bytes(range(256)) * 4 + self.HOME.encode() + b"\0\1\2"
        self.assertEqual(self.found(blob, "a.bin"), ["home"])
        self.assertEqual(self.found(bytes(range(256)) + self.HOME.encode("utf-16-le") + b"\0\1", "a.bin"), ["home"])

    def test_pictures_are_skipped(self):
        for magic in (b"\x89PNG\r\n\x1a\n", b"\xff\xd8\xff\xe0", b"GIF89a", b"RIFF\0\0\0\0WEBP",
                      b"\0\0\0\x18ftypheic"):
            self.assertIsNone(tool.decode_text(magic + b"\0" + self.HOME.encode()), magic)

    def test_a_font_s_designer_address_is_not_a_finding_but_a_home_folder_in_it_is(self):
        address = join("font.author", "@", "studio.net")
        data = b"\0\1\0\0" + address.encode() + b"\0" + self.HOME.encode()
        self.assertEqual(self.found(data, "ios/Fonts/Some-Regular.ttf"), ["home"])
        self.assertEqual(self.found(data, "ios/some.bin"), ["email", "home"])


class RedactTests(unittest.TestCase):
    """find_spans, redact_text and redact_bytes: what ios-verify.yml does to its results."""

    ADDRESS = join("pat.lee", "@", "mailhost.net")
    HOME = join("/Us", "ers/pat/x")

    def test_the_spans_are_where_scan_text_says_and_cover_the_value(self):
        text = "one\r\n  %s and %s\nthree %s\n" % (self.ADDRESS, self.ADDRESS, self.HOME)
        spans = tool.find_spans("logs/test.log", text)
        self.assertEqual(sorted((line, column, rule) for _, _, line, column, rule in spans),
                         tool.scan_text("logs/test.log", text))
        self.assertEqual([text[start:end] for start, end, _, _, _ in sorted(spans)],
                         [self.ADDRESS, self.ADDRESS, join("/Us", "ers/pat")])

    def test_every_flagged_span_is_replaced_by_its_rule_and_counted(self):
        text = "a %s b\n%s, %s\nkept noreply@anthropic.com\n" % (self.ADDRESS, self.HOME, self.ADDRESS)
        redacted, counts = tool.redact_text("logs/test.log", text)
        self.assertEqual(redacted, "a [redacted:email] b\n[redacted:home]/x, [redacted:email]\nkept noreply@anthropic.com\n")
        self.assertEqual(counts, {"email": 2, "home": 1})
        self.assertEqual(tool.scan_text("logs/test.log", redacted), [])
        self.assertEqual(tool.redact_text("f", "nothing here\n"), ("nothing here\n", {}))

    def test_a_shape_over_two_lines_and_spans_that_overlap_are_replaced_whole(self):
        key = "-----BEGIN PRIVATE KEY-----\n" + ("A" * 64 + "\n") * 2 + "-----END PRIVATE KEY-----\n"
        redacted, counts = tool.redact_text("f", "x\n" + key)
        self.assertEqual(redacted, "x\n[redacted:key] PRIVATE KEY-----\n")
        self.assertEqual(counts, {"key": 1})
        # A home folder inside an address-shaped run: one marker, not two halves.
        both = join("/Us", "ers/pat.lee", "@", "mailhost.net/x")
        redacted, counts = tool.redact_text("f", both)
        self.assertNotIn("pat", redacted)
        self.assertEqual(sum(counts.values()), 1, counts)
        self.assertEqual(tool.scan_text("f", redacted), [])

    def test_the_rules_exceptions_still_hold(self):
        # The same paths the check lets through are not touched by the redaction either.
        text = "Copyright (c) by someone (%s)\n" % self.ADDRESS
        self.assertEqual(tool.redact_text("ios/Fonts/Cookie-OFL.txt", text), (text, {}))

    def test_bytes_of_a_log_keep_everything_but_the_spans(self):
        data = b"caf\xc3\xa9 \xff\xfe broken utf-8 " + self.ADDRESS.encode() + b"\n"
        redacted, counts = tool.redact_bytes("logs/test.log", data)
        self.assertEqual(redacted, b"caf\xc3\xa9 \xff\xfe broken utf-8 [redacted:email]\n")
        self.assertEqual(counts, {"email": 1})
        self.assertEqual(tool.redact_bytes("logs/test.log", b"clean\n"), (b"clean\n", {}))

    def test_pictures_are_not_redacted(self):
        self.assertIsNone(tool.redact_bytes("logs/x.log", b"\x89PNG\r\n\x1a\n\0" + self.HOME.encode()))

    def test_utf16_and_utf32_logs_are_redacted_in_their_own_encoding(self):
        line = "seen %s and %s\n" % (self.ADDRESS, self.HOME)
        for codec in ("utf-16", "utf-16-le", "utf-16-be", "utf-32", "utf-32-le", "utf-32-be"):
            redacted, counts = tool.redact_bytes("logs/x.log", line.encode(codec))
            self.assertEqual(counts, {"email": 1, "home": 1}, codec)
            self.assertEqual(redacted, "seen [redacted:email] and [redacted:home]/x\n".encode(codec), codec)
            self.assertEqual(tool.scan_text("logs/x.log", tool.decode_text(redacted)), [], codec)

    def test_the_text_runs_of_a_binary_log_are_redacted_in_place(self):
        head, tail = bytes(range(1, 9)) + b"\0", b"\0\xff\x01\x02"
        data = head + ("at " + self.ADDRESS).encode() + tail + ("in " + self.HOME).encode("utf-16-le") + b"\0\x07"
        redacted, counts = tool.redact_bytes("logs/x.bin", data)
        self.assertEqual(counts, {"email": 1, "home": 1})
        self.assertEqual(redacted, head + b"at [redacted:email]" + tail + "in [redacted:home]/x".encode("utf-16-le") + b"\0\x07")
        self.assertEqual(tool.scan_text("logs/x.bin", tool.decode_text(redacted)), [])

    def test_a_marker_that_makes_a_new_match_is_redacted_again(self):
        # The marker ends in "]": a word boundary in front of the next word, where there was none.
        text = join("lat 45", ".123456", "Apple ID 9876", "54321")
        self.assertEqual(rules(text), ["coordinate"])
        redacted, counts = tool.redact_text("f", text)
        self.assertEqual(redacted, "[redacted:coordinate][redacted:app id]")
        self.assertEqual(counts, {"coordinate": 1, "app id": 1})

    def test_whatever_the_input_the_redacted_text_passes_the_check(self):
        # Random text made of the pieces the rules look for. Every piece alone passes.
        import random
        pieces = ["lat ", join("45", ".123456"), join("-12", ".345678"), "Apple ID ", join("98765", "4321"),
                  "pat.lee", "@", "mailhost", ".net", "/Us", "ers/", "/ho", "me/", "pat", "team id ",
                  join("AB12C", "D34X9"), " & ", "Pat", "Lee", "'s iPhone", "s-MacBook-Pro", "key: ",
                  join("Ab3dEf6hIj", "Kl9nOp2rSt"), "photos.app.goo.gl/", "AF1Qip", "dpl_", "prj_",
                  "-----BEGIN PRIVATE KEY-----", "A" * 40, "-----END", " N", " E", "\n", "\t", " ", ",", ";",
                  "]", "[", "(", "x", "7", ".", "\"", "'", ":", "="]
        generator = random.Random(20261221)
        for case in range(3000):
            text = "".join(generator.choice(pieces) for _ in range(generator.randint(1, 40)))
            redacted, _ = tool.redact_text("logs/test.log", text)
            self.assertEqual(tool.scan_text("logs/test.log", redacted), [], "case %d" % case)
            data, _ = tool.redact_bytes("logs/test.log", text.encode("utf-16"))
            self.assertEqual(tool.scan_text("logs/test.log", tool.decode_text(data)), [], "case %d" % case)


def every_line(path, text):
    """find_spans as it was before PIECES: every pattern of RULES on every line. Kept here, so
    that the faster way can be held to it."""
    spans = []
    offset = 0
    for number, line in enumerate(text.splitlines(True), 1):
        body = line.splitlines()[0] if line.splitlines() else ""
        for rule, pattern, is_finding in tool.RULES:
            for m in pattern.finditer(body):
                if is_finding(m, path):
                    spans.append((offset + m.start(), offset + m.end(), number, m.start() + 1, rule))
        offset += len(line)
    for rule, pattern, is_finding in tool.WHOLE_TEXT_RULES:
        for m in pattern.finditer(text):
            if is_finding(m):
                line = text.count("\n", 0, m.start()) + 1
                column = m.start() - (text.rfind("\n", 0, m.start()) + 1) + 1
                spans.append((m.start(), m.end(), line, column, rule))
    return spans


class PieceTests(unittest.TestCase):
    """find_spans reads a line with a pattern only when the line holds the pattern's piece."""

    def test_every_pattern_has_a_piece(self):
        self.assertEqual([rule for rule, pattern, _ in tool.RULES if pattern not in tool.PIECES], [])

    def test_the_pieces_find_what_every_line_finds_in_every_file_here(self):
        root = os.path.dirname(HERE)
        for path in tool.tracked_files(root):
            with open(os.path.join(root, path), "rb") as file:
                text = tool.decode_text(file.read())
            if text is not None:
                self.assertEqual(tool.find_spans(path, text), every_line(path, text), path)

    def test_the_pieces_find_what_every_line_finds_in_made_up_texts(self):
        # Each value next to each kind of line break, in another case, with the escapes of the
        # @ and with the letters that ignoring case makes equal to others (KELVIN SIGN, dotted I).
        values = [
            join("pat.lee", "@", "mailhost.net"), join("pat.lee", "%40", "mailhost.net"),
            join("pat.lee", "\\u0040", "mailhost.net"), join("pat.lee", "\\u{40}", "mailhost.net"),
            join("/Us", "ers/pat"), join("/ho", "me/pat"), join("C:\\Us", "ers\\pat"),
            join("LAT", ": 12.34", "56789"), join("lng ", "-98.76", "54321"), join("Lat", "itude\n  12.34", "56789"),
            join("12.34", "56789, -98.76", "54321"), join("12.34", "56789 ", "98.76", "54321"),
            join("12.34", "56789", "\u00b0 N"), join("Team", "ID: ABCD", "E12345"), join("DEVELOPMENT", "_TEAM = ABCD", "E12345"),
            join("\u212aEY: ", "abcDEF123456", "ghiJKL7890"), join("key", ": abcDEF123456", "ghiJKL7890"),
            join("App", "le ID ", "1234567891"), join("APP_", "ID=", "1234567891"), join("apps.apple", ".com/us/app/x/id", "12345678"),
            join("testflight.apple", ".com/join/", "AbCdEf12"), join("Pat", "'s iPhone"), join("Pat", "\u2019s Mac"),
            join("Pats", "-MacBook-Pro"), join("Pat & ", "Lee"), join("Pat &amp; ", "Lee"), join("team", "_abcdefgh12"),
            join("dpl", "_abcdefgh12"), join("photos.app", ".goo.gl/", "AbCdEf"), join("photos.google", ".com/share/", "AbCdEf"),
            join("AF1Q", "ipAbCdEf"), join("Photo", "Key(\"abcDEF123456", "ghiJKL7890\")"),
            join("googleuser", "content.com/", "abcdefghijklmnopqrstuvwxyz"), join("coord", "\u0130nate 12.34", "56789"),
        ]
        breaks = ["\n", "\r\n", "\r", "\x0b", "\x0c", "\x1c", "\x85", "\u2028", " ", ""]
        for value in values:
            for before in breaks:
                for after in breaks:
                    for text in (before + value + after + "tail", "x" + before + value.upper() + after,
                                 value + before + value.lower() + after + value):
                        self.assertEqual(tool.find_spans("a.log", text), every_line("a.log", text), repr(text))

    def test_a_large_log_is_read_in_seconds(self):
        line = "CompileSwift normal arm64 /Users/runner/work/p/ios/Pond/Feed/FeedView.swift (in target 'Pond')\n"
        text = line * 200000  # about 20 MB
        started = time.monotonic()
        self.assertEqual(tool.find_spans("logs/build.log", text), [])
        self.assertLess(time.monotonic() - started, 10)


class TreeTests(unittest.TestCase):
    def make(self, files):
        folder = tempfile.mkdtemp()
        self.addCleanup(lambda: subprocess.run(["rm", "-rf", folder], check=False))
        for path, content in files.items():
            full = os.path.join(folder, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "wb") as f:
                f.write(content if isinstance(content, bytes) else content.encode("utf-8"))
        return folder

    def run_main(self, folder):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = tool.main(["--root", folder])
        return code, output.getvalue()

    def test_decisions_tsv_and_binary_files_are_not_read(self):
        folder = self.make({
            "decisions.tsv": join("/Us", "ers/pat/x\n"),
            "a.png": b"\x89PNG\r\n\x1a\n\0" + join("/Us", "ers/pat/x").encode(),
            "docs/ok.md": "nothing here\n",
        })
        code, output = self.run_main(folder)
        self.assertEqual(code, 0)
        self.assertIn("public: clean, 2 files", output)

    def test_a_finding_fails_and_its_value_is_not_printed(self):
        secret = join("Q7W", "3E9R5T1")
        folder = self.make({"docs/notes.md": "one\nDEVELOPMENT_TEAM=" + secret + "\n"})
        code, output = self.run_main(folder)
        self.assertEqual(code, 1)
        self.assertIn("docs/notes.md:2:1: team id", output)
        self.assertNotIn(secret, output)

    def test_only_files_git_tracks_are_read_in_a_checkout(self):
        folder = self.make({"tracked.md": "fine\n", "untracked.md": join("/Us", "ers/pat/x\n")})
        subprocess.run(["git", "init", "-q", folder], check=True)
        subprocess.run(["git", "-C", folder, "add", "tracked.md"], check=True)
        code, output = self.run_main(folder)
        self.assertEqual(code, 0, output)

    def test_the_scrubbed_decisions_file_would_pass(self):
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "decisions.tsv")
        if not os.path.exists(path):
            self.skipTest("no decisions.tsv")
        with open(path, encoding="utf-8") as f:
            text = scrub.scrub(f.read())
        self.assertEqual([(line, rule) for line, _, rule in tool.scan_text("decisions.tsv", text)], [])


if __name__ == "__main__":
    unittest.main()
