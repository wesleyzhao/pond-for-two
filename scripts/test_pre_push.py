"""Tests for scripts/pre_push.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

Each test makes bare repositories as remotes and a clone with the hook installed the way
docs/PUBLIC.md says (pre_push.py --install), then pushes with git itself. Every value below is
made up; one that check_public should find is written from parts at run time (see join), so
that this file does not itself trip the check.
"""

import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
CLEAN = "test@example.invalid"


def join(*parts):
    return "".join(parts)


SECRET = join("Q7W", "3E9R5T1")


class Base(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.work, True)
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        env.update({"GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull, "LC_ALL": "C"})
        self.env = env
        self.remote = self.bare("remote.git")
        self.clone = os.path.join(self.work, "clone")
        # No template: the clone starts without a hooks folder, as an export does.
        self.git(self.work, "init", "-q", "--template=", "--initial-branch=main", self.clone)
        self.git(self.clone, "remote", "add", "origin", self.remote)

    def bare(self, name):
        path = os.path.join(self.work, name)
        self.git(self.work, "init", "-q", "--bare", "--initial-branch=main", path)
        return path

    def git(self, cwd, *args, email=CLEAN, check=True):
        env = dict(self.env, GIT_AUTHOR_NAME="Test", GIT_AUTHOR_EMAIL=email,
                   GIT_COMMITTER_NAME="Test", GIT_COMMITTER_EMAIL=email)
        result = subprocess.run(["git", "-C", cwd, *args], capture_output=True, text=True, env=env)
        if check and result.returncode != 0:
            self.fail("git %s: %s" % (args[0], result.stderr))
        return result

    def tool(self, *args, script=None, cwd=None, stdin=""):
        return subprocess.run([sys.executable, script or os.path.join(HERE, "pre_push.py"), *args],
                              cwd=cwd or self.clone, capture_output=True, text=True, env=self.env, input=stdin)

    def install(self, script=None):
        result = self.tool("--install", script=script)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return self.hook()

    def hook(self):
        return os.path.join(self.clone, ".git", "hooks", "pre-push")

    def commit(self, files, message="a change", email=CLEAN, cwd=None):
        cwd = cwd or self.clone
        for path, content in files.items():
            full = os.path.join(cwd, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "w") as f:
                f.write(content)
        self.git(cwd, "add", "-A")
        self.git(cwd, "commit", "-q", "-m", message, email=email)

    def push(self, *args):
        result = self.git(self.clone, "push", "origin", *args, check=False)
        result.all = result.stdout + result.stderr
        return result

    def pushed(self, branch="main", remote=None):
        return self.git(remote or self.remote, "rev-parse", "--verify", "--quiet", branch, check=False).stdout.strip()


class PushTests(Base):
    def setUp(self):
        Base.setUp(self)
        self.install()

    def test_a_clean_push_goes_through(self):
        self.commit({"README.md": "Pond\n"})
        result = self.push("main")
        self.assertEqual(result.returncode, 0, result.all)
        self.assertIn("pre-push: clean", result.all)
        self.assertTrue(self.pushed())

    def test_a_value_in_any_new_commit_refuses_the_push_even_when_a_later_one_removes_it(self):
        self.commit({"README.md": "Pond\n"})
        self.assertEqual(self.push("main").returncode, 0)
        self.commit({"docs/notes.md": "one\nDEVELOPMENT_TEAM=" + SECRET + "\n"})
        self.commit({"docs/notes.md": "one\n"})
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("docs/notes.md:2:1: team id", result.all)
        self.assertIn("pre-push: refused", result.all)
        self.assertNotIn(SECRET, result.all)
        self.assertEqual(self.pushed(), self.git(self.clone, "rev-parse", "HEAD~2").stdout.strip())

    def test_decisions_tsv_is_checked_too(self):
        self.commit({"decisions.tsv": "ts\tphase\n2026\tx ran in " + join("/Us", "ers/pat/x") + "\n"})
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("decisions.tsv:2:", result.all)

    def test_a_value_after_a_zero_byte_or_in_utf16_is_found(self):
        path = os.path.join(self.clone, "Pond", "Localizable.strings")
        os.makedirs(os.path.dirname(path))
        with open(path, "wb") as f:
            f.write(('"a" = "%s";\n' % join("/Us", "ers/pat/x")).encode("utf-16"))
        with open(os.path.join(self.clone, "notes.dat"), "wb") as f:
            f.write(b"\0\1" + ("DEVELOPMENT_TEAM=" + SECRET).encode())
        self.git(self.clone, "add", "-A")
        self.git(self.clone, "commit", "-q", "-m", "binary")
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Pond/Localizable.strings:1:", result.all)
        self.assertIn("notes.dat:", result.all)

    def test_a_personal_address_or_a_value_in_a_message_refuses_the_push(self):
        personal = join("pat.lee", "@", "mailhost.net")
        self.commit({"README.md": "Pond\n"}, email=personal)
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(": email", result.all)
        self.assertNotIn(personal, result.all)
        self.git(self.clone, "commit", "-q", "--amend", "--reset-author", "--no-edit")
        self.assertEqual(self.push("main").returncode, 0)
        self.commit({"b.md": "x\n"}, message="fixed for " + join("/ho", "me/pat/x"))
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(": home", result.all)

    def test_an_annotated_tag_s_message_is_read(self):
        self.commit({"README.md": "Pond\n"})
        self.assertEqual(self.push("main").returncode, 0)
        self.git(self.clone, "tag", "-a", "v1", "-m", "built on " + join("/Us", "ers/pat/x"))
        result = self.push("v1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("tag ", result.all)
        self.assertIn(": home", result.all)
        self.assertFalse(self.pushed("v1"))

    def test_a_new_branch_sends_only_what_the_remote_has_not_got(self):
        # A value already on the remote (pushed past the hook) is not this push's doing.
        self.commit({"old.md": "DEVELOPMENT_TEAM=" + SECRET + "\n"})
        self.assertEqual(self.git(self.clone, "push", "--no-verify", "origin", "main", check=False).returncode, 0)
        self.git(self.clone, "fetch", "-q", "origin")
        self.git(self.clone, "switch", "-q", "-c", "topic")
        self.commit({"new.md": "fine\n"})
        result = self.push("topic")
        self.assertEqual(result.returncode, 0, result.all)
        self.assertTrue(self.pushed("topic"))

    def test_deleting_a_branch_passes(self):
        self.commit({"README.md": "Pond\n"})
        self.assertEqual(self.push("main", "main:gone").returncode, 0)
        result = self.push("--delete", "gone")
        self.assertEqual(result.returncode, 0, result.all)
        self.assertFalse(self.pushed("gone"))

    def test_a_remote_that_cannot_be_asked_means_everything_is_read(self):
        self.commit({"old.md": "DEVELOPMENT_TEAM=" + SECRET + "\n"})
        self.assertEqual(self.git(self.clone, "push", "--no-verify", "origin", "main", check=False).returncode, 0)
        self.commit({"new.md": "fine\n"})
        head = self.git(self.clone, "rev-parse", "HEAD").stdout.strip()
        line = "refs/heads/main %s refs/heads/main %s\n" % (head, "0" * 40)
        result = self.tool("origin", os.path.join(self.work, "no-such-remote.git"), script=self.hook(), stdin=line)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("could not be asked", result.stdout)
        self.assertIn("old.md:1:1: team id", result.stdout)
        # Asked, the remote says it has the old commit: only the new one is read.
        self.assertEqual(self.tool("origin", self.remote, script=self.hook(), stdin=line).returncode, 0)

    def test_a_hook_that_cannot_check_refuses(self):
        line = "refs/heads/main %s refs/heads/main %s\n" % ("1" * 40, "0" * 40)
        result = self.tool("origin", self.remote, script=self.hook(), stdin=line)
        self.assertEqual(result.returncode, 1)
        self.assertIn("refused, the check could not run", result.stdout)


class ForeignHistoryTests(Base):
    """A clone of the private repository pointed at the public one must not push its history."""

    def setUp(self):
        Base.setUp(self)
        self.private = self.bare("private.git")
        seed = os.path.join(self.work, "seed")
        self.git(self.work, "clone", "-q", self.private, seed)
        self.commit({"decisions.tsv": "ts\n2026\tin " + join("/Us", "ers/pat/x") + "\n"}, cwd=seed)
        self.git(seed, "push", "-q", "origin", "main", "main:old-branch")
        shutil.rmtree(self.clone)
        self.git(self.work, "clone", "-q", self.private, self.clone)
        self.install()
        self.public = self.bare("public.git")
        self.git(self.clone, "remote", "set-url", "origin", self.public)
        self.git(self.clone, "fetch", "-q", "origin")

    def test_stale_branches_of_another_repository_refuse_the_push(self):
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("fresh clone", result.all)
        self.assertFalse(self.pushed(remote=self.public))

    def test_and_without_them_the_private_history_is_read_and_refused(self):
        self.git(self.clone, "fetch", "-q", "--prune", "origin")
        self.assertEqual(self.git(self.clone, "for-each-ref", "refs/remotes").stdout, "")
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("decisions.tsv:2:", result.all)
        self.assertFalse(self.pushed(remote=self.public))

    def test_remote_tracking_refs_are_not_taken_for_what_the_remote_has(self):
        # The public repository has branches of the same names, so the names alone pass; the
        # clone's refs still point at the private commits, which must be read, not skipped.
        seed = os.path.join(self.work, "public-seed")
        self.git(self.work, "clone", "-q", self.public, seed)
        self.commit({"README.md": "public\n"}, cwd=seed)
        self.git(seed, "push", "-q", "origin", "main", "main:old-branch")
        result = self.push("main:refs/heads/other")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("decisions.tsv:2:", result.all)
        self.assertFalse(self.pushed("other", remote=self.public))

    def test_another_remote_refuses_the_push(self):
        self.git(self.clone, "fetch", "-q", "--prune", "origin")
        self.git(self.clone, "remote", "add", "private", self.private)
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("another remote", result.all)


class InstallTests(Base):
    def test_install_makes_the_hooks_folder_and_a_file_not_a_link(self):
        self.assertFalse(os.path.exists(os.path.join(self.clone, ".git", "hooks")))
        hook = self.install()
        self.assertFalse(os.path.islink(hook))
        self.assertTrue(os.stat(hook).st_mode & stat.S_IXUSR)
        result = self.tool("--verify-installed")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("installed and working", result.stdout)

    def test_install_again_changes_nothing_and_replaces_an_old_link(self):
        hook = self.install()
        before = os.stat(hook)
        self.install()
        after = os.stat(hook)
        self.assertEqual((before.st_ino, before.st_mtime_ns), (after.st_ino, after.st_mtime_ns))
        os.remove(hook)
        os.symlink(os.path.join(HERE, "pre_push.py"), hook)
        self.assertNotEqual(self.tool("--verify-installed").returncode, 0)
        self.install()
        self.assertFalse(os.path.islink(hook))
        self.assertEqual(self.tool("--verify-installed").returncode, 0)

    def test_verify_fails_when_missing_not_executable_or_out_of_date(self):
        result = self.tool("--verify-installed")
        self.assertEqual(result.returncode, 1)
        self.assertIn("no installed hook", result.stdout)
        hook = self.install()
        os.chmod(hook, 0o644)
        self.assertIn("not executable", self.tool("--verify-installed").stdout)
        os.chmod(hook, 0o755)
        with open(hook, "a") as f:
            f.write("# changed\n")
        self.assertIn("run --install again", self.tool("--verify-installed").stdout)

    def test_the_installed_hook_keeps_working_when_the_tree_it_came_from_is_gone(self):
        tree = os.path.join(self.work, "tree")
        os.makedirs(tree)
        for name in ("pre_push.py", "check_public.py"):
            shutil.copy(os.path.join(HERE, name), tree)
        self.install(script=os.path.join(tree, "pre_push.py"))
        shutil.rmtree(tree)
        self.commit({"docs/notes.md": "DEVELOPMENT_TEAM=" + SECRET + "\n"})
        result = self.push("main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("docs/notes.md:1:1: team id", result.all)
        self.assertEqual(self.tool("--self-test", script=self.hook()).returncode, 0)

    def test_the_file_itself_is_no_hook(self):
        self.assertEqual(self.tool("--self-test").returncode, 1)


if __name__ == "__main__":
    unittest.main()
