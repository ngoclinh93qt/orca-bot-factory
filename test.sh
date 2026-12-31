#!/usr/bin/env bash
# Installs each line into a throwaway repo and runs every engine and line test there.
#   ./test.sh [line...]   (default: every line in lines/)
# Runs TEST_JOBS tests at once (default 4); each test works in its own temporary folder.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
lines=("$@"); [ ${#lines[@]} -gt 0 ] || for d in "$here"/lines/*/; do lines+=("$(basename "$d")"); done
fail=0
for line in "${lines[@]}"; do
	tmp="$(mktemp -d)"
	git -C "$tmp" init -q
	"$here/install.sh" --line "$line" "$tmp" >/dev/null || { echo "FAIL install $line"; fail=1; continue; }
	out="$(mktemp -d)"
	# One file per test, printed whole, so tests running at the same time do not mix their output.
	export LINE="$line" OUT="$out"
	for t in "$tmp"/factory/tests/*-test.sh "$tmp"/factory/tests/*_test.py; do [ ! -f "$t" ] || printf '%s\0' "$t"; done \
		| xargs -0 -n1 -P "${TEST_JOBS:-4}" bash -c '
			n="$(basename "$1")"; cd "$(dirname "$1")" || exit 1
			case "$n" in *.py) set -- python3 -m unittest "${n%.py}" ;; *) set -- bash "$1" ;; esac
			if "$@" >"$OUT/$n" 2>&1; then echo "ok   $LINE/$n"
			else { echo "FAIL $LINE/$n"; { grep "^FAIL" "$OUT/$n"; tail -5 "$OUT/$n"; } | awk "!seen[\$0]++" | sed "s/^/     /"; } >"$OUT/$n.fail"; cat "$OUT/$n.fail"; exit 1; fi' _ || fail=1
	rm -rf "$out"
	rm -rf "$tmp"
done
exit "$fail"
