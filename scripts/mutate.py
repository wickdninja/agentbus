#!/usr/bin/env python3
"""Mutation check: break one behaviour of bin/agentbus on purpose and require a test to notice.

  python3 scripts/mutate.py NAME            run one mutation from tests/mutations.json
  python3 scripts/mutate.py --all           run every mutation whose test file exists
  python3 scripts/mutate.py --list          print the names
  --mutations FILE                          use another mutations file (tests/test_mutations.sh does)
  -j N, --jobs N                            run N mutations at once (default min(cpu count, 4); the environment
                                            variable AGENTBUS_MUTATION_JOBS sets it too, -j wins)
  --shard I/N                               with --all or --list: only shard I of N (1 <= I <= N), so CI can run the
                                            entries on N machines; the shards are disjoint and together hold every entry

tests/mutations.json is an array of {"name", "file", "find", "replace", "count", "run", "expect"}, plus an
optional "after" (the stream that adds the test, shown when the entry is skipped):
  file     the file to mutate, relative to the repo root (bin/agentbus)
  find     a regex (re.MULTILINE); replace is its re.sub template
  count    how many times find must match; any other number is a stale mutation and fails loudly
  run      the test file that must fail against the mutated copy
  expect   text that must appear in the test's own FAIL line: the mutation counts as killed only when the test
           fails for that reason, not when it crashes, times out, or cannot find its interpreter

Each distinct test file is first run unmutated and must pass (exit 77 skips its entries). The mutated run is then
classified: KILLED (exit non-zero, a FAIL line holding `expect`), WRONG (a FAIL line without it), SURVIVED (exit 0, or
exit 77 from a file that ended in all_passed with a section skipped: every assertion it ran held), TIMEOUT (over
MUTATE_TIMEOUT seconds, default 400, below run_all's per-file cap), CRASHED (any other non-zero exit with no FAIL line: a
traceback, a missing interpreter, a file that skipped itself), STALE (the pattern matches the wrong number of times).

Mutations are independent, so they run in a bounded pool of threads, each driving its own subprocess in its own
temp dir with its own HOME and TMPDIR (nothing shared between two running tests). Results print in file order,
whatever order they finish in, and the summary line is the same at any -j. Runs beside each other can starve one
another, and the hooks and some tests keep fixed time budgets, so with -j above 1 a baseline that fails, or a mutated
run that is WRONG, is run once more alone (a NOTE on stderr) and that run decides. Every run gets
AGENTBUS_MUTATION_RUN=1, which tests/test_hooks_claude_lifecycle.sh (TEST 22) reads to print its performance bounds instead of enforcing them.

A shard holds whole test files: the entries are grouped by the test file that must kill them (each file is run
unmutated once per shard that needs it, and that run costs as much as a mutated one), and the groups are dealt to
the shards heaviest first, each to the lightest shard so far (weight = (entries + 1) x the file's rough run time in
seconds from tests/mutation_costs.json, 30 for a file not listed there; ties go to the lower shard). The times only
steer the balance, never what runs: any numbers give disjoint shards that hold every entry. The split depends only
on the entries and that file, never on the clock, and inside a shard the order is the file's.

Every test, baseline or mutated, runs with its cwd in its own empty temp dir, never in the checkout (a checkout
sits under a folder that may hold a real bus, and a command run before the test's own cd would find it).

Every test runs in its own process group (a new session) with its output in a temp file, so the run ends when bash
exits, not when the last process holding its output does (issue #91). When bash exits, or the time runs out, the whole
group is ended (tests/run_capped.py's end_group: SIGTERM, a grace, SIGKILL), so nothing a test started outlives its run.
A run whose group still had members after bash exited is named on one line before the summary ("Leftover processes:",
also appended to $GITHUB_STEP_SUMMARY when set). Before a timed-out run's group is ended, every Python process still in it
gets SIGUSR1 and up to DUMP_WAIT_S to answer: bin/agentbus (under AGENTBUS_MUTATION_RUN) writes every thread's Python stack
to AGENTBUS_FAULT_FILE, a file in the run's own work dir, so it arrives whatever the test did with stderr (issue #91); a
Python that registers SIGUSR1 itself prints on its stderr. A TIMEOUT shows, in the closing "Not killed" block, its last
40 lines of output and fault-file stacks, then each process still running in its group with its ps state and wait
channel (a stopped T or blocked D process prints no stack). The block is longer than the 40 lines run_all.sh shows of a
failing file, so with $GITHUB_STEP_SUMMARY set the run's whole output after the signal and the fault file go there too,
and the block says so. SIGINT, SIGTERM or SIGHUP ends every running group the
same way, then this process dies of that signal.

The test runs from a shadow tree in a temp dir (symlinks to the checkout, the mutated file real), so BIN
in tests/lib.sh is the mutated copy; AGENTBUS_BIN names it too, which tests/lib.sh and
tests/agentbus_cmd.py honour (AGENTBUS_CMD is dropped so the copy is what runs). An entry whose
test file does not exist yet is skipped with a printed line.

Exit 0: every selected mutation killed. 1: a mutation survived, was killed for another reason, or timed out.
2: stale, crashed, a baseline that fails, or unusable (unknown name, bad file).
"""
import concurrent.futures
import importlib.util
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_FILE = os.path.join(ROOT, "tests", "mutations.json")
COSTS = os.path.join(ROOT, "tests", "mutation_costs.json")
DEFAULT_COST = 30.0
TIMEOUT = int(os.environ.get("MUTATE_TIMEOUT", "400"))
TAIL_LINES = 40  # of a timed-out run's output, in the closing block (run_all.sh shows the last 40 lines of a failing file)
DUMP_WAIT_S = 2.0  # the most a timed-out run's Python processes get to print their stacks (SIGUSR1) before the group ends
SUMMARY_DUMP_MAX = 64 << 10  # bytes of a timed-out run's output after the signal that go to $GITHUB_STEP_SUMMARY
_PYTHON = re.compile(r"python[0-9.]*", re.IGNORECASE)  # an interpreter's file name (macOS's framework build runs "Python")


def _load_capped():
    """tests/run_capped.py, by path: its killpg/end_group end a run's group (one copy of them). run_all.sh runs it
    with python3 -I and copies it alone, so it stays a standalone file and this imports it rather than the reverse."""
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tests", "run_capped.py")
    spec = importlib.util.spec_from_file_location("agentbus_run_capped", path)
    mod = importlib.util.module_from_spec(spec)
    keep, sys.dont_write_bytecode = sys.dont_write_bytecode, True  # no tests/__pycache__ in the checkout
    try:
        spec.loader.exec_module(mod)
    finally:
        sys.dont_write_bytecode = keep
    return mod


_capped = _load_capped()


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            entries = json.load(f)
    except (OSError, ValueError) as e:
        print("mutate: cannot read %s: %s" % (path, e), file=sys.stderr)
        sys.exit(2)
    if not isinstance(entries, list):
        print("mutate: %s must hold a JSON array" % path, file=sys.stderr)
        sys.exit(2)
    names = set()
    for e in entries:
        missing = [k for k in ("name", "file", "find", "replace", "count", "run", "expect") if k not in e]
        if missing:
            print("mutate: entry %r lacks %s" % (e.get("name"), ", ".join(missing)), file=sys.stderr)
            sys.exit(2)
        if e["name"] in names:
            print("mutate: duplicate name %r" % e["name"], file=sys.stderr)
            sys.exit(2)
        if not isinstance(e["expect"], str) or not e["expect"].strip():
            print("mutate: entry %r has an empty expect: name the FAIL text that must kill it" % e["name"], file=sys.stderr)
            sys.exit(2)
        names.add(e["name"])
    return entries


def shadow(root, tmp, rel, text):
    """A copy of the tree in tmp where every entry is a symlink to the checkout except the mutated
    file, which is a real file holding `text` (the directories on its way are real too). Returns
    the mutated file's path."""
    src, dst = root, tmp
    parts = rel.split("/")
    for i, part in enumerate(parts):
        for name in os.listdir(src):
            if name != part:
                os.symlink(os.path.join(src, name), os.path.join(dst, name))
        if i < len(parts) - 1:
            src, dst = os.path.join(src, part), os.path.join(dst, part)
            os.mkdir(dst)
    target = os.path.join(dst, parts[-1])
    with open(target, "w", encoding="utf-8") as f:
        f.write(text)
    shutil.copymode(os.path.join(src, parts[-1]), target)
    return target


def _env(copy, work):
    """The environment of one test run: nothing inherited that names a bus, a config dir or a home, and a HOME and
    TMPDIR of its own inside `work`, so two runs at once share no file."""
    env = dict(os.environ)
    # GITHUB_STEP_SUMMARY too: a test file that runs run_all.sh would append its tables to CI's summary, burying the
    # leftover-processes line (only mutate.py itself writes there).
    for k in ("AGENTBUS_CMD", "AGENTBUS_DB", "AGENTBUS_AGENT", "CODEX_HOME", "CLAUDE_CONFIG_DIR", "GITHUB_STEP_SUMMARY"):
        env.pop(k, None)
    home, tmpdir = os.path.join(work, "h"), os.path.join(work, "t")
    os.makedirs(home, exist_ok=True)
    os.makedirs(tmpdir, exist_ok=True)
    env["HOME"] = home
    env["TMPDIR"] = tmpdir
    env["AGENTBUS_BIN"] = copy
    env["AGENTBUS_MUTATION_RUN"] = "1"  # tests/test_hooks_claude_lifecycle.sh (TEST 22) prints its timing bounds instead of failing on them
    # Where bin/agentbus writes its stacks on SIGUSR1 (a timeout), whatever the test did with its stderr: the hook tests
    # send a hook's stderr to a file they remove. Outside h and t, so no test sees it.
    env["AGENTBUS_FAULT_FILE"] = os.path.join(work, "faults.txt")
    return env


class Signalled(BaseException):
    """SIGINT, SIGTERM or SIGHUP arrived: every running group is ended, then this process dies of the signal."""

    def __init__(self, signum):
        super().__init__(signum)
        self.signum = signum


_lock = threading.Lock()
_live = set()  # the Popen of every test running now; each leads its own process group
_stopping = False  # set once by stop_all: no new run starts after it
_leftovers = []  # "<label>: <commands>" for every run whose group still had members after bash exited


def _group_alive(pgid):
    """True while the group has a member that has not ended (macOS answers EPERM for a group of zombies only)."""
    try:
        os.killpg(pgid, 0)
    except (ProcessLookupError, PermissionError):
        return False
    return True


def _ps(columns):
    """ps -A -o COLUMNS output, or None when ps is missing, fails or does not know a column."""
    try:
        r = subprocess.run(["ps", "-A", "-o", columns], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else None


def _group_members(pgid):
    """(pid, state, wait channel, command line) of every process still in the group, from ps (state and wait channel
    "?" where ps has no such column); empty when ps is missing or the group is gone. Linux and macOS ps both have stat
    and wchan: a process stopped (T) or in uninterruptible sleep (D) prints no stack, and these name it anyway."""
    out, n = _ps("pgid=,pid=,stat=,wchan=,command="), 5
    if out is None:
        out, n = _ps("pgid=,pid=,command="), 3
    found = []
    for line in (out or "").splitlines():
        parts = line.split(None, n - 1)
        if len(parts) == n and parts[0] == str(pgid) and parts[1].isdigit():
            state, wchan = (parts[2], parts[3]) if n == 5 else ("?", "?")
            found.append((int(parts[1]), state, wchan, parts[-1].strip()))
    return found


def _group_commands(pgid):
    """The command lines still in the group, for a report."""
    return [cmd[:160] for _, _, _, cmd in _group_members(pgid)]


def _fault_size(fault):
    try:
        return os.stat(fault).st_size if fault else 0
    except OSError:
        return 0


def _read_fault(fault):
    """What the run's processes wrote to AGENTBUS_FAULT_FILE (their stacks), at most SUMMARY_DUMP_MAX bytes from its end."""
    if not fault:
        return b""
    try:
        with open(fault, "rb") as f:
            f.seek(max(0, os.fstat(f.fileno()).st_size - SUMMARY_DUMP_MAX))
            return f.read()
    except OSError:
        return b""


def _dump_stacks(pgid, members, log, fault=None):
    """SIGUSR1 to each Python process of `members` that is still in group `pgid` (a pid that left it may name another
    process by now), one at a time so two stacks never interleave: after each signal, wait until the run's output or the
    fault file has grown and then stayed still for 0.2 s, or the process's share of what is left of DUMP_WAIT_S has
    passed. Returns the output's size before the first signal. bin/agentbus answers with every thread's stack under
    AGENTBUS_MUTATION_RUN (into AGENTBUS_FAULT_FILE when that names a file, else on stderr); a Python that does not
    handle SIGUSR1 just ends, as the whole group is about to."""
    size = lambda: os.fstat(log.fileno()).st_size + _fault_size(fault)  # noqa: E731
    start = os.fstat(log.fileno()).st_size
    pids = [pid for pid, _, _, cmd in members if _PYTHON.fullmatch(os.path.basename((cmd.split() or [""])[0]))]
    end = time.monotonic() + DUMP_WAIT_S
    for i, pid in enumerate(pids):
        try:
            if os.getpgid(pid) != pgid:
                continue
            os.kill(pid, signal.SIGUSR1)
        except OSError:
            continue
        before = last = size()
        until, still = time.monotonic() + (end - time.monotonic()) / (len(pids) - i), 0.0
        while time.monotonic() < until and still < 0.2:
            time.sleep(0.05)
            now = size()
            still = still + 0.05 if now == last and now > before else 0.0
            last = now
    return start


def _summary_append(text):
    """Append text to $GITHUB_STEP_SUMMARY when it is set; a failure is one line on stderr."""
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if not summary:
        return
    try:
        with _lock, open(summary, "a", encoding="utf-8") as f:
            f.write(text)
    except OSError as err:
        print("mutate: cannot append to GITHUB_STEP_SUMMARY: %s" % err.strerror, file=sys.stderr)


def _summary_timeout(label, alive, after, stacks):
    """A timed-out run in the job summary: the processes still running, its whole output after SIGUSR1 and the stacks
    written to AGENTBUS_FAULT_FILE."""
    def block(title, text):
        text = text.rstrip("\n").replace("`", "'")
        return "%s:\n\n%s\n%s\n%s\n\n" % (title, fence, text, fence) if text else ""
    fence = "`" * 3
    running = "".join("- still running: %s\n" % c.replace("`", "'") for c in alive)
    shown = block("Output after SIGUSR1", after[-SUMMARY_DUMP_MAX:].decode("utf-8", "replace")) + block("AGENTBUS_FAULT_FILE", stacks) \
        or "(no stack: no Python process in the group printed one where this run could read it)\n\n"
    _summary_append("TIMEOUT %s after %ds\n\n%s\n%s" % (label, TIMEOUT, running, shown))


def stop_all():
    """End every running group (SIGTERM, a grace, SIGKILL) and let no new run start. Safe to call more than once."""
    global _stopping
    with _lock:
        _stopping = True
        procs = list(_live)
    for p in procs:
        _capped.killpg(p.pid, signal.SIGTERM)
    deadline = time.monotonic() + _capped.GRACE_S
    while time.monotonic() < deadline and any(_group_alive(p.pid) for p in procs):
        time.sleep(_capped.POLL_S)
    for p in procs:
        _capped.killpg(p.pid, signal.SIGKILL)


def _run(test, cwd, env, label):
    """(returncode or None on timeout, output text, processes alive in the group at the timeout (state, wait channel and
    command), the stacks they wrote to AGENTBUS_FAULT_FILE on SIGUSR1).

    bash leads its own group and writes to a temp file, so the wait ends when bash does (a background child that keeps
    the output open no longer holds the run), and then the whole group is ended."""
    with tempfile.TemporaryFile() as log:
        with _lock:
            if _stopping:
                return None, "", [], ""
            p = subprocess.Popen(["bash", test], env=env, cwd=cwd, stdin=subprocess.DEVNULL, stdout=log,
                                 stderr=subprocess.STDOUT, start_new_session=True)
            _live.add(p)
        alive, dumped, stacks, fault = [], None, "", env.get("AGENTBUS_FAULT_FILE")
        try:
            try:
                rc = p.wait(TIMEOUT)
            except subprocess.TimeoutExpired:
                members = _group_members(p.pid)
                rc, alive = None, ["[stat %s, wchan %s] %s" % (st, wc, cmd[:300]) for _, st, wc, cmd in members]
                dumped = _dump_stacks(p.pid, members, log, fault)  # before end_group: what is stuck says where
                stacks = _read_fault(fault).decode("utf-8", "replace")
            else:
                if _group_alive(p.pid):
                    cmds = _group_commands(p.pid)
                    with _lock:
                        _leftovers.append("%s: %s" % (label, "; ".join(cmds) or "(ended before it was listed)"))
        finally:
            _capped.end_group(p)
            with _lock:
                _live.discard(p)
        log.seek(0)  # only now: the test's processes shared this file offset, and they have all ended
        data = log.read()
        if dumped is not None:
            _summary_timeout(label, alive, data[dumped:], stacks)
        return rc, data.decode("utf-8", "replace"), alive, stacks


def leftover_line():
    """One line naming every run that left processes in its group after bash exited (they were ended)."""
    with _lock:
        held = list(_leftovers)
    if not held:
        return "Leftover processes: none"
    return "Leftover processes: %d run%s (%s)" % (len(held), "" if len(held) == 1 else "s", " | ".join(x[:300] for x in held))


_baselines = {}


def all_passed_with_skip(rc, out):
    """True for a file that ran everything it could and skipped a section (tests/lib.sh all_passed): exit 77, and the last
    line says so. Its assertions held, unlike a file that skipped itself (skip_test), which exits 77 too."""
    return rc == 77 and re.match(r"All .* (passed|killed)", (out.strip().splitlines() or [""])[-1]) is not None


def baseline(e, root):
    """'ok', 'skip:<reason>' or 'bad:<why>' for the unmutated test file, run once per file."""
    key = (root, e["run"])
    if key not in _baselines:
        test = os.path.join(root, e["run"])
        work = os.path.realpath(tempfile.mkdtemp(prefix="agentbus-mutation-"))
        try:
            rc, out = _run(test, work, _env(os.path.join(root, "bin", "agentbus"), work), "baseline " + e["run"])[:2]
        finally:
            shutil.rmtree(work, ignore_errors=True)
        if rc == 0:
            _baselines[key] = "ok"
        elif all_passed_with_skip(rc, out):
            _baselines[key] = "ok"
        elif rc == 77:
            skips = [x for x in out.splitlines() if x.startswith("SKIP")]
            _baselines[key] = "skip:" + (skips[-1][5:].strip() if skips else "no reason")
        elif rc is None:
            _baselines[key] = "bad:timed out after %ds" % TIMEOUT
        else:
            fails = [x for x in out.splitlines() if x.startswith("FAIL")] or out.strip().splitlines()[-1:]
            _baselines[key] = "bad:rc %d: %s" % (rc, (fails[-1] if fails else "")[:160])
    return _baselines[key]


def shadow_run(e, mutated, root):
    work = os.path.realpath(tempfile.mkdtemp(prefix="agentbus-mutation-"))
    tmp = os.path.join(work, "s")
    os.mkdir(tmp)
    try:
        copy = shadow(root, tmp, e["file"], mutated)
        test = os.path.join(root, e["run"])
        rel = os.path.relpath(test, root)
        shadow_test = test if rel.startswith("..") else os.path.join(tmp, rel)  # a test outside the tree runs in place
        # AGENTBUS_BIN is the CLI under test: the mutated copy only when the CLI is what is mutated.
        cli = copy if e["file"] == "bin/agentbus" else os.path.join(tmp, "bin", "agentbus")
        return _run(shadow_test, work, _env(cli, work), "mutated " + e["name"])
    finally:
        shutil.rmtree(work, ignore_errors=True)


def prepare(e, root):
    """Everything before the mutated run. Returns ('done', verdict, line) when the entry is settled without one, or
    ('baseline', mutated) when it needs its test file's unmutated result first."""
    name = e["name"]
    test = os.path.join(root, e["run"])
    if not os.path.isfile(test):
        after = " (after %s)" % e["after"] if e.get("after") else ""
        return ("done", "skipped", "SKIP %s: %s does not exist yet%s" % (name, e["run"], after))
    src = os.path.join(root, e["file"])
    try:
        with open(src, encoding="utf-8") as f:
            text = f.read()
    except OSError as err:
        return ("done", "stale", "STALE %s: cannot read %s: %s" % (name, e["file"], err))
    try:
        mutated, n = re.subn(e["find"], e["replace"], text, flags=re.MULTILINE)
    except re.error as err:
        return ("done", "stale", "STALE %s: bad pattern: %s" % (name, err))
    if n != e["count"]:
        return ("done", "stale", "STALE %s: pattern matched %d times in %s, the entry says %d" % (name, n, e["file"], e["count"]))
    if mutated == text:
        return ("done", "stale", "STALE %s: the replacement changes nothing" % name)
    return ("baseline", mutated)


def after_baseline(e, root):
    """('done', verdict, line) when the unmutated test file settles the entry, else None."""
    name = e["name"]
    base = baseline(e, root)
    if base.startswith("skip:"):
        return ("done", "skipped", "SKIP %s: %s skips unmutated (%s)" % (name, e["run"], base[5:]))
    if base.startswith("bad:"):
        return ("done", "broken", "BROKEN %s: %s fails before any mutation (%s)" % (name, e["run"], base[4:]))
    return None


def classify(e, rc, out, alive=(), stacks=""):
    """(verdict, line, detail) for the mutated run's result. detail: more lines for the closing block (a timeout's last
    output lines, then the stacks its processes wrote to AGENTBUS_FAULT_FILE, both within the last TAIL_LINES, then the
    processes still running), else empty."""
    verdict, line = _verdict(e, rc, out)
    detail = []
    if verdict == "timeout":
        # The output, then the live commands: run_all.sh shows only the last 40 lines of a failing file, and the end of
        # the output (the stacks SIGUSR1 printed) and the commands are what name the hang.
        lines = out.rstrip("\n").splitlines()
        if stacks.strip():
            lines += ["(stacks written to AGENTBUS_FAULT_FILE:)"] + stacks.rstrip("\n").splitlines()
        tail = lines[-TAIL_LINES:]
        detail = ["| " + x[:200] for x in tail] or ["| (no output)"]
        detail += ["still running: " + c for c in list(alive)[:5]]
        if os.environ.get("GITHUB_STEP_SUMMARY"):
            detail.append("the full Python stacks are in the job summary")
    return verdict, line, detail


def _verdict(e, rc, out):
    name = e["name"]
    if rc is None:
        return "timeout", "TIMEOUT %s: %s ran past %ds on the mutated copy" % (name, e["run"], TIMEOUT)
    fails = [x for x in out.splitlines() if x.startswith("FAIL")]
    if rc == 0 or (all_passed_with_skip(rc, out) and not fails):
        return "survived", "SURVIVED %s: %s passed against the mutated copy" % (name, e["run"])
    if rc in (77, 124, 126, 127) or not fails:
        tail = (out.strip().splitlines() or ["(no output)"])[-1]
        return "crashed", "CRASHED %s: %s exited %d with no FAIL line: %s" % (name, e["run"], rc, tail[:160])
    hit = [x for x in fails if e["expect"] in x]
    if not hit:
        return "wrong", "WRONG %s: %s failed for another reason: %s (wanted %r)" % (name, e["run"], fails[-1][:160], e["expect"])
    return "killed", "KILLED %s: %s rc %d: %s" % (name, e["run"], rc, hit[0][:160])


def run_one(e, root=ROOT):
    """Returns 'killed', 'wrong', 'survived', 'timeout', 'crashed', 'stale', 'broken' or 'skipped'; prints one line."""
    step = prepare(e, root)
    if step[0] == "baseline":
        step = after_baseline(e, root) or ("test", step[1])
    if step[0] == "done":
        print(step[2])
        return step[1]
    verdict, line, _ = classify(e, *shadow_run(e, step[1], root))
    print(line)
    return verdict


def run_all(picked, jobs, root=ROOT):
    """Run the entries on up to `jobs` threads (each one waits on its own subprocess); print one line per entry in
    the order given, as soon as it and every entry before it are settled. Returns the verdicts in that order."""
    steps = [prepare(e, root) for e in picked]
    keys, first = set(), []
    for e, st in zip(picked, steps):  # one unmutated run per test file, in the pool as well
        if st[0] == "baseline" and (root, e["run"]) not in keys:
            keys.add((root, e["run"]))
            first.append(e)
    pool = concurrent.futures.ThreadPoolExecutor(max_workers=max(1, jobs))
    try:
        for f in [pool.submit(baseline, e, root) for e in first]:
            f.result()
        # A baseline that failed while other test files ran beside it may only have been starved (the timing tests keep
        # fixed budgets): run each such file once more with the machine to itself before it makes its entries BROKEN.
        for e in first:
            key = (root, e["run"])
            if _baselines.get(key, "").startswith("bad:") and jobs > 1:
                first_try = _baselines.pop(key)
                again = baseline(e, root)
                print(f"NOTE {e['run']}: failed beside other files ({first_try[4:100]}); run alone: "
                      + ("ok" if again == "ok" else again[:100]), file=sys.stderr, flush=True)
        pending = []
        for e, st in zip(picked, steps):
            if st[0] == "baseline":
                st = after_baseline(e, root) or ("test", st[1])
            pending.append(st if st[0] == "done" else ("run", st[1], pool.submit(lambda e=e, m=st[1]: classify(e, *shadow_run(e, m, root)))))
        results, missed = [], []
        for e, st in zip(picked, pending):
            detail = []
            if st[0] == "done":
                verdict, line = st[1], st[2]
            else:
                _, mutated, future = st
                verdict, line, detail = future.result()
                # The same for a mutated run that failed for another reason beside other runs: a hook stalled past its
                # budget (bin/agentbus HOOK_HOLD_S, HOOK_LIMIT_S) exits 0 with no output, so an earlier assertion fails on
                # the empty text first (issue #73). Run it once more with the pool drained, as the test jobs run the file,
                # and take that verdict; a mutation that is really killed for another reason is WRONG again.
                if verdict == "wrong" and jobs > 1:
                    pool.shutdown(wait=True)
                    verdict, again, detail = classify(e, *shadow_run(e, mutated, root))
                    print(f"NOTE {e['name']}: failed for another reason beside other runs ({line[:200]}); run alone: {again[:200]}",
                          file=sys.stderr, flush=True)
                    line = again
            print(line, flush=True)
            results.append(verdict)
            if verdict not in ("killed", "skipped"):
                missed.append((line, detail))
        if missed:  # again at the end: run_all.sh shows only the last lines of a failing file
            print("Not killed (%d):" % len(missed))
            for line, detail in missed:
                print("  " + line[:300], flush=True)
                for x in detail:
                    print("    " + x, flush=True)
        report_leftovers()
        return results
    except BaseException:
        # Interrupted: end every running test now, so the shutdown below waits for nothing (a run would otherwise
        # hold its thread up to MUTATE_TIMEOUT), and start no new one.
        stop_all()
        pool.shutdown(wait=False, cancel_futures=True)
        raise
    finally:
        pool.shutdown(wait=True)


def report_leftovers():
    """Print the leftover-processes line, and append it to $GITHUB_STEP_SUMMARY when that is set (so a green CI run
    still says whether a test left processes behind)."""
    line = leftover_line()
    print(line, flush=True)
    _summary_append(line + "\n")


def _on_signal(signum, _frame):
    for s in _capped.FORWARDED:  # the first one decides; any later one would only interrupt the cleanup
        signal.signal(s, signal.SIG_IGN)
    raise Signalled(signum)


def parse_shard(spec):
    """(i, n) from 'I/N' with 1 <= I <= N, else None."""
    m = re.fullmatch(r"([0-9]+)/([0-9]+)", spec or "")
    if not m or not 1 <= int(m.group(1)) <= int(m.group(2)):
        return None
    return int(m.group(1)), int(m.group(2))


def file_costs():
    try:
        with open(COSTS, encoding="utf-8") as f:
            costs = json.load(f)
        return {k: float(v) for k, v in costs.items() if float(v) > 0}
    except (OSError, ValueError, AttributeError):
        return {}


def shard_entries(entries, i, n, costs=None):
    """The entries of shard i (1-based) of n, in file order. Entries of one test file stay together, so a shard runs
    only the baselines it needs; the groups go heaviest first to the lightest shard (ties: the lower one)."""
    costs = file_costs() if costs is None else costs
    groups = {}
    for e in entries:
        groups.setdefault(e["run"], []).append(e)
    weight = {r: (len(g) + 1) * costs.get(r, DEFAULT_COST) for r, g in groups.items()}
    loads, owner = [0.0] * n, {}
    for run in sorted(groups, key=lambda r: (-weight[r], r)):
        k = min(range(n), key=lambda j: (loads[j], j))
        owner[run] = k
        loads[k] += weight[run]
    return [e for e in entries if owner[e["run"]] == i - 1]


def default_jobs():
    raw = os.environ.get("AGENTBUS_MUTATION_JOBS", "").strip()
    if not raw:
        return max(1, min(os.cpu_count() or 1, 4))
    if not raw.isdigit() or int(raw) < 1:
        print("mutate: AGENTBUS_MUTATION_JOBS must be a whole number of 1 or more, not %r" % raw, file=sys.stderr)
        sys.exit(2)
    return int(raw)


def main(argv):
    path, args, jobs, shard = DEFAULT_FILE, [], None, None
    it = iter(argv)
    for a in it:
        if a == "--mutations":
            path = next(it, None)
            if not path:
                print("mutate: --mutations needs a file", file=sys.stderr)
                return 2
        elif a in ("-j", "--jobs"):
            v = next(it, None)
            if v is None or not v.isdigit() or int(v) < 1:
                print("mutate: %s needs a whole number of 1 or more" % a, file=sys.stderr)
                return 2
            jobs = int(v)
        elif a == "--shard":
            v = next(it, None)
            shard = parse_shard(v)
            if shard is None:
                print("mutate: --shard needs I/N with 1 <= I <= N, not %r" % v, file=sys.stderr)
                return 2
        else:
            args.append(a)
    if len(args) != 1 or args[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if args[:1] in (["-h"], ["--help"]) else 2
    entries = load(path)
    if shard and args[0] not in ("--all", "--list"):
        print("mutate: --shard goes with --all or --list", file=sys.stderr)
        return 2
    if shard:
        entries = shard_entries(entries, *shard)
    if args[0] == "--list":
        for e in entries:
            print(e["name"])
        return 0
    if args[0] == "--all":
        picked = entries
    else:
        picked = [e for e in entries if e["name"] == args[0]]
        if not picked:
            print("mutate: no mutation named %r (see --list)" % args[0], file=sys.stderr)
            return 2
    # The handlers raise in the main thread, which waits on the pool; run_all then ends every running group before it
    # unwinds. This process then dies of the signal, as tests/run_capped.py does, so the shell running it sees it.
    for s in _capped.FORWARDED:
        signal.signal(s, _on_signal)
    try:
        results = run_all(picked, jobs if jobs is not None else default_jobs())
    except (KeyboardInterrupt, Signalled) as err:
        for s in _capped.FORWARDED:
            signal.signal(s, signal.SIG_IGN)
        stop_all()  # run_all has already; again for a signal that came after it returned
        print("mutate: interrupted", file=sys.stderr, flush=True)
        signum = getattr(err, "signum", signal.SIGINT)
        sys.stdout.flush()
        signal.signal(signum, signal.SIG_DFL)
        os.kill(os.getpid(), signum)
        time.sleep(1)  # the signal is delivered before this returns; never reached
        return 128 + signum
    print("%d killed, %d survived, %d wrong reason, %d timed out, %d crashed, %d stale, %d broken, %d skipped" % tuple(
        results.count(k) for k in ("killed", "survived", "wrong", "timeout", "crashed", "stale", "broken", "skipped")))
    if any(r in results for r in ("stale", "crashed", "broken")):
        return 2
    if any(r in results for r in ("survived", "wrong", "timeout")):
        return 1
    if not [r for r in results if r != "skipped"]:
        print("mutate: nothing ran", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
