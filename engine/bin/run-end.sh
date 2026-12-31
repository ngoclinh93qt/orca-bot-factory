#!/usr/bin/env bash
# One line in the run log for every run Nhịp dispatched, also one that died: run-end.sh <key> <lease json> [ended|ttl|unstarted|limited|skipped]
# Called when its lease goes: by lease.sh done (the run itself), or by tick.sh when the run did not get that far.
#   station=run, ref=<key>, result=<how it ended>, note="item=<pr#n|issue#n|-> model=<real model> tokens=<n>"
#   ok          a builder opened its PR or pushed new work, a checker gave its verdict, any other station ended
#   idle        there was nothing to do, the work was no longer this run's, or Orca skipped the run (skipped)
#   no-verdict  a check ended without a verdict           gate-fail  a build ended on a failing gate (sig=<the error>)
#   restart     a build ended with nothing new             infra      the guest, network or sign-in failed
#   limited     the model ran out of its limit
# A second line, result=model-mismatch, when the model that ran is not the one the station was given.
# After infra the station tries again at its next slot, after the second in a row it waits 30 minutes (nhip/<key>.hold), and the
# FACTORY_INFRA_MAX-th stops it for 6 hours and calls the Medic. Then the line's loops.sh, when it has one, stops work that goes round in circles.
. "$(dirname "$0")/lib.sh"
key="${1:?key}"; lease="${2:?lease json}"; why="${3:-ended}"
case "$key" in *[!a-z0-9-]*) die "invalid lease key: $key" ;; esac
N="${STATE_DIR:?}/nhip"; NOW="${TICK_NOW:-$(date +%s)}"
IFS=$'\t' read -r at given ws ref < <(jq -r '[.at, (.spec // "-"), (.ws // "-"), (.ref // "-")] | @tsv' <<<"$lease")
[[ "$at" =~ ^[0-9]+$ ]] || die "broken lease: $lease"
since="$(date -u -r "$at" +%FT%TZ)"
section="${ws#bot-}"; section="${section%%-20[0-9][0-9]*}"
# This run's lines: its worktree's, and a verdict on its PR written from somewhere else.
lines="$([ ! -f "$RUNS" ] || jq -Rrc --arg w "$ws" --arg r "$ref" --arg s "$since" 'fromjson? | objects
	| select((.ws == $w and $w != "-") or (.station == "check" and .ref == $r and .time >= $s))' "$RUNS")"
one() { jq -rs "$1" <<<"$lines"; }
kind=ok sig=""
case "$section" in
builder*)
	ref="$(one '[.[] | select(.result == "claimed" or .result == "claimed-rework") | .ref] | last // "-"')"
	kind="$(one 'def r($x): any(.[]; .result == $x);
		([.[] | select(.station == "gate") | .result] | last // "") as $gate
		| if (r("claimed") or r("claimed-rework")) | not then "idle" elif r("opened") then "ok" elif r("stale") then "idle"
		elif $gate | startswith("fail:") then "gate-fail" elif $gate != "" then "ok" else "restart" end')"
	[ "$kind" != gate-fail ] || sig="$(one '[.[] | select(.station == "gate")] | last | (.note | capture("sig=(?<s>[0-9a-f]+)").s) // .result' | tr -cd 'a-z0-9')" ;;
checker)
	v="$(one '[.[] | select(.station == "check" and (.ref | startswith("pr#"))) | .ref + " " + .result] | last // ""')"
	case "$v" in
	'') kind=no-verdict; [ "$ref" != - ] || kind=idle ;;
	*" stale") ref="${v% *}" kind=idle ;; # another run finished it
	*" stale-sha") ref="${v% *}" kind=no-verdict ;;
	*) ref="${v% *}" ;;
	esac
	# The guest failed (vm.sh exit 3): not the PR's fault.
	if [ "$kind" = no-verdict ] && [ -f "$N/error.log" ] && awk -v s="$since" '$1 >= s && $2 == "vm:" { f = 1 } END { exit !f }' "$N/error.log"; then kind=infra; fi ;;
esac
case "$why" in
skipped) kind=idle ref=- ;;
limited) [ "$kind" = ok ] || kind=limited ;;
*) [ "$ws" != - ] || kind=infra ref=- ;; # no worktree: the sign-in check stopped it, or it died before
esac
model=- tokens=0
read -r model tokens < <(python3 -I "$(dirname "$0")/run-usage.py" "$key:$at" ${CLAUDE_PROJECTS:+"$CLAUDE_PROJECTS"} 2>/dev/null || echo "- 0") || true
log_run run "$key" "$kind" 0 "item=$ref model=$model tokens=$tokens${sig:+ sig=$sig}"
# given: the model as the station's chain names it, an alias such as opus or a full id. Only what the name says can be compared, so an
# alias that names no family (default, best) is not. Codex runs leave no transcript.
want="${given##*/}"; want="${want%%\[*}"
case "$model:$want" in -:* | *:- | *:default | *:best | *:opusplan) ;; *) case "$model" in *"$want"*) ;; *) log_run run "$key" model-mismatch 0 "item=$ref given=$given ran=$model" ;; esac ;; esac

if [ "$kind" = infra ]; then
	n=$(($(cat "$N/$key.infra" 2>/dev/null || echo 0) + 1)); echo "$n" >"$N/$key.infra"
	max="${FACTORY_INFRA_MAX:-3}"
	if [ "$max" != 0 ]; then
		wait=0; [ "$n" -lt 2 ] || wait=30
		if [ "$n" -ge "$max" ]; then
			wait=360
			[ "$n" != "$max" ] || echo "$(now) station $key stopped: $n runs in a row failed on the machine, not on the work (guest, network or sign-in). It tries once every 6 hours; delete $N/$key.hold to try now" >>"$N/error.log"
		fi
		echo $((NOW + wait * 60)) >"$N/$key.hold"
	fi
elif [ "$kind" != limited ] && [ "$why" != skipped ]; then rm -f "${N:?}/${key:?}.infra" "${N:?}/${key:?}.hold"; fi
[ "$ref" = - ] || [ ! -f "$(dirname "$0")/loops.sh" ] || bash "$(dirname "$0")/loops.sh" after "$ref"
