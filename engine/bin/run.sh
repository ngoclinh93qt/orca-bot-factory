#!/usr/bin/env bash
# The one door for tests, builds, lint, CI and E2E: the whole log goes to a file, the bot gets the outcome.
#   run.sh <kind> -- <command> [args...]     kind: a short name for what runs (test, build, lint, e2e...). Exits with the command's exit code.
# Passed: one line. Failed: the first errors with file:line, found by pattern (logfilter.py, no model), at most 40 lines. Only when no
# pattern finds an error does squeeze.sh read the log. The same errors as an earlier run of this kind in this worktree: one line naming that run.
# The last line always names the log: grep it, or read a part with sed -n. Logs are kept for 3 days.
# FACTORY_RUN_FILTER=0: no filter, the output goes through squeeze.sh as before.
# Test: factory/tests/run-filter-test.sh
. "$(dirname "$0")/lib.sh"
trap - ERR # a failing command is this script's normal work
set +e
here="$(cd "$(dirname "$0")" && pwd -P)"
kind="${1:-}"; [ "${2:-}" = -- ] && [ $# -ge 3 ] || die "usage: run.sh <kind> -- <command> [args...]"
case "$kind" in '' | *[!a-z0-9-]*) die "the kind is a short name in lower case, such as test or build: '$kind'" ;; esac
shift 2
if [ "${FACTORY_RUN_FILTER:-1}" = 0 ]; then "$here/squeeze.sh" "did it pass, and every error with its file:line" -- "$@"; exit $?; fi
all="$STATE_DIR/logs/run"; d="$all/$(basename "$REPO_ROOT")"; mkdir -p "$d"
find "$all" -type f -mtime +3 -delete 2>/dev/null; find "$all" -mindepth 1 -type d -empty ! -path "$d" -delete 2>/dev/null
# The number is taken by making the file, so two runs at once get two.
n=1; while ! (set -C; : >"$d/$kind-$n.log") 2>/dev/null; do n=$((n + 1)); [ "$n" -le 9999 ] || die "cannot write a log in $d"; done
log="$d/$kind-$n.log"
t0="$(date +%s)"; "$@" >"$log" 2>&1; rc=$?; secs=$(($(date +%s) - t0))
count="$(python3 -I "$here/logfilter.py" --count "$log")"
if [ "$rc" = 0 ]; then echo "PASS $kind${count:+, $count}, ${secs}s. Log: $log"; exit 0; fi
echo "FAIL $kind, exit $rc${count:+, $count}, ${secs}s"
if sig="$(python3 -I "$here/logfilter.py" --sig "$log")"; then
	echo "$sig" >"$d/$kind-$n.sig"
	same=""; i=$((n - 1)); while [ "$i" -ge 1 ]; do [ "$(cat "$d/$kind-$i.sig" 2>/dev/null)" != "$sig" ] || { same="$i"; break; }; i=$((i - 1)); done
	if [ -n "$same" ]; then echo "same failure as run $same of $kind: the errors did not change, so they are not printed again"
	else python3 -I "$here/logfilter.py" "$log"; fi
else
	"$here/squeeze.sh" "why it failed, every error with its file:line" <"$log"
fi
echo "Log: $log"
exit "$rc"
