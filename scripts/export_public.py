#!/usr/bin/env python3
"""Exports one commit of this repository as a new repository with a single commit, fit to be public.

    python3 scripts/export_public.py DEST --name "Pond" --email 1+pond@users.noreply.github.com
    python3 scripts/export_public.py DEST --name N --email E --commit origin/main --date 2026-12-20T00:00:00Z

The repository Pond came from could never itself be made public: its history and its old
pull-request refs held private data that its tree no longer did. So this public repository
started from a copy of one commit's tree with history of its own, made here. docs/PUBLIC.md is
the record of how.

What it does, in order:

  1. Reads the commit (--commit, HEAD by default) of the repository (--repo, the one this file is
     in by default). Only the files that commit tracks are exported, read from git's objects:
     never the working directory, never an untracked or ignored file. The source repository is
     only read: no ref, remote, config or index of it is written.
  2. Leaves out what must not be published (see DROP_FOLDERS, DROP_NAMES, DROP_SUFFIXES):
     results, scratch and build folders, the setup helper's notes of one Mac, key, certificate
     and profile files, logs, .env files; then whatever the commit's own .gitignore ignores.
     Each path left out is printed. A submodule or a symbolic link is refused, not left out.
     What is left must have LICENSE at its top (the licence is MIT: a public tree without it
     would be public to read but not free to reuse), or the export is refused.
  3. Writes decisions.tsv through scripts/public_scrub_decisions.py.
  4. Runs every rule of scripts/check_public.py over every exported file, decisions.tsv
     included. One finding and the export fails: the destination is removed (or emptied, when
     it was an empty folder before), and the findings are printed as path:line:column: rule,
     without their values.
  5. Makes a new git repository in DEST on branch main with ONE commit. Its author and committer
     are --name and --email; its date is --date (UTC), or the source commit's date. Its message
     names the source commit by its first 12 characters and nothing else. Before the commit, the
     index is compared with the source tree: every file but decisions.tsv has the source's very
     blob and mode. Every git call there carries the export's identity and no reflog is
     written, so the new repository holds no local user or host name.
  6. Installs scripts/pre_push.py as the new repository's pre-push hook, so that its first
     push is already checked.

There is no default identity: whatever would be guessed (git config, the login) could be a
private address. --email must be a GitHub noreply address; --name must be one of NEUTRAL_NAMES
unless --allow-name is given. No remote is added and nothing is pushed.

The same commit, name, e-mail and date give the same tree and the same commit id, on any machine:
the git that writes DEST reads no system or user configuration, no templates and no hooks.

DEST must not exist, or be an empty folder, and must not be inside the source repository.
Exit code 0 when exported, 1 when the export was refused, 2 for a wrong argument.
Standard library and git only.
"""

import argparse
import datetime
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import check_public  # noqa: E402
import pre_push  # noqa: E402
import public_scrub_decisions  # noqa: E402

DECISIONS = "decisions.tsv"
LICENSE = "LICENSE"

# A path with one of these folders anywhere in it is left out.
DROP_FOLDERS = {
    "results": "a results folder", "ci-results": "a results folder", "scratch": "a scratch folder",
    "scratchpad": "a scratch folder", "build": "a build folder", ".build": "a build folder",
    "DerivedData": "a build folder", "snapshots": "rendered pictures", "node_modules": "installed packages",
    "__pycache__": "compiled Python", "xcuserdata": "one person's Xcode state", ".vercel": "a hosting link",
    ".claude": "an agent's local state",
}
# A file of one of these names, anywhere, is left out.
DROP_NAMES = {
    "SOURCE_COMMIT": "a build's note of its source", ".DS_Store": "a Finder file",
    ".env": "an environment file",
}
# The setup helper's notes of one Mac (.gitignore keeps them out; this keeps out a forced add).
DROP_PATHS = {
    "scripts/setup/status.json", "scripts/setup/config.json", "scripts/setup/setup.log",
    "scripts/setup/HANDOFF.md",
}
DROP_SUFFIXES = {
    ".p8": "a key file", ".p12": "a key file", ".pem": "a key file", ".key": "a key file",
    ".cer": "a certificate", ".mobileprovision": "a provisioning profile", ".ipa": "a build product",
    ".xcresult": "a test result bundle", ".dSYM.zip": "a build product", ".log": "a log",
}

GITHUB_NOREPLY = re.compile(r"(?:\d+\+)?[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?@users\.noreply\.github\.com")
# The names the one commit may carry without --allow-name: no person's.
NEUTRAL_NAMES = {"Pond", "Pond contributors"}


class Refused(Exception):
    """The export cannot go on; the message says why and names no private value."""


def why_dropped(path):
    """Why this path is left out of the export, or None to keep it."""
    parts = path.split("/")
    for part in parts[:-1]:
        if part in DROP_FOLDERS:
            return DROP_FOLDERS[part]
        if part.endswith(".xcresult"):
            return DROP_SUFFIXES[".xcresult"]
    name = parts[-1]
    if path in DROP_PATHS:
        return "the setup helper's notes of one Mac"
    if name in DROP_NAMES:
        return DROP_NAMES[name]
    if name.startswith(".env.") and name != ".env.example":
        return DROP_NAMES[".env"]
    for suffix, why in DROP_SUFFIXES.items():
        if name.endswith(suffix):
            return why
    return None


def clean_env(extra=None):
    """The environment for git: no GIT_* from the caller, no system or user configuration."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update({"GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull, "GIT_NO_REPLACE_OBJECTS": "1",
                "GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C", "TZ": "UTC"})
    env.update(extra or {})
    return env


def git(cwd, *args, data=None, env=None):
    result = subprocess.run(["git", "-C", cwd, *args], input=data, capture_output=True, env=env or clean_env())
    if result.returncode != 0:
        raise Refused(f"git {args[0]} failed: {result.stderr.decode('utf-8', 'replace').strip()}")
    return result.stdout


def resolve(repo, commit):
    """(full id, object format, top folder or None) of a commit of the source repository."""
    try:
        sha = git(repo, "rev-parse", "--verify", "--quiet", "--end-of-options", commit + "^{commit}").decode().strip()
    except Refused:
        raise Refused(f"{commit!r} is not a commit of {repo}")
    fmt = git(repo, "rev-parse", "--show-object-format").decode().strip() or "sha1"
    try:
        top = git(repo, "rev-parse", "--show-toplevel").decode().strip() or None
    except Refused:
        top = None  # a bare repository
    common = os.path.abspath(os.path.join(repo, git(repo, "rev-parse", "--git-common-dir").decode().strip()))
    return sha, fmt, top, common


def list_tree(repo, sha):
    """[(mode, kind, blob id, path)] of every entry of the commit's tree."""
    out = git(repo, "ls-tree", "-r", "-z", "--full-tree", sha)
    entries = []
    for record in out.split(b"\0"):
        if not record:
            continue
        meta, path = record.split(b"\t", 1)
        mode, kind, blob = meta.decode().split()
        entries.append((mode, kind, blob, path.decode("utf-8", "surrogateescape")))
    return entries


def read_blobs(repo, blobs):
    """{blob id: bytes}, through one git cat-file --batch."""
    if not blobs:
        return {}
    ids = sorted(set(blobs))
    out = git(repo, "cat-file", "--batch", data=("\n".join(ids) + "\n").encode())
    contents, at = {}, 0
    for blob in ids:
        header_end = out.index(b"\n", at)
        got, kind, size = out[at:header_end].decode().split()
        if got != blob or kind != "blob":
            raise Refused(f"git cat-file gave {kind} {got} for {blob}")
        start = header_end + 1
        contents[blob] = out[start:start + int(size)]
        at = start + int(size) + 1
    return contents


def check_identity(name, email, allow_name=False):
    if not name.strip() or any(c in name for c in "<>\n\r\0") or check_public.scan_text("name", name):
        raise Refused("--name must be a plain neutral name: no <, >, line break, nor anything check_public flags")
    if name not in NEUTRAL_NAMES and not allow_name:
        raise Refused("--name is not one of %s; pass --allow-name to use another on purpose"
                      % ", ".join(sorted(NEUTRAL_NAMES)))
    if not GITHUB_NOREPLY.fullmatch(email):
        raise Refused("--email must be a GitHub noreply address (<id>+<name>@users.noreply.github.com)")


def parse_date(text):
    """A git date "@<seconds> +0000" from ISO 8601 with a zone (2026-12-20T00:00:00Z) or @<seconds>."""
    if re.fullmatch(r"@\d+", text):
        return f"@{int(text[1:])} +0000"
    try:
        when = datetime.datetime.fromisoformat(text)
    except ValueError:
        raise Refused(f"--date {text!r} is neither ISO 8601 nor @<seconds>")
    if when.tzinfo is None:
        raise Refused("--date needs its time zone (Z or +hh:mm): without one the same date gives other commits")
    seconds = int(when.timestamp())
    if seconds < 0:
        raise Refused("--date is before 1970, which a git commit cannot carry")
    return f"@{seconds} +0000"


def is_inside(path, folder):
    path, folder = os.path.realpath(path), os.path.realpath(folder)
    return path == folder or path.startswith(folder.rstrip(os.sep) + os.sep)


def prepare_destination(dest, source_folders):
    """Makes sure DEST may be written; returns True when this run created it."""
    for folder in source_folders:
        if folder and is_inside(dest, folder):
            raise Refused("the destination is inside the source repository")
    if os.path.lexists(dest):
        if not os.path.isdir(dest) or os.path.islink(dest):
            raise Refused("the destination exists and is not a folder")
        if os.listdir(dest):
            raise Refused("the destination exists and is not empty")
        return False
    os.makedirs(dest)
    return True


def undo(dest, created):
    """Removes what a failed run wrote: DEST itself when this run made it, else its content."""
    if created:
        shutil.rmtree(dest, ignore_errors=True)
        return
    for name in os.listdir(dest):
        full = os.path.join(dest, name)
        if os.path.isdir(full) and not os.path.islink(full):
            shutil.rmtree(full, ignore_errors=True)
        else:
            os.remove(full)


def files_on_disk(dest):
    found = []
    for folder, dirs, names in os.walk(dest):
        if folder == dest:
            dirs[:] = [d for d in dirs if d != ".git"]
        for name in names:
            found.append(os.path.relpath(os.path.join(folder, name), dest).replace(os.sep, "/"))
    return sorted(found)


def export(repo, commit, dest, name, email, date=None, out=print, allow_name=False):
    """Does the export; returns a dict that describes it. Raises Refused, after cleaning up DEST."""
    check_identity(name, email, allow_name)
    sha, fmt, top, common = resolve(repo, commit)
    short = sha[:12]
    when = parse_date(date) if date else "@" + git(repo, "log", "-1", "--format=%ct", sha).decode().strip() + " +0000"

    entries = list_tree(repo, sha)
    for mode, kind, _, path in entries:
        if kind == "commit":
            raise Refused(f"{path} is a submodule; a submodule cannot be exported")
        if mode == "120000":
            raise Refused(f"{path} is a symbolic link; a link cannot be checked, so it is not exported")
    dropped = [(path, why_dropped(path)) for _, _, _, path in entries if why_dropped(path)]
    kept = [e for e in entries if not why_dropped(e[3])]

    created = prepare_destination(dest, [top, common])
    try:
        blobs = read_blobs(repo, [blob for _, _, blob, _ in kept])
        decisions_rows_changed = None
        for mode, _, blob, path in kept:
            data = blobs[blob]
            if path == DECISIONS:
                text = data.decode("utf-8")
                scrubbed = public_scrub_decisions.scrub(text)
                decisions_rows_changed = sum(1 for a, b in zip(text.splitlines(), scrubbed.splitlines()) if a != b)
                data = scrubbed.encode("utf-8")
            full = os.path.join(dest, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "wb") as f:
                f.write(data)
            os.chmod(full, 0o755 if mode == "100755" else 0o644)

        # Every git call here carries the export's identity, so nothing it writes (a reflog
        # entry, say) can take the local user's name or host; and no reflog is written at all.
        env = clean_env({"GIT_AUTHOR_NAME": name, "GIT_AUTHOR_EMAIL": email, "GIT_AUTHOR_DATE": when,
                         "GIT_COMMITTER_NAME": name, "GIT_COMMITTER_EMAIL": email, "GIT_COMMITTER_DATE": when})
        options = ["-c", "core.logAllRefUpdates=false", "-c", "core.autocrlf=false", "-c", "core.safecrlf=false", "-c", "core.fileMode=true",
                   "-c", "core.hooksPath=" + os.devnull, "-c", "commit.gpgSign=false",
                   "-c", "core.excludesFile=" + os.devnull]
        git(dest, *options, "init", "-q", "--template=", "--object-format=" + fmt, "--initial-branch=main", ".", env=env)

        # Whatever the exported .gitignore ignores was tracked by force: left out as well.
        paths = [e[3] for e in kept]
        ignored_out = subprocess.run(["git", "-C", dest, *options, "check-ignore", "--no-index", "-z", "--stdin"],
                                     input=("\0".join(paths) + "\0").encode(), capture_output=True, env=env)
        if ignored_out.returncode not in (0, 1):
            raise Refused("git check-ignore failed: " + ignored_out.stderr.decode("utf-8", "replace").strip())
        ignored = {p for p in ignored_out.stdout.decode("utf-8", "surrogateescape").split("\0") if p}
        for path in sorted(ignored):
            os.remove(os.path.join(dest, path))
            dropped.append((path, "ignored by the commit's own .gitignore"))
        kept = [e for e in kept if e[3] not in ignored]
        expected = {path: (mode, blob) for mode, _, blob, path in kept}
        # After every drop, the ignored ones included: a .gitignore can ignore the licence too.
        if expected.get(LICENSE, ("",))[0] not in ("100644", "100755"):
            raise Refused(f"the export has no {LICENSE} file at its top; a public tree needs its licence")

        if files_on_disk(dest) != sorted(expected):
            raise Refused("the files written are not the files of the commit")

        # check_public over every file, decisions.tsv included.
        findings = []
        for path in sorted(expected):
            text = check_public.read_text(os.path.join(dest, path))
            if text is not None:
                findings.extend((path, line, column, rule) for line, column, rule in check_public.scan_text(path, text))
        if findings:
            for path, line, column, rule in findings:
                out(f"{path}:{line}:{column}: {rule}")
            raise Refused(f"{len(findings)} private-looking value{'s' if len(findings) != 1 else ''} "
                          f"in the exported tree; nothing was exported")

        git(dest, *options, "add", "-A", "--", ".", env=env)
        staged = {}
        for record in git(dest, "ls-files", "-s", "-z", env=env).split(b"\0"):
            if record:
                meta, path = record.split(b"\t", 1)
                mode, blob, _ = meta.decode().split()
                staged[path.decode("utf-8", "surrogateescape")] = (mode, blob)
        if DECISIONS in expected:
            expected[DECISIONS] = (expected[DECISIONS][0], git(
                dest, "hash-object", "--", DECISIONS, env=env).decode().strip())
        if staged != expected:
            differ = sorted(set(staged) ^ set(expected) | {p for p in staged if staged.get(p) != expected.get(p)})
            raise Refused("the new index is not the source tree: " + ", ".join(differ[:10]))

        tree = git(dest, "write-tree", env=env).decode().strip()
        message = f"Public export of commit {short}\n"
        new_commit = git(dest, *options, "commit-tree", tree, data=message.encode(), env=env).decode().strip()
        git(dest, *options, "update-ref", "refs/heads/main", new_commit, env=env)
        git(dest, *options, "symbolic-ref", "HEAD", "refs/heads/main", env=env)
        # The first push from here is already guarded (docs/PUBLIC.md).
        hook = pre_push.install(dest, env=env)
    except BaseException:
        undo(dest, created)
        raise
    return {"source": short, "files": len(expected), "dropped": sorted(dropped), "tree": tree,
            "commit": new_commit, "decisions_rows_changed": decisions_rows_changed, "hook": hook}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("dest", help="a folder that does not exist yet, or is empty")
    parser.add_argument("--name", required=True, help="the author and committer of the one commit")
    parser.add_argument("--email", required=True, help="their address: a GitHub noreply one (<id>+<name>@users.noreply.github.com)")
    parser.add_argument("--allow-name", action="store_true", help="take a --name that is not one of NEUTRAL_NAMES")
    parser.add_argument("--commit", default="HEAD", help="the commit to export (default HEAD)")
    parser.add_argument("--date", help="the commit's date, ISO 8601 with a zone or @<seconds> (default: the source commit's)")
    parser.add_argument("--repo", default=os.path.join(HERE, ".."), help="the source repository (default: this one)")
    args = parser.parse_args(argv)
    try:
        result = export(os.path.abspath(args.repo), args.commit, os.path.abspath(args.dest),
                        args.name, args.email, args.date, allow_name=args.allow_name)
    except Refused as refusal:
        print(f"export: refused: {refusal}")
        return 1
    for path, why in result["dropped"]:
        print(f"left out: {path} ({why})")
    if result["decisions_rows_changed"] is not None:
        print(f"{DECISIONS}: filtered, {result['decisions_rows_changed']} rows changed")
    print(f"export: {result['files']} files from {result['source']}, {len(result['dropped'])} left out, "
          f"tree {result['tree']}, commit {result['commit']} on main")
    print(f"pre-push hook installed: {result['hook']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
