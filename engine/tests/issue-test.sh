#!/usr/bin/env bash
# Tests issue.sh with a fake gh in a temp repo. bash factory/tests/issue-test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
git init -q "$T/repo" && cp -R "$src" "$T/repo/factory" && cd "$T/repo" || exit 1
export FACTORY_LEDGER_DIRECT=1 C="$T/c.json"; fails=0; I=factory/bin/issue.sh
has() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$2' in '$3'"; fails=$((fails + 1)) ;; esac; }
hasnt() { case "$3" in *"$2"*) echo "FAIL $1: '$2' in '$3'"; fails=$((fails + 1)) ;; *) echo "ok   $1" ;; esac; }
gh() { [ -z "${GH_FAIL:-}" ] || { echo "HTTP 502" >&2; return 1; }
	case "$*" in *comments*) cat "$C" ;; *) echo '{"number":7,"title":"Memory page","state":"open","labels":[{"name":"size:small"}],"milestone":null,"body":"Make it calm.\n\nDone when: it opens."}' ;; esac; }; export -f gh
# 14 comments: one a minute, #1 decided something, #2 a send-back, #3 bookkeeping, #14 long.
jq -n '[range(1; 15) | . as $i | {id: $i, user: {login: "owner"}, created_at: "2026-12-01T10:\(10 + $i):00Z", updated_at: "2026-12-01T10:\(10 + $i):00Z",
	body: (if $i == 1 then "Decided: keep it local, because it is private" elif $i == 2 then "<!-- factory:check:changes sha=abc -->\nfinding one\n" + ("x" * 4000) + "FINDING-END"
	elif $i == 3 then "↩️ Back to **ready**: unused" elif $i == 14 then "y" * 3500 else "talk-\($i)." end)}]' >"$C"
mkdir -p .git/factory/plans; echo "found in src/a.swift" >.git/factory/plans/7.md
out="$($I 7)"
has "the request word for word" "Done when: it opens." "$out"; has "the plan file" "found in src/a.swift" "$out"
has "an older decision" "Decided: keep it local" "$out"; has "the last send-back, whole" "FINDING-END" "$out"
hasnt "bookkeeping left out" "Back to" "$out"; has "the newest comments" "talk-13." "$out"; hasnt "older talk left out" "talk-4." "$out"
has "says what is left out" "other comments not shown: issue.sh 7 --all" "$out"; has "a long comment is cut and says so" "[cut: 500 more characters" "$out"
out="$($I 7)"; has "read again: nothing new" "No new comments" "$out"; hasnt "read again: no old talk" "talk-13." "$out"; has "read again: the request stays" "Done when" "$out"
jq '. + [{id: 20, user: {login: "owner"}, created_at: "2026-12-02T10:00:00Z", updated_at: "2026-12-02T10:00:00Z", body: "one more thing"}]' "$C" >"$C.n" && mv "$C.n" "$C"
out="$($I 7)"; has "read again: only the new comment" "one more thing" "$out"; hasnt "only the new one" "talk-13." "$out"
out="$($I 7 --all)"; has "--all: everything" "talk-4." "$out"; has "--all: bookkeeping too" "Back to" "$out"; hasnt "--all: nothing cut" "[cut:" "$out"
has "FACTORY_ISSUE_BRIEF=0: everything" "talk-4." "$(FACTORY_ISSUE_BRIEF=0 $I 7)"
GH_FAIL=1 $I 7 >/dev/null 2>&1; rc=$?; [ $rc = 2 ] && echo "ok   GitHub away: exit 2" || { echo "FAIL GitHub away: $rc"; fails=$((fails + 1)); }
echo '[]' >"$C"; has "no comments" "(No comments.)" "$(rm -rf .git/factory/seen; $I 7)"
[ "$fails" -eq 0 ] && echo PASS || { echo "$fails failed"; exit 1; }
