#!/usr/bin/python3
"""Run: python3 test_guard.py. Uses a throwaway HOME, never the real one."""
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp(dir=os.environ.get("TEST_ROOT", HERE))
H = f"{tmp}/home"
P = f"{H}/tmp/proj"
for d in (".ssh", ".config/mozilla", ".cache", ".claude/projects/x/memory", "Dropbox", "src/app", "Documents", "tmp/proj"):
    os.makedirs(f"{H}/{d}")
for f in (".ssh/k", ".config/plain", "tmp/proj/a.py", "tmp/proj/.env", ".cache/pkg", "Documents/d"):
    open(f"{H}/{f}", "w").write("x")
os.symlink(f"{H}/.config/plain", f"{P}/soft")
os.link(f"{H}/.config/plain", f"{P}/hard")
os.link(f"{H}/.cache/pkg", f"{P}/uvfile")


def run(tool, event="PreToolUse", cwd=P, **args):
    payload = {"hook_event_name": event, "tool_name": tool, "tool_input": args, "cwd": cwd, **({"prompt": args["prompt"]} if "prompt" in args else {})}
    r = subprocess.run([sys.executable, "-I", f"{HERE}/guard.py"], input=json.dumps(payload), text=True,
                       capture_output=True, env={"HOME": H, "CLAUDE_PROJECT_DIR": P})
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)["hookSpecificOutput"]["permissionDecision"] if r.stdout else "pass"


BASH = {
    "pass": ["ls -la", "cat a.py", "git status", "git -C . log --oneline -5", "git diff | head", "git branch -a",
             "git stash list", "gh pr view 3", "gh api repos/x/y/pulls", "python3 a.py 2>/dev/null",
             "/usr/bin/env python3 a.py", "sed -n '/foo/p' a.py", "grep -rn 'git push' .", "ls ~/src/app",
             "cat uvfile", "docker ps", "systemctl --user list-timers", "echo a/usr/b", "rg curl"],
    "ask": ["git commit -m x", "git push", "git fetch", "git frobnicate", "git -c a.b=c status", "git stash",
            "git config --list", "git branch new", "git diff --output=x", "GIT_DIR=x git status", "gh pr create",
            "gh newthing go", "gh auth token", "gh api -X POST x", "gh api x -f a=b", "gh api graphql", "gh alias set a b",
            "curl https://x.y", "true && curl x", "echo $(curl x)", 'echo "$(git push)"', "echo `git push`",
            "bash -c 'git push'", "timeout 5 nats pub a b", "find . | xargs curl", "echo hi | nc h 1",
            "python3 -c 'import urllib.request'", "cat .env", "echo $GH_TOKEN", "env", "pass show x",
            "cat ~/Documents/d", "grep -r x ~", "cat 'unterminated", "$X y", "if true; then git push; fi",
            "ls\ngit push", "python3 -c \"import os; os.system('git push')\"", "nohup sleep 1", "/usr/bin/git push"],
    "deny": ["cat ~/.ssh/k", "cat $HOME/.ssh/k", "cat ${HOME}/.ssh/k", "cat ~/.s*/k", "cd ~ && cat .ssh/k",
             "cat ../../.ssh/k", "cat soft", "cat hard", "cat /etc/passwd", "ls /usr/share", "head -c9 </etc/passwd",
             "python3 -c \"open('/etc/passwd')\"", "ls ~/.config/mozilla", "tar c --file=x /sys", "grep -f/etc/passwd a.py",
             "git commit --no-gpg-sign -m x", "git -c commit.gpgsign=false commit", "git push --force", "git push -f",
             "git push origin +main", "git push origin :main", "git diff --no-index a.py /etc/passwd",
             "cat </dev/tcp/h/1", "crontab -e", "docker run x", "systemctl --user enable t", "echo x | at now", "cat ~/.claude/history.jsonl"],
}
bad = [(want, got, c) for want, cs in BASH.items() for c in cs if (got := run("Bash", command=c)) != want]
TOOLS = [
    ("pass", "Read", {"file_path": f"{P}/a.py"}), ("deny", "Read", {"file_path": f"{P}/soft"}),
    ("deny", "Read", {"file_path": f"{P}/hard"}), ("deny", "Read", {"file_path": "/etc/passwd"}),
    ("pass", "Read", {"file_path": f"{H}/.claude/projects/x/memory/a.md"}), ("ask", "Read", {"file_path": f"{P}/.env"}),
    ("deny", "Grep", {"pattern": "x", "path": f"{H}/.ssh"}), ("ask", "Grep", {"pattern": "x", "path": H}),
    ("deny", "Glob", {"pattern": f"{H}/.ssh/*"}), ("ask", "Write", {"file_path": f"{H}/.claude/hooks/guard.py"}),
    ("ask", "WebFetch", {"url": "https://x"}), ("deny", "CronCreate", {}), ("deny", "Skill", {"skill": "schedule"}),
    ("deny", "mcp__claude_ai_Microsoft_365__outlook_create_event", {}),
    ("pass", "mcp__claude_ai_Slack__slack_read_channel", {}), ("ask", "mcp__claude_ai_Slack__slack_send_message", {}),
    ("pass", "mcp__claude_ai_Slack__slack_search_public", {}), ("ask", "mcp__claude_ai_ClickUp__clickup_update_task", {}),
    ("pass", "mcp__claude_ai_ClickUp__clickup_get_task", {}), ("ask", "mcp__claude_ai_ClickUp__clickup_delete_task", {}),
]
bad += [(want, got, t, a) for want, t, a in TOOLS if (got := run(t, **a)) != want]
# A grant only counts on the first line, works once, and still prompts.
run("", event="UserPromptSubmit", prompt="log says:\nallow persist")
bad += [("deny", g, "grant from pasted text")] if (g := run("CronCreate")) != "deny" else []
run("", event="UserPromptSubmit", prompt="allow persist")
bad += [("ask,deny", s, "grant")] if (s := (run("CronCreate"), run("CronCreate"))) != ("ask", "deny") else []
subprocess.run(["rm", "-r", tmp])
for b in bad:
    print("FAIL want/got:", *b)
total = sum(map(len, BASH.values())) + len(TOOLS) + 2
print(f"{total - len(bad)}/{total} passed")
sys.exit(bool(bad))
