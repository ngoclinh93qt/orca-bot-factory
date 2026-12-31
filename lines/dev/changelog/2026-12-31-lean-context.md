# 2026-12-31: bots read less to know the same (0.10.0)

Everything a bot prints is read again at each later call of its run. In 509 runs of one project over three weeks, searches and file
reads were 65% of what the shell printed, and outputs over 8,000 characters were 64%. The rules were already there (`squeeze.sh`,
`Explore`); a bot had to remember them. Now they are in the scripts it calls anyway.

**The brief is no longer cut.** Most builder and check runs got a 2 KB preview of their 30–40 KB of rules and needed about two more calls to read
the rest. `brief.sh` prints it in parts that fit (`FACTORY_BRIEF_PAGE`), and only the settings the station's text names
(`FACTORY_BRIEF_LEAN`). `brief.sh --sizes` shows what each station reads before it starts.

**Logs: `run.sh <kind> -- <command>`** for tests, builds, lint, CI and E2E. One line when it passes; the first errors with `file:line`
when it fails, found by pattern without a model; the same errors again are named, not printed again. A failed gate prints its errors too:
its last 40 lines often missed the first one (`FACTORY_RUN_FILTER`).

**Search: `find.sh [--issue <n>] <word>…`** looks in the code, the decisions, the issues and the artifacts, 5 lines each. With `--issue` the
next run on that issue gets the results.

**Issues: `issue.sh <n>`** prints the request word for word, the decisions, the last check's findings and, from the second read on, only
the new comments (`FACTORY_ISSUE_BRIEF`).

**A second check reads the fix.** `recheck.sh` tells the checker to read what changed since its last check, or the whole PR when the fix
is over 30% of it or the PR is `risk:*`. Before, a second check looked at the old findings only, so it can cost a little more now
(`FACTORY_RECHECK_FULL_PCT`).

**Triage** starts a model only for an issue opened or changed since its last run; what a run left is tried again once a day
(`FACTORY_PRECHECK_NEW`).

**Messages between bots** have at most 150 words and one point. 2–4 chores in the same area are designed as one issue, so one build and one
PR carry them.

These are on after an update. To go back to how it was, in `factory/local/config.sh`, each on its own:

```
FACTORY_BRIEF_PAGE=0
FACTORY_BRIEF_LEAN=0
FACTORY_RUN_FILTER=0
FACTORY_ISSUE_BRIEF=0
FACTORY_RECHECK_FULL_PCT=0
FACTORY_PRECHECK_NEW=0
```

**What to watch over the next 20 PRs:** checks passed the first time, defects found after a release, and how often a bot opens a full log.
If one gets clearly worse, turn off the one setting behind it.

The shell's output limit for bots stays at 20,000 characters. When an output went over it, the bot opened the saved file in 62% of the cases,
so a lower limit would add calls instead of saving them.
