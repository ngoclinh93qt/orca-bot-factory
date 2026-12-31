"""The errors of a build, test or gate log, found by pattern, without a model: logfilter.py [--max <lines>] [--sig] <log>
Prints the first errors with their file:line (each once, at most --max lines, 40 by default), then the tool's own closing count and how the log ends. Exit 1 and
no output when the log holds no line it knows as an error. --sig: a short mark of the failure instead, the same for the same errors
whatever the line numbers, times and hashes (run.sh). --count: "<n> tests" when the log says how many ran."""
import hashlib, re, sys

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
# A line that is an error by itself.
ERROR = re.compile(r"""
    ^\s*(error|fatal|fail|failed|failure|panic)\b(\[[A-Z]*\d+\])?\s*(:|!|\s-\s)   # error[E0308]: rustc, git, tsc, make
  | ^[^\s:]+:\d+(:\d+)?:\s*(fatal\s+)?error\b                                      # file:12:3: error: swift, clang
  | ^\S+\(\d+,\d+\):\s*error\b                                                     # file(12,3): error TS2304
  | ^\s*(FAIL|FAILED|ERROR|✘|✕|✗|●)(\s|$)                                          # pytest, jest, swift testing, go, shell tests
  | ^\s*---\s*FAIL: | ^\s*not\ ok\b                                                # go, TAP
  | ^\s*test\s.+\.\.\.\s*FAILED\s*$ | \bpanicked\ at\b                              # cargo test
  | ^Test\ Case\s.+\sfailed\b                                                      # XCTest
  | ^Traceback\ \(most\ recent | ^E\s{2,}\S                                        # python
  | ^(\w+\.)*\w*(Error|Exception)(:|$)
  | ^\s*(Uncaught|Unhandled)\s | \b(SCRIPT|USER|PARSE)\ ERROR:                       # js, Godot
  | ^\s*\d+:\d+\s+error\s                                                          # eslint
  | ^\s*(RuleID|scanner\ error):?\s | command\ not\ found | [Ss]egmentation\ fault | No\ space\ left\ on\ device
  | \b(Assertion|assertion)\b.*\bfailed\b
""", re.X | re.I)
# Case matters for the bare words: "fail" and "error" open many harmless lines.
BARE = re.compile(r"^\s*(fail|failed|error|failure)\s", re.I)
# Where it is, printed after the error by rustc, python, jest, node and the secret scan.
PLACE = re.compile(r"^\s*(-->|location:|at\s|File\s\"|File:|Commit:|❯|left:|right:|Expected|Received|expected|actual|\d+\s*\||\|)|^[^\s:]+\.\w+:\d+")
# The count a tool closes with.
TOTAL = re.compile(r"^\s*(test result:|=+ .*\b(passed|failed)\b.*=+|Tests?:?\s+\d|Executed \d+ tests?|Test run with \d+|#\s(pass|fail)\s\d|\d+ (passed|failed|failing|passing)\b|Ran \d+ tests?|GATE=)", re.I)
NOTHING = re.compile(r"\b(0|no) (errors?|failed|failures?)\b|\.\.\. ok\s*$|^\s*ok\b", re.I)
COUNT = [(re.compile(p, re.I), add) for p, add in (
    (r"^test result: \w+\. (\d+) passed; (\d+) failed", True), (r"^\s*Executed (\d+) tests?", False), (r"Test run with (\d+) tests?", False),
    (r"^Tests:.*?(\d+) total", False), (r"^=+ .*?(\d+) passed", False), (r"^# tests (\d+)", False), (r"^Ran (\d+) tests?", False))]


def is_error(line):
    if not ERROR.search(line): return False
    if BARE.match(line) and not re.match(r"^\s*(FAIL|FAILED|ERROR)\s", line): return False
    return not (NOTHING.search(line) and not re.search(r"\b[1-9]\d* (errors?|failed|failures?)\b", line))


def plain(line): return re.sub(r"\d+", "", re.sub(r"\b(0x)?[0-9a-f]{7,}\b", "", line)).strip()


def unplaced(line): # the error as it reads, without line numbers, times and hashes: "got 4" and "got 5" stay two failures
    line = re.sub(r":\d+(:\d+)?\b|\(\d+,\d+\)|^\s*\d+(?=\s*\|)", "", line)
    return re.sub(r"\b(0x)?(?=[0-9a-f]*\d)[0-9a-f]{7,}\b|\b\d+(\.\d+)?\s?m?s\b", "", line).strip()


def errors(lines, most):
    kept, seen, last, i = [], set(), -1, 0
    while i < len(lines) and len(kept) < most:
        if is_error(lines[i]) and not TOTAL.match(lines[i]):
            mark, block = plain(lines[i]), [lines[i]]
            j = i + 1
            tap = re.match(r"^\s*not ok\b", lines[i], re.I) # its details are a small YAML block, "error:" among them
            while j < len(lines) and len(block) < 5 and lines[j].strip() and (tap and j < i + 12 or PLACE.search(lines[j])):
                if tap and re.match(r"^\s*(not )?ok\b|^\s*\.\.\.$", lines[j]) or not tap and is_error(lines[j]): break
                if PLACE.search(lines[j]) or re.match(r"^\s+error:\s*['\"\w]", lines[j]): block.append(lines[j])
                j += 1
            # The same message at two places is two errors: the place counts in the mark, without its line number.
            key = (mark, plain(block[1]) if len(block) > 1 else "")
            if key not in seen:
                seen.add(key); kept += block
            i = j
        else: i += 1
    return kept[:most]


def main(args):
    most, sig, count = 40, False, False
    while args and args[0].startswith("--"):
        a = args.pop(0)
        if a == "--max": most = int(args.pop(0))
        elif a == "--sig": sig = True
        elif a == "--count": count = True
    with open(args[0], "rb") as h: raw = h.read()
    # A progress bar rewrites its line with \r: only the last state counts.
    lines = [ANSI.sub("", l.rstrip("\r").rsplit("\r", 1)[-1]).rstrip() for l in raw.decode("utf-8", "replace").split("\n")]
    if count:
        total = 0
        for rx, add in COUNT:
            hits = [m for m in map(rx.search, lines) if m]
            if hits:
                total = sum(int(m[1]) + int(m[2]) for m in hits) if add else max(int(m[1]) for m in hits); break
        if total: print(f"{total} test{'s' if total != 1 else ''}")
        return 0
    found = errors(lines, 400 if sig else most)
    if not found: return 1
    if sig:
        print(hashlib.sha1("\n".join(sorted({unplaced(l) for l in found})).encode()).hexdigest()[:12]); return 0
    ends = [l for l in lines if TOTAL.match(l) and re.search(r"fail|error", l, re.I) and not re.search(r"\b0 failed\b", l)]
    # How the log ends, too: a run that was killed may hold only harmless errors from long before.
    end = [l for l in lines if l.strip()][-3:]
    end = [] if set(end) & set(found + ends) else ["(the log ends:)"] + end
    for l in found[:most - min(2, len(ends)) - len(end)] + ends[-2:] + end: print(l if len(l) <= 300 else l[:297] + "...")
    return 0


if __name__ == "__main__": sys.exit(main(sys.argv[1:]))
