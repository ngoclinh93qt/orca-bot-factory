<p align="center"><img src="docs/images/hero.jpg" alt="Orca Bot Factory" width="100%"></p>

# Orca Bot Factory

A bot team that builds a real product on its own: a pipeline of [Orca](https://orca.dev) bots that picks up GitHub issues, builds them, checks each PR once, ships, and releases per milestone, with the owner only approving designs.

It runs a small macOS desktop-companion app (Puff). The dev line's playbook, stations and role notes come from that project, so read them and adapt them.

## Watch it run

The [Bot Metrics](https://github.com/ngoclinh93qt/orca-bot-metrics) plugin draws the factory live: each stage with its issues and PRs, the moves the run log shows (sent back in orange, waiting on a person in red), each bot at the stage it is working in, and every run on a timeline you can scrub back through.

<img src="docs/images/canvas.jpg" alt="Bot canvas of the factory building Puff" width="100%">

## Who you talk to

You only need to talk to **Monica, the coordinator**. Tell Monica what you want in Orca. Monica questions it, writes
the design, brings in the design bots or the architect when it needs them, and sends you the design to approve. Once
you say yes, the issue is `ready` and the scheduler starts each next bot by itself: build, check, ship, release.

You can still look in on anyone. Open a bot's own chat to ask what it did or to ask for a change. The bot
passes a product change to Monica, who shapes it into an issue, so it gets the same design, your yes and the same check.

| Bot | Job |
|---|---|
| **Monica** (coordinator) | Navigator: turns your ideas into designs and issues, sorts new issues, reports what is stuck |
| Richard | Architect: decides how a change fits the system, checks codebase health |
| Gavin | Design lead: briefs and critiques designs |
| Erlich | Designer: builds the design options and picks one |
| Dinesh | Builder: turns a ready issue into a tested PR |
| Gilfoyle | Checker: checks each PR once, audits security weekly |
| Big Head | QA: tries the built app like a user (idle in the lean flow) |
| Laurie | Ship, release and operations: merges, releases, handles incidents, improves the factory |
| Jared | Marketing liaison: turns shipped work into updates, and feedback into ideas |

The **Team** panel shows the same: each bot's job beside its name, and which one is the coordinator.

## What is here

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
  + code read). At most `FACTORY_WIP_PRS` PRs in flight; two failed checks park a PR. Its `PLAYBOOK.md` (one
  section per station), `stations.tsv`, `config.sh`, role notes, and the bookkeeping scripts (claim, gate,
  verdict, ship, release, milestones/ETA and the stuck report...). Scripts keep the books, agents do the thinking.
  `CHANGELOG.md` and `changelog/` say why each rule exists. A marketing line is planned.
- `bots/<name>/SOUL.md`: who each bot is (Monica navigator and coordinator, Dinesh builder, Gilfoyle checker and security,
  Big Head QA, Laurie ship, release and operations, Richard architect, Erlich and Gavin design, Jared liaison).
  `bots/claude-settings.json`: a lean `.claude/settings.json` for each Claude bot (fewer plugins, tools and MCP
  servers loaded into every call; see [docs/INSTALL.md](docs/INSTALL.md), step 4).
- `skill/orca-bot-factory/`: a skill that lets your agent install, run and fix the factory, or start a new line.
- `install.sh`, `update.sh`, `reset.sh`: install a line into a repo, move it to a newer version or back, return your changes to
  the default. `test.sh` runs every test of every line.

## Set it up

```sh
git clone https://github.com/ngoclinh93qt/orca-bot-factory ~/orca-bot-factory
~/orca-bot-factory/install.sh --line dev /path/to/your-repo   # then put your settings in factory/local/config.sh
cd /path/to/your-repo
gh auth refresh -s project && factory/bin/setup-github.sh      # labels, board, digest issue, branch protection
# create the nine bots in Orca, copy their souls and claude-settings.json from bots/
factory/bin/setup-bots.sh                                      # one scheduler, every 5 minutes
```

Needs macOS, Orca with Claude Code (Codex optional), `gh`, `jq` and a script that builds and tests
your project. **The step-by-step guide, including what to adapt from Puff to your project, is in
[docs/INSTALL.md](docs/INSTALL.md).** To let your agent do it, copy `skill/orca-bot-factory` into its skills
folder (for Claude Code, `~/.claude/skills/`).

## Update without losing your changes

<img src="docs/images/update.jpg" alt="An update in six steps: preview, check on a copy, wait for running work, back up, apply in one commit, resume. When applying fails it goes back and says why" width="100%">

Press **Update** in the panel, or run it yourself for a factory that is already pushed:

```sh
~/orca-bot-factory/update.sh --check /path/to/your-repo      # what an update would do; changes nothing
~/orca-bot-factory/update.sh /path/to/your-repo              # update; the bots use it within 5 minutes
~/orca-bot-factory/update.sh --rollback /path/to/your-repo   # back to the version before, keeping the work done since
~/orca-bot-factory/reset.sh --list /path/to/your-repo        # what you changed; reset.sh <item> puts one back, --undo returns it
```

It makes one commit on `origin/<base>` that touches only `factory/`. When the branch does not take the push, it opens a pull request
instead. Work still running after 30 minutes postpones the update; no run is ever killed.

`factory/` is the default and is replaced. What you change lives in `factory/local/` and stays. The first update moves your existing
edits there, and keeps a file whole when it cannot tell your part from the default.

<img src="docs/images/local.jpg" alt="factory/ is the default and every update replaces it; factory/local/ holds only what you changed and no update writes there; the bots run both together" width="100%">

## Set it up from Orca (plugin, preview)

This repository is also an Orca plugin, **Bot Factory**: a panel that walks the same setup in six
steps, for a repository Orca already knows.

1. **This machine**: gh (signed in), jq, git, Python 3, the Orca CLI, Claude Code or Codex.
2. **Install**: runs `install.sh` for the line you pick, and lists what the dev line still needs.
   When there is a new version, one notification says what is new. **Update** brings the plugin and this repository to it,
   **Preview** shows what would change, **Go back** returns to the version before. **When there is a new version** chooses
   between telling you (the default), updating by itself when it touches nothing you changed, and doing nothing.
3. **Configure and test**: edit your settings (`factory/local/config.sh`) and the stations in place (the station
   table is checked before it is saved), then run every factory test.
4. **The bot team**: which of the nine bots Orca has, and which still need their factory soul. Orca
   lets only you create bots, so the panel gives you a prompt to paste into any bot's chat: it offers
   one card per missing bot, and you press **Create bot** on each. **Apply souls** then writes each
   bot's SOUL.md (one you edited is kept beside it as SOUL.orig.md). An update replaces only souls you have not edited.
5. **GitHub**: `setup-github.sh` (labels, board, digest issue, and branch protection on the base branch: a PR with a green gate, no force-push; set `FACTORY_PROTECT_BRANCH=0` in `config.sh` to skip).
6. **Go live**: once `factory/` is committed and pushed, `setup-bots.sh` creates the one Nhịp
   automation, and a watch that tells you if Nhịp is ever switched off. **Pause** and **Resume** stop
   and restart dispatching.

A second panel, **Bot Factory · Team**, shows what the bots do now. Press a task, a bot or a chat and the right chat opens in Orca.
It reads this machine only, so looking costs no tokens.

- **Board**: every task from Idea to Done, who holds it, what it waits for, and what needs you.
- **Bot map**: you, the coordinator, the bots you talk to and the pipeline, with their open chats.
- **Threads**: every chat with its state and why, a search, and one button that closes the finished runs (their history is kept).

<img src="docs/images/board.jpg" alt="The Board tab with sample tasks: a row of bots, one task that needs a decision, and six columns from Idea to Done" width="100%">
<img src="docs/images/bot-map.jpg" alt="The Bot map tab with sample chats: you, the coordinator, the bots with their chats, and the pipeline from queue to release" width="100%">
<img src="docs/images/threads.jpg" alt="The Threads tab with sample chats, each with its bot, state and reason" width="100%">

Its **Stations** tab shows the whole team at once and is its editor: one row per bot (its face, role
and whether Orca has it with its factory soul), one column per stage of the workflow, and in each cell the bot's
stations with their schedule in words, "when there is work" for stations with a precheck, and the model chain they fall
back through. A strip below shows when each scheduled station runs in the day; the safety limits in `factory/config.sh`
(rounds, protected paths, how many PRs and runs at once) are shown but not edited.

Everything in Stations can be changed, then saved at once:

- **Bots**: add a bot, rename it (its stations move with it), change its role and purpose, reorder or remove it (with
  its stations). A new bot still has to be created in Orca under the same name (the setup panel, step 4).
- **Columns**: rename a column, change its note and color, move it left or right, add one or remove one.
- **Stations**: add one in any cell (`+ station`), drag it to another bot or column, duplicate or remove it, and change
  every field of its row: name, key, bot, schedule, model chain, effort, precheck, PLAYBOOK section, task, grace, or
  turn it into a script station.
- **Agents**: each model in a station's chain says which agent runs it: **Claude Code** (the Claude account, stops at
  its 5-hour/weekly limit), **OMP** (Claude on your Anthropic API key, billed per token and never limited), **Codex**, **OpenCode** or **Pi**
  (any `<provider>/<model>` they are signed in to).
  **Default agent** picks which one runs first (Claude Code is recommended and shown as chosen until the stations have
  one default; a choice of yours is shown as it is, and an update of the factory keeps it), for one station (its drawer), one bot (the bot's drawer: all its
  stations) or every bot (above the board). Between Claude Code and OMP the model keeps its tier (`opus:opus` ⇄
  `omp:anthropic/claude-opus-5-5`); the other models stay as fallbacks, so switching back undoes it.
- **Chat model**: the bot's drawer also sets the model and effort Orca uses when you chat with that bot
  (`orca bot set`). It applies at once, without **Review & save**, and is separate from its stations, which keep the
  models set on them. Orca has no command that reads the current value, so the drawer shows what was last set there.
  To change the agent a bot chats on (Claude Code, Codex…), use the picker in its Home Chat.

Nothing else is written until **Review & save**: it runs the same checks as step 3 (each bot in the team, model labels the
factory knows, 5-field schedules, prechecks in `factory/bin`, unique keys), shows the line-by-line change to
the station table and `factory/team.json` (the team, the columns and which column a station sits in), and is
refused if either file changed since you opened it. **Save and apply now** writes both (your station changes to
`factory/local/stations.tsv`, the default table stays as it is) and hands the table to
the running scheduler: Nhịp runs `factory/` from `origin/<base>`, so the saved table also goes to
`<git dir>/factory/live/stations.tsv`, which `tick.sh` uses from its next tick (within 5 minutes). Once main has the
same table the copy is dropped; if main's table moves on first, main wins and the copy is dropped. Commit `factory/`
and merge it to keep the change. Bot Metrics' canvas opens this panel, on one bot when you click its name.

<img src="docs/images/team.jpg" alt="The Team panel: a row per bot, its stations under each stage with their schedule and model chain, and the day's schedule below" width="100%">

The plugin also tells you when something waits for you, with its panels closed. Every 10 minutes it reads each project's
`.git/factory/board.json` and shows a notification for a `ready` issue that no lane can claim without your `design:ok`
(or a size label), and for stuck work: parked, too many send-backs, `needs-human` for a day, or no progress in its
stage. Each item is told once, and again only if it was cleared and came back. The status bar shows how many items wait;
press it for the list. The board is as fresh as the factory's stuck check (hourly from 8:40 to 23:40), and one older
than a day is ignored.

```sh
orca plugin install ngoclinh93qt/orca-bot-factory      # then again with --approve <fingerprint>
orca plugin open ngoclinh93qt.bot-factory --panel bot-factory
orca plugin open ngoclinh93qt.bot-factory --panel team
```

The plugin runs this repository's scripts on your machine as you (it is a `trusted-worker`), and
creates nothing in Orca or on GitHub until you press a button. Its code is in `plugin/`; run its tests
with `orca plugin test .`.

## Companion: Bot Metrics

A bot team spends a lot of tokens. **[Bot Metrics](https://github.com/ngoclinh93qt/orca-bot-metrics)**
is the Orca plugin made alongside this factory. It shows what each bot and station costs, where those
tokens go, a live canvas of the pipeline, and a ranked list of what to change. The factory's run log
feeds it, so it needs no setup.

```sh
orca plugin install ngoclinh93qt/orca-bot-metrics      # then again with --approve <fingerprint>
```

<a href="https://github.com/ngoclinh93qt/orca-bot-metrics"><img src="docs/images/bot-metrics.jpg" alt="Bot Metrics" width="100%"></a>

## Roadmap

Proposals open for discussion. Comment on the issue before starting a PR.

- [x] [Make the hard rules hard with branch protection](https://github.com/ngoclinh93qt/orca-bot-factory/issues/2)
- [x] [A weekly token budget per station](https://github.com/ngoclinh93qt/orca-bot-factory/issues/3)
- [x] [Builders push checkpoints during long builds](https://github.com/ngoclinh93qt/orca-bot-factory/issues/4)
- [x] [Hand off instead of resuming after a long pause](https://github.com/ngoclinh93qt/orca-bot-factory/issues/5)
- [x] [Run a station as a Claude Code Projects thread (spike)](https://github.com/ngoclinh93qt/orca-bot-factory/issues/6): findings in [docs/projects-thread-spike.md](docs/projects-thread-spike.md), not wired in

## License

MIT. See [LICENSE](LICENSE).
