#!/usr/bin/env bash
# QA: runs Puff from the current worktree with its own data and socket, never touching the owner's real Puff.
# Yours instead of this example: factory/local/hooks/run-app.sh (it is run under this file's name, so `dirname "$0"` is still factory/bin).
_fl_h="$(dirname "$0")/../local/hooks/run-app.sh"; case "${BASH_SOURCE[0]}" in */local/hooks/*) ;; *) [ ! -f "$_fl_h" ] || FL_HOOK="$_fl_h" exec bash -c '. "$FL_HOOK"' "$0" "$@" ;; esac
. "$(dirname "$0")/lib.sh"
tag="${1:-qa}"
qa="$STATE_DIR/qa/$tag"; mkdir -p "$qa/data" "$qa/tmp" "$qa/shots"
export TMPDIR="$qa/tmp/" TOBI_DATA_DIR="$qa/data" TOBI_SUPERVISOR_START_FULL=1
echo "QA_DIR=$qa SHOTS=$qa/shots"
cd "$(git rev-parse --show-toplevel)" && exec ./tools/dev/run-desktop.sh
