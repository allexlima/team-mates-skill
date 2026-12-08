<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="Team-mates, the /team skill for Claude Code: a lead pane and four teammate panes in a two-column grid, showing working, idle and finished teammates and one that needs you. Illustrative layout.">
</p>

**Team-mates** adds a `/team` command to Claude Code. Your session becomes the lead of a small team of Claude Code sessions, one per terminal pane. The lead plans roles with you, passes findings between teammates so they can challenge each other, and writes up what survives. It uses standard Claude Code features only, so it works where the experimental [agent teams](https://code.claude.com/docs/en/agent-teams) feature is off.

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#try-it">Try it</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#the-monitor">Monitor</a> ·
  <a href="#project-memory">Memory</a> ·
  <a href="#contributing">Contributing</a>
</p>

## Install

```bash
npx skills add allexlima/team-mates-skill -g -a claude-code
```

Restart Claude Code, then run `/team --help`. Update with `npx skills update team -g`, remove with `npx skills remove team -g`.

**Requires** [Claude Code](https://code.claude.com), `git`, `python3`, and [cmux](https://cmux.dev) (recommended) or tmux for the panes. With `--inline`, teammates run as subagents and you need neither.

<details>
<summary>Install from a git clone, and optional dependencies</summary>

```bash
git clone https://github.com/allexlima/team-mates-skill ~/team-mates-skill
mkdir -p ~/.claude/skills
ln -s ~/team-mates-skill/skills/team ~/.claude/skills/team
```

Update with `git -C ~/team-mates-skill pull`.

Optional, each used when installed and skipped when not: [Textual](https://textual.textualize.io) or [uv](https://docs.astral.sh/uv/) (the full-screen monitor), superpowers (brainstorming), humanizer, beautify-github-readme, diagram-design, caveman, the Chrome DevTools MCP with Google Chrome stable, the [no-mistakes](https://github.com/kunchenguid/no-mistakes) CLI, [codegraph](https://github.com/colbymchenry/codegraph) (when installed, the lead and every teammate must use it for code questions), and `gh` for build runs that open PRs. [`/team --help`](skills/team/references/HELP.md#optional-dependencies) lists what a run loses without each.
</details>

## Try it

```text
/team review my current changes --autoroles
/team why does the streaming job lag? --roles 4 --rounds 2
/team add retry logic to the ingestion job and cover it with tests --autoroles
```

<p align="center">
  <img src="./assets/readme/help.gif" width="80%" alt="A terminal printing the usage and options block of /team --help.">
</p>

With `--autoroles`, the lead proposes roles from your repo and waits for your OK before starting anyone. Every flag and default is in `/team --help` ([HELP.md](skills/team/references/HELP.md)). Say **"shut down the team"** when you are done.

Each teammate is a full Claude session with its own context window, so cost grows with team size. Two or three sharp roles usually beat five vague ones.

## How it works

<p align="center">
  <img src="./assets/readme/how-it-works.svg" width="100%" alt="Five steps: plan the roles, spawn one pane per teammate, work through the tasks.md backlog, challenge each other's findings, keep the survivors in .team/facts.md.">
</p>

1. **Plan.** The lead talks the task through with you, then writes back the roles, what is out of scope and how the result gets checked. Nothing starts until you approve.
2. **Spawn.** Each role gets a pane titled `<team>-<role>`. Click into one to talk to that teammate. Teammates' questions go to the lead, which asks you in one place.
3. **Work.** `tasks.md` holds more tasks than teammates; a teammate that reports takes the next one. Each splits its own work across subagents.
4. **Challenge.** Every teammate gets the others' findings and must agree, dispute or refine them, with evidence.
5. **Keep.** The lead sorts the result into consensus, disputed, dropped and next steps. Verified findings go to `.team/facts.md` with their evidence.

When the task edits code in a git repo, each teammate also gets its own worktree, branch and commits. With no-mistakes installed, each branch goes through its gate and becomes one PR; without it, commits stay local.

## The monitor

A status pane opens beside the teammates. With [Textual](https://textual.textualize.io) importable by `python3` (or `uv` installed, which fetches it once) it is a full-screen TUI: a card per live teammate, the backlog with a progress bar and ETA per task, an event log, and a **NEEDS YOU** block for anything that wants you. Otherwise you get a plain-text pane with the same states, and one line says why. Behind a private package index, point uv at it; see the monitor notes in [HELP.md](skills/team/references/HELP.md).

<p align="center">
  <img src="./assets/readme/monitor.gif" width="100%" alt="The full-screen monitor playing a synthetic team: teammate cards with progress bars, a backlog table filling in with ETAs, and an event log scrolling.">
</p>
<p align="center"><sub>Illustrative demo: a synthetic team from <code>monitor_tui.py --demo</code>, not a real run. Re-record with <code>vhs assets/readme/tapes/monitor.tape</code>.</sub></p>

Teammates report their own percentages, so progress and ETA are rough estimates. Try the monitor without a team: `uv run --script ~/.claude/skills/team/scripts/monitor_tui.py --demo`.

## Project memory

State lives in a git-ignored `.team/` folder at the project root: conclusions and pointers only, never secrets or raw data.

<details>
<summary>What is in <code>.team/</code></summary>

```text
.team/
├── facts.md                 verified findings: fact, evidence, date, run
├── roles/<role>.md          roles saved for this project
├── runs/<date>-<team>/      tasks.md · prompts/ · reports/ · status/ · synthesis.md
└── worktrees/               one per teammate on code-editing runs
```
</details>

## Security

What the skill runs, fetches and writes, so you can judge it. The [skills.sh audit](https://www.skills.sh/allexlima/team-mates-skill/team) flagged some of this.

- **What it runs.** Shell commands for cmux or tmux, `git`, and `claude`. On cmux, each teammate pane starts from a generated launcher file: created with `mktemp` (mode 0600) in a private per-user registry directory (0700), and it deletes itself on start.
- **What it downloads.** Only the monitor can. If `python3` has no Textual and `uv` is installed, `uv run --script` fetches `textual==8.2.8` from your package index (PyPI unless you configured another) on the first monitor open. The version is pinned exactly; Textual's own dependencies are not hash-pinned. To avoid any download: `pip install textual`, or set `TEAM_MONITOR_UI=classic` for the text monitor. Nothing else is fetched.
- **Untrusted text.** The lead reads teammate reports and tool output, so a poisoned file or web page could try to steer a teammate (indirect prompt injection). Mitigation: `facts-lint` blocks secrets and PII before anything reaches `.team/facts.md`. It does not stop a teammate from being misled, so review `synthesis.md` and any PR before you act on them.
- **What it writes.** `.team/`, a pointer note in `CLAUDE.local.md`, and `.gitignore` entries for both (git repos only); outside the project, saved roles in `~/.claude/team/roles` (or `TEAM_ROLES_DIR`); on build runs, one git worktree and branch per teammate, which `clean` and `finish` delete again once their PR is merged. PRs are opened only on build runs you approved, and nothing is pushed otherwise.

## Contributing

Only `skills/team/` ships. The lead's procedure is [SKILL.md](skills/team/SKILL.md), the rules every teammate gets are [teammate-rules.md](skills/team/references/teammate-rules.md), commit and PR rules are [git-practices.md](skills/team/references/git-practices.md). Read [CLAUDE.md](CLAUDE.md) first: branch from `dev`, PR into `dev`, CI green, one owner per fact, and the test suites to run before a merge. CI gives each suite 6 minutes and each job 12. A job cancelled at exactly 15 minutes never got a runner from GitHub, so re-run it; a longer timeout won't help. See also the [changelog](CHANGELOG.md).

## License

[MIT](LICENSE)
