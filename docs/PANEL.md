# The two panels in Orca

This repository is also an Orca plugin, **Bot Factory**. It has a setup panel and a team panel.

```sh
orca plugin install ngoclinh93qt/orca-bot-factory      # then again with --approve <fingerprint>
orca plugin open ngoclinh93qt.bot-factory --panel bot-factory
orca plugin open ngoclinh93qt.bot-factory --panel team
```

The plugin runs this repository's scripts on your machine as you (it is a `trusted-worker`), and creates nothing in Orca or on GitHub
until you press a button. Its code is in `plugin/`; run its tests with `orca plugin test .`.

## Setup panel

The same setup as [INSTALL.md](INSTALL.md), in six steps, for a repository Orca already knows.

1. **This machine**: gh (signed in), jq, git, Python 3, the Orca CLI, Claude Code or Codex.
2. **Install**: runs `install.sh` for the line you pick, and lists what the dev line still needs.
   When there is a new version, one notification says what is new. **Update** brings the plugin and this repository to it,
   **Preview** shows what would change, **Go back** returns to the version before. **When there is a new version** chooses
   between telling you (the default), updating by itself when it touches nothing you changed, and doing nothing.
3. **Configure and test**: edit your settings (`factory/local/config.sh`) and the stations in place (the station
   table is checked before it is saved), then run every factory test.
4. **The bot team**: which of the seven bots Orca has, and which still need their factory soul. Orca
   lets only you create bots, so the panel gives you a prompt to paste into any bot's chat: it offers
   one card per missing bot, and you press **Create bot** on each. **Apply souls** then writes each
   bot's SOUL.md (one you edited is kept beside it as SOUL.orig.md). An update replaces only souls you have not edited.
5. **GitHub**: `setup-github.sh` (labels, board, digest issue, and branch protection on the base branch: a PR with a green gate, no force-push; set `FACTORY_PROTECT_BRANCH=0` in `config.sh` to skip).
6. **Go live**: once `factory/` is committed and pushed, `setup-bots.sh` creates the one Nhịp
   automation, and a watch that tells you if Nhịp is ever switched off. **Pause** and **Resume** stop
   and restart dispatching.

## Team panel

**Bot Factory · Team** shows what the bots do now. Press a task, a bot or a chat and the right chat opens in Orca.
It reads this machine only, so looking costs no tokens.

- **Board**: every task from Idea to Done, who holds it, what it waits for, and what needs you.
- **Bot map**: you, the coordinator, the bots you talk to and the pipeline, with their open chats.
- **Threads**: every chat with its state and why, a search, and one button that closes the finished runs (their history is kept).

<img src="images/board.jpg" alt="The Board tab with sample tasks: a row of bots, one task that needs a decision, and six columns from Idea to Done" width="100%">
<img src="images/bot-map.jpg" alt="The Bot map tab with sample chats: you, the coordinator, the bots with their chats, and the pipeline from queue to release" width="100%">
<img src="images/threads.jpg" alt="The Threads tab with sample chats, each with its bot, state and reason" width="100%">

### Stations

The **Stations** tab shows the whole team at once and is its editor: one row per bot (its face, role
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

<img src="images/team.jpg" alt="The Team panel: a row per bot, its stations under each stage with their schedule and model chain, and the day's schedule below" width="100%">

## Notifications

The plugin also tells you when something waits for you, with its panels closed. Every 10 minutes it reads each project's
`.git/factory/board.json` and shows a notification for a `ready` issue that no lane can claim without your `design:ok`
(or a size label), for a milestone's page that waits for your yes (`FACTORY_APPROVAL=pack`, instead of the single issues), and for stuck work: parked, too many send-backs, `needs-human` for a day, or no progress in its
stage. Each item is told once, and again only if it was cleared and came back. The status bar shows how many items wait;
press it for the list. The board is as fresh as the factory's stuck check (hourly from 8:40 to 23:40), and one older
than a day is ignored.
