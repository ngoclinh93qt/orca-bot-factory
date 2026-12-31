# Dev line configuration: the defaults (example values from Puff). An update replaces this file. Put your values in factory/local/config.sh,
# only the ones that differ: it is loaded at the end of this file. The Improver may propose changes there (except the safety limits, see PLAYBOOK §Improver).
# The next line remembers the settings written ${X:-...} below that the caller set for one command: they win over local/config.sh too.
_fl_env=""; for _fl_v in $(sed -nE 's/^(FACTORY_[A-Z0-9_]+)="\$\{FACTORY_[A-Z0-9_]+:-.*/\1/p' "${BASH_SOURCE[0]}"); do if [ -n "${!_fl_v:-}" ]; then printf -v _fl_q '%s=%q;' "$_fl_v" "${!_fl_v}"; _fl_env="$_fl_env$_fl_q"; fi; done
FACTORY_REPO="acme/app"
FACTORY_OWNER="acme"
FACTORY_BASE="main"
FACTORY_MAIN_CHECKOUT="/path/to/app"
FACTORY_STATUS_CONTEXT="factory/checks"
FACTORY_PROJECT_TITLE="Puff · Product Factory"
FACTORY_MAX_ROUNDS=2          # safety: only the owner may raise it
FACTORY_PROTECTED_PATHS="factory/ tools/dev/verify.sh .github/"   # safety: a PR touching one never reaches approved by bots alone (verdict.sh parks it for the owner); only the owner may change it
FACTORY_LOOP_MAX="${FACTORY_LOOP_MAX:-no-verdict=2 gate-fail=2 restart=2 conflict=2}"   # loops.sh: a task that goes round this often without getting further is parked; leave a kind out, FACTORY_LOOP_MAX="" in local/config.sh = off
FACTORY_TASK_MAX_RUNS="${FACTORY_TASK_MAX_RUNS:-8}"   # loops.sh: model runs on one task (issue and PR), of any kind, before it is parked; 0 = off
FACTORY_PR_TOKEN_CAP="${FACTORY_PR_TOKEN_CAP:-0}"     # loops.sh: tokens on one task before it is parked, e.g. 20M (a warning at 75%); Codex runs are not counted; 0 = off
FACTORY_MODELS="${FACTORY_MODELS:-}"                  # the models you have, best first, e.g. "opus sonnet" or "opus codex:gpt-6.2-sol": every station leaves out the others, and an id here replaces the one in stations.tsv; empty = the chains as written
FACTORY_SQUEEZE_MODEL="${FACTORY_SQUEEZE_MODEL:-claude-haiku-5-5}"   # squeeze.sh: the Claude model that shortens long output; without it the output is cut to its start and end
FACTORY_RUN_FILTER="${FACTORY_RUN_FILTER:-1}"          # run.sh and a failed gate print the errors found by pattern, not the log; 0 = as before (Haiku; the gate's last 40 lines)
FACTORY_ISSUE_BRIEF="${FACTORY_ISSUE_BRIEF:-1}"        # issue.sh prints the request, the decisions, the last findings and only the new comments; 0 = the whole thread
FACTORY_RECHECK_FULL_PCT="${FACTORY_RECHECK_FULL_PCT:-30}"   # recheck.sh: a second check reads the last findings and what changed since; the whole PR again when the fix is over this percent of it or for risk:*; 0 = the findings only
FACTORY_PRECHECK_NEW="${FACTORY_PRECHECK_NEW:-1}"      # has-triage.sh starts a triage run only for issues opened or changed since the last one (what is left: once a day); 0 = every hour while one is left
FACTORY_BRIEF_LEAN="${FACTORY_BRIEF_LEAN:-1}"          # brief.sh prints only the settings the station's text names; 0 = all of them
FACTORY_BRIEF_PAGE="${FACTORY_BRIEF_PAGE:-18000}"      # brief.sh prints a longer brief in parts of this many characters, so the bot's shell does not cut it (limit 20,000); 0 = in one piece
FACTORY_IMAGES="${FACTORY_IMAGES:-3}"                 # imagine.sh: images the Designer may make for one issue, with Codex on this Mac; 0 = none
FACTORY_IMAGE_CMD="${FACTORY_IMAGE_CMD:-}"             # imagine.sh: your own image command instead of Codex: it reads the description on stdin and writes the PNG named by its last argument
FACTORY_ARCH_CRITIC="${FACTORY_ARCH_CRITIC:-one-way}"   # critique.sh: another model critiques an architecture note: one-way = only with a step that cannot be undone; always = every note; off = none
FACTORY_CRITIC_CHAIN="${FACTORY_CRITIC_CHAIN:-codex:,opus:opus}"   # critique.sh: who reads it, best first (codex or a Claude model; "codex:" = the model Codex is set to)
FACTORY_RISK_MODEL="${FACTORY_RISK_MODEL:-fable}"      # the model label that goes first in the check of a risk:* PR (it must be in the check station's chain); "" in local/config.sh = the chain's own order
FACTORY_REQUIRE_SUMMARY="${FACTORY_REQUIRE_SUMMARY:-1}"   # open-pr.sh refuses a PR without the Builder's summary; 0 = opens it with a line saying there is none
FACTORY_PROTECT_BRANCH="${FACTORY_PROTECT_BRANCH:-1}"      # safety: setup-github.sh protects FACTORY_BASE on GitHub (a PR with a green gate, no force-push or deletion; protect-branch.sh); only the owner may change it
FACTORY_PROTECT_ADMINS="${FACTORY_PROTECT_ADMINS:-0}"      # 0: admins (the owner, and so the bots on the owner's gh account) may push straight to main; 1 binds them too
FACTORY_WIP_OPUS=2
FACTORY_WIP_SONNET=3
FACTORY_WIP_PRS=3             # lean flow: at most this many PRs in flight (open, at a factory stage other than approved/parked)
FACTORY_LIAISON_ISSUE=37           # the Dev ↔ Marketing liaison issue (Jared)
FACTORY_APP="Godot"                # the app QA/Reviewer record and capture (app name or pid:N); run-app.sh runs Puff in Godot
FACTORY_EVIDENCE_BRANCH="factory-evidence"   # orphan branch holding evidence images/videos, embedded in PR comments
FACTORY_QA_BATCH_SIZE=5            # small user-visible work: with this many PRs queued, QA uses them all for real in one run
FACTORY_QA_BATCH_MAX_DAYS=3        # ...or when the oldest queued PR has waited this many days
FACTORY_CODEX_PROBE_MIN=60       # Codex/Fable limited with no reset time: the next tier works this many minutes, then the model gets one trial run
FACTORY_WT_MAX_AGE_HOURS="${FACTORY_WT_MAX_AGE_HOURS:-3}"        # bot-cleanup.sh (run at the start of each run) deletes clean, pushed bot-* worktrees older than this many hours
FACTORY_TARGET_MAX_GB=8           # build-slot.sh: a free Rust build slot (<repo>-wt/.targets/pool.<n>, one pool for every station) is wiped for a fresh build past this many GB (a fresh lean debug build is 4.8G, measured 2026-12-07)
FACTORY_BUILD_SLOTS=6             # build-slot.sh: build slots kept in the pool (5 build lanes + 1 check); free ones past this are removed
FACTORY_SCHEDULER="${FACTORY_SCHEDULER:-nhip}"   # setup-bots.sh: nhip = one automation "<project> · Nhịp" dispatching every station (tick.sh, #118); stations = one automation per station (the way back)
FACTORY_DISK_SWEEP="${FACTORY_DISK_SWEEP:-1}"   # disk-sweep.sh, started by every Nhịp tick: 0 turns it off. Removes Orca workspaces whose PR is merged/closed, idle target/ folders and idle build slots
FACTORY_DISK_SWEEP_MIN="${FACTORY_DISK_SWEEP_MIN:-60}"          # disk-sweep.sh runs at most this often (minutes)...
FACTORY_DISK_LOW_GB="${FACTORY_DISK_LOW_GB:-40}"             # ...but every tick while the disk has less than this free; still below after a sweep: a line in nhip/error.log (Medic)
FACTORY_DISK_WS_IDLE_HOURS="${FACTORY_DISK_WS_IDLE_HOURS:-2}"       # an Orca workspace of a merged/closed PR is removed once nothing in it changed for this long
FACTORY_DISK_WS_TARGET_IDLE_HOURS="${FACTORY_DISK_WS_TARGET_IDLE_HOURS:-24}"   # the target/ of an open Orca workspace is removed after this long without a build
FACTORY_DISK_SLOT_IDLE_HOURS="${FACTORY_DISK_SLOT_IDLE_HOURS:-2}"     # a build slot no worktree holds is emptied after this long unused
FACTORY_GOAL_ORDER="${FACTORY_GOAL_ORDER:-G1 G2 G3 G4}"  # claim order of goal milestones ("G<n> · <slice>"); the owner's decision, a GOALS.md-level change
FACTORY_UPDATE_WAIT_MIN="${FACTORY_UPDATE_WAIT_MIN:-30}"   # update.sh: how long an update waits for running work to finish before it is put off
FACTORY_APPROVAL="${FACTORY_APPROVAL:-issue}"          # what the owner approves: issue = each design (design:ok); pack = one page per milestone (pack.sh), and design:ok counts only where a pack is approved
FACTORY_SPILL_WIP="${FACTORY_SPILL_WIP:-1}"            # with FACTORY_ONE_MILESTONE=2: at most this many tasks of the next milestone open at once; 0 = none
FACTORY_MILESTONE_CHECK="${FACTORY_MILESTONE_CHECK:-0}"   # 1: when every issue of a milestone is closed, the checker checks its "Done when" on the newest build and closes it (milestone.sh), so its Version is released
FACTORY_UNSTICK="${FACTORY_UNSTICK:-1}"                # stuck work goes back to the bots only with a cause and what was changed (unstick.sh), once; 0 = moved by hand, as before
FACTORY_STUCK_ONCE="${FACTORY_STUCK_ONCE:-1}"          # the stuck report tells each thing once, again only when its reason changes (parked work: until it has a cause); 0 = everything every day
FACTORY_ONE_MILESTONE="${FACTORY_ONE_MILESTONE:-0}"   # 2: the current milestone first, and a lane with nothing to take there helps the next approved one (FACTORY_SPILL_WIP); 1: builders take new work only from the current milestone (ready_issues in lib-line.sh) until no bot can move it; 0: goal order only, a free lane takes the next milestone's work
FACTORY_ETA_DEFAULT_H=10          # eta.sh: factory hours from ready to merged when there is no history yet
FACTORY_STUCK_NEEDS_HUMAN_H=24    # stuck.sh: needs-human older than this many hours
FACTORY_STUCK_BUILD_H=8           # stuck.sh: building/rework this many factory hours (8-23h) with no new commit
FACTORY_STUCK_STAGE_H=12          # stuck.sh: review/qa/approved this many factory hours in the stage
FACTORY_STUCK_PREREADY_D=3        # stuck.sh: design/arch/idea in a dated milestone this many days
FACTORY_NEAR_DUE_DAYS=7           # stuck.sh: a new blocker on a milestone due within this many days is reported at once
FACTORY_VM_IMAGE="${FACTORY_VM_IMAGE:-tart-qa27}"  # vm.sh: the macOS 27 QA image it clones (prepare with factory/vm/build-image.sh)
FACTORY_VM_MAX="${FACTORY_VM_MAX:-1}"              # vm.sh: QA guests at once (Apple allows 2; 1 on a 16 GB Mac next to 5 build lanes)
FACTORY_VM_PROCESSES="${FACTORY_VM_PROCESSES:-App}"  # vm.sh: the app's process names in the guest (accessibility), main one first
FACTORY_VM_APP_DATA="${FACTORY_VM_APP_DATA:-App}"    # vm/build-image.sh: the app's folder in ~/Library/Application Support
FACTORY_ITCH_TARGET="${FACTORY_ITCH_TARGET:-acme/app:mac}"                     # ship-release.sh: the itch.io channel butler pushes to (<user>/<game>:<channel>)
FACTORY_BUTLER="${FACTORY_BUTLER:-$HOME/.local/share/itch-butler/butler}"     # ship-release.sh: itch's butler (logged in once by the owner)
FACTORY_NOTARY_PROFILE="${FACTORY_NOTARY_PROFILE:-app-notary}"                # ship-release.sh: your notarytool keychain profile name, for the packaging script
FACTORY_RELEASE_AUTH_ENDPOINT="${FACTORY_RELEASE_AUTH_ENDPOINT:-https://auth.example.com}"   # ship-release.sh: the sign-in server a production export points at
FACTORY_RELEASE_SINCE="${FACTORY_RELEASE_SINCE:-2026-12-07}"                  # has-release.sh: only milestones closed / hotfixes merged since this date (set it to the day you install)

# --- Engine settings (read by the shared scripts in factory/bin) ---
FACTORY_LINE="dev"
FACTORY_STAGES="idea design arch ready building review rework qa check approved parked needs-human"   # each is a factory:<stage> label (review and qa: the stages before the lean flow, kept so PRs still at them can move on)
FACTORY_PR_CLEAR_OFF_NEEDS_HUMAN="qa:needs-mouse"   # labels a PR loses when it leaves needs-human
FACTORY_TZ="Asia/Ho_Chi_Minh"                       # time zone of the cron column in stations.tsv
FACTORY_LEASE_TTL="builder-*=240 checker=120 reviewer=120 qa=120"   # section glob=minutes a run may hold its lease (others: 60)
FACTORY_BUDGET="${FACTORY_BUDGET:-}"                 # weekly token budget (budget.sh, #3): "all=<tokens> <section glob>=<tokens>", e.g. "all=1.5B builder-*=600M"; a station over it skips its slot (skip-budget); empty = off
FACTORY_BUDGET_MAX_AGE_H="${FACTORY_BUDGET_MAX_AGE_H:-24}"   # budget.sh: Bot Metrics' summary.json older than this is not trusted (the station runs as before)
FACTORY_HANDOFF_IDLE_MIN="${FACTORY_HANDOFF_IDLE_MIN:-0}"   # handoff.sh (#5): a run that resumes after a pause this long (minutes; the prompt cache lives 5, or 60 with the long cache) stops and leaves a note for a fresh run; 0 = off
FACTORY_INFRA_MAX="${FACTORY_INFRA_MAX:-3}"          # run-end.sh: runs in a row that failed on the machine (guest, network, sign-in) before the station stops and the Medic is called; 0 = never wait or stop
FACTORY_SHARED_TARGET="target"                      # the worktree build folder shared through the build pool (build-slot.sh; Rust: target); empty = none
FACTORY_CHAT_LANGUAGE="Vietnamese"                  # the language of the end-of-run summary sent to the owner's chat

# --- Your values (keep this last) ---
_fl_f="$(dirname "${BASH_SOURCE[0]}")/local/config.sh"; if [ -f "$_fl_f" ]; then . "$_fl_f"; eval "$_fl_env"; fi
