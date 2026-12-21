#!/usr/bin/env python3
"""Writes a copy of decisions.tsv fit for a public repository.

    python3 scripts/public_scrub_decisions.py                       # decisions.tsv to stdout
    python3 scripts/public_scrub_decisions.py IN.tsv -o OUT.tsv
    python3 scripts/public_scrub_decisions.py --report               # what would change, by rule

decisions.tsv itself is never edited: every branch appends to it and branches are merged by
union, so a row changed in place would come back with the next merge. The export that makes the
public copy runs this filter instead.

Every value is found by its SHAPE, never by naming it: this file holds no private value, so it
can be public too. The rules, in the order they run (see RULES):

  home       /Users/<name> and /home/<name> (but the sandbox's /home/user) become ~
  email      an e-mail address that is not a noreply or example one becomes <email>
  team id    ten upper-case letters and digits next to "team", "team id", teamID, TeamIdentifier,
             APPLE_TEAM_ID or DEVELOPMENT_TEAM (a quote, ":", "=", "(" or "is" may stand between),
             and Vercel's team_... ids, become <team id>
  app id     nine or ten digits after "app id" or "Apple ID" become <app id>
  uuid       a whole UUID becomes <uuid>
  space id   eight or more hex digits after "(" and before ")", "..." or an ellipsis, in a field
             that talks about a space, become <space id>
  deploy id  Vercel's dpl_... and prj_... ids keep their prefix and lose the rest
  name       a capitalised first name that opens a quoted notification line ("<Name> posted
             ...", "<Name> answered ...") becomes <name>, but for pronouns and the made-up people.
             A name anywhere else cannot be found by its shape: keep names out of new rows.
  host       <name>.vercel.app becomes <project>.vercel.app, but for PUBLIC_PROJECTS
  database   a database or role NAMED in one of the strict shapes of NAMED_DATABASE and ROLE
             becomes <db> or <role> wherever it stands as a database or role
  project    a hosting project named in the strict shape of NAMED_PROJECT becomes <project>,
             but for PUBLIC_PROJECTS
  count      a count of three or more digits of photos or items in the owners' library
             becomes <n>

Names are collected from the whole file first, so a name given in one row is also replaced
in the rows that only mention it.

The header row and the six columns are kept, and the output is a pure function of the input:
the same file always gives the same bytes. Standard library only.
"""

import argparse
import re
import sys

# Public on purpose: the app is built against this backend, and README.md names it.
PUBLIC_PROJECTS = {"pond-api"}

# Where a database, its role or a hosting project is NAMED. Only these strict shapes name one;
# prose like "the real database" or "the Vercel project skips" does not.
#   database `name`, Neon database name, database name and|with role ..., own database name
#   role name_with_underscore
#   Vercel|Neon project `name` or a name with a hyphen, digit or underscore
NAMED_DATABASE = re.compile(
    r"\bdatabase\s+`(?P<a>[a-z][a-z0-9_]*)`"
    r"|\b(?:Neon|own) database\s+(?P<b>[a-z][a-z0-9_]*)\b"
    r"|\bdatabase\s+(?P<c>[a-z][a-z0-9_]*)\s+(?:and|with)\s+role\b")
ROLE = re.compile(r"\brole\s+`?(?P<name>[a-z][a-z0-9]*_[a-z0-9_]+)")
NAMED_PROJECT = re.compile(
    r"\b(?:Vercel|Neon) project\s+(?:`(?P<a>[a-z0-9][a-z0-9_.-]*)`"
    r"|(?P<b>[a-z0-9]*[-_0-9][a-z0-9_-]*))")


def collect_names(text):
    """The database, role and project names the file gives in one of the strict shapes."""
    databases, roles, projects = set(), set(), set()
    for m in NAMED_DATABASE.finditer(text):
        databases.add(m.group("a") or m.group("b") or m.group("c"))
    for m in ROLE.finditer(text):
        roles.add(m.group("name"))
    for m in NAMED_PROJECT.finditer(text):
        projects.add(m.group("a") or m.group("b"))
    return databases - {"postgres"}, roles, projects - PUBLIC_PROJECTS


def name_rules(databases, roles, projects):
    """Rules that replace every standing of a collected name, in the shapes it is used in."""
    rules = []
    if databases:
        alt = "|".join(re.escape(d) for d in sorted(databases, key=lambda d: (-len(d), d)))
        rules.append(("database", re.compile(
            r"(?P<lead>\bdatabase\s+`?)(?:" + alt + r")(?![A-Za-z0-9_-])"
            r"|(?P<lead2>\bthe\s+`?)(?:" + alt + r")(?=`?\s+database\b)"),
            lambda m: (m.group("lead") or m.group("lead2")) + "<db>", None))
    if roles:
        alt = "|".join(re.escape(r) for r in sorted(roles, key=lambda r: (-len(r), r)))
        rules.append(("database", re.compile(r"(?P<lead>)(?<![A-Za-z0-9_])(?:" + alt + r")(?![A-Za-z0-9_])"),
                      _keep_prefix("<role>"), None))
    if projects:
        alt = "|".join(re.escape(p) for p in sorted(projects, key=lambda p: (-len(p), p)))
        rules.append(("project", re.compile(r"(?P<lead>)(?<![A-Za-z0-9_-])(?:" + alt + r")(?![A-Za-z0-9_-])"),
                      _keep_prefix("<project>"), None))
    return rules


def _home(match):
    return "~"


def _email(match):
    address = match.group(0)
    domain = address.rsplit("@", 1)[1].lower()
    if "noreply" in address.lower() or "no-reply" in address.lower():
        return address
    if domain.split(".")[-1] in ("invalid", "test", "example") or domain.endswith("example.com"):
        return address
    return "<email>"


def _team(match):
    value = match.group("value")
    if "TEAM" in value:
        return match.group(0)  # a test's label, like NOTEDTEAM1
    if re.search(r"[0-9]", value) and re.search(r"[A-Z]", value):
        return match.group("lead") + "<team id>"
    return match.group(0)


def _keep_prefix(placeholder):
    def replace(match):
        return match.group("lead") + placeholder
    return replace


def _host(match):
    if match.group("name") in PUBLIC_PROJECTS:
        return match.group(0)
    return "<project>.vercel.app"


# Words that may open such a line and are no one's name.
NOT_A_NAME = ["She", "He", "They", "You", "Your", "Someone", "Partner", "Nobody", "One", "It", "We",
              "Juno", "Miles", "Theo", "Iris"]

# (name, pattern, replacement, only in a field matching this, or None)
RULES = [
    ("home", re.compile(r"/Users/[A-Za-z0-9._-]+|/home/(?!user(?![A-Za-z0-9._-]))[A-Za-z0-9._-]+"),
     _home, None),
    ("email", re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"),
     _email, None),
    # "team", "team id", "teamID", TeamIdentifier, APPLE_TEAM_ID or DEVELOPMENT_TEAM, an optional
    # closing quote, then a separator or a short word (is, was, of).
    ("team id", re.compile(
        r"(?P<lead>(?<![A-Za-z])(?i:team(?:[ _-]?id(?:entifier)?)?|development_team)[\"'`]?"
        r"\s*(?:[:=(]|(?i:is|was|of)\b)?\s*[\"'`]?)"
        r"(?P<value>[A-Z0-9]{10})(?![A-Za-z0-9])"), _team, None),
    ("team id", re.compile(r"(?P<lead>)\bteam_[A-Za-z0-9]{12,}"), _keep_prefix("<team id>"), None),
    ("app id", re.compile(r"(?P<lead>(?i:\bapp(?:le)?[ _-]?id)[\"']?\s*[:=]?\s*)\d{9,10}\b"),
     _keep_prefix("<app id>"), None),
    ("uuid", re.compile(
        r"(?P<lead>)\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"),
     _keep_prefix("<uuid>"), None),
    ("space id", re.compile(r"(?P<lead>\()(?=[0-9a-f]*[a-f])(?=[0-9a-f]*[0-9])[0-9a-f]{8,}(?=\)|\u2026|\.\.\.)"),
     _keep_prefix("<space id>"), re.compile(r"(?i)\bspaces?\b")),
    ("deploy id", re.compile(r"(?P<lead>\bdpl_)[A-Za-z0-9]{8,}"), _keep_prefix("<id>"), None),
    ("deploy id", re.compile(r"(?P<lead>\bprj_)[A-Za-z0-9]{8,}"), _keep_prefix("<id>"), None),
    ("host", re.compile(r"\b(?P<name>[a-z0-9][a-z0-9-]*)\.vercel\.app\b"), _host, None),
    # A first name that opens a quoted notification or status line: "<Name> posted her ...".
    ("name", re.compile(r"(?P<lead>[\"\u201c])(?!(?:" + "|".join(NOT_A_NAME) + r")\b)[A-Z][a-z]+"
                        r"(?= (?:has |just )?(?:posted|answered|added|sent|shared|replied|wrote|said|finished|logged)\b)"),
     _keep_prefix("<name>"), None),
    ("count", re.compile(
        r"\b\d{1,3}(?:,\d{3})+(?:/\d[\d,]*)?(?=(?:\s+and\s+[\d,/]+)?\s+(?:unique\s+)?(?:photos|items)\b)"
        r"|\b\d{3,}(?:/\d+)?(?=(?:\s+and\s+[\d,/]+)?\s+(?:unique\s+)?(?:photos|items)\b)"),
     lambda m: "/".join("<n>" for _ in m.group(0).split("/")), None),
]


RULE_NAMES = ["home", "email", "team id", "app id", "uuid", "space id", "deploy id", "host",
              "name", "database", "project", "count"]


def scrub_field(field, rules, counts=None):
    for name, pattern, replacement, only_if in rules:
        if only_if is not None and not only_if.search(field):
            continue
        field, n = pattern.subn(replacement, field)
        if counts is not None and n:
            counts[name] = counts.get(name, 0) + n
    return field


def scrub_line(line, rules=None, counts=None):
    rules = RULES if rules is None else rules
    ending = "\n" if line.endswith("\n") else ""
    fields = line[: len(line) - len(ending)].split("\t")
    return "\t".join(scrub_field(f, rules, counts) for f in fields) + ending


def scrub(text, counts=None):
    """The whole file: names collected from all of it, then every row but the header filtered."""
    lines = text.splitlines(keepends=True)
    if not lines:
        return text
    rules = RULES + name_rules(*collect_names(text))
    return lines[0] + "".join(scrub_line(line, rules, counts) for line in lines[1:])


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("input", nargs="?", default="decisions.tsv")
    parser.add_argument("-o", "--output", help="write here instead of stdout")
    parser.add_argument("--report", action="store_true",
                        help="print how many values each rule replaces (never the values)")
    args = parser.parse_args(argv)
    with open(args.input, encoding="utf-8") as f:
        text = f.read()
    counts = {}
    result = scrub(text, counts)
    if args.report:
        changed = sum(1 for a, b in zip(text.splitlines(), result.splitlines()) if a != b)
        for name in RULE_NAMES:
            if name in counts:
                print(f"{name}: {counts[name]}")
        print(f"rows changed: {changed}")
        return 0
    if args.output:
        with open(args.output, "w", encoding="utf-8") as f:
            f.write(result)
    else:
        sys.stdout.write(result)
    return 0


if __name__ == "__main__":
    sys.exit(main())
