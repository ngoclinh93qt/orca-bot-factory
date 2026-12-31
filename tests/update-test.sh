#!/usr/bin/env bash
# Tests update.sh and its way back, from 0.5.0, 0.6.0 and 0.7.0, untouched and edited a lot: update, go back, update again; and an
# update while work is running or stuck. No real GitHub, Orca or bots. Run when update.sh, update-lib.sh, back.py or souls.py change.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
fake_orca
up() { bash "$here/update.sh" --no-tests "$@" 2>&1; }
edited="$(git -C "$here" show v0.5.0:bots/gilfoyle/SOUL.md; echo '- my line')"
bot dinesh Dinesh "$(git -C "$here" show v0.2.0:bots/dinesh/SOUL.md)"; git -C "$here" show v0.2.0:bots/dinesh/SOUL.md >"$HOME/.orca/bots/dinesh/SOUL.md"
bot gilfoyle Gilfoyle "$edited"
shared="$(git -C "$here" show v0.7.0:bots/claude-settings.json)"
bot erlich Erlich mine; printf '%s\n' "$shared" >"$HOME/.orca/bots/erlich/.claude/settings.json"
bot gavin Gavin "my Gavin"
one() { # version [much]
	local v="$1" n d f before t out tree w; n="r${1//./}${2:-}"; w="$v ${2:-untouched}"
	HOME="$T/home-$n"; cp -R "$T/home" "$HOME"
	d="$(repo "$n" "$v" "${2:-}")"; f="$d/factory"
	before="$(settings "$f")" t="$(table "$f")"; tree="$(git -C "$d" rev-parse HEAD:factory)"
	printf 'claims\n' >"$d/.git/factory/runs.jsonl"; echo 5 >"$d/.git/factory/nhip/check.slot"
	local state; state="$(cd "$d/.git/factory" && find . -type f | sort | xargs shasum)"
	out="$(bash "$here/update.sh" --check "$d" 2>&1)"; check "$w: --check exits 0" 0 "$?"
	has "$w: --check names the versions" "→ $now_version" "$out"
	check "$w: --check writes nothing" "$state $tree" "$(cd "$d/.git/factory" && find . -type f | sort | xargs shasum) $(git -C "$d" rev-parse origin/main:factory)"
	out="$(up "$d")"; check "$w: update" 0 "$?"
	check "$w: main has it" "$now_version" "$(version_of "$n")"
	check "$w: the checkout follows" "" "$(git -C "$d" status --porcelain)$(git -C "$d" diff origin/main)"
	check "$w: settings as before" "" "$(comm -23 <(sort <<<"$before") <(settings "$f" | sort))"
	check "$w: stations as before" "" "$(comm -23 <(since <<<"$t" | sort) <(table "$f" | sort))"
	check "$w: Dinesh's old soul is updated" "" "$(diff "$here/bots/dinesh/SOUL.md" "$HOME/.orca/bots/dinesh/SOUL.md")"
	check "$w: Gilfoyle's edited soul is kept" "$edited" "$(cat "$HOME/.orca/bots/gilfoyle/SOUL.md")"
	check "$w: the Designer's settings allow Artifact" "" "$(diff "$here/bots/erlich/claude-settings.json" "$HOME/.orca/bots/erlich/.claude/settings.json")"
	check "$w: a bot the team dropped is left alone" "my Gavin" "$(cat "$HOME/.orca/bots/gavin/SOUL.md")"
	has "$w: ...and named" "Gavin: its work goes to Erlich; pause it in Orca" "$out"
	check "$w: not left paused or unfinished" "" "$(ls "$d/.git/factory/nhip/paused" "$d/.git/factory/update/journal" 2>/dev/null)"
	check "$w: work records untouched" "claims 5" "$(cat "$d/.git/factory/runs.jsonl" "$d/.git/factory/nhip/check.slot" | xargs)"
	check "$w: again changes nothing" "$(git -C "$d" rev-parse origin/main)" "$(up "$d" >/dev/null; git -C "$d" rev-parse origin/main)"
	# Work goes on after the update, then back, then forward.
	echo app >"$d/app.txt"; echo '# a rule of mine' >>"$f/bin/my-later.sh"; push_all "$d" "work since"
	out="$(up --rollback "$d")"; check "$w: --rollback" 0 "$?"
	check "$w: factory/ is what it was, plus my new file" "A	factory/bin/my-later.sh" "$(git -C "$d" diff --name-status "$tree" "$(git -C "$d" rev-parse origin/main:factory)" | sed 's#	#	factory/#')"
	check "$w: work since is kept" app "$(cat "$d/app.txt")"
	check "$w: a commit on top, no history rewritten" "work since" "$(git -C "$d" log -1 --format=%s origin/main~1)"
	check "$w: Dinesh's soul is back" "" "$(git -C "$here" show v0.2.0:bots/dinesh/SOUL.md | diff - "$HOME/.orca/bots/dinesh/SOUL.md")"
	check "$w: the Designer's settings are back" "$shared" "$(cat "$HOME/.orca/bots/erlich/.claude/settings.json")"
	check "$w: a second --rollback has nothing to take back" 1 "$(up --rollback "$d" >/dev/null; echo $?)"
	up "$d" >/dev/null; check "$w: forward again" "0 $now_version" "$? $(version_of "$n")"
	check "$w: settings still as before" "" "$(comm -23 <(sort <<<"$before") <(settings "$f" | sort))"
}
for v in 0.5.0 0.6.0 0.7.0; do release $v >/dev/null; one $v >"$T/$v.out" 2>&1 & one $v much >"$T/$v-much.out" 2>&1 & done; wait
( # settings the owner edited: kept, and the update says what the Designer lacks
	HOME="$T/home-mine"; cp -R "$T/home" "$HOME"; d="$(repo mine 0.7.0)"; sed 's/"deny": \[/"deny": [ "Mine",/' <<<"$shared" >"$HOME/.orca/bots/erlich/.claude/settings.json"
	was="$(cat "$HOME/.orca/bots/erlich/.claude/settings.json")"; out="$(up "$d")"; fails=0
	check "edited settings are kept" "$was" "$(cat "$HOME/.orca/bots/erlich/.claude/settings.json")"
	has "...and the update says what to change" "Erlich .claude/settings.json: kept, but it denies Artifact" "$out"
) >"$T/mine.out" 2>&1 # after the others: it copies the 0.7.0 repository they made
cat "$T"/*.out; fails="$(cat "$T"/*.out | grep -c '^FAIL')"

# Running work: a build run, a PR waiting for check, and a stuck run whose session is gone.
d="$(repo busy 0.7.0)"; N="$d/.git/factory/nhip"; t="$(date +%s)"
lease() { printf '{"at":%s,"slot":1,"automation_id":"%s","model":"opus","started":"x"}\n' "$2" "$3" >"$N/$1.lease"; }
lease build-opus $((t - 600)) run1; lease check $((t - 600)) gone; echo 'pr#5 waits' >"$d/.git/factory/runs.jsonl"; echo run1 >"$T/listed"
out="$(UPDATE_WAIT_MIN=0 up "$d")"; check "a build is running: postponed" 4 "$?"
has "...it names what it waits for" "waiting for build-opus" "$out"
check "...not the run that is gone" "" "$(grep -o 'waiting for.*check' <<<"$out")"
check "...nothing changed, nothing paused" "0.7.0 no" "$(version_of busy) $([ -e "$N/paused" ] && echo yes || echo no)"
touch "$T/orca-down"; check "Orca cannot be asked: a lease counts as running" 4 "$(UPDATE_WAIT_MIN=0 up "$d" >/dev/null; echo $?)"; rm "$T/orca-down"
UPDATE_POLL_S=1 up "$d" >"$T/busy.out" & p=$!
for i in $(seq 600); do grep -q Waiting "$T/busy.out" && break; sleep 0.5; done
check "while it waits, Nhịp dispatches nothing new" yes "$(grep -q '^update ' "$N/paused" && echo yes)"
check "...and main is unchanged" 0.7.0 "$(version_of busy)"
: >"$T/listed"; wait $p; check "the build ends: the update goes on" "0 $now_version" "$? $(version_of busy)"
check "leases and the run log are left to Nhịp" "build-opus.lease check.lease pr#5 waits" "$(cd "$N" && ls *.lease | xargs) $(cat "$d/.git/factory/runs.jsonl")"
check "running again" no "$([ -e "$N/paused" ] && echo yes || echo no)"
echo "owner" >"$N/paused"; up --rollback "$d" >/dev/null; check "a pause of the owner's stays" owner "$(cat "$N/paused")"
done_
