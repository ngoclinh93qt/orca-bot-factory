#!/usr/bin/env python3
"""Puts one version of the factory into a repository's factory/ folder and keeps what its owner changed (install.sh, update.sh).

factory/ is the default, replaced whole. What the owner changed lives in factory/local/ (engine/bin/local.py says how it is laid
over the default). A change found inside a default file, as every install before 0.8.0 has them, is moved to factory/local/ here:
  config.sh, stations.tsv     the settings and cells that differ
  PLAYBOOK.md, roles/*.md     text added at the end; any other edit keeps the file whole
  bin/run-app.sh and the other hooks    local/hooks/
  anything else               local/kept/<path>: used whole in the default's place, the default kept beside it in .default/<path>
A file is "edited" when it is neither what the last install wrote (.factory-files) nor what any release shipped (released/).

  layout.py plan|apply --src <plugin> --line <line> --version <v> --rev <rev> [--set NAME=VALUE ...] [--force] [--json <file>] <factory dir>
Output: one line per item, "<word> TAB <path> TAB <detail>". `plan` writes nothing. Running `apply` twice changes nothing more.
"""
import argparse
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys

HOOKS = ("bin/run-app.sh", "bin/ship-release.sh", "bin/vm.sh")
SPLIT = ("config.sh", "stations.tsv")
# The scripts that lay local/ over these files. One kept whole from before local.py reads only the default file, so then that file stays
# whole as well: moved to local/, what the owner changed in it would silently stop working.
READERS = {"stations.tsv": ("bin/tick.sh", "bin/setup-bots.sh", "bin/brief.sh"), "PLAYBOOK.md": ("bin/brief.sh",), "roles": ("bin/brief.sh", "bin/artifact.sh")}
IDENTITY = ("FACTORY_REPO", "FACTORY_OWNER", "FACTORY_BASE", "FACTORY_MAIN_CHECKOUT")  # yours even when they read like the example
CONFIG_HEAD = ("# Your settings: only what differs from factory/config.sh, which every update replaces. Loaded after it, so these win.\n"
               "# Updates do not change this file. Every setting is listed, with what it does, in factory/config.sh.\n")
README = """This folder is yours. Updates replace everything else in factory/ and leave this alone.

config.sh       settings that differ from ../config.sh
stations.tsv    <key> TAB <column>=<value> ..., or <key> TAB off
PLAYBOOK.md, roles/<station>.md, souls/<bot folder>.md   text added after the default's
hooks/          run-app.sh, ship-release.sh, vm.sh of this project, used instead of the examples in ../bin
kept/<path>     a file an update could not separate from the default; used whole in its place, so it gets no fixes.
                Edit it here, then run install.sh or press Update. reset.sh kept:<path> goes back to the default.
"""


def load_local(src):
    spec = importlib.util.spec_from_file_location("factory_local", os.path.join(src, "engine", "bin", "local.py"))
    m = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    spec.loader.exec_module(m)
    return m


def raw(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except (FileNotFoundError, IsADirectoryError, NotADirectoryError):
        return None


sha = lambda b: hashlib.sha256(b).hexdigest()


def walk(d):
    for b, dirs, files in os.walk(d):
        dirs[:] = sorted(x for x in dirs if x not in ("__pycache__",))
        for f in sorted(files):
            if f != ".DS_Store" and not f.endswith(".pyc"):
                p = os.path.join(b, f)
                yield os.path.relpath(p, d), p


class Layout:
    def __init__(self, a):
        self.a, self.f, self.src = a, a.dir, a.src
        self.local = load_local(a.src)
        self.items, self.writes, self.removes, self.record = [], {}, [], {}
        self.new = self.shipped_now()
        self.old_record = {}
        for l in (raw(os.path.join(self.f, ".factory-files")) or b"").decode().splitlines():
            h, _, rel = l.partition(" ")
            self.old_record.setdefault(rel, set()).add(h)
        self.released = {}
        for l in (raw(os.path.join(self.src, "released", "files.sha256")) or b"").decode().splitlines():
            h, _, rel = l.partition(" ")
            self.released.setdefault(rel, set()).add(h)

    def shipped_now(self):
        """What this version puts in factory/: path -> file. The line may replace an engine script on purpose."""
        out, line = {}, os.path.join(self.src, "lines", self.a.line)
        for d in ("bin", "tests", "spec"):
            for rel, p in walk(os.path.join(self.src, "engine", d)):
                out[f"{d}/{rel}"] = p
        out["RUN.md"] = os.path.join(self.src, "engine", "RUN.md")
        for rel, p in walk(line):
            out[rel] = p
        return out

    def say(self, word, path, detail=""):
        self.items.append((word, path, detail))

    def put(self, rel, data, mode=None):
        self.writes[rel] = (data, mode)

    def cur(self, rel):
        return self.writes[rel][0] if rel in self.writes else raw(os.path.join(self.f, rel))

    def untouched(self, rel, data):
        h = sha(data)
        return h in self.old_record.get(rel, ()) or h in self.released.get(f"{self.a.line}/{rel}", ())

    def bases(self, name):
        """What the owner's config.sh or stations.tsv started from: the default of the last install, else every released text."""
        d = raw(os.path.join(self.f, ".default", name))
        if d is not None:
            return [d.decode()]
        folder = os.path.join(self.src, "released", self.a.line)
        texts = [raw(os.path.join(folder, n)) for n in sorted(os.listdir(folder)) if n.startswith(name + ".")] if os.path.isdir(folder) else []
        known = [t for t in texts if sha(t) in self.old_record.get(name, ())]
        return [t.decode() for t in (known or texts)]

    # ---------- the files ----------

    def old_readers(self, rel):
        out = []
        for r in READERS.get(rel) or READERS.get(rel.split("/")[0], ()):
            kept, cur = raw(os.path.join(self.f, "local", "kept", r)), raw(os.path.join(self.f, r))
            new = raw(self.new[r]) if r in self.new else None
            runs = kept if kept is not None else cur if cur is not None and cur != new and not self.a.force and not self.untouched(r, cur) else new
            if runs is not None and b"local.py" not in runs:
                out.append(r)
        return out

    def keep_table(self, table, new, mode, old):
        """The owner's whole table in the default's place. .default/ keeps saying what they started from, for when it can be separated."""
        self.put("stations.tsv", table, mode)
        self.put("local/kept/stations.tsv", table, mode)
        if raw(os.path.join(self.f, "local", "stations.tsv")) is not None:
            self.removes.append("local/stations.tsv")
        self.record["stations.tsv"] = sha(table)
        self.say("kept", "stations.tsv", f"used whole, because the {' and '.join(old)} you keep reads one table; new stations do not reach you")

    def build(self):
        first = not os.path.exists(os.path.join(self.f, "config.sh"))
        for rel, p in sorted(self.new.items()):
            new, cur = raw(p), raw(os.path.join(self.f, rel))
            mode = 0o755 if rel.startswith("bin/") and rel.endswith(".sh") else os.stat(p).st_mode & 0o777
            kept = raw(os.path.join(self.f, "local", "kept", rel))
            old = self.old_readers(rel)
            if rel == "stations.tsv" and (kept is not None or (old and cur is not None)):
                own = self.cur("local/stations.tsv")
                if old:
                    table = cur if cur is not None and not own else self.local.merge(cur.decode(), own.decode()).encode() if cur is not None else kept
                    if own or kept is not None or not self.untouched(rel, table):
                        self.keep_table(table, new, mode, old)
                        continue
                else:
                    # The scripts can separate it now: the same table again, as changes to the default.
                    self.removes.append("local/kept/stations.tsv")
                    cur = cur if cur is not None else kept
                    if cur != new and not self.move_edit(rel, new, cur, mode):
                        self.removes.remove("local/kept/stations.tsv")
                        continue
                    self.default(rel, new, cur, mode)
                    continue
            if kept is not None:
                self.still_kept(rel, new, cur, kept, mode)
                continue
            if cur is None:
                self.say("new", rel)
            elif cur == new:
                pass
            elif self.untouched(rel, cur) and rel not in SPLIT:
                self.say("updated", rel)
            elif rel in SPLIT and self.untouched(rel, cur):
                self.say("updated", rel)
            elif self.a.force and rel not in SPLIT:
                self.say("replaced", rel, "your edit was dropped (--force)")
            elif not self.move_edit(rel, new, cur, mode):
                continue
            self.default(rel, new, cur, mode)
        self.follow_defaults()
        self.gone()
        if first and self.a.set:
            self.put("local/config.sh", (CONFIG_HEAD + "".join(f'{n}="{v}"\n' for n, _, v in (s.partition("=") for s in self.a.set))).encode())
            self.say("yours", "local/config.sh", "this repository's name, owner, branch and folder")
        if any(k.startswith("local/") for k in self.writes) and self.cur("local/README.md") is None:
            self.put("local/README.md", README.encode())
        rec = "".join(f"{h} {rel}\n" for rel, h in sorted(self.record.items()))
        self.put(".factory-files", rec.encode())
        self.put(".factory-version", f"engine {self.a.rev}\nline {self.a.line}\nversion {self.a.version}\nlayout 2\n".encode())

    def default(self, rel, new, cur, mode):
        if cur != new or (os.stat(os.path.join(self.f, rel)).st_mode & 0o111) != (mode & 0o111):
            self.put(rel, new, mode)
        self.record[rel] = sha(new)
        if rel in SPLIT:
            self.put(f".default/{rel}", new)

    def keep(self, rel, new, data, mode):
        """`data` is used in the default's place; the default waits in .default/ for reset.sh."""
        self.put(rel, data, mode)
        self.put(f".default/{rel}", new, mode)
        self.record[rel] = sha(data)

    def still_kept(self, rel, new, cur, kept, mode):
        old_default = raw(os.path.join(self.f, ".default", rel))
        also = "the default changed in this version too" if old_default is not None and old_default != new else ""
        if cur is not None and cur != kept and cur != new and not self.untouched(rel, cur):
            # Edited in factory/ since. Alone, that edit is the newer one; with local/kept/ edited too, the owner decides.
            if sha(kept) in self.old_record.get(rel, ()):
                kept = cur
                self.put(f"local/kept/{rel}", cur, mode)
            else:
                self.put(f"local/kept/{rel}.edited-in-factory", cur, mode)
                also = "edited in factory/ too: that copy is beside it, *.edited-in-factory"
        if kept == new:
            self.say("same", rel, f"factory/local/kept/{rel} is now the same as the default; you can delete it")
            self.removes.append(f".default/{rel}")
            self.put(rel, new, mode)
            self.record[rel] = sha(new)
            return
        self.say("kept", rel, also)
        self.keep(rel, new, kept, mode)

    def move_edit(self, rel, new, cur, mode):
        """Moves the owner's edit of one default file to local/. True: the default takes its place; False: the file is kept whole."""
        try:
            text, dflt = cur.decode(), new.decode()
        except UnicodeDecodeError:
            text = dflt = None
        if text is not None and rel == "config.sh":
            return self.move_config(text, dflt)
        if text is not None and rel == "stations.tsv":
            try:
                have = self.cur("local/stations.tsv")
                want = self.local.merge(text, have.decode() if have else "")
                out, notes = self.local.split(want, dflt, self.bases(rel))
                self.check_table(want, dflt, out, notes)
                self.write_local("local/stations.tsv", out)
                n = len([l for l in out.splitlines() if l and not l.startswith("#")])
                self.say("moved", rel, f"{n} station{'' if n == 1 else 's'} you changed: factory/local/stations.tsv" if n else "your comments: factory/local/stations.tsv" if out else "nothing of yours in it")
                for x in notes:
                    self.say("note", rel, x)
                return True
            except ValueError as e:
                self.say("note", rel, str(e))
        if text is not None and not self.old_readers(rel) and (rel == "PLAYBOOK.md" or re.fullmatch(r"roles/[^/]+\.md", rel)):
            added = self.added_text(rel, text)
            if added is not None:
                if rel == "PLAYBOOK.md" and not added.lstrip("\n").startswith("## "):
                    # Under the last heading it was printed with that section only; here it needs the heading to stay so.
                    head = [l for l in text[: len(text) - len(added)].splitlines() if l.startswith("## ")]
                    added = (head[-1] + "\n" if head else "") + added
                have = self.cur(f"local/{rel}")
                self.put(f"local/{rel}", ((have.decode().rstrip("\n") + "\n\n") if have else "").encode() + (added.strip("\n") + "\n").encode())
                self.say("moved", rel, f"the text you added: factory/local/{rel}")
                return True
        if rel in HOOKS:
            to = "local/hooks/" + os.path.basename(rel)
            have = raw(os.path.join(self.f, to))
            if have is None or have == cur:
                self.put(to, cur, 0o755)
                self.say("moved", rel, f"your version runs from factory/{to}")
            else:
                self.put(to + ".edited-in-factory", cur, 0o755)
                self.say("moved", rel, f"factory/{to} is the one that runs; your edit of the default is beside it, *.edited-in-factory")
            return True
        self.put(f"local/kept/{rel}", cur, mode)
        self.keep(rel, new, cur, mode)
        self.say("kept", rel, f"used whole from factory/local/kept/{rel}, so it gets no updates")
        return False

    def write_local(self, rel, text):
        if text:
            self.put(rel, text.encode())
        elif raw(os.path.join(self.f, rel)) is not None:
            self.removes.append(rel)

    def check_table(self, want, dflt, out, notes):
        """The table that will run must be the owner's, but for the cells named in `notes` and the default's new stations."""
        got, had = dict(self.local.rows(self.local.merge(dflt, out))), dict(self.local.rows(want))
        told = {(m.group(1), m.group(2)) for m in (re.match(r"station (\S+): (?:(\w+) follows|no longer)", n) for n in notes) if m}
        for k, c in had.items():
            bad = [x for x in c if (got.get(k) or {}).get(x) != c[x] and (k, x) not in told and (k, None) not in told]
            if bad:
                raise ValueError(f"station {k} could not be separated ({', '.join(bad)})")

    def added_text(self, rel, text):
        """What the owner added after a released version's text, or None when the edit is anywhere else."""
        known = self.old_record.get(rel, set()) | self.released.get(f"{self.a.line}/{rel}", set())
        data, h, best, at = text.encode(), hashlib.sha256(), None, 0
        for l in data.splitlines(keepends=True):
            h.update(l)
            at += len(l)
            if h.hexdigest() in known:
                best = at
        return data[best:].decode() if best and data[best:].strip() else None

    # ---------- config.sh ----------

    def move_config(self, text, dflt):
        L, bases = self.local, self.bases("config.sh")
        d, bs = L.config_vars(dflt), [L.config_vars(b) for b in bases]
        known = {l.strip() for t in [dflt] + bases for l in t.splitlines()}
        plain = re.compile(r"""^(?:export\s+)?[A-Za-z_][A-Za-z0-9_]*=("(?:[^"\\]|\\.)*"|'[^']*'|[^\s#"'$`(){}]*)\s*(?:#.*)?$""")
        out, notes, odd, seen = [], [], False, set()
        have = self.cur("local/config.sh")
        mine = L.config_vars(have.decode()) if have else {}
        for l in text.splitlines():
            who = [k for k in L.config_vars(l) if k in IDENTITY and k not in mine]
            if who:
                seen.update(who)
                out.append(self.plain_line(l, who[0], L.config_vars(l)[who[0]], known))
                continue
            if not l.strip() or l.strip() in known or l.startswith("_fl_"):
                seen.update(L.config_vars(l))
                m = L.config_vars(l)
                for k, v in m.items():
                    if d.get(k) not in (None, v):
                        notes.append(f"{k} follows the default, {self.show(v)} is now {self.show(d[k])}")
                continue
            if l.startswith("#"):
                out.append(l)
                continue
            if not plain.match(l):
                odd = True
                break
            (k, v), = L.config_vars(l).items()
            seen.add(k)
            if d.get(k) == v:
                continue
            if any(b.get(k) == v for b in bs):
                if k in d:
                    notes.append(f"{k} follows the default, {self.show(v)} is now {self.show(d[k])}")
                continue
            out.append(self.plain_line(l, k, v, known))
        gone = [k for k in d if k not in seen and bs and all(k in b for b in bs)] if not odd else []
        out += [f"unset {k}" for k in gone]
        if odd:
            # Code of the owner's own: the whole file is loaded after the default, which comes to the same settings.
            out = [self.plain_line(l, *kv, known, whole=True) if (kv := next(iter(L.config_vars(l).items()), None)) else l
                   for l in text.splitlines() if not l.startswith("_fl_")]
            notes = ["it has code of your own, so the whole file is loaded after the default: new defaults of settings in it do not reach you"]
        body = "\n".join(out).strip("\n")
        if body:
            # What was in local/config.sh already ran after the edited default, so it stays last.
            old = re.sub(r"\A(?:#.*\n)+", "", have.decode()) if have else ""
            body = CONFIG_HEAD + body + "\n" + (("\n" + old.lstrip("\n")) if old.strip() else "")
        result = body or (have.decode() if have else "")
        told = {n.split(" ")[0] for n in notes}
        self.check_config(text, dflt, result, have.decode() if have else "", told)
        if body:
            self.put("local/config.sh", body.encode())
        names = sorted(L.config_vars(body)) + [f"{k} (removed)" for k in gone]
        self.say("moved", "config.sh", f"your settings: factory/local/config.sh ({len(names)}: {', '.join(names)})" if names else "nothing of yours in it")
        for n in notes:
            self.say("note", "config.sh", n)
        return True

    @staticmethod
    def show(v):
        m = re.fullmatch(r'"\$\{\w+:-(.*)\}"', v)
        return f'"{m.group(1)}"' if m else v

    @staticmethod
    def plain_line(l, k, v, known, whole=False):
        """X="${X:-v}" says "v unless the caller set X". After the default has set X that would always keep the default's value; config.sh
        lets the caller's value win by itself, so yours is written plainly."""
        m = re.fullmatch(r'"\$\{' + k + r':-(.*)\}"', v)
        if m:
            l = l.replace(v, f'"{m.group(1)}"', 1)
        c = re.search(r"\s+#.*$", l)
        if c and not whole and any(x.endswith(c.group().strip()) for x in known):
            l = l[: c.start()]
        return l

    def check_config(self, old, new, mine, mine_before, told):
        """Loads both and compares every setting: the move must not change one that was not named."""
        def settings(cfg, loc):
            import tempfile
            with tempfile.TemporaryDirectory() as t:
                os.mkdir(os.path.join(t, "local"))
                open(os.path.join(t, "config.sh"), "w", encoding="utf-8").write(cfg)
                if loc:
                    open(os.path.join(t, "local", "config.sh"), "w", encoding="utf-8").write(loc)
                r = subprocess.run(["/bin/bash", "-c", '. "$1/config.sh" >/dev/null 2>&1; for v in $(compgen -v); do case "$v" in FACTORY_*) '
                                    'printf "%s=%s\\0" "$v" "${!v}";; esac; done', "_", t],
                                   capture_output=True, env={"HOME": os.environ.get("HOME", "/"), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"}, timeout=20)
                out = dict(x.partition("=")[::2] for x in r.stdout.decode().split("\0") if x)
                return {k: v.replace(t, "") for k, v in out.items()}
        a, b, d = settings(old, mine_before), settings(new, mine), settings(new, "")
        for k in sorted(set(a) | set(b)):
            if a.get(k) != b.get(k) and k not in told and not (k not in a and b.get(k) == d.get(k)):
                raise SystemExit(f"layout.py: {k} in factory/config.sh could not be moved to factory/local/config.sh safely; nothing changed")

    # ---------- the rest ----------

    def follow_defaults(self):
        """Says where a default changed under something the owner set: the owner's stays, but they may want to look."""
        L = self.local
        old, new = raw(os.path.join(self.f, ".default", "config.sh")), raw(self.new["config.sh"]) if "config.sh" in self.new else None
        if old and new:
            a, b = L.config_vars(old.decode()), L.config_vars(new.decode())
            for k, v in L.config_vars((self.cur("local/config.sh") or b"").decode()).items():
                if a.get(k) != b.get(k):
                    self.say("differs", f"config:{k}", f"yours is {v}; the default went from {self.show(a.get(k, 'nothing'))} to {self.show(b.get(k, 'nothing'))}")
        old, new = raw(os.path.join(self.f, ".default", "stations.tsv")), raw(self.new["stations.tsv"]) if "stations.tsv" in self.new else None
        if old and new and "stations.tsv" not in self.removes:
            a, b = dict(L.rows(old.decode())), dict(L.rows(new.decode()))
            for k, o in L.overrides((self.cur("local/stations.tsv") or b"").decode()).items():
                for x, v in (o.items() if o != "off" else ()):
                    if k in a and k in b and a[k][x] != b[k][x]:
                        self.say("differs", f"stations:{k}", f"{x}: yours is {v}; the default went from {a[k][x]} to {b[k][x]}")

    def gone(self):
        """Files a release shipped that this one does not have. An edited one, and every file of the owner's own, stays."""
        own = []
        for rel, p in walk(self.f):
            if rel in self.new or rel.split("/")[0] in ("local", ".default") or rel in (".factory-files", ".factory-version", "team.json"):
                continue
            if rel.endswith(".edited-in-factory"):
                continue
            if self.untouched(rel, raw(p)):
                self.removes.append(rel)
                self.say("removed", rel, "not part of the factory any more")
            else:
                own.append(rel)
        for rel in own:
            self.say("own", rel, "a file of yours, left as it is")
        for rel, _ in list(walk(os.path.join(self.f, ".default"))):
            if rel not in SPLIT and f".default/{rel}" not in self.writes and f".default/{rel}" not in self.removes:
                self.removes.append(f".default/{rel}")

    def apply(self):
        for rel, (data, mode) in self.writes.items():
            p = os.path.join(self.f, rel)
            if raw(p) != data or (mode and (os.stat(p).st_mode & 0o777) != mode):
                os.makedirs(os.path.dirname(p), exist_ok=True)
                if os.path.islink(p):
                    os.unlink(p)
                with open(p + ".tmp~", "wb") as fh:
                    fh.write(data)
                os.chmod(p + ".tmp~", mode or 0o644)
                os.replace(p + ".tmp~", p)
        for rel in self.removes:
            p = os.path.join(self.f, rel)
            if os.path.isfile(p):
                os.unlink(p)
                d = os.path.dirname(p)
                while d != self.f and not os.listdir(d):
                    os.rmdir(d)
                    d = os.path.dirname(d)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("cmd", choices=["plan", "apply"])
    p.add_argument("--src", required=True)
    p.add_argument("--line", default="dev")
    p.add_argument("--version", required=True)
    p.add_argument("--rev", required=True)
    p.add_argument("--set", action="append", default=[])
    p.add_argument("--force", action="store_true")
    p.add_argument("--json")
    p.add_argument("dir")
    a = p.parse_args()
    y = Layout(a)
    y.build()
    if a.cmd == "apply":
        y.apply()
    if a.json:
        with open(a.json, "w", encoding="utf-8") as fh:
            json.dump([dict(zip(("what", "path", "detail"), i)) for i in y.items], fh)
    for i in y.items:
        print("\t".join(i))


if __name__ == "__main__":
    main()
