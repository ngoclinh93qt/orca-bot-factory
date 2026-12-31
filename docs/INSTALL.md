# Set up Orca Bot Factory

This guide puts the bot team to work on your own GitHub repository. It takes about an hour, most of
it spent adapting the playbook to your project.

The factory is a working example, not a framework: it was built to ship Puff, a macOS desktop
companion. The scripts are general. The playbook, role notes and a few scripts name Puff's own tools,
and step 6 lists what to change.

## What you need

- **macOS.** The scripts use `lockf`, and QA records the app on screen.
- **[Orca](https://orca.dev)** with **Claude Code** signed in. **Codex** is optional: the Medic uses it first,
  and the checker and weekly security fall back to it between Fable and Opus.
- **A GitHub repository you own**, and the GitHub CLI signed in: `gh auth login`.
- **`jq`, `git` and `python3`**: `brew install jq gh`. Add `ffmpeg` if QA should attach video, and [tart](https://tart.run) for the QA guest.
- **A check script** that builds and tests your project (step 6). The factory uses it instead of CI.

The `orca` command ships inside the app. If it is not on your `PATH`, use
`/Applications/Orca.app/Contents/Resources/bin/orca`.

## 1. Install the factory into your repository

```sh
git clone https://github.com/ngoclinh93qt/orca-bot-factory ~/orca-bot-factory
~/orca-bot-factory/install.sh --line dev /path/to/your-repo
cd /path/to/your-repo
```

This creates `factory/`: the engine and dev line scripts in `factory/bin`, their tests in `factory/tests`, and the
line's playbook, stations, role notes and `config.sh`. All of that is the default, and every update replaces it. **What you
change goes in `factory/local/`**, which no update writes over:

| File in `factory/local/` | What it does |
|---|---|
| `config.sh` | your settings, only the ones that differ; loaded after `factory/config.sh` |
| `stations.tsv` | your changes to stations: `<key>` TAB `<column>=<value>`…, or `<key>` TAB `off`; the Team panel writes it |
| `PLAYBOOK.md`, `roles/<station>.md`, `souls/<bot folder>.md` | text added after the default's |
| `hooks/run-app.sh`, `hooks/ship-release.sh`, `hooks/vm.sh` | how your project runs and ships, used instead of the examples in `factory/bin` |
| `kept/<path>` | a file an update could not separate from the default; used whole, so it gets no fixes until you reset it |

`factory/bin/local.py list` shows what you changed. An install from before 0.8.0 has these edits inside the default files; the
first update moves them and says where each went.

## 2. Point it at your repository

`install.sh` fills `FACTORY_REPO`, `FACTORY_OWNER`, `FACTORY_BASE` and `FACTORY_MAIN_CHECKOUT` from your
repository. Check them in `factory/local/config.sh`, and add there any other setting of `factory/config.sh` you want to change:

| Setting | What to put |
|---|---|
| `FACTORY_REPO` | `owner/repo` on GitHub |
| `FACTORY_OWNER` | your GitHub user or organisation (it owns the Project board) |
| `FACTORY_BASE` | the branch PRs merge into, usually `main` |
| `FACTORY_MAIN_CHECKOUT` | the absolute path of this checkout |
| `FACTORY_PROJECT_TITLE` | the name of the GitHub Project board to create |
| `FACTORY_APP` | the app QA records (an app name, or `pid:N`) |
| `FACTORY_MAX_ROUNDS` | how many times a PR may be sent back before it needs you (default 2) |
| `FACTORY_LIAISON_ISSUE` | the issue Jared uses to talk with a marketing team; ignore it if you have none |
| `FACTORY_TZ` | the time zone of the schedule in `stations.tsv` (default `UTC`) |
| `FACTORY_CHAT_LANGUAGE` | the language of the bots' chat summaries; everything in the repo stays English |
| `FACTORY_SHARED_TARGET` | a build folder every worktree shares (`target` for Rust); empty for none |
| `FACTORY_LEASE_TTL` | minutes before a stuck station run is freed, per station glob |

## 3. Set up GitHub

```sh
gh auth refresh -s project          # the board needs the project scope
factory/bin/setup-github.sh
```

This creates the labels (`factory:ready`, `factory:check`, `design:ok`, `size:chore|small|large`,
`risk:*`…), a GitHub Project with a **Stage** field, and a pinned digest issue. It writes the IDs to
`project.env` in the shared state folder `.git/factory/` (never in a branch, so no PR can change it).
Last, it protects the base branch on GitHub (`protect-branch.sh`): a change reaches it only through a PR
whose head has a green `factory/checks` (no approvals needed, the Shipper merges), with no force-push or
deletion. Admins are exempt, so you can still push straight to the branch; the bots use your `gh`
account, so the exemption covers them too, and only the playbook keeps them on PRs.
`FACTORY_PROTECT_ADMINS=1` binds admins as well (your own changes then go through a PR and
`factory/bin/gate.sh`); `FACTORY_PROTECT_BRANCH=0` skips protection.
A private repository on GitHub Free cannot be protected: setup warns and goes on.
It is safe to run again. Moving a board from the older review/QA flow: `factory/bin/switch-lean.sh`
prints what it would change, `--apply` does it.

## 4. Create the bots

The team is seven Orca bots. Bots live in `~/.orca/bots/<name>` and serve every project on the machine,
so you create them once.

| Bot | Role | Folder in this repo |
|---|---|---|
| Monica | Navigator and **coordinator**: the bot you talk to; shapes issues and gets work to the others | `bots/monicai` |
| Richard | Architect | `bots/richard` |
| Erlich | Designer | `bots/erlich` |
| Dinesh | Builder | `bots/dinesh` |
| Gilfoyle | Checker (one check per PR) and weekly security | `bots/gilfoyle` |
| Laurie | Ship, release, digest, medic, pipeline improver | `bots/laurie` |
| Jared | Dev ↔ marketing liaison | `bots/jared` |

1. Create each bot in Orca with exactly that name. You can ask any Orca bot to "create a bot named
   Dinesh for building code"; it shows a card, and the bot exists once you press **Create bot**.
2. `orca bot list` shows where each one lives. Copy its soul over the one Orca wrote, and add its
   avatar if you like:

   ```sh
   cp ~/orca-bot-factory/bots/dinesh/SOUL.md ~/.orca/bots/dinesh/SOUL.md
   ```

   The bot names and Monica's folder (`monicai`) must match what `orca bot list` shows. Other
   factory scripts and the station table refer to bots by name.
3. For each bot that runs on Claude, copy [`bots/claude-settings.json`](../bots/claude-settings.json)
   to `<bot home>/.claude/settings.json` and edit it. Erlich gets
   [`bots/erlich/claude-settings.json`](../bots/erlich/claude-settings.json) instead: the same, but it allows the `Artifact` tool that
   Claude Design needs. Every model call of a run starts by loading the
   bot's plugins, MCP tools, skills, CLAUDE.md files and memory, and then re-reads all of it on every
   later call, so whatever a station never uses is paid for many times per run. The template turns
   plugins off (list yours), denies the subagents, tools and MCP servers a station never needs (keep
   `Explore`, which RUN.md uses), excludes your personal `CLAUDE.md` (put its real path), turns off auto
   memory and Claude in Chrome, sends subagents to Haiku, caps tool output, and compacts long sessions
   at about 167k tokens (the 200k setting minus the 33k Claude Code keeps free). The plugin and MCP names in it are examples.

**Coming from a version before 0.11.0?** Gavin and Big Head are no longer in the team: Erlich does the whole design, Gilfoyle tests the app
in the check. An update sends their work and your own stations that name them to those two, and touches nothing of theirs in Orca.
Pause both bots in Orca, so that nobody hands them work. Paused, they keep everything: their chats, and their soul, notes and memory in
`~/.orca/bots/gavin` and `~/.orca/bots/big-head`. Copy those folders first if you want to delete a bot. Your own lines for them in
`factory/local/souls/` and `factory/local/roles/` (`design-lead.md`, `qa.md`) stay there and are no longer read: move what you still want to
`erlich.md`, `gilfoyle.md`, `designer.md` or `checker.md`. `update.sh --rollback` brings the old team back; unpause the bots then.

If you edited Erlich's `.claude/settings.json`, the update keeps it: take `"Artifact"` out of `permissions.deny` yourself, or Erlich cannot
open Claude Design.

**Images.** Erlich can make up to `FACTORY_IMAGES` (3) images per issue with `imagine.sh`. It uses Codex on this Mac, signed in with your
account, and counts against that account's limit. `FACTORY_IMAGE_CMD` names another command, `FACTORY_IMAGES=0` turns it off. Without a
tool the design goes on without images.

## 5. Choose the models

Every scheduled job is one row of `factory/stations.tsv`: which bot runs it, on which schedule, with
which models, and which script decides whether there is work at all. Change it in the Team panel or in
`factory/local/stations.tsv`, for example `check` TAB `chain=opus:opus`. The `chain` column lists models
in order of preference: `codex:gpt-6.3-astra,opus:opus,fable:claude-fable-5-2` means GPT through Codex, then Opus
when Codex is out of limit, then Fable. Without Codex on the Mac, its entries are skipped.

**Say once which models you have**, in `factory/local/config.sh`, best first:

```sh
FACTORY_MODELS="opus sonnet"              # no Codex, no Fable
FACTORY_MODELS="opus codex:gpt-6.2-sol"   # and this Codex model wherever a station uses Codex
```

Every station leaves out the models you did not list; a station left with none runs your first one. The names of the build
lanes (`opus` for large work, `sonnet` for small) are only names: set any model in their rows. Labels: `opus`, `sonnet`, `haiku`,
`fable` (Claude Code), `codex`, and `omp`, `opencode` or `pi` with a `<provider>/<model>` they are signed in to, for example
`FACTORY_MODELS="opencode:openrouter/<vendor>/<model>"` to run every station on OpenCode. Any other agent an Orca bot can run on works
under its Orca id (`AGENTS` in `factory/bin/lib.sh`). Only the limits of Claude and Codex can be read, so put another agent last in a
chain, and the run log has token counts for Claude Code runs only. Empty means the table as written.

A chain may be a single model. A chain of `script:-` runs no model at all: the tick starts the script
named in the `task` column (the dev line's `ship` and `digest`). The dev line's defaults: builds on
Opus (`size:large`, effort medium) and Sonnet; `check` on GPT → Opus → Fable for large PRs (Fable first when the PR has a `risk:*` label) and
`check-small` on Sonnet → Opus for small ones; `factory/bin/squeeze.sh` lets Haiku shorten long logs.

**How much a bot reads.** `factory/bin/brief.sh --sizes` prints a table of what each station reads before it starts. Six settings in
`factory/config.sh` keep the rest short, each with its own way back (0): `FACTORY_RUN_FILTER`, `FACTORY_ISSUE_BRIEF`,
`FACTORY_RECHECK_FULL_PCT`, `FACTORY_PRECHECK_NEW`, `FACTORY_BRIEF_LEAN` and `FACTORY_BRIEF_PAGE`.

### Optional: an Anthropic API key through OMP

When the Claude account hits its 5-hour or weekly limit, every `opus`, `sonnet`, `haiku` and `fable`
model stops. The `omp` label keeps a station going on an Anthropic API key instead: the run goes to
[OMP](https://github.com/can1357/oh-my-pi) (the agent Orca ships as "OMP") with
`--model anthropic/<model id>`, billed per token, and the tick never counts it as limited. Put it last
in a chain so it only runs when Claude is out, for example `opus:opus,omp:anthropic/claude-opus-5-5`.

1. Create a key at [platform.claude.com](https://platform.claude.com/settings/keys) (set a spend limit
   on the workspace, since bots can spend a lot).
2. Give the key to OMP only, so Claude Code keeps using your subscription. Either put it in OMP's own
   env file:
   ```sh
   mkdir -p ~/.omp && touch ~/.omp/.env && chmod 600 ~/.omp/.env
   echo 'ANTHROPIC_API_KEY=sk-ant-...' >> ~/.omp/.env   # or open the file in an editor
   ```
   or add `ANTHROPIC_API_KEY` to OMP's environment in Orca: **Settings → Agents → OMP**. Do **not**
   export it in your shell profile or Claude Code's environment: Claude Code would then bill every Claude
   bot to the key instead of the subscription. An OMP Anthropic login (`/login anthropic`) outranks the key;
   log out of it if you want OMP on the key.
3. Check it: `omp models anthropic` lists the models, and
   `omp -p --model anthropic/claude-opus-5-5 "say ok"` answers.
4. Add `omp:anthropic/<model>` to the chains you want (in `local/stations.tsv` or in the Team panel), commit
   and merge `factory/`.

## 6. Adapt it to your project

These parts are written for Puff. Change them to fit your repo:

- **`tools/dev/verify.sh`**: `factory/bin/gate.sh` runs this script on every PR, instead of CI. Create
  it in your repo so that it builds, tests and exits non-zero on failure.
- **`factory/bin/run-app.sh`**: starts the app for real use. **`factory/bin/ship-release.sh`**: Puff's
  release per milestone (export, sign and notarize, push to itch.io with butler, smoke in the QA
  guest, roll back on a red smoke); set `FACTORY_ITCH_TARGET`, `FACTORY_NOTARY_PROFILE` and
  `FACTORY_RELEASE_AUTH_ENDPOINT`, replace the steps with yours, or remove the `release` row from
  `stations.tsv`.
- **The QA guest** (`factory/bin/vm.sh`, `factory/vm/build-image.sh`): a macOS 27 tart VM where the
  checker runs each design's E2E steps. Set `FACTORY_VM_IMAGE`, `FACTORY_VM_PROCESSES` and
  `FACTORY_VM_APP_DATA`, adapt the app path and log, or check without a guest.
- **`factory/PLAYBOOK.md`** and **`factory/roles/`**: the process and each role's project notes.
  Replace Puff's specifics (the `GOALS.md` path, the architecture list, design-system links) with
  yours.
- **Files the playbook expects in your repo:** an `AGENTS.md` at the root (bots read it first), an
  issue template at `.github/ISSUE_TEMPLATE/factory.md`, and your product goals in
  `docs/product/GOALS.md`.

Then check the scripts:

```sh
for t in factory/tests/*-test.sh; do bash "$t" >/dev/null || echo "FAILED: $t"; done
```

Commit `factory/` and the files above to your default branch. Station runs work in fresh worktrees
of that branch.

## 7. Start the schedule

```sh
factory/bin/setup-bots.sh
orca automations list                # shows "<repo> · Nhịp"
```

This creates one automation, **Nhịp**, on Laurie, running every 5 minutes. Each tick, its precheck
(`.git/factory/bin/nhip.sh`, which moves the factory's own worktree `<repo>-wt/factory-live` to the
newest base branch and runs its `factory/bin/tick.sh`, so merged factory fixes are live at once) looks at the rows of `stations.tsv` whose time has come. For each station it
runs the station's own work check, and starts a run on the first model in the chain that still has
limit. When there is no work, no model runs, so an idle factory costs nothing. Run the script again
after you edit `stations.tsv`.

It also creates **Watch: <repo> Nhịp switched off** (every 30 minutes, 8:00 to 22:00). If Nhịp's own
automation is switched off or deleted, nothing inside the factory can say so; the watch tells you once in
Laurie's chat, after two looks in a row. It uses no model tokens while Nhịp is on. Its script is
`factory/bin/nhip-watch.sh`; the copy that runs is in `~/.orca/factory-watch/<repo>/`, and running
`setup-bots.sh` again after an update refreshes it.

## 8. Give it work

Talk to **Monica** in Orca about what you want. She asks what it is for, writes a design for each
small issue (size, "Done when", the E2E steps, milestone), and sends you the waiting designs in one
batch. You approve a design with `design:ok`; from then on the pipeline runs by itself:

```
idea → design → (design:ok) → ready → building → check → approved → merged → released per milestone
```

To approve once per milestone instead, put these in `factory/local/config.sh` (recommended for a new project; all are off
until you set them):

```sh
FACTORY_APPROVAL=pack        # one page per milestone: goal, design, technology, roadmap
FACTORY_ONE_MILESTONE=2      # finish the current milestone; a free lane may start one task of the next
FACTORY_MILESTONE_CHECK=1    # use the whole milestone once before its version is released
```

Monica then sends you one page, you answer "ok" or "ok, but change X", and you hear from Monica again when the milestone is out.
The bots still always ask before money, accounts, legal terms, posts in your name, deleting or moving user data, and
production changes that cannot be undone. `design:ok` you gave earlier stays valid.

One check per PR, its depth set by the size: `size:chore` gate only, `size:small` gate + E2E in the QA
guest, `size:large` gate + code read + E2E. Two failed check rounds park a PR (`factory:parked`), which
blocks nothing; Monica finds the cause and changes something before it goes back, once. Every evening the digest issue sums up the day (read only); a stuck report and a
triage run keep milestones and ETAs current.

## 9. Watch it and see what it costs

Install **[Bot Metrics](https://github.com/ngoclinh93qt/orca-bot-metrics)**, the companion Orca
plugin:

```sh
orca plugin install ngoclinh93qt/orca-bot-metrics      # then again with --approve <fingerprint>
orca plugin open ngoclinh93qt.bot-metrics --panel bot-metrics
```

Its **Canvas** follows every issue and PR through the stages above, live, from the factory's run log.
**Optimize** ranks what to change to spend fewer tokens, and **Did it work?** checks each change you
make.

## Day to day

| To… | Do |
|---|---|
| Pause everything | `touch "$(git rev-parse --git-common-dir)/factory/nhip/paused"`, or turn Nhịp off in Orca (the watch reminds you once) |
| Resume | remove that `paused` file |
| See what ran | `$(git rev-parse --git-common-dir)/factory/runs.jsonl` ([bot run log standard](../engine/spec/README.md)), or Bot Metrics |
| See script errors | `$(git rev-parse --git-common-dir)/factory/logs/errors.log` |
| Send feedback to the improver | label an issue `factory:feedback`, or tell Monica |
| Lend QA the real mouse for one run | label the PR `qa:mouse-ok` |

## Update, go back, reset

Once `factory/` is pushed, `~/orca-bot-factory/update.sh /path/to/your-repo` or **Update** in the panel brings it to the version of
this repository:

- `--check` (**Preview**) says what is new, what of yours is kept and where the default changed under it. It writes nothing.
- It checks the new version first: syntax, the factory's tests, a trial tick that dispatches nothing.
- It pauses dispatching and lets running work finish; no run is stopped. After `FACTORY_UPDATE_WAIT_MIN` minutes (30) it gives up
  for now and says what it waited for. Claims, open PRs, rounds, plans and decisions are not touched.
- It backs up the commit, the databases, the souls and the bot settings to `.git/factory/backups/` (the last 3), then pushes one
  commit. A step that fails after that takes the update back by itself. Cut off at any point, run it again.
- A bot's `SOUL.md` is replaced only when it is one a release shipped. One you edited is kept.
- `--rollback` (**Go back**) returns to the version before with a new commit. Work and changes made since stay.

`reset.sh --list <repo>` names what you changed as items (`config:FACTORY_WIP_PRS`, `stations:check`, `bot:gilfoyle`, `kept:<path>`…);
`reset.sh <item> <repo>` returns one to the default and `--all` returns everything but your hooks and which project this is.
`--check` shows it first, `--undo` takes it back.

## When something is off

- **Nothing runs:** check that Nhịp is on (`orca automations list`) and that the `paused` file is
  gone, then read `factory/nhip/error.log` in the git common dir.
- **A label command fails with a Projects (classic) error:** use `factory/bin/label.sh`, not
  `gh pr edit`.
- **The disk fills up:** each run deletes its worktree when it finishes, and old `bot-*` worktrees are
  swept after `FACTORY_WT_MAX_AGE_HOURS`. Shared build folders are capped by `FACTORY_TARGET_MAX_GB`.
- **A model is out of limit:** the chain in `stations.tsv` moves to the next model on its own.
- **"factory/local/stations.tsv cannot be used":** a line there is wrong; the message names it, and the last good table runs on.
