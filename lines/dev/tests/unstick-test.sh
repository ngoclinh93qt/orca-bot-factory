#!/usr/bin/env bash
# Tests pack.sh, unstick.sh and milestone.sh, and the refusal in stage.sh, with a fake gh that keeps labels, on a copy of factory/ in a temp repo.
# Run when one of them changes: bash factory/tests/unstick-test.sh
set -uo pipefail
export FACTORY_LEDGER_DIRECT=1
src="$(cd "$(dirname "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git init -q "$tmp/repo" && cp -R "$src" "$tmp/repo/factory"; cd "$tmp/repo" || exit 1
git -c user.name=t -c user.email=t@t commit -q --allow-empty -m x; git update-ref refs/remotes/origin/main HEAD; sha="$(git rev-parse HEAD)"
bin=factory/bin; S=.git/factory; mkdir -p "$S/logs"; runs="$S/runs.jsonl"
export D="$tmp/d"; mkdir -p "$D"; : >"$D/calls"
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails+1)); fi; }
has() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$2' in '$3'"; fails=$((fails+1)) ;; esac; }
# Fake gh. Labels: $D/l<n>, one per line. Issues of the lists: $D/issues (JSON). PR #7 (branch factory/9-x) closes issue #9, its comments $D/comments.
gh() {
	local q=. a prev="" n l
	for a in "$@"; do [ "$prev" != --jq ] || q="$a"; prev="$a"; done
	case "$*" in
	*"-X DELETE"*labels*) n="${4#*issues/}"; n="${n%%/*}"; l="${4##*/}"; l="${l//%3A/:}"; grep -vxF "$l" "$D/l$n" >"$D/x"; mv "$D/x" "$D/l$n" ;;
	*"-X POST"*/labels*) n="${4#*issues/}"; n="${n%%/*}"; for a in "$@"; do case "$a" in labels\[\]=*) grep -qxF "${a#*=}" "$D/l$n" 2>/dev/null || echo "${a#*=}" >>"$D/l$n" ;; esac; done ;;
	*"-X POST"*milestones*) echo "$*" >>"$D/calls"; echo '{"number":4,"html_url":"https://x/4"}' | jq -r "$q" ;;
	*"-X PATCH"*milestones*) echo "$*" >>"$D/calls" ;;
	*/labels*) n="${2#*issues/}"; n="${n%%/*}"; jq -R '{name:.}' "$D/l$n" | jq -s . | jq -r "$q" ;;
	"api graphql"*) echo '{"data":{"repository":{"pullRequest":{"closingIssuesReferences":{"nodes":[{"number":9}]}}}}}' | jq -r "$q" ;;
	*milestones\?*) jq -r "$q" "$D/milestones" ;;
	*milestone=*) jq -r "$q" "$D/of" ;;
	*milestones/*) n="${2##*/}"; jq --argjson n "$n" '.[] | select(.number == $n)' "$D/milestones" | jq -r "$q" ;;
	"pr list"*) jq -r "$q" "$D/prs" ;;
	"pr view"*labels*) jq -R '{name:.}' "$D/l7" | jq -s '{labels:.}' | jq -r "$q" ;;
	"pr view"*) jq -s '{additions:10,deletions:2,changedFiles:3,comments:[.[]|{body:.}]}' "$D/comments" | jq -r "$q" ;;
	"issue list"*) jq -r "$q" "$D/issues" ;;
	"issue create"*) echo "$*" >>"$D/calls"; echo "https://x/issues/77" ;;
	"pr comment"* | "issue comment"*) echo "$*" >>"$D/calls" ;;
	*) echo "fake gh: unknown '$*'" >&2; return 1 ;;
	esac
}; export -f gh
labels() { sort "$D/l$1" | paste -sd' ' -; }
last() { tail -1 "$runs" | jq -r '"\(.station) \(.ref) \(.result)"'; }
db() { python3 $bin/milestones.py $S/ledger.db "$@"; }
echo '[{"number":7,"headRefName":"factory/9-x"}]' >"$D/prs"; echo '[]' >"$D/issues"
stuck() { printf 'factory:parked\nsize:small\nbuilder:sonnet\n' >"$D/l9"; printf 'factory:parked\nbuilder:sonnet\n' >"$D/l7"; db block issue#9 stuck Monica "$1"; }

# ---- stuck work
jq -n '"<!-- factory:check:changes sha=0123456789abcdef -->\n# Check\nThe list is empty after a restart"' >"$D/comments"
printf '%s\n' '{"station":"run","ref":"-","result":"ok","note":"item=issue#9 model=m tokens=5000000","ws":"a"}' >"$runs"
stuck "sent back twice"
out="$($bin/stage.sh pr 7 rework 2>&1)"; check "stage.sh sends no stuck work back" 1 "$?"; has "and says how to" "unstick.sh fix 9" "$out"
check "it stays parked" "builder:sonnet factory:parked" "$(labels 7)"
$bin/stage.sh pr 7 approved >/dev/null 2>&1; check "the owner can still approve it" 0 "$?"; stuck "sent back twice"
out="$($bin/unstick.sh show 9)"; has "its file: the reason" "sent back twice" "$out"; has "why it was sent back" "changes 0123456789ab: The list is empty" "$out"; has "the cost" "1 runs, 5000000 tokens" "$out"; has "the size" "+10 -2 in 3 files" "$out"
$bin/unstick.sh fix 9 because "a new try with nothing" >/dev/null 2>&1; check "an unknown cause is refused" 1 "$?"
$bin/unstick.sh fix 9 brief "again" >/dev/null 2>&1; check "and an empty change" 1 "$?"
$bin/unstick.sh fix 9 model "the same mistake twice, a stronger lane" >/dev/null; check "model: to the Opus lane, back to rework" "builder:opus factory:rework routed:escalated" "$(labels 7)"
check "and in the log" "unstick issue#9 unstuck:model" "$(last)"
check "the comment that starts the rounds afresh" 1 "$(grep -c '^pr comment 7.*<!-- factory:unstuck cause=model' "$D/calls")"
$bin/stage.sh pr 7 check >/dev/null 2>&1; check "it moves again" 0 "$?"
stuck "sent back twice, again"
out="$($bin/unstick.sh fix 9 plan "another approach by Richard" 2>&1)"; check "stuck again: not back a second time" 1 "$?"; has "split, drop or Later" "too-big" "$out"
$bin/unstick.sh fix 9 too-big "split into #12 and #13" >/dev/null; check "too-big: out of the queue" "builder:sonnet factory:idea size:small" "$(labels 9)"
$bin/unstick.sh block 9 decision "which account pays" >/dev/null; check "a decision waits apart" "factory:needs-human" "$(grep factory: "$D/l9")"
has "and is listed with who clears it" "decision" "$($bin/unstick.sh list | grep 'the owner')"
for n in 21 22 23; do db block issue#$n stuck Monica x; db fix issue#$n brief "Done when rewritten" 1000000; done
out="$($bin/unstick.sh causes)"; has "the causes are ranked" $'brief\t3\t3000000' "$(sed -n 2p <<<"$out")"; has "three with one cause: a fault of the factory" "Open one factory:idea titled \"Factory: stuck on brief\"" "$out"
echo '[{"number":60,"title":"Factory: stuck on brief"}]' >"$D/issues"; has "only one issue for it" "Issue #60 is open already" "$($bin/unstick.sh causes)"

# ---- packs
export FACTORY_APPROVAL=pack; p="$tmp/p.md"
jq -n '[{number:31,l:["size:small"]},{number:32,l:["size:large"]},{number:33,l:[]},{number:34,l:["size:small","factory:idea"]}] | map({number,milestone:{title:"G1 · Now"},labels:(.l|map({name:.}))})' >"$D/issues"
: >"$D/l31"; : >"$D/l32"; : >"$D/l33"; : >"$D/l34"
printf '## Goal\n' >"$p"; $bin/pack.sh send "G1 · Now" "$p" >/dev/null 2>&1; check "a page without its sections is refused" 1 "$?"
printf '## Goal\n## Design\n## Technology\n## Roadmap\n' >"$p"
$bin/pack.sh send "G9 · None" "$p" >/dev/null 2>&1; check "so is a milestone without issues" 1 "$?"
has "sent as version 1" "version 1" "$($bin/pack.sh send "G1 · Now" "$p" 2>&1)"; has "the same page is not sent twice" "do not send it again" "$($bin/pack.sh send "G1 · Now" "$p" 2>&1)"
has "it waits" "G1 · Now" "$($bin/pack.sh waiting)"
echo "Blue, not green" >>"$p"; out="$($bin/pack.sh approve "G1 · Now" "ok but blue" "$p")"
has "\"ok, but change X\": the changed page is approved" "version 2" "$out"; has "an issue without a size is named" "#33 has no size" "$out"
check "design:ok on the sized ones only" "design:ok design:ok - -" "$(cat "$D/l31") $(cat "$D/l32") $(cat "$D/l33")- $(cat "$D/l34")-"
has "its words are kept" "ok but blue" "$($bin/pack.sh list)"; check "nothing waits now" "" "$($bin/pack.sh waiting)"
echo size:small >"$D/l41"; $bin/pack.sh small 41 "a typo on the sign-in page" >/dev/null; check "a small fix" "design:ok size:small" "$(labels 41)"
for l in risk:money needs:design needs:arch; do printf 'size:small\n%s\n' "$l" >"$D/l42"; $bin/pack.sh small 42 x >/dev/null 2>&1; check "not with $l" 1 "$?"; done
echo size:large >"$D/l43"; $bin/pack.sh small 43 x >/dev/null 2>&1; check "not a large one" 1 "$?"

# ---- milestones
f="$tmp/m.md"; printf 'Goal: people sign in\nDone when: a new user is in\nNot included: teams\nVersion: 1.2.0\n' >"$f"
jq -n '[{number:3,title:"G1 · Sign in",state:"open",due_on:"2027-01-05T12:00:00Z",open_issues:0,closed_issues:2,description:"Goal: x\nDone when: y\nNot included: teams\nVersion: 1.2.0"},
 {number:5,title:"G2 · Mail",state:"open",due_on:"2027-02-05T12:00:00Z",open_issues:3,closed_issues:0,description:"Done when: z"}]' >"$D/milestones"
echo '[{"number":9,"state":"closed","state_reason":"completed","title":"Sign in"},{"number":10,"state":"closed","state_reason":"not_planned","title":"Teams"}]' >"$D/of"
$bin/milestone.sh new "Sign in" 2027-01-05 "$f" >/dev/null 2>&1; check "a title without its goal is refused" 1 "$?"
$bin/milestone.sh new "G1 · Sign in" 2027-01-05 "$f" >/dev/null 2>&1; check "so is one that is there already" 1 "$?"
sed -i '' /Done/d "$f"; $bin/milestone.sh new "G1 · Out" 2027-01-05 "$f" >/dev/null 2>&1; check "and one without Done when" 1 "$?"
printf 'Goal: g\nDone when: d\nNot included: n\nVersion: 1.3.0\n' >"$f"; out="$($bin/milestone.sh new "G1 · Out" 2027-01-05 "$f" 2>&1)"; has "a good one is made" "https://x/4" "$out"; has "the open ones of its goal are named" "G1 · Sign in" "$out"
$bin/milestone.sh next >/dev/null; check "no last check by default" 1 "$?"
export FACTORY_MILESTONE_CHECK=1; check "every issue closed: its last check" "milestone 3 G1 · Sign in" "$($bin/milestone.sh next)"
has "with what to check" "Done when: y" "$($bin/milestone.sh show 3)"
echo "The list is empty" >"$tmp/r.md"
$bin/milestone.sh verdict 3 pass "$tmp/r.md" 1234567 >/dev/null 2>&1; check "no verdict without a commit of the base branch" 1 "$?"
$bin/milestone.sh verdict 5 pass "$tmp/r.md" "$sha" >/dev/null 2>&1; check "nor with open issues" 1 "$?"
$bin/milestone.sh verdict 3 fail "$tmp/r.md" "$sha" >/dev/null; check "fail: one issue in that milestone" 1 "$(grep -c '^issue create.*--milestone G1 · Sign in --label factory:design' "$D/calls")"
$bin/milestone.sh verdict 3 fail "$tmp/r.md" "$sha" >/dev/null; check "the second time: for Monica to decide" 1 "$(grep -c '^issue create.*factory:needs-human' "$D/calls")"
check "a failed milestone is not closed" 0 "$(grep -c 'PATCH' "$D/calls")"
$bin/milestone.sh verdict 3 pass "$tmp/r.md" "$sha" >/dev/null; check "pass closes it" 1 "$(grep -c 'PATCH repos/.*/milestones/3 -f state=closed' "$D/calls")"
$bin/milestone.sh next >/dev/null; check "and it is not checked again" 1 "$?"
out="$($bin/milestone.sh summary 3)"; has "summary: new" "- #9 Sign in" "$out"; has "left out" "- #10 Teams" "$out"; has "cost" "1 bot runs, 5.0M tokens" "$out"; has "next" "G2 · Mail, due 2027-02-05, 3 open" "$out"; has "release" "1.2.0, not released yet" "$out"
[ "$fails" -eq 0 ] && echo "all ok" || { echo "$fails failed"; exit 1; }
