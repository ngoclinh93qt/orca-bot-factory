#!/usr/bin/env bash
# One search over the code, the decisions, the issues and PRs, and the artifacts: at most 5 results each, one line per result.
#   find.sh [--issue <n>] <word> [<word>...]     several words: files and issues that hold all of them, in any order
# Code: tracked files only, without lockfiles, generated files, build and vendored folders; lines that define the word come first.
# Decisions: "Decided" lines and the ADR and decision notes. --issue <n> also keeps the results in $STATE/plans/<n>.md under
# "## Found", so the next run on that issue (issue.sh prints the file) and the checker need not search again.
# Test: factory/tests/find-test.sh
. "$(dirname "$0")/lib.sh"
trap - ERR # no match is a normal answer here
set +e
issue=""; [ "${1:-}" != --issue ] || { issue="${2:-}"; [[ "$issue" =~ ^[0-9]+$ ]] || die "--issue takes a number: '$issue'"; shift 2; }
[ $# -gt 0 ] && [ -n "$1" ] || die "usage: find.sh [--issue <n>] <word> [<word>...]"
most=5; word="$1"
skip=(':!*.lock' ':!*-lock.*' ':!*.lockb' ':!go.sum' ':!*.min.*' ':!*.map' ':!*.svg' ':!*.snap' ':!*.pbxproj' ':!*.generated.*' ':!*_generated.*' ':!*.pb.*'
	':(exclude,glob)**/node_modules/**' ':(exclude,glob)**/vendor/**' ':(exclude,glob)**/dist/**' ':(exclude,glob)**/build/**' ':(exclude,glob)**/target/**' ':(exclude,glob)**/generated/**' ':!factory/**')
notes=(':(icase,glob)**/adr/**' ':(icase,glob)**/adrs/**' ':(icase,glob)**/decisions/**' ':(icase)*decision*.md' ':(icase)*GOALS.md' ':(icase)CHANGELOG.md')
pat=(); for w in "$@"; do pat+=(${pat[@]+--or} -e "$w"); done
g() { git -C "$REPO_ROOT" grep -I -i -F "$@" 2>/dev/null; }
one() { tr -d '\r' | sed -E 's/^([^:]+):([0-9]+):[[:space:]]*/\1:\2  /' | cut -c1-180; }
# The first lines of the files that hold every word: definitions before uses, two lines per file at most.
hits() { # pathspec...
	local files=() f; while IFS= read -r -d '' f; do files+=(":(literal)$f"); done < <(g -l -z --all-match "${pat[@]}" -- "$@")
	[ ${#files[@]} -gt 0 ] || return 0
	g -n "${pat[@]}" -- "${files[@]:0:400}" | awk -v w="$word" 'BEGIN { w = tolower(w) } { l = $0; sub(/^[^:]*:[0-9]+:/, "", l); def = 0
		if (match(l, /(^|[^A-Za-z_])(func|fn|def|class|struct|enum|trait|interface|type|protocol|const|let|var|function|TABLE)[ \t]+[A-Za-z_][A-Za-z0-9_]*/))
			def = index(tolower(substr(l, RSTART, RLENGTH)), w)
		note = l ~ /^[ \t]*(\/\/|#|\*|--|import |use |from )/
		print (def ? 0 : note ? 2 : 1) "\t" $0 }' | LC_ALL=C sort -s -k1,1n | cut -f2- | awk -F: '++n[$1] <= 2' | head -$((most + 1))
}
out=""
part() { # title lines
	local n; [ -n "$2" ] || { out="$out$1: nothing"$'\n'; return; }
	n="$(wc -l <<<"$2")"; out="$out$1:"$'\n'"$(head -$most <<<"$2" | sed 's/^/  /')"$'\n'; [ "$n" -le $most ] || out="$out  (more: add a word)"$'\n'
}
part "Code" "$(hits . "${skip[@]}" ':(exclude,icase)*.md' | one)"
part "Decisions and docs" "$({ hits "${notes[@]}"; g -n --all-match -e "$1" --and -e "Decided" -- '*.md' ':!factory/**'; } | awk '!s[$0]++' | head -$((most + 1)) | one)"
if list="$(gh api -X GET search/issues -f q="repo:$FACTORY_REPO $*" -f per_page=$((most + 1)) --jq '.items[] | "#\(.number) \(if .pull_request then "PR " else "" end)\(.state)  \(.title)"' 2>/dev/null)"; then
	part "Issues and PRs" "$(cut -c1-180 <<<"$list")"
else out="${out}Issues and PRs: could not read GitHub"$'\n'; fi
idx="$STATE_DIR/artifacts/index.jsonl"
part "Artifacts" "$([ ! -f "$idx" ] || jq -Rrn --arg d "$STATE_DIR/artifacts/" --args '[$ARGS.positional[] | ascii_downcase] as $w
	| [inputs | fromjson? | objects] | ([.[] | select(.op != "add") | .id]) as $gone | reverse | .[] | select(.op == "add" and (.id | IN($gone[]) | not))
	| ([.title, .path, .note, .url] | map(strings) | join(" ") | ascii_downcase) as $t | select(all($w[]; . as $x | $t | contains($x)))
	| "\(.title // "?")\(if .issue then " (#\(.issue))" elif .pr then " (PR #\(.pr))" else "" end)  \(if .path then $d + .path else .url // "" end)"' "$@" <"$idx" | head -$((most + 1)) | cut -c1-300)"
printf '%s' "$out"
if [ -n "$issue" ]; then
	p="$STATE_DIR/plans/$issue.md"; mkdir -p "$STATE_DIR/plans"
	[ -f "$p" ] || echo "# #$issue" >"$p"
	grep -qx '## Found' "$p" || printf '\n## Found\n' >>"$p"
	# A search made before is replaced by its new results.
	awk -v h="### $*" '$0 == h { skip = 1; next } /^##/ { skip = 0 } !skip' "$p" >"$p.$$" && printf '### %s\n%s' "$*" "$out" >>"$p.$$" && mv "$p.$$" "$p"
	echo "Kept in $p"
fi
exit 0
