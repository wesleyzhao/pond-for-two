#!/usr/bin/env python3
"""Checks docs/conformance/records.json against the format docs/conformance/README.md describes.

    python3 scripts/check_conformance_format.py            # the file in this repository
    python3 scripts/check_conformance_format.py some.json  # another one

Three runners execute that file (the backend's tests, the Swift in-memory server's tests and the
live check). A scenario one of them cannot read, or reads differently from the others, proves
nothing, so the shape is checked here, with the standard library only. Exit code 0 when the file
is well formed, 1 with one line per problem when it is not.
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT = os.path.join(ROOT, "docs", "conformance", "records.json")

FORMAT = 1
CONTRACT = "docs/RECORDS.md"
CAPABILITIES = ("fresh", "clock", "http", "header-auth", "device-only")

# What every scenario file has to exercise (README, "What the scenarios cover"). A group that
# loses its last scenario is a hole in the contract's proof, not a tidy-up.
REQUIRED_GROUPS = (
    "pull", "owner", "shared", "newest", "retry", "once", "rules", "gate", "delete", "order",
    "interleave", "notify", "value", "unknown-fields", "paging", "reset", "limits", "invalid",
    "media", "rate", "auth", "devices",
)

# One run against a kept space has to fit the space's hourly budgets (RECORDS.md, section 0),
# with room for the runner's own setup writes and for deleting what the scenarios wrote.
MAX_KEPT_MUTATIONS = 450
MAX_KEPT_UPLOADS = 40
MAX_KEPT_ENROLLMENTS = 16
LONGEST_REAL_WAIT_MS = 2000

NAME = re.compile(r"^[a-z0-9-]+(/[a-z0-9-]+)+$")
VARIABLE = r"[A-Za-z][A-Za-z0-9_]*"
OPERATOR = re.compile(
    r"^\$(any|absent|int|a|b|save:%s|var:%s|plus:%s:\d+|gt:(%s|\d+)|device:%s)$" % ((VARIABLE,) * 5))
REFERENCE = re.compile(r"^\$(var:(%s)|plus:(%s):\d+)$" % (VARIABLE, VARIABLE))
TEMPLATE = re.compile(r"\{(ns|uuid[1-9]|repeat:[A-Za-z0-9]:\d+|i)\}")
BRACES = re.compile(r"\{[a-z][a-z0-9:]*\}")
REPEAT = re.compile(r"\{repeat:([A-Za-z0-9]):(\d+)\}")
COLLECTION = re.compile(r"^[a-z][a-z0-9]{1,23}\.[a-z][a-z0-9-]{0,39}$")
UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.I)

STEP_FIELDS = {
    "sync": {"as", "since", "limit", "mutations", "generate", "body", "drain", "times", "expect"},
    "media.put": {"as", "id", "collection", "key", "gate", "type", "body", "times", "expect"},
    "media.get": {"as", "id", "times", "expect"},
    "media.delete": {"as", "id", "times", "expect"},
    "wait": {"ms"},
    "device.enroll": {"as", "member", "name", "platform", "build", "save", "expect"},
    "device.list": {"as", "expect"},
    "device.update": {"as", "body", "expect"},
    "device.remove": {"as", "device", "id", "expect"},
}
EXPECT_FIELDS = {
    "sync": {"status", "error", "reply", "counts"},
    "media.put": {"status", "error", "reply"},
    "media.get": {"status", "error", "type", "body", "headers"},
    "media.delete": {"status", "error"},
    "device.enroll": {"status", "error", "reply"},
    "device.list": {"status", "error", "reply", "without"},
    "device.update": {"status", "error", "reply"},
    "device.remove": {"status", "error"},
}
REQUIRED_FIELDS = {
    "media.put": {"as", "id", "body", "expect"},
    "media.get": {"as", "id", "expect"},
    "media.delete": {"as", "id", "expect"},
    "wait": {"ms"},
    "device.enroll": {"as", "member", "name", "platform", "expect"},
    "device.list": {"as"},
    "device.update": {"as", "body"},
    "device.remove": {"as", "expect"},
    "sync": {"as"},
}
RECORD_IDENTITY = ("collection", "owner", "key")


def is_int(value):
    return isinstance(value, int) and not isinstance(value, bool)


def strings(value):
    """Every string inside a JSON value, keys excluded: templates only apply to values."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, list):
        for item in value:
            yield from strings(item)
    elif isinstance(value, dict):
        for item in value.values():
            yield from strings(item)


def expanded(text):
    """The text as a runner would send it, with stand-ins for what only a run decides."""
    text = REPEAT.sub(lambda m: m.group(1) * min(int(m.group(2)), 200), text)
    text = text.replace("{ns}", "t0000000a").replace("{i}", "1")
    return re.sub(r"\{uuid([1-9])\}", lambda m: "00000000-0000-4000-8000-00000000000" + m.group(1), text)


class Scenario:
    """Collects the problems of one scenario and what its steps have defined so far."""

    def __init__(self, index, entry, problems):
        self.label = "scenarios[%d]" % index
        self.problems = problems
        self.entry = entry
        self.needs = []
        self.variables = {"start"}
        self.devices = {}
        self.removed = set()
        self.mutations = 0
        self.uploads = 0
        self.enrollments = 0

    def bad(self, where, message):
        self.problems.append("%s: %s%s" % (self.label, where + ": " if where else "", message))

    def need(self, capability, where, why):
        if capability not in self.needs:
            self.bad(where, '%s, so the scenario must list "%s" in needs' % (why, capability))

    # ---- the scenario itself ------------------------------------------------------------------

    def check(self):
        entry = self.entry
        if not isinstance(entry, dict):
            return self.bad("", "must be an object")
        name = entry.get("name")
        if isinstance(name, str) and NAME.match(name):
            self.label = name
        else:
            self.bad("name", "must be lower-case words joined by / such as gate/implies-once")
        for field in entry:
            if field not in ("name", "proves", "needs", "steps"):
                self.bad(field, "is not a field of a scenario")
        proves = entry.get("proves")
        if not isinstance(proves, str) or not proves.strip() or "\n" in proves or not proves.endswith("."):
            self.bad("proves", "must be one line that says what the scenario proves and ends with a full stop")
        needs = entry.get("needs", [])
        if not isinstance(needs, list) or any(n not in CAPABILITIES for n in needs) or len(set(needs)) != len(needs):
            self.bad("needs", "must be a list of different names out of %s" % ", ".join(CAPABILITIES))
            needs = []
        if "needs" in entry and not needs:
            self.bad("needs", "is left out when nothing is needed")
        if "header-auth" in needs and "device-only" in needs:
            self.bad("needs", "header-auth and device-only are never both true of one server")
        if ("header-auth" in needs or "device-only" in needs) and "http" not in needs:
            self.bad("needs", "header-auth and device-only only mean something together with http")
        self.needs = needs
        steps = entry.get("steps")
        if not isinstance(steps, list) or not steps:
            return self.bad("steps", "must be a list with at least one step")
        for number, step in enumerate(steps, 1):
            self.step("step %d" % number, step)
        if "fresh" not in needs:
            for device in sorted(set(self.devices) - self.removed):
                self.bad("", 'enrolls device "%s" and never removes it with a device.remove step that '
                         'expects 204; only a scenario that needs "fresh" may leave devices behind' % device)

    # ---- steps --------------------------------------------------------------------------------

    def step(self, where, step):
        if not isinstance(step, dict) or step.get("do") not in STEP_FIELDS:
            return self.bad(where, '"do" must be one of %s' % ", ".join(sorted(STEP_FIELDS)))
        do = step["do"]
        where = "%s (%s)" % (where, do)
        for field in step:
            if field != "do" and field not in STEP_FIELDS[do]:
                self.bad(where, '"%s" is not a field of a %s step' % (field, do))
        for field in sorted(REQUIRED_FIELDS[do]):
            if field not in step:
                self.bad(where, '"%s" is required' % field)
        self.templates(where, step)
        times = step.get("times", 1)
        if not is_int(times) or times < 1:
            self.bad(where, "times must be an integer of 1 or more")
            times = 1
        if "times" in step and times == 1:
            self.bad(where, "times is left out when it is 1")
        if do == "wait":
            ms = step.get("ms")
            if not is_int(ms) or ms < 1:
                self.bad(where, "ms must be an integer of 1 or more")
            elif ms > LONGEST_REAL_WAIT_MS:
                self.need("clock", where, "a runner with a real clock would sleep for %d ms" % ms)
            return
        if do.startswith("device."):
            self.need("http", where, "device routes only exist over HTTP")
        self.credential(where, do, step)
        expect = step.get("expect", {})
        if not isinstance(expect, dict):
            self.bad(where, "expect must be an object")
            expect = {}
        if "expect" in step and not expect:
            self.bad(where, "expect is left out when it is empty")
        for field in expect:
            if field not in EXPECT_FIELDS[do]:
                self.bad(where, 'expect."%s" is not something a %s step can expect' % (field, do))
        status = expect.get("status", 200)
        if not is_int(status) or not 200 <= status <= 599:
            self.bad(where, "expect.status must be an HTTP status")
            status = 200
        refused = status >= 400
        if refused != ("error" in expect):
            self.bad(where, "expect.error is given exactly when expect.status is 400 or more")
        if "error" in expect and not re.match(r"^[a-z_]+$", str(expect["error"])):
            self.bad(where, "expect.error must be an error code")
        if refused:
            for field in ("reply", "counts", "type", "body", "without"):
                if field in expect:
                    self.bad(where, "expect.%s cannot be checked on a refused request" % field)
        # Variables a step saves are usable in the same step's patterns: runners save first.
        saved = [m for text in strings(expect) for m in re.findall(r"^\$save:(%s)$" % VARIABLE, text)]
        for name in sorted(set(saved)):
            if saved.count(name) > 1:
                self.bad(where, 'saves "%s" more than once' % name)
        getattr(self, "do_" + do.replace(".", "_"))(where, step, expect, status, times)
        self.variables.update(saved)
        for text in strings(expect):
            self.operator(where, text)

    def credential(self, where, do, step):
        who = step.get("as")
        if who in ("a", "b"):
            return
        self.need("http", where, "only an HTTP runner can choose the credential")
        if who == "nobody":
            return
        if not isinstance(who, dict):
            return self.bad(where, '"as" must be "a", "b", "nobody" or an object')
        keys = set(who)
        if keys == {"invite"}:
            if who["invite"] is not None and not isinstance(who["invite"], str):
                self.bad(where, "as.invite must be null, \"a\", \"b\" or the X-Member text to send")
            # The invite form is answered differently before and after devices are required,
            # except where the answer is about the header itself.
            expect = step.get("expect") if isinstance(step.get("expect"), dict) else {}
            if (do == "sync" or do.startswith("media.")) and expect.get("error") != "not_member":
                if "header-auth" not in self.needs and "device-only" not in self.needs:
                    self.bad(where, 'the invite form on a record route needs "header-auth" or "device-only" in needs')
        elif keys == {"device"} or keys == {"device", "member"}:
            self.device(where, who["device"])
            if "member" in who and not isinstance(who["member"], str):
                self.bad(where, "as.member must be \"a\", \"b\" or the X-Member text to send")
        elif keys == {"wrong"} and who["wrong"] == "invite":
            pass
        elif keys == {"wrong", "device"} and who["wrong"] == "device":
            self.device(where, who["device"])
        elif keys == {"bearer"} and isinstance(who["bearer"], str):
            pass
        else:
            self.bad(where, '"as" is not one of the forms the README lists')

    def device(self, where, name):
        if not isinstance(name, str) or name not in self.devices:
            self.bad(where, 'device "%s" was not enrolled by an earlier step' % name)

    def templates(self, where, step):
        for text in strings(step):
            for found in BRACES.findall(text):
                if not TEMPLATE.fullmatch(found):
                    self.bad(where, "%s is not a template a runner knows" % found)
        generated = step.get("generate", {}).get("mutation") if isinstance(step.get("generate"), dict) else None
        outside = dict(step)
        outside.pop("generate", None)
        if any("{i}" in text for text in strings(outside)):
            self.bad(where, "{i} only means something inside generate.mutation")
        if generated is not None and not any("{i}" in text for text in strings(generated)):
            self.bad(where, "generate.mutation must use {i}, or every copy is the same mutation")

    def operator(self, where, text):
        if not text.startswith("$"):
            return
        if not OPERATOR.match(text):
            return self.bad(where, '"%s" is not an operator; an expected string cannot start with $' % text)
        kind, _, rest = text[1:].partition(":")
        name = rest.split(":")[0]
        if kind in ("var", "plus") or (kind == "gt" and not name.isdigit()):
            if name not in self.variables:
                self.bad(where, 'uses "%s" before a step saved it' % name)
        if kind == "device":
            self.device(where, name)

    def reference(self, where, value, what):
        """A cursor in a request: a number, or a variable saved by an earlier step."""
        if is_int(value) and value >= 0:
            return
        match = REFERENCE.match(value) if isinstance(value, str) else None
        if not match:
            return self.bad(where, "%s must be an integer, $var:NAME or $plus:NAME:N" % what)
        name = match.group(2) or match.group(3)
        if name not in self.variables:
            self.bad(where, '%s uses "%s" before a step saved it' % (what, name))

    # ---- one method per kind of step ----------------------------------------------------------

    def do_sync(self, where, step, expect, status, times):
        sent = None
        if "body" in step:
            for field in ("since", "limit", "mutations", "generate", "drain"):
                if field in step:
                    self.bad(where, '"%s" cannot be combined with "body", which is the whole request' % field)
            body = step["body"]
            if isinstance(body, dict):
                since = body.get("since")
                if isinstance(since, str) and since.startswith("$"):
                    self.reference(where, since, "body.since")
                if isinstance(body.get("mutations"), list):
                    sent = body["mutations"]
        else:
            if "since" not in step:
                self.bad(where, '"since" is required unless "body" is given')
            else:
                self.reference(where, step["since"], "since")
            if "limit" in step and not is_int(step["limit"]):
                self.bad(where, "limit must be an integer (use body to send a wrong one)")
            sent = step.get("mutations", [])
            if not isinstance(sent, list) or ("mutations" in step and not sent):
                self.bad(where, "mutations must be a list with at least one entry (leave it out for a plain pull)")
                sent = []
            sent = list(sent)
            generate = step.get("generate")
            if generate is not None:
                ok = isinstance(generate, dict) and set(generate) == {"count", "mutation"}
                if not ok or not is_int(generate["count"]) or generate["count"] < 1 or not isinstance(generate["mutation"], dict):
                    self.bad(where, "generate must be { count, mutation }")
                else:
                    sent += [generate["mutation"]] * generate["count"]
            if "drain" in step and step["drain"] is not True:
                self.bad(where, "drain is true or left out")
            if step.get("drain") and status != 200:
                self.bad(where, "drain needs a request that succeeds")
        for mutation in sent or []:
            if isinstance(mutation, dict):
                self.namespace(where, mutation.get("collection"), "a mutation's collection")
        if sent is not None:
            self.mutations += len(sent) * times
        if status != 200 and status < 400:
            self.bad(where, "a sync request is answered 200 or refused")
        counts = expect.get("counts", {})
        if not isinstance(counts, dict) or not counts or any(k not in ("records", "results") or not is_int(v) for k, v in counts.items()):
            if "counts" in expect:
                self.bad(where, "expect.counts must be { records and/or results: integer }")
        reply = expect.get("reply")
        if reply is None:
            return
        if not isinstance(reply, dict):
            return self.bad(where, "expect.reply must be an object")
        for field in reply:
            if field not in ("cursor", "more", "reset", "minBuild", "now", "results", "records"):
                self.bad(where, 'expect.reply."%s" is not a field of a sync reply' % field)
        results = reply.get("results")
        if results is not None:
            if not isinstance(results, list):
                self.bad(where, "expect.reply.results must be a list")
            elif sent is not None and len(results) != len(sent):
                self.bad(where, "expects %d results for %d mutations" % (len(results), len(sent)))
            else:
                for i, result in enumerate(results):
                    self.result("%s results[%d]" % (where, i), result, sent[i] if sent else None)
        records = reply.get("records")
        if records is not None:
            if not isinstance(records, list):
                return self.bad(where, "expect.reply.records must be a list")
            seen = set()
            for i, record in enumerate(records):
                identity = self.record("%s records[%d]" % (where, i), record)
                if identity in seen:
                    self.bad(where, "expect.reply.records names one record twice")
                seen.add(identity)

    def result(self, where, result, mutation):
        if not isinstance(result, dict):
            return self.bad(where, "must be an object")
        if isinstance(mutation, dict) and "id" in result and result["id"] != mutation.get("id"):
            self.bad(where, "is not in the order of the mutations: results[i] answers mutations[i]")
        if "status" in result and result["status"] not in ("applied", "unchanged", "conflict", "rejected"):
            self.bad(where, "status is not one of the four statuses")
        if isinstance(result.get("record"), dict):
            self.record(where + " record", result["record"])

    def record(self, where, record):
        if not isinstance(record, dict):
            self.bad(where, "must be an object")
            return None
        for field in RECORD_IDENTITY:
            if not isinstance(record.get(field), str) or record[field].startswith("$") and record[field] not in ("$a", "$b"):
                self.bad(where, 'must say "%s" outright: records are matched by collection, owner and key' % field)
                return None
        self.namespace(where, record["collection"], "an expected record's collection")
        return tuple(record[field] for field in RECORD_IDENTITY)

    def namespace(self, where, collection, what):
        """Scenarios share a space with each other and, live, with earlier runs."""
        if isinstance(collection, str) and not collection.startswith("{ns}.") and COLLECTION.match(expanded(collection)):
            self.bad(where, "%s must start with {ns}. (or be invalid on purpose)" % what)

    def media(self, where, step):
        media_id = step.get("id")
        if not isinstance(media_id, str):
            return self.bad(where, "id must be a string")
        if UUID.match(media_id):
            self.bad(where, "a media id is written as {uuid1} to {uuid9}, so that two runs never share one")

    def bytes(self, where, spec, what):
        ok = isinstance(spec, dict) and set(spec) == {"fill", "size"} and is_int(spec["fill"]) and is_int(spec["size"])
        if not ok or not 0 <= spec["fill"] <= 255 or spec["size"] < 0:
            self.bad(where, "%s must be { fill: 0 to 255, size: bytes }" % what)

    def do_media_put(self, where, step, expect, status, times):
        self.media(where, step)
        self.bytes(where, step.get("body"), "body")
        for field in ("collection", "key", "gate", "type"):
            if field in step and not isinstance(step[field], str):
                self.bad(where, "%s must be a string (leave it out to send none)" % field)
        self.namespace(where, step.get("collection"), "collection")
        self.uploads += times
        if "reply" in expect and not isinstance(expect["reply"], dict):
            self.bad(where, "expect.reply must be an object")

    def do_media_get(self, where, step, expect, status, times):
        self.media(where, step)
        if status < 400:
            if "body" not in expect or "type" not in expect:
                self.bad(where, "a read that succeeds says the type and the bytes it expects")
            else:
                self.bytes(where, expect["body"], "expect.body")
                if not isinstance(expect["type"], str):
                    self.bad(where, "expect.type must be a content type")
        headers = expect.get("headers")
        if headers is not None:
            self.need("http", where, "only an HTTP runner sees headers")
            if not isinstance(headers, dict) or not headers or any(k != k.lower() or not isinstance(v, str) for k, v in headers.items()):
                self.bad(where, "expect.headers must be { lower-case name: exact value }")

    def do_media_delete(self, where, step, expect, status, times):
        self.media(where, step)

    def do_device_enroll(self, where, step, expect, status, times):
        self.enrollments += 1
        for field in ("member", "name", "platform"):
            if field in step and not isinstance(step[field], str):
                self.bad(where, "%s must be a string" % field)
        if "build" in step and not is_int(step["build"]):
            self.bad(where, "build must be an integer")
        save = step.get("save")
        if save is not None:
            if not isinstance(save, str) or not re.fullmatch(VARIABLE, save) or save in self.devices:
                self.bad(where, "save must be a new name for the device")
            elif status != 201:
                self.bad(where, "save needs an enrollment that succeeds with 201")
            else:
                self.devices[save] = True

    def do_device_list(self, where, step, expect, status, times):
        reply = expect.get("reply")
        if reply is not None:
            devices = reply.get("devices") if isinstance(reply, dict) and set(reply) == {"devices"} else None
            if not isinstance(devices, list) or not devices:
                return self.bad(where, "expect.reply must be { devices: [patterns] }")
            for device in devices:
                if not isinstance(device, dict) or not str(device.get("id", "")).startswith("$device:"):
                    self.bad(where, "a device pattern starts from id: $device:NAME; other devices are not looked at")
        without = expect.get("without")
        if without is not None:
            if not isinstance(without, list) or not without:
                return self.bad(where, "expect.without must be a list of device names")
            for name in without:
                self.device(where, name)

    def do_device_update(self, where, step, expect, status, times):
        if "reply" in expect and not isinstance(expect["reply"], dict):
            self.bad(where, "expect.reply must be an object")

    def do_device_remove(self, where, step, expect, status, times):
        if ("device" in step) == ("id" in step):
            return self.bad(where, 'says which device with exactly one of "device" (a saved name) or "id" (text)')
        if "device" in step:
            self.device(where, step["device"])
            if status == 204:
                self.removed.add(step["device"])
        elif not isinstance(step["id"], str):
            self.bad(where, "id must be a string")


def check(document):
    """(problems, scenarios, steps, what a run against a kept space spends)."""
    problems = []
    kept = {"mutations": 0, "uploads": 0, "enrollments": 0}
    if not isinstance(document, dict):
        return ["the file must hold one JSON object"], 0, 0, kept
    for field in document:
        if field not in ("format", "contract", "scenarios"):
            problems.append('"%s" is not a field of the file' % field)
    if document.get("format") != FORMAT:
        problems.append('"format" must be %d: runners refuse a format they were not written for' % FORMAT)
    if document.get("contract") != CONTRACT:
        problems.append('"contract" must be "%s"' % CONTRACT)
    entries = document.get("scenarios")
    if not isinstance(entries, list) or not entries:
        return problems + ['"scenarios" must be a list with at least one scenario'], 0, 0, kept
    names = set()
    steps = 0
    for index, entry in enumerate(entries):
        scenario = Scenario(index, entry, problems)
        scenario.check()
        if scenario.label in names:
            scenario.bad("name", "is used by an earlier scenario")
        names.add(scenario.label)
        steps += len(entry.get("steps") or []) if isinstance(entry, dict) and isinstance(entry.get("steps"), list) else 0
        if "fresh" not in scenario.needs:
            for what in kept:
                kept[what] += getattr(scenario, what)
    groups = {name.split("/")[0] for name in names}
    for group in REQUIRED_GROUPS:
        if group not in groups:
            problems.append('no scenario is named %s/...: the file must keep covering "%s"' % (group, group))
    for what, limit in (("mutations", MAX_KEPT_MUTATIONS), ("uploads", MAX_KEPT_UPLOADS), ("enrollments", MAX_KEPT_ENROLLMENTS)):
        if kept[what] > limit:
            problems.append('the scenarios that run against a kept space make %d %s, more than the %d one hour allows '
                            'for: give the heavy one "fresh" in needs' % (kept[what], what, limit))
    return problems, len(entries), steps, kept


def main(arguments):
    path = arguments[0] if arguments else DEFAULT
    try:
        with open(path, encoding="utf-8") as source:
            document = json.load(source)
    except OSError as error:
        sys.exit("%s: %s" % (path, error.strerror))
    except ValueError as error:
        sys.exit("%s: not JSON: %s" % (path, error))
    problems, scenarios, steps, kept = check(document)
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        sys.exit("%s: %d problem%s" % (os.path.relpath(path), len(problems), "" if len(problems) == 1 else "s"))
    # These count what the steps say. A runner's setup writes, its cleanup deletes and the two
    # standard devices come on top, which is the room the ceilings above leave.
    print("%s: format ok. %d scenarios, %d steps. Written for a kept space: %d mutations, %d uploads, "
          "%d enrollments (before the runner's own)." % (
              os.path.relpath(path), scenarios, steps, kept["mutations"], kept["uploads"], kept["enrollments"]))


if __name__ == "__main__":
    main(sys.argv[1:])
