#!/usr/bin/env bash
# Tests find.sh with a fake gh in a temp repo. bash factory/tests/find-test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
git init -q "$T/repo" && cp -R "$src" "$T/repo/factory" && cd "$T/repo" || exit 1
export FACTORY_LEDGER_DIRECT=1; fails=0; F=factory/bin/find.sh
has() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$2' in '$3'"; fails=$((fails + 1)) ;; esac; }
hasnt() { case "$3" in *"$2"*) echo "FAIL $1: '$2' in '$3'"; fails=$((fails + 1)) ;; *) echo "ok   $1" ;; esac; }
gh() { [ -z "${GH_FAIL:-}" ] || return 1; local q="" prev="" a; for a in "$@"; do [ "$prev" = --jq ] && q="$a"; prev="$a"; done
	echo '{"items":[{"number":7,"state":"open","title":"Memory page"},{"number":9,"state":"closed","title":"Memory fix","pull_request":{}}]}' | jq -r "$q"; }; export -f gh
mkdir -p src dist docs/adr .git/factory/artifacts
printf 'let a = memory()\nfunc memoryPage() {}\n// memory note\n' >src/z.swift
for i in 1 2 3 4 5 6 7; do echo "use(memory, $i)" >"src/a$i.swift"; done
echo 'memory page' >src/both.txt; echo 'memory' >dist/out.js; echo 'memory' >app.lock; echo 'Decided: memory page stays local' >docs/adr/1.md
printf '%s\n' '{"op":"add","id":"1","title":"Memory mockup","issue":7,"path":"files/m.png"}' '{"op":"add","id":"2","title":"Memory old","path":"files/o.png"}' '{"op":"delete","id":"2"}' >.git/factory/artifacts/index.jsonl
git add -A && git -c user.name=t -c user.email=t@t commit -qm x
out="$($F memory)"
has "the definition comes first" "src/z.swift:2  func memoryPage" "$(sed -n 2p <<<"$out")"
[ "$(awk '/^Code:/{p=1;next} /^[^ ]/{p=0} p&&/src\//' <<<"$out" | wc -l | tr -d ' ')" = 5 ] && echo "ok   5 results" || { echo "FAIL 5 results: $out"; fails=$((fails + 1)); }
has "says there is more" "more: add a word" "$out"; hasnt "no build folder" dist/ "$out"; hasnt "no lockfile" app.lock "$out"
has "decisions" "docs/adr/1.md:1  Decided" "$out"; has "issues" "#7 open  Memory page" "$out"; has "PRs" "#9 PR closed" "$out"
has "artifacts with their file" "Memory mockup (#7)  $T/repo/.git/factory/artifacts/files/m.png" "$out"; hasnt "a deleted artifact" "Memory old" "$out"
has "two words: a file that holds both" "src/both.txt" "$($F page memory)"; hasnt "two words: not a file with one" "src/a1" "$($F page memory)"
has "no result" "Code: nothing" "$($F zzz)"
has "GitHub away: the rest still comes" "could not read GitHub" "$(GH_FAIL=1 $F memory)"
$F --issue 12 memory >/dev/null; $F --issue 12 zzz >/dev/null; $F --issue 12 memory >/dev/null; p=.git/factory/plans/12.md
has "kept for the issue" "func memoryPage" "$(cat $p)"
[ "$(grep -c '^### memory$' $p)$(grep -c '^### zzz$' $p)$(grep -c '^## Found$' $p)" = 111 ] && echo "ok   a repeated search replaces its old results" || { echo "FAIL repeated search: $(cat $p)"; fails=$((fails + 1)); }
[ "$fails" -eq 0 ] && echo PASS || { echo "$fails failed"; exit 1; }
