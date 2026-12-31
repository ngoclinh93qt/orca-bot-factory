#!/usr/bin/env bash
# Tests loops.sh with a fake gh: each kind of loop, the run and token caps, and what a park does. The three cases at the top are
# real ones from December 2026. Run when loops.sh, run-end.sh or the run log's words change: bash factory/tests/loops-test.sh
set -uo pipefail
export FACTORY_LEDGER_DIRECT=1
src="$(cd "$(dirname "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git init -q "$tmp/repo" && cp -R "$src" "$tmp/repo/factory"
bin="$tmp/repo/factory/bin"; export S="$tmp/repo/.git/factory"; runs="$S/runs.jsonl"; mkdir -p "$S"
export LOG="$tmp/calls.log"; echo factory:check >"$tmp/l7"; echo factory:check >"$tmp/l9"; export tmp
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails+1)); fi; }
# Fake gh: PR #7 (open) of issue #9; their labels are in l7 and l9.
gh() {
	echo "$*" >>"$LOG"; local q=. a prev="" n
	for a in "$@"; do [ "$prev" != --jq ] || q="$a"; prev="$a"; done
	case "$*" in
	*/pulls/7*) echo open ;;
	*"-X DELETE"*) n="${4#*issues/}"; n="${n%%/*}"; a="${4##*/}"; a="${a//%3A/:}"; grep -vxF "$a" "$tmp/l$n" >"$tmp/x"; mv "$tmp/x" "$tmp/l$n" ;;
	*"-X POST"*/issues/*/labels*) n="${4#*issues/}"; n="${n%%/*}"; for a in "$@"; do case "$a" in labels*=*) echo "${a#*=}" >>"$tmp/l$n" ;; esac; done ;;
	*/issues/*/labels*) n="${2#*issues/}"; n="${n%%/*}"; jq -R '{name:.}' "$tmp/l$n" | jq -s . | jq -r "$q" ;;
	esac
}
export -f gh
w=0
line() { jq -cn --arg s "$1" --arg r "$2" --arg o "$3" --arg n "${4:-}" --arg w "ws$w" '{station:$s,ref:$r,result:$o,note:$n,ws:$w}' >>"$runs"; }
run() { line run k "$1" "item=$2 model=${4:-claude-opus-5-6} tokens=${3:-1000000}${5:+ sig=$5}"; }
new() { : >"$runs"; : >"$LOG"; echo factory:check >"$tmp/l7"; echo factory:check >"$tmp/l9"; }
build() { w=$((w+1)); line builder-opus "${1:-pr#7}" claimed; line builder-opus pr#7 opened; run ok "${1:-pr#7}"; }
chk() { w=$((w+1)); [ "$1" = no-verdict ] || line check pr#7 "$1"; run "$([ "$1" = no-verdict ] && echo no-verdict || echo ok)" pr#7; }
show() { "$bin/loops.sh" show "${2:-pr#7}" | sed -n "s/^$1 //p"; }
after() { "$bin/loops.sh" after "${1:-pr#7}" 2>&1; }
parked() { grep -cx factory:parked "$tmp/l7"; }

# The first case: checks that end without a verdict, four in a row. Now the second one is the last.
new; build issue#9; chk no-verdict; after >/dev/null
check "one check without a verdict goes on" "1/2 0" "$(show no-verdict) $(parked)"
chk no-verdict; out="$(after)"
check "the second one parks the PR" "parked pr#7: 2 checks in a row ended without a verdict" "$out"
check "and its issue; the old stage is gone" "factory:parked factory:parked" "$(cat "$tmp/l7") $(cat "$tmp/l9")"
check "with one comment and one log line" "1 1" "$(grep -c '^pr comment 7' "$LOG") $(grep -c '"parked:no-verdict"' "$runs")"
check "a park alone does not forget the counts" "2/2 3/8" "$(show no-verdict) $(show runs)"
check "FACTORY_UNSTICK=0: it does, as before" "0/2 0/8" "$(FACTORY_UNSTICK=0 show no-verdict) $(FACTORY_UNSTICK=0 show runs)"
check "the park is in the book, with its reason" "issue#9 stuck 2 checks in a row ended without a verdict" "$(python3 "$bin/milestones.py" "$S/ledger.db" blocks | awk -F'\t' '{ print $1, $2, $5 }')"
after >/dev/null; check "a parked task is not parked twice" 1 "$(grep -c '"parked:' "$runs")"

line unstick issue#9 unstuck:check
check "unstuck: each kind afresh, runs go on with 4 more" "0/2 3/12" "$(show no-verdict) $(show runs)"
chk no-verdict; line unstick issue#9 unstuck:check
check "only once" "1/2 4/12" "$(show no-verdict) $(show runs)"
new; build issue#9; chk no-verdict; line loops pr#7 parked:no-verdict; line stage issue#9 rework
check "moved on by hand before: everything afresh" "0/2 0/8" "$(show no-verdict) $(show runs)"
check "task: refs, runs, tokens since the beginning" "issue#9 pr#7,2,2000000" "$("$bin/loops.sh" task issue#9 | paste -sd, -)"

# The second: passes the check, main moves, built and checked again.
new; build issue#9; chk pass; build; chk pass; after >/dev/null
check "conflict once goes on" "1/2 0" "$(show conflict) $(parked)"
build; check "twice parks" "1" "$(after | grep -c 'built or checked again 2 times')"
# The third: the owner's answer is missing, and the same PR is passed again and again.
new; build issue#9; chk parked:protected; chk parked:protected; chk parked:protected
check "passed again without a build counts too" 2/2 "$(show conflict)"

# restart, gate-fail.
new; run restart issue#9; build issue#9; run restart pr#7; after >/dev/null
check "a build that got further clears restart" "1/2 0" "$(show restart) $(parked)"
new; run gate-fail issue#9 1 m aaa; run gate-fail issue#9 1 m bbb; after issue#9 >/dev/null
check "two different gate errors go on" "1/2 factory:check" "$(show gate-fail issue#9) $(cat "$tmp/l9")"
run gate-fail issue#9 1 m bbb; after issue#9 >/dev/null
check "the same one twice parks an issue without a PR" "factory:parked 1" "$(cat "$tmp/l9") $(grep -c '^issue comment 9' "$LOG")"

# Normal work is never stopped: one send-back, fixed and passed.
new; build issue#9; chk changes; build; chk pass; after >/dev/null
check "one send-back and a fix: not parked" "0 1/2 4/8" "$(parked) $(show sent-back) $(show runs)"
# Runs with no work, machine trouble and limits are not the task's.
new; for i in 1 2 3 4 5 6 7 8 9; do run idle pr#7; run infra pr#7; run limited pr#7; done; after >/dev/null
check "idle, infra and limited runs do not count" "0/8 0" "$(show runs) $(parked)"

# The caps.
new; for i in 1 2 3 4 5 6 7; do run ok pr#7; done; after >/dev/null; check "7 runs go on" 0 "$(parked)"
run ok pr#7; check "the 8th run parks" 1 "$(after | grep -c '8 model runs')"
new; run ok pr#7 99000000; after >/dev/null; check "no token cap by default" 0 "$(parked)"
export FACTORY_PR_TOKEN_CAP=20M
new; run ok pr#7 15000000; after >/dev/null; after >/dev/null
check "75%: one warning, not parked" "1 0" "$(grep -c cap-warning "$runs") $(parked)"
run ok pr#7 5000000; check "at the cap: parked" 1 "$(after | grep -c '20000000 tokens')"
unset FACTORY_PR_TOKEN_CAP

# Finished or waiting work is left alone; off means off.
for s in approved needs-human; do new; echo "factory:$s" >"$tmp/l7"; chk no-verdict; chk no-verdict; after >/dev/null; check "$s is left alone" "factory:$s" "$(cat "$tmp/l7")"; done
new; mkdir -p "$tmp/repo/factory/local"; printf 'FACTORY_LOOP_MAX=""\nFACTORY_TASK_MAX_RUNS=0\n' >"$tmp/repo/factory/local/config.sh"
for i in 1 2 3 4 5 6 7 8 9; do chk no-verdict; done; after >/dev/null; check "switched off: never parked" 0 "$(parked)"
exit $((fails > 0))
