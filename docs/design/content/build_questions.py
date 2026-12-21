# Builds the question file from its source. Run from the repository root:
#   python3 docs/design/content/build_questions.py docs/design/content/questions.src.txt \
#       ios/Packages/PondKit/Sources/QuestionsCore/Resources/questions.v1.json
import json, re, sys, itertools
SRC = sys.argv[1]; OUT = sys.argv[2]
packs = []; cur = None
for raw in open(SRC, encoding="utf-8"):
    line = raw.rstrip("\n")
    if not line.strip():
        continue
    if line.startswith("# "):
        pid, title, blurb = [p.strip() for p in line[2:].split(" | ")]
        cur = {"id": pid, "title": title, "blurb": blurb, "questions": []}
        packs.append(cur); continue
    tag, rest = line.split(" ", 1)
    kind = {"o": "open", "p": "pick"}[tag[0]]; depth = int(tag[1])
    parts = [p.strip() for p in rest.split(" | ")]
    q = {"id": "%s-%03d" % (cur["id"], len(cur["questions"]) + 1), "kind": kind, "text": parts[0]}
    if kind == "pick":
        q["options"] = parts[1:]
    elif len(parts) != 1:
        raise SystemExit("open question with options: " + line)
    q["depth"] = depth
    cur["questions"].append(q)
with open(OUT, "w", encoding="utf-8") as f:
    json.dump({"version": 1, "packs": packs}, f, ensure_ascii=False, indent=2); f.write("\n")
print("wrote", OUT)
