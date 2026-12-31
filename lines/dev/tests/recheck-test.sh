#!/usr/bin/env bash
# Tests recheck.sh: how much of a PR its second check reads. Fake gh, real git. bash factory/tests/recheck-test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
git init -q -b main "$T/repo" && cp -R "$src" "$T/repo/factory" && cd "$T/repo" || exit 1
export FACTORY_LEDGER_DIRECT=1 PR="$T/pr.json"; fails=0
check() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$2' in '$3'"; fails=$((fails + 1)) ;; esac; }
gh() { [ -z "${GH_FAIL:-}" ] || return 1; local q="" prev="" a; for a in "$@"; do [ "$prev" = --jq ] && q="$a"; prev="$a"; done; jq -r "$q" "$PR"; }; export -f gh
ci() { git add -A && git -c user.name=t -c user.email=t@t commit -qm "$1" && git rev-parse HEAD; }
pr() { jq -n --arg l "$1" --arg c "$2" '{labels: (if $l == "" then [] else [{name: $l}] end), comments: (if $c == "" then [] else [{body: "<!-- factory:check:changes sha=\($c) -->\nx"}] end)}' >"$PR"; }
ci base >/dev/null; git update-ref refs/remotes/origin/main HEAD; git switch -qc pr
seq 1 100 >"a b.txt"; seq 1 100 >c.txt; old="$(ci work)"
sed -i '' 's/^5$/five/' "a b.txt"; small="$(ci fix)"
R() { factory/bin/recheck.sh 7 "$1" 2>&1; }
pr "" ""; check "the first check reads all" "READ=full" "$(R "$small")"
pr "" "$old"; out="$(R "$small")"; check "a small fix" "READ=delta" "$out"; check "names the file, quoted" 'a\ b.txt' "$out"
eval "$(sed -n 's/^diff://; /^git diff/p' <<<"$out")" | grep -q '^+five' && echo "ok   the printed command shows the fix" || { echo "FAIL the printed command: $out"; fails=$((fails + 1)); }
pr "risk:auth" "$old"; check "a risk PR is read whole" "READ=full" "$(R "$small")"
pr "" "$old"; check "limit 0: findings only" "READ=findings" "$(FACTORY_RECHECK_FULL_PCT=0 R "$small")"
check "nothing changed" "READ=findings" "$(R "$old")"
# main moves in another file and is merged in: not the Builder's fix.
git switch -q main; seq 1 900 >other.txt; ci main >/dev/null; git update-ref refs/remotes/origin/main HEAD; git switch -q pr
git -c user.name=t -c user.email=t@t merge -q --no-edit main; check "main merged in does not count" "READ=delta" "$(R "$(git rev-parse HEAD)")"
git switch -qc big "$small"; seq 200 300 >c.txt; check "a large fix is read whole" "READ=full" "$(R "$(ci big)")"
git switch -qc rebased main; seq 1 9 >c.txt; check "a rebased branch is read whole" "READ=full" "$(R "$(ci again)")"
out="$(GH_FAIL=1 R "$small")"; check "GitHub away: read the whole PR" "read the whole PR" "$out"
[ "$fails" -eq 0 ] && echo PASS || { echo "$fails failed"; exit 1; }
