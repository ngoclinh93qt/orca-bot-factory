#!/usr/bin/env bash
# Triage precheck: exit 0 and print the numbers of the owner's open factory issues that have no milestone yet
# (any factory:* label except the digest and compass bookkeeping issues); exit 1 when there are none, 2 when GitHub cannot be read.
# Also exit 1 while the repo has no milestone with a due date: until the owner approves the goal slices, triage would
# only park everything in Later.
# For the tick (FACTORY_TICK=1, FACTORY_PRECHECK_NEW=1) an issue the last triage run already saw is no reason to start a model again:
# exit 1 when none was opened or changed since that run ended. What it left is tried again a day later.
. "$(dirname "$0")/lib.sh"
if ! dated="$(gh api "repos/$FACTORY_REPO/milestones?state=open&per_page=100" --jq '[.[] | select(.due_on != null)] | length')"; then
	echo "factory: has-triage: could not read the milestones" >&2; exit 2
fi
[ "${dated:-0}" -gt 0 ] || exit 1
if ! list="$(gh api "repos/$FACTORY_REPO/issues?state=open&creator=$FACTORY_OWNER&per_page=100" --paginate --jq '.[]
	| select(.pull_request | not) | select(.milestone == null)
	| select([.labels[].name | select(startswith("factory:"))] | any(. != "factory:digest" and . != "factory:compass"))
	| "\(.number) \(.updated_at // "")"')"; then
	echo "factory: has-triage: could not read the open issues" >&2; exit 2
fi
[ -n "$list" ] || exit 1
if [ -n "${FACTORY_TICK:-}" ] && [ "${FACTORY_PRECHECK_NEW:-1}" != 0 ] && [ -f "$RUNS" ]; then
	# The newest triage run that did its work (run-end.sh writes the line), if it ended less than a day ago.
	last="$(jq -Rnr 'reduce (inputs | fromjson? | objects | select(.station == "run" and .ref == "triage" and .result == "ok")) as $r ("";
		$r.time) | if . != "" and (now - (fromdateiso8601? // 0)) < 86400 then . else "" end' "$RUNS")" || last=""
	[ -z "$last" ] || awk -v t="$last" '$2 == "" || $2 > t { f = 1 } END { exit !f }' <<<"$list" || exit 1
fi
cut -d' ' -f1 <<<"$list"
