#!/usr/bin/python3
"""Run: python3 test_prose.py"""
import json
import os
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))


def run(**event):
    r = subprocess.run([f"{HERE}/prose.py"], input=json.dumps(event), text=True, capture_output=True)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)["reason"] if r.stdout else ""


BAD = ("## A Very Long Title Case Heading\n\nThis is pivotal — it works → fine 🎉, ensuring safety. "
       "It isn't slow, it's fast.\n")
out = run(hook_event_name="Stop", last_assistant_message=BAD)
print(out)
for want in ("pivotal", "'—'", "→", "🎉", "ensuring", "not X", "sentence case"):
    assert want in out, want
CLEAN = "## Git and gh\n\nThe guard blocks it. `a — b` is code.\n\n```\na → b\n```\n"
assert run(hook_event_name="Stop", last_assistant_message=CLEAN) == ""
assert run(hook_event_name="Stop", stop_hook_active=True, last_assistant_message=BAD) == ""
assert "pivotal" in run(hook_event_name="PostToolUse", tool_input={"file_path": "/x/a.md", "content": BAD})
assert run(hook_event_name="PostToolUse", tool_input={"file_path": "/x/a.py", "content": BAD}) == ""
print("prose ok")
