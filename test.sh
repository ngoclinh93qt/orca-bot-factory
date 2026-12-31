#!/usr/bin/env bash
# Checks the release records, then installs each line into a throwaway repo and runs every engine and line test there, and the tests of
# install.sh, update.sh and reset.sh.
#   ./test.sh [line...]   (default: every line in lines/)
# Runs TEST_JOBS tests at once (default 4).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
lines=("$@"); [ ${#lines[@]} -gt 0 ] || for d in "$here"/lines/*/; do lines+=("$(basename "$d")"); done
fail=0
"$here/released/record.sh" --check && echo "ok   released" || { echo "FAIL released"; fail=1; }
for line in "${lines[@]}"; do
	tmp="$(mktemp -d)"
	git -C "$tmp" init -q
	if "$here/install.sh" --line "$line" "$tmp" >/dev/null; then "$tmp/factory/tests/run.sh" | sed "s#^\(ok   \|FAIL \)#\1$line/#" || fail=1
	else echo "FAIL install $line"; fail=1; fi
	rm -rf "$tmp"
done
for t in "$here"/tests/*-test.sh; do
	[ -f "$t" ] || continue
	if out="$(bash "$t" 2>&1)"; then echo "ok   $(basename "$t")"; else echo "FAIL $(basename "$t")"; grep '^FAIL' <<<"$out" | sed 's/^/     /'; fail=1; fi
done
exit "$fail"
