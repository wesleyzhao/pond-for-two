#!/usr/bin/env python3
"""Export named screenshots from an .xcresult bundle as downscaled JPEGs.

usage: export_screenshots.py <result.xcresult> <out_dir> [max_width]

Needs a Mac: it uses xcrun xcresulttool and sips. scripts/ui_tests_local.sh runs it.
"""
import json
import os
import subprocess
import sys


def main():
    result, out_dir = sys.argv[1], sys.argv[2]
    max_width = sys.argv[3] if len(sys.argv) > 3 else "900"
    raw = os.path.join(out_dir, "raw")
    os.makedirs(raw, exist_ok=True)
    subprocess.run(
        ["xcrun", "xcresulttool", "export", "attachments", "--path", result, "--output-path", raw],
        check=True,
    )
    with open(os.path.join(raw, "manifest.json")) as f:
        manifest = json.load(f)
    seen = {}
    for test in manifest:
        for att in test.get("attachments", []):
            human = att.get("suggestedHumanReadableName") or att.get("exportedFileName")
            src = os.path.join(raw, att["exportedFileName"])
            if not src.lower().endswith((".png", ".jpg", ".jpeg", ".heic")):
                continue
            # "01-feed_0_<uuid>.png" -> "01-feed"
            name = human.rsplit(".", 1)[0].split("_0_")[0]
            seen[name] = seen.get(name, 0) + 1
            if seen[name] > 1:
                name = f"{name}-{seen[name]}"
            dst = os.path.join(out_dir, name + ".jpg")
            subprocess.run(
                ["sips", "-s", "format", "jpeg", "-s", "formatOptions", "70", "--resampleWidth", max_width, src, "--out", dst],
                check=True, stdout=subprocess.DEVNULL,
            )
    print(f"exported {sum(seen.values())} screenshots to {out_dir}", file=sys.stderr)


if __name__ == "__main__":
    main()
