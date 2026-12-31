#!/usr/bin/env bash
# Runs the factory's tests on a copy of this factory/ without factory/local/: the tests check the scripts with the default settings,
# so a setting or hook of yours cannot fail them. A file kept whole (factory/local/kept/) is in factory/bin already and is tested.
#   factory/tests/run.sh [-j <at once>] [<test>...]   every test, or the ones named (claim-test.sh)
# Prints "ok   <test>" or "FAIL <test>" with why; exit 1 when one failed.
set -uo pipefail
jobs="${TEST_JOBS:-4}"; [ "${1:-}" != -j ] || { jobs="$2"; shift 2; }
src="$(cd "$(dirname "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git init -q "$tmp/repo" && cp -R "$src" "$tmp/repo/factory" && rm -rf "$tmp/repo/factory/local" || exit 1
cd "$tmp/repo/factory/tests" || exit 1
export OUT="$tmp"
for t in ${@:-*-test.sh *_test.py}; do [ ! -f "$t" ] || printf '%s\0' "$t"; done | xargs -0 -n1 -P "$jobs" bash -c '
	case "$1" in *.py) set -- "$1" python3 -m unittest "${1%.py}" ;; *) set -- "$1" bash "$1" ;; esac
	n="$1"; shift
	if "$@" >"$OUT/$n.out" 2>&1; then echo "ok   $n"; exit 0; fi
	# Printed at once, so tests running at the same time do not mix their lines.
	{ echo "FAIL $n"; { grep "^FAIL" "$OUT/$n.out"; tail -5 "$OUT/$n.out"; } | awk "!seen[\$0]++" | sed "s/^/     /"; } >"$OUT/$n.fail"
	cat "$OUT/$n.fail"; exit 1' _ || exit 1
