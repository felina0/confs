#!/usr/bin/python3 -I
"""Lint Claude's prose with Vale. PostToolUse on Write|Edit, and Stop.

Lints only the text Claude just wrote. names.txt (one regex per line, beside
this file) lists names that must not appear in any written file.
"""
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROSE = (".md", ".txt", ".rst", ".adoc")


def vale(text):
    r = subprocess.run(["vale", "--no-global", f"--config={HERE}/vale/vale.ini", "--ext=.md", "--output=JSON"],
                       input=text, capture_output=True, text=True, timeout=10)
    if r.returncode not in (0, 1):
        raise RuntimeError(r.stdout + r.stderr)
    return [f"line {a['Line']}: {a['Message']}" for alerts in json.loads(r.stdout or "{}").values() for a in alerts]


def main():
    data = json.load(sys.stdin)
    if data["hook_event_name"] == "Stop":
        if data.get("stop_hook_active"):  # one rewrite, then let it go
            return
        problems, what = vale(data.get("last_assistant_message") or ""), "Your reply"
    else:
        args = data["tool_input"]
        text, what = args.get("content") or args.get("new_string") or "", args["file_path"]
        problems = vale(text) if what.endswith(PROSE) else []
        names = f"{HERE}/names.txt"
        if os.path.exists(names) and any(re.search(n, text, re.I) for n in open(names).read().split("\n") if n.strip()):
            problems.append("contains the owner's name; write 'the owner' instead")
    if problems:
        print(json.dumps({"decision": "block", "reason": f"{what} breaks the writing rules. Fix these, "
                          "without commenting on it:\n" + "\n".join(problems[:15])}))


if __name__ == "__main__":
    main()
