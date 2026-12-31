#!/usr/bin/env bash
# Prints the oldest PR number at stage <stage> (filtered by size if given); exit 1 if none. The precheck for Reviewer/QA/Shipper.
# For the tick (FACTORY_TICK=1) a second line "first=<label>" names the model that goes first for this PR: FACTORY_RISK_MODEL on a risk:* PR.
. "$(dirname "$0")/lib.sh"
stage="${1:?stage}"; size="${2:-}"   # size: small | large | S | M | (empty = every PR)
# With FACTORY_RISK_MODEL set, a small PR labelled risk:* goes to the large check lane, the one that has that model.
risky='any(.labels[]; .name | startswith("risk:"))'; [ -n "${FACTORY_RISK_MODEL:-}" ] || risky=false
case "$size" in
small) f="[.[] | select(any(.labels[]; .name==\"size:small\") and ($risky | not))]" ;; # lean-flow sizes: small → the Sonnet check lane
large) f="[.[] | select(all(.labels[]; .name!=\"size:small\") or $risky)]" ;; # everything else (large, or no size label) → the Fable check lane
S) f='[.[] | select(any(.labels[]; .name=="size:S"))]' ;;
M) f='[.[] | select(all(.labels[]; .name!="size:S"))]' ;;
"") f='.' ;;
*) die "size must be small, large, S or M" ;;
esac
# QA: a PR the owner just lent the mouse to goes first, but only once it passed review (see MOUSE_READY in lib.sh).
n="" risk=""
[ "$stage" = qa ] && n="$(gh pr list -R "$FACTORY_REPO" --state open --label qa:mouse-ok --json number,labels --jq "[.[] | select($MOUSE_READY)] | $f | sort_by(.number)[0].number // empty")"
if [ "$stage" = check ]; then
	# Check only a head the gate passed (#292): a commit pushed after open-pr.sh waits until its own factory/checks is green.
	for c in $(gh pr list -R "$FACTORY_REPO" --state open --label factory:check --json number,labels,headRefOid --jq "$f | sort_by(.number)[] | \"\(.number):\(.headRefOid):\($risky)\""); do
		h="${c#*:}"; [ "$(head_status "${h%:*}")" != success ] || { n="${c%%:*}"; risk="${c##*:}"; break; }
	done
fi
[ -n "$n" ] || [ "$stage" = check ] || n="$(gh pr list -R "$FACTORY_REPO" --state open --label "factory:$stage" --json number,labels --jq "$f | sort_by(.number)[0].number // empty")"
[ -n "$n" ] || exit 1
echo "$n"
[ -z "${FACTORY_TICK:-}" ] || [ "$risk" != true ] || echo "first=$FACTORY_RISK_MODEL"
