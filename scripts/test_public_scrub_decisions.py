"""Tests for scripts/public_scrub_decisions.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'

Every value below is made up. Each rule is tried both ways: the private-looking shape is
replaced, and text of a similar shape that is not private is left as it is.
"""

import contextlib
import io
import os
import tempfile
import unittest

import public_scrub_decisions as tool

HEADER = "ts\tphase\tdecision\twhy\tevidence\tresult\n"


def row(*fields):
    fields = list(fields) + [""] * (6 - len(fields))
    return "\t".join(["2026-01-01T00:00Z", "test"] + fields[:4]) + "\n"


def one(text):
    """The decision field of a one-row file, after the filter."""
    out = tool.scrub(HEADER + row(text))
    return out.splitlines()[1].split("\t")[2]


class RuleTests(unittest.TestCase):
    def test_home_folders_become_a_tilde(self):
        self.assertEqual(one("see /Users/someone/projects/x/run.sh there"), "see ~/projects/x/run.sh there")
        self.assertEqual(one("in /home/someone/work"), "in ~/work")
        self.assertEqual(one("the sandbox's /home/user/pond stays"), "the sandbox's /home/user/pond stays")
        self.assertEqual(one("/home/username/x"), "~/x")

    def test_email_addresses_but_noreply_and_example_ones(self):
        self.assertEqual(one("mail person.name@mail-host.net now"), "mail <email> now")
        for kept in ("noreply@anthropic.com", "1+x@users.noreply.github.com", "one@example.com",
                     "test@example.invalid"):
            self.assertEqual(one("from " + kept), "from " + kept)

    def test_team_ids_next_to_the_word_team(self):
        self.assertEqual(one("signing (team AB12CD34EF)"), "signing (team <team id>)")
        self.assertEqual(one("DEVELOPMENT_TEAM=AB12CD34EF CODE_SIGN"), "DEVELOPMENT_TEAM=<team id> CODE_SIGN")
        self.assertEqual(one("team id: 9Z8Y7X6W5V"), "team id: <team id>")
        self.assertEqual(one("team_abcdefABCDEF123456 on Vercel"), "<team id> on Vercel")
        # Ten capitals without a digit, or a value far from the word, are left alone.
        self.assertEqual(one("team ABCDEFGHIJ"), "team ABCDEFGHIJ")
        self.assertEqual(one("the build AB12CD34EF"), "the build AB12CD34EF")
        self.assertEqual(one("APPLE_TEAM_ID and ios/project.yml"), "APPLE_TEAM_ID and ios/project.yml")

    def test_team_ids_in_every_shape_the_rule_names(self):
        self.assertEqual(one('{"teamID": "AB12CD34EF"}'), '{"teamID": "<team id>"}')
        self.assertEqual(one("APPLE_TEAM_ID=AB12CD34EF set"), "APPLE_TEAM_ID=<team id> set")
        self.assertEqual(one("the team id is AB12CD34EF"), "the team id is <team id>")
        self.assertEqual(one("TeamIdentifier = AB12CD34EF"), "TeamIdentifier = <team id>")
        self.assertEqual(one("APPLE_TEAM_ID=NOTEDTEAM1 in a test"), "APPLE_TEAM_ID=NOTEDTEAM1 in a test")
        self.assertEqual(one("steam id AB12CD34EF"), "steam id AB12CD34EF")

    def test_app_ids(self):
        self.assertEqual(one('app "X" exists, app id 1234567890'), 'app "X" exists, app id <app id>')
        self.assertEqual(one("Apple ID: 123456789"), "Apple ID: <app id>")
        self.assertEqual(one("build 202601010000 uploaded"), "build 202601010000 uploaded")

    def test_uuids(self):
        self.assertEqual(one("space 0f0e0d0c-1111-2222-3333-444455556666 made"), "space <uuid> made")

    def test_a_space_id_fragment_only_where_a_space_is_meant(self):
        self.assertEqual(one("a space for the owners (0a1b2c3d) stays unused"),
                         "a space for the owners (<space id>) stays unused")
        self.assertEqual(one("merged as (0a1b2c3d) today"), "merged as (0a1b2c3d) today")
        self.assertEqual(one("a space at commit (0a1b2c3)"), "a space at commit (0a1b2c3)")
        self.assertEqual(one("a space (deadbeef) of letters"), "a space (deadbeef) of letters")
        self.assertEqual(one("the space (0a1b2c3d\u2026) again"), "the space (<space id>\u2026) again")
        self.assertEqual(one("the space (0a1b2c3d...) again"), "the space (<space id>...) again")

    def test_a_first_name_that_opens_a_quoted_notification(self):
        self.assertEqual(one('strings ("Pat posted her Ripple.", "See what she said.")'),
                         'strings ("<name> posted her Ripple.", "See what she said.")')
        self.assertEqual(one('\u201cPat has answered\u201d'), '\u201c<name> has answered\u201d')
        for kept in ('"She posted her Ripple."', '"Juno posted"', '"Your partner posted"',
                     '"Posted by Pat"', "Pat posted it"):
            self.assertEqual(one(kept), kept)

    def test_deployment_and_project_ids(self):
        self.assertEqual(one("redeploy dpl_AbCdEf123456; then"), "redeploy dpl_<id>; then")
        self.assertEqual(one("prj_AbCdEf123456"), "prj_<id>")

    def test_hosts_but_the_public_backend(self):
        self.assertEqual(one("deployed to other-thing.vercel.app from x"), "deployed to <project>.vercel.app from x")
        self.assertEqual(one("GET https://pond-api.vercel.app/v1"), "GET https://pond-api.vercel.app/v1")

    def test_photo_and_item_counts_of_the_library(self):
        self.assertEqual(one("Live: 1,234 photos, first"), "Live: <n> photos, first")
        self.assertEqual(one("4321 unique photos"), "<n> unique photos")
        self.assertEqual(one("harvest: 4321/4321 and 210/210 items with"), "harvest: <n>/<n> and <n>/<n> items with")
        self.assertEqual(one("1001 and 102 photos have"), "<n> and <n> photos have")
        # Small numbers are thresholds and examples, and a pair alone is a test count.
        self.assertEqual(one("larger than 20 photos"), "larger than 20 photos")
        self.assertEqual(one("300/300 passed"), "300/300 passed")
        self.assertEqual(one("465 tests"), "465 tests")


class NameTests(unittest.TestCase):
    def test_a_database_and_role_named_once_are_replaced_where_they_stand(self):
        text = HEADER + row("its own database madeupdb and role madeup_app inside the project") \
            + row("ran on the madeupdb database", "madeup_app: can_create true") \
            + row("the real database remains required", "a separate database plus a role")
        lines = tool.scrub(text).splitlines()
        self.assertEqual(lines[1].split("\t")[2], "its own database <db> and role <role> inside the project")
        self.assertEqual(lines[2].split("\t")[2:4], ["ran on the <db> database", "<role>: can_create true"])
        self.assertEqual(lines[3], text.splitlines()[3])

    def test_a_word_that_merely_contains_a_name_stays(self):
        text = HEADER + row("Neon database madeupdb", "madeupdbx and madeupdb_old and the madeupdb-api")
        self.assertEqual(tool.scrub(text).splitlines()[1].split("\t")[3], "madeupdbx and madeupdb_old and the madeupdb-api")

    def test_hosting_projects_named_in_the_strict_shape(self):
        text = HEADER + row("Neon project `madeup` in a region", "the madeup project") \
            + row("The Vercel project skips every build", "Vercel project pond-api settings") \
            + row("Vercel project made-up-2 holds it")
        lines = tool.scrub(text).splitlines()
        self.assertEqual(lines[1].split("\t")[2:4], ["Neon project `<project>` in a region", "the <project> project"])
        self.assertEqual(lines[2], text.splitlines()[2])
        self.assertEqual(lines[3].split("\t")[2], "Vercel project <project> holds it")


class FileTests(unittest.TestCase):
    def test_the_header_is_kept_and_every_row_keeps_six_columns(self):
        text = HEADER + row("x /Users/someone/a\twith a tab?") + row("y")
        out = tool.scrub(text)
        self.assertEqual(out.splitlines(keepends=True)[0], HEADER)
        self.assertEqual(out.count("\n"), text.count("\n"))

    def test_the_filter_is_deterministic_and_idempotent(self):
        text = HEADER + row("(team AB12CD34EF) at /Users/someone/x, 1,234 photos, dpl_AbCdEf123456")
        once = tool.scrub(text)
        self.assertEqual(once, tool.scrub(text))
        self.assertEqual(tool.scrub(once), once)

    def test_the_real_decisions_file_keeps_its_shape(self):
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "decisions.tsv")
        if not os.path.exists(path):
            self.skipTest("no decisions.tsv")
        with open(path, encoding="utf-8") as f:
            text = f.read()
        out = tool.scrub(text)
        self.assertEqual(out.count("\n"), text.count("\n"))
        for before, after in zip(text.splitlines(), out.splitlines()):
            self.assertEqual(len(after.split("\t")), len(before.split("\t")))
            self.assertEqual(after.split("\t")[:2], before.split("\t")[:2])
        self.assertNotIn("/Users/", out)

    def test_the_command_writes_a_file_and_reports_counts_only(self):
        with tempfile.TemporaryDirectory() as folder:
            source = os.path.join(folder, "in.tsv")
            target = os.path.join(folder, "out.tsv")
            with open(source, "w", encoding="utf-8") as f:
                f.write(HEADER + row("at /Users/someone/x and app id 1234567890"))
            self.assertEqual(tool.main([source, "-o", target]), 0)
            with open(target, encoding="utf-8") as f:
                self.assertIn("at ~/x and app id <app id>", f.read())
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                tool.main([source, "--report"])
            self.assertEqual(output.getvalue(), "home: 1\napp id: 1\nrows changed: 1\n")


if __name__ == "__main__":
    unittest.main()
