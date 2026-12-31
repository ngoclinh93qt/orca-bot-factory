# 2026-12-31: milestones get finished, and stuck work needs a change (0.12.0)

**On after the update:**

- **Stuck work goes back only with a cause and a change** (`FACTORY_UNSTICK=1`). `stage.sh` refuses to move a parked task to the bots.
  `unstick.sh show <issue>` prints its file without a model, `unstick.sh fix <issue> <cause> "<what changed>"` sends it back, once per
  task. Stuck again, it is split, dropped or moved to Later. The check rounds and the counts of each loop start afresh after a fix; the
  runs go on counting with 4 more allowed, a token cap with half as much again. `FACTORY_MAX_ROUNDS` is what it was. Before, any move
  by hand gave a task its full share again.
- **The stuck report tells each thing once** (`FACTORY_STUCK_ONCE=1`), and again only when its reason changes. Parked work stays in it
  until it has a cause. A day with nothing new has no report.
- `unstick.sh causes` ranks why work got stuck; three tasks with one cause make one issue about the factory.
- The state folder has a new file, `ledger.db` (SQLite, two tables): what was approved, by whose words and when, and what is blocked and who clears it.

**Off until you set it** (`factory/local/config.sh`):

- `FACTORY_APPROVAL=pack`: you approve one page per milestone (`pack.sh`), not each design. `design:ok` then counts only in a milestone
  with an approved page, for small fixes Monica approved (listed in the daily summary), and where you had given it before. The bots
  still always ask before money, accounts, legal terms, posts in your name, user data and what cannot be undone.
- `FACTORY_ONE_MILESTONE=2`: the current milestone is finished first, in the order that frees most other work. A lane with nothing to take
  there helps the next approved one, `FACTORY_SPILL_WIP` (1) task at a time, never on files an open PR touches. `0` and `1` are as before.
- `FACTORY_MILESTONE_CHECK=1`: when all issues of a milestone are closed, Gilfoyle uses the newest build against the milestone's
  "Done when". Pass closes it, so its version is released; fail opens one issue in it. New station row `milestone-check`.

To go back to how it was: `FACTORY_UNSTICK=0` and `FACTORY_STUCK_ONCE=0`.
