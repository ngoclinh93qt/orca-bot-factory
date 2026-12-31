#!/usr/bin/env bash
# Records what every release shipped, so an update can tell a file you edited from one an older version wrote.
#   released/record.sh          rewrites released/files.sha256 and released/<line>/ from the version tags, plus the souls in bots/ now
#   released/record.sh --check  exit 1 when something is missing (test.sh runs it); needs the tags, so it passes in a copy without them
# files.sha256: "<sha256> <line>/<path in factory/>", and "<sha256> bots/<folder>/<file>". released/<line>/<file>.<version>: the text of
# each different config.sh and stations.tsv, needed to tell which settings and cells were edited.
set -euo pipefail
cd "$(dirname "$0")/.."
tags="$(git tag -l 'v[0-9]*' 2>/dev/null | sort -t. -k1.2,1n -k2,2n -k3,3n)"
[ -n "$tags" ] || { echo "no version tags here, nothing to record"; exit 0; }
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
# shasum over a whole tree at once: one process per file would take minutes.
tree() { # dir with a checkout of one version
	python3 -I - "$1" <<'PY'
import hashlib, os, sys
root = sys.argv[1]
def files(d):
    for b, _, fs in os.walk(os.path.join(root, d)):
        for f in fs:
            p = os.path.join(b, f)
            yield os.path.relpath(p, os.path.join(root, d)), p
def put(name, p): print(hashlib.sha256(open(p, "rb").read()).hexdigest(), name)
lines = [d for d in sorted(os.listdir(os.path.join(root, "lines"))) if os.path.isdir(os.path.join(root, "lines", d))] if os.path.isdir(os.path.join(root, "lines")) else []
for line in lines:
    for d in ("bin", "tests", "spec"):
        for rel, p in files(os.path.join("engine", d)): put(f"{line}/{d}/{rel}", p)
    if os.path.exists(os.path.join(root, "engine/RUN.md")): put(f"{line}/RUN.md", os.path.join(root, "engine/RUN.md"))
    for rel, p in files(os.path.join("lines", line)): put(f"{line}/{rel}", p)
for rel, p in files("bots"):
    if rel.endswith("/SOUL.md") or rel == "claude-settings.json": put(f"bots/{rel}", p)
PY
}
for t in $tags; do
	d="$out/$t"; mkdir "$d"; git archive -o "$out/a.tar" "$t"; tar -x -f "$out/a.tar" -C "$d" # not a pipe: it fails when tar stops reading first
	tree "$d" >>"$out/files"
	for l in "$d"/lines/*/; do
		l="$(basename "$l")"; mkdir -p "$out/text/$l"
		for f in config.sh stations.tsv; do
			[ -f "$d/lines/$l/$f" ] || continue
			same=""; for o in "$out/text/$l/$f".*; do [ ! -f "$o" ] || ! cmp -s "$o" "$d/lines/$l/$f" || same=1; done
			[ -n "$same" ] || cp "$d/lines/$l/$f" "$out/text/$l/$f.${t#v}"
		done
	done
done
mkdir "$out/now"; cp -R bots "$out/now/bots"; tree "$out/now" >>"$out/files"
sort -u -k2 -k1,1 "$out/files" >"$out/files.sorted"
if [ "${1:-}" = --check ]; then
	missing="$(comm -23 <(sort "$out/files.sorted") <(sort released/files.sha256))"
	[ -z "$missing" ] || { echo "released/files.sha256 misses $(wc -l <<<"$missing" | tr -d ' ') files (run released/record.sh):"; head -5 <<<"$missing"; exit 1; }
	for f in "$out"/text/*/*; do cmp -s "$f" "released/${f#"$out"/text/}" || { echo "released/${f#"$out"/text/} is missing (run released/record.sh)"; exit 1; }; done
	exit 0
fi
{ echo "# What each release shipped (released/record.sh). An update replaces a file that is still one of these and keeps an edited one."; cat "$out/files.sorted"; } >released/files.sha256
for l in "$out"/text/*/; do l="$(basename "$l")"; rm -rf "released/$l"; mkdir -p "released/$l"; cp "$out/text/$l"/* "released/$l/"; done
echo "recorded $(grep -vc '^#' released/files.sha256) files from $(wc -w <<<"$tags" | tr -d ' ') versions"
