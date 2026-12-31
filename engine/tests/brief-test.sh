#!/usr/bin/env bash
# Tests brief.sh: the lean settings, the parts, the size table. bash factory/tests/brief-test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
git init -q "$T/repo" && cp -R "$src" "$T/repo/factory" && cd "$T/repo" || exit 1
export FACTORY_LEDGER_DIRECT=1 HOME="$T"; fails=0; B=factory/bin/brief.sh
has() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$2' in '${3:0:300}'"; fails=$((fails + 1)) ;; esac; }
hasnt() { case "$3" in *"$2"*) echo "FAIL $1: has '$2'"; fails=$((fails + 1)) ;; *) echo "ok   $1" ;; esac; }
is() { [ "$2" = "$3" ] && echo "ok   $1" || { echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); }; }
seq 1 1500 | sed 's/^/rule /' >AGENTS.md
mkdir -p factory/local; printf 'FACTORY_BRANCH_OF_MINE=1\nFACTORY_REPO=me/app\n' >factory/local/config.sh
s="$(awk -F'\t' '!/^#/ && NF > 2 && $3 == 1 { print $1; exit }' factory/brief.tsv 2>/dev/null)"; s="${s%\**}"; s="${s:-anything}"
whole="$(FACTORY_BRIEF_PAGE=0 $B "$s" 2>/dev/null)"
p1="$($B "$s" 2>/dev/null)"
n="$(sed -n 's/^===== PART 1 OF \([0-9]*\)\..*/\1/p' <<<"$p1")"
[ "${n:-0}" -ge 2 ] && echo "ok   a long brief comes in parts ($n)" || { echo "FAIL a long brief comes in parts: '$n'"; fails=$((fails + 1)); }
rest=""; long=0; [ "${#p1}" -le 19500 ] || long=1
for ((i = 2; i <= ${n:-0}; i++)); do p="$($B "$s" "$i" 2>/dev/null)"; [ "${#p}" -le 19500 ] || long=1; rest="$rest"$'\n'"$(sed '/^(part [0-9]* of [0-9]*)$/d' <<<"$p" | sed -e '$ { /^$/d; }')"; has "part 1 names part $i" "factory/bin/brief.sh $s $i" "$p1"; done
is "every part is under the shell's limit" 0 "$long"
is "the parts together are the whole brief" "$(grep . <<<"$whole")" "$(printf '%s\n%s\n' "$(sed '/^===== PART 1 OF/,$d' <<<"$p1")" "$rest" | grep .)"
$B "$s" 99 >/dev/null 2>&1; is "a part that is not there" 1 "$?"; $B "$s" x >/dev/null 2>&1; is "a part that is no number" 1 "$?"
has "my own value of a setting every run needs" "FACTORY_REPO=me/app" "$whole"; hasnt "a setting no text names" "FACTORY_BRANCH_OF_MINE" "$whole"
has "says that settings are left out" "more settings the scripts read by themselves" "$whole"
has "FACTORY_BRIEF_LEAN=0: all settings" "FACTORY_BRANCH_OF_MINE" "$(FACTORY_BRIEF_LEAN=0 FACTORY_BRIEF_PAGE=0 $B "$s" 2>/dev/null)"
echo short >AGENTS.md; out="$(FACTORY_BRIEF_PAGE=900000 $B "$s" 2>/dev/null)"; hasnt "a short brief comes whole" "===== PART 1 OF" "$out"; has "a short brief ends as before" "Read more only when" "$(tail -1 <<<"$out")"
mkdir -p .orca/bots/monica; out="$($B --sizes)"; has "sizes: a header" "PLAYBOOK" "$out"
[ "$(wc -l <<<"$out")" -ge 2 ] && echo "ok   sizes: a line for each station" || { echo "FAIL sizes: $out"; fails=$((fails + 1)); }
[ "$fails" -eq 0 ] && echo PASS || { echo "$fails failed"; exit 1; }
