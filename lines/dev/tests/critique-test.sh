#!/usr/bin/env bash
# Tests critique.sh with fake models: when a note gets a critique, who writes it, and only once. bash factory/tests/critique-test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
git init -q -b main "$T/repo" && cp -R "$src" "$T/repo/factory" && cd "$T/repo" || exit 1
export T HOME="$T/home" FACTORY_LEDGER_DIRECT=1 PATH="$T/bin:$PATH"; mkdir -p "$HOME/.codex" "$T/bin"; fails=0; : >"$T/calls"
unset FACTORY_MODELS FACTORY_ARCH_CRITIC FACTORY_CRITIC_CHAIN
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi; }
has() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$2' in '$3'"; fails=$((fails + 1)) ;; esac; }
gh() { echo "The issue title"; }; export -f gh # a function goes before a real gh on PATH
cat >"$T/bin/codex" <<'F'
#!/bin/sh
echo "codex $*" >>"$T/calls"; cat >"$T/ask"; [ ! -f "$T/codex-down" ] || exit 1
while [ $# -gt 0 ]; do [ "$1" != -o ] || echo "Verdict: fix first" >"$2"; shift; done
F
cat >"$T/bin/claude" <<'F'
#!/bin/sh
echo "claude $*" >>"$T/calls"; cat >"$T/ask"; [ ! -f "$T/claude-down" ] || exit 1; echo "Verdict: proceed"
F
chmod +x "$T/bin"/*
C() { factory/bin/critique.sh 5 "$T/note.md" 2>&1; }
calls() { wc -l <"$T/calls" | tr -d ' '; }
note() { printf '# Note\n\nPlan.\n\n%s\n\n## Verify\n\nRun it.\n' "$1" >"$T/note.md"; }
note "No such section"; C >/dev/null; check "no section: exit 2" 2 "$?"
note "## Irreversible steps"; C >/dev/null; check "an empty section: exit 2" 2 "$?"
for none in None '- None.' '**none**'; do note "## Irreversible steps

$none"; has "'$none': no critique" "No critique needed" "$(C)"; done
check "...and no model ran" 0 "$(calls)"
note "## Irreversible steps
None of the old rows can be read again."; out="$(C)"; has "a step that begins with None is a step" "Verdict: fix first" "$out"; has "Codex wrote it" "[critique by codex]" "$out"
has "it can change nothing" "-s read-only" "$(cat "$T/calls")"; check "no model is named" "" "$(grep -- --model "$T/calls")"
has "it got the role" "pre-mortem" "$(cat "$T/ask")"; has "...the issue" "The issue title" "$(cat "$T/ask")"; has "...the note" "None of the old rows" "$(cat "$T/ask")"
check "the same note again: the same critique, no model" "$out 1" "$(C) $(calls)"
touch "$T/codex-down"; note "## Irreversible Steps
1. Drop the table. Way back: a copy."; has "Codex fails: the next model" "[critique by opus (opus)]" "$(C)"; has "...reads only" "--tools Read,Grep,Glob" "$(tail -1 "$T/calls")"
touch "$T/claude-down"; note "## Irreversible steps
Another."; out="$(C)"; check "no model: exit 3" 3 "$?"; has "...the step waits" "waits" "$out"
rm "$T/claude-down" "$T/codex-down"; has "a failed try is not kept" "Verdict: fix first" "$(C)"
note "No such section, off"; has "off" "FACTORY_ARCH_CRITIC=off" "$(FACTORY_ARCH_CRITIC=off C)"
has "always: a note without the section too" "Verdict" "$(FACTORY_ARCH_CRITIC=always C)"
note "## Irreversible steps
Mine."; has "FACTORY_MODELS says who" "[critique by sonnet (sonnet)]" "$(FACTORY_MODELS=sonnet C)"
[ "$fails" -eq 0 ] && echo PASS || { echo "$fails failed"; exit 1; }
