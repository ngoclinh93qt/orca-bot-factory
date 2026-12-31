#!/usr/bin/env bash
# Tests imagine.sh with a fake Codex: no model, no network. bash factory/tests/imagine-test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
git init -q -b main "$T/repo" && cp -R "$src" "$T/repo/factory" && cd "$T/repo" || exit 1
export HOME="$T/home" CODEX_HOME="$T/codex" PATH="$T/bin:/usr/bin:/bin:$(dirname "$(command -v jq)"):$(dirname "$(command -v python3)")" S="$T/repo/.git/factory"; mkdir -p "$HOME/.codex" "$T/bin"; fails=0
unset FACTORY_IMAGES FACTORY_IMAGE_CMD
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi; }
has() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$2' in '$3'"; fails=$((fails + 1)) ;; esac; }
cat >"$T/bin/codex" <<'F'
#!/bin/sh
cat >"$CODEX_HOME.ask"; echo "$*" >"$CODEX_HOME.args"
[ -z "${NO_IMAGE:-}" ] || { echo '{"type":"error","message":"the tool said no"}'; exit 0; }
mkdir -p "$CODEX_HOME/generated_images/th-1"; echo png >"$CODEX_HOME/generated_images/th-1/a.png"; echo '{"type":"thread.started","thread_id":"th-1"}'
F
chmod +x "$T/bin/codex"
I() { factory/bin/imagine.sh "$@" 2>&1; }
out="$(NO_IMAGE=1 I 7 'a cloud')"; check "the tool makes nothing: exit 1" 1 "$?"; has "...it says why" "the tool said no" "$out"; has "...and to go on" "Go on without an image" "$out"
out="$(I 7 'a "grey" cloud; $(touch x)')"; check "an image" "IMAGE=$S/design/7/image-1.png (1 of 3 for #7)" "$out"; check "...is in the folder" png "$(cat "$S/design/7/image-1.png")"
has "the words reach Codex as they are" 'a "grey" cloud; $(touch x)' "$(cat "$T/codex.ask")"; has "...which can write nothing" "-s read-only" "$(cat "$T/codex.args")"
I 7 b >/dev/null & I 7 c >/dev/null & I 7 d >/dev/null & wait
check "three at once after the first: three in all" 3 "$(ls "$S/design/7"/*.png | wc -l | tr -d ' ')"
out="$(I 7 e)"; check "the fourth: exit 4" 4 "$?"; has "...it says so" "already has its 3 images" "$out"
I 8 a >/dev/null; check "another issue has its own" 0 "$?"
FACTORY_IMAGES=0 I 9 a >/dev/null; check "off: exit 3" 3 "$?"
printf '#!/bin/sh\nread -r w; echo "$1 $w" >"$2"\n' >"$T/bin/mine"; chmod +x "$T/bin/mine"
FACTORY_IMAGE_CMD="mine --png" I 10 'a cat' >/dev/null; check "my own command" "--png a cat" "$(cat "$S/design/10/image-1.png")"
rm "$T/bin/codex"; if PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" command -v codex >/dev/null; then echo "ok   (a real Codex is here: 'no tool' not tested)"
else out="$(I 11 a)"; check "no tool: exit 3" 3 "$?"; has "...it says so" "no image tool on this Mac" "$out"; fi
I x a >/dev/null; check "a bad issue number" 1 "$?"
[ "$fails" -eq 0 ] && echo PASS || { echo "$fails failed"; exit 1; }
