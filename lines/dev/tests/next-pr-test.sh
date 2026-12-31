#!/usr/bin/env bash
# Tests which check lane takes a PR, and which model goes first (next-pr.sh, FACTORY_RISK_MODEL), with a fake gh.
# Run when next-pr.sh changes: bash factory/tests/next-pr-test.sh
set -uo pipefail
export FACTORY_LEDGER_DIRECT=1
src="$(cd "$(dirname "$0")/.." && pwd -P)"
export T; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
git init -q "$T/repo" && cp -R "$src" "$T/repo/factory"; cd "$T/repo" || exit 1
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails+1)); fi; }
gh() {
	local q=. a prev=""; for a in "$@"; do [ "$prev" != --jq ] || q="$a"; prev="$a"; done
	case "$1 $2" in "pr list") jq -r "$q" "$T/prs.json" ;; "api repos/"*) echo success ;; esac
}
export -f gh
pr() { jq -cn --argjson n "$1" '{number:$n,headRefOid:"abc",labels:[$ARGS.positional[]|{name:.}]}' --args "${@:2}"; }
prs() { jq -s . >"$T/prs.json"; }
next() { factory/bin/next-pr.sh check "$1" 2>/dev/null | paste -sd' ' -; }
{ pr 5 size:small risk:auth; pr 6 size:small; pr 7 size:large; } | prs
check "small lane: skips the risky one" 6 "$(next small)"
check "large lane: takes it; a bot gets only the number" 5 "$(next large)"
check "the tick is told Fable first" "5 first=fable" "$(FACTORY_TICK=1 next large)"
{ pr 7 size:large; } | prs; check "no risk label: no model named" 7 "$(FACTORY_TICK=1 next large)"
{ pr 5 size:small risk:auth; pr 7 size:large; } | prs
mkdir -p factory/local; echo 'FACTORY_RISK_MODEL=""' >factory/local/config.sh
check "switched off: lanes by size only" "5 7" "$(next small) $(FACTORY_TICK=1 next large)"
exit $((fails > 0))
