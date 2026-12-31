#!/usr/bin/env bash
# The approval pack of a milestone: the owner approves one page, not every issue (config.sh FACTORY_APPROVAL=pack; Monica runs this).
#   pack.sh send "<milestone>" <pack.md>                    before the page goes to the owner: keeps it as the next version
#   pack.sh approve "<milestone>" "<owner's words>" [pack.md]   the owner said yes. With a file: "ok, but change X", the page as changed.
#                                                           Labels design:ok on every issue of the milestone that has a size
#   pack.sh hold "<milestone>" "<owner's words>"            "not now": no reminders until it is sent again
#   pack.sh small <issue> "<why>"                           Monica approves a small fix that changes no design and no technical direction
#   pack.sh list | waiting | show "<milestone>"             every version; the ones without an answer; the page
# With packs on, design:ok counts only in a milestone with an approved pack, for a small fix, and for issues that had it before.
# Test: factory/tests/pack-test.sh
. "$(dirname "$0")/lib.sh"
cmd="${1:?send|approve|hold|small|list|waiting|show}"; shift
page() { # file: it must hold what the owner decides on, short enough to read in about two minutes
	local h words; [ -s "$1" ] || die "no such page: $1"
	for h in Goal Design Technology Roadmap; do grep -qiE "^#+ *$h" "$1" || die "the page needs a \"## $h\" section (PLAYBOOK §Navigator, Approval pack)"; done
	words="$(wc -w <"$1" | tr -d ' ')"; [ "$words" -le 500 ] || die "the page has $words words; two minutes of reading is at most 500. Leave out what is not the owner's to decide"
}
issues_of() { # milestone -> "<issue> <1 when it has a size>" for its open issues that are not ideas or epics
	gh issue list -R "$FACTORY_REPO" --state open --author "$FACTORY_OWNER" --limit 500 --json number,labels,milestone --jq . | jq -r --arg t "$1" '.[]
		| select((.milestone.title // "") == $t) | [.labels[].name] as $l | select(any($l[]; . == "factory:idea" or . == "factory:epic") | not)
		| "\(.number) \(if any($l[]; test("^size:(chore|small|large)$")) then 1 else 0 end)"'
}
case "$cmd" in
send)
	t="${1:?milestone}"; f="${2:?pack.md}"; page "$f"
	[ "$t" != Later ] || die "Later is parked work, not a milestone to approve"
	n="$(issues_of "$t" | wc -l | tr -d ' ')"
	[ "$n" -gt 0 ] || die "\"$t\" has no open issue: check the milestone's title"
	[ "$n" -ge 3 ] && [ "$n" -le 7 ] || echo "factory: note: \"$t\" has $n issues; a milestone is 3 to 7" >&2
	read -r v new <<<"$(book pack-send "$t" <"$f")"
	[ "$new" = True ] || { echo "version $v of \"$t\" is the same page: do not send it again"; exit 0; }
	log_run navigator "-" pack-sent 0 "$t v$v"
	echo "kept as version $v of \"$t\". Now send the page to the owner, in one message" ;;
approve)
	t="${1:?milestone}"; said="${2:?the owner\'s words}"
	[ -z "${3:-}" ] || { page "$3"; book pack-send "$t" <"$3" >/dev/null; }
	v="$(book pack-answer "$t" approved "$said")"
	log_run navigator "-" pack-approved 0 "$t v$v"
	echo "version $v of \"$t\" is approved"
	while read -r n sized; do
		[ -n "$n" ] || continue
		if [ "$sized" = 1 ]; then label_add "$n" design:ok; echo "#$n design:ok"; else echo "#$n has no size:chore|small|large yet: finish its design, then label.sh $n +design:ok"; fi
	done < <(issues_of "$t")
	echo "Move each issue whose design is finished to ready (stage.sh issue <n> ready)" ;;
hold)
	v="$(book pack-answer "${1:?milestone}" hold "${2:?the owner\'s words}")"
	log_run navigator "-" pack-hold 0 "$1 v$v"; echo "version $v of \"$1\" waits; no reminders" ;;
small)
	n="${1:?issue}"; why="${2:?why it changes no design and no direction}"
	[ "${FACTORY_APPROVAL:-issue}" = pack ] || die "FACTORY_APPROVAL is issue: the owner approves each design"
	l="$(gh api "repos/$FACTORY_REPO/issues/$n/labels" --jq '.[].name')"
	grep -qxE 'size:(chore|small)' <<<"$l" || die "#$n is not size:chore or size:small: it belongs in a pack"
	no="$(grep -E '^(risk:.*|needs:design|needs:arch)$' <<<"$l" || true)"
	[ -z "$no" ] || die "#$n has $(paste -sd' ' - <<<"$no"): it belongs in a pack"
	book small "$n" "$why"; label_add "$n" design:ok
	log_run navigator "issue#$n" small-approved 0 "$why"
	echo "#$n design:ok (a small fix; it is listed in the daily summary)" ;;
list) book pack-list ;;
waiting) book pack-waiting ;;
show) book pack-show "${1:?milestone}" ;;
*) die "command must be send, approve, hold, small, list, waiting or show" ;;
esac
