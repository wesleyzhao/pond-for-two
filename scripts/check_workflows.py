#!/usr/bin/env python3
"""Checks that no GitHub Actions workflow in this repository can run, or run long, by itself.

    python3 scripts/check_workflows.py              # this repository
    python3 scripts/check_workflows.py --root DIR   # another tree

The repository is public, so GitHub's standard runners cost nothing; but a Mac minute is still
the scarcest thing it uses (a few at a time per account), and in a public repository a workflow
that ran on a pull request would run a stranger's code. So every file in .github/workflows (*.yml and *.yaml, the files GitHub reads) has to keep these
rules, and scripts/test_check_workflows.py, which scripts/check.sh runs, fails when one does not:

  1. The only trigger is workflow_dispatch: a run starts when a person starts it. No push,
     pull_request, pull_request_target, schedule, workflow_run or anything else, and not an
     "on:" with nothing in it.
  2. There is a top-level concurrency with a group and "cancel-in-progress: true".
  3. Every job says what it runs on, and that is ubuntu-latest or a standard macOS runner
     (macos-latest or macos-<number>). No larger runner, no self-hosted one, no label made by an
     expression, no job that calls another workflow.
  4. Every job has timeout-minutes, a plain number: at most 30 on macOS, at most 15 otherwise.
     One job may go past 30 on macOS, by the number written for it in LONGER_MACOS_LIMITS
     below: the job verify of .github/workflows/ios-verify.yml (that exact path), 45, because
     drawing every screen takes longer than the rest.
  5. A macOS job has no strategy: a matrix would multiply the Mac minutes.
  6. No stored key is read, unless the file is named in MAY_READ_STORED_KEYS below. That list
     holds one file, testflight.yml, which signs the app and sends it to TestFlight with the
     team's App Store Connect key; every other file is refused. What is looked for is the word
     "secrets" by itself, in small or capital letters, anywhere in the file: secrets.NAME,
     secrets['NAME'], toJSON(secrets) and "secrets: inherit" all have it, and GitHub reads
     SECRETS.NAME as the same thing.
  7. No "run:" block contains "${{". What a person typed (inputs, github.event) must reach the
     shell as an environment variable, set under "env:", never as text pasted into the script.
     The rule is kept simple by allowing no expression at all there.

Workflow files are read by a small reader of the YAML this repository's workflows are written
in, not by a YAML library: the check has to give the same answer on every machine, and none is
installed for it. It reads block mappings and sequences, quoted and plain values, [a, b] lists
and "|" and ">" blocks. Anything else (anchors, tags, { } mappings, values that go on over
several lines, tabs) is reported as a problem and not guessed at, so a file this cannot read
does not pass.

Each problem is printed as file:line: message or file: message, and the exit code is 1 when
there is one. A tree without .github/workflows has nothing to check and passes.
Standard library only.
"""

import argparse
import os
import re
import sys

WORKFLOWS = ".github/workflows"

# Workflow files that may read a stored key, by file name. Only testflight.yml: it needs the four
# App Store Connect secrets to sign and upload (README, "Sending a build to TestFlight from
# GitHub's Macs"). ios-verify.yml and any new file read none. The token a job gets by itself is
# read as github.token, which is not a stored key.
MAY_READ_STORED_KEYS = frozenset({"testflight.yml"})

MACOS = re.compile(r"macos-(latest|[0-9]+)\Z")
MACOS_LIMIT = 30
# macOS jobs that may run longer than MACOS_LIMIT, by (path of the file from the top of the
# repository, name of the job), and how long at most. Only the one job of ios-verify.yml: its snapshot step needs room for a suite twice the size of the one
# of December 2026 (about 150 pictures at 3.5 s each, 9 minutes), and the steps before and after
# it keep their own limits (the workflow's top says how they add up to 45). Still bounded: a run
# that hangs costs at most 45 Mac minutes.
LONGER_MACOS_LIMITS = {(".github/workflows/ios-verify.yml", "verify"): 45}
OTHER_LIMIT = 15
STARTS_BY_ITSELF = ("pull_request", "pull_request_target", "push", "schedule", "workflow_run")
# The word by itself. Every way to read a stored key has it: secrets.NAME, secrets['NAME'], the
# whole set as toJSON(secrets), and "secrets: inherit". GitHub does not tell SECRETS from secrets.
STORED_KEY = re.compile(r"\bsecrets\b", re.IGNORECASE)

KEY = re.compile(r"""(?P<key>"[^"]*"|'[^']*'|[A-Za-z0-9_][A-Za-z0-9_.\-/ ]*?)\s*:(?:\s+(?P<rest>.*))?\Z""")
BLOCK = re.compile(r"[|>][+-]?\Z")


class Unreadable(Exception):
    """The file uses YAML this reader does not read."""

    def __init__(self, number, message):
        Exception.__init__(self, "line %d: %s" % (number, message))


def _without_comment(text):
    """`text` up to a comment that starts outside quotes, without the space before it."""
    quote = ""
    for index, character in enumerate(text):
        if quote:
            if character == quote:
                quote = ""
        elif character in "'\"":
            quote = character
        elif character == "#" and (index == 0 or text[index - 1] in " \t"):
            return text[:index].rstrip()
    return text.rstrip()


def _scalar(text, number):
    if not text:
        return None
    if text[0] in "'\"":
        # No quote inside the quotes and no backslash in double quotes: those have rules of
        # their own, which are not followed here.
        if len(text) < 2 or text[-1] != text[0] or text[0] in text[1:-1] or (text[0] == '"' and "\\" in text):
            raise Unreadable(number, "a quoted value this reader does not read: %s" % text)
        return text[1:-1]
    if text[0] in "&*!|>%@`{}[],?":
        raise Unreadable(number, "a value this reader does not read: %s" % text)
    if text in ("true", "True", "TRUE"):
        return True
    if text in ("false", "False", "FALSE"):
        return False
    if text in ("null", "Null", "NULL", "~"):
        return None
    if re.match(r"-?[0-9]+\Z", text):
        return int(text)
    return text


def _inline(text, number):
    """A value written on the line of its key: a scalar, or a list in [ ]."""
    text = _without_comment(text.strip())
    if text == "{}":
        return {}
    if text.startswith("["):
        if not text.endswith("]"):
            raise Unreadable(number, "a list in [ ] that does not end on its line")
        inside = text[1:-1].strip()
        if not inside:
            return []
        items, current, quote = [], "", ""
        for character in inside:
            if quote:
                quote = "" if character == quote else quote
            elif character in "'\"":
                quote = character
            elif character == ",":
                items.append(current)
                current = ""
                continue
            current += character
        items.append(current)
        return [_scalar(item.strip(), number) for item in items]
    return _scalar(text, number)


class _Reader:
    def __init__(self, text):
        self.lines = []  # (number, indent, text), without blank lines and comment lines
        self.raw = text.split("\n")
        for number, line in enumerate(self.raw, 1):
            line = line.rstrip("\r")
            body = line.lstrip(" ")
            if body.startswith("\t"):
                raise Unreadable(number, "a tab at the start of the line")
            self.lines.append((number, len(line) - len(body), body.rstrip()))
        self.at = 0

    def _skip(self):
        while self.at < len(self.lines):
            text = self.lines[self.at][2]
            if text and not text.startswith("#"):
                return True
            self.at += 1
        return False

    def document(self):
        if not self._skip():
            return None
        value = self._block(self.lines[self.at][1])
        if self._skip():
            number = self.lines[self.at][0]
            raise Unreadable(number, "this line is indented less than the lines above it")
        return value

    def _block(self, indent):
        text = self.lines[self.at][2]
        if text == "-" or text.startswith("- "):
            return self._sequence(indent)
        return self._mapping(indent)

    def _mapping(self, indent):
        found = {}
        while self._skip():
            number, at, text = self.lines[self.at]
            if at < indent:
                break
            if at > indent:
                raise Unreadable(number, "the indentation of this line fits none of the keys above it")
            if text.startswith("---") or text.startswith("..."):
                raise Unreadable(number, "more than one document in a file")
            entry = KEY.match(text)
            if not entry or text == "-" or text.startswith("- "):
                raise Unreadable(number, "expected \"key: value\", found: %s" % text)
            key = entry.group("key")
            if key[0] in "'\"":
                key = key[1:-1]
            if key in found:
                raise Unreadable(number, "the key \"%s\" is there twice" % key)
            self.at += 1
            found[key] = self._value(indent, (entry.group("rest") or "").strip(), number)
        return found

    def _value(self, indent, rest, number):
        """The value of a key at `indent` whose line goes on with `rest`."""
        if BLOCK.match(_without_comment(rest)):
            return self._text(indent, folded=rest.startswith(">"))
        if _without_comment(rest):
            value = _inline(rest, number)
            if self._skip() and self.lines[self.at][1] > indent:
                raise Unreadable(self.lines[self.at][0], "a value that goes on over several lines")
            return value
        if not self._skip():
            return None
        _, at, text = self.lines[self.at]
        if at > indent:
            return self._block(at)
        # A list may start under its key without being indented.
        if at == indent and (text == "-" or text.startswith("- ")):
            return self._sequence(at)
        return None

    def _sequence(self, indent):
        found = []
        while self._skip():
            number, at, text = self.lines[self.at]
            if at < indent or (at == indent and not (text == "-" or text.startswith("- "))):
                break
            if at > indent:
                raise Unreadable(number, "this line is indented more than the list item above it")
            rest = text[1:]
            inner = indent + 1 + (len(rest) - len(rest.lstrip(" ")))
            rest = rest.strip()
            if rest == "-" or rest.startswith("- "):
                raise Unreadable(number, "a list directly inside a list")
            if not _without_comment(rest):
                self.at += 1
                if self._skip() and self.lines[self.at][1] > indent:
                    found.append(self._block(self.lines[self.at][1]))
                else:
                    found.append(None)
            elif KEY.match(rest) and rest[0] not in "[{":
                # "- key: value": a mapping whose first key stands where the item's text starts.
                self.lines[self.at] = (number, inner, rest)
                found.append(self._mapping(inner))
            else:
                self.at += 1
                found.append(_inline(rest, number))
                if self._skip() and self.lines[self.at][1] > indent:
                    raise Unreadable(self.lines[self.at][0], "a value that goes on over several lines")
        return found

    def _text(self, indent, folded):
        """A "|" or ">" block: the lines under the key that are indented more than it."""
        kept = []
        while self.at < len(self.lines):
            number, at, text = self.lines[self.at]
            if text and at <= indent:
                break
            kept.append(self.raw[number - 1].rstrip("\r"))
            self.at += 1
        while kept and not kept[-1].strip():
            kept.pop()
        margin = min([len(line) - len(line.lstrip(" ")) for line in kept if line.strip()] or [0])
        kept = [line[margin:] for line in kept]
        return (" " if folded else "\n").join(kept) + ("\n" if kept else "")


def read(text):
    """The workflow as dictionaries, lists and values. Raises Unreadable."""
    return _Reader(text).document()


def _line_of(text, pattern, first=1, last=None):
    """The number of the first line from `first` to `last` that has `pattern`, or 0."""
    for number, line in enumerate(text.split("\n"), 1):
        if number >= first and (last is None or number <= last) and re.search(pattern, line):
            return number
    return 0


def _on_block(text):
    """(first line, last line) of the top-level "on:" and what is under it, or (0, 0)."""
    first = _line_of(text, r"^[\"']?on[\"']?\s*:")
    if not first:
        return 0, 0
    lines = text.split("\n")
    last = first
    for number in range(first + 1, len(lines) + 1):
        line = lines[number - 1]
        if line.strip() and not line.startswith((" ", "#", "-")):
            break
        last = number
    return first, last


def problems(name, text):
    """What is wrong with one workflow file, as a list of messages. `name` is its file name."""
    try:
        workflow = read(text)
    except Unreadable as problem:
        return ["%s: %s" % (name, problem)]
    if not isinstance(workflow, dict):
        return ["%s: this is not a workflow: it has no keys" % name]
    found = []

    def say(message, pattern=None, between=(1, None)):
        number = _line_of(text, pattern, between[0], between[1]) if pattern else 0
        found.append("%s:%d: %s" % (name, number, message) if number else "%s: %s" % (name, message))

    # 1. Only a person starts a run. A YAML library reads the key "on" as the value true; this
    # reader keeps it as it is written.
    on = workflow.get("on")
    if isinstance(on, str):
        triggers = [on]
    elif isinstance(on, list):
        triggers = [str(trigger) for trigger in on]
    elif isinstance(on, dict):
        triggers = list(on)
    else:
        triggers = None
        say("there is no \"on:\" that says what starts a run")
    # A trigger is looked for where it is written, under "on:": the same word in a script
    # further down (git push) is not it.
    block = _on_block(text)
    for trigger in triggers or []:
        written = r"(?<![A-Za-z0-9_-])%s(?![A-Za-z0-9_-])" % re.escape(trigger)
        if trigger in STARTS_BY_ITSELF:
            say("the trigger %s starts a run without a person. Only workflow_dispatch is allowed" % trigger, written, block)
        elif trigger != "workflow_dispatch":
            say("the trigger %s is not allowed. Only workflow_dispatch is" % trigger, written, block)
    # Also when "on:" is there with nothing in it ({} or []): such a file starts nothing, and
    # is not what it looks like.
    if triggers is not None and "workflow_dispatch" not in triggers:
        say("workflow_dispatch is not among the triggers", r"^[\"']?on[\"']?\s*:")

    # 2. A newer run stops the older one.
    concurrency = workflow.get("concurrency")
    if not isinstance(concurrency, dict) or not concurrency.get("group"):
        say("there is no top-level concurrency with a group", r"^concurrency\s*:")
    elif concurrency.get("cancel-in-progress") is not True:
        say("the top-level concurrency does not say \"cancel-in-progress: true\"", r"^concurrency\s*:")

    jobs = workflow.get("jobs")
    if not isinstance(jobs, dict) or not jobs:
        say("there are no jobs")
        jobs = {}
    for job_name, job in jobs.items():
        where = r"^\s+%s\s*:" % re.escape(job_name)
        if not isinstance(job, dict):
            say("the job %s is empty" % job_name, where)
            continue
        # 3. What it runs on.
        runner = job.get("runs-on")
        if "uses" in job:
            say("the job %s calls another workflow, so what it runs on cannot be seen here" % job_name, where)
        mac = isinstance(runner, str) and bool(MACOS.match(runner))
        if not isinstance(runner, str):
            say("the job %s does not name one runner in runs-on. Allowed: ubuntu-latest, macos-latest, macos-<number>"
                % job_name, where)
        elif runner != "ubuntu-latest" and not mac:
            say("the job %s runs on %s. Allowed: ubuntu-latest, macos-latest, macos-<number>" % (job_name, runner),
                r"runs-on\s*:.*%s" % re.escape(runner))
        # 4. How long it may run.
        limit = LONGER_MACOS_LIMITS.get((name, job_name), MACOS_LIMIT) if mac else OTHER_LIMIT
        minutes = job.get("timeout-minutes")
        if isinstance(minutes, bool) or not isinstance(minutes, int):
            say("the job %s has no timeout-minutes that is a plain number" % job_name, where)
        elif minutes > limit or minutes < 1:
            say("the job %s may run %d minutes. The limit is %d on %s" % (
                job_name, minutes, limit, "macOS" if mac else "a runner that is not macOS"), where)
        # 5. One Mac job is one Mac.
        if mac and "strategy" in job:
            say("the macOS job %s has a strategy. A matrix multiplies what a run costs" % job_name, where)
        # 7. Nothing is pasted into a script.
        steps = job.get("steps")
        if not isinstance(steps, list):
            if "uses" not in job:
                say("the job %s has no steps" % job_name, where)
            continue
        for index, step in enumerate(steps, 1):
            if not isinstance(step, dict):
                say("step %d of the job %s is not a step" % (index, job_name), where)
                continue
            script = step.get("run")
            if isinstance(script, str) and "${{" in script:
                say("the run block of step %d (%s) of the job %s contains \"${{\". Put the value under env: "
                    "and read it in the script as \"$NAME\"" % (index, step.get("name", "no name"), job_name), where)

    # 6. No stored key. The whole text counts, comments too: a rule that reads less is easier
    # to get around than to keep.
    if os.path.basename(name) not in MAY_READ_STORED_KEYS:
        for number, line in enumerate(text.split("\n"), 1):
            if STORED_KEY.search(line):
                found.append("%s:%d: a stored key is read (\"secrets\"). No workflow here may, unless it is "
                             "named in MAY_READ_STORED_KEYS in scripts/check_workflows.py" % (name, number))
    return found


def workflow_files(root):
    """The files GitHub reads as workflows: *.yml and *.yaml directly in .github/workflows."""
    folder = os.path.join(root, WORKFLOWS)
    if not os.path.isdir(folder):
        return []
    return sorted(
        os.path.join(folder, name) for name in os.listdir(folder)
        if name.endswith((".yml", ".yaml")) and os.path.isfile(os.path.join(folder, name))
    )


def check(root):
    """(number of files, problems) for the tree at `root`."""
    files = workflow_files(root)
    found = []
    for path in files:
        with open(path, encoding="utf-8") as file:
            text = file.read()
        found += problems(os.path.relpath(path, root).replace(os.sep, "/"), text)
    return len(files), found


def main(arguments=None):
    parser = argparse.ArgumentParser(description="Checks that no workflow can run, or run long, by itself.")
    parser.add_argument("--root", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    options = parser.parse_args(arguments)
    count, found = check(options.root)
    for problem in found:
        print(problem)
    files = "1 file" if count == 1 else "%d files" % count
    if found:
        print("workflows: %s checked, %d problem%s" % (files, len(found), "" if len(found) == 1 else "s"))
        return 1
    print("workflows: %s checked, no problems" % files)
    return 0


if __name__ == "__main__":
    sys.exit(main())
