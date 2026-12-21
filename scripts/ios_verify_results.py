#!/usr/bin/env python3
"""What .github/workflows/ios-verify.yml does to a run's results before they leave a machine.

    python3 -I scripts/ios_verify_results.py hand-over <results dir> <out dir> [<short.json> <shown.json>]
    python3 -I scripts/ios_verify_results.py publish <download dir> <out dir> <result of the Mac job>
    python3 -I scripts/ios_verify_results.py show <shown.json>

The workflow has two jobs. The Mac job builds a commit and runs its code, so it holds only a
token that can read; its last step runs `hand-over` and uploads <out dir> as an artifact. The
job that publishes runs on Linux, never runs the commit's code, holds the token that can write,
and runs `publish` over the artifact it downloaded (one zip, not unpacked by the action) before
it pushes <out dir> to a results branch. Both are fetched by the workflow from its own commit
(GITHUB_WORKFLOW_SHA) with check_public.py beside them; the built commit's copy is never used.

Both commands do the same two things:

  take    copy what the results may hold, and nothing else, into <out dir>, which must not be
          there yet: summary.txt, png/<name>.png and logs/<name>.gz. A picture is taken apart
          (png_only): a whole PNG with nothing after its end, image data that is what its
          header says, and only the chunks in PNG_KEPT; the others that may carry text are
          taken out, and a picture that is anything else is left out.
          Only regular files with plain names: no link, no other folder, no "..", no absolute
          path, no name that check_public flags, no file or total past the limits below. What is
          left out is named in summary.txt and the job log, by a name that passes the check or
          else only by what made it fail, never by the text. SHA256SUMS is not taken: it is
          written again at the end, from the pictures that are there.
  clean   replace in summary.txt and every log what check_public flags by [redacted:<rule>]
          (check_public.redact_bytes), leave out a log still flagged after that, say both in
          summary.txt (how many per file and rule; never the text), write SHA256SUMS, and run
          the check over everything. `publish` first makes summary.txt start with "RESULT: FAIL"
          and why, unless the Mac job's result is success (first_line_says). With <short.json>, the short form of the summary and the
          annotations that report.py left are redacted the same way into <shown.json>, a line
          still flagged after that replaced by "[not shown: still flagged: <rules>]".

The exit code is 0 when <out dir> can go out, 1 when summary.txt is still flagged (nothing may
go out: there is no run's summary without it), and 2 when this script itself stopped, which it
says by the kind of error only: the message of an error, and a traceback, can quote what was
being read. summary.txt is the one file that is always kept.
Standard library only.
"""

import gzip
import hashlib
import io
import json
import os
import re
import stat
import struct
import sys
import uuid
import zipfile
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_public  # noqa: E402  (beside this file, from the same commit)

SUMMARY = "summary.txt"
SUMS = "SHA256SUMS"
PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
# The chunks a picture keeps. Every other ancillary chunk (its type starts with a small letter:
# tEXt, zTXt, iTXt, eXIf, iCCP, Apple's iDOT, ...) is taken out, since it can carry text; any
# other critical one refuses the picture. The simulator's screenshots carry IHDR, sRGB, eXIf,
# pHYs, iDOT, IDAT and IEND (the 150 of the first run in this repository, December 2026).
PNG_KEPT = {b"IHDR", b"PLTE", b"IDAT", b"IEND", b"sRGB", b"gAMA", b"cHRM", b"pHYs", b"sBIT"}
PNG_CHANNELS = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}
PNG_DEPTHS = {0: (1, 2, 4, 8, 16), 2: (8, 16), 3: (1, 2, 4, 8), 4: (8, 16), 6: (8, 16)}
PNG_MAX_SIDE = 8192
# A file's own name: a letter or digit, then letters, digits, ".", "_" and "-".
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,119}\Z")
MAX_FILES = 2000
MAX_FILE = 128 * 1024 * 1024
MAX_SUMMARY = 16 * 1024 * 1024
MAX_TOTAL = 1024 * 1024 * 1024
MAX_UNPACKED = 256 * 1024 * 1024


class Refused(Exception):
    """A file of the results that is not taken, and why, in words that quote nothing of it."""


def name_rules(path):
    return sorted(set(rule for _, _, rule in check_public.scan_text("file name", path)))


def shown(path):
    """The path itself when it is a plain name that passes the check, else what it is not."""
    rules = name_rules(path)
    if rules:
        return "a file whose name holds: " + ", ".join(rules)
    parts = path.split("/")
    if (len(parts) == 1 or (len(parts) == 2 and parts[0] in ("png", "logs"))) and NAME.match(parts[-1]):
        return path
    return "a file with a name that is not shown"


def png_only(data):
    """The picture with only the chunks in PNG_KEPT, or Refused with why, in words that quote
    nothing of it. The image data must be one zlib stream that unpacks to exactly the rows the
    header says, and nothing may follow IEND."""
    if not data.startswith(PNG_MAGIC):
        raise Refused("not a PNG")
    chunks, at, header, image = [], len(PNG_MAGIC), None, []
    while True:
        if at + 12 > len(data):
            raise Refused("not a whole PNG")
        length, = struct.unpack(">I", data[at:at + 4])
        kind_ = data[at + 4:at + 8]
        end = at + 12 + length
        if length > 0x7FFFFFFF or end > len(data) or not kind_.isalpha():
            raise Refused("not a whole PNG")
        body = data[at + 8:at + 8 + length]
        if struct.unpack(">I", data[at + 8 + length:end])[0] != zlib.crc32(kind_ + body) & 0xFFFFFFFF:
            raise Refused("a PNG chunk whose checksum is wrong")
        if (kind_ == b"IHDR") != (not chunks):
            raise Refused("a PNG whose header is not its first chunk, or is there twice")
        if kind_ in PNG_KEPT:
            chunks.append(data[at:end])
        elif kind_[:1].isupper():
            raise Refused("a PNG chunk that is not allowed")
        if kind_ == b"IHDR":
            header = body
        elif kind_ == b"IDAT":
            image.append(body)
        at = end
        if kind_ == b"IEND":
            break
    if at != len(data):
        raise Refused("something after the end of the PNG")
    if len(header) != 13:
        raise Refused("not a whole PNG")
    width, height, depth, colour, compression, filtering, interlace = struct.unpack(">IIBBBBB", header)
    if not (0 < width <= PNG_MAX_SIDE and 0 < height <= PNG_MAX_SIDE) or depth not in PNG_DEPTHS.get(colour, ()) \
            or (compression, filtering, interlace) != (0, 0, 0) or not image:
        raise Refused("a PNG of a kind the pictures are not")
    rows = height * (1 + (width * depth * PNG_CHANNELS[colour] + 7) // 8)
    unpack = zlib.decompressobj()
    try:
        unpacked = unpack.decompress(b"".join(image), rows + 1)
    except zlib.error:
        raise Refused("a PNG whose image data cannot be read") from None
    if len(unpacked) != rows or not unpack.eof or unpack.unused_data or unpack.unconsumed_tail:
        raise Refused("a PNG whose image data is not what its header says")
    return PNG_MAGIC + b"".join(chunks)


def kind(path):
    """What a path of the results is (summary, sums, png, log), or None."""
    if path in (SUMMARY, SUMS):
        return path
    folder, _, name = path.partition("/")
    if folder == "png" and NAME.match(name) and name.endswith(".png"):
        return "png"
    if folder == "logs" and NAME.match(name) and name.endswith(".gz"):
        return "log"
    return None


class Taker:
    """Copies accepted files into `target` and keeps what was left out."""

    def __init__(self, target):
        os.makedirs(target)  # fails when it is there: never mixed with an earlier hand-over
        self.target, self.left_out, self.files, self.total, self.seen = target, [], 0, 0, set()

    def refuse(self, path, why):
        self.left_out.append((shown(path), why))

    def offer(self, path, size, read):
        """`read(limit)` gives at most `limit` bytes of the file."""
        try:
            if name_rules(path):
                raise Refused("its name is flagged")
            what = kind(path)
            if what is None:
                raise Refused("not a file the results have")
            if what == SUMS:
                return  # written again from the pictures
            if path in self.seen:
                raise Refused("a second file of the same name")
            limit = MAX_SUMMARY if what == SUMMARY else MAX_FILE
            if size > limit or self.total + size > MAX_TOTAL:
                raise Refused("too large")
            if self.files >= MAX_FILES:
                raise Refused("one file too many")
            data = read(limit + 1)
            if len(data) > limit or len(data) != size:
                raise Refused("not the size it says")
            if what == "png":
                data = png_only(data)
                size = len(data)
        except Refused as why:
            self.refuse(path, str(why))
            return
        full = os.path.join(self.target, *path.split("/"))
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "xb") as file:
            file.write(data)
        self.seen.add(path)
        self.files += 1
        self.total += size


def take_folder(source, target):
    """From a folder on this machine (the Mac job's results). Links are not followed."""
    taker = Taker(target)
    if not os.path.isdir(source) or os.path.islink(source):
        return taker.left_out

    def walk(folder, prefix, depth):
        for entry in sorted(os.scandir(folder), key=lambda entry: entry.name):
            path = prefix + entry.name
            if entry.is_symlink():
                taker.refuse(path, "a symbolic link")
            elif entry.is_dir(follow_symlinks=False):
                if depth == 0 and entry.name in ("png", "logs"):
                    walk(entry.path, path + "/", 1)
                else:
                    taker.refuse(path, "a folder the results do not have")
            elif not entry.is_file(follow_symlinks=False):
                taker.refuse(path, "not a regular file")
            else:
                def read(limit, full=entry.path):
                    descriptor = os.open(full, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
                    with os.fdopen(descriptor, "rb") as file:
                        return file.read(limit)
                taker.offer(path, entry.stat(follow_symlinks=False).st_size, read)

    walk(source, "", 0)
    return taker.left_out


def take_zip(source, target):
    """From the folder the download step wrote: one zip, the artifact as it was stored. It is
    read here, member by member; nothing in it is ever unpacked to a path it names."""
    taker = Taker(target)
    names = sorted(os.listdir(source)) if os.path.isdir(source) and not os.path.islink(source) else []
    archives = [name for name in names
                if os.path.isfile(os.path.join(source, name)) and not os.path.islink(os.path.join(source, name))]
    if len(names) != 1 or len(archives) != 1:
        if names:
            taker.refuse("download", "the download is not one zip file")
        return taker.left_out
    try:
        archive = zipfile.ZipFile(os.path.join(source, archives[0]))
    except (zipfile.BadZipFile, OSError):
        taker.refuse("download", "the download is not a zip file")
        return taker.left_out
    with archive:
        members = archive.infolist()
        if len(members) > MAX_FILES * 2:
            taker.refuse("download", "too many files in the zip")
            return taker.left_out
        for member in members:
            path = member.filename
            # The type of the file, when the zip says one (Unix zips do; others leave it 0).
            kind_of_file = stat.S_IFMT(member.external_attr >> 16)
            parts = path.split("/")
            if path.endswith("/") and path[:-1] in ("png", "logs"):
                continue  # the two folders themselves
            if "\\" in path or path.startswith("/") or "" in parts[:-1] or ".." in parts or "." in parts \
                    or re.match(r"[A-Za-z]:", path):
                taker.refuse(path, "a path that leaves the results or is not plain")
            elif kind_of_file == stat.S_IFLNK:
                taker.refuse(path, "a symbolic link")
            elif path.endswith("/") or kind_of_file not in (0, stat.S_IFREG):
                taker.refuse(path, "not a regular file")
            elif member.flag_bits & 0x1:
                taker.refuse(path, "encrypted")
            else:
                def read(limit, member=member):
                    with archive.open(member) as file:
                        return file.read(limit)
                try:
                    taker.offer(path, member.file_size, read)
                except (zipfile.BadZipFile, OSError, EOFError, ValueError, NotImplementedError, RuntimeError):
                    taker.refuse(path, "it could not be read from the zip")
    return taker.left_out


def gunzip(data):
    try:
        with gzip.GzipFile(fileobj=io.BytesIO(data)) as file:
            out = file.read(MAX_UNPACKED + 1)
    except (OSError, EOFError, ValueError):
        return None
    return out if len(out) <= MAX_UNPACKED else None


def files(root):
    """(full path, path in the results) of every file: the summary first, then by name."""
    found = []
    for folder, dirs, names in os.walk(root):
        dirs[:] = sorted(dirs)
        for name in names:
            full = os.path.join(folder, name)
            found.append((full, os.path.relpath(full, root).replace(os.sep, "/")))
    return sorted(found, key=lambda item: (item[1] != SUMMARY, item[1]))


def as_checked(full, path):
    """(path as checked, bytes as checked): a log unpacked; None for a picture or a log that
    cannot be unpacked."""
    with open(full, "rb") as file:
        data = file.read()
    if kind(path) == "png":
        return path, None
    if kind(path) == "log":
        return path[:-3], gunzip(data)
    return path, data


_FOUND = {}


def findings(path, data):
    """check_public's findings in a file as the check reads it. A large log is read more than
    once by clean() (to leave it out or not, then the check of everything): the same bytes
    under the same path are read once."""
    key = (path, hashlib.sha256(data).digest())
    if key not in _FOUND:
        text = check_public.decode_text(data)
        _FOUND[key] = [] if text is None else check_public.scan_text(path, text)
    return _FOUND[key]


def clean(root, left_out):
    """Redacts, leaves out, notes, writes SHA256SUMS and checks. The number of findings left."""
    redacted = []
    for full, path in files(root):
        checked, data = as_checked(full, path)
        if data is None:
            continue
        done = check_public.redact_bytes(checked, data)
        if done is None or not done[1]:
            continue
        data, counts = done
        with open(full, "wb") as file:
            file.write(gzip.compress(data, mtime=0) if kind(path) == "log" else data)
        for rule in sorted(counts):
            redacted.append((checked, rule, counts[rule]))
            print("::warning::ios-verify: %s: %d %s span%s redacted" % (
                checked, counts[rule], rule, "" if counts[rule] == 1 else "s"))
    for full, path in files(root):
        if path == SUMMARY:
            continue
        if name_rules(path):
            why = "its name is flagged"
        elif kind(path) == "log":
            checked, data = as_checked(full, path)
            rules = None if data is None else sorted(set(rule for _, _, rule in findings(checked, data)))
            if rules == []:
                continue
            why = "it could not be unpacked to be checked" if rules is None else \
                "still flagged after the redaction: " + ", ".join(rules)
        else:
            continue
        os.remove(full)
        left_out.append((shown(path[:-3] if kind(path) == "log" else path), why))
    for shown_as, why in left_out:
        print("::warning::ios-verify: %s is left out: %s" % (shown_as, why))
    if redacted or left_out:
        with open(os.path.join(root, SUMMARY), "a", encoding="utf-8") as file:
            if redacted:
                file.write("\nREDACTED (what check_public.py flags, each replaced by [redacted:<rule>];"
                           " the pictures are only taken apart, see png_only)\n")
                for path, rule, count in redacted:
                    file.write("  %s: %d %s\n" % (path, count, rule))
            if left_out:
                file.write("\nLEFT OUT (what the job log says of them is all there is)\n")
                for shown_as, why in left_out:
                    file.write("  %s: %s\n" % (shown_as, why))
    write_sums(root)
    found = 0
    for full, path in files(root):
        checked, data = as_checked(full, path)
        for line, column, rule in ([] if data is None else findings(checked, data)) + [
                (0, 0, rule) for rule in name_rules(path)]:
            print("::error::ios-verify: %s:%d:%d: %s" % (checked if not name_rules(path) else "a file name", line, column, rule))
            found += 1
    spans = sum(count for _, _, count in redacted)
    print("ios-verify: %d span%s redacted, %d file%s left out, then %d private-looking value%s left" % (
        spans, "" if spans == 1 else "s", len(left_out), "" if len(left_out) == 1 else "s",
        found, "" if found == 1 else "s"))
    return found


def write_sums(root):
    """SHA256SUMS of the pictures that are there, as `shasum -a 256 -c SHA256SUMS` reads it."""
    lines = []
    folder = os.path.join(root, "png")
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        with open(os.path.join(folder, name), "rb") as file:
            lines.append("%s  png/%s\n" % (hashlib.sha256(file.read()).hexdigest(), name))
    with open(os.path.join(root, SUMS), "w", encoding="utf-8") as file:
        file.write("".join(lines))


def no_summary(root):
    with open(os.path.join(root, SUMMARY), "w", encoding="utf-8") as file:
        file.write("RESULT: FAIL\nwhy: no summary came with the results: the Mac job handed over none,"
                   " or it was left out (see LEFT OUT below)\n")


def first_line_says(root, verify_result):
    """Makes sure summary.txt starts with "RESULT: PASS" only when the Mac job succeeded: else
    its first line becomes "RESULT: FAIL" and a line that says why, the rest kept below. A
    summary that starts with neither result gets both lines in front of it."""
    if not re.fullmatch(r"[a-z_]{1,20}", verify_result or ""):
        verify_result = "not given"
    path = os.path.join(root, SUMMARY)
    with open(path, "rb") as file:
        data = file.read()
    first, newline, rest = data.partition(b"\n")
    if first == b"RESULT: PASS" and verify_result != "success":
        data = (b"RESULT: FAIL\nwhy: the Mac job did not succeed (its result: %s), whatever the rest of this"
                b" summary says\n" % verify_result.encode()) + rest
    elif first not in (b"RESULT: PASS", b"RESULT: FAIL"):
        data = b"RESULT: FAIL\nwhy: the summary that came with the results does not start with a result\n\n" + data
    else:
        return
    with open(path, "wb") as file:
        file.write(data)


def redact_short_form(source, target):
    with open(source, encoding="utf-8") as file:
        short = json.load(file)

    def safe(text):
        text, _ = check_public.redact_text("job log", text)
        left = sorted(set(rule for _, _, rule in check_public.scan_text("job log", text)))
        return "[not shown: still flagged: %s]" % ", ".join(left) if left else text

    shown_form = {
        "annotations": [[kind_ if kind_ in ("notice", "warning", "error") else "error", safe(text)]
                        for kind_, text in short.get("annotations", [])],
        "parts": [{"title": safe(part["title"]), "lines": [safe(line) for line in part["lines"]],
                   "shown": part.get("shown"), "tail": bool(part.get("tail"))} for part in short.get("parts", [])],
    }
    with open(target, "w", encoding="utf-8") as file:
        json.dump(shown_form, file)


def show(path):
    """Prints the annotations and the short form `redact_short_form` wrote. Nothing in the short
    form is read as a command to the runner."""
    with open(path, encoding="utf-8") as file:
        short = json.load(file)
    for kind_, text in short["annotations"]:
        print("::%s::%s" % (kind_, text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")))
    stop = uuid.uuid4().hex
    print("::stop-commands::" + stop)
    for part in short["parts"]:
        lines = part["lines"]
        if part["shown"] is not None:
            lines = lines[len(lines) - part["shown"]:] if part["tail"] and part["shown"] else lines[:part["shown"]]
        if part["title"]:
            print("\n" + part["title"])
        for line in lines:
            print(("  " if part["title"] else "") + line)
        if len(lines) < len(part["lines"]) and part["shown"]:
            print("  (%d more lines in summary.txt on the results branch)" % (len(part["lines"]) - len(lines)))
    print("::" + stop + "::")
    sys.stdout.flush()


def main(argv):
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="backslashreplace")
        except Exception:
            pass
    try:
        if argv[:1] == ["show"] and len(argv) == 2:
            show(argv[1])
            return 0
        if (argv[:1] == ["hand-over"] and len(argv) in (3, 5)) or (argv[:1] == ["publish"] and len(argv) in (3, 4)):
            take = take_folder if argv[0] == "hand-over" else take_zip
            left_out = take(argv[1], argv[2])
            if not os.path.isfile(os.path.join(argv[2], SUMMARY)):
                no_summary(argv[2])
            if argv[0] == "publish":
                first_line_says(argv[2], argv[3] if len(argv) == 4 else None)
            found = clean(argv[2], left_out)
            if len(argv) == 5 and os.path.isfile(argv[3]):
                redact_short_form(argv[3], argv[4])
            return 1 if found else 0
        print("usage: ios_verify_results.py hand-over <from> <to> [<short.json> <shown.json>]"
              " | publish <from> <to> [<result of the Mac job>] | show <shown.json>")
        return 2
    except Exception as problem:
        # Its kind only: a message or a traceback can quote what was being read.
        print("::error::ios-verify: the check of the results stopped: %s" % type(problem).__name__)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
