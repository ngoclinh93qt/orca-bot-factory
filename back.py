#!/usr/bin/env python3
"""Takes back what one commit did to factory/, keeping what was changed since (update.sh --rollback, reset.sh --undo).

  back.py <worktree at the newest base> <commit>
Works in the worktree, commits nothing. A file nobody touched since goes back to what it was before the commit. A file changed since is
merged when both changes fit; when they do not, a file in factory/local/ stays as it is now and any other goes back (git keeps the rest).
Prints "<word> TAB <path> TAB <detail>" for the files that needed a decision.
"""
import os
import subprocess
import sys
import tempfile


def git(*a, ok=False):
    r = subprocess.run(["git", "-C", WT, *a], capture_output=True)
    if r.returncode and not ok:
        sys.exit(f"back.py: git {a[0]}: {r.stderr.decode().strip()}")
    return None if r.returncode else r.stdout


def blob(rev, path):
    e = git("ls-tree", "-z", rev, "--", path)
    if not e:
        return None, None
    mode, _, sha = e.decode().split("\t")[0].split()
    return git("cat-file", "blob", sha), mode


def write(path, data, mode):
    p = os.path.join(WT, path)
    if data is None:
        if os.path.exists(p):
            os.unlink(p)
        d = os.path.dirname(p)
        while d != WT and os.path.isdir(d) and not os.listdir(d):
            os.rmdir(d)
            d = os.path.dirname(d)
        return
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(data)
    os.chmod(p, 0o755 if mode == "100755" else 0o644)


def merged(now, after, before):
    with tempfile.TemporaryDirectory() as t:
        names = []
        for n, d in (("now", now), ("after", after), ("before", before)):
            names.append(os.path.join(t, n))
            with open(names[-1], "wb") as f:
                f.write(d)
        r = subprocess.run(["git", "merge-file", "-p", *names], capture_output=True)
        return r.stdout if r.returncode == 0 else None


WT, commit = os.path.realpath(sys.argv[1]), sys.argv[2]
names = git("diff-tree", "-r", "-z", "--no-renames", "--name-only", "--no-commit-id", f"{commit}^", commit, "--", "factory").decode().split("\0")
for path in filter(None, names):
    (before, bm), (after, am), (now, nm) = blob(f"{commit}^", path), blob(commit, path), blob("HEAD", path)
    if (now, nm) == (before, bm):
        continue
    if (now, nm) == (after, am):
        write(path, before, bm)
        continue
    m = merged(now, after, before) if None not in (now, after, before) and path != "factory/.factory-files" else None
    if m is not None:
        write(path, m, nm)
        print(f"merged\t{path}\tyour change since then is kept")
    elif path.startswith("factory/local/"):
        print(f"stays\t{path}\tyou changed it since; it is left as it is now")
    else:
        write(path, before, bm)
        if path not in ("factory/.factory-files", "factory/.factory-version"):
            print(f"back\t{path}\tit was changed since; that change is in the git history only")
