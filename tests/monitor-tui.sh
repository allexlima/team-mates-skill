#!/usr/bin/env bash
# tests/monitor-tui.sh — the status --json contract and the TUI monitor (scripts/monitor_tui.py).
# All headless: a stub cmux on PATH, a scratch TEAM_REG_DIR and HOME, a synthetic registry, run dir,
# worktree and transcript. Nothing touches real panes.
#   J*  status --json: the one document the TUI reads (joined registry fields, parsed tasks, live state)
#   U*  the summary's `unassigned` count, shared by the classic monitor and the TUI
#   P*  monitor_tui.py: its stdlib layer (--selftest), and a Textual render + key/screen walk when Textual is installed
#   X*  all teammates finished: the TUI's exit 4 closes the pane (stub TUI, real pty)
#   T*  the Textual chain in _st_tui_pick: python3, uv (pip-index bridge), classic with a one-line reason
#   W*  status --watch picks the classic monitor when TEAM_MONITOR_UI=classic
# USAGE:  bash tests/monitor-tui.sh
set -uo pipefail

TEAM_SH="${TEAM_SH:-$(cd "$(dirname "$0")/.." && pwd)/skills/team/scripts/team.sh}"
TUI="$(dirname "$TEAM_SH")/monitor_tui.py"
LIB="$(dirname "$TEAM_SH")/lib/status.sh"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fails=0; passes=0
# A portable timeout: GNU `timeout` is absent from a stock macOS PATH.
tmo() {
  if command -v timeout >/dev/null 2>&1; then timeout "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$@"
  else perl -e 'my $s = shift; my $p = fork; if (!$p) { exec @ARGV or exit 127 }
    $SIG{ALRM} = sub { kill 15, $p; waitpid $p, 0; exit 124 }; alarm $s; waitpid $p, 0; exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$@"
  fi
}
pass() { echo "PASS  $1"; passes=$((passes+1)); }
fail() { echo "FAIL  $1${2:+ — $2}"; fails=$((fails+1)); }
unset TEAM_MEMBER NO_COLOR TEAM_FORCE_COLOR TEAM_COLS TEAM_MONITOR_UI

mkdir -p "$W/bin" "$W/reg" "$W/home"; chmod 700 "$W/reg"
cat > "$W/bin/cmux" <<'SH'
#!/usr/bin/env bash
case "$1" in
  ping) echo PONG ;;
  --version) echo "cmux 0.65.0 (1) stub" ;;
  identify)
    surf=""; prev=""; for a; do [ "$prev" = "--surface" ] && surf="$a"; prev="$a"; done
    [ -n "${CMUX_CALLS:-}" ] && echo "identify $surf" >> "$CMUX_CALLS"
    case " ${CMUX_NULL_REFS:-} " in *" $surf "*) echo '{"caller":null}'; exit 0 ;; esac
    case " ${CMUX_GONE_REFS:-} " in
      *" $surf "*) echo '{"caller":{"pane_ref":null}}' ;;
      *) echo "{\"caller\":{\"pane_ref\":\"pane:$surf\",\"surface_ref\":\"${surf:-surface:lead}\"}}" ;;
    esac ;;
  list-panes) echo '{"panes":[]}' ;;
  list-notifications) echo '[]' ;;
  *) true ;;
esac
SH
chmod +x "$W/bin/cmux"
export PATH="$W/bin:$PATH" HOME="$W/home" TEAM_REG_DIR="$W/reg" CMUX_WORKSPACE_ID=ws-test CMUX_SURFACE_ID=surface:lead

G="$W/repo"; mkdir -p "$G"; git -C "$G" init -q
git -C "$G" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
RUN="$G/.team/runs/2026-11-18-j1"; mkdir -p "$RUN/reports" "$RUN/status" "$RUN/prompts"
git -C "$G" worktree add -q -b team/j1-api "$G/.team/worktrees/j1-api" HEAD
cat > "$RUN/tasks.md" <<'T'
j1-api — model: sonnet — spec: new
- [x] T1 j1-api: design the retry policy — owns: src/retry.py — needs: -
- [ ] T2 j1-api: implement retry — owns: src/retry.py — needs: T1
- [ ] T3 any: load-test it — owns: read-only — needs: T1
- [ ] T4 j1-ui: show retries — owns: web/r.tsx — needs: T2
- [x] T5 j1-sec: threat model — owns: read-only — needs: -
T
printf 'T2: implementing backoff · 45%%\n' > "$RUN/status/api.txt"
printf 'T3: load test · 10%%\n' > "$RUN/status/ui.txt"
printf 'FINDINGS: x\nPARALLELISM: 2\nhttps://github.com/acme/app/pull/12\n' > "$RUN/reports/sec.md"
S1=11111111-2222-3333-4444-555555555555
{
  echo "cmux surface:3 pane j1-api sonnet - $RUN $G live $S1 $G/.team/worktrees/j1-api"
  echo "cmux surface:4 pane j1-ui sonnet - $RUN $G live 22222222-2222-3333-4444-555555555555 $G/a dir with spaces"
  echo "cmux surface:5 pane j1-sec opus - $RUN $G finished 33333333-2222-3333-4444-555555555555 $G"
  echo "cmux surface:7 dash j1-monitor - - - $G live - -"
} > "$W/reg/team-j1.tabs"

json=$(cd "$G" && bash "$TEAM_SH" status --json j1 2>/dev/null)
# ═══ J1 — status --json is one valid document with the summary, teammates and tasks ═══
check=$(python3 -I - "$json" "$G" "$S1" <<'PY'
import json, sys
d = json.loads(sys.argv[1]); G, S1 = sys.argv[2], sys.argv[3]
bad = []
m = {t["title"]: t for t in d["teammates"]}
if d.get("version") != 1: bad.append("version")
if set(m) != {"j1-api", "j1-ui", "j1-sec"}: bad.append(f"titles={sorted(m)} (the dash monitor must be left out)")
a = m.get("j1-api", {})
if a.get("session_id") != S1 or a.get("branch") != "team/j1-api" or a.get("task") != "T2" or a.get("pct") != 45:
    bad.append(f"api={a}")
if a.get("step") != "T2: implementing backoff": bad.append(f"step={a.get('step')!r} (the % suffix is stripped)")
if m.get("j1-ui", {}).get("cwd") != G + "/a dir with spaces": bad.append(f"ui cwd={m.get('j1-ui', {}).get('cwd')!r}")
if m.get("j1-sec", {}).get("state") != "FINISHED" or not m["j1-sec"].get("report"): bad.append("sec finished+report")
t = {x["id"]: x for x in d["tasks"]}
if t.get("T2", {}).get("scope") != "implement retry" or t["T2"].get("owns") != "src/retry.py" or t["T2"].get("needs") != ["T1"]:
    bad.append(f"T2={t.get('T2')}")
if not t["T2"]["ready"] or t["T4"]["ready"]: bad.append("ready flags")
s = d["summary"]
if (s["done"], s["total"], s["prs"]) != (2, 5, 1): bad.append(f"summary={s}")
if d["prs"] != ["https://github.com/acme/app/pull/12"]: bad.append(f"prs={d['prs']}")
print("; ".join(bad))
PY
)
[ -z "$check" ] && pass "J1: status --json joins registry fields (session, cwd with spaces, branch) and parses tasks (scope, owns, needs, ready)" \
  || fail "J1: status --json contract" "$check"

# ═══ J4 — a live surface (compact `cmux identify` JSON) is WORKING; a null pane_ref is DEAD ═══
st=$(cd "$G" && CMUX_GONE_REFS=surface:4 bash "$TEAM_SH" status --json j1 2>/dev/null \
  | python3 -I -c 'import json,sys; m={t["title"]: t["state"] for t in json.load(sys.stdin)["teammates"]}; print(m["j1-api"], m["j1-ui"])')
[ "$st" = "WORKING DEAD" ] && pass "J4: compact identify JSON: live surface is WORKING, null pane_ref is DEAD" \
  || fail "J4: cmux identify parse" "$st"

# ═══ B1 — no task lines, one of three finished, nobody reports a %: the classic bar and json bar_pct agree (33) ═══
RUN2="$G/.team/runs/2026-11-18-j2"; mkdir -p "$RUN2/reports" "$RUN2/status"
printf 'FINDINGS: x\nPARALLELISM: none\n' > "$RUN2/reports/c.md"
{ echo "cmux surface:13 pane j2-a sonnet - $RUN2 $G live - -"; echo "cmux surface:14 pane j2-b sonnet - $RUN2 $G live - -"
  echo "cmux surface:15 pane j2-c sonnet - $RUN2 $G finished - -"; } > "$W/reg/team-j2.tabs"
cpct=$(cd "$G" && LC_ALL=en_US.UTF-8 TEAM_COLS=100 bash "$TEAM_SH" status j2 2>/dev/null | grep -oE '[0-9]+%' | head -1)
jpct=$(cd "$G" && bash "$TEAM_SH" status --json j2 2>/dev/null | python3 -I -c 'import json,sys; s=json.load(sys.stdin)["summary"]; print(s["bar_pct"], s["bar_est"])')
[ "$cpct" = "33%" ] && [ "$jpct" = "33 False" ] && pass "B1: classic bar $cpct = json bar_pct (the TUI renders it verbatim)" \
  || fail "B1: bar % mismatch" "classic=$cpct json=$jpct"

# ═══ J5 — `"caller": null` is UNKNOWN (what _alive/reap treat as alive), not DEAD ═══
st=$(cd "$G" && CMUX_NULL_REFS=surface:4 bash "$TEAM_SH" status --json j1 2>/dev/null \
  | python3 -I -c 'import json,sys; m={t["title"]: t["state"] for t in json.load(sys.stdin)["teammates"]}; print(m["j1-ui"])')
[ "$st" = UNKNOWN ] && pass "J5: a null caller leaves the row UNKNOWN, matching _alive" || fail "J5: null caller" "$st"

# ═══ J7 — one refresh asks cmux identify once per teammate surface (the probe), not again per row ═══
CMUX_CALLS="$W/calls"; : > "$CMUX_CALLS"
(cd "$G" && CMUX_CALLS="$CMUX_CALLS" bash "$TEAM_SH" status --json j1 >/dev/null 2>&1)
got=$(grep 'surface:' "$CMUX_CALLS" | sort | uniq -c | awk '{print $1 "x" $3}' | tr '\n' ' ')
[ "$got" = "1xsurface:3 1xsurface:4 " ] && pass "J7: status --json identifies each live teammate surface exactly once per refresh (finished ones not at all)" \
  || fail "J7: identify calls per refresh" "$got"

# ═══ J6 — a `gating <sha>` status line is state GATING with gate_sha, end to end through team.sh ═══
printf 'T3: gating 9f8e7d6 · 90%%\n' > "$RUN/status/ui.txt"
st=$(cd "$G" && bash "$TEAM_SH" status --json j1 2>/dev/null \
  | python3 -I -c 'import json,sys; m={t["title"]: t for t in json.load(sys.stdin)["teammates"]}["j1-ui"]; print(m["state"], m["gate_sha"])')
printf 'T3: load test · 10%%\n' > "$RUN/status/ui.txt"
[ "$st" = "GATING 9f8e7d6" ] && pass "J6: status --json reports GATING and gate_sha for a teammate inside a gate" || fail "J6: gating state" "$st"

# ═══ J2 — the same counts as the classic frame (one parser, two outputs) ═══
frame=$(cd "$G" && LC_ALL=en_US.UTF-8 TEAM_COLS=100 bash "$TEAM_SH" status j1 2>/dev/null)
grep -q 'j1 · 2/5 tasks' <<<"$frame" && pass "J2: classic frame and status --json agree on 2/5 tasks" || fail "J2: classic frame counts" "$frame"

# ═══ J3 — no registry: exit 3, nothing on stdout ═══
out=$(cd "$G" && bash "$TEAM_SH" status --json nosuchteam 2>/dev/null); rc=$?
[ "$rc" = 3 ] && [ -z "$out" ] && pass "J3: status --json on an unknown team exits 3 with no output" || fail "J3: unknown team" "rc=$rc out=$out"

# ═══ U1 — an `any` task a live teammate names on its status line is not unassigned ═══
un=$(python3 -I -c 'import json,sys; print(json.loads(sys.argv[1])["summary"]["unassigned"])' "$json")
[ "$un" = 0 ] && pass "U1: T3 (any, ready) claimed by ui's status line 'T3: ...' does not count as unassigned" \
  || fail "U1: claimed any task counted as unassigned" "unassigned=$un"
printf 'T2: implementing backoff · 50%%\n' > "$RUN/status/ui.txt"   # ui no longer names T3
un=$(cd "$G" && bash "$TEAM_SH" status --json j1 | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["summary"]["unassigned"])')
[ "$un" = 1 ] && pass "U2: once nobody names T3, the ready any task is unassigned again" || fail "U2: unclaimed any task" "unassigned=$un"

# ═══ P1 — the TUI's stdlib layer: forecast, history, transcript reader ═══
st=$(python3 -I "$TUI" --selftest 2>&1); rc=$?
[ "$rc" = 0 ] && pass "P1: monitor_tui.py --selftest ($(grep -c '^PASS' <<<"$st") checks: forecast, history, transcript)" \
  || fail "P1: monitor_tui.py --selftest" "$(grep FAIL <<<"$st")"

# ═══ P2 — Textual render of the live fixture: header, a card, the backlog (skips without Textual) ═══
# The TUI runs under python3 when it can import Textual, else under `uv run --script` (the PEP 723 header
# pins Textual: the same path status.sh takes). TEAM_REQUIRE_TUI=1 (CI) turns "neither" into a failure.
TUIRUN=()
if python3 -c 'import textual' 2>/dev/null; then TUIRUN=(python3 "$TUI")
elif command -v uv >/dev/null 2>&1; then TUIRUN=(uv run --quiet --script "$TUI"); fi
if [ "${#TUIRUN[@]}" = 0 ] && [ "${TEAM_REQUIRE_TUI:-}" = 1 ]; then
  fail "P2: TEAM_REQUIRE_TUI=1 but neither Textual nor uv is available" "the render and walk tests cannot run"
fi
if [ "${#TUIRUN[@]}" -gt 0 ]; then
  mkdir -p "$HOME/.claude/projects/-fx"
  printf '%s\n' '{"type":"assistant","timestamp":"2026-11-18T10:00:00Z","message":{"id":"m1","usage":{"input_tokens":1,"cache_read_input_tokens":99000,"output_tokens":5},"content":[{"type":"tool_use","id":"u1","name":"Bash","input":{"command":"pytest -q"}}]}}' \
    > "$HOME/.claude/projects/-fx/$S1.jsonl"
  (cd "$G" && tmo 120 "${TUIRUN[@]}" --team j1 --team-sh "$TEAM_SH" --screenshot "$W/shot.svg" --size 140x40 >/dev/null 2>&1)
  txt=$(python3 -I -c 'import html,re,sys; print(html.unescape(re.sub(r"<[^>]+>", "", open(sys.argv[1]).read())).replace("\xa0"," "))' "$W/shot.svg" 2>/dev/null)
  miss=
  for want in 'TEAM-MATES' 'j1' 'api' 'T2' 'Backlog' 'implement retry' 'pytest -q' 'ctx 50%'; do
    grep -qF -- "$want" <<<"$txt" || miss+=" [$want]"
  done
  [ -z "$miss" ] && pass "P2: the TUI renders the live team: header, cards, backlog, and the tool in flight + context from the transcript" \
    || fail "P2: TUI render" "missing:$miss"
  # P4: every screen and key once (details + its tabs, help, theme, refresh, show), on the demo and the live fixture.
  wd=$(tmo 120 "${TUIRUN[@]}" --demo --walk 2>&1); wdrc=$?
  wl=$(cd "$G" && tmo 120 "${TUIRUN[@]}" --team j1 --team-sh "$TEAM_SH" --walk 2>&1); wlrc=$?
  [ "$wdrc" = 0 ] && [ "$wlrc" = 0 ] && pass "P4: the TUI walks every screen and key without a crash (demo + live fixture)" \
    || fail "P4: TUI walk" "demo rc=$wdrc $(tail -2 <<<"$wd" | tr '\n' ' ') live rc=$wlrc $(tail -2 <<<"$wl" | tr '\n' ' ')"
  ls "$RUN/monitor/history.jsonl" >/dev/null 2>&1 && pass "P3: the TUI keeps its history in <run>/monitor/history.jsonl" || fail "P3: history file" "none"
else
  echo "SKIP  P2/P3: Textual is not installed (pip install textual)"
fi

# ═══ X1 — all teammates finished: the TUI exits 4, the status pane closes its own surface ═══
# A stub monitor_tui.py that exits 4 (what the real one does after the grace period) in a copy of the
# skill, a stub uv that runs it, a real pty (the TUI is picked for terminals only), and the stub cmux
# logging close-surface. An exit of 0 or 5 must close nothing.
SK="$W/skill"; cp -R "$(dirname "$TEAM_SH")/.." "$SK" 2>/dev/null
mkdir -p "$W/xbin"
printf '#!/usr/bin/env bash\nwhile [ "$1" != --script ]; do shift; done; shift; exec python3 "$@"\n' > "$W/xbin/uv"; chmod +x "$W/xbin/uv"
sed 's|^  \*) true ;;|  close-surface) echo "$*" >> "$CMUX_LOG" ;;\n  *) true ;;|' "$W/bin/cmux" > "$W/xbin/cmux"; chmod +x "$W/xbin/cmux"
x1() {   # x1 <exit code of the stub TUI> -> prints what cmux saw
  printf 'import sys\nsys.exit(0 if "--help" in sys.argv else %s)\n' "$1" > "$SK/scripts/monitor_tui.py"; : > "$W/cmux.log"
  (cd "$G" && CMUX_LOG="$W/cmux.log" PATH="$W/xbin:$PATH" TEAM_MONITOR_UI=auto tmo 30 python3 -c '
import pty, sys
sys.exit(pty.spawn(["bash", sys.argv[1], "status", "--watch", "j1"]) >> 8)' "$SK/scripts/team.sh" >/dev/null 2>&1)
  cat "$W/cmux.log"
}
if [ -d "$SK/scripts" ]; then
  out4=$(x1 4); out0=$(x1 0)
  [ "$out4" = "close-surface --force --surface surface:lead" ] && [ -z "$out0" ] \
    && pass "X1: exit 4 (all finished) closes the monitor's own surface; exit 0 closes nothing" \
    || fail "X1: exit-4 auto-close" "exit4=[$out4] exit0=[$out0]"
fi

# ═══ T* — the Textual chain: python3 -> uv (pip-index bridge) -> classic, with a one-line reason ═══
mkdir -p "$W/stub"
cat > "$W/stub/python3" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"import textual"*) [ -n "${STUB_TEXTUAL:-}" ] || exit 1; echo "$STUB_TEXTUAL" ;;
  "-m pip --version") exit "${STUB_PIP_RC:-0}" ;;
  "-m pip config get global.index-url") echo "${STUB_PIP_URL:-}" ;;
  *) exec /usr/bin/env python3 "$@" ;;
esac
SH
cat > "$W/stub/uv" <<'SH'
#!/usr/bin/env bash
echo "uv $*|UV_DEFAULT_INDEX=${UV_DEFAULT_INDEX-unset}" >> "$UVLOG"
echo "Failed to fetch: https://user:SECRET@idx.example/simple/textual/ Connection refused" >&2
case "$*" in *--offline*) exit "${STUB_UV_OFFLINE_RC:-1}" ;; esac
exit "${STUB_UV_RC:-0}"
SH
chmod +x "$W/stub/python3" "$W/stub/uv"
# pick <env assignments...> -> "rc|first word of _ST_TUI|why|fix", plus the stdout+stderr in $W/pick.out
pick_run() {
  (cd "${PICK_CWD:-$W/cwd}" && env -i HOME="$W/home" PATH="$W/stub:/usr/bin:/bin" UVLOG="$W/uv.log" "$@" bash -c '
    here=${PICK_HERE:-$(dirname "$1")}; . "$2"; _st_tui_pick; rc=$?
    echo "rc=$rc tui=${_ST_TUI[0]:-} why=$_ST_WHY fix=$_ST_FIX"' _ "$TEAM_SH" "$LIB") > "$W/pick.out" 2>&1
  cat "$W/pick.out"
}
mkdir -p "$W/cwd/sub"; : > "$W/uv.log"
o=$(pick_run STUB_TEXTUAL=8.2.8)
case $o in *"rc=0 tui=python3"*) pass "T1: Textual importable -> python3 runs the TUI, uv never called" ;; *) fail "T1" "$o" ;; esac
[ ! -s "$W/uv.log" ] || fail "T1b: uv ran although Textual was importable" "$(cat "$W/uv.log")"
rm -f "$W/stub/uv.off"; mv "$W/stub/uv" "$W/uv.hide"
o=$(pick_run)
case $o in *"rc=1"*"Textual is not installed and uv was not found"*"install uv"*) pass "T2: no Textual and no uv -> classic, reason and fix named" ;; *) fail "T2" "$o" ;; esac
o=$(pick_run STUB_TEXTUAL=9.0.0)
case $o in *"rc=1"*"Textual 9.0.0 is installed but the TUI needs Textual 1-8, and uv was not found"*'textual>=1,<9'*) pass "T2b: Textual outside 1-8 and no uv -> classic, the version named" ;; *) fail "T2b" "$o" ;; esac
mv "$W/uv.hide" "$W/stub/uv"
: > "$W/uv.log"; o=$(pick_run STUB_UV_OFFLINE_RC=0)
case $o in *"rc=0 tui=uv"*) pass "T3: uv with a warm cache runs the TUI" ;; *) fail "T3" "$o" ;; esac
case $o in *installing*) fail "T3b: a cached run must not print the install line" "$o" ;; *) pass "T3b: a cached run prints nothing" ;; esac
: > "$W/uv.log"; o=$(pick_run STUB_UV_RC=2)
case $o in *"installing textual"*"rc=1"*"could not install textual: network/index error"*"UV_DEFAULT_INDEX"*) pass "T4: uv cannot fetch -> one install line, then classic with reason and hint" ;; *) fail "T4" "$o" ;; esac
case $o in *Failed*|*Connection*|*SECRET*) fail "T4b: uv's stderr leaked into the pane" "$o" ;; *) pass "T4b: uv's stderr stays out of the pane" ;; esac
: > "$W/uv.log"; o=$(pick_run STUB_UV_OFFLINE_RC=0 PIP_INDEX_URL=https://user:SECRET@idx.example/simple)
grep -q 'UV_DEFAULT_INDEX=https://user:SECRET@idx.example/simple' "$W/uv.log" \
  && pass "T5: no uv index config -> PIP_INDEX_URL is passed to uv as UV_DEFAULT_INDEX" || fail "T5" "$(cat "$W/uv.log")"
case $o in *SECRET*|*idx.example*) fail "T5b: the index URL was printed" "$o" ;; *) pass "T5b: the index URL never appears in output" ;; esac
: > "$W/uv.log"; pick_run STUB_UV_OFFLINE_RC=0 STUB_PIP_URL=https://pipcfg.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=https://pipcfg.example/simple' "$W/uv.log" \
  && pass "T6: else pip's configured index is bridged" || fail "T6" "$(cat "$W/uv.log")"
: > "$W/uv.log"; pick_run STUB_UV_OFFLINE_RC=0 STUB_PIP_RC=1 STUB_PIP_URL=https://pipcfg.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=unset' "$W/uv.log" && pass "T7: pip absent -> nothing bridged, no error" || fail "T7" "$(cat "$W/uv.log")"
: > "$W/uv.log"; pick_run STUB_UV_OFFLINE_RC=0 UV_INDEX_URL=https://mine.example/simple PIP_INDEX_URL=https://pip.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=unset' "$W/uv.log" && pass "T8: uv's own UV_INDEX_URL wins over pip's index" || fail "T8" "$(cat "$W/uv.log")"
mkdir -p "$W/home/.config/uv"; : > "$W/home/.config/uv/uv.toml"
: > "$W/uv.log"; pick_run STUB_UV_OFFLINE_RC=0 PIP_INDEX_URL=https://pip.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=unset' "$W/uv.log" && pass "T9: a uv.toml wins over pip's index" || fail "T9" "$(cat "$W/uv.log")"
rm -rf "$W/home/.config"
: > "$W/uv.log"; pick_run STUB_UV_OFFLINE_RC=0 UV_CONFIG_FILE="$W/corp.toml" PIP_INDEX_URL=https://pip.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=unset' "$W/uv.log" && pass "T9b: UV_CONFIG_FILE wins over pip's index" || fail "T9b" "$(cat "$W/uv.log")"
# uv finds project config from the SCRIPT's directory upward, not the cwd (live check, uv 0.12.10:
# with the script under a dir holding uv.toml the dead index 127.0.0.1:9 was contacted; with only the cwd holding it, never).
mkdir -p "$W/proj/scripts"; : > "$W/proj/scripts/monitor_tui.py"
printf '[[index]]\nurl = "http://127.0.0.1:9/simple"\ndefault = true\n' > "$W/proj/uv.toml"
: > "$W/uv.log"; pick_run PICK_HERE="$W/proj/scripts" STUB_UV_OFFLINE_RC=0 PIP_INDEX_URL=https://pip.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=unset' "$W/uv.log" && pass "T9c: a uv.toml above the script wins over pip's index" || fail "T9c" "$(cat "$W/uv.log")"
rm -f "$W/proj/uv.toml"
printf '[[tool.uv.index]]\nurl = "https://proj.example/simple"\ndefault = true\n' > "$W/proj/pyproject.toml"
: > "$W/uv.log"; pick_run PICK_HERE="$W/proj/scripts" STUB_UV_OFFLINE_RC=0 PIP_INDEX_URL=https://pip.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=unset' "$W/uv.log" && pass "T9d: a pyproject [[tool.uv.index]] above the script wins over pip's index" || fail "T9d" "$(cat "$W/uv.log")"
printf '[tool.uvicorn]\nx = 1\n' > "$W/proj/pyproject.toml"
: > "$W/uv.log"; pick_run PICK_HERE="$W/proj/scripts" STUB_UV_OFFLINE_RC=0 PIP_INDEX_URL=https://pip.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=https://pip.example/simple' "$W/uv.log" && pass "T9e: [tool.uvicorn] is not uv config; the bridge still runs" || fail "T9e" "$(cat "$W/uv.log")"
rm -f "$W/proj/pyproject.toml"
printf '[[index]]\nurl = "http://127.0.0.1:9/simple"\ndefault = true\n' > "$W/cwd/uv.toml"
: > "$W/uv.log"; pick_run STUB_UV_OFFLINE_RC=0 PIP_INDEX_URL=https://pip.example/simple >/dev/null
grep -q 'UV_DEFAULT_INDEX=https://pip.example/simple' "$W/uv.log" && pass "T9f: a uv.toml only in the cwd is not read by uv for --script; the bridge runs" || fail "T9f" "$(cat "$W/uv.log")"
rm -f "$W/cwd/uv.toml"
# T10: parse the PEP 723 block (the spec's reference regex) as TOML; textual must carry one == / === specifier.
t10=$(python3 -I - "$TUI" <<'PY' 2>&1
import re, sys
try:
    import tomllib
    try:
        from packaging.requirements import Requirement
    except ImportError:
        from pip._vendor.packaging.requirements import Requirement
except ImportError as e:
    print(f"SKIP {e}"); sys.exit(0)
RX = r"(?m)^# /// (?P<type>[a-zA-Z0-9-]+)$\s(?P<content>(^#(| .*)$\s)+)^# ///$"
def pinned(src):
    m = [m for m in re.finditer(RX, src) if m.group("type") == "script"]
    if len(m) != 1:
        return False
    toml = "".join(l[2:] if l.startswith("# ") else l[1:] for l in m[0].group("content").splitlines(keepends=True))
    reqs = [Requirement(d) for d in tomllib.loads(toml).get("dependencies", [])]
    tx = [r for r in reqs if r.name.lower() == "textual"]
    return len(tx) == 1 and len(tx[0].specifier) == 1 and next(iter(tx[0].specifier)).operator in ("==", "===") \
        and "*" not in str(tx[0].specifier)
fake = lambda dep: f'# /// script\n# dependencies = ["{dep}"]\n# ///\n'
assert not pinned(fake("textual>=1,<9")) and not pinned(fake("textual==8.*")) and pinned(fake("textual === 8.2.8"))
print("OK" if pinned(open(sys.argv[1]).read()) else "NOT PINNED")
PY
)
case $t10 in OK) pass "T10: the PEP 723 header pins textual to one exact version" ;; SKIP*) pass "T10: skipped ($t10)" ;; *) fail "T10: header pin" "$t10" ;; esac
# A TUI that exits with an unexpected code: the pane says why (pty, so stdout is a terminal).
if [ -d "$SK/scripts" ]; then
  printf 'import sys\nsys.exit(0 if "--help" in sys.argv else 3)\n' > "$SK/scripts/monitor_tui.py"
  o=$(cd "$G" && PATH="$W/xbin:$PATH" TEAM_MONITOR_UI=auto tmo 8 python3 -c '
import pty, sys
pty.spawn(["bash", sys.argv[1], "status", "--watch", "j1"])' "$SK/scripts/team.sh" 2>&1 | tr -d '\r')
  case $o in *"monitor: TUI unavailable (the TUI stopped with exit code 3); using text monitor. Fix: run it by hand to see the error: "*"monitor_tui.py --team j1. See"*) pass "T11: a crashing TUI -> one line naming the exit code" ;; *) fail "T11" "$(printf '%s' "$o" | head -c 300)" ;; esac
  o=$(cd "$G" && PATH="$W/xbin:$PATH" TEAM_MONITOR_UI=classic tmo 6 python3 -c '
import pty, sys
pty.spawn(["bash", sys.argv[1], "status", "--watch", "j1"])' "$SK/scripts/team.sh" 2>&1 | tr -d '\r')
  case $o in *"TUI unavailable"*) fail "T12: TEAM_MONITOR_UI=classic must stay silent" ;; *) pass "T12: TEAM_MONITOR_UI=classic stays silent" ;; esac
fi

# ═══ W1 — TEAM_MONITOR_UI=classic keeps the classic monitor ═══
pick=$(TEAM_MONITOR_UI=classic bash -c 'here=$(dirname "$1"); . "$2"; _st_tui_pick && echo tui || echo classic' _ "$TEAM_SH" "$LIB" 2>/dev/null)
[ "$pick" = classic ] && pass "W1: TEAM_MONITOR_UI=classic selects the classic monitor" || fail "W1: classic opt-out" "$pick"

echo
echo "monitor-tui: $passes passed, $fails failed"
[ "$fails" = 0 ] && echo "all passed ($passes cases)"
exit $(( fails > 0 ))
