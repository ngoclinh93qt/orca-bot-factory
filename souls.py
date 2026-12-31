#!/usr/bin/env python3
"""The bots' SOUL.md and Claude settings, which live in ~/.orca/bots/ and belong to an update like the files in factory/.

A SOUL.md is the factory's when it is one that any release shipped (released/files.sha256) or the last one written here; then it is
replaced. Any other was edited, or was never the factory's, and is kept. Your own lines for a bot go in factory/local/souls/<folder>.md:
they are added after the factory's. Nothing else in a bot's folder is written, and no bot is created or removed.

  souls.py --src <plugin> --factory <dir> [--bot <name or folder> ...] <command>
    plan             "<word> TAB <bot> TAB <file> TAB <detail>": update, edited (kept), same, missing (not in Orca)
    apply <backup>   saves both files and bot.json of every bot in <backup>/souls, then writes the ones that are the factory's
    reset <backup>   the same, but edited ones are replaced too (only for --bot, or every bot)
    restore <backup> puts back what apply or reset wrote, but for a file that was changed since
"""
import argparse
import hashlib
import json
import os
import sys

FILES = ("SOUL.md", os.path.join(".claude", "settings.json"))


def raw(p):
    try:
        with open(p, "rb") as f:
            return f.read()
    except OSError:
        return None


def put(p, data):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p + ".tmp~", "wb") as f:
        f.write(data)
    os.replace(p + ".tmp~", p)


sha = lambda b: hashlib.sha256(b).hexdigest()


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--src", required=True)
    p.add_argument("--factory", required=True)
    p.add_argument("--bot", action="append", default=[])
    p.add_argument("cmd", choices=["plan", "apply", "reset", "restore"])
    p.add_argument("backup", nargs="?")
    a = p.parse_args()
    home = os.environ.get("BOT_FACTORY_HOME") or os.path.expanduser("~")
    memo = os.path.join(home, ".orca", "state", "bot-factory", "souls.json")
    try:
        wrote = json.loads(raw(memo) or b"{}")
    except ValueError:
        wrote = {}

    def remember():
        put(memo, (json.dumps(wrote, indent=1, sort_keys=True) + "\n").encode())

    if a.cmd == "restore":
        try:
            log = json.loads(raw(os.path.join(a.backup, "souls", "written.json")) or b"{}")
        except ValueError:
            log = {}
        for path, w in log.items():
            if sha(raw(path) or b"") != w["wrote"]:
                print(f"stays\t{w['bot']}\t{w['file']}\tit was changed since, so it is left as it is now")
                continue
            old = raw(os.path.join(a.backup, "souls", w["folder"], w["file"]))
            if old is None:
                os.unlink(path)
            else:
                put(path, old)
            if w["before"]:
                wrote[path] = w["before"]
            else:
                wrote.pop(path, None)
            print(f"back\t{w['bot']}\t{w['file']}\t")
        remember()
        return

    released = {}
    for l in (raw(os.path.join(a.src, "released", "files.sha256")) or b"").decode().splitlines():
        h, _, rel = l.partition(" ")
        released.setdefault(rel, set()).add(h)
    bots, root = {}, os.path.join(home, ".orca", "bots")
    for d in sorted(os.listdir(root)) if os.path.isdir(root) else []:
        try:
            bots[json.loads(raw(os.path.join(root, d, "bot.json")) or b"{}").get("name", "").lower()] = os.path.join(root, d)
        except ValueError:
            pass
    log = {}
    pick = {x.lower() for x in a.bot}
    for b in json.loads(raw(os.path.join(a.src, "bots", "team.json")))["bots"]:
        if pick and not pick & {b["name"].lower(), b["folder"].lower()}:
            continue
        at = bots.get(b["name"].lower())
        if not at:
            print(f"missing\t{b['name']}\t\tnot in Orca: create it from the Bot Factory panel")
            continue
        soul = raw(os.path.join(a.src, "bots", b["folder"], "SOUL.md")) or b""
        mine = raw(os.path.join(a.factory, "local", "souls", b["folder"] + ".md")) or b""
        if mine.strip():
            soul = soul.rstrip(b"\n") + b"\n\n" + mine.strip(b"\n") + b"\n"
        keep = os.path.join(a.backup, "souls", b["folder"]) if a.backup else None
        if keep:
            for f in (*FILES, "bot.json"):
                d = raw(os.path.join(at, f))
                if d is not None and not os.path.exists(os.path.join(keep, f)):  # a second try keeps the first copy
                    put(os.path.join(keep, f), d)
        for f, want, known in (("SOUL.md", soul, f"bots/{b['folder']}/SOUL.md"),
                               (os.path.join(".claude", "settings.json"), raw(os.path.join(a.src, "bots", "claude-settings.json")), "bots/claude-settings.json")):
            path = os.path.join(at, f)
            cur = raw(path)
            ours = cur is not None and (sha(cur) in released.get(known, ()) or sha(cur) == wrote.get(path))
            if cur == want:
                print(f"same\t{b['name']}\t{f}\t")
                continue
            if not ours and not (a.cmd == "reset" and f == "SOUL.md"):
                if cur is not None:
                    print(f"edited\t{b['name']}\t{f}\tnot the factory's text, so it is kept")
                continue
            print(f"update\t{b['name']}\t{f}\t")
            if a.cmd in ("apply", "reset"):
                log[path] = {"bot": b["name"], "folder": b["folder"], "file": f, "wrote": sha(want), "before": wrote.get(path)}
                # The log first: cut off here, restore finds a file that is not what the log says and leaves it, which is the old one.
                put(os.path.join(a.backup, "souls", "written.json"), json.dumps({**prior(a.backup), **log}, indent=1).encode())
                put(path, want)
                wrote[path] = sha(want)
                remember()


def prior(backup):
    try:
        return json.loads(raw(os.path.join(backup, "souls", "written.json")) or b"{}")
    except ValueError:
        return {}


if __name__ == "__main__":
    main()
