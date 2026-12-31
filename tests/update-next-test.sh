#!/usr/bin/env bash
# Tests what a later version can bring: a renamed station, bot and label, a data step, a changed default, a new station; the Team
# panel's unsaved table over an update; and --auto. The later version is a copy of this one with those changes. Run when update.sh,
# update-lib.sh, layout.py or engine/bin/local.py change.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
fake_orca
next="$T/next"; mkdir "$next"; (cd "$here" && git ls-files -co --exclude-standard | tar -c -T - -f "$T/next.tar") && tar -x -f "$T/next.tar" -C "$next"
sed -i '' 's/"version": "[0-9.]*"/"version": "9.0.0"/' "$next/orca-plugin.json"
echo '[{"version":"9.0.0","summary":"The next one."}]' >"$next/news.json"
L="$next/lines/dev"; mkdir "$L/migrations"
sed -i '' -e $'s/^digest\t/daily\t/' -e $'s/^\\(ship\t.*\\)\\*\\/5 /\\1*\\/7 /' "$L/stations.tsv"
printf 'extra\tErlich\tExtra\tsonnet:sonnet\tlow\t0 1 * * *\t720\t-\tshipper\t-\n' >>"$L/stations.tsv"
printf 'station\tdigest\tdaily\nbot\tGavin\tErlich\nlabel\tfactory:qa\tfactory:check\n' >>"$L/moved.tsv"
sed -i '' 's/^FACTORY_WIP_PRS=3/FACTORY_WIP_PRS=5/' "$L/config.sh"
printf 'echo step >>"$STATE_DIR/steps"\n' >"$L/migrations/001-first.sh"
# GitHub: one issue at the renamed label, in a file. Exported, so it goes before a real gh on PATH.
gh() {
	local a="$*" l
	case "$a" in
	*"issues?state=open&labels=factory:qa"*) grep -q factory:qa "$GH/labels" && echo 7 ;;
	*"-X POST"*labels*) echo "${a##*=}" >>"$GH/labels" ;;
	*"-X DELETE"*) l="${a##*/labels/}"; l="${l//%3A/:}"; grep -vxF "$l" "$GH/labels" >"$GH/l2"; mv "$GH/l2" "$GH/labels" ;;
	*"issues/7/labels --jq"*) cat "$GH/labels" ;;
	esac
	return 0
}
export -f gh
up() { local s="$1"; shift; bash "$s/update.sh" --no-tests "$@" 2>&1; }

later() {
	export GH="$T/gh1"; mkdir "$GH"; echo factory:qa >"$GH/labels"
	d="$(repo later 0.7.0)"; f="$d/factory"; N="$d/.git/factory/nhip"
	up "$here" "$d" >/dev/null
	printf 'digest\tcron=0 20 * * *\nship\tcron=*/9 * * * *\nmine\tbot=Gavin\tname=Mine\tchain=opus:opus\teffort=low\tcron=0 2 * * *\tgrace=720\tprecheck=-\tsection=shipper\ttask=-\n' >"$f/local/stations.tsv"
	echo 'FACTORY_WIP_PRS=4' >>"$f/local/config.sh"; push_all "$d" mine; echo 42 >"$N/digest.slot"
	local own; own="$(git -C "$d" rev-parse HEAD:factory/local)"
	out="$(up "$next" --check "$d")"
	has "--check: a default that changed under mine is named" "config:FACTORY_WIP_PRS: yours is 4; the default went from 3 to 5" "$out"
	has "...a station cell too" "stations:ship: cron: yours is */9" "$out"
	out="$(up "$next" "$d")"; check "the next version: exit" 0 "$?"
	check "factory/local/ is not written" "$own" "$(git -C "$d" rev-parse origin/main:factory/local)"
	t="$(table "$f")"
	check "a renamed station keeps my change" "0 20 * * *" "$(awk -F'\t' '$1=="daily"{print $6}' <<<"$t")"
	check "my station follows the renamed bot" Erlich "$(awk -F'\t' '$1=="mine"{print $2}' <<<"$t")"
	check "a new station appears" 1 "$(grep -c '^extra	' <<<"$t")"
	check "my setting stays" 4 "$(settings "$f" | sed -n 's/^FACTORY_WIP_PRS=//p')"
	check "what the scheduler knew of the station moves" 42 "$(cat "$N/daily.slot")"
	check "work at the renamed label moves" factory:check "$(cat "$GH/labels")"
	check "the data step ran once" "step 1" "$(cat "$d/.git/factory/steps" "$d/.git/factory/schema" | xargs)"
	up "$next" "$d" >/dev/null; check "...and not again" step "$(cat "$d/.git/factory/steps")"
	up "$next" --rollback "$d" >/dev/null; check "back: exit" 0 "$?"
	check "back: the label, the station's state" "factory:qa 42" "$(cat "$GH/labels") $(cat "$N/digest.slot")"
	check "back: factory/local/ still as I left it" "$own" "$(git -C "$d" rev-parse origin/main:factory/local)"
	# A data step that fails: the version before comes back.
	cp -R "$next" "$T/bad"; echo 'exit 1' >"$T/bad/lines/dev/migrations/002-bad.sh"
	out="$(up "$T/bad" "$d")"; check "a data step fails: exit 1" 1 "$?"
	has "...it says which" "data step 002-bad.sh failed, so $now_version runs again" "$out"
	check "...and the version before is on main" "$now_version" "$(version_of later)"
}
panel() { # a table saved in the Team panel, not on main yet
	export GH="$T/gh2"; mkdir "$GH"; : >"$GH/labels"
	d="$(repo panel 0.7.0)"; f="$d/factory"; L="$d/.git/factory/live"; mkdir "$L"
	sed $'s/^check\t\\(.*\\)high/check\t\\1low/' "$f/stations.tsv" >"$L/stations.tsv"; git -C "$d" rev-parse origin/main:factory/stations.tsv >"$L/stations.base"
	local before; before="$(cat "$L"/*)"
	up "$next" "$d" >/dev/null
	check "the panel's table runs on over the new default" "low" "$(awk -F'\t' '$1=="check"{print $5}' "$L/stations.tsv")"
	check "...with the new station" 1 "$(grep -c '^extra	' "$L/stations.tsv")"
	check "...as the scheduler expects it" "$(table "$f" >/dev/null; python3 -I "$f/bin/local.py" stations | git hash-object --stdin)" "$(cat "$L/stations.base")"
	up "$next" --rollback "$d" >/dev/null; check "...and back as it was" "$before" "$(cat "$L"/*)"
}
auto() {
	export GH="$T/gh3"; mkdir "$GH"; : >"$GH/labels"
	d="$(repo auto 0.7.0)"; up "$here" --auto "$d" >/dev/null; check "--auto, nothing of mine touched: done" "0 $now_version" "$? $(version_of auto)"
	d="$(repo auto2 0.7.0 much)"; out="$(up "$here" --auto "$d")"; check "--auto, it touches what I changed: stops" "5 0.7.0" "$? $(version_of auto2)"
	has "...and says what" "factory/bin/digest.sh" "$out"
	check "...without a pause" "" "$(ls "$d/.git/factory/nhip/paused" 2>/dev/null)"
}
repo warm 0.7.0 >/dev/null
later >"$T/1.out" 2>&1 & panel >"$T/2.out" 2>&1 & auto >"$T/3.out" 2>&1 & wait
cat "$T"/[1-3].out; fails="$(cat "$T"/[1-3].out | grep -c '^FAIL')"
done_
