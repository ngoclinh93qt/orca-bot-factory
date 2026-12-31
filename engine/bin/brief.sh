#!/usr/bin/env bash
# Prints exactly what a station run needs to read, instead of the whole PLAYBOOK.md (re-read on every model call):
# RUN.md (+ the line's RUN-line.md), config.sh, the role notes, and the station's PLAYBOOK sections.
# Which sections, and whether AGENTS.md is printed, comes from the line's factory/brief.tsv:
#   <station glob><TAB><regex of "## " headings><TAB><1 = print AGENTS.md, 0 = not>[<TAB><regex of AGENTS.md "## " headings to leave out>]
# (first matching row wins; the 4th column defaults to FACTORY_BRIEF_AGENTS_SKIP, else nothing is left out).
# Lean (FACTORY_BRIEF_LEAN=1): of config.sh only the settings the station's own text names, and the few every run needs.
# In parts: a bot's shell shows only the first 2 KB of an output over its limit (20,000 characters), so a longer brief is printed in parts of at
# most FACTORY_BRIEF_PAGE characters, cut between lines; the last line of part 1 names the commands for the others.
# Usage: brief.sh <station> [<part>]   (run inside the run's worktree)
#        brief.sh --sizes              a table: how many characters each station reads before it starts, by source
set -euo pipefail
st="${1:?station}"; part="${2:-1}"
[[ "$part" =~ ^[1-9][0-9]*$ ]] || { echo "factory: brief.sh: the part is a number: $part" >&2; exit 1; }
F="$(cd "$(dirname "$0")/.." && pwd -P)"; R="$(cd "$F/.." && pwd -P)"
S="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)/factory"
# Launchers that run scripts as they are on origin/<base> (outside every worktree): refresh them every run.
if [ "$part" = 1 ] && [ "$st" != --sizes ]; then
[ ! -f "$F/bin/ledger.sh" ] || bash "$F/bin/ledger.sh" install || echo "factory: warning: could not install the bookkeeping launchers in $S/bin" >&2
[ ! -f "$F/bin/nhip.sh" ] || bash "$F/bin/nhip.sh" install || echo "factory: warning: could not install Nhịp's launcher $S/bin/nhip.sh" >&2
fi
IFS=' ' read -r page lean < <(. "$F/config.sh" >/dev/null 2>&1; echo "${FACTORY_BRIEF_PAGE:-18000} ${FACTORY_BRIEF_LEAN:-1}") || true
[[ "$page" =~ ^[0-9]+$ ]] || page=18000
if [ "$st" = --sizes ]; then
	# A soul is added by Orca itself, before the brief. About 4 characters are one token.
	printf '%-16s %-10s %6s %6s %6s %6s %8s %7s %7s %7s\n' station bot soul RUN config role PLAYBOOK AGENTS total tokens
	python3 -I "$F/bin/local.py" stations | awk -F'\t' '!/^#/ && $4 != "script:-" && !s[$9]++ { print $9 "\t" $2 }' | while IFS=$'\t' read -r s bot; do
		soul="$HOME/.orca/bots/$(tr 'A-Z ' 'a-z-' <<<"$bot")/SOUL.md"; soul="$([ ! -f "$soul" ] || wc -m <"$soul")"
		FACTORY_BRIEF_PRINT=whole bash "$0" "$s" 2 2>/dev/null | awk -v s="$s" -v b="$bot" -v soul="${soul:--}" '
			/^===== / { k = $2 ~ /RUN/ ? "run" : $2 ~ /config/ ? "conf" : $2 ~ /roles/ ? "role" : $2 ~ /PLAYBOOK/ ? "book" : "agents" }
			{ n[k] += length($0) + 1; t += length($0) + 1 }
			END { t += soul; printf "%-16s %-10s %6s %6d %6d %6d %8d %7d %7d %7d\n", s, b, soul, n["run"], n["conf"], n["role"], n["book"], n["agents"], t, t / 4 }'
	done
	exit 0
fi
sec() { # every "## …" section of the PLAYBOOK, and of your factory/local/PLAYBOOK.md, whose heading matches the regex
	python3 -I "$F/bin/local.py" playbook "$1"
}
heads='^## Stages'; agents=1; skip=""
if [ -f "$F/brief.tsv" ]; then
	while IFS=$'\t' read -r glob re ag sk; do
		case "$glob" in '' | '#'*) continue ;; esac
		# shellcheck disable=SC2254
		case "$st" in $glob) heads="$re"; agents="${ag:-1}"; skip="${sk:-}"; break ;; esac
	done <"$F/brief.tsv"
fi
skip="${skip:-${FACTORY_BRIEF_AGENTS_SKIP:-}}"
agents_md() { # AGENTS.md without the skipped sections, then the headings left out so the run can read one when needed
	if [ -z "$skip" ]; then cat "$R/AGENTS.md"; return; fi
	awk -v re="$skip" '/^## /{p = ($0 !~ re)} p' "$R/AGENTS.md"
	echo; echo "(Left out of AGENTS.md for this station, read the section there only if the job needs it:"
	grep -E "$skip" "$R/AGENTS.md" | sed 's/^## /  /' || true # none of them in this project's AGENTS.md
	echo ")"
}
config_sh() { # config.sh values without the comments; the Improver proposes changes to them, so it gets them whole
	if [ "$st" = improver ]; then cat "$1"; return; fi
	grep -v '^#' "$1" | grep -v '^_fl_' | sed -E 's/[[:space:]]+#.*$//' | if [ "$lean" = 0 ]; then cat; else named; fi
}
core=" FACTORY_REPO FACTORY_OWNER FACTORY_BASE FACTORY_MAIN_CHECKOUT FACTORY_MAX_ROUNDS FACTORY_PROTECTED_PATHS FACTORY_CHAT_LANGUAGE FACTORY_APP "
named() { # keeps the settings the rest of the brief names; the scripts read the others themselves
	awk -v core="$core" 'NR == FNR { t = t "\n" $0; next }
		/^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=/ { k = $0; sub(/=.*/, "", k); sub(/^[[:space:]]*(export[[:space:]]+)?/, "", k)
			keep = index(core, " " k " ") || match(t, k "([^A-Z0-9_]|$)"); if (!keep) left++ }
		/^[[:space:]]*$/ { next }
		keep
		END { if (left) print "(" left " more settings the scripts read by themselves: see the file)" }' <(rules) -
}
rules() { # the station's own text
	cat "$F/RUN.md"; [ ! -f "$F/RUN-line.md" ] || cat "$F/RUN-line.md"
	python3 -I "$F/bin/local.py" text "roles/$st.md" 2>/dev/null || true
	sec "$heads"
}
# The launchers installed above: the run calls these as $S/bin/<script> (main's copy, whatever branch is checked out).
linked="$(find "$S/bin" -maxdepth 1 -type l -name '*.sh' 2>/dev/null | sed 's#.*/##' | sort | tr '\n' ' ' | sed 's/ $//' | sed 's/ /, /g' || true)"
whole() {
if [ -n "$linked" ]; then echo "STATE=$S (call $linked as $S/bin/<script>)"; else echo "STATE=$S"; fi; echo
echo "===== factory/RUN.md"; cat "$F/RUN.md"
[ -f "$F/RUN-line.md" ] && { echo; echo "===== factory/RUN-line.md"; cat "$F/RUN-line.md"; }
echo; echo "===== factory/config.sh"; config_sh "$F/config.sh"
[ -f "$F/local/config.sh" ] && { echo; echo "===== factory/local/config.sh (this project's values: they win)"; config_sh "$F/local/config.sh"; }
if [ -f "$F/roles/$st.md" ] || [ -f "$F/local/roles/$st.md" ]; then echo; echo "===== factory/roles/$st.md"; python3 -I "$F/bin/local.py" text "roles/$st.md"; fi
echo; echo "===== factory/PLAYBOOK.md (only the sections of station $st)"; sec "$heads"
if [ "$agents" = 1 ] && [ -f "$R/AGENTS.md" ]; then echo; echo "===== AGENTS.md"; agents_md
elif [ "$agents" = 1 ]; then echo; echo "(No AGENTS.md at the repo root.)"
else echo; echo "(This station does not change code, so AGENTS.md is not printed; read $R/AGENTS.md if needed.)"; fi
echo; echo "(Team rules and the other sections: factory/PLAYBOOK.md. Read more only when a section above points there.)"
}
if [ "${FACTORY_BRIEF_PRINT:-}" = whole ] || [ "$page" = 0 ]; then whole; exit 0; fi
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
whole >"$tmp/all" || true # one missing piece must not cost the run its whole brief
# Filled line by line; a new "=====" or "## " heading starts the next part when the current one is already more than three quarters full.
LC_ALL=en_US.UTF-8 awk -v max="$page" -v d="$tmp" 'BEGIN { p = 1 }
	{ l = length($0) + 1; if (n && (n + l > max || (n > max * 3 / 4 && /^(=====|## )/))) { p++; n = 0 } n += l; print >(d "/" p) }' "$tmp/all"
parts="$(ls "$tmp" | grep -c '^[0-9]')"
[ "$part" -le "$parts" ] || { echo "factory: brief.sh: $st has only $parts part(s)" >&2; exit 1; }
cat "$tmp/$part"
if [ "$parts" -gt 1 ] && [ "$part" = 1 ]; then
	echo; echo "===== PART 1 OF $parts. You have not read the rest yet. Read it now, before any other command, each part with its own call in one reply:"
	for ((i = 2; i <= parts; i++)); do echo "factory/bin/brief.sh $st $i"; done
elif [ "$parts" -gt 1 ]; then echo; echo "(part $part of $parts)"; fi
