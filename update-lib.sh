# shellcheck shell=bash
# Shared by update.sh and reset.sh: one change of factory/ on origin/<base> at a time, made in a temporary worktree, with a backup and
# a way back. Sourced; `here` is this folder. Tests set UPDATE_WAIT_MIN, UPDATE_POLL_S, UPDATE_STOP_AT and ORCA.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH" GIT_TERMINAL_PROMPT=0
ORCA="${ORCA:-/Applications/Orca.app/Contents/Resources/bin/orca}"
me="$(basename "$0")"
die() { echo "$me: $*" >&2; exit 1; }
g() { git -C "$repo" "$@"; }
field() { sed -n "s/^$1 //p" <<<"$2" | head -1; }
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$1" ]; }
stop_at() { [ "${UPDATE_STOP_AT:-}" != "$1" ] || kill -9 $$; } # tests: the power goes out here
list() { awk -F'\t' -v w="$1" '$1 == w { print "  " ($2 ~ /^factory\// ? "" : p) $2 ($3 == "" ? "" : ": " $3) }' p="${3-factory/}" <<<"$2"; }
show() { local t; t="$(list "$2" "$3" "${4-factory/}")"; [ -z "$t" ] || printf '%s\n%s\n' "$1" "$t"; }

open_repo() { # path
	repo="$(cd "$1" && pwd -P)" || exit 2
	STATE="$(g rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/factory" || die "$repo is not a git repository"
	N="$STATE/nhip" BACKUPS="$STATE/backups" JOURNAL="$STATE/update/journal"
	version="$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "$here/orca-plugin.json" | head -1)"
	base="$(g symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)"; base="${base:-main}"
	tmp="$(mktemp -d)"; wt="$tmp/update"; mine=""
	trap 'leave' EXIT
	trap 'exit 130' INT TERM HUP
}
leave() { local rc=$?; [ -z "$mine" ] || unpause; g worktree remove --force "$wt" >/dev/null 2>&1 || true; rm -rf "$tmp"; exit "$rc"; }
one_at_a_time() { # args: a second update or reset of this repository waits its turn, briefly
	mkdir -p "$STATE/update"
	if [ -n "${UPDATE_LOCKED:-}" ]; then
		# A run that was cut off left its worktree; with the lock held no other run is using one.
		local w; g worktree list --porcelain | sed -n 's/^worktree //p' | grep -E '/tmp\.[A-Za-z0-9]+/update$' | while read -r w; do g worktree remove --force "$w" >/dev/null 2>&1 || true; rm -rf "$(dirname "$w")"; done || true
		return 0
	fi
	local rc=0; UPDATE_LOCKED=1 /usr/bin/lockf -k -t 5 "$STATE/update/lock" bash "$0" "$@" || rc=$?
	[ "$rc" != 75 ] || echo "$me: another update of this repository is running" >&2
	rm -rf "$tmp"; trap - EXIT; exit "$rc"
}
fetch() { g fetch -q origin "$base" || die "could not reach origin; nothing changed"; from="$(g rev-parse FETCH_HEAD)"; }
unpack() { mkdir -p "$2" && g archive -o "$tmp/a.tar" "$1" factory && tar -x -f "$tmp/a.tar" -C "$2"; } # commit dir (a pipe would fail when tar stops reading first)
fresh_wt() { g worktree remove --force "$wt" >/dev/null 2>&1 || true; g worktree prune; g worktree add -q --detach "$wt" "$from"; }
journal() { mkdir -p "$(dirname "$JOURNAL")"; printf '%s\n' "$@" >"$JOURNAL.tmp" && mv "$JOURNAL.tmp" "$JOURNAL"; }
jget() { field "$1" "$(cat "$JOURNAL" 2>/dev/null)"; }

cfg() { bash -c '. "$1/factory/config.sh"; echo "${!2:-}"' _ "$wt" "$1"; } # a setting of the version in the worktree

# ---------- a safe moment ----------
# Nhịp is paused with a mark of ours, so nothing new starts; runs that go on are left to finish. Nothing is ever stopped here.
hold() { echo "update $(date -u +%FT%TZ): waiting for running work to finish" >"$N/paused"; }
unpause() { ! grep -q '^update ' "$N/paused" 2>/dev/null || rm -f "$N/paused"; mine=""; }
busy() { # one line per station run still going
	local f k at id listed="?" out
	out="$("$ORCA" automations list --json 2>/dev/null | jq -r '.result.automations[].id' 2>/dev/null)" && listed="$out"
	for f in "$N"/*.lease; do
		[ -f "$f" ] || continue
		k="$(basename "$f" .lease)"; IFS=$'\t' read -r at id < <(jq -r '[.at, .automation_id] | @tsv' "$f" 2>/dev/null) || true
		case "$at" in '' | *[!0-9]*) continue ;; esac
		# The rules tick.sh releases a lease by: Orca no longer lists the run, or it is older than any station's time limit.
		[ $(($(date +%s) - at)) -lt 14400 ] || continue
		[ "$listed" = "?" ] || grep -qxF "$id" <<<"$listed" || continue
		echo "$k (since $(date -r "$at" +%H:%M))"
	done
	for f in "$N"/*.run.lock; do
		[ -f "$f" ] || continue
		/usr/bin/lockf -k -t 0 "$f" true 2>/dev/null || echo "$(basename "$f" .run.lock)"
	done
}
wait_safe() { # returns 1 when runs are still going after UPDATE_WAIT_MIN minutes
	[ -d "$N" ] || return 0
	[ -f "$N/paused" ] && ! grep -q '^update ' "$N/paused" || { mine=1; hold; }
	/usr/bin/lockf -k -t 130 "$N/tick.lock" true 2>/dev/null || true # a tick that was already going has dispatched what it will
	local t0 b max said=""; t0="$(date +%s)"
	max="${UPDATE_WAIT_MIN:-$(cfg FACTORY_UPDATE_WAIT_MIN 2>/dev/null || true)}"; case "$max" in '' | *[!0-9]*) max=30 ;; esac
	while b="$(busy)"; [ -n "$b" ]; do
		waiting="$(paste -sd, - <<<"$b" | sed 's/,/, /g')"
		[ $(($(date +%s) - t0)) -lt $((max * 60)) ] || return 1
		[ "$said" = "$waiting" ] || { said="$waiting"; echo "Waiting for running work to finish: $waiting"; }
		sleep "${UPDATE_POLL_S:-15}"
		# Tells tick.sh that this wait is alive, and holds on when Resume was pressed meanwhile; a pause of the owner's is left alone.
		[ -z "$mine" ] || { [ -f "$N/paused" ] && ! grep -q '^update ' "$N/paused"; } || hold
	done
}

# ---------- backups ----------
backup() { # kind from-version to-version → $bk: the commit, databases and the Team panel's unsaved table (souls.py adds the bots). Keeps 3.
	local d f
	bk="$BACKUPS/$(date -u +%Y%m%dT%H%M%SZ)-$1"; while [ -e "$bk" ]; do bk="$bk+"; done
	mkdir -p "$bk"
	for f in "$STATE"/*.db; do
		[ -f "$f" ] || continue
		sqlite3 "$f" ".backup '$bk/$(basename "$f")'" || die "could not back up $f; nothing changed"
	done
	[ ! -d "$STATE/live" ] || cp -R "$STATE/live" "$bk/live"
	g update-ref "refs/bot-factory/backups/$(basename "$bk")" "$from"
	printf '%s\n' "kind $1" "from $2" "to $3" "commit $from" "base $base" >"$bk/info"
	for d in $(ls -d "$BACKUPS"/*/ 2>/dev/null | sort -r | tail -n +4); do
		[ -f "$d/info" ] || continue # not one of ours, or one cut off while it was written
		g update-ref -d "refs/bot-factory/backups/$(basename "$d")" 2>/dev/null || true; rm -rf "$d"
	done
}
latest() { # kind → the newest backup of that kind that was not taken back
	local d; for d in $(ls -d "$BACKUPS"/*/ 2>/dev/null | sort -r); do
		[ -f "$d/info" ] && [ ! -f "$d/taken-back" ] && [ "$(field kind "$(cat "$d/info")")" = "$1" ] && { echo "${d%/}"; return 0; }
	done; return 1
}

# ---------- putting it on origin/<base> ----------
publish() { # message branch: commits the worktree's factory/ and pushes it. 0 pushed ($pushed) or nothing to do, 3 waits in a pull request, 9 base moved
	git -C "$wt" add -A -f factory
	pushed=""
	if git -C "$wt" diff --cached --quiet; then return 0; fi
	git -C "$wt" commit -q -m "$1" || die "could not commit; nothing changed"
	echo "Changed: $(git -C "$wt" show --stat --format= HEAD | tail -1 | sed 's/^ *//')"
	stop_at push
	if git -C "$wt" push -q origin "HEAD:refs/heads/$base" 2>"$tmp/push"; then
		pushed="$(git -C "$wt" rev-parse HEAD)"; g fetch -q origin "$base" 2>/dev/null || true
		echo "Pushed to origin/$base ($(g rev-parse --short "$pushed")). Runs use it from the next tick, within 5 minutes."
		return 0
	fi
	[ "$(g ls-remote origin "refs/heads/$base" 2>/dev/null | cut -f1)" = "$from" ] || return 9
	sed 's/^/  /' "$tmp/push"
	local b="$2"
	# A branch left by an earlier try is ours when it holds the same files; any other gets a new name, never a forced push.
	if ! git -C "$wt" push -q origin "HEAD:refs/heads/$b" 2>/dev/null; then
		g fetch -q origin "$b" 2>/dev/null && [ "$(g rev-parse "FETCH_HEAD^{tree}")" = "$(git -C "$wt" rev-parse "HEAD^{tree}")" ] ||
			{ b="$b-$(git -C "$wt" rev-parse --short HEAD)"; git -C "$wt" push -q origin "HEAD:refs/heads/$b" || die "could not push; nothing changed"; }
	fi
	echo "origin/$base did not take the push, so this is on the branch $b."
	(cd "$wt" && gh pr create --base "$base" --head "$b" --title "${1%%$'\n'*}" \
		--body "Made by Bot Factory $version. It touches only factory/. Runs use it once this is merged.") || echo "Open a pull request from $b to finish."
	return 3
}
scheduler() { # refreshes the scheduler's pieces outside the repository, only where it is set up already. 1: setup-bots.sh failed
	[ -d "$wt" ] || fresh_wt
	if "$ORCA" automations list --json 2>/dev/null | jq -e --arg n "$(basename "$repo") · Nhịp" '[.. | objects | select(.name? == $n)] | length > 0' >/dev/null 2>&1; then
		ORCA="$ORCA" "$wt/factory/bin/setup-bots.sh" || return 1
	fi
}
checkout() { # your checkout: only a fast-forward, which git refuses when it would touch a file you changed
	if [ "$(g symbolic-ref --quiet --short HEAD || true)" = "$base" ] && g merge -q --ff-only "origin/$base" >/dev/null 2>&1; then echo "Your checkout is up to date too."
	else echo "Your checkout was left as it is: git pull when you are ready."; fi
}
kept_bots() { awk -F'\t' '{ print $1 "\t" $2 " " $3 ($4 ~ /^kept, but/ ? ": " $4 : "") }' <<<"$1"; } # souls.py's lines, with what the owner has to change
souls() { python3 -I "$here/souls.py" --src "$here" --factory "$wt/factory" "$@"; }
can_run() { # the worktree's factory/ loads: every script parses, and a tick that dispatches nothing goes through
	local out
	out="$(cd "$wt" && { ls factory/bin/*.sh factory/config.sh factory/local/config.sh factory/local/hooks/*.sh 2>/dev/null || true; } | tr '\n' '\0' | xargs -0 -n1 -P4 bash -n 2>&1)" ||
		{ why="a script does not parse: $(head -1 <<<"$out")"; return 1; }
	out="$(cd "$wt" && python3 -I -c 'import glob; [compile(open(f, encoding="utf-8").read(), f, "exec") for f in glob.glob("factory/bin/*.py")]' 2>&1)" ||
		{ why="a script does not parse: $(tail -3 <<<"$out" | xargs)"; return 1; }
	grep -q -- '--dry-run' "$wt/factory/bin/tick.sh" || return 0 # an older tick.sh would run for real
	out="$(FACTORY_LEDGER_DIRECT=1 ORCA=/usr/bin/false bash "$wt/factory/bin/tick.sh" --dry-run 2>&1)" || { why="a trial tick failed: $(tail -1 <<<"$out")"; return 1; }
}
