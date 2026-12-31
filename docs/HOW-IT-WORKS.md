# How it works

The repo has an **engine** shared by every line of work, and **lines**, each a process for one kind of work.
`install.sh` puts one engine and one line into your repository as `factory/`.

- `engine/`: "Nhịp" (`bin/tick.sh`, started by the launcher `bin/nhip.sh` from the newest base branch), one Orca
  automation every 5 minutes that dispatches each station from `stations.tsv`, with leases, model fallback when a
  model or the whole Claude account hits its limit (`claude-limited.sh`, `fable-limited.sh`, `codex-limited.sh`),
  script stations that run no model (`script:-`), an optional weekly token budget per station read from Bot Metrics
  (`budget.sh`), and no model tokens spent when there is no work. Also run
  worktrees with a shared build pool (`build-slot.sh`), cleanup and the disk sweep, the run log, stage labels,
  the artifact store (`artifact.sh`), `solo.sh` (two stations that must not run at once), `squeeze.sh` (Haiku
  shortens long output before a bot reads it), `run.sh` (tests and builds: one line, or the errors with `file:line`), `find.sh` (one search
  over code, decisions, issues and artifacts), `issue.sh` (a request and only its new comments), `brief.sh`, which prints only what a station
  needs to read, and `handoff.sh`, which lets a run that resumes after a long
  pause stop and leave a note for a fresh run (off by default).
  `engine/RUN.md` is what a bot does in one scheduled run.
- `lines/dev/`: the software line, in its lean flow: `idea → design → (owner: design:ok) → ready → building →
  check → approved → merged`, then a release per milestone. Each design fixes a size (`size:chore|small|large`)
  that sets the builder (Sonnet or Opus) and how deep the one check goes (gate, + E2E in a macOS QA guest,
  + code read). At most `FACTORY_WIP_PRS` PRs in flight; two failed checks park a PR, and it goes back only with a cause
  and a change (`unstick.sh`). You can approve one page per milestone instead of each design (`pack.sh`, off by default). Its `PLAYBOOK.md` (one
  section per station), `stations.tsv`, `config.sh`, role notes, and the bookkeeping scripts (claim, gate,
  verdict, ship, release, milestones/ETA and the stuck report...). Scripts keep the books, agents do the thinking.
  `CHANGELOG.md` and `changelog/` say why each rule exists. A marketing line is planned.
- `bots/<name>/SOUL.md`: who each bot is, and `bots/team.json`: the list. `bots/claude-settings.json` is a lean `.claude/settings.json` for
  each Claude bot (fewer plugins, tools and MCP servers loaded into every call); Erlich has one of its own, which allows Claude Design.
  See [INSTALL.md](INSTALL.md), step 4.
- `skill/orca-bot-factory/`: a skill that lets your agent install, run and fix the factory, or start a new line.
- `install.sh`, `update.sh`, `reset.sh`: install a line into a repository, move it to a newer version or back, return your changes to the
  default. `test.sh` runs every test of every line.
- `plugin/`: the [panels in Orca](PANEL.md).

What one run of a bot may and must do is in [`engine/RUN.md`](../engine/RUN.md); the rules of each station are in
[`lines/dev/PLAYBOOK.md`](../lines/dev/PLAYBOOK.md). A trial of running a station as a Claude Code Projects thread is in
[projects-thread-spike.md](projects-thread-spike.md); it is not wired in.
