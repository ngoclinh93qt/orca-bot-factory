#!/usr/bin/env bash
# Tests run.sh and logfilter.py: what a bot sees of a test or build log. No model, no network. bash factory/tests/run-filter-test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
git init -q "$T/repo" && cp -R "$src" "$T/repo/factory"
export FACTORY_LEDGER_DIRECT=1 FACTORY_SQUEEZE_MIN=200
R="$T/repo/factory/bin/run.sh"; fails=0; cd "$T/repo"
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi; }
has() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$2' in '$3'"; fails=$((fails + 1)) ;; esac; }
hasnt() { case "$3" in *"$2"*) echo "FAIL $1: '$2' in '$3'"; fails=$((fails + 1)) ;; *) echo "ok   $1" ;; esac; }

out="$("$R" test -- sh -c 'seq 1 3000; echo "test result: ok. 5 passed; 0 failed;"; echo "test result: ok. 7 passed; 0 failed;"')"; rc=$?
check "passed: exit 0" 0 "$rc"; check "passed: one line" 1 "$(wc -l <<<"$out" | tr -d ' ')"
has "passed: how many tests" "PASS test, 12 tests" "$out"
log="${out##*Log: }"; check "passed: the whole log is kept" 3002 "$(wc -l <"$log" | tr -d ' ')"

# The first error stands far above the end of the log (as in real gate logs: line 1700 of 2800).
cat >fail.sh <<'S'
seq 1 500 | sed 's/^/   Compiling crate/'
printf 'error[E0308]: mismatched types\n  --> src/a.rs:%s:5\n   |\n' "$1"
seq 1 500 | sed 's/^/   Checking crate/'
printf 'error: could not compile `app`\n'; exit 101
S
out="$("$R" build -- bash fail.sh 12)"; rc=$?
check "failed: the command's exit code" 101 "$rc"
has "failed: the error" "error[E0308]: mismatched types" "$out"; has "failed: its place" "src/a.rs:12:5" "$out"
hasnt "failed: no build noise" "Compiling" "$out"; has "failed: names the log" "Log: $T/repo/.git/factory/logs/run/repo/build-1.log" "$out"
out="$("$R" build -- bash fail.sh 40)"; rc=$?
check "same errors, another line: exit code kept" 101 "$rc"
has "same errors: named, not printed again" "same failure as run 1 of build" "$out"; hasnt "same errors: not printed" "E0308" "$out"
out="$("$R" test -- bash fail.sh 40)"; has "another kind prints its errors" "E0308" "$out"
out="$("$R" build -- sh -c 'echo "FAIL a: expected 3, got 4"; exit 1')"; out="$("$R" build -- sh -c 'echo "FAIL a: expected 3, got 5"; exit 1')"
has "another value is another failure" "got 5" "$out"

out="$(FACTORY_SQUEEZE_CMD="echo HAIKU" "$R" odd -- sh -c 'seq 1 200; echo it went wrong; exit 3')"; rc=$?
check "no known error: exit code kept" 3 "$rc"; has "no known error: squeeze.sh reads it" HAIKU "$out"
out="$(FACTORY_RUN_FILTER=0 FACTORY_SQUEEZE_CMD="echo HAIKU" "$R" build -- bash fail.sh 12)"; rc=$?
check "FACTORY_RUN_FILTER=0: exit code kept" 101 "$rc"; check "FACTORY_RUN_FILTER=0: squeeze.sh as before" HAIKU "$(head -1 <<<"$out")"
"$R" 'a b' -- true 2>/dev/null; check "a kind that is no name is refused" 1 "$?"
"$R" test true 2>/dev/null; check "no -- is refused" 1 "$?"
"$R" two -- true >/dev/null & "$R" two -- true >/dev/null; wait
check "two at once: two logs" 2 "$(ls "$T/repo/.git/factory/logs/run/repo/" | grep -c '^two-.*log$')"

F="$T/repo/factory/bin/logfilter.py"
f() { printf '%s\n' "$1" >"$T/log"; python3 -I "$F" "$T/log"; }
has "swift" "A.swift:3:4: error" "$(f 'Sources/A.swift:3:4: error: cannot find x in scope')"
has "tsc" "TS2304" "$(f 'src/x.ts(1,2): error TS2304: Cannot find name')"
has "pytest" "FAILED tests/a.py::b" "$(f 'FAILED tests/a.py::b - assert 1 == 2')"
has "node: the place of a failed test" "host.test.mjs:379:1" "$(f $'ok 1 - a\nnot ok 2 - b\n  ---\n  duration_ms: 2\n  location: \'/x/host.test.mjs:379:1\'\n  error: \'5 steps\'\n  ...')"
f $'test shows_an_error ... ok\n0 errors, 0 warnings\nerror handling docs updated\nok   fail safe' >/dev/null; check "harmless lines are no errors" 1 "$?"
has "a killed run: how the log ends" "Compiling last" "$(f "$(echo 'ERROR: harmless'; seq 1 50; echo 'Compiling last')")"
check "at most 40 lines" 40 "$(f "$(seq 1 500 | sed 's/.*/error: number &/; s/[0-9]/x&y/g' | awk '{ print $0 sprintf("%c", 97 + NR % 26) sprintf("%c", 97 + int(NR / 26)) }')" | wc -l | tr -d ' ')"
[ "$fails" -eq 0 ] && echo PASS || { echo "$fails failed"; exit 1; }
