#!/usr/bin/env bash
# Tests reset.sh: each item, --all, what it never touches, and that --undo gives back the same state. Run when reset.sh, back.py or souls.py change.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
fake_orca
bot gilfoyle Gilfoyle "my own soul"
d="$(repo r 0.7.0 much)"; f="$d/factory"
HOME="$HOME" bash "$here/update.sh" --no-tests "$d" >/dev/null 2>&1; check "updated first" 0 "$?"
printf 'FACTORY_CHAT_LANGUAGE="Vietnamese"\n' >>"$f/local/config.sh"; push_all "$d" language
rs() { bash "$here/reset.sh" "$@" 2>&1; }
tree() { git -C "$d" fetch -q; git -C "$d" rev-parse origin/main:factory; }
soul() { cat "$HOME/.orca/bots/gilfoyle/SOUL.md"; }
start="$(tree)"
l="$(rs --list "$d")"; for i in config stations playbook role: hook: kept: soul:gilfoyle; do has "--list names $i" "$i" "$l"; done
out="$(rs --check --all "$d")"; check "--check changes nothing" "0 $start my own soul" "$? $(tree) $(soul)"
has "--check says what goes" "config:FACTORY_MAX_ROUNDS" "$out"
item() { # item, then a test of the state it leaves
	rs "$1" "$d" >/dev/null; check "$1: exit" 0 "$?"
	check "$1: done" yes "$(eval "$2" && echo yes || echo no)"
	rs --undo "$d" >/dev/null; check "$1: --undo gives the same state" "0 $start my own soul" "$? $(tree) $(soul)"
}
item config:FACTORY_MAX_ROUNDS '! grep -q "MAX_ROUNDS=4" <<<"$(settings "$f")" && grep -q "TZ=Europe/Paris" <<<"$(settings "$f")"'
item stations:check '! grep -q "^check	" "$f/local/stations.tsv" && grep -q "^digest	" "$f/local/stations.tsv"'
item kept:bin/digest.sh 'diff -q "$here/lines/dev/bin/digest.sh" "$f/bin/digest.sh" >/dev/null && [ ! -e "$f/.default/bin/digest.sh" ]'
item hook:run-app '[ ! -e "$f/local/hooks/run-app.sh" ]'
item bot:gilfoyle 'diff -q "$here/bots/gilfoyle/SOUL.md" "$HOME/.orca/bots/gilfoyle/SOUL.md" >/dev/null && ! grep -q "^check	" "$f/local/stations.tsv"'
rs --all "$d" >/dev/null; check "--all: exit" 0 "$?"
s="$(settings "$f")"
check "--all: who and where this is stays" "3" "$(grep -cE 'FACTORY_TZ=Europe/Paris|FACTORY_CHAT_LANGUAGE=Vietnamese|FACTORY_REPO=acme/' <<<"$s")"
check "--all: my settings go" "" "$(grep -E 'MAX_ROUNDS=4|FACTORY_MINE' <<<"$s")"
check "--all: the hook stays" yes "$([ -f "$f/local/hooks/run-app.sh" ] && echo yes)"
check "--all: my own files stay" "echo mine" "$(cat "$f/bin/my-own.sh")"
check "--all: the default stations" "" "$(diff <(grep -v '^#' "$here/lines/dev/stations.tsv" | grep .) <(table "$f"))"
check "--all twice: nothing left to do" "Nothing to reset: these are the defaults already." "$(rs --all "$d")"
rs --undo "$d" >/dev/null; check "--all: --undo gives the same state" "$start my own soul" "$(tree) $(soul)"
check "a project's name is never reset" 1 "$(rs config:FACTORY_REPO "$d" >/dev/null; echo $?)"
check "an unknown item is refused" 1 "$(rs nonsense "$d" >/dev/null; echo $?)"
# What was changed after the reset stays when it is taken back.
rs config "$d" >/dev/null; echo 'FACTORY_LATER=1' >>"$f/local/config.sh"; push_all "$d" later; rs --undo "$d" >/dev/null
check "--undo keeps what came later" yes "$(git -C "$d" show origin/main:factory/local/config.sh | grep -q LATER && echo yes)"
done_
