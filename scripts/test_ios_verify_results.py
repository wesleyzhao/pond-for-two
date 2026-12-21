#!/usr/bin/env python3
"""Tests for scripts/ios_verify_results.py, the script both jobs of ios-verify.yml run over a
run's results before they leave a machine. test_ios_verify_workflow.py runs it inside the
workflow; these take its two ways in (a folder, a zip) and its rules one at a time.

Every value that check_public.py flags is put together at run time, as in
test_check_public.py, so that this file does not trip the check itself.
"""

import contextlib
import gzip
import hashlib
import io
import json
import os
import shutil
import stat
import struct
import tempfile
import unittest
import zipfile
import zlib

import check_public
import ios_verify_results as results

ADDRESS = "pat.lee" + "@" + "mailhost.net"


def png(width=2, height=2):
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)
    rows = (b"\x00" + b"\x20\x60\xa0" * width) * height
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class Base(unittest.TestCase):
    def setUp(self):
        self.top = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.top, True)
        self.out = os.path.join(self.top, "out")

    def run_main(self, *argv):
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed):
            code = results.main(list(argv))
        return code, printed.getvalue()

    def folder(self, files):
        """A results folder like the Mac job's: {path: bytes}."""
        root = os.path.join(self.top, "results")
        for path, data in files.items():
            full = os.path.join(root, *path.split("/"))
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "wb") as file:
                file.write(data)
        os.makedirs(root, exist_ok=True)
        return root

    def zipped(self, members):
        """A download folder holding one zip: [(name or ZipInfo, bytes)]."""
        folder = os.path.join(self.top, "incoming")
        os.makedirs(folder, exist_ok=True)
        with zipfile.ZipFile(os.path.join(folder, "ios-verify-results.zip"), "w") as archive:
            for name, data in members:
                archive.writestr(name, data)
        return folder

    def read(self, path):
        with open(os.path.join(self.out, *path.split("/")), "rb") as file:
            return file.read()

    def listed(self):
        return sorted(os.path.relpath(os.path.join(where, name), self.out).replace(os.sep, "/")
                      for where, _, names in os.walk(self.out) for name in names)

    def part(self, title):
        lines = self.read("summary.txt").decode().split("\n")
        start = [index for index, line in enumerate(lines) if line.startswith(title)]
        self.assertEqual(len(start), 1, title)
        kept = []
        for line in lines[start[0] + 1:]:
            if not line.startswith("  "):
                break
            kept.append(line.strip())
        return kept


class HandOverTests(Base):
    def test_a_clean_folder_is_taken_as_it_is_with_sums_written_again(self):
        source = self.folder({"summary.txt": b"RESULT: PASS\n", "png/feed.png": png(), "logs/test.log.gz": gzip.compress(b"ok\n"),
                              "SHA256SUMS": b"whatever the run wrote\n"})
        code, printed = self.run_main("hand-over", source, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "logs/test.log.gz", "png/feed.png", "summary.txt"])
        self.assertEqual(self.read("SHA256SUMS").decode(), "%s  png/feed.png\n" % hashlib.sha256(png()).hexdigest())
        self.assertEqual(self.read("summary.txt"), b"RESULT: PASS\n")
        self.assertEqual(printed, "ios-verify: 0 spans redacted, 0 files left out, then 0 private-looking values left\n")

    def test_links_folders_and_other_names_are_left_out_and_named(self):
        source = self.folder({"summary.txt": b"RESULT: PASS\n", "png/feed.png": png(), "extra/x.txt": b"x",
                              "png/notes.txt": b"x", "logs/plain.log": b"x"})
        os.symlink("/etc/passwd", os.path.join(source, "logs", "passwd.gz"))
        os.symlink(os.path.join(source, "png"), os.path.join(source, "linked"))
        code, printed = self.run_main("hand-over", source, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "png/feed.png", "summary.txt"])
        self.assertEqual(sorted(self.part("LEFT OUT")), [
            "extra: a folder the results do not have", "linked: a symbolic link",
            "logs/passwd.gz: a symbolic link", "logs/plain.log: not a file the results have",
            "png/notes.txt: not a file the results have"])

    def test_a_folder_that_is_not_there_gives_a_summary_that_says_so(self):
        code, printed = self.run_main("hand-over", os.path.join(self.top, "nothing"), self.out)
        self.assertEqual(code, 0, printed)
        self.assertTrue(self.read("summary.txt").startswith(b"RESULT: FAIL\nwhy: no summary came with the results"))

    def test_the_out_folder_must_be_new(self):
        source = self.folder({"summary.txt": b"RESULT: PASS\n"})
        os.makedirs(self.out)
        code, printed = self.run_main("hand-over", source, self.out)
        self.assertEqual((code, printed), (2, "::error::ios-verify: the check of the results stopped: FileExistsError\n"))

    def test_the_short_form_is_redacted_and_a_line_still_flagged_is_not_shown(self):
        source = self.folder({"summary.txt": b"RESULT: FAIL\n"})
        short = os.path.join(self.top, "short.json")
        shown = os.path.join(self.top, "shown.json")
        with open(short, "w", encoding="utf-8") as file:
            json.dump({"annotations": [["error", "owner " + ADDRESS], ["bogus", "x"]],
                       "parts": [{"title": "TESTS", "lines": ["seen " + ADDRESS, "plain"], "shown": None, "tail": False}]}, file)
        self.assertEqual(self.run_main("hand-over", source, self.out, short, shown)[0], 0)
        with open(shown, encoding="utf-8") as file:
            said = json.load(file)
        self.assertEqual(said["annotations"], [["error", "owner [redacted:email]"], ["error", "x"]])
        self.assertEqual(said["parts"][0]["lines"], ["seen [redacted:email]", "plain"])
        code, printed = self.run_main("show", shown)
        self.assertEqual(code, 0)
        self.assertIn("::error::owner [redacted:email]\n", printed)
        self.assertNotIn(ADDRESS, printed)

    def test_a_line_the_redaction_cannot_clean_is_replaced_by_what_flagged_it(self):
        # A redaction that does nothing, as a broken check_public.py would: the fallback holds.
        original = check_public.redact_text
        check_public.redact_text = lambda path, text: (text, {})
        self.addCleanup(setattr, check_public, "redact_text", original)
        source = self.folder({"summary.txt": b"RESULT: FAIL\n"})
        short = os.path.join(self.top, "short.json")
        shown = os.path.join(self.top, "shown.json")
        with open(short, "w", encoding="utf-8") as file:
            json.dump({"annotations": [["error", "owner " + ADDRESS]],
                       "parts": [{"title": "TESTS", "lines": ["seen " + ADDRESS], "shown": None, "tail": False}]}, file)
        self.assertEqual(self.run_main("hand-over", source, self.out, short, shown)[0], 0)
        with open(shown, encoding="utf-8") as file:
            said = json.load(file)
        self.assertEqual(said["annotations"], [["error", "[not shown: still flagged: email]"]])
        self.assertEqual(said["parts"][0]["lines"], ["[not shown: still flagged: email]"])

    def test_a_summary_command_in_the_short_form_is_not_read_as_a_command(self):
        shown = os.path.join(self.top, "shown.json")
        with open(shown, "w", encoding="utf-8") as file:
            json.dump({"annotations": [["error", "a\n::warning::b%"]],
                       "parts": [{"title": "", "lines": ["::error::from a log"], "shown": None, "tail": False}]}, file)
        printed = self.run_main("show", shown)[1].split("\n")
        self.assertEqual(printed[0], "::error::a%0A::warning::b%25")
        stop = printed[1][len("::stop-commands::"):]
        self.assertEqual(printed[1:4], ["::stop-commands::" + stop, "::error::from a log", "::%s::" % stop])


class PublishTests(Base):
    def test_a_clean_zip_is_taken(self):
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n"), ("png/", b""), ("png/feed.png", png()),
                                ("logs/test.log.gz", gzip.compress(b"ok\n"))])
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "logs/test.log.gz", "png/feed.png", "summary.txt"])

    def test_paths_that_leave_the_folder_links_and_other_kinds_are_left_out(self):
        link = zipfile.ZipInfo("png/link.png")
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        device = zipfile.ZipInfo("logs/fifo.gz")
        device.external_attr = (stat.S_IFIFO | 0o644) << 16
        regular = zipfile.ZipInfo("png/ok.png")
        regular.external_attr = (stat.S_IFREG | 0o644) << 16
        incoming = self.zipped([
            ("summary.txt", b"RESULT: PASS\n"), (link, b"/etc/passwd"), (device, b""), (regular, png()),
            ("../up.txt", b"x"), ("/root.txt", b"x"), ("png/../../up.png", png()), ("C:/x.png", png()),
            ("png\\back.png", png()), ("png/./dot.png", png()), ("png//double.png", png()), ("other/", b""),
        ])
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "png/ok.png", "summary.txt"])
        left = self.part("LEFT OUT")
        self.assertIn("png/link.png: a symbolic link", left)
        self.assertIn("logs/fifo.gz: not a regular file", left)
        self.assertEqual(left.count("a file with a name that is not shown: a path that leaves the results or is not plain"), 7)
        self.assertIn("a file with a name that is not shown: not a regular file", left)
        self.assertFalse(os.path.exists(os.path.join(self.top, "up.txt")))
        self.assertEqual(sorted(os.listdir(self.top)), ["incoming", "out"])

    def test_a_flagged_name_is_left_out_and_named_by_its_rule_only(self):
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n"), ("logs/" + ADDRESS + ".gz", gzip.compress(b"x"))])
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.part("LEFT OUT"), ["a file whose name holds: email: its name is flagged"])
        self.assertNotIn(ADDRESS, printed)
        self.assertNotIn(ADDRESS.encode(), self.read("summary.txt"))

    def test_spans_are_redacted_and_a_log_still_flagged_or_broken_is_left_out(self):
        key = "-----BEGIN PRIVATE " + "KEY-----"
        stuck = ("\0\x01".join([key, "Q" * 120, "-----END PRIVATE " + "KEY-----"]) + "\n").encode()
        incoming = self.zipped([
            ("summary.txt", ("RESULT: PASS\nowner " + ADDRESS + "\n").encode()),
            ("logs/test.log.gz", gzip.compress(("seen " + ADDRESS + "\n").encode())),
            ("logs/key.log.gz", gzip.compress(stuck)), ("logs/broken.log.gz", b"not gzip"),
            ("png/feed.png", png()), ("png/fake.png", b"text"), ("SHA256SUMS", b"0  png/feed.png\n"),
        ])
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "logs/test.log.gz", "png/feed.png", "summary.txt"])
        self.assertEqual(gzip.decompress(self.read("logs/test.log.gz")), b"seen [redacted:email]\n")
        self.assertEqual(self.part("REDACTED"), ["summary.txt: 1 email", "logs/test.log: 1 email"])
        self.assertEqual(sorted(self.part("LEFT OUT")), [
            "logs/broken.log: it could not be unpacked to be checked",
            "logs/key.log: still flagged after the redaction: key", "png/fake.png: not a PNG"])
        self.assertEqual(self.read("SHA256SUMS").decode(), "%s  png/feed.png\n" % hashlib.sha256(png()).hexdigest())
        self.assertNotIn(ADDRESS, printed)
        self.assertNotIn("Q" * 120, printed)

    def test_a_summary_still_flagged_is_exit_1_and_said_by_place_and_rule(self):
        key = "-----BEGIN PRIVATE " + "KEY-----"
        stuck = ("\0\x01".join([key, "Q" * 120, "-----END PRIVATE " + "KEY-----"]) + "\n").encode()
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n" + stuck)])
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 1)
        self.assertRegex(printed, r"::error::ios-verify: summary\.txt:\d+:\d+: key\n")
        self.assertNotIn("Q" * 120, printed)

    def test_the_limits_hold(self):
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n"), ("logs/big.log.gz", gzip.compress(b"x" * 64))])
        self.addCleanup(setattr, results, "MAX_FILE", results.MAX_FILE)
        results.MAX_FILE = 16
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.part("LEFT OUT"), ["logs/big.log.gz: too large"])

    def test_a_log_that_unpacks_past_the_limit_is_left_out(self):
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n"), ("logs/bomb.log.gz", gzip.compress(b"x" * 4096))])
        self.addCleanup(setattr, results, "MAX_UNPACKED", results.MAX_UNPACKED)
        results.MAX_UNPACKED = 1024
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.part("LEFT OUT"), ["logs/bomb.log: it could not be unpacked to be checked"])

    def test_too_many_files_stop_at_the_limit(self):
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n")] + [("png/%d.png" % index, png()) for index in range(5)])
        self.addCleanup(setattr, results, "MAX_FILES", results.MAX_FILES)
        results.MAX_FILES = 3
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(len([path for path in self.listed() if path.startswith("png/")]), 2)
        # The summary counts as one of the three.
        self.assertEqual(self.part("LEFT OUT"), ["png/%d.png: one file too many" % index for index in (2, 3, 4)])

    def test_a_download_of_anything_but_one_zip_gives_the_summary_that_says_so(self):
        incoming = os.path.join(self.top, "incoming")
        os.makedirs(incoming)
        for name in ("a.zip", "b.zip"):
            with open(os.path.join(incoming, name), "wb") as file:
                file.write(b"x")
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertTrue(self.read("summary.txt").startswith(b"RESULT: FAIL\nwhy: no summary came with the results"))
        self.assertEqual(self.part("LEFT OUT"), ["download: the download is not one zip file"])
        # Nothing downloaded at all: the summary says so, and nothing is left out.
        shutil.rmtree(self.out)
        code, printed = self.run_main("publish", os.path.join(self.top, "nothing"), self.out)
        self.assertEqual(code, 0, printed)
        self.assertNotIn(b"\nLEFT OUT (", self.read("summary.txt"))


class ErrorTests(Base):
    def test_an_error_is_said_by_its_kind_only_never_its_message_or_a_traceback(self):
        original = check_public.redact_bytes
        def broken(path, data):
            raise ValueError("quoting " + data.decode("utf-8", "replace"))
        check_public.redact_bytes = broken
        self.addCleanup(setattr, check_public, "redact_bytes", original)
        incoming = self.zipped([("summary.txt", ("RESULT: PASS\nseen " + ADDRESS + "\n").encode())])
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual((code, printed), (2, "::error::ios-verify: the check of the results stopped: ValueError\n"))

    def test_a_wrong_command_is_exit_2(self):
        self.assertEqual(self.run_main("unpack", "a", "b")[0], 2)
        self.assertEqual(self.run_main()[0], 2)


if __name__ == "__main__":
    unittest.main()
