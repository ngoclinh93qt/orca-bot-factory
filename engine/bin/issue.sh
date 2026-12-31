#!/usr/bin/env bash
# What a run needs of an issue or PR, instead of the whole thread: issue.sh <n> [--all]
#   the request word for word (title, labels, body); the plan and what earlier runs found ($STATE/plans/<n>.md); what was decided
#   ("Decided" lines in the comments); the last check's findings, whole; then the comments. The first read in a worktree
#   prints the newest 10 comments, a later one only those written or edited since. Comments the scripts write (stage moves, ETA) are left out, a
#   comment over 3,000 characters is cut, and every cut says how to read the rest.
# --all, or FACTORY_ISSUE_BRIEF=0: the whole thread, nothing left out.
# Exit 2: GitHub could not be read (nothing is marked as read).
# Test: factory/tests/issue-test.sh
. "$(dirname "$0")/lib.sh"
n="${1:-}"; [[ "$n" =~ ^[0-9]+$ ]] || die "usage: issue.sh <issue or PR number> [--all]"
all=""; [ "${2:-}" != --all ] && [ "${FACTORY_ISSUE_BRIEF:-1}" != 0 ] || all=1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
gh api "repos/$FACTORY_REPO/issues/$n" >"$tmp/i" 2>"$tmp/err" && gh api --paginate "repos/$FACTORY_REPO/issues/$n/comments?per_page=100" >"$tmp/c" 2>>"$tmp/err" \
	|| { echo "factory: could not read #$n: $(access_line "$(cat "$tmp/err")")" >&2; exit 2; }
jq -r '"# \(if .pull_request then "PR" else "Issue" end) #\(.number): \(.title)\n\(.state) · \([.labels[].name] | join(", ")) · \(.milestone.title // "no milestone")\n\n\(.body // "(no description)")"' "$tmp/i"
plan="$STATE_DIR/plans/$n.md"; [ ! -s "$plan" ] || { echo; echo "===== Plan and findings of earlier runs ($plan)"; cat "$plan"; }
# What this worktree has read: the newest change time and the ids at that time.
seen="$STATE_DIR/seen/$(basename "$REPO_ROOT")-$n"; since=""
[ -n "$all" ] || [ ! -f "$seen" ] || since="$(cat "$seen")"
jq -rs --arg all "$all" --arg since "$since" --arg n "$n" '
	def by_script: test("\\A(<!-- factory:(?!check:|review:|qa:)|↩️ Back to|→ \\*\\*(approved|parked|needs-human)|\\*{0,2}(ETA|Factory ETA))");
	def cut: if ($all == "") and length > 3000 then .[0:3000] + "\n[cut: \(length - 3000) more characters, whole with issue.sh \($n) --all]" else . end;
	def show: "\n--- \(.user.login), \(.created_at)\n" + (.body | cut);
	add // [] | sort_by(.created_at) as $c
	| ([$c[] | select(.body | test("\\A<!-- factory:(check|review|qa):changes"))] | last) as $check
	| [$c[] | select($all != "" or (.body | by_script | not))] as $talk
	| [$talk[] | select($all != "" or .id != ($check.id // 0))] as $rest
	| [$rest[] | select(.updated_at > $since)] as $new
	| (if $all == "" and $since == "" then $new[-10:] else $new end) as $shown
	| ([$rest[] | select(IN($shown[]) | not) | .created_at as $t | .body | split("\n")[] | select(test("^[\\s>*_-]*Decided\\b")) | "- \($t[0:10]) \(.[0:400])"]) as $decided
	| (if ($decided | length) > 0 then "\n===== Decided earlier\n" + ($decided | join("\n")) else empty end),
	  (if $check and $all == "" and ($check.updated_at > $since) then "\n===== Last check that sent it back, whole\n" + $check.body else empty end),
	  (if ($shown | length) > 0 then "\n===== \(if $since == "" then "Comments" else "New comments since you last read #\($n)" end)" else "\n(No \(if $since == "" then "" else "new " end)comments.)" end),
	  ($shown[] | show),
	  (($rest | length) - ($shown | length) | if . > 0 then "\n(\(.) other comments not shown\(if $since == "" then "" else ", read before" end): issue.sh \($n) --all)" else empty end)' "$tmp/c"
mkdir -p "${seen%/*}"; find "${seen%/*}" -type f -mtime +7 -delete 2>/dev/null || true
last="$(jq -rs 'add // [] | [.[].updated_at] | max // empty' "$tmp/c")"
[ -z "$last" ] || echo "$last" >"$seen"
