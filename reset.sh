#!/usr/bin/env bash
# Puts what you changed back to the factory's defaults, item by item, and can take that back.
#   reset.sh --list <path>                     what you changed, as items
#   reset.sh [--check] <item>... <path>        --check shows it and changes nothing
#   reset.sh [--check] --all <path>            every item but the hooks: without your run-app.sh the factory cannot try your app
#   reset.sh --undo <path>                     takes the last reset back; what you changed since stays
# Items: config, config:FACTORY_X, stations, stations:<key>, playbook, role:<station>, bot:<name> (its soul, your lines for it and your
# changes to its stations), soul:<name>, hook:run-app, kept:<path>.
# It only removes your part in factory/local/ and rewrites a bot's SOUL.md. It never touches the repository's name, owner, branch and
# folder, the time zone, the language, the board and liaison issue, nor issues, chats, decisions, bot memory or keys.
# Like update.sh it works on origin/<base>, in one commit, never forced; the souls are backed up first.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
. "$here/update-lib.sh"
mode=reset check="" all="" args=("$@") items=() path=""
while [ $# -gt 0 ]; do case "$1" in
	--list) mode=list ;; --check) check=1 ;; --all) all=1 ;; --undo) mode=undo ;;
	-h | --help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	-*) echo "reset.sh: unknown option $1" >&2; exit 2 ;;
	*) [ $# = 1 ] && path="$1" || items+=("$1") ;; esac; shift; done
[ -n "$path" ] && { [ "$mode" != reset ] || [ -n "$all" ] || [ ${#items[@]} -gt 0 ]; } || { echo "usage: reset.sh [--check] <item>...|--all <path>, --list <path> or --undo <path>" >&2; exit 2; }
open_repo "$path"
[ "$mode" = list ] || [ -n "$check" ] || one_at_a_time ${args[@]+"${args[@]}"}
fetch
g cat-file -e "$from:factory/bin/local.py" 2>/dev/null || die "the factory on origin/$base is older than factory/local/; update it first"

if [ "$mode" = undo ]; then
	d="$(latest reset)" || die "there is no reset to take back"
	fresh_wt; c="$(field commit-made "$(cat "$d/info")")"; rc=0
	[ -n "$c" ] || c="$(g log --first-parent --format=%H --fixed-strings --grep "Reset-Id: $(basename "$d")" "$from" | tail -1)" # it came through a pull request
	if [ -n "$c" ]; then
		out="$(python3 -I "$here/back.py" "$wt" "$c")"
		show "Changed by you since the reset:" stays "$out"; show "Merged with your change:" merged "$out"
		can_run || die "$why; nothing changed"
		publish "Take back: $(field what "$(cat "$d/info")")" "bot-factory/undo-$(basename "$d")" || rc=$?
		[ "$rc" != 9 ] || die "origin/$base moved; try again. Nothing changed"
	fi
	show "Bots:" back "$(souls restore "$d" | awk -F'\t' '{print $1 "\t" $2 " " $3}')" ""
	if [ -d "$d/live" ] && [ ! -d "$STATE/live" ]; then cp -R "$d/live" "$STATE/live"; fi
	touch "$d/taken-back"; [ "$rc" = 0 ] || exit "$rc"; checkout; echo "The reset is taken back."; exit 0
fi

if [ -n "$check" ] || [ "$mode" = list ]; then unpack "$from" "$tmp/see"; wt="$tmp/see"; else fresh_wt; fi
if [ "$mode" = list ]; then
	python3 -I "$wt/factory/bin/local.py" list
	souls plan | awk -F'\t' '$1 == "edited" && $3 == "SOUL.md" { print "soul:" tolower($2) "\tedited in Orca" }'; exit 0
fi

# Edits the worktree's factory/local/; prints "<item> TAB <what goes>" and, for bots, "@soul TAB <folder>".
python3 -I - "$here" "$wt/factory" "${all:-0}" ${items[@]+"${items[@]}"} >"$tmp/out" <<'PY' || exit 1
import importlib.util, json, os, re, shutil, sys
sys.dont_write_bytecode = True
here, F, every, asked = sys.argv[1], sys.argv[2], sys.argv[3] == "1", sys.argv[4:]
spec = importlib.util.spec_from_file_location("factory_local", os.path.join(here, "engine/bin/local.py"))
L = importlib.util.module_from_spec(spec); spec.loader.exec_module(L)
KEEP = {"FACTORY_REPO", "FACTORY_OWNER", "FACTORY_BASE", "FACTORY_MAIN_CHECKOUT", "FACTORY_TZ", "FACTORY_CHAT_LANGUAGE", "FACTORY_PROJECT_TITLE", "FACTORY_LIAISON_ISSUE"}
D = os.path.join(F, "local")
bots = json.load(open(os.path.join(here, "bots/team.json"), encoding="utf-8"))["bots"]
def bot(name):
    b = next((b for b in bots if name.lower() in (b["name"].lower(), b["folder"].lower())), None)
    if not b: sys.exit(f"no factory bot named {name}")
    return b
def drop(rel):
    p = os.path.join(D, rel)
    if not os.path.isfile(p): return False
    os.unlink(p); d = os.path.dirname(p)
    while d != F and not os.listdir(d): os.rmdir(d); d = os.path.dirname(d)
    return True
def write(rel, text):
    if [l for l in text.splitlines() if l.strip() and not l.startswith("#")]: open(os.path.join(D, rel), "w", encoding="utf-8").write(text)
    else: drop(rel)
def config(name=None):
    t = L.read(os.path.join(D, "config.sh"))
    if t is None: return
    if name in KEEP: sys.exit(f"{name} says which project this is, so it is never reset; edit factory/local/config.sh")
    out, code = [], False
    for l in t.splitlines():
        v = L.config_vars(l); k = next(iter(v), None) or (re.match(r"unset (\w+)$", l) or [None, None])[1]
        if k and k not in KEEP and name in (None, k): print(f"config:{k}\t{v.get(k, 'removed')}"); continue
        if not k and l.strip() and not l.startswith("#"):
            if name: code = True
            else: print(f"config\t{l.strip()}"); continue
        out.append(l)
    if code and not any(name == k for k in L.config_vars(t)): sys.exit(f"factory/local/config.sh has code; reset {name} there by hand, or reset config whole")
    write("config.sh", "\n".join(out) + "\n")
def stations(want=lambda k, o: True):
    t = L.read(os.path.join(D, "stations.tsv"))
    if t is None: return
    out, o = [], L.overrides(t)
    for l in t.splitlines():
        k = l.split("\t")[0]
        if l.strip() and not l.startswith("#") and want(k, o[k]): print(f"stations:{k}\t" + l[len(k) + 1:].replace("\t", " ")); continue
        out.append(l)
    write("stations.tsv", "\n".join(out) + "\n")
def kept(rel):
    d = os.path.join(F, ".default", rel)
    if rel == "stations.tsv" or not os.path.exists(d):  # the station table's .default/ is what the owner started from
        d = next((p for p in (os.path.join(here, "lines/dev", rel), os.path.join(here, "engine", rel)) if os.path.exists(p)), d)
    if not drop("kept/" + rel): return
    print(f"kept:{rel}\tthe default is used again")
    if os.path.exists(d):
        shutil.copy2(d, os.path.join(F, rel))
        if d.startswith(os.path.join(F, ".default")):
            os.unlink(d); d = os.path.dirname(d)
            while d != F and not os.listdir(d): os.rmdir(d); d = os.path.dirname(d)
        elif rel == "stations.tsv": os.makedirs(os.path.join(F, ".default"), exist_ok=True); shutil.copy2(d, os.path.join(F, ".default", rel))
        import hashlib
        rec = os.path.join(F, ".factory-files"); h = hashlib.sha256(open(os.path.join(F, rel), "rb").read()).hexdigest()
        ls = [l for l in open(rec, encoding="utf-8").read().splitlines() if l.partition(" ")[2] != rel] + [f"{h} {rel}"]
        open(rec, "w", encoding="utf-8").write("\n".join(sorted(ls, key=lambda l: l.partition(" ")[2])) + "\n")
def soul(b):
    if drop(f"souls/{b['folder']}.md"): print(f"soul:{b['folder']}\tyour lines for {b['name']}")
    print(f"@soul\t{b['folder']}")
def files(top): return [os.path.relpath(os.path.join(b, f), os.path.join(D, top)) for b, _, fs in os.walk(os.path.join(D, top)) for f in fs]
def one(item):
    kind, _, name = item.partition(":")
    if kind == "config": config(name or None)
    elif kind == "stations": stations((lambda k, o: k == name) if name else (lambda k, o: True))
    elif item == "playbook":
        if drop("PLAYBOOK.md"): print("playbook\tthe text you added")
    elif kind == "role" and name:
        if drop(f"roles/{name}.md"): print(f"{item}\tthe text you added")
    elif kind == "soul" and name: soul(bot(name))
    elif kind == "bot" and name:
        b = bot(name); default = dict(L.rows(L.read(os.path.join(F, "stations.tsv")))); n = b["name"].lower()
        stations(lambda k, o: (o != "off" and o.get("bot", "").lower() == n) or (k in default and default[k]["bot"].lower() == n)); soul(b)
    elif kind == "hook" and name:
        if drop(f"hooks/{name}.sh"): print(f"{item}\tthe example in factory/bin is used again")
    elif kind == "kept" and name: kept(name)
    else: sys.exit(f"no item '{item}' (config, stations, playbook, role:, bot:, soul:, hook:, kept:)")
if every:
    config(); stations(); one("playbook")
    for f in files("roles"): one("role:" + os.path.splitext(f)[0])
    for f in files("kept"): kept(f)
    for b in bots: soul(b)
for i in asked: one(i)
PY
out="$(cat "$tmp/out")"
picked="$(sed -n 's/^@soul	/--bot /p' <<<"$out" | tr '\n' ' ')"
gone="$(grep -v '^@soul	' <<<"$out" | grep . || true)"
s=""; [ -z "$picked" ] || s="$(souls $picked plan | awk -F'\t' '($1 == "edited" || $1 == "update") && $3 == "SOUL.md" { print $2 }')"
[ -n "$gone$s" ] || { echo "Nothing to reset: these are the defaults already."; exit 0; }
[ -z "$gone" ] || { echo "Back to the default:"; awk -F'\t' '{ print "  " $1 ": " $2 }' <<<"$gone"; }
[ -z "$s" ] || { echo "Bots that get the factory soul:"; sed 's/^/  /' <<<"$s"; }
[ -z "$check" ] || exit 0
can_run || die "$why; nothing changed"

what="Reset ${all:+everything}${items[*]+${items[*]}} to the defaults"
backup reset "$version" "$version"; echo "what $what" >>"$bk/info"
rc=0; publish "$what

Reset-Id: $(basename "$bk")" "bot-factory/reset-$(basename "$bk")" || rc=$?
[ "$rc" != 9 ] || { rm -rf "$bk"; die "origin/$base moved; try again. Nothing changed"; }
[ -z "$pushed" ] || echo "commit-made $pushed" >>"$bk/info"
stop_at pushed
[ -z "$picked" ] || souls $picked reset "$bk" >/dev/null
# A table saved in the Team panel and not on main yet would bring the old stations back.
! grep -q '^stations:' <<<"$gone" || rm -rf "$STATE/live"
[ "$rc" = 0 ] || exit "$rc"
checkout
echo "Done. To take it back: reset.sh --undo $repo"
