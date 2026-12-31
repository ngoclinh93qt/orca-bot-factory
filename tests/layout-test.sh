#!/usr/bin/env bash
# Tests install.sh and layout.py: a factory from 0.5.0, 0.6.0 and 0.7.0, untouched and edited a lot, moves to factory/local/ without a
# setting, station or text changing, and a second run changes nothing. Run when layout.py, install.sh or engine/bin/local.py change.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
one() { # version
	local v="$1" d f before after out
	d="$(old_repo "plain-$v" "$v")"; f="$d/factory"
	before="$(settings "$f")" t="$(table "$f")"
	out="$("$here/install.sh" "$d")"; check "$v untouched: exit" 0 "$?"
	check "$v untouched: settings" "" "$(comm -23 <(sort <<<"$before") <(settings "$f" | sort))"
	check "$v untouched: stations" "" "$(comm -23 <(since <<<"$t" | sort) <(table "$f" | sort))"
	check "$v untouched: only this repository's own values in local/" "FACTORY_BASE FACTORY_MAIN_CHECKOUT FACTORY_OWNER FACTORY_REPO" "$(sed -n 's/^\(FACTORY_[A-Z_]*\)=.*/\1/p' "$f/local/config.sh" | sort | xargs)"
	check "$v untouched: nothing else in local/" "README.md config.sh" "$(ls "$f/local" | xargs)"
	check "$v untouched: config.sh is the default" "" "$(diff "$here/lines/dev/config.sh" "$f/config.sh")"

	d="$(old_repo "much-$v" "$v")"; f="$d/factory"; edit_a_lot "$d"
	before="$(settings "$f")" t="$(table "$f")"; cp "$f/bin/digest.sh" "$T/digest-$v"; cp "$f/roles/qa.md" "$T/qa-$v"
	out="$("$here/install.sh" "$d")"; check "$v edited: exit" 0 "$?"
	check "$v edited: every setting as before" "" "$(comm -23 <(sort <<<"$before") <(settings "$f" | sort))"
	check "$v edited: a removed setting stays removed" "" "$(settings "$f" | grep NEAR_DUE)"
	check "$v edited: every station as before" "" "$(comm -23 <(since <<<"$t" | sort) <(table "$f" | sort))"
	check "$v edited: a removed station stays off" "" "$(table "$f" | grep '^liaison	')"
	check "$v edited: stations.tsv is the default" "" "$(diff "$here/lines/dev/stations.tsv" "$f/stations.tsv")"
	check "$v edited: only the changed cells" "check digest liaison nightly" "$(grep -v '^#' "$f/local/stations.tsv" | cut -f1 | sort | xargs)"
	has "$v edited: my comment is kept" "# my note" "$(cat "$f/local/stations.tsv")"
	has "$v edited: playbook text" "My rule for the last section." "$(python3 -I "$f/bin/local.py" text PLAYBOOK.md)"
	has "$v edited: role text" "- My note for the checker." "$(python3 -I "$f/bin/local.py" text roles/builder-opus.md)"
	check "$v edited: PLAYBOOK.md is the default" "" "$(diff "$here/lines/dev/PLAYBOOK.md" "$f/PLAYBOOK.md")"
	check "$v edited: a role edited in the middle is used whole" "" "$(diff "$T/qa-$v" "$f/roles/qa.md")$(diff "$T/qa-$v" "$f/local/kept/roles/qa.md")"
	check "$v edited: so is a script" "" "$(diff "$T/digest-$v" "$f/bin/digest.sh")$(diff "$here/lines/dev/bin/digest.sh" "$f/.default/bin/digest.sh")"
	has "$v edited: ...and it is named" "factory/bin/digest.sh: used whole from factory/local/kept/bin/digest.sh" "$out"
	check "$v edited: run-app.sh is a hook and still runs" "my app x Europe/Paris" "$(bash "$f/bin/run-app.sh" x 2>&1)"
	check "$v edited: my own script is still there" "echo mine" "$(cat "$f/bin/my-own.sh")"
	push_all "$d" new
	"$here/install.sh" "$d" >/dev/null; check "$v edited: a second run changes nothing" "" "$(git -C "$d" status --porcelain)"
}
for v in 0.5.0 0.6.0 0.7.0; do release $v >/dev/null; one $v >"$T/$v.out" 2>&1 & done; wait
cat "$T"/*.out; fails="$(cat "$T"/*.out | grep -c '^FAIL')"

# The rest starts from this version.
d="$T/now"; f="$d/factory"; mkdir -p "$d"; git init -q -b main "$d"; "$here/install.sh" "$d" >/dev/null
# The caller's value for one command still wins over local/config.sh, but only for settings that allow it.
printf 'FACTORY_SCHEDULER="stations"\nFACTORY_MAX_ROUNDS=3\n' >>"$f/local/config.sh"
check "local/config.sh wins over the default" "stations 3" "$(bash -c '. "$1/config.sh"; echo "$FACTORY_SCHEDULER $FACTORY_MAX_ROUNDS"' _ "$f")"
check "the caller wins where the default allows it" "nhip 3" "$(FACTORY_SCHEDULER=nhip FACTORY_MAX_ROUNDS=99 bash -c '. "$1/config.sh"; echo "$FACTORY_SCHEDULER $FACTORY_MAX_ROUNDS"' _ "$f")"
# Edits made in the default files again after the move are moved too.
echo 'FACTORY_WIP_PRS=7' >>"$f/config.sh"; sed -i '' $'s/^check\t\\(.*\\)high/check\t\\1medium/' "$f/stations.tsv"
"$here/install.sh" "$d" >/dev/null
has "a later edit of config.sh is moved" "FACTORY_WIP_PRS=7" "$(cat "$f/local/config.sh")"
has "...and what was there stays" "FACTORY_MAX_ROUNDS=3" "$(cat "$f/local/config.sh")"
check "a later edit of stations.tsv is moved" "check	effort=medium" "$(grep '^check	' "$f/local/stations.tsv")"
# Code in config.sh cannot be separated line by line: the whole file is loaded after the default.
printf 'if [ -d / ]; then\n\tFACTORY_WIP_OPUS=9\nfi\n' >>"$f/config.sh"
before="$(settings "$f")"; out="$("$here/install.sh" "$d")"
check "config.sh with code: settings as before" "" "$(diff <(sort <<<"$before") <(settings "$f" | sort))"
has "config.sh with code: it says so" "code of your own" "$out"
# A kept file: edited where it is kept, it is used from the next install; deleted, the default is back.
echo '# one' >>"$f/bin/digest.sh"; "$here/install.sh" "$d" >/dev/null
echo '# two' >>"$f/local/kept/bin/digest.sh"; "$here/install.sh" "$d" >/dev/null
check "kept: an edit in local/kept is used" "# two" "$(tail -1 "$f/bin/digest.sh")"
rm -r "$f/local/kept"; "$here/install.sh" "$d" >/dev/null
check "kept: deleting it brings the default back" "" "$(diff "$here/lines/dev/bin/digest.sh" "$f/bin/digest.sh"; ls "$f/.default/bin" 2>/dev/null)"
# A hook copied from the new default (with its hook line) does not call itself for ever.
mkdir -p "$f/local/hooks"; sed 's/^exec.*//; s/^cd .*//' "$f/bin/run-app.sh" >"$f/local/hooks/run-app.sh"; echo 'echo "hook ran"' >>"$f/local/hooks/run-app.sh"
has "a hook copied from the default runs once" "hook ran" "$(timeout 20 bash "$f/bin/run-app.sh" y 2>&1)"
# A stations.tsv that is not a table cannot be separated: kept whole, and said.
printf 'broken row\n' >>"$f/stations.tsv"; has "a broken table is kept whole" "factory/stations.tsv: used whole" "$("$here/install.sh" "$d")"
# An old tick.sh the owner keeps reads one table: theirs stays whole in its place, until that tick.sh goes.
d="$(old_repo oldtick 0.7.0)"; f="$d/factory"; echo '# mine' >>"$f/bin/tick.sh"; sed -i '' $'s/^check\t\\(.*\\)high/check\t\\1medium/' "$f/stations.tsv"; echo 'My rule.' >>"$f/PLAYBOOK.md"
t="$(cat "$f/stations.tsv")"; out="$("$here/install.sh" "$d")"
check "an old tick.sh kept: the table it reads is mine" "$t" "$(cat "$f/stations.tsv")"
has "...and it says why" "because the bin/tick.sh you keep reads one table" "$out"
push_all "$d" x; "$here/install.sh" "$d" >/dev/null; check "...a second run changes nothing" "" "$(git -C "$d" status --porcelain)"
rm -r "$f/local/kept/bin"; "$here/install.sh" "$d" >/dev/null
check "...without it: separated, the same stations (and the new one)" "$(grep -v '^#' <<<"$t" | since | sort)" "$(table "$f" | grep -v '^milestone-check	' | sort)"
check "...and only the change is mine" "check	effort=medium" "$(grep -v '^#' "$f/local/stations.tsv")"
echo '# mine' >>"$f/bin/brief.sh"; sed -i '' 's/local\.py/lcl.py/g' "$f/bin/brief.sh"; echo 'Another rule.' >>"$f/PLAYBOOK.md"; "$here/install.sh" "$d" >/dev/null
has "an old brief.sh kept: the playbook it reads has my text" "Another rule." "$(cat "$f/PLAYBOOK.md")"
# moved.tsv: a station or bot with a new name takes your changes along.
F="$T/mv"; mkdir -p "$F/local"; cp "$here/lines/dev/stations.tsv" "$F/"; printf 'station\told-check\tcheck\nbot\tOld Name\tErlich\n' >"$F/moved.tsv"
printf 'old-check\teffort=low\tbot=Old Name\nmine\tbot=Old Name\tchain=opus:opus\tcron=0 1 * * *\tsection=qa\neffort-only\teffort=low\n' >"$F/local/stations.tsv"
t="$(python3 -I "$here/engine/bin/local.py" -F "$F" stations)"
check "moved.tsv: a renamed station and bot" "Erlich low" "$(awk -F'\t' '$1=="check"{print $2, $5}' <<<"$t")"
check "moved.tsv: your own station's bot too" Erlich "$(awk -F'\t' '$1=="mine"{print $2}' <<<"$t")"
cp "$here/lines/dev/moved.tsv" "$F/"; printf 'mine\tbot=Big Head\tchain=opus:opus\tcron=0 1 * * *\tsection=checker\ntriage\tbot=Gavin\n' >"$F/local/stations.tsv"
t2="$(python3 -I "$here/engine/bin/local.py" -F "$F" stations)"
check "a station of mine on a bot the team dropped (0.11.0)" "Gilfoyle Erlich" "$(awk -F'\t' '$1=="mine"{a=$2} $1=="triage"{b=$2} END{print a, b}' <<<"$t2")"
check "a change for a station that is gone is no station" "" "$(grep effort-only <<<"$t")"
done_
