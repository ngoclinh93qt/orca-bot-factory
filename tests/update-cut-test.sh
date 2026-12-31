#!/usr/bin/env bash
# Tests that update.sh survives being killed at each step: a second run finishes the update, and nothing is lost, doubled or left paused.
# Also a base that moves meanwhile, a push GitHub refuses, and a step that fails after the push. Run when update.sh or update-lib.sh change.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
fake_orca
up() { bash "$here/update.sh" --no-tests "$@" 2>&1; }
old_soul() { git -C "$here" show v0.2.0:bots/dinesh/SOUL.md; }
bot dinesh Dinesh x; old_soul >"$HOME/.orca/bots/dinesh/SOUL.md"
H="$HOME"
ready() { # name: a repository with its own home, so the cases can run at the same time
	HOME="$T/home-$1"; cp -R "$H" "$HOME"; d="$(repo "$1" 0.7.0 much)"; N="$d/.git/factory/nhip"
	before="$(settings "$d/factory")"; tree="$(git -C "$d" rev-parse HEAD:factory)"
}
whole() { # what: the update is there once, everything as before
	check "$1: main has the update" "$now_version" "$(version_of "$n")"
	check "$1: in one commit" 1 "$(git -C "$d" log --format=%s origin/main | grep -c '^Update the bot factory')"
	check "$1: settings as before" "" "$(comm -23 <(sort <<<"$before") <(settings "$d/factory" | sort))"
	check "$1: the soul is updated" "" "$(diff "$here/bots/dinesh/SOUL.md" "$HOME/.orca/bots/dinesh/SOUL.md")"
	check "$1: running, nothing unfinished" "" "$(ls "$N/paused" "$d/.git/factory/update/journal" 2>/dev/null)"
	check "$1: no worktree left" 1 "$(git -C "$d" worktree list | wc -l | tr -d ' ')"
	up --rollback "$d" >/dev/null
	check "$1: it can still be taken back" "0 $tree" "$? $(git -C "$d" rev-parse origin/main:factory)"
	check "$1: ...with the soul" "" "$(old_soul | diff - "$HOME/.orca/bots/dinesh/SOUL.md")"
}
cut() { # step; lockf answers 70 for a killed child
	n="cut-$1"; ready "$n"
	UPDATE_STOP_AT="$1" up "$d" >/dev/null; check "killed at $1" 70 "$?"
	up "$d" >/dev/null; check "killed at $1: the next run" 0 "$?"
	whole "killed at $1"
}
back_cut() {
	n=cut-back; ready "$n"; up "$d" >/dev/null
	UPDATE_STOP_AT=rolled-back up --rollback "$d" >/dev/null; check "a rollback killed after its push" 70 "$?"
	up "$d" >/dev/null; check "...the next run finishes it" "0 $tree" "$? $(git -C "$d" rev-parse origin/main:factory)"
	check "...with the soul" "" "$(old_soul | diff - "$HOME/.orca/bots/dinesh/SOUL.md")"
}
moved() { # someone pushes between the fetch and the push
	n=moved; ready "$n"
	printf '#!/bin/sh\n[ -f "%s/once" ] && exit 0\ntouch "%s/once"\nunset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; cd "%s/other" && git commit -q --allow-empty -m theirs && git push -q origin HEAD:main\n' "$T" "$T" "$T" >"$d/.git/hooks/pre-push"
	git clone -q "$T/github.com/acme/$n.git" "$T/other"; chmod +x "$d/.git/hooks/pre-push"
	up "$d" >/dev/null; check "main moved meanwhile: exit" 0 "$?"
	check "main moved meanwhile: their commit is kept" 1 "$(git -C "$d" log --format=%s origin/main | grep -c '^theirs$')"
	rm "$d/.git/hooks/pre-push"; whole "main moved meanwhile"
}
landed() { # the push reaches GitHub, but git reports an error (a dropped line)
	n=landed; ready "$n"
	printf '#!/bin/sh\n[ -f "%s/once2" ] && exit 0\ntouch "%s/once2"\nread -r _ sha _\ngit push -q --no-verify origin "$sha:refs/heads/main"\nexit 1\n' "$T" "$T" >"$d/.git/hooks/pre-push"; chmod +x "$d/.git/hooks/pre-push"
	up "$d" >/dev/null; check "a push that landed but failed: exit" 0 "$?"
	rm "$d/.git/hooks/pre-push"; whole "a push that landed but failed"
}
refused() { # a protected main: a pull request, and the machine's part once it is merged
	n=refused; ready "$n"; local o="$T/github.com/acme/$n.git" b="$T/bin-$n" was
	printf '#!/bin/sh\n[ "$1" != refs/heads/main ]\n' >"$o/hooks/update"; chmod +x "$o/hooks/update"
	mkdir -p "$b"; printf '#!/bin/sh\necho "$*" >>"%s/gh.log"\n' "$b" >"$b/gh"; chmod +x "$b/gh"
	# update.sh puts Homebrew first in PATH; an exported function goes before both.
	was="$(git -C "$d" rev-parse origin/main)"
	( gh() { "$FAKE_GH" "$@"; }; export -f gh; FAKE_GH="$b/gh" up "$d" >"$b/out" ); check "main is protected: exit 3" 3 "$?"
	check "...main is unchanged" "$was" "$(git --git-dir="$o" rev-parse main)"
	check "...a pull request is opened" 1 "$(grep -c '^pr create' "$b/gh.log")"
	check "...the soul waits for the merge" "" "$(old_soul | diff - "$HOME/.orca/bots/dinesh/SOUL.md")"
	check "...work goes on" "" "$(ls "$N/paused" 2>/dev/null)"
	rm "$o/hooks/update"; git --git-dir="$o" update-ref refs/heads/main "bot-factory/update-$now_version"
	up "$d" >/dev/null; check "...once merged, the next run does the rest" 0 "$?"
	whole "main is protected"
}
fails_after() { # the scheduler cannot be set up: the version before comes back by itself
	n=broken; ready "$n"
	printf '#!/bin/sh\nif [ "$1 $2" = "automations list" ]; then echo "{\\"result\\":{\\"automations\\":[{\\"id\\":\\"x\\",\\"name\\":\\"%s · Nhịp\\"}]}}"; else exit 1; fi\n' "$n" >"$T/orca-$n"; chmod +x "$T/orca-$n"
	out="$(ORCA="$T/orca-$n" up "$d")"; check "a step fails after the push: exit 1" 1 "$?"
	check "...the version before is back" "$tree" "$(git -C "$d" rev-parse origin/main:factory)"
	check "...and the soul" "" "$(old_soul | diff - "$HOME/.orca/bots/dinesh/SOUL.md")"
	has "...it says why in one sentence" "so 0.7.0 runs again" "$(tail -1 <<<"$out")"
	check "...not left paused" "" "$(ls "$N/paused" "$d/.git/factory/update/journal" 2>/dev/null)"
}
repo warm 0.7.0 much >/dev/null
( cut safe; cut backup ) >"$T/1.out" 2>&1 & ( cut push; cut after; back_cut ) >"$T/2.out" 2>&1 &
( cut migrated; cut souls; moved ) >"$T/3.out" 2>&1 & ( refused; fails_after; landed ) >"$T/4.out" 2>&1 &
wait; cat "$T"/[1-4].out; fails="$(cat "$T"/[1-4].out | grep -c '^FAIL')"
done_
