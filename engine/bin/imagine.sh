#!/usr/bin/env bash
# Makes one image for an issue's design: a character, an illustration, a mood. Never a screen of the app: that is a design artboard.
#   imagine.sh <issue> "<what the image shows, style, size or shape>"      prints IMAGE=<file> (in $STATE/design/<issue>/)
# Uses the image tool this Mac has: FACTORY_IMAGE_CMD when set (the description on stdin, the file to write as its last argument),
# else Codex with $imagegen, on the owner's own Codex sign-in. At most FACTORY_IMAGES per issue (0 = off).
# Exit 3: no image tool here, or it is out of limit; exit 4: this issue has its images; exit 1: the tool failed. The design goes on
# without the image in all three.
# Test: factory/tests/imagine-test.sh
. "$(dirname "$0")/lib.sh"
trap - ERR # every failing step is answered below
set +e
n="${1:-}" what="${2:-}"; [[ "$n" =~ ^[0-9]+$ ]] && [ -n "$what" ] || die "usage: imagine.sh <issue> \"<what the image shows>\""
most="${FACTORY_IMAGES:-3}"; [[ "$most" =~ ^[0-9]+$ ]] || die "FACTORY_IMAGES is a whole number: '$most'"
without() { echo "imagine: $2. Go on without an image." >&2; exit "$1"; }
[ "$most" -gt 0 ] || without 3 "images are off (FACTORY_IMAGES=0)"
d="$STATE_DIR/design/$n"; mkdir -p "$d" || die "cannot write $d"
# mkdir takes the number, so two calls at once cannot make one image too many.
i=1; while [ "$i" -le "$most" ] && ! mkdir "$d/.image-$i" 2>/dev/null; do i=$((i + 1)); done
[ "$i" -le "$most" ] || without 4 "issue #$n already has its $most images in $d (FACTORY_IMAGES)"
tmp="$(mktemp -d)"; done_=""
trap '[ -n "$done_" ] || rmdir "$d/.image-$i" 2>/dev/null; rm -rf "$tmp"' EXIT # a failed try does not count
limit() { perl -e 'alarm shift; exec @ARGV or exit 127' "${FACTORY_IMAGE_SECONDS:-300}" "$@"; }
if [ -n "${FACTORY_IMAGE_CMD:-}" ]; then
	# shellcheck disable=SC2086 # a command with its arguments
	printf '%s\n' "$what" | limit $FACTORY_IMAGE_CMD "$tmp/out.png" >"$tmp/log" 2>&1
	made="$tmp/out.png"
else
	PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
	command -v codex >/dev/null || without 3 "no image tool on this Mac (Codex, or your own in FACTORY_IMAGE_CMD)"
	why="$("$(dirname "$0")/codex-limited.sh" 2>&1)" && without 3 "$why"
	printf 'Use $imagegen to make exactly one image with the built-in tool, then stop. Do not read, copy or edit files. The image:\n%s\n' "$what" |
		limit codex exec --json --skip-git-repo-check -s read-only -C "$tmp" - >"$tmp/log" 2>&1
	t="$(sed -n 's/.*"thread_id":"\([A-Za-z0-9-]*\)".*/\1/p' "$tmp/log" | head -1)"
	made=""; [ -z "$t" ] || made="$(ls -t "${CODEX_HOME:-$HOME/.codex}/generated_images/$t"/*.png 2>/dev/null | head -1)"
fi
[ -n "$made" ] && [ -s "$made" ] || { tail -3 "$tmp/log" | cut -c1-300 >&2; without 1 "the image tool made no image"; }
cp "$made" "$d/image-$i.png" || die "cannot write $d/image-$i.png"
done_=1; echo "IMAGE=$d/image-$i.png ($i of $most for #$n)"
