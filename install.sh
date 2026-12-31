#!/usr/bin/env bash
# Installs the factory engine and one line into a git repository, as <repo>/factory/.
#   install.sh [--line <name>] [--force] <path to your repo>
# Everything in factory/ is the default and is replaced by this version, except factory/local/, which is yours: your settings, station
# changes, added text and hooks (factory/local/README.md). An edit found inside a default file is moved there and named, never lost
# (layout.py). --force drops such edits instead, except those of config.sh and stations.tsv.
# A first install writes FACTORY_REPO, FACTORY_OWNER, FACTORY_BASE and FACTORY_MAIN_CHECKOUT to factory/local/config.sh.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
line=dev force=0 dest=""
while [ $# -gt 0 ]; do
	case "$1" in
	--line) line="${2:?--line needs a name}"; shift 2 ;;
	--force) force=1; shift ;;
	-h | --help) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	-*) echo "install.sh: unknown option $1" >&2; exit 2 ;;
	*) dest="$1"; shift ;;
	esac
done
[ -n "$dest" ] || { echo "usage: install.sh [--line <name>] [--force] <path to your repo>" >&2; exit 2; }
src="$here/lines/$line"
[ -d "$src" ] || { echo "install.sh: no line '$line' (have: $(ls "$here/lines" | tr '\n' ' '))" >&2; exit 2; }
dest="$(cd "$dest" && pwd -P)"
git -C "$dest" rev-parse --git-dir >/dev/null 2>&1 || { echo "install.sh: $dest is not a git repository" >&2; exit 2; }
f="$dest/factory"
version="$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "$here/orca-plugin.json" | head -1)"
# The commit, only from this repository's own .git: a plugin folder has none, and must not report the one of a folder above it.
rev="v$version"; [ ! -e "$here/.git" ] || rev="$(git -C "$here" rev-parse --short HEAD 2>/dev/null || echo "v$version")"

# A first install points the settings at this repository.
fresh=0 set_=()
if [ ! -e "$f/config.sh" ]; then
	fresh=1
	url="$(git -C "$dest" remote get-url origin 2>/dev/null || true)"
	slug="$(sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##' <<<"$url")"
	base="$(git -C "$dest" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)"
	case "$slug" in */*) set_+=(--set "FACTORY_REPO=$slug" --set "FACTORY_OWNER=${slug%%/*}") ;; esac
	[ -z "$base" ] || set_+=(--set "FACTORY_BASE=$base")
	set_+=(--set "FACTORY_MAIN_CHECKOUT=$dest")
fi
[ "$force" = 0 ] || set_+=(--force)
mkdir -p "$f"
items="$(python3 -I "$here/layout.py" apply --src "$here" --line "$line" --version "$version" --rev "$rev" ${set_[@]+"${set_[@]}"} "$f")"

echo "Installed the factory engine ($rev) and the '$line' line into $f"
list() { awk -F'\t' -v w="$1" '$1 == w { print "  factory/" $2 ($3 == "" ? "" : ": " $3) }' <<<"$items"; }
show() { local t; t="$(list "$2")"; [ -z "$t" ] || printf '%s\n%s\n' "$1" "$t"; }
if [ "$fresh" = 0 ]; then
	show "Your edits, moved to factory/local/:" moved
	show "Kept whole, because your edit could not be separated from the default:" kept
	show "Good to know:" note
	show "You changed these and the default changed too; yours stay:" differs
	show "Removed:" removed
	show "Your own files, left as they are:" own
fi
[ "${FACTORY_UPDATE:-0}" = 0 ] || exit 0 # update.sh does the next steps itself
[ "$fresh" = 1 ] && echo "Check factory/config.sh and put what differs in factory/local/config.sh (FACTORY_TZ, FACTORY_CHAT_LANGUAGE...)."
cat <<EOF
Next:
  1. Edit factory/local/config.sh and factory/local/stations.tsv (bots, models, schedule).
  2. factory/tests/run.sh                # every test should print ok
  3. factory/bin/setup-github.sh         # labels (and, for the dev line, the board and digest issue)
  4. Create the bots in Orca and copy their souls from bots/ (docs/INSTALL.md, step 4)
  5. Commit factory/, then factory/bin/setup-bots.sh   # one Nhịp automation, every 5 minutes
EOF
