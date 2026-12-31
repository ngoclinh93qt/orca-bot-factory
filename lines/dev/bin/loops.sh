#!/usr/bin/env bash
# Counts how often a task went round without getting further, and parks it at the limit. Read from runs.jsonl; no model runs.
#   loops.sh show <pr#n|issue#n>    the counts, one "<kind> <n>/<limit>" per line, then runs and tokens
#   loops.sh after <pr#n|issue#n>   called by run-end.sh when a run on it ends: at a limit, parks the PR and its issue with the reason
# Kinds, with their limits in FACTORY_LOOP_MAX (config.sh; a kind left out has no limit):
#   no-verdict  checks in a row without a verdict           restart   builds in a row that left nothing new
#   gate-fail   builds in a row ending on the same error    conflict  passed the check, then had to be built or checked again
#   (sent-back: verdict.sh parks at FACTORY_MAX_ROUNDS. infra stops the station, not the task: run-end.sh.)
# FACTORY_TASK_MAX_RUNS: model runs on one task, of any kind. FACTORY_PR_TOKEN_CAP: tokens on one task, with a warning at 75%.
# A task is an issue with its PRs. The counts start afresh after a park here, so a task someone moves on gets its full share again.
. "$(dirname "$0")/lib.sh"
cmd="${1:?show|after}"; ref="${2:?pr#n|issue#n}"
[[ "$ref" =~ ^(pr|issue)#[0-9]+$ ]] || die "not a task: $ref"
case "$cmd" in show | after) ;; *) die "command must be show or after" ;; esac
[ -f "$RUNS" ] || exit 0
out="$(python3 -I - "$RUNS" "$ref" "${FACTORY_LOOP_MAX-}" "${FACTORY_TASK_MAX_RUNS:-0}" "${FACTORY_PR_TOKEN_CAP:-0}" "${FACTORY_MAX_ROUNDS:-2}" <<'PY'
import json, re, sys
path, ref, limits, max_runs, cap, rounds = sys.argv[1:]
def num(s):
    m = re.fullmatch(r"([0-9.]+)([KMB]?)", s.strip().upper())
    if not m: sys.exit(f"not a number: {s}")
    return int(float(m[1]) * {"": 1, "K": 1e3, "M": 1e6, "B": 1e9}[m[2]])
cap, max_runs = num(cap), num(max_runs)
limits = {k: int(v) for k, v in re.findall(r"([a-z-]+)=(\d+)", limits)}
rows = []
for line in open(path, errors="ignore"):
    try: e = json.loads(line)
    except ValueError: continue
    if isinstance(e, dict): rows.append({**e, **{k: str(e.get(k) or "") for k in ("station", "ref", "result", "note", "ws")}})
# A run that claimed an issue and opened a PR ties the two together.
task, by_ws = {ref}, {}
for e in rows:
    if e["station"].startswith("builder") and e["ws"] and e["result"] in ("claimed", "claimed-rework", "opened"):
        by_ws.setdefault(e["ws"], set()).add(e["ref"])
while more := {r for s in by_ws.values() if s & task for r in s} - task: task |= more
def fresh(): return dict.fromkeys(("no-verdict", "restart", "gate-fail", "conflict"), 0), 0, 0, 0, "", False, False
n, runs, tokens, sent, sig, passed, warned = fresh()
for e in rows:
    st, res = e["station"], e["result"]
    if st == "run":
        m = re.match(r"item=(\S+) model=\S+ tokens=(\d+)(?: sig=(\w+))?", e["note"])
        if not m or m[1] not in task: continue
        tokens += int(m[2])
        if res in ("idle", "infra", "limited"): continue
        runs += 1
        if res == "ok": n.update({"no-verdict": 0, "restart": 0, "gate-fail": 0})
        elif res == "gate-fail": n[res] = n[res] + 1 if m[3] == sig else 1; sig = m[3]
        elif res in n: n[res] += 1
    elif e["ref"] not in task: continue
    elif st == "loops":
        if res.startswith("parked:"): n, runs, tokens, sent, sig, passed, warned = fresh()
        elif res == "cap-warning": warned = True
    elif (st.startswith("builder") and res == "opened") or (st == "check" and res in ("pass", "changes", "parked", "parked:protected")):
        n["conflict"] += passed
        passed = st == "check" and res in ("pass", "parked:protected")
        sent += res in ("changes", "parked")
over = next((k for k in n if limits.get(k) and n[k] >= limits[k]), "")
over = over or ("runs" if max_runs and runs >= max_runs else "tokens" if cap and tokens >= cap else "-")
print("OVER", over); print("WARN", int(bool(cap and not warned and tokens >= cap * .75))); print("TASK", *sorted(task))
print(f"sent-back {sent}/{rounds}")
for k in n: print(f"{k} {n[k]}/{limits.get(k, '-')}")
print(f"runs {runs}/{max_runs or '-'}"); print(f"tokens {tokens}/{cap or '-'}")
PY
)" || die "could not count the loops of $ref"
get() { sed -n "s/^$1 //p" <<<"$out"; }
counts="$(sed -E '/^[A-Z]/d' <<<"$out")"
if [ "$cmd" = show ]; then echo "$counts"; exit 0; fi
over="$(get OVER)"
[ "$over" != - ] || [ "$(get WARN)" = 1 ] || exit 0
# The comment goes to the task's newest open PR, else to its issue.
pr="" issue=""
for t in $(get TASK | tr ' ' '\n' | sort -t'#' -k2,2nr); do
	case "$t" in
	issue#*) issue="${issue:-${t#*#}}" ;;
	pr#*) [ -n "$pr" ] || [ "$(gh api "repos/$FACTORY_REPO/pulls/${t#*#}" --jq .state)" != open ] || pr="${t#*#}" ;;
	esac
done
kind=pr n="$pr"; [ -n "$pr" ] || kind=issue n="$issue"
[ -n "$n" ] || exit 0
if [ "$over" = - ]; then
	gh "$kind" comment "$n" -R "$FACTORY_REPO" --body "⚠️ This task has used $(get tokens) tokens (\`FACTORY_PR_TOKEN_CAP\`). At the cap it is parked." >/dev/null
	log_run loops "$kind#$n" cap-warning 0 "tokens $(get tokens)"
	exit 0
fi
stage="$(pr_stages "$n")" || die "could not read the stage of #$n; counted again when its next run ends"
# Finished, or already waiting for someone: nothing to stop.
case ",$stage," in *,approved,* | *,parked,* | *,needs-human,* | ,,) exit 0 ;; esac
c="$(get "$over")"; c="${c%/*}"
case "$over" in
no-verdict) what="$c checks in a row ended without a verdict" ;;
restart) what="$c builds in a row ended with nothing new" ;;
gate-fail) what="$c builds in a row ended on the same gate error" ;;
conflict) what="it passed the check and then had to be built or checked again $c times (the base branch keeps moving, or the owner's answer is missing)" ;;
runs) what="it took $c model runs (\`FACTORY_TASK_MAX_RUNS\`)" ;;
tokens) what="it used $c tokens (\`FACTORY_PR_TOKEN_CAP\`)" ;;
esac
[ -z "$pr" ] || set_stage pr "$pr" parked || die "could not park PR #$pr"
[ -z "$issue" ] || set_stage issue "$issue" parked || die "could not park #$issue"
log_run loops "$kind#$n" "parked:$over" 0 "$what"
gh "$kind" comment "$n" -R "$FACTORY_REPO" --body "→ **parked**: $what. No bot takes it until it is moved on with \`factory/bin/stage.sh $kind $n <stage>\`. Change what stops it first: split it, fix the cause, or answer the open question.

$(sed 's/^/- /' <<<"$counts")" >/dev/null
echo "parked $kind#$n: $what"
