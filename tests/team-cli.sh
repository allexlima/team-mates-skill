#!/usr/bin/env bash
# Tests for team.sh's command surface: subcommand dispatch, facts-lint robustness,
# close, and the facts-lint secret/PII scan. Self-contained: runs in a mktemp -d dir with a stub `cmux` on PATH, so
# no real pane is ever opened or closed. Prints PASS/FAIL per case; exit 1 on any FAIL.
#   bash tests/team-cli.sh
set -euo pipefail
TEAM_SH="${TEAM_SH:-$(cd "$(dirname "$0")/.." && pwd)/skills/team/scripts/team.sh}"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fails=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1${2:+ — $2}"; fails=$((fails+1)); }

# Stub cmux: handles ping, --version, tree (configurable via CMUX_TREE_SURFACES file),
# and close-surface. Use CMUX_CLOSE_FAIL=1 to make closes fail; never replace the stub.
mkdir -p "$W/bin"
CMUX_LOG="$W/cmux.log"
CMUX_TREE_FILE="$W/tree_surfaces.tsv"  # tab-sep "ref<TAB>title" per line
# Make CMUX_TREE_FILE available to the stub via env (written by tests before each close call)
export CMUX_LOG CMUX_TREE_FILE
cat > "$W/bin/cmux" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CMUX_LOG"
case "$1" in
  ping) echo PONG ;;
  --version) echo "cmux 0.65.0 (108) stub" ;;
  close-surface)
    [ "${CMUX_CLOSE_FAIL:-}" = 1 ] && { echo "Error: boom" >&2; exit 1; }
    case " $* " in *" --force "*) echo "OK" ;; *) echo "Error: confirmation_required: Surface has a running process; retry with force=true" >&2; exit 1 ;; esac ;;
  tree)
    jout='{"workspaces":[{"ref":"workspace:1","surfaces":['
    first=1
    [ -f "${CMUX_TREE_FILE:-}" ] && while IFS=$(printf '\t') read -r ref title; do
      [ -n "$ref" ] || continue
      [ "$first" = 1 ] || jout+=","
      jout+="{\"ref\":\"$ref\",\"title\":\"$title\"}"
      first=0
    done < "$CMUX_TREE_FILE"
    jout+=']}]}'
    echo "$jout" ;;
esac
SH
chmod +x "$W/bin/cmux"
printf '#!/bin/sh\nexit 0\n' > "$W/bin/codegraph"; chmod +x "$W/bin/codegraph"
export PATH="$W/bin:$PATH"
# Redirect registries to scratch dir (never touch /tmp/team-*.tabs of live projects)
export TEAM_REG_DIR="$W/reg"
unset TEAM_MEMBER   # inherited from a teammate pane it would make lead-title a no-op
mkdir -m 700 "$W/reg"

# 00. Model readers look in this OS's managed-settings path (macOS, or /etc/claude-code on Linux), then
#     the user file. A Python audit hook records the files opened, so nothing under /etc is needed.
mkdir -p "$W/audit"
cat > "$W/audit/sitecustomize.py" <<'PY'
import os, sys
_log = os.environ["TEAM_TEST_OPENLOG"]
def _hook(ev, args):
    if ev == "open" and isinstance(args[0], str) and "settings" in args[0]:
        with open(_log, "a") as fh: fh.write(args[0] + "\n")
sys.addaudithook(_hook)
PY
: > "$W/opens.log"
(env -u TEAM_MODELS_FILE HOME="$W/nohome" PYTHONPATH="$W/audit" TEAM_TEST_OPENLOG="$W/opens.log" \
  bash "$TEAM_SH" models >/dev/null 2>&1 || true)
case $(uname -s) in Darwin) mpath="/Library/Application Support/ClaudeCode/managed-settings.json" ;; *) mpath=/etc/claude-code/managed-settings.json ;; esac
grep -qxF "$mpath" "$W/opens.log" \
  && pass "models: this OS's managed-settings path is read ($mpath)" \
  || fail "models: this OS's managed-settings path is read ($mpath)" "opened: $(sort -u "$W/opens.log" | tr '\n' ' ')"

# 0. TEAM_REG_DIR gets the same checks as the default private dir: a real directory we own, mode 700,
#    not a symlink (created 0700 when missing); a relative TMPDIR never yields a cwd-relative registry.
mkdir -m 700 "$W/rd-ok"; ln -s "$W/rd-ok" "$W/rd-link"; mkdir -m 755 "$W/rd-755"; : > "$W/rd-file"
for case in rd-link rd-link/ rd-link/. rd-link/./ rd-755 rd-file; do
  out=$(TEAM_REG_DIR="$W/$case" bash "$TEAM_SH" list zz 2>&1) && rc=0 || rc=$?
  [ $rc = 3 ] && [[ $out == *"refusing registry dir"* ]] \
    && pass "reg-dir: TEAM_REG_DIR $case refused" || fail "reg-dir: TEAM_REG_DIR $case refused" "rc=$rc out=${out:0:160}"
done
out=$(TEAM_REG_DIR="$W/rd-new" bash "$TEAM_SH" list zz 2>&1) && rc=0 || rc=$?
m=$(stat -c %a "$W/rd-new" 2>/dev/null || stat -f %Lp "$W/rd-new" 2>/dev/null || true)
[[ $out != *"refusing"* ]] && [ "$m" = 700 ] \
  && pass "reg-dir: missing TEAM_REG_DIR created 0700" || fail "reg-dir: missing TEAM_REG_DIR created 0700" "mode=$m out=${out:0:160}"
mkdir -m 700 "$W/cwd"
out=$(cd "$W/cwd" && TEAM_REG_DIR=rel-reg bash "$TEAM_SH" list zz 2>&1) && rc=0 || rc=$?
[ -d "$W/cwd/rel-reg" ] && [[ $out != *"refusing"* ]] \
  && pass "reg-dir: relative TEAM_REG_DIR resolved once" || fail "reg-dir: relative TEAM_REG_DIR resolved once" "out=${out:0:160}"
out=$(cd "$W/cwd" && env -u TEAM_REG_DIR TMPDIR=reltmp bash "$TEAM_SH" list zz 2>&1) && rc=0 || rc=$?
[ ! -e "$W/cwd/reltmp" ] && [[ $out != *"refusing"* ]] \
  && pass "reg-dir: relative TMPDIR falls back to /tmp" || fail "reg-dir: relative TMPDIR falls back to /tmp" "out=${out:0:160} $(ls "$W/cwd")"

# 1. Unknown subcommands never reach the spawn path (which opens a real pane).
for args in "bogus" "bogus a b c" "spwan t r p.md sonnet" "--worktree t r p.md"; do
  : > "$W/cmux.log"
  # shellcheck disable=SC2086
  out=$(cd "$W" && bash "$TEAM_SH" $args 2>&1) && rc=0 || rc=$?
  [ $rc = 2 ] && [[ $out == *"unknown subcommand"* ]] && [ ! -s "$W/cmux.log" ] \
    && pass "dispatch: '$args' refused" || fail "dispatch: '$args' refused" "rc=$rc out=${out:0:120} cmux=$(cat "$W/cmux.log")"
done
out=$(bash "$TEAM_SH" --help 2>&1) && rc=0 || rc=$?
[ $rc = 0 ] && [[ $out == *"team.sh spawn"* ]] && pass "dispatch: --help prints usage" || fail "dispatch: --help prints usage" "rc=$rc"
out=$(bash "$TEAM_SH" 2>&1) && rc=0 || rc=$?
[ $rc = 2 ] && [[ $out == *"team.sh spawn"* ]] && pass "dispatch: no subcommand prints usage" || fail "dispatch: no subcommand prints usage" "rc=$rc"
out=$(cd "$W" && bash "$TEAM_SH" spawn onlyteam 2>&1) && rc=0 || rc=$?
[ $rc != 0 ] && [[ $out != *"unbound variable"* ]] && pass "dispatch: spawn with too few args explains" || fail "dispatch: spawn with too few args explains" "rc=$rc out=${out:0:120}"

# 2. facts-lint checks every fact, including ones whose evidence has no file:line.
R="$W/repo"; mkdir -p "$R/.team"; git -C "$R" init -q
printf '# Facts\n\n- first fact — evidence: live probe @nogit — 2026-10-06, run r\n- second fact — evidence: a.sh:3 @nogit — 2026-10-06, run r\n- third fact — evidence: command output — 2026-10-06, run r\n' > "$R/.team/facts.md"
out=$(cd "$R" && bash "$TEAM_SH" facts-lint 2>&1) && rc=0 || rc=$?
n=$(printf '%s\n' "$out" | grep -c $'^NOANCHOR\t' || true)
[ $rc = 0 ] && [ "$n" = 3 ] && pass "facts-lint: no-file:line facts don't abort" || fail "facts-lint: no-file:line facts don't abort" "rc=$rc out=$out"

# 3. close really closes live panes, and says so only when it did.
# TEAM_REG_DIR redirects to $W/reg; CMUX_TREE_FILE makes surfaces appear live.
TCLI="tcli$$"
printf 'cmux surface:1 pane t-a m\ncmux surface:2 pane t-b m\n' > "$TEAM_REG_DIR/team-$TCLI.tabs"
printf 'surface:1\tt-a\nsurface:2\tt-b\n' > "$CMUX_TREE_FILE"
: > "$CMUX_LOG"
out=$(bash "$TEAM_SH" close "$TCLI" 2>&1) && rc=0 || rc=$?
forced=$(grep -c -- '--force' "$CMUX_LOG" || true)
[ $rc = 0 ] && [ "$forced" = 2 ] && [ ! -e "$TEAM_REG_DIR/team-$TCLI.tabs" ] \
  && pass "close: force-closes live panes" \
  || fail "close: force-closes live panes" "rc=$rc forced=$forced out=$out"
# A surface that cannot be closed is reported, and its row is kept for a retry.
printf 'cmux surface:9 pane t-z m\n' > "$TEAM_REG_DIR/team-$TCLI.tabs"
printf 'surface:9\tt-z\n' > "$CMUX_TREE_FILE"
: > "$CMUX_LOG"
out=$(CMUX_CLOSE_FAIL=1 bash "$TEAM_SH" close "$TCLI" 2>&1) && rc=0 || rc=$?
[ $rc != 0 ] && [[ $out == *"could not close"* ]] && [[ $out != *"closed cmux surface:9"* ]] \
  && grep -q 'surface:9' "$TEAM_REG_DIR/team-$TCLI.tabs" \
  && pass "close: failure reported, row kept" \
  || fail "close: failure reported, row kept" "rc=$rc out=$out"
rm -f "$TEAM_REG_DIR/team-$TCLI.tabs" "$CMUX_TREE_FILE"

# 4. facts-lint --pre-append refuses secrets/PII and lets git remotes through. Every
# token is assembled at run time so this file never holds a literal secret.
h32=$(printf 'a%.0s' {1..32}); a36=$(printf 'A%.0s' {1..36})
for t in "dap""i$h32" "dos""e$h32" "gh""p_$a36" "gh""o_$a36" "gh""u_$a36" "gh""s_$a36" "gh""r_$a36" \
         "github""_pat_$a36" "sk-""ant-api03-$a36" "sk-""proj-$a36" "sk-""svcacct-$a36" "sk-""$a36" "AKI""A$(printf 'B%.0s' {1..16})" \
         "xo""xb-1234567890-abcdefghij" "xo""xp-1234567890-abcdefghij" "xa""pp-1-A012345-abcdef0123" \
         "-----BEGIN RSA PRIV""ATE KEY-----" "-----BEGIN PRIV""ATE KEY-----" \
         "ey""JhbGciOiJIUzI1NiJ9.ey""JzdWIiOiIxMjM0NTY3ODkwIn0" \
         "mail alice""@example.com today" "mail alice""@example.com." "alice""@example.com" \
         "contact: alice""@example.com: ping" "see alice""@example.com/profile" "ssh://deploy""@example.com:22/x"; do
  printf -- '- fact %s — evidence: x:1\n' "$t" > "$W/scan.md"
  bash "$TEAM_SH" facts-lint --pre-append "$W/scan.md" >/dev/null 2>&1 && rc=0 || rc=$?
  [ $rc = 2 ] && pass "secret refused: ${t:0:12}…" || fail "secret refused: ${t:0:12}…" "rc=$rc"
done
for t in "origin git@github.com:acme/widgets.git" "ssh://git@github.com/acme/widgets" \
         "ssh://git@github.com:22/acme/widgets.git" "git@gitlab.example.com:a/b" "evidence team.sh:45 @327cfc2"; do
  printf -- '- fact %s — evidence: x:1\n' "$t" > "$W/scan.md"
  bash "$TEAM_SH" facts-lint --pre-append "$W/scan.md" >/dev/null 2>&1 && rc=0 || rc=$?
  [ $rc = 0 ] && pass "not a secret: $t" || fail "not a secret: $t" "rc=$rc"
done

# T15: with no TEAM_REG_DIR the registry dir is a private per-user dir under $TMPDIR, created 0700 and
# refused unless it is a real directory we own with mode 700 (a shared /tmp name could be pre-made).
uid=$(id -u); regtest() { out=$(env -u TEAM_REG_DIR TMPDIR="$1" bash "$TEAM_SH" status nosuch 2>&1) && rc=0 || rc=$?; }
mkdir -p "$W/td1"; regtest "$W/td1"
d1="$W/td1/team-$uid"; m1=$(stat -c %a "$d1" 2>/dev/null || stat -f %Lp "$d1" 2>/dev/null) || m1=none
[ $rc = 3 ] && [ -d "$d1" ] && [ ! -L "$d1" ] && [ "$m1" = 700 ] && [[ $out != *refusing* ]] \
  && pass "T15: the default registry dir is created 0700 under TMPDIR" || fail "T15: default registry dir" "rc=$rc mode=$m1 out=$out"
regtest "$W/td1"
[ $rc = 3 ] && [[ $out != *refusing* ]] && pass "T15: an existing 0700 registry dir is accepted" || fail "T15: existing dir accepted" "rc=$rc out=$out"
mkdir -p "$W/td2/elsewhere"; ln -s "$W/td2/elsewhere" "$W/td2/team-$uid"; regtest "$W/td2"
[ $rc = 3 ] && [[ $out == *refusing* ]] && [ -z "$(ls -A "$W/td2/elsewhere")" ] \
  && pass "T15: a symlink at the registry dir is refused (and not written through)" || fail "T15: symlink refused" "rc=$rc out=$out"
mkdir -p "$W/td3/team-$uid"; chmod 755 "$W/td3/team-$uid"; regtest "$W/td3"
[ $rc = 3 ] && [[ $out == *refusing* ]] && pass "T15: a registry dir that is not mode 700 is refused" || fail "T15: mode refused" "rc=$rc out=$out"
regtest "$W/no-such-tmpdir"
[ $rc = 3 ] && [[ $out == *refusing* ]] && pass "T15: a registry dir that cannot be created is refused" || fail "T15: uncreatable refused" "rc=$rc out=$out"

# SP1: doccheck must not report a documented subcommand as missing when the header is big.
# `printf "$hdr" | grep -q` let grep exit at its first match while printf was still writing;
# printf took SIGPIPE and pipefail failed the check (seen on Ubuntu CI). Pad a copy's header
# well past a pipe buffer, after the subcommand list, so the early match always races the write.
SKC="$W/sp1"; mkdir -p "$SKC"
cp -R "$(cd "$(dirname "$TEAM_SH")/../../.." && pwd)/skills" "$SKC/"
cp "$(cd "$(dirname "$TEAM_SH")/../../.." && pwd)/README.md" "$SKC/" 2>/dev/null || true
python3 -I - "$SKC/skills/team/scripts/team.sh" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
i = s.index('\nset -euo pipefail')
open(p, 'w').write(s[:i] + ''.join('# pad %06d\n' % n for n in range(20000)) + s[i:])
PY
sp=0; sperr=
for _ in 1 2 3 4 5; do
  out=$(bash "$SKC/skills/team/scripts/team.sh" doccheck 2>&1) || { sp=$((sp+1)); sperr=$out; }
done
[ $sp = 0 ] && pass "SP1: doccheck passes 5/5 with a 260 kB header (no SIGPIPE false miss)" \
  || fail "SP1: doccheck with a big header" "$sp/5 failed: $(printf '%s' "$sperr" | head -3)"

[ $fails = 0 ] && echo "all passed" || echo "$fails failed"
[ $fails = 0 ]
