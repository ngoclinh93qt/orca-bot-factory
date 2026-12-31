"""run-usage.py <key>:<at> [<projects dir>]: the model a finished run really used and its tokens, from its Claude Code transcript.
Prints "<model> <tokens>" ("- 0" when there is none, such as a Codex run). The lease is in the run's first prompt, so only the start of
each file written since <at> is read to find it. Subagents (their own files) are not counted. The model is the one most calls used."""
import collections, glob, json, os, sys

lease = sys.argv[1]
root = sys.argv[2] if len(sys.argv) > 2 else os.path.expanduser("~/.claude/projects")
at = int(lease.split(":")[1])
models, tokens, seen = collections.Counter(), 0, set()
for f in glob.glob(os.path.join(glob.escape(root), "*", "*.jsonl")):
    try:
        if os.path.getmtime(f) < at: continue
        with open(f, "rb") as h: head = h.read(65536)
        if f"Lease: {lease}.".encode() not in head: continue
        lines = open(f, errors="ignore")
    except OSError: continue
    with lines:
        for line in lines:
            try: e = json.loads(line)
            except ValueError: continue
            if not isinstance(e, dict) or e.get("type") != "assistant" or e.get("isSidechain"): continue
            m = e.get("message") or {}
            # One call is written as several lines, one per block, with the same id and usage.
            if m.get("id") in seen or str(m.get("model") or "<").startswith("<"): continue # "<synthetic>": no model ran
            seen.add(m.get("id")); models[m["model"]] += 1
            u = m.get("usage") or {}
            tokens += sum(u.get(k) or 0 for k in ("input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"))
print(models.most_common(1)[0][0] if models else "-", tokens)
