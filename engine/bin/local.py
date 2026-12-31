#!/usr/bin/env python3
"""The one place that knows how your own settings are laid over the defaults.

factory/ is the default and every update replaces it. factory/local/ is yours and holds only what differs:
  local/config.sh       settings, loaded after factory/config.sh (config.sh itself does that, so every script gets it)
  local/stations.tsv    one row per station you changed: <key> TAB <column>=<value> TAB ...   or   <key> TAB off
                        a key the default does not have is a station of your own and names every column
  local/PLAYBOOK.md, local/roles/<station>.md, local/souls/<bot>.md   text added after the default's
  local/hooks/          run-app.sh, ship-release.sh, vm.sh: used instead of the default (hook line at the top of each)
  local/kept/<path>     a file an update could not separate from the default: it is used whole, in the default's place

  local.py stations                the station table that runs (default + yours)
  local.py split <table> [<base>]  the local/stations.tsv that turns the default into <table>
  local.py text <path>             a text file with your part after it (PLAYBOOK.md, roles/<station>.md)
  local.py playbook <regex>        the "## " sections whose heading matches; your text before its first heading always prints
  local.py list                    what you changed, one item per line: <item> TAB <detail>
  -F <dir>                         another factory/ folder than the one this file is in
"""
import os
import re
import sys

COLUMNS = ["key", "bot", "name", "chain", "effort", "cron", "grace", "precheck", "section", "task"]
NEEDED = ("bot", "chain", "cron", "section")  # a row of your own without these is not a station
HEADER = ("# Your changes to factory/stations.tsv: <key> TAB <column>=<value> ..., or <key> TAB off. Columns: "
          + " ".join(COLUMNS[1:]) + ".\n")


def read(path):
    try:
        with open(path, encoding="utf-8", newline="") as f:
            return f.read()
    except (FileNotFoundError, NotADirectoryError):
        return None


def rows(text):
    """A full table -> [(key, {column: value})], in order. A row with another number of columns is an error."""
    out = []
    for n, l in enumerate((text or "").split("\n"), 1):
        if not l.strip() or l.startswith("#"):
            continue
        c = l.split("\t")
        if len(c) != len(COLUMNS):
            raise ValueError(f"line {n}: {len(c)} columns, needs {len(COLUMNS)} separated by tabs")
        out.append((c[0], dict(zip(COLUMNS, c))))
    return out


def comments(text):
    return [l for l in (text or "").split("\n") if l.startswith("#")]


def overrides(text):
    """local/stations.tsv -> {key: {column: value} or 'off'}."""
    out = {}
    for n, l in enumerate((text or "").split("\n"), 1):
        if not l.strip() or l.startswith("#"):
            continue
        c = l.rstrip("\r").split("\t")
        if c[1:] == ["off"]:
            out[c[0]] = "off"
            continue
        cells = {}
        for p in c[1:]:
            k, eq, v = p.partition("=")
            if not eq or k not in COLUMNS[1:]:
                raise ValueError(f"local/stations.tsv line {n}: '{p}' is not <column>=<value>")
            cells[k] = v
        out[c[0]] = cells
    return out


def moved(F):
    """factory/moved.tsv: stations, bots and labels a version renamed or gave to another -> {kind: {old: new}}."""
    out = {"station": {}, "bot": {}, "label": {}}
    for l in (read(os.path.join(F, "moved.tsv")) or "").split("\n"):
        c = l.split("\t")
        if len(c) >= 3 and c[0] in out:
            out[c[0]][c[1]] = c[2]
    return out


def merge(default, local, names=None):
    """The table that runs: the default's lines with your cells, `off` rows left out, your own stations last."""
    names = names or {"station": {}, "bot": {}}
    mine = {}
    for k, o in overrides(local).items():
        k = names["station"].get(k, k)
        if o != "off" and o.get("bot") in names["bot"]:
            o = {**o, "bot": names["bot"][o["bot"]]}
        mine[k] = o
    have, out = set(), []
    for l in (default or "").rstrip("\n").split("\n"):
        key = l.split("\t")[0]
        if l.strip() and not l.startswith("#"):
            have.add(key)
            o = mine.get(key)
            if o == "off":
                continue
            if o:
                c = dict(zip(COLUMNS, l.split("\t")))
                c.update(o)
                l = "\t".join(c.get(x, "-") for x in COLUMNS)
        out.append(l)
    head = HEADER.rstrip("\n")
    out += [l for l in comments(local) if l != head]
    for k, o in mine.items():
        if k not in have and o != "off" and all(o.get(x) for x in NEEDED):
            out.append("\t".join({"key": k, "name": k, **o}.get(x) or "-" for x in COLUMNS))
    return "\n".join(out) + "\n"


def split(table, default, base=None):
    """The inverse of merge: what local/stations.tsv must say for `default` to become `table`.

    `base` is what the owner started from when that is not `default` (an older release, or several when it is not known which):
    a cell still as a base had it was never edited, so it follows the default; a station missing from the table was turned off
    only if every base had it. Returns (text, notes); text is '' when nothing differs."""
    bases = [dict(rows(b)) for b in (base or [default])]
    want, dflt = rows(table), dict(rows(default))
    lines, notes = [], []
    base_comments = set(comments(default)).union(*[comments(b) for b in (base or [])])
    lines += [l for l in comments(table) if l not in base_comments]
    for k, c in want:
        d = dflt.get(k)
        if d is None:
            if any(b.get(k) == c for b in bases):
                notes.append(f"station {k}: no longer in the default, removed")
                continue
            lines.append("\t".join([k] + [f"{x}={c[x]}" for x in COLUMNS[1:]]))
            continue
        diff = []
        for x in COLUMNS[1:]:
            if c[x] == d[x]:
                continue
            if base and any(k in b and b[k][x] == c[x] for b in bases):
                notes.append(f"station {k}: {x} follows the default, {c[x]} is now {d[x]}")
                continue
            diff.append(f"{x}={c[x]}")
        if diff:
            lines.append("\t".join([k] + diff))
    keys = {k for k, _ in want}
    lines += [f"{k}\toff" for k in dflt if k not in keys and all(k in b for b in bases)]
    return (HEADER + "\n".join(lines) + "\n" if lines else ""), notes


def factory_stations(F):
    return merge(read(os.path.join(F, "stations.tsv")), read(os.path.join(F, "local", "stations.tsv")), moved(F))


def text(F, rel):
    a, b = read(os.path.join(F, rel)), read(os.path.join(F, "local", rel))
    if not b or not b.strip():
        return a or ""
    return ((a.rstrip("\n") + "\n\n") if a else "") + b.strip("\n") + "\n"


def playbook(F, regex):
    out, r = [], re.compile(regex)
    for rel, on in (("PLAYBOOK.md", False), (os.path.join("local", "PLAYBOOK.md"), True)):
        for l in (read(os.path.join(F, rel)) or "").splitlines():
            if l.startswith("## "):
                on = bool(r.search(l))
            if on:
                out.append(l)
    return "\n".join(out) + "\n" if out else ""


def config_vars(t):
    """NAME -> value as written, of the plain one-line settings in a config text (the last one counts)."""
    out = {}
    for l in (t or "").split("\n"):
        m = re.match(r"""(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=("(?:[^"\\]|\\.)*"|'[^']*'|[^\s#"'$`(){}]*)\s*(?:#.*)?$""", l)
        if m and not m.group(1).startswith("_fl_"):
            out[m.group(1)] = m.group(2)
    return out


def listing(F):
    L = os.path.join(F, "local")
    out = [(f"config:{k}", v) for k, v in config_vars(read(os.path.join(L, "config.sh"))).items()]
    out += [(f"stations:{k}", "off" if o == "off" else " ".join(f"{a}={b}" for a, b in o.items()))
            for k, o in overrides(read(os.path.join(L, "stations.tsv"))).items()]
    for base, _, files in sorted(os.walk(L)):
        for f in sorted(files):
            rel = os.path.relpath(os.path.join(base, f), L)
            if rel in ("config.sh", "stations.tsv", "README.md") or f == ".DS_Store":
                continue
            top, _, rest = rel.partition(os.sep)
            stem = os.path.splitext(rest)[0]
            item = {"roles": f"role:{stem}", "souls": f"soul:{stem}", "hooks": f"hook:{stem}", "kept": f"kept:{rest}"}.get(top)
            out.append((item or ("playbook" if rel == "PLAYBOOK.md" else f"file:{rel}"), f"factory/local/{rel}"))
    return out


def main(argv):
    F = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if argv[:1] == ["-F"]:
        F, argv = argv[1], argv[2:]
    cmd, args = (argv[0] if argv else ""), argv[1:]
    if cmd == "stations":
        sys.stdout.write(factory_stations(F))
    elif cmd == "split" and args:
        t = sys.stdin.read() if args[0] == "-" else read(args[0])
        out, notes = split(t, read(os.path.join(F, "stations.tsv")), [read(b) for b in args[1:]] or None)
        sys.stdout.write(out)
        for n in notes:
            print(n, file=sys.stderr)
    elif cmd == "text" and args:
        sys.stdout.write(text(F, args[0]))
    elif cmd == "playbook" and args:
        sys.stdout.write(playbook(F, args[0]))
    elif cmd == "list":
        for a, b in listing(F):
            print(f"{a}\t{b}")
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except ValueError as e:
        print(f"factory: {e}", file=sys.stderr)
        sys.exit(1)
