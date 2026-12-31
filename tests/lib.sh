# Shared by tests/*-test.sh: throwaway repositories with a released factory in them. Nothing here reaches GitHub, Orca or your home.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t HOME="$T/home"; mkdir -p "$HOME"
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails+1)); fi; }
has() { if grep -qF -- "$2" <<<"$3"; then echo "ok   $1"; else echo "FAIL $1: '$2' not in: $(tail -5 <<<"$3")"; fails=$((fails+1)); fi; }
done_() { [ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }; }
release() { # version → a folder with that release's files
	[ -d "$T/src/$1" ] || { mkdir -p "$T/src/$1" && git -C "$here" archive -o "$T/src/$1.tar" "v$1" && tar -x -f "$T/src/$1.tar" -C "$T/src/$1"; } || exit 1
	echo "$T/src/$1"
}
old_repo() { # name version → a repository with that release installed, committed and pushed to a local origin; prints its path
	local d="$T/$1" o="$T/github.com/acme/$1.git"
	mkdir -p "$d"; git init -q --bare -b main "$o"; git init -q -b main "$d"
	git -C "$d" remote add origin "https://github.com/acme/$1.git"
	bash "$(release "$2")/install.sh" "$d" >/dev/null || exit 1
	git -C "$d" remote set-url origin "$o"
	push_all "$d" "factory $2"; git -C "$d" remote set-head origin main
	echo "$d"
}
repo() { # name version [much] → like old_repo, copied from one made before (an old installer takes seconds)
	local c="$T/cache/$2${3:-}" d="$T/$1" o="$T/github.com/acme/$1.git"
	if [ ! -d "$c" ]; then
		mkdir -p "$T/cache"; old_repo "make-$2${3:-}" "$2" >/dev/null || exit 1
		[ -z "${3:-}" ] || { edit_a_lot "$T/make-$2$3"; push_all "$T/make-$2$3" "my edits"; }
		mv "$T/make-$2${3:-}" "$c"; mv "$T/github.com/acme/make-$2${3:-}.git" "$c.git"
	fi
	cp -R "$c.git" "$o"; cp -R "$c" "$d"; git -C "$d" remote set-url origin "$o"
	# config.sh names the checkout; a copy is another one
	sed -i '' "s#make-$2${3:-}#$1#" "$d/factory/config.sh"; push_all "$d" "the checkout is here"
	mkdir -p "$d/.git/factory/nhip"; echo "$d"
}
on_main() { git --git-dir="$T/github.com/acme/$1.git" show "main:factory/$2" 2>/dev/null; } # name path
version_of() { on_main "$1" .factory-version | sed -n 's/^version //p'; }
bot() { # folder Name soul: a bot in the fake home
	mkdir -p "$HOME/.orca/bots/$1/.claude"; printf '{"id":"%s","name":"%s"}' "$1" "$2" >"$HOME/.orca/bots/$1/bot.json"; printf '%s\n' "$3" >"$HOME/.orca/bots/$1/SOUL.md"
}
fake_orca() { # lists the automations named in $T/listed (one id per line), and does nothing else
	printf '#!/bin/sh\n[ "$1 $2" = "automations list" ] || { echo "$*" >>"%s/orca.log"; exit 0; }\n[ ! -f "%s/orca-down" ] || exit 1\njq -Rn "{result:{automations:[inputs|{id:.,name:.}]}}" <"%s/listed"\n' "$T" "$T" "$T" >"$T/orca"
	chmod +x "$T/orca"; : >"$T/listed"; export ORCA="$T/orca"
}
now_version="$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "$here/orca-plugin.json" | head -1)"
push_all() { git -C "$1" add -A && git -C "$1" commit -q --allow-empty -m "$2" && git -C "$1" push -q origin HEAD:main && git -C "$1" fetch -q; }
settings() { # factory dir → every FACTORY_ setting as a script sees it
	env -i HOME="$HOME" PATH="$PATH" /bin/bash -c '. "$1/config.sh"; for v in $(compgen -v); do case "$v" in FACTORY_*) printf "%s=%s\n" "$v" "${!v}";; esac; done' _ "$1"
}
# An old table as it runs after an update: the same rows, but for the cells whose default changed since (0.9.0: check's model order).
since() { sed $'/^check\t/s/\tfable:claude-fable-5-2,codex:gpt-6.3-astra,opus:opus\t/\tcodex:gpt-6.3-astra,opus:opus,fable:claude-fable-5-2\t/'; }
table() { grep -v '^#' <(if [ -f "$1/bin/local.py" ]; then python3 -I "$1/bin/local.py" stations; else cat "$1/stations.tsv"; fi) | grep .; }
edit_a_lot() { # repo: the edits an owner makes after a while, in the default files, as every version before 0.8.0 asked them to
	local f="$1/factory"
	sed -i '' -e 's/^FACTORY_MAX_ROUNDS=2 .*/FACTORY_MAX_ROUNDS=4/' -e 's/^FACTORY_TZ=.*/FACTORY_TZ="Europe\/Paris"  # home/' \
		-e 's/^FACTORY_BUDGET=.*/FACTORY_BUDGET="${FACTORY_BUDGET:-all=2B}"/' -e '/^FACTORY_NEAR_DUE_DAYS=/d' "$f/config.sh"
	echo 'FACTORY_MINE="a b" # my own' >>"$f/config.sh"
	sed -i '' -e $'s/^\\(check\t.*\\)codex:gpt-6.3-astra,/\\1/' -e $'/^liaison\t/d' -e $'s/^digest\t\\(.*\\)0 21 /digest\t\\10 22 /' "$f/stations.tsv"
	printf '# my note\nnightly\tLaurie\tNightly\tsonnet:sonnet\tlow\t0 3 * * *\t720\t-\timprover\tmy job\n' >>"$f/stations.tsv"
	printf '\nMy rule for the last section.\n' >>"$f/PLAYBOOK.md"
	printf '\n- My note for the checker.\n' >>"$f/roles/builder-opus.md"
	sed -i '' '3s/$/ (mine)/' "$f/roles/qa.md"
	printf '#!/usr/bin/env bash\n. "$(dirname "$0")/lib.sh"\necho "my app $1 $FACTORY_TZ"\n' >"$f/bin/run-app.sh"
	echo '# my edit' >>"$f/bin/digest.sh"
	echo 'echo mine' >"$f/bin/my-own.sh"
}
