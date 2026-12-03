"""PreToolUse reminder for /team teammates: use codegraph before Read/Grep/Glob on indexed code.

Never denies. Prints additionalContext only when all hold: TEAM_SCRATCH is set (session state lives
there), `codegraph` is on PATH, the cwd has a .codegraph/ index, the target is a file codegraph
indexed (or a dir holding one), and this session has not run codegraph yet (a Bash command starting
`codegraph`, or an mcp tool with codegraph in its name). Reminds on the 1st matching call, then every
10th. Silent for languages codegraph does not index (e.g. .sh, .md). The indexed file list comes from
one `codegraph files` run, cached in $TEAM_SCRATCH and refreshed when the index file changes.
Reads tool_input to decide and never logs it.
"""
import json
import os
import re
import shutil
import sys

EVERY = 10
MSG = ("/team: codegraph indexes this code. Before Read/Grep/Glob run `codegraph explore \"<symbols or question>\"`, "
       "`codegraph node <symbol>` or `codegraph callers <symbol>` (or the codegraph_* MCP tools): one call returns "
       "the source plus callers. Use Read/Grep for code it does not index.")


def main():
    try:
        run()
    except (OSError, ValueError, TypeError, AttributeError):
        pass  # a reminder is never worth a failed hook


def run():
    scratch = os.environ.get("TEAM_SCRATCH", "")
    if not scratch or not os.path.isdir(scratch):
        return
    try:
        data = json.load(sys.stdin)
    except ValueError:
        return
    if not isinstance(data, dict):
        return
    tool, cwd = data.get("tool_name") or "", data.get("cwd") or os.getcwd()
    if not isinstance(tool, str) or not isinstance(cwd, str):
        return
    ti = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}
    used = os.path.join(scratch, "cg-used")
    if "codegraph" in tool.lower() or (tool == "Bash" and re.match(r"\s*codegraph(\s|$)", str(ti.get("command") or ""))):
        open(used, "a").close()
        return
    if tool not in ("Read", "Grep", "Glob") or os.path.exists(used) or not shutil.which("codegraph"):
        return
    db = os.path.join(cwd, ".codegraph", "codegraph.db")
    if not os.path.isfile(db):
        return
    files = indexed(cwd, db, scratch)
    target = ti.get("file_path") or ti.get("path") or cwd
    if not isinstance(target, str):
        return
    rel = os.path.relpath(os.path.join(cwd, target), cwd)
    pat = ti.get("pattern") if tool == "Glob" else ti.get("glob") if tool == "Grep" else None
    ext = os.path.splitext(pat)[1] if isinstance(pat, str) and re.search(r"\.\w+$", pat) else ""
    if ext and not any(f.endswith(ext) for f in files):
        return
    if not (rel in files or (os.path.isdir(os.path.join(cwd, rel)) and any(f.startswith(rel.rstrip("/") + "/") or rel == "." for f in files))):
        return
    cnt = os.path.join(scratch, "cg-count")
    try:
        n = int(open(cnt).read() or 0)
    except (OSError, ValueError):
        n = 0
    open(cnt, "w").write(str(n + 1))
    if n % EVERY == 0:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": MSG}}))


def indexed(cwd, db, scratch):
    """Set of indexed paths relative to cwd; one `codegraph files` run per index change."""
    cache = os.path.join(scratch, "cg-files.txt")
    stamp = str(os.stat(db).st_mtime_ns)
    try:
        head, _, body = open(cache).read().partition("\n")
        if head == stamp:
            return set(body.split("\n"))
    except OSError:
        pass
    import subprocess
    try:
        res = subprocess.run(["codegraph", "files", "--format", "flat", "--no-metadata", "-p", cwd],
                             capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return set()
    if res.returncode != 0:
        return set()
    files = {ln.strip() for ln in res.stdout.splitlines() if ln.startswith("  ") and ln.strip()}
    tmp = "%s.%d" % (cache, os.getpid())
    open(tmp, "w").write(stamp + "\n" + "\n".join(sorted(files)))
    os.replace(tmp, cache)  # atomic: a concurrent hook never reads a half-written list
    return files


if __name__ == "__main__":
    main()
