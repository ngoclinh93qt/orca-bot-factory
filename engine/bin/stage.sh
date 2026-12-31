#!/usr/bin/env bash
# Change a stage by hand or from an agent: stage.sh issue|pr <n> <stage> [reason]
. "$(dirname "$0")/lib.sh"
kind="${1:?issue|pr}"; n="${2:?number}"; stage="${3:?stage}"; why="${4:-}"
# The line may refuse a move (lib-line.sh before_stage).
! declare -F before_stage >/dev/null || before_stage "$kind" "$n" "$stage"
set_stage "$kind" "$n" "$stage"
[ -n "$why" ] && gh "$kind" comment "$n" -R "$FACTORY_REPO" --body "→ **$stage**: $why" >/dev/null
log_run stage "$kind#$n" "$stage" 0 "$why"
