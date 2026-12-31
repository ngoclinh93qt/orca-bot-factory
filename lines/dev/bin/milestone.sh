#!/usr/bin/env bash
# A milestone from its proposal to its last check.
#   milestone.sh new "G<n> · <slice>" <YYYY-MM-DD> <description.md>   creates it. The description has Goal, Done when, Not included and Version
#   milestone.sh next                     the milestone whose issues are all closed and that waits for its last check; exit 1 when there is none
#                                         (the precheck of the station milestone-check; off unless FACTORY_MILESTONE_CHECK=1)
#   milestone.sh show <number>            its description, the newest build and what was done, for the last check
#   milestone.sh verdict <number> pass|fail <report.md> <sha>     pass closes it, so its Version is released; fail opens one issue in it with the report
#   milestone.sh summary <number>         what Monica needs for the one message to the owner: new, left out, cost, next
# Test: factory/tests/milestone-test.sh
. "$(dirname "$0")/lib.sh"
cmd="${1:?new|next|show|verdict|summary}"; shift
num() { [[ "${1:-}" =~ ^[0-9]+$ ]] || die "a milestone number, please"; echo "$1"; }
get() { gh api "repos/$FACTORY_REPO/milestones/$1"; }
issues() { gh api "repos/$FACTORY_REPO/issues?milestone=$1&state=all&per_page=100" --paginate --jq '.[] | select(.pull_request | not) | "\(.number)\t\(.state)\t\(.state_reason // "")\t\(.title)"'; }
line() { sed -nE "s/^[*# ]*$1[*]*:[* ]*//Ip" | head -1; } # name: the text of that line of a description on stdin
case "$cmd" in
new)
	t="${1:?title}"; due="${2:?due date}"; f="${3:?description.md}"
	[[ "$t" =~ ^G[0-9]+\ ·\ .+ ]] || die "the title is \"G<n> · <slice>\", for example \"G2 · Sign in on a second Mac\""
	[[ "$due" =~ ^20[0-9]{2}-[0-9]{2}-[0-9]{2}$ ]] || die "the due date is YYYY-MM-DD"
	[ -s "$f" ] || die "no such file: $f"
	for h in Goal "Done when" "Not included" Version; do grep -qiE "^[*# ]*$h" "$f" || die "the description needs \"$h\""; done
	tr -d '\r' <"$f" | grep -qE '^Version: *[0-9]+\.[0-9]+\.[0-9]+ *$' || die "the description needs a line \"Version: x.y.z\" and nothing else on it: the release reads it"
	have="$(gh api "repos/$FACTORY_REPO/milestones?state=open&per_page=100" --jq '.[].title')"
	! grep -qixF "$t" <<<"$have" || die "\"$t\" is there already"
	same="$(grep -E "^${t%% *} " <<<"$have" || true)"
	[ -z "$same" ] || printf 'factory: note: open milestones of the same goal, use one of them when the work fits:\n%s\n' "$same" >&2
	gh api -X POST "repos/$FACTORY_REPO/milestones" -f "title=$t" -f "due_on=${due}T12:00:00Z" -F "description=@$f" --jq '"milestone \(.number): \(.html_url)"' ;;
next)
	[ "${FACTORY_MILESTONE_CHECK:-0}" = 1 ] || exit 1
	list="$(gh api "repos/$FACTORY_REPO/milestones?state=open&per_page=100" | jq -r '[.[] | select(.due_on != null and .open_issues == 0 and .closed_issues > 0)] | sort_by(.due_on)[]
		| [.number, ((.description // "") | test("(?im)^[*# ]*done when")), .title] | @tsv')" || die "could not read the milestones"
	while IFS=$'\t' read -r n done_when t; do
		[ -n "$n" ] || continue
		read -r st _ <<<"$(book final-state "$n")"; [ "$st" != pass ] || continue
		if [ "$done_when" != true ]; then
			[ -f "$STATE_DIR/logs/.no-done-when-$n" ] || { echo "$(now) milestone.sh: milestone $n ($t) has every issue closed but no \"Done when\": it cannot get its last check" >>"$STATE_DIR/logs/errors.log"; touch "$STATE_DIR/logs/.no-done-when-$n"; }
			continue
		fi
		echo "milestone $n $t"; exit 0
	done <<<"$list"
	exit 1 ;;
show)
	n="$(num "${1:-}")"; git -C "$REPO_ROOT" fetch -q origin "$FACTORY_BASE" 2>/dev/null || true
	get "$n" | jq -r '"# \(.title)\n\n\(.description // "(no description)")"'
	echo; echo "Newest build: $(git -C "$REPO_ROOT" rev-parse "origin/$FACTORY_BASE")"
	echo; echo "Done in it:"; issues "$n" | awk -F'\t' '$2 == "closed" && $3 != "not_planned" { print "- #" $1 " " $4 }' ;;
verdict)
	n="$(num "${1:-}")"; v="${2:?pass|fail}"; f="${3:?report.md}"; sha="${4:?the commit you checked}"
	case "$v" in pass | fail) ;; *) die "the verdict is pass or fail" ;; esac
	[ -s "$f" ] || die "no such report: $f"
	git -C "$REPO_ROOT" fetch -q origin "$FACTORY_BASE" 2>/dev/null || true
	[[ "$sha" =~ ^[0-9a-f]{40}$ ]] && git -C "$REPO_ROOT" merge-base --is-ancestor "$sha" "origin/$FACTORY_BASE" 2>/dev/null || die "$sha is not a commit of $FACTORY_BASE: the last check runs on its newest build"
	IFS=$'\t' read -r state open title < <(get "$n" | jq -r '[.state, .open_issues, .title] | @tsv')
	[ "$state" = open ] || die "milestone $n is closed already"
	[ "$open" = 0 ] || die "milestone $n has $open open issues again: no last check yet"
	if [ "$v" = fail ]; then
		# Its issue keeps the milestone open; when that is closed, the last check runs again.
		read -r _ before <<<"$(book final-state "$n")"
		stage=design; [ "$((before + 1))" -lt "$FACTORY_MAX_ROUNDS" ] || stage=needs-human
		url="$(gh issue create -R "$FACTORY_REPO" --title "Last check of $title failed" --milestone "$title" --label "factory:$stage" --body-file "$f")" || die "could not open the issue; no verdict written"
		book final "$n" fail "$title" <"$f" >/dev/null
		log_run milestone-check "issue#${url##*/}" fail "$((before + 1))" "$title sha=$sha"
		echo "$title: fail. $url is Monica's ($stage)"; exit 0
	fi
	gh api -X PATCH "repos/$FACTORY_REPO/milestones/$n" -f state=closed >/dev/null || die "could not close milestone $n; no verdict written"
	book final "$n" pass "$title" <"$f" >/dev/null
	log_run milestone-check "-" pass 0 "$title sha=$sha"
	echo "$title: pass, closed. The release station takes its Version" ;;
summary)
	n="$(num "${1:-}")"; m="$(get "$n")"; ver="$(jq -r '.description // ""' <<<"$m" | tr -d '\r' | line Version)"
	jq -r '"# \(.title) (\(.state))"' <<<"$m"
	rel=""; [ -z "$ver" ] || [ ! -f "$RUNS" ] || rel="$(jq -Rr --arg v "v$ver" 'fromjson? | objects | select(.station == "release" and .ref == $v) | .result' "$RUNS" | tail -1)"
	echo "Release: ${ver:-no version}${ver:+, ${rel:-not released yet}}"
	list="$(issues "$n")"; tokens=0 runs=0
	echo; echo "New:"; awk -F'\t' '$2 == "closed" && $3 != "not_planned" { print "- #" $1 " " $4; f = 1 } END { if (!f) print "- nothing" }' <<<"$list"
	echo; echo "Left out:"; { awk -F'\t' '$2 != "closed" || $3 == "not_planned" { print "- #" $1 " " $4 }' <<<"$list"; jq -r '.description // ""' <<<"$m" | line "Not included" | sed 's/^/- /'; } | grep . || echo "- nothing"
	for i in $(cut -f1 <<<"$list"); do
		{ read -r _; read -r r; read -r t; } < <("$(dirname "$0")/loops.sh" task "issue#$i"; echo; echo; echo) || true
		runs=$((runs + ${r:-0})) tokens=$((tokens + ${t:-0}))
	done
	echo; echo "Used: $runs bot runs, $(awk -v t="$tokens" 'BEGIN { printf "%.1fM", t / 1e6 }') tokens (without Codex)"
	echo; echo "Next:"; gh api "repos/$FACTORY_REPO/milestones?state=open&per_page=100" | jq -r '[.[] | select(.due_on != null and .open_issues > 0)] | sort_by(.due_on)[0:1][] | "- \(.title), due \(.due_on[0:10]), \(.open_issues) open"' ;;
*) die "command must be new, next, show, verdict or summary" ;;
esac
