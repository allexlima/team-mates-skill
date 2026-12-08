# TODO

Open items. Each one names where the work lives.

## Verify in a real run

- [ ] Run a full team in cmux end to end: spawn, reuse a teammate for a second backlog task,
      monitor %/ETA, finish, close. The cmux tests (`tests/team-build.sh`,
      `tests/team-finish.sh`) use a stub.
- [ ] Run a full team in tmux with real `claude` sessions. The real-tmux test in
      `tests/tmux.sh` (X9) starts a fake `claude` that only sleeps.

## Monitor

- [ ] `tests/status-render.sh` AC2 ("no self-close on transition") timed out once when the gate's
      test step ran it inside a no-mistakes worktree. Still not reproduced (run w12, 2026-11-24):
      7 of 7 full-suite passes, including one under a live gate's load (69 s), one with no cmux env,
      no `TERM` and stdin from `/dev/null`, one under `env -i` with `PATH=/usr/bin:/bin` (stock
      bash 3.2, perl fallback for `tmo`), and 4 suites in parallel at load average 12. At that time the gate's
      test step had no test command configured, so an agent picked the commands and ran them
      inside its own tool-call time limit; the reported "timeout" may have been that limit, not
      the test's own `tmo`. `.no-mistakes.yaml` now sets the command. Next step: when it recurs,
      read that step's log for the exact command and its exit code (124 from `tmo` vs a tool
      timeout).

- [ ] `tests/status-render.sh` AQ1 ("q in the tty monitor exits 0") hung once in four runs during a
      busy full gate run (tm2-hooks): the pty driver saw no exit after 60 rounds of `q`. Not
      reproduced: 10 of 10 passes with 14 CPU-burning processes. The test now prints the last 500
      bytes of pty output and a `ps` snapshot when it hangs; read those on the next occurrence.
      Ruled out: a lone `q` typed outside a `read` window. A single `q` sent at 1, 3 and 6 s, and
      during a render slowed by 3 s of `cmux identify`, still exits 0. 8 of 8 full-suite runs and
      10 of 10 isolated runs passed here, so the cause is probably load or cmux timing on a busy
      machine.

## CI

- [ ] A `gate (macos-latest)` job cancelled at exactly 15:00 means no runner picked it up within
      GitHub's queue limit (the jobs API shows an empty `runner_name` and 0 steps). Re-run it;
      `timeout-minutes` cannot help. Seen on #49 and #52. A job that has steps and still runs
      long is a different problem: the per-suite timings in its log name the slow suite.

## TUI monitor

Reported by tm2-tui (branch `feat/tui-monitor`); not re-measured here.

- [ ] Mouse clicks in the TUI monitor under cmux are unverified. cmux `send-key`/`send` cannot
      synthesize clicks, so a person has to click a card in a real cmux pane: a click should focus,
      a double-click should open details, and cmux should not take the click first.

## Permissions

- [ ] The hook-skip denies (`--disallowedTools`) still miss git global-option forms (`-C`, `-c`),
      wrappers (`sh -c`, `/usr/bin/git`) and combined flags such as `-an`. The PreToolUse fence
      (`plugin/hooks/fence.py`) blocks all of those (checked 2026-12-02). Two cases are still
      exposed, and only the `--disallowedTools` rule applies there: a teammate with no run dir,
      and a session where the plugin's hooks never run (for example under a managed
      `allowManagedHooksOnly` policy).

## Security

The registry dir is a private per-user dir and `TEAM_REG_DIR` gets the same checks (HELP.md,
Cleanup). What is left:

- [ ] No test uses a second user, so "a registry dir owned by someone else is refused" is checked
      only by reading `_reg_dir` (`[ -O ]`), not by running it. Needs a second account or root.

## Hook fence and cleanup

Reported by tm2-hooks (`feat/hook-spawn`, `feat/hook-fence`); the fence list was probed by tm2-hooks against its tip, not re-checked here.

- [ ] `plugin/hooks/codegraph_hint.py` does not cache a failed or timed-out `codegraph files`
      (deliberately, so a later success is picked up). A slow or locked index therefore adds up
      to 5 s to every Read, Grep and Glob. Fix: a short negative cache.
- [ ] `clean` keeps a teammate branch that was fast-forward merged and has no commit of its own,
      because the merge check cannot tell it from a branch that never moved. Fix: record the
      base commit at spawn and compare against it.
- [ ] The same hook keys its file-list cache on `codegraph.db`'s mtime alone, but the index is
      WAL, so new files can go unreminded until a checkpoint. Fix: use the newer of the db and
      db-wal mtimes.
- [ ] A worktree spawned before v0.2.2 has no `team-owner` marker, so `clean` still tells it from
      a sibling team's only through the registry; a closed sibling's old worktree stays at risk
      until it is respawned.
- [ ] `TEAM_FENCE_ROOTS` is `:`-separated, so a worktree or run path containing `:` splits into
      wrong roots. It fails closed (writes there are denied). Fix only if someone hits it.
- [ ] The PreToolUse fence (feat/hook-fence @8018736) covers Edit/Write/MultiEdit/NotebookEdit
      paths and the git hook-skip forms, including global options, `sudo`, `doas`, `env -S "..."`
      and git inside `$(...)`. Still allowed: `eval "git commit ..."`, backticks,
      `$(echo git) commit -n` (a `$(...)` command word), `xargs git commit`,
      `env -S"..."` or `env --split-string=...`, `time --output f` or `--format f`,
      `HOME=<dir>` or `XDG_CONFIG_HOME=<dir>` pointing git at another global config, aliases in
      the user's own git config (`ci=commit -n`), git run from another interpreter
      (`python3 -c "os.system(...)"`), and every other Bash write (`echo hi > /tmp/file`). A real
      Bash sandbox is still open.
- [ ] The fence fails safe, so it also denies some harmless commands: a key-only read such as
      `git config core.hooksPath`, `git commit -m --no-verify` (the flag is only message text),
      and a heredoc whose text mentions `git commit -n`. Accepted for now.

## Before tag: human checklist

Nothing here can run in CI. Tick each one on a real machine before the `v0.2.3` tag.

- [ ] Run a real team in cmux end to end (spawn, second task for a reused teammate, monitor,
      finish, close), with the TUI monitor open.
- [ ] Run a real team in tmux with real `claude` sessions, once on the default server and once
      on `tmux -L <name>` with the lead's shell outside tmux (`$TMUX` unset): `status` and
      `close` must find the panes.
- [ ] Click a card in the TUI monitor under cmux: a click focuses, a double-click opens the
      detail view, and cmux does not take the click first.
- [ ] Open the monitor with PyPI blocked (no Textual installed): it falls back to the text
      monitor after one reason line. Repeat with `UV_DEFAULT_INDEX` pointing at a reachable
      index: the TUI starts.
- [ ] Run `team.sh init` and a spawn as a second user on the same machine: the registry dir is
      private per user, and a dir owned by someone else is refused.
