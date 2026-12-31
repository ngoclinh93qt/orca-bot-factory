#!/usr/bin/env bash
# Tests the claim order with FACTORY_ONE_MILESTONE=2 (lib-line.sh milestone_queue, milestones.py queue and spill) and which design:ok counts with
# FACTORY_APPROVAL=pack, with a fake gh. Run when either changes: bash factory/tests/milestone-queue-test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q && cp -R "$src" "$tmp/factory"; cd "$tmp" || exit 1
export FIX="$tmp/issues.json" PRS="$tmp/prs.json" FACTORY_GOAL_ORDER="G1 G2 G3 G4" FACTORY_ONE_MILESTONE=2 DOWN=""
gh() {
	case "$1 $2 $*" in
	"issue list "*) cat "$FIX" ;;
	"pr list "*) [ "$DOWN" != prs ] || return 1; cat "$PRS" ;;
	"issue view "*"--json body"*) [ "$3" != "$DOWN" ] || return 1; jq -r --argjson n "$3" '.[] | select(.number == $n) | .body' "$FIX" ;;
	"issue view "*"--json state"*) echo OPEN ;;
	esac
}; export -f gh
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails+1)); fi; }
order() { check "$1" "$2" "$(bash -c '. factory/bin/lib.sh; ready_issues "$1"' _ "${3:-opus}" 2>/dev/null | paste -sd' ' -)"; }
i() { # number title due body label...
	local n="$1" t="$2" d="$3" b="$4"; shift 4
	jq -cn --argjson n "$n" --arg t "$t" --arg d "$d" --arg b "$b" '{number:$n,body:$b,milestone:{title:$t,dueOn:(if $d == "" then null else $d end)},labels:($ARGS.positional|map({name:.}))}' --args "$@"
}
fix() { jq -s . >"$FIX"; }
pr() { jq -cn --arg h "$1" '{number:1,headRefName:$h,files:($ARGS.positional|map({path:.}))}' --args "${@:2}"; }
R="factory:ready design:ok"; L="size:large"; echo '[]' >"$PRS"
# shellcheck disable=SC2086
base() { # what the current milestone holds is given by the caller
	cat; i 20 "G2 · Next" 2026-12-30 "Area: src/mail/" $R $L; i 21 "G2 · Next" 2026-12-30 "" $R $L; i 30 "G3 · Far" 2027-01-30 "Area: src/far" $R $L; i 40 Later "" "Area: x" $R $L
}
# shellcheck disable=SC2086
{ { i 10 "G1 · Now" 2026-12-20 "" $R $L; i 11 "G1 · Now" 2026-12-20 "" $R $L; i 12 "G1 · Now" 2026-12-20 "Depends on: #11" factory:design; } | base; } | fix
order "the current milestone only, what others wait for first" "11 10"
# shellcheck disable=SC2086
{ { i 10 "G1 · Now" 2026-12-20 "" $R $L; i 50 "G4 · Fire" 2027-02-01 "" $R $L hotfix; } | base; } | fix
order "a hotfix first" "50 10"
DOWN=10 order "a dependency that cannot be read keeps the lane here" "50 10"
order "the other lane has nothing here and no spill of its size" "" sonnet

moving() { { i 10 "G1 · Now" 2026-12-20 "" factory:check design:ok $L; } | base | fix; }
moving; order "nothing to take here: one task of the next milestone, only with an Area" "20"
FACTORY_SPILL_WIP=0 order "FACTORY_SPILL_WIP=0: wait" ""
pr factory/10-x src/app/a.ts | jq -s . >"$PRS"; order "another area: still allowed" "20"
pr factory/10-x src/mail/a.ts | jq -s . >"$PRS"; order "an open PR touches the area: wait" ""
# shellcheck disable=SC2046
pr factory/10-x $(seq 100) | jq -s . >"$PRS"; order "a PR of 100 files or more touches everything" ""
echo '[]' >"$PRS"; DOWN=prs order "PRs that cannot be read: wait" ""
# shellcheck disable=SC2086
{ i 10 "G1 · Now" 2026-12-20 "" factory:building design:ok $L; } | base | fix; order "a build in progress without an Area: wait" ""
# shellcheck disable=SC2086
{ i 10 "G1 · Now" 2026-12-20 "**Area:** \`src/app/**\`, docs" factory:building design:ok $L; } | base | fix; order "with another Area: allowed" "20"
# shellcheck disable=SC2086
{ i 10 "G1 · Now" 2026-12-20 "" factory:parked design:ok $L; i 22 "G2 · Next" 2026-12-30 "" factory:check design:ok $L; } | base | fix; order "one spill task open already: wait" ""
# shellcheck disable=SC2086
{ i 10 "G1 · Now" 2026-12-20 "Depends on: #12" $R $L; i 12 "G1 · Now" 2026-12-20 "" factory:parked design:ok size:small; } | base | fix
order "blocked here: it stays in the list, the spill task comes after it" "10 20"
# shellcheck disable=SC2086
{ i 10 "G1 · Now" 2026-12-20 "" factory:design; } | base | fix; order "a milestone nobody approved is not the current one" "20 21"

# Packs: design:ok counts from the first look for what had it, then only where a pack is approved or for a small fix.
export FACTORY_APPROVAL=pack
mk() { factory/bin/pack.sh "$@" 2>&1; }; page() { printf '# P\n## Goal\n%s\n## Design\n## Technology\n## Roadmap\n' "$1" >"$tmp/p.md"; }
export FACTORY_LEDGER_DIRECT=1
# shellcheck disable=SC2086
i 10 "G1 · Now" 2026-12-20 "" $R $L | fix; order "packs switched on: what the owner had approved stays valid" "10"
# shellcheck disable=SC2086
{ i 11 "G1 · Now" 2026-12-20 "" $R $L; } | fix; order "a design:ok set by hand later does not count" ""
page one; mk send "G1 · Now" "$tmp/p.md" >/dev/null; order "sent is not approved" ""
python3 factory/bin/milestones.py .git/factory/ledger.db pack-answer "G1 · Now" approved "ok" >/dev/null; order "approved: it counts" "11"
page two; mk send "G1 · Now" "$tmp/p.md" >/dev/null; order "a newer version is being asked: the approved one holds" "11"
FACTORY_ONE_MILESTONE=0 order "the same rule with every milestone open" "11"
echo broken >.git/factory/ledger.db; order "a book that cannot be read approves nothing" ""
[ "$fails" -eq 0 ] && echo "all ok" || { echo "$fails failed"; exit 1; }
