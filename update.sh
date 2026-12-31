#!/usr/bin/env bash
# Brings a repository's factory/ to this version and makes it run, in one step. The Bot Factory panel's Update runs this.
#   update.sh [--auto] [--no-tests] <path to your repo>
#   update.sh --check <path>      what an update would do; changes nothing
#   update.sh --rollback <path>   back to the version before the last update, keeping the work done since
# Nhịp runs factory/ from origin/<base>, so the change is made there: in a temporary worktree, checked (syntax, tests, a trial tick),
# then, once running work has finished, one commit that touches only factory/ and a plain push (never forced). A push GitHub refuses
# becomes a branch and a pull request. Before the push the commit, databases, souls and bot settings are backed up (the last 3 are kept
# in <git dir>/factory/backups/). A step that fails after the push takes the update back. Cut off at any point, run it again.
# Your checkout is only fast-forwarded, when that touches none of your work. A factory not on origin/<base> yet is left alone.
# --auto (the panel's "update by itself"): stops before changing anything when the update touches something you changed.
# Exit: 0 done, 1 failed (the version before still runs), 2 usage, 3 waits in a pull request, 4 postponed, work was running,
# 5 (--auto) needs you to look.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
. "$here/update-lib.sh"
mode=update auto="" tests="${UPDATE_TESTS-1}" args=("$@") path=""
while [ $# -gt 0 ]; do case "$1" in
	--check) mode=check ;; --rollback) mode=rollback ;; --auto) auto=1 ;; --no-tests) tests="" ;;
	-h | --help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	-*) echo "update.sh: unknown option $1" >&2; exit 2 ;;
	*) path="$1" ;; esac; shift; done
[ -n "$path" ] || { echo "usage: update.sh [--check|--rollback|--auto] <path to your repo>" >&2; exit 2; }
open_repo "$path"

now_on_base() { # → line, old: what origin/<base> runs
	local was; was="$(g show "$from:factory/.factory-version" 2>/dev/null)" || die "origin/$base has no factory installed by Bot Factory; commit and push factory/ first"
	line="$(field line "$was")"; line="${line:-dev}"; old="$(field version "$was")"
	[ -z "$old" ] || ! newer "$old" "$version" || die "origin/$base already runs $old, newer than $version; nothing changed"
}
lay() { # plan|apply dir → $items
	local rev="v$version"; [ ! -e "$here/.git" ] || rev="$(git -C "$here" rev-parse --short HEAD 2>/dev/null || echo "v$version")"
	items="$(python3 -I "$here/layout.py" "$1" --src "$here" --line "$line" --version "$version" --rev "$rev" "$2")" || die "the update could not be prepared; nothing changed"
}
news() { python3 -I - "$here/news.json" "$old" "$version" <<'PY'
import json, sys
n = lambda v: [int(x) if x.isdigit() else 0 for x in v.split(".")] if v else [0]
for e in json.load(open(sys.argv[1], encoding="utf-8")):
    if n(sys.argv[2]) < n(e["version"]) <= n(sys.argv[3]): print(f"  {e['version']}: {e['summary']}")
PY
}
tell_items() {
	show "Your edits, moved to factory/local/:" moved "$items"
	show "Kept because you edited them, and used whole:" kept "$items"
	show "Good to know:" note "$items"
	show "You changed these and the default changed too; yours stay:" differs "$items" ""
	show "Removed:" removed "$items"
	show "Your own files, left as they are:" own "$items"
}

if [ "$mode" = check ]; then
	fetch; now_on_base
	unpack "$from" "$tmp/see"
	lay plan "$tmp/see/factory"
	if [ "$old" = "$version" ] && ! grep -qv '^\(kept\|own\|differs\)	' <<<"${items:-own	}"; then echo "origin/$base already has version $version."; exit 0; fi
	echo "${old:-an earlier version} → $version"; echo "New:"; news
	n() { awk -F'\t' -v w="$1" '$1 == w' <<<"$items" | wc -l | tr -d ' '; }
	echo "Files: $(n new) new, $(n updated) updated, $(n removed) removed"
	tell_items
	wt="$tmp/see"; s="$(souls plan)"
	show "Bots that get the new soul or settings:" update "$(awk -F'\t' '{print $1 "\t" $2 " " $3}' <<<"$s")" ""
	show "Bots you edited, kept:" edited "$(kept_bots "$s")" ""
	show "Bots the team no longer has:" retired "$(awk -F'\t' '{print $1 "\t" $2 ": " $4}' <<<"$s")" ""
	show "Bots to create in Orca:" missing "$(awk -F'\t' '{print $1 "\t" $2}' <<<"$s")" ""
	exit 0
fi

one_at_a_time ${args[@]+"${args[@]}"}
take_back() { # backup [reason]: undoes the update it was made for, on origin/<base> and on this machine
	local d="$1" info to commit c rc=0 out; info="$(cat "$d/info")"; to="$(field to "$info")"; commit="$(field commit "$info")"
	fetch
	# The commit that brought the version, also when it came through a merged pull request.
	c=""; for x in $(g rev-list --first-parent --reverse "$commit..$from" -- factory/.factory-version); do
		if [ "$(field version "$(g show "$x:factory/.factory-version" 2>/dev/null)")" = "$to" ]; then c="$x"; break; fi
	done
	if [ -n "$c" ]; then
		fresh_wt
		out="$(python3 -I "$here/back.py" "$wt" "$c")" || die "could not take the update back"
		show "Changed by you since the update:" stays "$out"; show "Merged with your change:" merged "$out"; show "Went back:" back "$out"
		can_run || die "the version before does not run any more ($why); nothing changed"
		journal "kind rollback" "backup $d" "step push"
		publish "Return the bot factory to ${2:-the version before $to}" "bot-factory/return-from-$to" || rc=$?
		[ "$rc" != 9 ] || { take_back "$@"; return; }
	elif [ "$(field version "$(g show "$from:factory/.factory-version" 2>/dev/null)")" = "$to" ]; then die "could not find the commit that brought $to on origin/$base; nothing changed"
	else fresh_wt; fi
	stop_at rolled-back
	if [ "$rc" = 0 ]; then
		show "Bots:" back "$(python3 -I "$here/souls.py" --src "$here" --factory "$wt/factory" restore "$d" | awk -F'\t' '{print $1 "\t" $2 " " $3}')" ""
		moves back "$d"; live_table "$d" back
		scheduler || echo "The scheduler was not refreshed: run factory/bin/setup-bots.sh."
		touch "$d/taken-back"
	fi
	rm -f "$JOURNAL"
	return "$rc"
}

# ---------- data outside the repository ----------
migrate() { # $STATE's data moves up one numbered step at a time. A step only adds (columns, tables, files), so the version before still reads it
	local at n f; at="$(cat "$STATE/schema" 2>/dev/null || echo 0)"
	for f in "$wt"/factory/migrations/[0-9]*.sh; do
		[ -f "$f" ] || continue
		n="$(basename "$f")"; n="$((10#${n%%-*}))"
		[ "$n" -gt "$at" ] || continue
		STATE_DIR="$STATE" bash "$f" || { why="data step $(basename "$f") failed"; return 1; }
		echo "$n" >"$STATE/schema.tmp" && mv "$STATE/schema.tmp" "$STATE/schema"
	done
}
moves() { # there|back backup: work that waits at a renamed station or label goes to its new name (factory/moved.tsv)
	local how="$1" kind a b _ x f n table="$2/moved.tsv"
	[ "$how" = back ] || { : >"$table"; [ ! -f "$wt/factory/moved.tsv" ] || grep -E $'^(station|label)\t' "$wt/factory/moved.tsv" >"$table" || true; }
	[ -s "$table" ] || return 0
	while IFS=$'\t' read -r kind a b _; do
		[ "$how" = there ] || { x="$a"; a="$b"; b="$x"; }
		if [ "$kind" = station ]; then
			for f in slot wait; do [ ! -f "$N/$a.$f" ] || [ -f "$N/$b.$f" ] || mv "$N/$a.$f" "$N/$b.$f"; done
		elif [ "$how" = there ]; then
			# Added before the old one goes, so an issue cut off in between is at both, never at none. $2/labels says which moved.
			local slug; slug="$(cfg FACTORY_REPO)"
			gh label create "$b" -R "$slug" >/dev/null 2>&1 || true
			for n in $(gh api --paginate "repos/$slug/issues?state=open&labels=$a&per_page=100" --jq '.[].number') ; do
				echo "$n	$a	$b" >>"$2/labels"
				gh api -X POST "repos/$slug/issues/$n/labels" -f "labels[]=$b" >/dev/null && gh api -X DELETE "repos/$slug/issues/$n/labels/${a//:/%3A}" >/dev/null || { why="could not move #$n from $a to $b"; return 1; }
			done
		fi
	done <"$table"
	[ "$how" = back ] && [ -s "$2/labels" ] || return 0
	while IFS=$'\t' read -r n a b; do # only an issue still at the new name goes back: one that moved on since stays where it is
		gh api "repos/$(cfg FACTORY_REPO)/issues/$n/labels" --jq '.[].name' 2>/dev/null | grep -qxF "$b" || continue
		gh api -X POST "repos/$(cfg FACTORY_REPO)/issues/$n/labels" -f "labels[]=$a" >/dev/null && gh api -X DELETE "repos/$(cfg FACTORY_REPO)/issues/$n/labels/${b//:/%3A}" >/dev/null || echo "Could not move #$n back to $a."
	done <"$2/labels"
}
table_of() { if [ -f "$1/bin/local.py" ]; then python3 -I "$1/bin/local.py" stations; else cat "$1/stations.tsv"; fi; }
live_table() { # backup [back]: a table saved in the Team panel and not on main yet runs on, over the new default
	local L="$STATE/live" F="$wt/factory" B="$tmp/before" was
	[ -s "$L/stations.tsv" ] || return 0
	if [ "${2:-}" != back ]; then
		unpack "$(field commit "$(cat "$1/info")")" "$B"
		table_of "$B/factory" >"$tmp/was.tsv"
		was="$(g hash-object "$tmp/was.tsv")"
		[ "$(head -1 "$L/stations.base" 2>/dev/null)" = "$was" ] || return 0 # already carried over, or older than main: tick.sh drops it
		python3 -I "$F/bin/local.py" split "$L/stations.tsv" "$B/factory/stations.tsv" >"$tmp/mine.tsv" 2>/dev/null || return 0
		mkdir -p "$tmp/lv/local"; cp "$F/stations.tsv" "$tmp/lv/"; [ ! -f "$F/moved.tsv" ] || cp "$F/moved.tsv" "$tmp/lv/"; cp "$tmp/mine.tsv" "$tmp/lv/local/stations.tsv"
		python3 -I "$F/bin/local.py" -F "$tmp/lv" stations >"$tmp/live.tsv"
	else cp "$L/stations.tsv" "$tmp/live.tsv"; fi
	# The base first: cut off in between, tick.sh still finds a pair that runs.
	table_of "$F" >"$tmp/base.tsv"
	if [ "${2:-}" = back ] && [ -d "$1/live" ] && [ "$(g hash-object "$L/stations.tsv")" = "$(cat "$1/live.carried" 2>/dev/null)" ]; then
		cp "$1/live/stations.base" "$L/stations.base"; cp "$1/live/stations.tsv" "$L/stations.tsv.tmp" && mv "$L/stations.tsv.tmp" "$L/stations.tsv"; return 0
	fi
	[ "${2:-}" = back ] || g hash-object "$tmp/live.tsv" >"$1/live.carried"
	g hash-object "$tmp/base.tsv" >"$L/stations.base"; cp "$tmp/live.tsv" "$L/stations.tsv.tmp" && mv "$L/stations.tsv.tmp" "$L/stations.tsv"
}

if [ "$mode" = rollback ]; then
	fetch; d="$(latest update)" || die "there is no update to take back"
	runs="$(field version "$(g show "$from:factory/.factory-version" 2>/dev/null)")"
	[ "$runs" = "$(field to "$(cat "$d/info")")" ] || die "origin/$base runs ${runs:-an earlier version}, not the version of the last update; nothing changed"
	wait_safe || { echo "Postponed: still waiting for $waiting. Nothing changed; try again later."; exit 4; }
	v="$(field from "$(cat "$d/info")")"
	rc=0; take_back "$d" "$v" || rc=$?
	[ "$rc" = 0 ] || exit "$rc"
	checkout; echo "Back to ${v:-the version before}. Work done since the update is kept."; exit 0
fi

# ---------- the update ----------
prior="$(jget backup)"
if [ -n "$prior" ] && [ "$(jget kind)" = rollback ] && [ -d "$prior" ]; then
	echo "A return to the version before was cut off; finishing it."
	take_back "$prior" "$(field from "$(cat "$prior/info")")"; unpause; checkout; exit 0
fi
[ -z "$prior" ] || [ -d "$prior" ] || prior=""
[ -z "$prior" ] || [ "$(field to "$(cat "$prior/info" 2>/dev/null)")" = "$version" ] || prior=""
fetch; now_on_base; fresh_wt
lay apply "$wt/factory"
if [ -n "$auto" ] && look="$(awk -F'\t' '$1 == "differs" || $1 == "note" || ($1 == "kept" && $3 != "") || ($1 == "moved" && $3 !~ /\((3|4): (FACTORY_BASE, )?FACTORY_MAIN_CHECKOUT, FACTORY_OWNER, FACTORY_REPO\)$/)' <<<"$items")" && [ -n "$look" ]; then
	tell_items; echo "This update touches things you changed, so it waits for you to press Update."; exit 5
fi
git -C "$wt" add -A -f factory
if ! git -C "$wt" diff --cached --quiet; then
	[ -z "$prior" ] || echo "An update was cut off here before; carrying on."
	news; tell_items
	can_run || die "$why; nothing changed"
	if [ -n "$tests" ]; then
		echo "Running the factory's tests (a few minutes)…"
		if ! out="$("$wt/factory/tests/run.sh" 2>&1)"; then
			bad="$(sed -n 's/^FAIL //p' <<<"$out" | xargs)"
			# Once more, one at a time: a busy machine fails tests that wait on time.
			out="$("$wt/factory/tests/run.sh" -j 1 $bad 2>&1)" && bad="" || bad="$(sed -n 's/^FAIL //p' <<<"$out" | xargs)"
			# A test that fails with the version that runs now is about this machine, not about the update.
			real=""; [ -z "$bad" ] || { git init -q "$tmp/now" && unpack "$from" "$tmp/now"; }
			for t in $bad; do
				if [ -f "$tmp/now/factory/tests/$t" ] && ! (cd "$tmp/now/factory/tests" && case "$t" in *.py) python3 -m unittest "${t%.py}" ;; *) bash "$t" ;; esac) >/dev/null 2>&1; then echo "  $t fails here with the version you run now too, so it does not stop the update."
				else real="$real $t"; fi
			done
			if [ -n "$real" ]; then
				printf '%s\n' "$out" | grep -v '^ok' | head -30
				k="$(awk -F'\t' '$1 == "kept" { print $2 }' <<<"$items" | paste -sd' ' -)"
				die "tests failed:$real${k:+ (you keep your own version of $k; reset.sh kept:<path> goes back to the default)}. Nothing changed"
			fi
		fi
	fi
fi
git -C "$wt" diff --cached --quiet && same=1 || same=""
if [ -n "$same" ] && [ -z "$prior" ]; then
	echo "origin/$base already has this version."
	bk="$(latest update || true)"
	scheduler || echo "The scheduler was not refreshed: run factory/bin/setup-bots.sh."
	unpause; checkout; exit 0
fi

mine=""; ! grep -q '^update ' "$N/paused" 2>/dev/null || mine=1
wait_safe || { echo "Postponed: still waiting for $waiting. Nothing changed; it is tried again later."; exit 4; }
stop_at safe
if [ -n "$same" ]; then bk="$prior"; else
	if [ -n "$prior" ] && [ "$(field commit "$(cat "$prior/info")")" = "$from" ]; then bk="$prior"; else backup update "$old" "$version"; fi
	journal "kind update" "backup $bk" "version $version" "step push"
	stop_at backup
	for try in 1 2 3 4; do
		rc=0; publish "Update the bot factory to $version" "bot-factory/update-$version" || rc=$?
		[ "$rc" = 9 ] || break
		[ "$try" != 4 ] || die "origin/$base keeps moving; try again. Nothing changed"
		# Someone pushed meanwhile: the same update on top of it.
		fetch; now_on_base; fresh_wt; lay apply "$wt/factory"; can_run || die "$why; nothing changed"
		git -C "$wt" add -A -f factory
		! git -C "$wt" diff --cached --quiet || break # it is there: the push landed although git could not tell
		sed -i '' "s/^commit .*/commit $from/" "$bk/info"; g update-ref "refs/bot-factory/backups/$(basename "$bk")" "$from"
	done
	if [ "$rc" = 3 ]; then journal "kind update" "backup $bk" "version $version" "step pull-request"; exit 3; fi
fi
journal "kind update" "backup $bk" "version $version" "step after"
stop_at after

why=""
if migrate && stop_at migrated && moves there "$bk" && live_table "$bk" && s="$(souls apply "$bk")" && stop_at souls && { scheduler || { why="the scheduler could not be set up"; false; }; }; then
	r="$(awk -F'\t' '{print $1 "\t" $2 ": " $4}' <<<"$s")" k="$(kept_bots "$s")"
	s="$(awk -F'\t' '{print $1 "\t" $2 " " $3}' <<<"$s")"
	show "Bots that got the new soul or settings:" update "$s" ""
	show "Bots you edited, kept:" edited "$k" ""
	show "Bots the team no longer has:" retired "$r" ""
	show "Press Create for these bots in the Bot Factory panel:" missing "$s" ""
else
	why="${why:-a step on this machine failed}"
	echo "$why; going back to ${old:-the version before}."
	take_back "$bk" "$old" || true
	unpause; die "$why, so ${old:-the version before} runs again"
fi
unpause
rm -f "$JOURNAL"
checkout
echo "The factory runs $version. To take it back: update.sh --rollback $repo"
