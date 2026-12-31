#!/usr/bin/env python3
"""The line's shared book, $STATE/ledger.db (SQLite), and the rules that read it. pack.sh, unstick.sh, milestone.sh and lib-line.sh call it;
bots call those, not this file. Nothing here calls GitHub or a model.

approvals  what was approved, by whose words and when. kind: pack (a milestone, ref = its title, one row per version), small (a small fix
           Monica approved), before (an issue that had design:ok before packs were switched on), switch (that moment), final (the last
           check of a whole milestone, ref = its number)
blocks     why a task waits: one open row per task and kind, who clears it, and for stuck work the cause and what was changed

  milestones.py <db> filter                       issues JSON on stdin: the same without the design:ok labels that no pack covers
  milestones.py <db> queue <lane> <goal order> <pack|issue>    issues JSON on stdin: what the lane may take, one TSV line each
  milestones.py spill <file with queue lines>     open PRs JSON on stdin: the spill issues that touch none of their files
  milestones.py <db> approval|approvals|block|unblock|fix|stuck|causes ...    see the functions
"""
import json
import os
import re
import sqlite3
import sys
from datetime import datetime, timedelta, timezone

SCHEMA = """
create table if not exists approvals (id integer primary key, kind text not null, ref text not null, version integer not null default 1,
  state text not null, at text not null, body text not null default '', said text not null default '', told text not null default '');
create table if not exists blocks (id integer primary key, ref text not null, kind text not null, reason text not null, who text not null,
  since text not null, cleared text not null default '', cause text not null default '', changed text not null default '',
  fixed text not null default '', tokens integer not null default 0);
create unique index if not exists one_open_block on blocks (ref, kind) where cleared = '';
"""
KINDS = ("decision", "dependency", "stuck", "unclear", "machine")
# cause: does the task go back to work once something was changed?
CAUSES = {"brief": True, "plan": True, "too-big": False, "model": True, "check": True, "process": True, "not-worth": False}
MOVING = ("building", "rework", "review", "qa", "check", "approved")
HELD = ("design", "arch", "parked", "needs-human")


def now():
    t = os.environ.get("FACTORY_NOW")
    t = datetime.fromisoformat(t) if t else datetime.now(timezone.utc)
    return t.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def ago(**kw):
    return (datetime.strptime(now(), "%Y-%m-%dT%H:%M:%SZ") - timedelta(**kw)).strftime("%Y-%m-%dT%H:%M:%SZ")


def connect(path):
    con = sqlite3.connect(path, timeout=30, isolation_level=None)
    con.row_factory = sqlite3.Row
    con.executescript(SCHEMA)
    return con


def names(issue):
    return [l["name"] for l in issue.get("labels") or []]


def title_of(issue):
    return (issue.get("milestone") or {}).get("title") or ""


def deps_of(body, n):
    """The #N on the body's "Depends on" lines, as deps_open in lib-line.sh reads them."""
    found = set()
    for line in (body or "").splitlines():
        if re.search(r"depends on|phụ thuộc", line, re.I):
            found |= {int(d) for d in re.findall(r"#(\d+)", line)}
    return found - {n}


# ---- approvals ---------------------------------------------------------------------------------

def approved_packs(con):
    return {r["ref"] for r in con.execute("select distinct ref from approvals where kind = 'pack' and state = 'approved'")}


def singles(con):
    """Issues valid by themselves: approved before packs were switched on, or a small fix."""
    return {r["ref"] for r in con.execute("select ref from approvals where kind in ('before', 'small')")}


def switch_on(con, issues):
    """The first look with packs on: every design:ok that is there now stays valid."""
    con.execute("begin immediate")
    try:
        if not con.execute("select 1 from approvals where kind = 'switch'").fetchone():
            t = now()
            con.execute("insert into approvals (kind, ref, state, at) values ('switch', '-', 'approved', ?)", (t,))
            con.executemany("insert into approvals (kind, ref, state, at) values ('before', ?, 'approved', ?)",
                            [(f"issue#{i['number']}", t) for i in issues if "design:ok" in names(i)])
        con.execute("commit")
    except BaseException:
        con.execute("rollback")
        raise


def valid_only(con, issues):
    """The issues without the design:ok labels that nothing approved covers."""
    switch_on(con, issues)
    packs, own = approved_packs(con), singles(con)
    for i in issues:
        if title_of(i) not in packs and f"issue#{i['number']}" not in own:
            i["labels"] = [l for l in i.get("labels") or [] if l["name"] != "design:ok"]
    return issues


def pack_send(con, title, body):
    last = con.execute("select * from approvals where kind = 'pack' and ref = ? order by version desc limit 1", (title,)).fetchone()
    if last and last["body"] == body and last["state"] != "hold":
        return last["version"], False
    v = (last["version"] if last else 0) + 1
    con.execute("update approvals set state = 'replaced' where kind = 'pack' and ref = ? and state in ('sent', 'hold')", (title,))
    con.execute("insert into approvals (kind, ref, version, state, at, body, told) values ('pack', ?, ?, 'sent', ?, ?, ?)", (title, v, now(), body, now()))
    return v, True


def pack_answer(con, title, state, said):
    row = con.execute("select id, version from approvals where kind = 'pack' and ref = ? and state in ('sent', 'hold') order by version desc limit 1", (title,)).fetchone()
    if not row:
        sys.exit(f"factory: no pack of \"{title}\" waits for an answer (pack.sh send comes first)")
    con.execute("update approvals set state = ?, said = ?, at = ? where id = ?", (state, said, now(), row["id"]))
    return row["version"]


def packs_waiting(con):
    """Packs the owner has not answered: [{milestone, version, since, remind}]; remind: not mentioned for a day."""
    day = ago(hours=20)  # the daily report runs at about the same hour each day
    return [{"milestone": r["ref"], "version": r["version"], "since": r["at"], "remind": r["told"] <= day}
            for r in con.execute("select * from approvals where kind = 'pack' and state = 'sent' order by at")]


# ---- blocks ------------------------------------------------------------------------------------

def block(con, ref, kind, reason, who, since=None):
    if kind not in KINDS:
        sys.exit(f"factory: kind must be one of: {', '.join(KINDS)}")
    reason = " ".join(reason.split())[:300]
    con.execute("""insert into blocks (ref, kind, reason, who, since) values (?, ?, ?, ?, ?)
        on conflict (ref, kind) where cleared = '' do update set reason = excluded.reason, who = excluded.who""", (ref, kind, reason, who, since or now()))


def unblock(con, ref, kinds):
    con.execute(f"update blocks set cleared = ? where ref = ? and cleared = '' and kind in ({','.join('?' * len(kinds))})", (now(), ref, *kinds))


def open_stuck(con, ref):
    return con.execute("select * from blocks where ref = ? and kind = 'stuck' and cleared = ''", (ref,)).fetchone()


def returns(con, ref):
    """How often this task went back to work after it was stuck."""
    back = [c for c, b in CAUSES.items() if b]
    return con.execute(f"select count(*) from blocks where ref = ? and kind = 'stuck' and cause in ({','.join('?' * len(back))})", (ref, *back)).fetchone()[0]


def can_fix(con, ref, cause):
    """Refuses what may not go back; prints "return" or "stop"."""
    if cause not in CAUSES:
        sys.exit(f"factory: the cause must be one of: {', '.join(CAUSES)}")
    if not open_stuck(con, ref):
        sys.exit(f"factory: {ref} is not stuck, nothing to fix")
    if CAUSES[cause] and returns(con, ref):
        sys.exit(f"factory: {ref} was stuck before and already went back once. Split it (too-big), or drop it or move it to Later (not-worth). "
                 "Ask the owner only when that loses a main outcome of the milestone")
    return "return" if CAUSES[cause] else "stop"


def fix(con, ref, cause, changed, tokens):
    can_fix(con, ref, cause)
    changed = " ".join(changed.split())
    if len(changed) < 10:
        sys.exit("factory: say in one line what was changed")
    con.execute("update blocks set cause = ?, changed = ?, tokens = ?, fixed = ?, cleared = ? where id = ?",
                (cause, changed[:300], tokens, now(), now(), open_stuck(con, ref)["id"]))


def causes(con, days):
    """[(cause, tasks, tokens, [refs])], most tasks first."""
    by = {}
    for r in con.execute("select * from blocks where kind = 'stuck' and fixed >= ?", (ago(days=days),)):
        c = by.setdefault(r["cause"], {"refs": [], "tokens": 0})
        if r["ref"] not in c["refs"]:
            c["refs"].append(r["ref"])
        c["tokens"] += r["tokens"]
    return sorted(((k, len(v["refs"]), v["tokens"], v["refs"]) for k, v in by.items()), key=lambda x: (-x[1], -x[2], x[0]))


def sync_blocks(con, rows, held_stations):
    """Brings the book in line with the board (board.py, hourly). rows: open issues with number, stage, stage_since, deps, reason, pr."""
    want, numbers = {}, {r["number"] for r in rows}
    for r in rows:
        ref, since = f"issue#{r['number']}", r["stage_since"].astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        reason = r.get("reason") or ""
        if r["stage"] == "parked":
            if "parked:protected" in reason:
                want[(ref, "decision")] = (reason, "the owner", since)
            else:
                want[(ref, "stuck")] = (reason or "parked", "Monica", since)
        elif r["stage"] == "needs-human":
            want[(ref, "decision")] = (reason or "needs a person", "Monica", since)
        waits = sorted(d for d in r.get("deps", []) if d in numbers)
        if r["stage"] == "ready" and waits:
            on = ", ".join(f"#{d}" for d in waits)
            want[(ref, "dependency")] = (f"waits for {on}", on, None)
    for key, until in held_stations:
        want[(f"station:{key}", "machine")] = (f"runs of {key} failed on the machine; it tries again by itself at {until}", "the script", None)
    have = {(r["ref"], r["kind"]): r for r in con.execute("select * from blocks where cleared = ''")}
    for (ref, kind), (reason, who, since) in want.items():
        if (ref, kind) in have and kind in ("decision", "stuck"):
            continue  # the words it was recorded with say more
        if kind == "decision" and (ref, "unclear") in have:
            continue
        block(con, ref, kind, reason, who, since)
    stage = {f"issue#{r['number']}": r["stage"] for r in rows}
    for ref, kind in have:
        if (ref, kind) in want:
            continue
        # Stuck work stays in the book until a cause is written down or it is closed; an unclear request until it moves on.
        # Moved on by hand on GitHub: the owner's word.
        if kind == "stuck" and ref in stage and stage[ref] not in MOVING + ("ready",) or kind == "unclear" and stage.get(ref) in HELD:
            continue
        if ref.startswith("pr#"):
            continue
        unblock(con, ref, [kind])


# ---- the queue with FACTORY_ONE_MILESTONE=2 ------------------------------------------------------

def area_of(body):
    """The paths of the design's "Area:" line; none when it has no usable one."""
    m = re.search(r"^\W*Area\W*:\W*?([^\n]+)$", body or "", re.M | re.I)
    out = []
    for word in re.split(r"[,\s]+", m[1]) if m else []:
        p = re.sub(r"/?\*.*$", "", word.strip("`*_()")).removeprefix("./").strip("/")
        if not p and set(word) <= set("`*_()"):
            continue  # Markdown around the line
        if p.lower() == "none" or not re.fullmatch(r"[\w.@+-]+(/[\w.@+-]+)*", p):
            return []  # half an area is worse than none
        out.append(p)
    return out


def touches(a, b):
    return a == b or a.startswith(b + "/") or b.startswith(a + "/")


def queue(issues, lane, order, packs):
    """[(what, number, area)] for one lane. what: hotfix, current, spill (the next approved milestone), busy (being built now, with its area),
    out (a spill task that is open). packs: approved milestone titles, or None when single issues are approved."""
    rank = {g: k for k, g in enumerate(order.split())}
    rows, blocks = [], {}
    for i in issues:
        for d in deps_of(i.get("body"), i["number"]):
            blocks[d] = blocks.get(d, 0) + 1
    for i in issues:
        l = names(i)
        if "factory:epic" in l or "factory:idea" in l:
            continue
        stage = next((n[8:] for n in l if n.startswith("factory:") and n[8:] in MOVING + HELD + ("ready",)), "")
        if not stage:
            continue
        size = "opus" if "size:large" in l else "sonnet" if "size:chore" in l or "size:small" in l else ""
        ok = "design:ok" in l
        t = title_of(i)
        rows.append({"n": i["number"], "t": t, "due": (i.get("milestone") or {}).get("dueOn") or "", "stage": stage, "hot": "hotfix" in l,
                     "ok": ok, "take": stage == "ready" and ok and size == lane, "area": area_of(i.get("body")),
                     "key": (rank.get(t.split(" ")[0], 99), (i.get("milestone") or {}).get("dueOn") or "9999", t)})
    rows.sort(key=lambda r: (r["key"], -blocks.get(r["n"], 0), r["n"]))
    out = [("hotfix", r["n"], []) for r in rows if r["hot"] and r["take"]]
    rest = [r for r in rows if not (r["hot"] and r["stage"] == "ready")]
    approved = [t for t in dict.fromkeys(r["t"] for r in rest) if any(r["ok"] for r in rest if r["t"] == t) or (packs and t in packs)]
    cur = approved[0] if approved else None
    after = next((t for t in approved[1:] if any(r["due"] for r in rest if r["t"] == t)), None)
    out += [("current", r["n"], []) for r in rest if r["t"] == cur and r["take"]]
    out += [("busy", r["n"], r["area"]) for r in rows if r["stage"] == "building"]
    out += [("out", r["n"], []) for r in rows if r["stage"] in MOVING and r["t"] != cur and not r["hot"]]
    if after:
        out += [("spill", r["n"], r["area"]) for r in rest if r["t"] == after and r["take"]]
    return out


def spill(lines, prs):
    """The spill issues whose Area no open PR and no build in progress touches. What cannot be told is a reason not to start."""
    rows = [l.rstrip("\n").split("\t") for l in lines if l.strip()]
    files, has_pr, unknown = [], set(), False
    for p in prs:
        m = re.match(r"factory/(\d+)-", p.get("headRefName") or "")
        if m:
            has_pr.add(m[1])
        fs = [f["path"] for f in p.get("files") or []]
        unknown = unknown or not fs or len(fs) >= 100  # gh lists the first 100
        files += fs
    for what, n, area in rows:
        if what == "busy" and n not in has_pr:
            unknown = unknown or not area
            files += area.split()
    if unknown:
        return []
    return [n for what, n, area in rows if what == "spill" and area and not any(touches(a, f) for a in area.split() for f in files)]


# ---- command line --------------------------------------------------------------------------------

def main(a):
    if a[:1] == ["spill"]:
        print(*spill(open(a[1]), json.load(sys.stdin)), sep="\n")
        return
    con, cmd, a = connect(a[0]), a[1], a[2:]
    if cmd == "filter":
        json.dump(valid_only(con, json.load(sys.stdin)), sys.stdout)
    elif cmd == "queue":
        for what, n, area in queue(json.load(sys.stdin), a[0], a[1], approved_packs(con) if a[2] == "pack" else None):
            print(what, n, " ".join(area), sep="\t")
    elif cmd == "pack-send":  # title, body on stdin
        print(*pack_send(con, a[0], sys.stdin.read()))
    elif cmd == "pack-answer":  # title approved|hold said
        print(pack_answer(con, *a))
    elif cmd == "pack-waiting":
        for p in packs_waiting(con):
            print(p["milestone"], p["version"], p["since"], sep="\t")
    elif cmd == "pack-list":
        for r in con.execute("select * from approvals where kind = 'pack' order by id"):
            print(f"{r['ref']}\tv{r['version']}\t{r['state']}\t{r['at']}\t{r['said']}")
    elif cmd == "pack-show":  # title: the newest approved text, else the newest
        r = con.execute("select * from approvals where kind = 'pack' and ref = ? order by state = 'approved' desc, version desc limit 1", (a[0],)).fetchone()
        if not r:
            sys.exit(f"factory: no pack for \"{a[0]}\"")
        print(f"v{r['version']} {r['state']} {r['at']} {r['said']}\n\n{r['body']}")
    elif cmd == "pack-approved":  # title: exit 0 when it has an approved pack
        sys.exit(0 if a[0] in approved_packs(con) else 1)
    elif cmd == "small":  # issue why
        con.execute("insert into approvals (kind, ref, state, at, body) values ('small', ?, 'approved', ?, ?)", (f"issue#{a[0]}", now(), a[1]))
    elif cmd == "small-list":  # hours
        for r in con.execute("select * from approvals where kind = 'small' and at >= ? order by id", (ago(hours=int(a[0])),)):
            print(f"{r['ref'][6:]}\t{r['body']}")
    elif cmd == "final":  # milestone number, pass|fail, title; report on stdin
        n = con.execute("select count(*) from approvals where kind = 'final' and ref = ?", (a[0],)).fetchone()[0] + 1
        con.execute("insert into approvals (kind, ref, version, state, at, body, said) values ('final', ?, ?, ?, ?, ?, ?)", (a[0], n, a[1], now(), sys.stdin.read(), a[2]))
        print(n)
    elif cmd == "final-state":  # milestone number: "<state of the newest check> <how many>"
        r = con.execute("select state, version from approvals where kind = 'final' and ref = ? order by version desc limit 1", (a[0],)).fetchone()
        print(*(r or ("none", 0)))
    elif cmd == "final-told":
        con.execute("update approvals set told = ? where kind = 'final' and ref = ? and state = 'pass'", (now(), a[0]))
    elif cmd == "block":  # ref kind who reason
        block(con, a[0], a[1], a[3], a[2])
    elif cmd == "unblock":  # ref kind...
        unblock(con, a[0], a[1:])
    elif cmd == "blocks":
        for r in con.execute("select * from blocks where cleared = '' order by since"):
            print(r["ref"], r["kind"], r["since"], r["who"], r["reason"], sep="\t")
    elif cmd == "is-stuck":  # ref: exit 0 when it waits for a cause
        sys.exit(0 if open_stuck(con, a[0]) else 1)
    elif cmd == "can-fix":  # ref cause
        print(can_fix(con, *a))
    elif cmd == "fix":  # ref cause changed tokens
        fix(con, a[0], a[1], a[2], int(a[3]))
    elif cmd == "returned":  # ref: exit 0 when it went back to work after it was stuck
        sys.exit(0 if returns(con, a[0]) else 1)
    elif cmd == "past":  # ref: the earlier causes
        for r in con.execute("select * from blocks where ref = ? and kind = 'stuck' and cause != '' order by id", (a[0],)):
            print(f"{r['fixed']}\t{r['cause']}\t{r['changed']}")
    elif cmd == "causes":  # days
        for c, n, tok, refs in causes(con, int(a[0])):
            print(c, n, tok, " ".join(refs), sep="\t")
    else:
        sys.exit(f"factory: milestones.py: unknown command {cmd}")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (sqlite3.Error, ValueError, IndexError) as e:
        sys.exit(f"factory: milestones.py: {type(e).__name__}: {e}")
