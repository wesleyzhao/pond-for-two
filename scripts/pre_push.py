#!/usr/bin/env python3
"""A git pre-push hook: refuses a push that would publish a private-looking value.

In the public repository every push is published at once, a branch's as much as main's, and
GitHub keeps what was pushed even after a force-push over it. So scripts/check_public.py has to
pass before ANY push, not only before a merge. Install it in every clone of the PUBLIC
repository, and check that it is installed:

    python3 scripts/pre_push.py --install            # again after a change to this file or check_public.py
    python3 scripts/pre_push.py --verify-installed

--install writes ONE self-contained file into the clone's hooks folder (made when missing; it
is shared by all worktrees of the clone): this file with scripts/check_public.py written into
it. So the hook depends on no working tree: moving or deleting one does not switch it off.
--verify-installed fails unless that file is there, executable, the same as what --install would
write now, and finds a made-up value when it runs. Running --install again changes nothing when
nothing changed. scripts/export_public.py installs it in the repository it makes.

Before every push git runs the hook with the remote's name and address and one line per ref on
stdin: <local ref> <local sha> <remote ref> <remote sha>. The hook:

  1. Refuses when the clone could be holding another repository's history: a remote other than
     the one pushed to, a remote-tracking ref under another name, or a remote-tracking ref of
     this remote that the remote does not have (a clone of the private repository whose origin
     was pointed at the public one keeps the private branches that way). Use a fresh clone.
  2. Asks the remote what it has (git ls-remote of the address git gives). Only what it lists,
     and the remote commits on stdin, are taken as already published. When it cannot be asked,
     nothing is: everything the pushed commits reach is read.
  3. Runs every rule of check_public over what the push sends: each new file, decisions.tsv
     INCLUDED (it is published as it is in the public repository), and each new commit's and
     annotated tag's text (author, committer, tagger, message).

A finding is printed as path:line:column: rule (or commit <short id>: rule), never the value,
and the push is refused. So is the push when anything goes wrong in the hook itself. A deleted
branch sends nothing and passes. By hand, on what HEAD would add to a remote:

    python3 scripts/pre_push.py --check origin

Not for the private repository: its decisions.tsv still holds raw values, so it would refuse.
git push --no-verify skips the hook. Do not: what goes out cannot be taken back.
Standard library and git only.
"""

import argparse
import os
import stat
import subprocess
import sys
import tempfile
import types

HERE = os.path.dirname(os.path.realpath(__file__))
HOOK_NAME = "pre-push"
# --install writes check_public.py's source here, so that the installed hook needs no other file.
EMBEDDED_CHECK_PUBLIC = None  # filled in by --install
EMBEDDED_LINE = "EMBEDDED_CHECK_PUBLIC = None  # filled in by --install\n"
# A made-up value the installed hook must find when --verify-installed runs it.
SELF_TEST = "/" + "Users/selftest-person/x\n"


def load_check_public():
    if EMBEDDED_CHECK_PUBLIC is not None:
        module = types.ModuleType("check_public")
        module.__file__ = "<embedded check_public>"
        exec(compile(EMBEDDED_CHECK_PUBLIC, "<embedded check_public>", "exec"), module.__dict__)
        return module
    sys.path.insert(0, HERE)
    import check_public
    return check_public


class Refused(Exception):
    pass


def git(*args, data=None, cwd=None, env=None):
    result = subprocess.run(["git", *args], input=data, capture_output=True, cwd=cwd, env=env)
    if result.returncode != 0:
        raise Refused("git %s failed: %s" % (args[0], result.stderr.decode("utf-8", "replace").strip()))
    return result.stdout


def is_zero(sha):
    return set(sha) <= {"0"}


def exists(sha):
    return subprocess.run(["git", "cat-file", "-e", sha], capture_output=True).returncode == 0


def remote_listing(url):
    """{ref: sha} of what the remote has, or None when it cannot be asked."""
    result = subprocess.run(["git", "ls-remote", "--", url], capture_output=True,
                            env=dict(os.environ, GIT_TERMINAL_PROMPT="0"))
    if result.returncode != 0:
        return None
    listing = {}
    for line in result.stdout.decode("utf-8", "replace").splitlines():
        sha, _, ref = line.partition("\t")
        if ref:
            listing[ref] = sha
    return listing


def foreign_history(remote, listing):
    """Why this clone may hold another repository's history, or None."""
    others = [name for name in git("remote").decode().split() if name != remote]
    if others:
        return ("the clone has another remote (%s); push only from a fresh clone of the public "
                "repository" % ", ".join(others))
    tracking = git("for-each-ref", "--format=%(refname)", "refs/remotes/").decode().split()
    prefix = "refs/remotes/%s/" % remote
    for ref in tracking:
        if not ref.startswith(prefix):
            return "the clone has remote-tracking refs of another remote (%s)" % ref
    if listing is not None:
        for ref in tracking:
            name = ref[len(prefix):]
            if name != "HEAD" and "refs/heads/" + name not in listing:
                return ("%s is not a branch of the remote: this clone holds branches of another "
                        "repository; push only from a fresh clone of the public repository" % ref)
    return None


def new_objects(tips, exclude):
    """[(object id, path or "")] the remote does not have: what a push of `tips` sends."""
    if not tips:
        return []
    out = git("rev-list", "--objects", *tips, "--not", *exclude, "--")
    objects = []
    for line in out.decode("utf-8", "surrogateescape").splitlines():
        sha, _, path = line.partition(" ")
        objects.append((sha, path))
    return objects


def read_objects(shas):
    """{id: (type, bytes)} through one git cat-file --batch."""
    if not shas:
        return {}
    out = git("cat-file", "--batch", data=("\n".join(shas) + "\n").encode())
    found, at = {}, 0
    for sha in shas:
        end = out.index(b"\n", at)
        got, kind, size = out[at:end].decode().split()
        start = end + 1
        found[sha] = (kind, out[start:start + int(size)])
        at = start + int(size) + 1
    return found


def findings(check_public, objects):
    """[line to print] for every finding in the objects a push sends."""
    found = []
    contents = read_objects([sha for sha, _ in objects])
    for sha, path in objects:
        kind, data = contents[sha]
        if kind == "blob":
            text = check_public.decode_text(data)
            if text is None:
                continue  # a picture
            found.extend("%s:%d:%d: %s" % (path, line, column, rule)
                         for line, column, rule in check_public.scan_text(path, text))
        elif kind in ("commit", "tag"):
            # The whole object: author, committer or tagger lines and the message.
            text = data.decode("utf-8", errors="replace")
            found.extend("%s %s: %s" % (kind, sha[:12], rule)
                         for _, _, rule in check_public.scan_text(kind, text))
    return sorted(set(found))


def check(remote, url, updates):
    """updates: [(local ref, local sha, remote ref, remote sha)]. Returns the exit code."""
    check_public = load_check_public()
    listing = remote_listing(url or remote)
    why = foreign_history(remote, listing)
    if why:
        print("pre-push: refused: " + why)
        return 1
    exclude = []
    if listing is None:
        print("pre-push: the remote could not be asked what it has, so everything pushed is read")
    else:
        exclude = [sha for sha in sorted(set(listing.values())) if exists(sha)]
    tips = []
    for _, local_sha, _, remote_sha in updates:
        if is_zero(local_sha):
            continue  # a deletion sends nothing
        tips.append(local_sha)
        if not is_zero(remote_sha) and exists(remote_sha):
            exclude.append(remote_sha)
    objects = new_objects(tips, exclude)
    problems = findings(check_public, objects)
    for line in problems:
        print(line)
    if problems:
        print("pre-push: refused, %d private-looking value%s in what this push would publish "
              "(%d objects read). Fix them in new commits that replace these, not on top of them."
              % (len(problems), "s" if len(problems) != 1 else "", len(objects)))
        return 1
    print("pre-push: clean, %d objects read" % len(objects))
    return 0


def hooks_folder(repo, env=None):
    path = git("rev-parse", "--git-path", "hooks", cwd=repo, env=env).decode().strip()
    return os.path.join(repo, path)


def hook_text():
    """What --install writes: this file with check_public.py's source in it."""
    with open(os.path.join(HERE, "pre_push.py"), encoding="utf-8") as f:
        own = f.read()
    with open(os.path.join(HERE, "check_public.py"), encoding="utf-8") as f:
        check_public = f.read()
    if own.count(EMBEDDED_LINE) != 1:
        raise Refused("scripts/pre_push.py is not the file --install knows how to fill in")
    return own.replace(EMBEDDED_LINE, "EMBEDDED_CHECK_PUBLIC = %r\n" % check_public)


def install(repo=".", env=None):
    """Writes the hook into the clone's hooks folder; returns its path."""
    folder = hooks_folder(repo, env)
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, HOOK_NAME)
    text = hook_text()
    if os.path.islink(path):
        os.remove(path)  # a link into a working tree: replaced by the file
    elif os.path.isfile(path):
        with open(path, encoding="utf-8") as f:
            if f.read() == text and os.access(path, os.X_OK):
                return path
    handle, temporary = tempfile.mkstemp(dir=folder, prefix=".pre-push.")
    with os.fdopen(handle, "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(temporary, 0o755)
    os.replace(temporary, path)
    return path


def verify_installed(repo="."):
    """None when the hook is installed and works, else why not."""
    path = os.path.join(hooks_folder(repo), HOOK_NAME)
    if os.path.islink(path) or not os.path.isfile(path):
        return "there is no installed hook file at %s" % path
    if not os.stat(path).st_mode & stat.S_IXUSR:
        return "%s is not executable, so git would skip it" % path
    with open(path, encoding="utf-8") as f:
        if f.read() != hook_text():
            return "%s is not what --install writes from this tree; run --install again" % path
    result = subprocess.run([path, "--self-test"], capture_output=True, text=True)
    if result.returncode != 0:
        return "the installed hook did not pass its self-test: " + (result.stdout + result.stderr).strip()
    return None


def self_test():
    if EMBEDDED_CHECK_PUBLIC is None:
        print("pre-push: self-test: this is not an installed hook")
        return 1
    check_public = load_check_public()
    if [rule for _, _, rule in check_public.scan_text("self-test", SELF_TEST)] != ["home"]:
        print("pre-push: self-test: the check did not find the made-up value")
        return 1
    print("pre-push: self-test passed")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("remote", nargs="?", help="the remote's name (git passes it)")
    parser.add_argument("url", nargs="?", help="the remote's address (git passes it)")
    parser.add_argument("--check", metavar="REMOTE", help="check what HEAD would add to REMOTE, by hand")
    parser.add_argument("--install", action="store_true", help="install the hook in this clone")
    parser.add_argument("--verify-installed", action="store_true", help="fail unless the hook is installed and works")
    parser.add_argument("--self-test", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    try:
        if args.self_test:
            return self_test()
        if args.install:
            print("pre-push: installed %s" % install())
            return 0
        if args.verify_installed:
            why = verify_installed()
            print("pre-push: " + (why or "installed and working"))
            return 1 if why else 0
        if args.check:
            head = git("rev-parse", "HEAD").decode().strip()
            url = git("remote", "get-url", args.check).decode().strip()
            return check(args.check, url, [("HEAD", head, "", "0" * len(head))])
        if not args.remote:
            parser.error("git passes the remote's name; by hand use --check REMOTE")
        updates = [tuple(line.split()) for line in sys.stdin.read().splitlines() if line.strip()]
        return check(args.remote, args.url, [u for u in updates if len(u) == 4])
    except Exception as error:  # fail closed: a hook that cannot check refuses the push
        print("pre-push: refused, the check could not run: %s: %s" % (type(error).__name__, error))
        return 1


if __name__ == "__main__":
    sys.exit(main())
