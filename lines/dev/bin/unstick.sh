#!/usr/bin/env bash
# Work that is stuck needs a change, not another try (config.sh FACTORY_UNSTICK).
#   unstick.sh show <issue>                                 its file, made without a model: what went round, why it was sent back, each round's commit, cost
#   unstick.sh fix <issue> <cause> "<what you changed>" [rework|check|ready|design|arch]
#        brief      the request was wrong or unclear: "Done when" is rewritten       plan     the approach was wrong: Richard changed it
#        model      the same mistake again: moves to the Opus lane                   check    the check was wrong or gives different answers
#        process    no verdict, a lost claim, a script error                         too-big  split into new issues
#        not-worth  costs more than it gives: dropped, or moved to Later
#      The first five send it back to the bots, once per task: the counts start afresh, with at most 4 more runs. too-big and not-worth do not.
#   unstick.sh block <issue> decision|unclear "<one line>"  it waits for the owner's decision (needs-human), or for a clear request (design)
#   unstick.sh list                                         everything that waits now, since when and for whom
#   unstick.sh causes [<days>]                              the causes of the last days (14), most tasks first; 3 tasks with one cause: a fault of the factory
# Test: factory/tests/unstick-test.sh
. "$(dirname "$0")/lib.sh"
cmd="${1:?show|fix|block|list|causes}"; shift
num() { [[ "${1:-}" =~ ^[0-9]+$ ]] || die "an issue number, please"; echo "$1"; }
pr_of() { gh pr list -R "$FACTORY_REPO" --state open --limit 200 --json number,headRefName | jq -r --arg n "$1" '[.[] | select(.headRefName | startswith("factory/\($n)-")) | .number] | max // empty'; }
case "$cmd" in
show)
	n="$(num "${1:-}")"; pr="$(pr_of "$n")"
	{ read -r _; read -r runs; read -r tokens; } < <("$(dirname "$0")/loops.sh" task "issue#$n"; echo; echo; echo) || true
	echo "# Stuck: issue #$n${pr:+, PR #$pr}"
	book blocks | awk -F'\t' -v r="issue#$n" '$1 == r { print $2 ", since " $3 ": " $5 }'
	past="$(book past "issue#$n")"; [ -z "$past" ] || printf '\nIt was stuck before (when, cause, what was changed):\n%s\n' "$past"
	printf '\n%s runs, %s tokens since the beginning. Counts:\n' "${runs:-0}" "${tokens:-0}"
	"$(dirname "$0")/loops.sh" show "issue#$n"
	[ -n "$pr" ] || exit 0
	gh pr view "$pr" -R "$FACTORY_REPO" --json additions,deletions,changedFiles,comments | jq -r '
		"\nDiff: +\(.additions) -\(.deletions) in \(.changedFiles) files\n\nEach check (verdict, commit, first lines of the report):",
		(.comments[].body | select(startswith("<!-- factory:check:")) | capture("^<!-- factory:check:(?<v>[a-z-]+)( sha=(?<s>[0-9a-f]+))? -->\\n(?<b>[\\s\\S]*)")
			| "- \(.v) \((.s // "")[0:12]): \(.b | split("\n") | map(select(length > 0 and (startswith("#") | not))) | .[0:4] | join(" ") | .[0:500])")' ;;
fix)
	n="$(num "${1:-}")"; cause="${2:?cause}"; changed="${3:?what you changed}"; to="${4:-}"; ref="issue#$n"
	[ "${FACTORY_UNSTICK:-1}" != 0 ] || die "FACTORY_UNSTICK is 0: move it with stage.sh"
	labels="$(gh api "repos/$FACTORY_REPO/issues/$n/labels" --jq '.[].name')"
	# Parked before the book knew about it.
	book is-stuck "$ref" 2>/dev/null || ! grep -qxF factory:parked <<<"$labels" || book block "$ref" stuck Monica parked
	what="$(book can-fix "$ref" "$cause")" || exit 1
	pr="$(pr_of "$n")"
	case "$to" in '') [ -n "$pr" ] && to=rework || to=ready ;; ready | design | arch) ;; rework | check) [ -n "$pr" ] || die "#$n has no open PR to send to $to" ;; *) die "stage must be rework, check, ready, design or arch" ;; esac
	if [ "$cause" = model ]; then
		! grep -qxF size:large <<<"$labels" && ! { [ -n "$pr" ] && [ "$(lane_of pr "$pr")" = opus ]; } || die "#$n is already in the Opus lane: pick another cause (plan, too-big)"
	fi
	tokens="$("$(dirname "$0")/loops.sh" task "$ref" | sed -n 3p)"
	book fix "$ref" "$cause" "$changed" "${tokens:-0}" || exit 1
	if [ "$what" = stop ]; then
		log_run unstick "$ref" "stopped:$cause" 0 "$changed"
		gh issue comment "$n" -R "$FACTORY_REPO" --body "Stuck, cause: **$cause**. $changed" >/dev/null
		set_stage issue "$n" idea
		echo "#$n does not go back to the bots. Now close it${pr:+ and PR #$pr}, or set its milestone to Later"; exit 0
	fi
	log_run unstick "$ref" "unstuck:$cause" 0 "$changed"
	body="$(printf '<!-- factory:unstuck cause=%s -->\nWas stuck, cause: **%s**. Changed: %s\n\nIt goes back to **%s** once; stuck again, it is split, dropped or moved to Later.' "$cause" "$cause" "$changed" "$to")"
	gh issue comment "$n" -R "$FACTORY_REPO" --body "$body" >/dev/null
	[ -z "$pr" ] || gh pr comment "$pr" -R "$FACTORY_REPO" --body "$body" >/dev/null
	if [ "$cause" = model ]; then
		for x in "$n" $pr; do label_add "$x" builder:opus routed:escalated; label_rm "$x" builder:sonnet; done
		[ -n "$pr" ] || { label_add "$n" size:large; label_rm "$n" size:small size:chore; } # a new build is sent by its size
	fi
	case "$to" in
	rework) set_stage pr "$pr" rework; set_stage issue "$n" building ;;
	check) set_stage pr "$pr" check; set_stage issue "$n" check ;;
	*) set_stage issue "$n" "$to" ;;
	esac
	echo "#$n goes back to $to: $cause" ;;
block)
	n="$(num "${1:-}")"; kind="${2:?decision|unclear}"; why="${3:?one line: what is missing}"
	case "$kind" in decision) who="the owner" to=needs-human ;; unclear) who=Monica to=design ;; *) die "kind must be decision or unclear" ;; esac
	book block "issue#$n" "$kind" "$who" "$why"
	set_stage issue "$n" "$to"; log_run unstick "issue#$n" "blocked:$kind" 0 "$why"
	echo "#$n waits for $who; the bots take other work" ;;
list) book blocks ;;
causes)
	days="$(num "${1:-14}")"; out="$(book causes "$days")"
	[ -n "$out" ] || { echo "nothing was stuck in the last $days days"; exit 0; }
	printf 'cause\ttasks\ttokens\twhich\n%s\n' "$out"
	while IFS=$'\t' read -r cause count _ which; do
		[ "$count" -ge 3 ] || continue
		had="$(gh issue list -R "$FACTORY_REPO" --state open --label factory:idea --limit 200 --json number,title | jq -r --arg t "Factory: stuck on $cause" '[.[] | select(.title | startswith($t)) | .number][0] // empty')"
		if [ -n "$had" ]; then echo "$cause: a fault of the factory, not of the tasks. Issue #$had is open already: add $which to it"
		else echo "$cause: a fault of the factory, not of the tasks. Open one factory:idea titled \"Factory: stuck on $cause\" with $which as the evidence, what to change and how to measure it"; fi
	done <<<"$out" ;;
*) die "command must be show, fix, block, list or causes" ;;
esac
