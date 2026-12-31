<p align="center"><img src="docs/images/hero.jpg" alt="Orca Bot Factory: seven bots, the steps from design to release, and the Team panel with sample tasks" width="100%"></p>

# Orca Bot Factory

A team of [Orca](https://orca.dev) bots that builds a real product: it picks up GitHub issues, builds them, checks each pull request once,
ships, and releases per milestone. You talk to one bot and approve the designs.

It builds Puff, a small macOS desktop companion. The playbook and role notes come from that project, so adapt them to yours.

**[Install](docs/INSTALL.md)** · **[The panels](docs/PANEL.md)** · **[How it works](docs/HOW-IT-WORKS.md)** · **[What changed](news.json)**

## How a task goes

```
your idea → design → you approve → build → check → merge → release
```

1. **Tell Monica what you want.** Monica questions it and writes the design, with the designer or the architect when it needs them.
2. **Say yes.** Approving the design is the only routine step that waits for you. One setting makes it one page per milestone.
3. **The scheduler does the rest.** Every 5 minutes a script looks for work and starts the next bot. No work, no tokens.

Two failed checks park a pull request instead of trying forever, and a change reaches the main branch only with a green gate.

## The team

| | Bot | Job |
|---|---|---|
| <img src="bots/monicai/avatar.svg" width="36" alt=""> | **Monica**, the coordinator | Turns your ideas into designs and issues, and reports what is stuck. The one you talk to |
| <img src="bots/richard/avatar.svg" width="36" alt=""> | Richard | Decides how a change fits the system, and checks the health of the code |
| <img src="bots/erlich/avatar.svg" width="36" alt=""> | Erlich | Takes a design from the brief to the spec, with the images it needs |
| <img src="bots/dinesh/avatar.svg" width="36" alt=""> | Dinesh | Turns an approved issue into a tested pull request |
| <img src="bots/gilfoyle/avatar.svg" width="36" alt=""> | Gilfoyle | Reads the code and uses the app, once per pull request. Audits security weekly |
| <img src="bots/laurie/avatar.svg" width="36" alt=""> | Laurie | Merges, releases and handles incidents |
| <img src="bots/jared/avatar.svg" width="36" alt=""> | Jared | Turns shipped work into updates, and feedback into ideas |

You can open any bot's chat to ask what it did. A change you ask for there goes to Monica, so it gets the same design, your yes and the same check.

## See what they do

The **Team** panel in Orca shows every task from idea to done, who holds it, what it waits for and what needs you. Press a task, a bot or a
chat and the right chat opens. It reads this machine only, so looking costs no tokens.

<img src="docs/images/board.jpg" alt="The Board tab with sample tasks: a row of bots, one task that needs a decision, and six columns from Idea to Done" width="100%">

It also has a map of the bots, a list of every chat, and an editor for the stations, their schedules and models: [docs/PANEL.md](docs/PANEL.md).

## Set it up

You need macOS, Orca with Claude Code (Codex is optional), `gh`, `jq`, and a script that builds and tests your project.

**From Orca:** install the plugin and open its panel, which walks you through six steps.

```sh
orca plugin install ngoclinh93qt/orca-bot-factory      # then again with --approve <fingerprint>
orca plugin open ngoclinh93qt.bot-factory --panel bot-factory
```

**From the terminal:**

```sh
git clone https://github.com/ngoclinh93qt/orca-bot-factory ~/orca-bot-factory
~/orca-bot-factory/install.sh --line dev /path/to/your-repo   # then put your settings in factory/local/config.sh
cd /path/to/your-repo
gh auth refresh -s project && factory/bin/setup-github.sh      # labels, board, digest issue, branch protection
# create the seven bots in Orca, copy their souls and claude-settings.json from bots/
factory/bin/setup-bots.sh                                      # one scheduler, every 5 minutes
```

The step-by-step guide, with what to adapt from Puff to your project and how to choose your models, is [docs/INSTALL.md](docs/INSTALL.md).
To let your agent do it, copy `skill/orca-bot-factory` into its skills folder (for Claude Code, `~/.claude/skills/`).

## Update without losing your changes

Press **Update** in the panel, or:

```sh
~/orca-bot-factory/update.sh --check /path/to/your-repo      # what an update would do; changes nothing
~/orca-bot-factory/update.sh /path/to/your-repo              # update; the bots use it within 5 minutes
~/orca-bot-factory/update.sh --rollback /path/to/your-repo   # back to the version before, keeping the work done since
~/orca-bot-factory/reset.sh --list /path/to/your-repo        # what you changed; reset.sh <item> puts one back, --undo returns it
```

<img src="docs/images/update.jpg" alt="An update in six steps: preview, check on a copy, wait for running work, back up, apply in one commit, resume. When applying fails it goes back and says why" width="100%">

`factory/` is the default and is replaced. What you change lives in `factory/local/` and stays. The first update moves your existing edits
there, and keeps a file whole when it cannot tell your part from the default.

<img src="docs/images/local.jpg" alt="factory/ is the default and every update replaces it; factory/local/ holds only what you changed and no update writes there; the bots run both together" width="100%">

An update is one commit on `origin/<base>` that touches only `factory/`, or a pull request when the branch does not take the push. No run is
ever killed: work still running after 30 minutes postpones the update.

## See what it costs

A bot team spends a lot of tokens. **[Bot Metrics](https://github.com/ngoclinh93qt/orca-bot-metrics)**, the companion plugin, shows what each
bot and station costs, where the tokens go, and a ranked list of what to change. It reads the factory's run log and needs no setup.

```sh
orca plugin install ngoclinh93qt/orca-bot-metrics      # then again with --approve <fingerprint>
```

<a href="https://github.com/ngoclinh93qt/orca-bot-metrics"><img src="docs/images/bot-metrics.jpg" alt="Bot Metrics" width="100%"></a>

## License

MIT. See [LICENSE](LICENSE).
