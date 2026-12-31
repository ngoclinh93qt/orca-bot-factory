#!/usr/bin/env bash
# How a checker reads a PR it sent back before: recheck.sh <pr> <sha>     sha: the PR's HEAD, checked out by this run
# Prints READ=<how>, why, and the command that shows that diff:
#   READ=full    the whole PR: its first check, a risk:* PR, a fix that changed more than FACTORY_RECHECK_FULL_PCT percent of the PR's
#                lines, or a commit checked last time that cannot be compared (rebased or gone)
#   READ=delta   the last findings and only what changed since that check
#   READ=findings  FACTORY_RECHECK_FULL_PCT=0: only the last findings, as before
# The findings are in `issue.sh <pr>`. Exit 2: GitHub or git could not be read; read the whole PR.
# Test: factory/tests/recheck-test.sh
. "$(dirname "$0")/lib.sh"
pr="${1:-}" sha="${2:-}"; [[ "$pr" =~ ^[0-9]+$ && "$sha" =~ ^[0-9a-f]{40}$ ]] || die "usage: recheck.sh <pr> <full sha of its HEAD>"
pct="${FACTORY_RECHECK_FULL_PCT:-30}"; [[ "$pct" =~ ^[0-9]+$ ]] || die "FACTORY_RECHECK_FULL_PCT is a whole number: '$pct'"
g() { git -C "$REPO_ROOT" "$@"; }
unread() { echo "factory: $1: read the whole PR" >&2; exit 2; }
full() { echo "READ=full"; echo "why: $1"; echo "diff: git diff origin/$FACTORY_BASE...$sha -- <path>, one file or folder at a time (--stat first)"; exit 0; }
info="$(gh pr view "$pr" -R "$FACTORY_REPO" --json labels,comments --jq '
	([.comments[].body | select(test("\\A<!-- factory:check:changes"))] | last // "" | [capture("\\A<!-- factory:check:changes sha=(?<s>[0-9a-f]{40}) -->").s] | first // "none") as $old
	| "\([.comments[].body | select(test("\\A<!-- factory:check:changes"))] | length) \($old) \([.labels[].name | select(startswith("risk:"))] | join(",") | if . == "" then "-" else . end)"')" || unread "could not read PR #$pr"
read -r rounds old risk <<<"$info"
[ "$rounds" != 0 ] || full "first check of this PR"
[ "$pct" != 0 ] || { echo "READ=findings"; echo "why: FACTORY_RECHECK_FULL_PCT=0"; echo "check each finding of the last check: fixed or not"; exit 0; }
[ "$risk" = - ] || full "the PR is labelled $risk"
[ "$old" != none ] || full "the last check did not record its commit"
g cat-file -e "$old^{commit}" 2>/dev/null || g fetch -q origin "$old" 2>/dev/null || true
g merge-base --is-ancestor "$old" "$sha" 2>/dev/null || full "the commit checked last time (${old:0:12}) is not in this branch any more"
# Only the PR's own files: main merged in since then is not the Builder's fix.
files=(); while IFS= read -r -d '' f; do files+=(":(literal)$f"); done < <({ g diff -z --name-only "origin/$FACTORY_BASE...$sha"; g diff -z --name-only "origin/$FACTORY_BASE...$old"; } | LC_ALL=C sort -zu)
[ ${#files[@]} -gt 0 ] || unread "could not list the files of PR #$pr"
lines() { g diff --numstat "$1" -- "${files[@]}" | awk '{ n += ($1 == "-" ? 50 : $1 + $2) } END { print n + 0 }'; } # a binary file counts as 50
whole="$(lines "origin/$FACTORY_BASE...$sha")"; fix="$(lines "$old..$sha")"
[ "$fix" -gt 0 ] || { echo "READ=findings"; echo "why: none of the PR's files changed since the last check (${old:0:12})"; exit 0; }
[ $((fix * 100)) -le $((whole * pct)) ] || full "the fix changed $fix lines, more than $pct% of the PR's $whole"
echo "READ=delta"; echo "why: the fix changed $fix of the PR's $whole lines since the last check (${old:0:12})"
echo "diff:"; printf 'git diff %s..%s --' "${old:0:12}" "${sha:0:12}"
g diff -z --name-only "$old..$sha" -- "${files[@]}" | while IFS= read -r -d '' f; do printf ' %q' "$f"; done; echo
