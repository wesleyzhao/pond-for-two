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
import warnings
import zipfile
import zlib

import check_public
import ios_verify_results as results

ADDRESS = "pat.lee" + "@" + "mailhost.net"


def chunk(kind, data):
    body = kind + data
    return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)


def png(width=2, height=2, extra=(), rows=None, interlace=0):
    """A PNG of one colour. `extra` chunks go after IHDR."""
    rows = (b"\x00" + b"\x20\x60\xa0" * width) * height if rows is None else rows
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, interlace))
            + b"".join(extra) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def screenshot(width=4, height=6):
    """Shaped like the simulator's: IHDR, sRGB, eXIf, pHYs, iDOT, IDAT, IEND (December 2026)."""
    return png(width, height, extra=[
        chunk(b"sRGB", b"\x00"), chunk(b"eXIf", b"MM\x00*" + b"\x00" * 40),
        chunk(b"pHYs", struct.pack(">IIB", 5669, 5669, 1)), chunk(b"iDOT", b"\x00" * 28)])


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


class PictureTests(Base):
    """A picture is taken apart: only whole, plain PNGs, with only the chunks a picture needs."""

    def kinds(self, data):
        found, at = [], 8
        while at < len(data):
            length, = struct.unpack(">I", data[at:at + 4])
            found.append(data[at + 4:at + 8].decode())
            at += 12 + length
        return found

    def test_a_screenshot_keeps_its_pixels_and_loses_its_exif_and_idot(self):
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n"), ("png/feed.png", screenshot())])
        code, printed = self.run_main("publish", incoming, self.out, "success")
        self.assertEqual(code, 0, printed)
        kept = self.read("png/feed.png")
        self.assertEqual(self.kinds(screenshot()), ["IHDR", "sRGB", "eXIf", "pHYs", "iDOT", "IDAT", "IEND"])
        self.assertEqual(self.kinds(kept), ["IHDR", "sRGB", "pHYs", "IDAT", "IEND"])
        self.assertEqual(kept, png(4, 6, extra=[chunk(b"sRGB", b"\x00"), chunk(b"pHYs", struct.pack(">IIB", 5669, 5669, 1))]))
        self.assertEqual(self.read("SHA256SUMS").decode(), "%s  png/feed.png\n" % hashlib.sha256(kept).hexdigest())
        # Taken apart once more, it is the same.
        self.assertEqual(results.png_only(kept), kept)

    def test_text_chunks_are_taken_out(self):
        text = [chunk(b"tEXt", b"Comment\x00" + ADDRESS.encode()), chunk(b"zTXt", b"k\x00\x00" + zlib.compress(b"x")),
                chunk(b"iTXt", b"k\x00\x00\x00\x00\x00x"), chunk(b"iCCP", b"profile\x00\x00" + zlib.compress(b"x"))]
        self.assertEqual(results.png_only(png(extra=text)), png())

    def test_what_is_not_a_whole_plain_png_is_left_out_and_named_by_rule(self):
        good = png()
        idat_at = good.index(b"IDAT") - 4
        broken_crc = bytearray(good)
        broken_crc[idat_at + 9] ^= 1
        cases = {
            "a.png": (b"GIF89a" + good, "not a PNG"),
            "b.png": (good + b"hidden after the end", "something after the end of the PNG"),
            "c.png": (bytes(broken_crc), "a PNG chunk whose checksum is wrong"),
            "d.png": (png(extra=[chunk(b"ABCD", b"x")]), "a PNG chunk that is not allowed"),
            "e.png": (good[:-12], "not a whole PNG"),
            "f.png": (png(rows=b"\x00" * 100), "a PNG whose image data is not what its header says"),
            "g.png": (png(interlace=1), "a PNG of a kind the pictures are not"),
            "h.png": (good[:8] + chunk(b"sRGB", b"\x00") + good[8:], "a PNG whose header is not its first chunk, or is there twice"),
            "i.png": (png(rows=b"\x00"), "a PNG whose image data is not what its header says"),
            "j.png": (good.replace(zlib.compress((b"\x00" + b"\x20\x60\xa0" * 2) * 2), b"\x78\x9c\xff"), None),
        }
        members = [("summary.txt", b"RESULT: PASS\n"), ("png/ok.png", good)] + [("png/" + name, data) for name, (data, _) in cases.items()]
        code, printed = self.run_main("publish", self.zipped(members), self.out, "success")
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "png/ok.png", "summary.txt"])
        left = dict(line.split(": ", 1) for line in self.part("LEFT OUT"))
        for name, (_, why) in cases.items():
            self.assertIn("png/" + name, left)
            if why is not None:
                self.assertEqual(left["png/" + name], why, name)
        self.assertNotIn(ADDRESS, printed)

    def test_the_mac_job_takes_pictures_apart_the_same_way(self):
        source = self.folder({"summary.txt": b"RESULT: PASS\n", "png/feed.png": screenshot(), "png/tail.png": png() + b"x"})
        code, printed = self.run_main("hand-over", source, self.out)
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "png/feed.png", "summary.txt"])
        self.assertEqual(self.part("LEFT OUT"), ["png/tail.png: something after the end of the PNG"])


class FirstLineTests(Base):
    """The summary on the branch starts with RESULT: PASS only when the Mac job succeeded."""

    def publish(self, summary, verify="success", members=None):
        incoming = self.zipped(members if members is not None else [("summary.txt", summary)])
        code, printed = self.run_main("publish", incoming, self.out, verify)
        self.assertEqual(code, 0, printed)
        return self.read("summary.txt").decode()

    def test_a_pass_of_a_job_that_succeeded_stays(self):
        self.assertEqual(self.publish(b"RESULT: PASS\n\ncommit: x\n"), "RESULT: PASS\n\ncommit: x\n")

    def test_a_pass_of_a_job_that_did_not_succeed_becomes_a_fail_and_keeps_the_rest(self):
        for verify in ("failure", "cancelled", "skipped"):
            shutil.rmtree(self.out, ignore_errors=True)
            shutil.rmtree(os.path.join(self.top, "incoming"), ignore_errors=True)
            self.assertEqual(self.publish(b"RESULT: PASS\n\ncommit: x\n", verify),
                             "RESULT: FAIL\nwhy: the Mac job did not succeed (its result: %s), whatever the rest of this"
                             " summary says\n\ncommit: x\n" % verify)

    def test_a_result_that_is_not_a_word_is_not_written_into_the_summary(self):
        summary = self.publish(b"RESULT: PASS\n", "fail; " + ADDRESS)
        self.assertTrue(summary.startswith("RESULT: FAIL\nwhy: the Mac job did not succeed (its result: not given)"), summary)
        shutil.rmtree(self.out)
        incoming = os.path.join(self.top, "incoming")
        code, printed = self.run_main("publish", incoming, self.out)
        self.assertEqual(code, 0, printed)
        self.assertTrue(self.read("summary.txt").startswith(b"RESULT: FAIL\nwhy: the Mac job did not succeed (its result: not given)"))

    def test_a_fail_stays_a_fail(self):
        self.assertEqual(self.publish(b"RESULT: FAIL\nwhy: x\n", "failure"), "RESULT: FAIL\nwhy: x\n")

    def test_a_summary_that_starts_with_anything_else_gets_a_fail_in_front(self):
        summary = self.publish(b"all good\nRESULT: PASS\n")
        self.assertEqual(summary, "RESULT: FAIL\nwhy: the summary that came with the results does not start with a result\n"
                                  "\nall good\nRESULT: PASS\n")

    def test_no_artifact_is_a_fail(self):
        code, printed = self.run_main("publish", os.path.join(self.top, "nothing"), self.out, "success")
        self.assertEqual(code, 0, printed)
        self.assertTrue(self.read("summary.txt").startswith(b"RESULT: FAIL\nwhy: no summary came with the results"))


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

    def test_a_member_larger_than_it_says_is_read_no_further_than_the_limit(self):
        # The zip says 50 bytes; the member unpacks to 4000. No read asks for more than the
        # limit and one byte, and the file is left out, not taken short.
        self.addCleanup(setattr, results, "MAX_FILE", results.MAX_FILE)
        results.MAX_FILE = 100
        folder = os.path.join(self.top, "incoming")
        os.makedirs(folder)
        path = os.path.join(folder, "ios-verify-results.zip")
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("summary.txt", b"RESULT: PASS\n")
            archive.writestr("logs/long.log.gz", b"\x1f\x8b" + b"x" * 3998)
        with open(path, "rb") as file:
            data = file.read()
        # The size is in the member's local header and in the central directory.
        packed = struct.pack("<I", 4000)
        self.assertEqual(data.count(packed), 2)
        with open(path, "wb") as file:
            file.write(data.replace(packed, struct.pack("<I", 50)))
        asked = []
        original = zipfile.ZipExtFile.read
        def read(self_, n=-1):
            asked.append(n)
            return original(self_, n)
        zipfile.ZipExtFile.read = read
        self.addCleanup(setattr, zipfile.ZipExtFile, "read", original)
        code, printed = self.run_main("publish", folder, self.out, "success")
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "summary.txt"])
        self.assertEqual(self.part("LEFT OUT"), ["logs/long.log.gz: it could not be read from the zip"])
        # One read each: the summary's to its own limit, the log's to the limit of a file.
        self.assertEqual(asked, [results.MAX_SUMMARY + 1, results.MAX_FILE + 1])

    def test_the_total_holds(self):
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n")] +
                               [("logs/%d.log.gz" % index, gzip.compress(b"x" * 10)) for index in range(3)])
        self.addCleanup(setattr, results, "MAX_TOTAL", results.MAX_TOTAL)
        size = len(gzip.compress(b"x" * 10))
        results.MAX_TOTAL = len(b"RESULT: PASS\n") + 2 * size
        code, printed = self.run_main("publish", incoming, self.out, "success")
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.part("LEFT OUT"), ["logs/2.log.gz: too large"])

    def test_a_zip_of_too_many_members_is_not_read_at_all(self):
        self.addCleanup(setattr, results, "MAX_FILES", results.MAX_FILES)
        results.MAX_FILES = 3
        incoming = self.zipped([("summary.txt", b"RESULT: PASS\n")] + [("png/%d.png" % index, png()) for index in range(6)])
        code, printed = self.run_main("publish", incoming, self.out, "success")
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "summary.txt"])
        self.assertTrue(self.read("summary.txt").startswith(b"RESULT: FAIL\nwhy: no summary came with the results"))
        self.assertEqual(self.part("LEFT OUT"), ["download: too many files in the zip"])

    def test_a_second_member_of_the_same_name_is_left_out_and_the_first_kept(self):
        # A zip may hold one name twice; which one an unzip tool shows differs. The first is
        # taken and checked like any file, the others are named and left out: the run's
        # results still go out.
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")  # zipfile warns of the duplicate it is asked to write
            incoming = self.zipped([("summary.txt", b"RESULT: PASS\n"), ("logs/test.log.gz", gzip.compress(b"first\n")),
                                    ("logs/test.log.gz", gzip.compress(("second " + ADDRESS + "\n").encode())),
                                    ("summary.txt", b"RESULT: PASS\nsecond\n")])
        code, printed = self.run_main("publish", incoming, self.out, "success")
        self.assertEqual(code, 0, printed)
        self.assertEqual(self.listed(), ["SHA256SUMS", "logs/test.log.gz", "summary.txt"])
        self.assertEqual(gzip.decompress(self.read("logs/test.log.gz")), b"first\n")
        self.assertTrue(self.read("summary.txt").startswith(b"RESULT: PASS\n\nLEFT OUT"))
        self.assertEqual(self.part("LEFT OUT"), ["logs/test.log.gz: a second file of the same name",
                                                 "summary.txt: a second file of the same name"])
        self.assertNotIn(ADDRESS, printed)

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
