# Checks a built question file. Run from the repository root:
#   python3 docs/design/content/validate_questions.py \
#       ios/Packages/PondKit/Sources/QuestionsCore/Resources/questions.v1.json
import json, re, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
errs = []; ids = set(); texts = {}; allq = []
assert data["version"] == 1 and len(data["packs"]) == 9
for p in data["packs"]:
    for k in ("id", "title", "blurb", "questions"):
        if not p.get(k): errs.append("pack %s missing %s" % (p.get("id"), k))
    n = len(p["questions"]); picks = 0
    if n < 40: errs.append("pack %s has %d < 40" % (p["id"], n))
    for i, q in enumerate(p["questions"], 1):
        if q["id"] != "%s-%03d" % (p["id"], i): errs.append("bad id " + q["id"])
        if q["id"] in ids: errs.append("dup id " + q["id"])
        ids.add(q["id"])
        t = q["text"]; norm = re.sub(r"[^a-z0-9 ]", "", t.lower())
        if norm in texts: errs.append("repeated text %s / %s" % (texts[norm], q["id"]))
        texts[norm] = q["id"]
        if len(t) > 120: errs.append("too long (%d) %s" % (len(t), q["id"]))
        if t != t.strip() or "  " in t: errs.append("whitespace " + q["id"])
        if "!" in t or not t.isascii(): errs.append("exclamation/non-ascii " + q["id"])
        if not t.rstrip().endswith(("?", ".", "...")): errs.append("ending " + q["id"])
        if q["depth"] not in (1, 2, 3): errs.append("depth " + q["id"])
        if q["kind"] == "pick":
            picks += 1
            o = q.get("options")
            if not isinstance(o, list) or len(o) != 2 or o[0] == o[1]: errs.append("options " + q["id"])
            else:
                for x in o:
                    if not x or len(x) > 24 or "!" in x: errs.append("option length (%d) %s" % (len(x), q["id"]))
        elif q["kind"] == "open":
            if "options" in q: errs.append("open has options " + q["id"])
            if re.match(r"^(do|does|did|is|are|was|were|have|has|can|could|would|will|should) ", t.lower()):
                errs.append("yes/no open " + q["id"])
        else: errs.append("kind " + q["id"])
        if set(q) - {"id", "kind", "text", "options", "depth"}: errs.append("extra keys " + q["id"])
        allq.append((q["id"], set(norm.split())))
    print("%-8s %3d questions, %d pick (1 in %.1f), depth 1/2/3 = %s" % (
        p["id"], n, picks, n / picks,
        "/".join(str(sum(1 for q in p["questions"] if q["depth"] == d)) for d in (1, 2, 3))))
stop = set("what which who when where how do does did you your yours the a an of to that is are in for it and or with on at have has would be this two partner partners".split())
print("total", len(allq))
print("-- similar pairs (content-word Jaccard >= 0.5) for manual review --")
for i in range(len(allq)):
    for j in range(i + 1, len(allq)):
        a, b = allq[i][1] - stop, allq[j][1] - stop
        if a and b and len(a & b) / len(a | b) >= 0.5:
            print("  ", allq[i][0], allq[j][0], sorted(a & b))
print("ERRORS:" if errs else "OK: no errors")
for e in errs: print("  ", e)
sys.exit(1 if errs else 0)
