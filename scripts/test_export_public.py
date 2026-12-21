"""Tests for scripts/export_public.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

Each test makes a small source repository of its own and exports one of its commits into a
temporary folder. Every value below is made up; one that check_public should find is written
from parts at run time (see join), so that this file does not itself trip the check.
"""

import contextlib
import io
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from unittest import mock

import export_public as tool
import pre_push

NAME = "Pond"
EMAIL = "1+pond@users.noreply.github.com"
DATE = "2026-12-20T00:00:00Z"
HEADER = "ts\tphase\tdecision\twhy\tevidence\tresult\n"


def join(*parts):
    return "".join(parts)


def git(folder, *args):
    env = tool.clean_env({"GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
                          "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid"})
    result = subprocess.run(["git", "-C", folder, *args], capture_output=True, env=env, check=True)
    return result.stdout.decode().strip()


class ExportTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.work, True)
        self.source = os.path.join(self.work, "source")
        self.dest = os.path.join(self.work, "out", "public")
        os.makedirs(self.source)
        git(self.source, "init", "-q", "--template=", "--initial-branch=main", ".")

    def write(self, files, folder=None):
        for path, content in files.items():
            full = os.path.join(folder or self.source, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "wb") as f:
                f.write(content if isinstance(content, bytes) else content.encode("utf-8"))

    def commit(self, files, force=()):
        if not os.path.exists(os.path.join(self.source, "LICENSE")):
            files = {"LICENSE": "MIT License\n", **files}
        self.write(files)
        git(self.source, "add", "-A")
        for path in force:
            git(self.source, "add", "-f", "--", path)
        git(self.source, "commit", "-q", "--no-verify", "-m", "a commit")
        return git(self.source, "rev-parse", "HEAD")

    def export(self, *extra, dest=None, email=EMAIL, name=NAME, date=DATE):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = tool.main([dest or self.dest, "--repo", self.source, "--name", name, "--email", email,
                              "--date", date, *extra])
        return code, output.getvalue()

    def exported(self):
        return sorted(git(self.dest, "ls-files").splitlines())

    def base(self):
        private_home = join("/Us", "ers/pat/projects")
        # Ignored by the commit's own .gitignore, but tracked by force.
        self.write({"SOURCE_COMMIT": "abc\n", "docs/draft.tmp": "x\n"})
        return self.commit({
            ".gitignore": "build/\n/SOURCE_COMMIT\n*.tmp\n",
            "README.md": "Pond\n",
            "scripts/run.sh": "#!/bin/bash\necho hi\n",
            "decisions.tsv": HEADER + "2026-01-01T00:00Z\ttest\tran in " + private_home + "/x\t\t\t\n",
            "results/summary.txt": "a run's results\n",
            "docs/scratch/note.md": "a draft\n",
            "keys/AuthKey_X.p8": "not a real key\n",
            "scripts/setup/config.json": "{}\n",
            ".env.local": "A=1\n",
            ".env.example": "A=\n",
        }, force=["SOURCE_COMMIT", "docs/draft.tmp"])

    def test_exports_the_commit_s_tracked_files_into_one_new_commit(self):
        self.write({"scripts/run.sh": "#!/bin/bash\necho hi\n"})
        os.chmod(os.path.join(self.source, "scripts/run.sh"), 0o755)
        sha = self.base()
        # Neither what is not committed nor what is ignored in the working directory goes out.
        self.write({"README.md": "changed after the commit\n", "untracked.md": "x\n", "build/out.txt": "x\n"})
        code, output = self.export()
        self.assertEqual(code, 0, output)
        self.assertEqual(self.exported(), [".env.example", ".gitignore", "LICENSE", "README.md", "decisions.tsv", "scripts/run.sh"])
        with open(os.path.join(self.dest, "README.md")) as f:
            self.assertEqual(f.read(), "Pond\n")
        self.assertTrue(os.stat(os.path.join(self.dest, "scripts/run.sh")).st_mode & stat.S_IXUSR)
        self.assertEqual(git(self.dest, "ls-files", "-s", "scripts/run.sh").split()[0], "100755")
        for left_out in ("results/summary.txt", "docs/scratch/note.md", "keys/AuthKey_X.p8",
                         "scripts/setup/config.json", ".env.local", "SOURCE_COMMIT"):
            self.assertIn("left out: " + left_out, output)
        self.assertIn("left out: docs/draft.tmp (ignored by the commit's own .gitignore)", output)
        self.assertNotIn("docs/draft.tmp", self.exported())
        self.assertFalse(os.path.exists(os.path.join(self.dest, "docs", "draft.tmp")))
        # One commit on main, by the identity given, naming the source commit's short id only.
        self.assertEqual(git(self.dest, "rev-list", "--count", "--all"), "1")
        self.assertEqual(git(self.dest, "symbolic-ref", "HEAD"), "refs/heads/main")
        self.assertEqual(git(self.dest, "log", "-1", "--format=%an <%ae>|%cn <%ce>|%aI"),
                         f"{NAME} <{EMAIL}>|{NAME} <{EMAIL}>|2026-12-20T00:00:00+00:00")
        self.assertEqual(git(self.dest, "log", "-1", "--format=%B"), "Public export of commit " + sha[:12])
        self.assertEqual(git(self.dest, "remote"), "")
        self.assertEqual(git(self.dest, "status", "--porcelain"), "")

    def test_decisions_tsv_goes_through_the_filter(self):
        self.base()
        code, output = self.export()
        self.assertEqual(code, 0, output)
        with open(os.path.join(self.dest, "decisions.tsv")) as f:
            text = f.read()
        self.assertIn("ran in ~/projects/x", text)
        self.assertNotIn(join("/Us", "ers/"), text)
        self.assertIn("decisions.tsv: filtered, 1 rows changed", output)

    def test_the_same_commit_identity_and_date_give_the_same_commit(self):
        self.base()
        self.assertEqual(self.export()[0], 0)
        first = git(self.dest, "rev-parse", "HEAD", "HEAD^{tree}")
        other = os.path.join(self.work, "again")
        self.assertEqual(self.export(dest=other)[0], 0)
        self.assertEqual(git(other, "rev-parse", "HEAD", "HEAD^{tree}"), first)
        later = os.path.join(self.work, "later")
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            tool.main([later, "--repo", self.source, "--name", NAME, "--email", EMAIL, "--date", "@1800000000"])
        self.assertEqual(git(later, "rev-parse", "HEAD^{tree}"), first.splitlines()[1])
        self.assertNotEqual(git(later, "rev-parse", "HEAD"), first.splitlines()[0])

    def test_an_older_commit_can_be_exported(self):
        old = self.commit({"README.md": "one\n"})
        self.commit({"README.md": "two\n", "later.md": "x\n"})
        code, output = self.export("--commit", old)
        self.assertEqual(code, 0, output)
        self.assertEqual(self.exported(), ["LICENSE", "README.md"])

    def test_the_source_repository_is_not_written(self):
        self.base()
        git(self.source, "remote", "add", "origin", "https://example.invalid/pond.git")
        def state():
            with open(os.path.join(self.source, ".git", "config"), "rb") as f:
                config = f.read()
            return (git(self.source, "for-each-ref", "--format=%(refname) %(objectname)"), config,
                    git(self.source, "remote", "-v"), git(self.source, "status", "--porcelain", "--ignored"),
                    sorted(os.listdir(os.path.join(self.source, ".git"))))
        before = state()
        self.assertEqual(self.export()[0], 0)
        self.assertEqual(state(), before)

    def test_a_private_looking_value_refuses_the_export_and_removes_it(self):
        secret = join("Q7W", "3E9R5T1")
        self.commit({"README.md": "ok\n", "docs/notes.md": "one\nDEVELOPMENT_TEAM=" + secret + "\n"})
        code, output = self.export()
        self.assertEqual(code, 1)
        self.assertIn("docs/notes.md:2:1: team id", output)
        self.assertIn("refused", output)
        self.assertNotIn(secret, output)
        self.assertFalse(os.path.exists(self.dest))
        # An empty folder given as the destination is emptied again, not removed.
        os.makedirs(self.dest)
        self.assertEqual(self.export()[0], 1)
        self.assertEqual(os.listdir(self.dest), [])

    def test_the_destination_must_be_new_or_empty_and_outside_the_source(self):
        self.commit({"README.md": "ok\n"})
        self.write({"keep.txt": "mine\n"}, self.dest)
        code, output = self.export()
        self.assertEqual(code, 1)
        self.assertIn("not empty", output)
        self.assertEqual(os.listdir(self.dest), ["keep.txt"])
        code, output = self.export(dest=os.path.join(self.source, "public"))
        self.assertEqual(code, 1)
        self.assertIn("inside the source repository", output)
        self.assertFalse(os.path.exists(os.path.join(self.source, "public")))

    def test_identity_has_no_default_and_no_personal_address(self):
        self.commit({"README.md": "ok\n"})
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as exit:
            tool.main([self.dest, "--repo", self.source, "--name", NAME])
        self.assertEqual(exit.exception.code, 2)
        personal = join("pat.lee", "@", "mailhost.net")
        code, output = self.export(email=personal)
        self.assertEqual(code, 1)
        self.assertIn("noreply", output)
        self.assertNotIn(personal, output)
        self.assertFalse(os.path.exists(self.dest))
        for bad_name in ("Pond <x@example.invalid>", "Pond\nmore", " "):
            self.assertEqual(self.export(name=bad_name)[0], 1, bad_name)
        # Only GitHub's noreply addresses: one that merely has "noreply" in it is someone's.
        for bad_email in ("not an address", "noreply.x@mail-host.net", "x@example.com",
                          "pond@users.noreply.github.com.evil.net"):
            code, output = self.export(email=bad_email)
            self.assertEqual(code, 1, bad_email)
            self.assertIn("GitHub noreply", output)
        for fine in ("12345+pond-bot@users.noreply.github.com", "pond@users.noreply.github.com"):
            self.assertEqual(self.export(email=fine, dest=os.path.join(self.work, fine))[0], 0, fine)

    def test_a_name_off_the_list_needs_allow_name(self):
        self.commit({"README.md": "ok\n"})
        code, output = self.export(name="Robin Example")
        self.assertEqual(code, 1)
        self.assertIn("--allow-name", output)
        self.assertFalse(os.path.exists(self.dest))
        self.assertEqual(self.export("--allow-name", name="Robin Example")[0], 0)
        self.assertEqual(git(self.dest, "log", "-1", "--format=%an"), "Robin Example")
        self.assertEqual(self.export(name="Pond contributors", dest=os.path.join(self.work, "c"))[0], 0)

    def test_the_epoch_itself_is_a_date_and_before_it_is_refused(self):
        self.commit({"README.md": "ok\n"})
        code, output = self.export(date="@0")
        self.assertEqual(code, 0, output)
        self.assertEqual(git(self.dest, "log", "-1", "--format=%at %ct"), "0 0")
        code, output = self.export(date="1969-12-31T00:00:00Z", dest=os.path.join(self.work, "early"))
        self.assertEqual(code, 1)
        self.assertIn("before 1970", output)

    def test_no_reflog_and_no_template_files_and_the_hook_installed(self):
        self.commit({"README.md": "ok\n"})
        self.assertEqual(self.export()[0], 0)
        dot_git = os.path.join(self.dest, ".git")
        self.assertFalse(os.path.exists(os.path.join(dot_git, "logs")))
        # No template: none of git's sample hooks, description or info/exclude.
        self.assertFalse(os.path.exists(os.path.join(dot_git, "description")))
        self.assertFalse(os.path.exists(os.path.join(dot_git, "info", "exclude")))
        self.assertEqual(os.listdir(os.path.join(dot_git, "hooks")), ["pre-push"])
        self.assertIsNone(pre_push.verify_installed(self.dest))

    def test_git_variables_of_the_caller_do_not_reach_either_repository(self):
        self.commit({"README.md": "ok\n"})
        index = os.path.join(self.source, ".git", "index")
        with open(index, "rb") as f:
            before = f.read()
        leaky = {"GIT_DIR": os.path.join(self.source, ".git"), "GIT_WORK_TREE": self.source,
                 "GIT_INDEX_FILE": index, "GIT_AUTHOR_NAME": "Leaky", "GIT_COMMITTER_NAME": "Leaky",
                 "GIT_AUTHOR_EMAIL": "leaky@example.invalid", "GIT_OBJECT_DIRECTORY": os.path.join(self.work, "objects")}
        with mock.patch.dict(os.environ, leaky):
            code, output = self.export()
        self.assertEqual(code, 0, output)
        self.assertEqual(git(self.dest, "log", "-1", "--format=%an <%ae> %cn"), f"{NAME} <{EMAIL}> {NAME}")
        self.assertEqual(self.exported(), ["LICENSE", "README.md"])
        with open(index, "rb") as f:
            self.assertEqual(f.read(), before)

    def test_replace_refs_in_the_source_are_not_followed(self):
        self.commit({"README.md": "the real text\n"})
        real = git(self.source, "rev-parse", "HEAD:README.md")
        other = subprocess.run(["git", "-C", self.source, "hash-object", "-w", "--stdin"], input=b"replaced\n",
                               capture_output=True, env=tool.clean_env(), check=True).stdout.decode().strip()
        git(self.source, "replace", real, other)
        code, output = self.export()
        self.assertEqual(code, 0, output)
        with open(os.path.join(self.dest, "README.md")) as f:
            self.assertEqual(f.read(), "the real text\n")

    def test_a_submodule_is_refused(self):
        self.commit({"README.md": "ok\n"})
        head = git(self.source, "rev-parse", "HEAD")
        git(self.source, "update-index", "--add", "--cacheinfo", "160000,%s,vendor/thing" % head)
        git(self.source, "commit", "-q", "-m", "a submodule")
        code, output = self.export()
        self.assertEqual(code, 1)
        self.assertIn("vendor/thing is a submodule", output)
        self.assertFalse(os.path.exists(self.dest))

    def test_an_ignored_licence_is_no_licence(self):
        self.write({"LICENSE": "MIT License\n"})
        self.commit({".gitignore": "LICENSE\n", "README.md": "ok\n"}, force=["LICENSE"])
        code, output = self.export()
        self.assertEqual(code, 1)
        self.assertIn("no LICENSE file", output)
        self.assertFalse(os.path.exists(self.dest))

    def test_an_index_that_differs_from_the_source_tree_is_refused(self):
        self.commit({"README.md": "ok\n"})
        real = tool.read_blobs

        def altered(repo, blobs):
            contents = real(repo, blobs)
            return {blob: (data + b"x" if data == b"ok\n" else data) for blob, data in contents.items()}

        with mock.patch.object(tool, "read_blobs", altered):
            code, output = self.export()
        self.assertEqual(code, 1)
        self.assertIn("not the source tree: README.md", output)
        self.assertFalse(os.path.exists(self.dest))

    def test_a_date_without_a_zone_is_refused(self):
        self.commit({"README.md": "ok\n"})
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = tool.main([self.dest, "--repo", self.source, "--name", NAME, "--email", EMAIL,
                              "--date", "2026-12-20T00:00:00"])
        self.assertEqual(code, 1)
        self.assertIn("time zone", output.getvalue())

    def test_a_commit_that_does_not_exist_is_refused(self):
        self.commit({"README.md": "ok\n"})
        code, output = self.export("--commit", "no-such-branch")
        self.assertEqual(code, 1)
        self.assertFalse(os.path.exists(self.dest))

    def test_a_commit_without_a_licence_is_refused(self):
        self.commit({"README.md": "ok\n"})
        git(self.source, "rm", "-q", "LICENSE")
        git(self.source, "commit", "-q", "-m", "no licence")
        code, output = self.export()
        self.assertEqual(code, 1)
        self.assertIn("no LICENSE file", output)
        self.assertFalse(os.path.exists(self.dest))

    def test_symbolic_links_are_refused(self):
        self.write({"README.md": "ok\n"})
        os.symlink("README.md", os.path.join(self.source, "link.md"))
        git(self.source, "add", "-A")
        git(self.source, "commit", "-q", "-m", "a link")
        code, output = self.export()
        self.assertEqual(code, 1)
        self.assertIn("link.md is a symbolic link", output)
        self.assertFalse(os.path.exists(self.dest))


class DropTests(unittest.TestCase):
    def test_what_is_left_out(self):
        for path in ("results/a.txt", "x/ci-results/summary.txt", "scratch/a", "ios/build/x", "snapshots/a.png",
                     "SOURCE_COMMIT", "a/.DS_Store", ".env", ".env.production", "AuthKey_X.p8", "x.mobileprovision",
                     "a.xcresult/Info.plist", "logs/run.log", "scripts/setup/status.json",
                     "scripts/setup/HANDOFF.md", ".claude/settings.local.json", "backend/.vercel/project.json"):
            self.assertIsNotNone(tool.why_dropped(path), path)
        for path in ("README.md", ".env.example", "scripts/setup/README.md", "scripts/setup/notes.py",
                     "docs/design/results.md", "ios/Pond/Log/View.swift", "backend/package.json",
                     "design/icon/icon.svg", "ios/ExportOptions.plist"):
            self.assertIsNone(tool.why_dropped(path), path)


if __name__ == "__main__":
    unittest.main()
