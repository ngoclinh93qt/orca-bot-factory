#!/usr/bin/env bash
# Tests run-end.sh, run-usage.py and lease.sh done: every run ends with one line saying how, with its real model and tokens; a model
# other than the given one is noted; machine trouble makes the station wait longer each time, then stops it and calls the Medic.
# Run when run-end.sh, run-usage.py or lease.sh change: bash factory/tests/run-end-test.sh
set -uo pipefail
export FACTORY_LEDGER_DIRECT=1
src="$(cd "$(dirname "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git init -q "$tmp/repo" && cp -R "$src" "$tmp/repo/factory"
bin="$tmp/repo/factory/bin"; S="$tmp/repo/.git/factory"; N="$S/nhip"; runs="$S/runs.jsonl"; mkdir -p "$N" "$tmp/projects/bot"
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$tmp/loops.log" >"$bin/loops.sh"
export CLAUDE_PROJECTS="$tmp/projects" TICK_NOW=1798700000
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails+1)); fi; }
at=1798690000; W=bot-builder-opus-20261231T080000-1-2 C=bot-checker-20261231T080000-1-2
new() { : >"$runs"; : >"$tmp/loops.log"; rm -f "$tmp"/projects/bot/*; }
line() { jq -cn --arg w "$1" --arg s "$2" --arg r "$3" --arg o "$4" --arg n "${5:-}" '{time:"2026-12-31T06:00:00Z",ws:$w,station:$s,ref:$r,result:$o,note:$n}' >>"$runs"; }
end() { # ws ref spec [why]
	bash "$bin/run-end.sh" k "$(jq -cn --argjson at $at --arg w "$1" --arg r "$2" --arg s "$3" '{at:$at,model:"x",spec:$s,ws:$w,ref:$r}')" "${4:-ended}"; }
last() { jq -r 'select(.station=="run" and .result!="model-mismatch")|"\(.result) \(.note)"' "$runs" | tail -1 | sed 's/ model=.*tokens=[0-9]*//'; }
say() { # model tokens [id]
	{ echo '{"type":"user","message":{"content":"Lease: k:'$at'. Start with"}}'
	for i in 1 2; do echo '{"type":"assistant","message":{"id":"'"${3:-a}"'","model":"'"$1"'","usage":{"input_tokens":1,"cache_read_input_tokens":'"$2"'}}}'; done; } >>"$tmp/projects/bot/s.jsonl"; }

# Builder.
new; line $W builder-opus issue#9 claimed; line $W builder-opus pr#7 opened; end $W - opus
check "opened a PR" "ok item=issue#9" "$(last)"; check "loops.sh is asked about the task" "after issue#9" "$(cat "$tmp/loops.log")"
new; line $W builder-opus pr#7 claimed-rework; end $W - opus; check "nothing new" "restart item=pr#7" "$(last)"
new; line $W builder-opus pr#7 claimed-rework; line $W gate abc checkpoint; end $W - opus; check "a checkpoint is progress" "ok item=pr#7" "$(last)"
new; line $W builder-opus issue#9 claimed; line $W gate abc fail:verify "scanner=x sig=ab12 log"; end $W - opus; check "a failing gate" "gate-fail item=issue#9 sig=ab12" "$(last)"
new; line $W builder-opus issue#9 claimed; line $W gate abc fail:verify "sig=ab12"; line $W gate abd pass; end $W - opus; check "the gate fixed" "ok item=issue#9" "$(last)"
new; line $W builder-opus - wip-full; end $W - opus; check "no work" "idle item=-" "$(last)"; check "no work: loops.sh is not asked" "" "$(cat "$tmp/loops.log")"
# Checker.
new; line $C check pr#7 pass; end $C pr#7 gpt-x; check "a verdict" "ok item=pr#7" "$(last)"
new; line "" check pr#7 changes; end $C pr#7 gpt-x; check "a verdict written outside the worktree counts" "ok item=pr#7" "$(last)"
new; line $C check pr#5 pass; line other check pr#6 pass; end $C pr#7 gpt-x; check "the PR it really checked" "ok item=pr#5" "$(last)"
new; end $C pr#7 gpt-x; check "no verdict" "no-verdict item=pr#7" "$(last)"
new; line $C check pr#7 stale-sha; end $C pr#7 gpt-x; check "HEAD moved: no verdict" "no-verdict item=pr#7" "$(last)"
new; line $C check pr#7 stale; end $C pr#7 gpt-x; check "another run finished it" "idle item=pr#7" "$(last)"
new; end $C pr#7 opus limited; check "out of limit" "limited item=pr#7" "$(last)"

# Machine trouble: next slot, then 30 minutes, then stop, with one line for the Medic.
hold() { echo $((($(cat "$N/k.hold") - TICK_NOW) / 60)); }
new; echo "2026-12-31T05:59:00Z vm: bot did not boot" >"$N/error.log"; end $C pr#7 gpt-x
check "the guest failed: not the PR's fault" "infra item=pr#7" "$(last)"; check "first time: the next slot" 0 "$(hold)"
end - - opus; check "died before it started" "infra item=-" "$(last)"; check "second wait" "30 0" "$(hold) $(grep -c 'station k stopped' "$N/error.log")"
end - - opus; end - - opus; check "the third stops it, told once" "360 1" "$(hold) $(grep -c 'station k stopped' "$N/error.log")"
: >"$N/error.log"; line $C check pr#7 pass; end $C pr#7 gpt-x; check "a good run ends the wait" "no" "$([ -e "$N/k.hold" ] || [ -e "$N/k.infra" ] && echo yes || echo no)"
end - - opus skipped; check "skipped by Orca is nobody's fault" "idle item=- no" "$(last) $([ -e "$N/k.hold" ] && echo yes || echo no)"

# The real model and the tokens, each call once.
new; say claude-opus-5-6 99; say claude-opus-5-6 199 b; end $W - opus
check "real model and tokens" "item=- model=claude-opus-5-6 tokens=300" "$(jq -r .note "$runs")"
new; say claude-opus-5-6 99; end $W - sonnet; check "not the given model: noted" "item=- given=sonnet ran=claude-opus-5-6" "$(jq -r 'select(.result=="model-mismatch").note' "$runs")"
new; say claude-fable-5-2 99; end $W - claude-fable-5-2; check "a full model name matches" 0 "$(grep -c model-mismatch "$runs")"

new; say us.anthropic.claude-opus-5-6-v1 99; end $W - opus; check "any provider's model id counts" "1 0" "$(grep -c 'tokens=100"' "$runs") $(grep -c model-mismatch "$runs")"
new; say claude-opus-5-6 99; end $W - best; check "an alias without a family is not compared" 0 "$(grep -c model-mismatch "$runs")"

# lease.sh done writes the line once and releases; tick.sh does not write it again for a closed lease (tick-test.sh).
new; jq -cn --argjson at $at --arg w $W '{at:$at,model:"opus",ws:$w}' >"$N/k.lease"
"$bin/lease.sh" done k:$at; "$bin/lease.sh" done k:$at
check "lease.sh done: one line, lease gone" "1 no" "$(grep -c '"station":"run"' "$runs") $([ -e "$N/k.lease" ] && echo yes || echo no)"
exit $((fails > 0))
