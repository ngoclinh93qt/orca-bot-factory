# Shared by tests/*-test.sh: throwaway repositories with a released factory in them. Nothing here reaches GitHub, Orca or your home.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t HOME="$T/home"; mkdir -p "$HOME"
export ORCA_BOT_FACTORY_STATE="$T/home/state"
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails+1)); fi; }
has() { if grep -qF -- "$2" <<<"$3"; then echo "ok   $1"; else echo "FAIL $1: '$2' not in: $(tail -5 <<<"$3")"; fails=$((fails+1)); fi; }
done_() { [ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }; }
release() { # version → a folder with that release's files
	[ -d "$T/src/$1" ] || { mkdir -p "$T/src/$1" && git -C "$here" archive "v$1" | tar -x -C "$T/src/$1"; } || exit 1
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
push_all() { git -C "$1" add -A && git -C "$1" commit -q --allow-empty -m "$2" && git -C "$1" push -q origin HEAD:main && git -C "$1" fetch -q; }
settings() { # factory dir → every FACTORY_ setting as a script sees it
	env -i HOME="$HOME" PATH="$PATH" /bin/bash -c '. "$1/config.sh"; for v in $(compgen -v); do case "$v" in FACTORY_*) printf "%s=%s\n" "$v" "${!v}";; esac; done' _ "$1"
}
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
