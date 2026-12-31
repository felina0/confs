#!/usr/bin/python3 -I
"""Claude Code guard. PreToolUse on every tool, plus UserPromptSubmit.

Prints a deny or ask decision, or nothing (normal permission flow continues).
This reads command TEXT. A script that builds a path or opens a socket at
runtime gets past it: the Bash sandbox or a container covers that.
GUARD_DEBUG=1 logs decisions to stderr.
"""
import glob
import json
import os
import re
import shlex
import subprocess
import sys
import time

HOME = os.path.realpath(os.environ["HOME"])
HOME_DIRS = [HOME, "/home/agent", "/home/roguh"]
PROJECT = os.path.realpath(os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd())
CLAUDE = f"{HOME}/.claude"
GRANT = f"{CLAUDE}/persist-guard.py-grant"
GRANT_SECONDS = 600

# Copied verbatim from the owner's list. Missing folders stay listed on purpose.
PRIVATE_NAME = re.compile(r"(?<![\w-])\.(ssh|gnupg|password-store)\b|tlatla", re.I)
PRIVATE = [f"{home_}/{p}" for home_ in HOME_DIRS for p in (
    "sync", "Dropbox", ".gnupg", ".ssh", ".claude", ".claude.json", ".mozilla",
    ".password-store", "private", ".local/", ".config", ".cache",
    ".local/share", ".pki")]
WORK = [PROJECT] + [f"{home_}/{p}" for home_ in HOME_DIRS for p in ["src", "pf"]]
# Claude's own working files, inside ~/.claude.
CLAUDE_OK = re.compile(re.escape(CLAUDE) + r"/(CLAUDE\.md$|(plugins|skills|hooks|plans)(/|$)"
                       r"|projects/[^/]+/(memory|[^/]+/tool-results)(/|$))")
SCRATCH = f"/tmp/claude-{os.getuid()}"
DEV_OK = {"/dev/null", "/dev/stdin", "/dev/stdout", "/dev/stderr", "/dev/zero", "/dev/urandom"}
# uv and pnpm hardlink packages out of these, so a match there means nothing.
HARDLINK_SKIP = {f"{HOME}/.cache", f"{HOME}/.local/share"}

SECRET_FILE = re.compile(
    r"(^|/)(\.env(\.(?!example|sample|template)[\w.-]+)?|\.netrc|\.npmrc|\.pypirc|\.git-credentials"
    r"|id_(rsa|dsa|ecdsa|ed25519)[^/]*|[^/]*\.(pem|key|p12|pfx|kdbx|jks|creds|nk)"
    r"|[^/]*credentials(\.\w+)?|secrets?\.(ya?ml|json|toml|env|txt)|\.(aws|kube|docker|azure)(/.*)?)$", re.I)
SECRET_VAR = re.compile(r"\$\{?\w*(TOKEN|SECRET|PASSWORD|PASSWD|API_?KEY|CREDENTIAL)", re.I)
SECRET_CMD = set("pass gopass gpg gpg2 secret-tool op bw vault keyctl ssh-add ssh-keygen "
                 "age sops printenv sudo su doas pkexec".split())
NET_CMD = set("curl wget http https httpie xh aria2c nc ncat netcat socat telnet ssh scp sftp rsync ftp "
              "nats nsc websocat wscat grpcurl mosquitto_pub mosquitto_sub kcat dig nslookup host ping "
              "traceroute nmap psql mysql mariadb redis-cli mongosh kubectl helm aws gcloud az terraform "
              "npx uvx bunx pnpx".split())
NET_CODE = re.compile(r"/dev/(tcp|udp)/|\b(urllib|requests\.|httpx|aiohttp|http\.client|socket\.|websockets?"
                      r"|nats\.|smtplib|ftplib|paramiko)|\bfetch\(|\bnet\.connect|require\(.(https?|net)\b", re.I)
WRAPPERS = set("env command builtin exec time nice ionice stdbuf nohup setsid timeout xargs watch then do "
               "else if while until ! {".split())
SHELLS = {"bash", "sh", "zsh", "fish", "dash", "eval"}
# Text these print or search is data, unless it holds a substitution.
TEXT_CMD = {"grep", "rg", "echo", "printf"}
LIST_ONLY = {"cd", "ls", "test", "[", "stat", "echo", "printf", "realpath", "readlink", "dirname", "basename"}
WATCHED = re.compile(r"(?<![\w./-])(git|gh|crontab|systemctl|docker|podman|"
                     + "|".join(sorted(NET_CMD | SECRET_CMD - {"pass", "op", "age", "su"})) + r")\s+\S")

GIT_READ = set("status log diff show blame ls-files ls-tree rev-parse rev-list shortlog describe cat-file "
               "grep merge-base name-rev diff-tree show-ref for-each-ref".split())
GIT_READ_RISKY = re.compile(r"^(--output|--ext-diff|--textconv|--filters|-O|--open-files-in-pager)")
GIT_LIST = {  # subcommand: the only arguments that keep it read-only
    "branch": r"-a|-r|-v|-vv|-l|--list|--all|--remotes|--show-current",
    "tag": r"-l|--list|-n\d*", "remote": r"-v|--verbose|get-url|origin|upstream",
    "stash": r"list|show|-p|stash@\{\d+\}", "worktree": r"list|--porcelain",
}
GIT_NEEDS_ARG = {"stash", "worktree"}  # bare `git stash` writes
NO_SIGN = re.compile(r"--no-gpg-sign|gpg-?sign\s*=?\s*(false|0|no|off)\b", re.I)
GH_READ = {
    "pr": {"view", "list", "diff", "checks", "status"}, "issue": {"view", "list", "status"},
    "repo": {"view", "list"}, "run": {"view", "list"}, "workflow": {"view", "list"},
    "release": {"view", "list"}, "label": {"list"},
    "search": {"code", "commits", "issues", "prs", "repos"},
}
READONLY_SUB = {
    "systemctl": {"status", "show", "cat", "is-active", "is-enabled", "is-failed", "list-units",
                  "list-timers", "list-unit-files"},
    "docker": {"ps", "images", "logs", "inspect", "version", "info"},
}
READONLY_SUB["podman"] = READONLY_SUB["docker"]
PERSIST_CMD = {"crontab", "at", "batch", "systemd-run", "docker-compose", "podman-compose", "loginctl"}
PERSIST_TOOL = re.compile(r"^(CronCreate|ScheduleWakeup|RemoteTrigger)$|outlook_(create|update|delete)_event"
                          r"|outlook_respond_to_event|outlook_set_vacation|_(create|update)_reminder|schedule_message")
MCP_READ = re.compile(r"__(?:\w+?_)?(get|list|search|read|find|filter|describe|query|guide|chart|follow)(_|$)"
                      r"|_search$|_get_|_list_|_read_")

found = []  # (severity, reason): 2 deny, 1 ask


def deny(why): found.append((2, why))
def ask(why): found.append((1, why))
def inside(path, root): return path == root or path.startswith(root.rstrip("/") + "/")


def persist(what):
    """Needs a typed `allow persist`, then still prompts. One use per grant."""
    try:
        fresh = time.time() - os.stat(GRANT).st_mtime < GRANT_SECONDS
        os.unlink(GRANT)
    except FileNotFoundError:
        fresh = False
    if fresh:
        ask(f"second check: {what} creates something that outlives this turn")
    else:
        deny(f"{what} creates a job, container, timer or event. Ask the owner first. "
             "They approve by sending a message whose first line is: allow persist")


def hardlinked_to_private(path):
    try:
        st = os.stat(path)
    except OSError:
        return False
    if st.st_nlink < 2 or not os.path.isfile(path):
        return False
    roots = [p for p in PRIVATE if p not in HARDLINK_SKIP and os.path.exists(p)]
    try:
        out = subprocess.run(["/usr/bin/find", *roots, "-samefile", path, "-print", "-quit"],
                             capture_output=True, text=True, timeout=5).stdout
    except subprocess.TimeoutExpired:
        ask(f"could not finish the hardlink check on {path}")
        return False
    return bool(out)


def check_path(raw, cwd, prog=""):
    raw = re.sub(r"^\$\{?HOME\}?|^~(?=/|$)", HOME, raw.replace("file://", ""))
    full = os.path.normpath(os.path.join(cwd, raw))
    full = re.sub(r"^//", "/", full)
    hits = glob.glob(full, include_hidden=True)[:200] if re.search(r"[*?\[]", full) else []
    for path in [re.split(r"[*?\[{]", full)[0].rstrip("/") or "/"] + hits if hits else [full]:
        for p in {path, os.path.realpath(path)}:
            check_resolved(p, prog)
        if hardlinked_to_private(path):
            deny(f"{path} is a hardlink to a private file")


def check_resolved(p, prog):
    if p in DEV_OK or p.startswith("/dev/fd") or (inside(p, SCRATCH) and not inside(p, HOME)):
        return
    if not any(inside(p, home_) for home_ in HOME_DIRS):
        top = "/" + p.split("/")[1]
        # A top folder that does not exist is a regex or a URL, not a path.
        if os.path.lexists(top) and not HOME.startswith(p.rstrip("/") + "/"):
            deny(f"{p} is outside $HOME")
        elif HOME.startswith(p.rstrip("/") + "/") and prog not in LIST_ONLY:
            ask(f"{p} contains private folders")
        return
    if SECRET_FILE.search(p):
        ask(f"{p} looks like a secrets file")
    if CLAUDE_OK.match(p):
        return
    if any(inside(p, d) for d in PRIVATE):
        deny(f"{p} is in a private folder")
    elif any(d.startswith(p + "/") for d in PRIVATE):
        if prog not in LIST_ONLY:
            ask(f"{p} contains private folders")
    elif not any(inside(p, w) for w in WORK):
        ask(f"{p} is in $HOME but outside this project, ~/src and ~/pf")


def check_paths_in(token, cwd, prog):
    if len(token) < 4096 and "\n" not in token and "://" not in token and not token.startswith("-"):
        check_path(token, cwd, prog)
    for m in re.findall(r"""(?:(?<![\w./}~*$-])|(?<=^-\w))((?:~|\$HOME|\$\{HOME\})?/[^\s"'`;|&()<>,:=]*)""", token):
        check_path(m, cwd, prog)


def check_git(args):
    text = " ".join(args)
    if NO_SIGN.search(text):
        return deny("git with signing turned off")
    while args and args[0].startswith("-"):
        if args[0] == "-C":
            args = args[2:]
        elif args[0] in ("--no-pager", "-P", "--version"):
            args = args[1:]
        else:
            return ask(f"git global option {args[0]}")
    if not args:
        return
    sub, rest = args[0], args[1:]
    if sub == "push" and any(re.match(r"--force|-\w*f|--mirror|--delete|-d$|\+|:", a) for a in rest):
        return deny("git push that forces or deletes")
    if sub in GIT_READ and not any(GIT_READ_RISKY.match(a) for a in rest):
        return
    if sub in GIT_LIST and all(re.fullmatch(GIT_LIST[sub], a) for a in rest) and (rest or sub not in GIT_NEEDS_ARG):
        return
    ask(f"git {sub} is not on the read-only list")


def check_gh(args):
    if not args or args == ["--version"]:
        return
    if args[0] == "api":
        writes = any(re.match(r"-[fF]|--(raw-)?field|--input", a) for a in args)
        method = re.search(r"(?:-X|--method)[ =]?(\w+)", " ".join(args))
        if writes or (method and method[1].upper() != "GET") or "graphql" in args or "://" in " ".join(args):
            ask("gh api call that is not a plain GET")
    elif not (len(args) > 1 and args[1] in GH_READ.get(args[0], ())):
        ask(f"gh {' '.join(args[:2])} is not on the read-only list")


def check_segment(words, cwd):
    """One simple command. Returns the cwd that later segments see."""
    while words and (re.match(r"\w+=", words[0]) or os.path.basename(words[0]) in WRAPPERS):
        if re.match(r"GIT_|GH_|LD_|PATH=", words[0]):
            ask(f"sets {words[0].split('=')[0]}")
        check_paths_in(words[0].partition("=")[2], cwd, "")
        wrapper = os.path.basename(words.pop(0))
        if wrapper in ("nohup", "setsid"):
            ask(f"{wrapper} leaves a process running")
        while wrapper in WRAPPERS and words and re.match(r"-|\d+[smhd]?$", words[0]):
            words.pop(0)
        if wrapper == "env" and not words:
            ask("env prints every variable, tokens included")
    if not words:
        return cwd
    prog, args = os.path.basename(words[0]), words[1:]
    if "$" in prog or "`" in prog:
        ask("the program name is computed at runtime")
    if words[0].startswith(("~", "$HOME", HOME)):
        check_path(words[0], cwd, prog)
    if prog == "git":
        check_git(args)
    elif prog == "gh":
        check_gh(args)
    elif prog in NET_CMD:
        ask(f"{prog} uses the network")
    elif prog in SECRET_CMD:
        ask(f"{prog} touches secrets or privileges")
    elif prog in PERSIST_CMD:
        persist(prog)
    elif prog in READONLY_SUB:
        sub = next((a for a in args if not a.startswith("-")), "")
        if sub and sub not in READONLY_SUB[prog]:
            persist(f"{prog} {sub}")
    elif prog in SHELLS:
        for a in args:
            if " " in a:
                check_bash(a, cwd)
    for a in args:
        check_paths_in(a, cwd, prog)
        nested = "$(" in a or "`" in a
        if prog not in SHELLS | {"git", "gh"} and (nested or prog not in TEXT_CMD) and WATCHED.search(a):
            ask("a watched command is inside a quoted string")
    if prog == "cd":
        target = re.sub(r"^\$\{?HOME\}?|^~", HOME, args[0]) if args else HOME
        return os.path.normpath(os.path.join(cwd, target))
    return cwd


def check_bash(command, cwd):
    if NET_CODE.search(command):
        ask("the command contains network code")
    if SECRET_VAR.search(command):
        ask("the command reads a token or password variable")
    if PRIVATE_NAME.search(command):
        ask("the command names a private folder")
    try:
        lex = shlex.shlex(re.sub(r"\\\n", " ", command).replace("\n", " ; ").replace("`", " ` "), posix=True, punctuation_chars=";|&()<>")
        lex.whitespace_split, lex.commenters = True, ""
        tokens = list(lex)
    except ValueError:
        return ask("the command does not parse")
    words = []
    for t in tokens + [";"]:
        if t and set(t) <= set(";|&()`"):
            cwd = check_segment(words, cwd) if words else cwd
            words = []
        elif not (t and set(t) <= set("<>&")):  # redirect targets stay as arguments
            words.append(t)


def check_tool(tool, args, cwd):
    if PERSIST_TOOL.search(tool) or (tool == "Skill" and args.get("skill") in ("schedule", "loop")):
        persist(tool)
    elif tool in ("Bash", "Monitor"):
        check_bash(args.get("command") or "", cwd)
        if args.get("dangerouslyDisableSandbox"):
            ask("runs outside the sandbox")
        if args.get("allowed_domains"):
            ask(f"wants network access to {args['allowed_domains']}")
    elif tool in ("WebFetch", "WebSearch"):
        ask(f"{tool} sends a request: {args.get('url') or args.get('query')}")
    elif tool.startswith("mcp__"):
        if not MCP_READ.search(tool):
            ask(f"{tool} may change something in a connected service")
        for f in args.get("files") or []:
            if isinstance(f, dict) and f.get("path"):
                check_path(f["path"], cwd)
    else:
        for key in ("file_path", "notebook_path", "path"):
            if args.get(key):
                check_path(args[key], cwd)
        if tool == "Glob" and args.get("pattern"):
            check_path(args["pattern"], args.get("path") or cwd)
        target = os.path.realpath(args.get("file_path") or "/")
        if tool in ("Write", "Edit") and re.match(re.escape(CLAUDE) + r"/(hooks|plugins|skills|CLAUDE)", target):
            ask("changes Claude's own rules")


def main():
    data = json.load(sys.stdin)
    if data.get("hook_event_name") == "UserPromptSubmit":
        if (data.get("prompt") or "").strip().split("\n")[0].strip().lower() == "allow persist":
            os.makedirs(os.path.dirname(GRANT), exist_ok=True)
            open(GRANT, "w").close()
        return
    check_tool(data["tool_name"], data.get("tool_input") or {}, data.get("cwd") or PROJECT)
    if os.environ.get("GUARD_DEBUG"):
        print(found, file=sys.stderr)
    if found:
        level = max(s for s, _ in found)
        why = "; ".join(dict.fromkeys(r for s, r in found if s == level))
        print(json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse", "permissionDecision": "deny" if level == 2 else "ask",
            "permissionDecisionReason": f"guard: {why}"}}))


if __name__ == "__main__":
    main()
