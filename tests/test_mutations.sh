#!/bin/bash
set -euo pipefail
# Mutation checks: every entry in tests/mutations.json breaks one behaviour of bin/agentbus on
# purpose (scripts/mutate.py) and the named test file must fail against the broken copy. Also checks
# the harness itself: a stale pattern fails loudly, a mutation that survives fails the run, a test
# that is not there yet is skipped with a printed line, and a harmless change survives a real test
# (so a kill means the behaviour broke, not the shadow tree). Ends: All mutations killed (N).
. "$(dirname "$0")/lib.sh"
ROOT="$TESTS_DIR/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
M="$PY $ROOT/scripts/mutate.py"
# mutate.py appends its leftover-processes line to $GITHUB_STEP_SUMMARY: only TEST 8's real run writes CI's summary.
STEP_SUMMARY=${GITHUB_STEP_SUMMARY:-}; unset GITHUB_STEP_SUMMARY
VER=$(sed -n 's/^__version__ = "\(.*\)"$/\1/p' "$ROOT/bin/agentbus")   # the line most entries below mutate
[ -n "$VER" ] || fail "no __version__ line in bin/agentbus"
# Test files the harness runs. Each passes on the real bin/agentbus; ones that "see the mutation" fail when the copy
# they are handed carries the marker (so a kill proves AGENTBUS_BIN is the mutated copy).
printf '#!/bin/bash\nexit 0\n' > "$T/passes.sh"
printf '#!/bin/bash\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then echo "FAIL: marker seen"; exit 1; fi\n' > "$T/marker.sh"
printf '#!/bin/bash\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then echo "FAIL: marker seen"; exit 1; fi\n' > "$T/other.sh"
printf '#!/bin/bash\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then exit 127; fi\n' > "$T/nofail.sh"
printf '#!/bin/bash\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then sleep 30; fi\n' > "$T/slow.sh"
printf '#!/bin/bash\necho "FAIL: always"; exit 1\n' > "$T/broken.sh"
printf '#!/bin/bash\necho "SKIP: needs a thing"; exit 77\n' > "$T/skips.sh"   # skip-ok: throwaway test file
printf '#!/bin/bash\necho "SKIP: a section"; echo "All thing tests passed"; exit 77\n' > "$T/partpass.sh"   # skip-ok: throwaway test file, ends the way all_passed does when a section was skipped
printf '#!/bin/bash\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then echo "SKIP: broke itself"; exit 77; fi\n' > "$T/skipsmutated.sh"   # skip-ok: throwaway test file
# entry NAME RUN FIND COUNT EXPECT [REPLACE]: a one-entry mutations file at $T/m.json.
entry() {
  "$PY" - "$T/m.json" "$1" "$2" "$3" "$4" "$5" "${6:-__version__ = \"$VER\"  # MUTATION-MARKER}" <<'PY'
import json, sys
path, name, run, find, count, expect, replace = sys.argv[1:8]
json.dump([{"name": name, "file": "bin/agentbus", "find": find, "replace": replace, "count": int(count), "run": run, "expect": expect}], open(path, "w"))
PY
}
F="^__version__ = \"$VER\"\$"
status() { local rc=0; MUTATE_TIMEOUT="${MUTATE_TIMEOUT:-60}" $M --mutations "$T/m.json" "$1" >"$T/out" 2>&1 || rc=$?; echo "$rc"; }

echo "TEST 1: a test that passes unmutated and fails on the broken copy, for the stated reason, kills the mutation"
entry "kill" "$T/marker.sh" "$F" 1 "marker seen"
[ "$(status kill)" = 0 ] && grep -q '^KILLED kill: .*FAIL: marker seen' "$T/out" || fail "a failing test did not kill: $(cat "$T/out")"
ok "killed, and AGENTBUS_BIN names the mutated copy"

echo "TEST 2: a mutation that survives fails the run"
entry "survive" "$T/passes.sh" "$F" 1 "x"
[ "$(status survive)" = 1 ] && grep -q '^SURVIVED survive' "$T/out" || fail "a passing test was not reported as a survivor: $(cat "$T/out")"
entry "partsurvive" "$T/partpass.sh" "$F" 1 "x"
[ "$(status partsurvive)" = 1 ] && grep -q '^SURVIVED partsurvive' "$T/out" || fail "a mutated run that reported all passed with a section skipped (exit 77) was not a survivor: $(cat "$T/out")"
entry "skipsmutated" "$T/skipsmutated.sh" "$F" 1 "x"
[ "$(status skipsmutated)" = 2 ] && grep -q '^CRASHED skipsmutated: .*exited 77 with no FAIL line: SKIP: broke itself' "$T/out" || fail "a mutated run that skipped itself instead of finishing was not a crash: $(cat "$T/out")"
ok "survivor exits 1, also when the file ran all it could and exited 77"

echo "TEST 3: a test that fails for another reason, crashes, or times out is not a kill"
entry "wrong" "$T/other.sh" "$F" 1 "a different reason"
[ "$(status wrong)" = 1 ] && grep -q '^WRONG wrong: .*failed for another reason' "$T/out" || fail "wrong reason counted as a kill: $(cat "$T/out")"
entry "crash" "$T/nofail.sh" "$F" 1 "x"
[ "$(status crash)" = 2 ] && grep -q '^CRASHED crash: .*exited 127 with no FAIL line' "$T/out" || fail "a crash (exit 127, no FAIL line) counted as a kill: $(cat "$T/out")"
entry "slow" "$T/slow.sh" "$F" 1 "x"
[ "$(MUTATE_TIMEOUT=2 status slow)" = 1 ] && grep -q '^TIMEOUT slow: ' "$T/out" && ! grep -q '^KILLED' "$T/out" || fail "a timeout counted as a kill: $(cat "$T/out")"
ok "WRONG, CRASHED and TIMEOUT are their own statuses and not kills"

# gone PID...: true when every pid is non-empty and no longer running (a zombie not yet reaped has ended: kill -0 still sees it).
gone() { local p s; for p in "$@"; do [ -n "$p" ] || return 1; s=$(ps -o stat= -p "$p" 2>/dev/null) || continue; case "$s" in *Z*|"") ;; *) return 1 ;; esac; done; }
# end_recorded PID...: the cleanup when a test fails: only pids the fixture itself recorded.
end_recorded() { local p; for p in "$@"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; }

echo "TEST 3b: a run that fails with a process still in the background holding its output is KILLED at once, and that process is ended"
# Bug it catches: issue #91, the run waited for the end of its output, so a background child that kept stdout open made a
# failing test a TIMEOUT, and the child outlived the run.
cat > "$T/leaves.sh" <<EOF
#!/bin/bash
grep -q MUTATION-MARKER "\$AGENTBUS_BIN" || exit 0
sleep 600 &
echo \$! > "$T/bgpid"
echo "FAIL: marker seen"; exit 1
EOF
entry "leaves" "$T/leaves.sh" "$F" 1 "marker seen"
: > "$T/bgpid"; : > "$T/summary"
rc=$(GITHUB_STEP_SUMMARY="$T/summary" MUTATE_TIMEOUT=30 status leaves)
bg=$(cat "$T/bgpid")
gone "$bg" || { end_recorded "$bg"; fail "the background child (pid '${bg}') outlived the run (rc $rc): $(cat "$T/out")"; }
[ "$rc" = 0 ] && grep -q '^KILLED leaves: .*FAIL: marker seen' "$T/out" && ! grep -q '^TIMEOUT' "$T/out" || fail "a failing run with a background child was not KILLED (rc $rc): $(cat "$T/out")"
grep -q '^Leftover processes: 1 run (mutated leaves: .*sleep 600' "$T/out" || fail "the leftover-processes line does not name the run: $(cat "$T/out")"
grep -q '^Leftover processes: 1 run (mutated leaves: .*sleep 600' "$T/summary" || fail "the leftover-processes line is not in GITHUB_STEP_SUMMARY: $(cat "$T/summary")"
entry "kill" "$T/marker.sh" "$F" 1 "marker seen"
: > "$T/summary"
[ "$(GITHUB_STEP_SUMMARY="$T/summary" status kill)" = 0 ] && grep -qx 'Leftover processes: none' "$T/out" && grep -qx 'Leftover processes: none' "$T/summary" || fail "a clean run does not say it left nothing: $(cat "$T/out" "$T/summary")"
ok "KILLED at once, the child ended, and the run named on the leftover line (stdout and step summary)"

echo "TEST 3c: a run that really hangs is still TIMEOUT, and the end block shows its last output and what was still running"
cat > "$T/hangs.sh" <<'EOF'
#!/bin/bash
grep -q MUTATION-MARKER "$AGENTBUS_BIN" || exit 0
for i in $(seq 1 60); do echo "progress line $i"; done
sleep 30
EOF
entry "hangs" "$T/hangs.sh" "$F" 1 "x"
[ "$(MUTATE_TIMEOUT=3 status hangs)" = 1 ] && grep -q '^TIMEOUT hangs: ' "$T/out" || fail "a hanging run was not TIMEOUT: $(cat "$T/out")"
sed -n '/^Not killed/,$p' "$T/out" > "$T/notkilled"
grep -q 'progress line 60$' "$T/notkilled" && grep -q 'progress line 21$' "$T/notkilled" && ! grep -q 'progress line 20$' "$T/notkilled" \
  && grep -q 'still running: .*sleep 30' "$T/notkilled" || fail "the Not killed block lacks the last 40 output lines or the commands still running: $(cat "$T/out")"
# run_all.sh shows the last 40 lines of a failing file, and TEST 8's own FAIL line is the last of them: 39 of mutate.py's.
tail -n 39 "$T/out" | grep -q 'progress line 60$' && tail -n 39 "$T/out" | grep -q 'still running: .*sleep 30' \
  || fail "the timed-out run's last line or its live commands are not in the last lines run_all.sh shows: $(cat "$T/out")"
ok "TIMEOUT, with its last 40 lines and its live commands after the Not killed line"

echo "TEST 3f: a timed-out run's Python processes print their stacks (SIGUSR1) before the group is ended, bin/agentbus's too"
# Bug it catches: issue #91, a plain join ran past 400 s on CI and the block showed only its command line, not where it was stuck.
cat > "$T/stuck.sh" <<EOF
#!/bin/bash
grep -q MUTATION-MARKER "\$AGENTBUS_BIN" || exit 0
echo "before the stuck commands"
"\${PYTHON:-python3}" -c 'import faulthandler,signal,sys,time; faulthandler.register(signal.SIGUSR1, all_threads=True); open(sys.argv[1], "w").close(); time.sleep(10**6)' "\$TMPDIR/ready" &
n=0; while [ ! -e "\$TMPDIR/ready" ] && [ \$n -lt 100 ]; do sleep 0.1; n=\$((n+1)); done
echo \$! > "$T/stuckpid"
AGENTBUS_DB="\$TMPDIR/stuck.db" AGENTBUS_TEST_PAUSE="before-connect=\$TMPDIR" "\${PYTHON:-python3}" "\$AGENTBUS_BIN" --as stuck join
EOF
entry "stuck" "$T/stuck.sh" "$F" 1 "x"
: > "$T/stuckpid"; : > "$T/summary"
rc=$(GITHUB_STEP_SUMMARY="$T/summary" MUTATE_TIMEOUT=5 status stuck)
[ "$rc" = 1 ] && grep -q '^TIMEOUT stuck: ' "$T/out" || fail "the stuck run was not TIMEOUT (rc $rc): $(cat "$T/out")"
gone "$(cat "$T/stuckpid")" || { end_recorded "$(cat "$T/stuckpid")"; fail "the stuck python outlived the run: $(cat "$T/out")"; }
sed -n '/^Not killed/,$p' "$T/out" > "$T/notkilled"
grep -q '| *File "<string>", line 1 in <module>' "$T/notkilled" \
  || fail "the Not killed block has no Python stack of the stuck python: $(cat "$T/out")"
grep -Eq '\| *File ".*/bin/agentbus", line [0-9]+ in _test_pause' "$T/notkilled" \
  || fail "the Not killed block has no Python stack of bin/agentbus (AGENTBUS_MUTATION_RUN registers SIGUSR1): $(cat "$T/out")"
tail -n 39 "$T/out" | grep -q 'in _test_pause' || fail "bin/agentbus's stack is not in the last lines run_all.sh shows: $(cat "$T/out")"
grep -q 'the full Python stacks are in the job summary' "$T/notkilled" || fail "the Not killed block does not say where the full stacks are: $(cat "$T/out")"
grep -q '^TIMEOUT mutated stuck' "$T/summary" && grep -q 'File "<string>", line 1 in <module>' "$T/summary" && grep -Eq 'bin/agentbus", line [0-9]+ in _test_pause' "$T/summary" \
  || fail "GITHUB_STEP_SUMMARY lacks the stuck run's stacks: $(cat "$T/summary")"
# Outside a mutation run bin/agentbus leaves SIGUSR1 alone: its default action ends the process, and no stack is printed.
d=$(mktemp -d)
(unset AGENTBUS_MUTATION_RUN; AGENTBUS_DB="$d/b.db" AGENTBUS_TEST_PAUSE="before-connect=$d" exec "$PY" "$ROOT/bin/agentbus" --as plain join) 2>"$d/err" &
pid=$!
n=0; while [ ! -e "$d/before-connect.reached" ]; do sleep 0.1; n=$((n+1)); [ $n -lt 100 ] || { end_recorded "$pid"; fail "the plain join never reached its pause: $(cat "$d/err")"; }; done
kill -USR1 "$pid"
rc=0; wait "$pid" 2>/dev/null || rc=$?   # 2>/dev/null: no job-death notice from bash
[ "$rc" -gt 128 ] && [ "$(kill -l $((rc - 128)))" = USR1 ] && ! grep -q 'File "' "$d/err" \
  || fail "outside a mutation run bin/agentbus handled SIGUSR1 (status $rc): $(cat "$d/err")"
ok "the stuck python and bin/agentbus printed their stacks into the block and the job summary; outside a mutation run SIGUSR1 ends agentbus"

echo "TEST 3g: a stuck bin/agentbus whose stderr went to a deleted file still shows its stack, and every live process shows its state"
# Bugs it catches: issue #91, the hook tests send a hook's stderr to a file they remove (tests/hooks_claude_lib.sh), so
# a stack printed on stderr never reached the block; and a stopped (T) or blocked (D) process prints no stack at all.
cat > "$T/hookstuck.sh" <<EOF
#!/bin/bash
grep -q MUTATION-MARKER "\$AGENTBUS_BIN" || exit 0
sleep 600 &
s=\$!; n=0; until ps -o command= -p \$s | grep -q '^sleep 600' || [ \$n -ge 100 ]; do sleep 0.05; n=\$((n+1)); done   # stopped after its exec
kill -STOP \$s
echo \$s > "$T/stoppedpid"
AGENTBUS_DB="\$TMPDIR/hook.db" AGENTBUS_TEST_PAUSE="before-connect=\$TMPDIR" "\${PYTHON:-python3}" "\$AGENTBUS_BIN" --as hookish join 2>"\$TMPDIR/hookerr" &
n=0; while [ ! -e "\$TMPDIR/before-connect.reached" ] && [ \$n -lt 100 ]; do sleep 0.1; n=\$((n+1)); done
rm -f "\$TMPDIR/hookerr"
echo "stderr file removed"
wait
EOF
entry "hookstuck" "$T/hookstuck.sh" "$F" 1 "x"
: > "$T/stoppedpid"; : > "$T/summary"
rc=$(GITHUB_STEP_SUMMARY="$T/summary" MUTATE_TIMEOUT=5 status hookstuck)
[ "$rc" = 1 ] && grep -q '^TIMEOUT hookstuck: ' "$T/out" || fail "the hookstuck run was not TIMEOUT (rc $rc): $(cat "$T/out")"
gone "$(cat "$T/stoppedpid")" || { kill -KILL "$(cat "$T/stoppedpid")" 2>/dev/null || true; fail "the stopped sleep outlived the run: $(cat "$T/out")"; }
sed -n '/^Not killed/,$p' "$T/out" > "$T/notkilled"
grep -q 'stderr file removed' "$T/notkilled" || fail "the fixture did not reach its removal: $(cat "$T/out")"
grep -Eq '\| *File ".*/bin/agentbus", line [0-9]+ in _test_pause' "$T/notkilled" \
  || fail "the block has no stack of the bin/agentbus whose stderr file was removed: $(cat "$T/out")"
tail -n 39 "$T/out" | grep -q 'in _test_pause' || fail "that stack is not in the last lines run_all.sh shows: $(cat "$T/out")"
grep -Eq 'bin/agentbus", line [0-9]+ in _test_pause' "$T/summary" || fail "GITHUB_STEP_SUMMARY lacks that stack: $(cat "$T/summary")"
grep -Eq '^    still running: \[stat T[^],]*, wchan [^]]+\] sleep 600$' "$T/notkilled" \
  || fail "the stopped sleep's line does not show its state T and a wait channel: $(cat "$T/out")"
grep -Eq '^    still running: \[stat [A-Z][^],]*, wchan [^]]+\] .*bin/agentbus --as hookish join' "$T/notkilled" \
  || fail "the stuck agentbus's line does not show its state and wait channel: $(cat "$T/out")"
ok "the stack reached the block and the job summary through AGENTBUS_FAULT_FILE; the stopped process shows state T"

echo "TEST 3d: SIGTERM to mutate.py ends the test it is running, children included, within 5 s"
cat > "$T/waits.sh" <<EOF
#!/bin/bash
grep -q MUTATION-MARKER "\$AGENTBUS_BIN" || exit 0
sleep 600 &
echo "\$\$ \$!" > "$T/waitpids.tmp"; mv "$T/waitpids.tmp" "$T/waitpids"
wait
EOF
entry "waits" "$T/waits.sh" "$F" 1 "x"
rm -f "$T/waitpids"
MUTATE_TIMEOUT=60 $M --mutations "$T/m.json" waits >"$T/out" 2>&1 &
mp=$!
n=0; while [ ! -s "$T/waitpids" ]; do sleep 0.1; n=$((n+1)); [ $n -lt 300 ] || { end_recorded "$mp"; fail "the hanging fixture never started: $(cat "$T/out")"; }; done
read -r p1 p2 < "$T/waitpids"
kill -TERM "$mp"
n=0; while ! gone "$p1" "$p2" "$mp"; do sleep 0.1; n=$((n+1)); [ $n -lt 50 ] || { end_recorded "$p2" "$p1" "$mp"; fail "5 s after SIGTERM to mutate.py (pid $mp) the test (pid $p1) or its child (pid $p2) still runs"; }; done
rc=0; wait "$mp" || rc=$?
[ "$rc" = 143 ] || fail "mutate.py did not die of the SIGTERM it was sent (status $rc): $(cat "$T/out")"
ok "the test and its child ended, and mutate.py died of the signal"

echo "TEST 3e: a timed-out run's children are ended with it, so none of them writes into the run's folders afterwards"
# Bug it catches: only bash was killed on a timeout; a child it started later recreated a folder in the run's TMPDIR, after
# the run had removed it (tests/test_mutations.sh then left a t.* folder behind).
cat > "$T/late.sh" <<EOF
#!/bin/bash
grep -q MUTATION-MARKER "\$AGENTBUS_BIN" || exit 0
printf '%s\n' "\$TMPDIR" > "$T/late.tmpdir"
( sleep 3; mkdir -p "\$TMPDIR/late" ) >/dev/null 2>&1 &
sleep 30
EOF
entry "late" "$T/late.sh" "$F" 1 "x"
rm -f "$T/late.tmpdir"
[ "$(MUTATE_TIMEOUT=2 status late)" = 1 ] && grep -q '^TIMEOUT late: ' "$T/out" || fail "the late fixture was not TIMEOUT: $(cat "$T/out")"
sleep 5
d=$(cat "$T/late.tmpdir" 2>/dev/null || true)
[ -n "$d" ] || fail "the late fixture never recorded its TMPDIR: $(cat "$T/out")"
[ ! -e "$d/late" ] || { rm -rf "${d%/t}"; fail "a child of the timed-out run created $d/late after the run ended"; }
ok "nothing of the timed-out run wrote anything after it ended"

echo "TEST 4: a test that fails before any mutation is BROKEN, never a kill (a missing interpreter looks like a kill otherwise)"
entry "broken" "$T/broken.sh" "$F" 1 "always"
[ "$(status broken)" = 2 ] && grep -q '^BROKEN broken: .*fails before any mutation' "$T/out" || fail "a baseline failure counted as a kill: $(cat "$T/out")"
entry "noint" "tests/test_init.sh" "$F" 1 "init failed" "__version__ = \"$VER\"  # a comment"
rc=0; PYTHON=/nonexistent/python3 $M --mutations "$T/m.json" noint >"$T/out" 2>&1 || rc=$?
[ "$rc" = 2 ] && grep -q '^BROKEN noint' "$T/out" && ! grep -q '^KILLED' "$T/out" || fail "a comment-only mutation under a missing interpreter was a kill (rc $rc): $(cat "$T/out")"
entry "skips" "$T/skips.sh" "$F" 1 "x"
[ "$(status skips)" = 2 ] && grep -q '^SKIP skips: .*skips unmutated (needs a thing)' "$T/out" && grep -q 'nothing ran' "$T/out" || fail "a skipping baseline was not reported: $(cat "$T/out")"
ok "broken and skipped baselines handled"

echo "TEST 5: a mutation whose pattern no longer matches fails the run instead of passing silently"
entry "stale-none" "$T/marker.sh" '^this line does not exist$' 1 "x"
[ "$(status stale-none)" = 2 ] && grep -q '^STALE stale-none: pattern matched 0 times' "$T/out" || fail "no match was not stale: $(cat "$T/out")"
entry "stale-count" "$T/marker.sh" "$F" 2 "x"
[ "$(status stale-count)" = 2 ] && grep -q '^STALE stale-count: pattern matched 1 times' "$T/out" || fail "wrong count was not stale: $(cat "$T/out")"
entry "stale-same" "$T/marker.sh" "$F" 1 "x" "__version__ = \"$VER\""
[ "$(status stale-same)" = 2 ] && grep -q '^STALE stale-same: the replacement changes nothing' "$T/out" || fail "a no-op replacement was not stale: $(cat "$T/out")"
entry "stale-regex" "$T/marker.sh" '(' 1 "x"
[ "$(status stale-regex)" = 2 ] || fail "a bad regex was not stale"
ok "stale mutations exit 2"

echo "TEST 5b: an entry with an empty expect is refused (it would accept any failure as a kill)"
entry "no-expect" "$T/marker.sh" "$F" 1 " "
[ "$(status no-expect)" = 2 ] && grep -q 'has an empty expect' "$T/out" || fail "an empty expect was accepted: $(cat "$T/out")"
ok "empty expect refused"

echo "TEST 6: an unknown name is a usage error; a test file that does not exist yet is skipped with a line"
entry "known" "$T/marker.sh" "$F" 1 "x"
[ "$(status nope)" = 2 ] || fail "unknown name did not exit 2"
entry "later" "$T/does-not-exist.sh" "$F" 1 "x"
"$PY" - "$T/m.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d[0]["after"] = "ws99"; json.dump(d, open(sys.argv[1], "w"))
PY
[ "$(status later)" = 2 ] && grep -q "^SKIP later: .*does-not-exist.sh does not exist yet (after ws99)" "$T/out" && grep -q 'nothing ran' "$T/out" || fail "a missing test file was not skipped and reported: $(cat "$T/out")"
ok "unknown name and not-yet-existing test handled"

echo "TEST 7: a harmless change survives a real test (the shadow tree runs the real suite)"
"$PY" - "$T/m.json" "$F" "$VER" <<'PY'
import json, sys
json.dump([{"name": "harmless", "file": "bin/agentbus", "find": sys.argv[2], "replace": '__version__ = "%s"  # harmless' % sys.argv[3], "count": 1, "run": "tests/test_init.sh", "expect": "x"}], open(sys.argv[1], "w"))
PY
[ "$(status harmless)" = 1 ] && grep -q '^SURVIVED harmless' "$T/out" || fail "a harmless change did not survive tests/test_init.sh: $(cat "$T/out")"
ok "tests/test_init.sh passes on a copy with a comment added"

echo "TEST 7a: a test file that only fails while another runs beside it is run again alone before it is BROKEN, and a file that always fails still is"
LOCK="$T/lockdir"
for n in 1 2; do
  printf '#!/bin/bash\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then echo "FAIL: marker seen"; exit 1; fi\nmkdir "%s" 2>/dev/null || { echo "FAIL: contended"; exit 1; }\nsleep 3; rmdir "%s"\n' "$LOCK" "$LOCK" >"$T/contend$n.sh"
done
"$PY" - "$T/m3.json" "$T/contend1.sh" "$T/contend2.sh" "$F" "$VER" <<'PY'
import json, sys
path, c1, c2, find, ver = sys.argv[1:6]
rep = '__version__ = "%s"  # MUTATION-MARKER' % ver
json.dump([{"name": "contend-one", "file": "bin/agentbus", "find": find, "replace": rep, "count": 1, "run": c1, "expect": "marker seen"},
           {"name": "contend-two", "file": "bin/agentbus", "find": find, "replace": rep, "count": 1, "run": c2, "expect": "marker seen"}], open(path, "w"))
PY
rc=0; MUTATE_TIMEOUT=60 $M --mutations "$T/m3.json" -j 2 --all >"$T/contend.out" 2>"$T/contend.err" || rc=$?
[ "$rc" = 0 ] && grep -q '^KILLED contend-one' "$T/contend.out" && grep -q '^KILLED contend-two' "$T/contend.out" || fail "a baseline starved by a file beside it made its entries BROKEN (rc $rc): $(cat "$T/contend.out")"
grep -q '^NOTE .*contend[12].sh: failed beside other files .*contended.*; run alone: ok' "$T/contend.err" || fail "the re-run alone was not reported: $(cat "$T/contend.err")"
entry "still-broken" "$T/broken.sh" "$F" 1 "always"
rc=0; MUTATE_TIMEOUT=60 $M --mutations "$T/m.json" -j 2 --all >"$T/out" 2>&1 || rc=$?
[ "$rc" = 2 ] && grep -q '^BROKEN still-broken: .*fails before any mutation' "$T/out" || fail "a file that always fails was not BROKEN after its re-run (rc $rc): $(cat "$T/out")"
ok "contention is retried alone; a real failure stays BROKEN"

echo "TEST 7a2: a mutated run that fails for another reason only while another runs beside it is run again alone, and a real WRONG still is"
# Bug it catches: issue #73, a hook stalled by the runs beside it ended at its time budget with no output and an earlier
# assertion failed first, so the verdict depended on the runner's speed.
LOCK="$T/lockdir7a2"
for n in 1 2; do
  printf '#!/bin/bash\ngrep -q MUTATION-MARKER "$AGENTBUS_BIN" || exit 0\nmkdir "%s" 2>/dev/null || { echo "FAIL: contended"; exit 1; }\nsleep 3; rmdir "%s"\necho "FAIL: marker seen"; exit 1\n' "$LOCK" "$LOCK" >"$T/wcontend$n.sh"
done
"$PY" - "$T/m7a2.json" "$T/wcontend1.sh" "$T/wcontend2.sh" "$F" "$VER" <<'PY'
import json, sys
path, c1, c2, find, ver = sys.argv[1:6]
rep = '__version__ = "%s"  # MUTATION-MARKER' % ver
json.dump([{"name": "wcontend-one", "file": "bin/agentbus", "find": find, "replace": rep, "count": 1, "run": c1, "expect": "marker seen"},
           {"name": "wcontend-two", "file": "bin/agentbus", "find": find, "replace": rep, "count": 1, "run": c2, "expect": "marker seen"}], open(path, "w"))
PY
rc=0; MUTATE_TIMEOUT=60 $M --mutations "$T/m7a2.json" -j 2 --all >"$T/wc.out" 2>"$T/wc.err" || rc=$?
[ "$rc" = 0 ] && grep -q '^KILLED wcontend-one' "$T/wc.out" && grep -q '^KILLED wcontend-two' "$T/wc.out" || fail "a mutated run starved by one beside it stayed WRONG (rc $rc): $(cat "$T/wc.out" "$T/wc.err")"
grep -q '^NOTE wcontend-.*: failed for another reason beside other runs (.*); run alone: KILLED' "$T/wc.err" || fail "the re-run alone of a WRONG was not reported: $(cat "$T/wc.err")"
entry "still-wrong" "$T/other.sh" "$F" 1 "a different reason"
rc=0; MUTATE_TIMEOUT=60 $M --mutations "$T/m.json" -j 2 --all >"$T/out" 2>"$T/err" || rc=$?
[ "$rc" = 1 ] && grep -q '^WRONG still-wrong: .*failed for another reason' "$T/out" && grep -q '^NOTE still-wrong: .*run alone: WRONG' "$T/err" || fail "a mutation killed for another reason was not WRONG after its re-run alone (rc $rc): $(cat "$T/out" "$T/err")"
rc=0; MUTATE_TIMEOUT=60 $M --mutations "$T/m.json" -j 1 --all >"$T/out" 2>"$T/err" || rc=$?
[ "$rc" = 1 ] && grep -q '^WRONG still-wrong' "$T/out" && ! grep -q '^NOTE' "$T/err" || fail "-j 1 re-ran a WRONG it already ran alone (rc $rc): $(cat "$T/out" "$T/err")"
ok "a WRONG beside other runs is retried alone; a real one stays WRONG; -j 1 runs each once"

echo "TEST 7b: two mutations run at once with -j 2 and still print in file order, one killed and one survived"
# The first entry's test sleeps before it fails, so it finishes after the second: the lines must stay in file order.
printf '#!/bin/bash\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then sleep 3; echo "FAIL: marker seen"; exit 1; fi\n' > "$T/slowkill.sh"
"$PY" - "$T/m2.json" "$T/slowkill.sh" "$T/passes.sh" "$F" "$VER" <<'PY'
import json, sys
path, slow, fast, find, ver = sys.argv[1:6]
rep = '__version__ = "%s"  # MUTATION-MARKER' % ver
json.dump([{"name": "first-killed", "file": "bin/agentbus", "find": find, "replace": rep, "count": 1, "run": slow, "expect": "marker seen"},
           {"name": "second-survives", "file": "bin/agentbus", "find": find, "replace": rep, "count": 1, "run": fast, "expect": "x"}], open(path, "w"))
PY
rc=0; MUTATE_TIMEOUT=60 AGENTBUS_MUTATION_JOBS=1 $M --mutations "$T/m2.json" -j 2 --all >"$T/par.out" 2>&1 || rc=$?
[ "$rc" = 1 ] || fail "-j 2 with a survivor did not exit 1 (rc $rc): $(cat "$T/par.out")"
[ "$(cut -d: -f1 "$T/par.out" | head -n 2 | tr '\n' ' ')" = "KILLED first-killed SURVIVED second-survives " ] || fail "-j 2 lines are not in file order with their verdicts: $(cat "$T/par.out")"
[ "$(tail -n 1 "$T/par.out")" = "1 killed, 1 survived, 0 wrong reason, 0 timed out, 0 crashed, 0 stale, 0 broken, 0 skipped" ] || fail "the -j 2 summary line changed: $(cat "$T/par.out")"
rc=0; $M --mutations "$T/m2.json" -j 0 --all >"$T/par.out" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "-j 0 was accepted"
rc=0; AGENTBUS_MUTATION_JOBS=abc $M --mutations "$T/m2.json" --all >"$T/par.out" 2>&1 || rc=$?
[ "$rc" = 2 ] && grep -q 'AGENTBUS_MUTATION_JOBS must be' "$T/par.out" || fail "a bad AGENTBUS_MUTATION_JOBS was accepted: $(cat "$T/par.out")"
ok "-j 2: file order, same summary line; bad job counts refused"

echo "TEST 7c: every test the harness runs, baseline and mutated, starts outside the checkout"
# A checkout sits under a folder that may hold a real bus; a command a test runs before its own cd would find it.
CHK=$(cd "$ROOT" && pwd -P)
printf '#!/bin/bash\ncase "$(pwd -P)" in "%s"|"%s"/*) echo "FAIL: cwd is under the checkout: $(pwd -P)"; exit 1;; esac\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then echo "FAIL: marker seen"; exit 1; fi\n' "$CHK" "$CHK" > "$T/cwd.sh"
entry "cwd" "$T/cwd.sh" "$F" 1 "marker seen"
[ "$(status cwd)" = 0 ] && grep -q '^KILLED cwd: .*FAIL: marker seen' "$T/out" || fail "a baseline or mutated run started under the checkout: $(cat "$T/out")"
ok "baseline and mutated runs both start outside the checkout"

echo "TEST 7d: --shard I/N: disjoint shards, together every entry, the file's order inside each, only the baselines a shard needs"
"$PY" - "$T" "$ROOT" "$M" <<'PY' || fail "shard"
import json, subprocess, sys
T, root, mutate = sys.argv[1], sys.argv[2], sys.argv[3].split()
def entry(name, run):
    return {"name": name, "file": "bin/agentbus", "find": "x", "replace": "y", "count": 1, "run": run, "expect": "x"}
# nine entries over five test files of different sizes, interleaved so the file order is not the group order
plan = [("a1", "t/a"), ("b1", "t/b"), ("a2", "t/a"), ("c1", "t/c"), ("a3", "t/a"), ("d1", "t/d"), ("b2", "t/b"), ("a4", "t/a"), ("e1", "t/e")]
json.dump([entry(*x) for x in plan], open(T + "/shards.json", "w"))
def names(mfile, *extra):
    r = subprocess.run(mutate + ["--mutations", mfile, "--list"] + list(extra), capture_output=True, text=True)
    assert r.returncode == 0, r
    return r.stdout.splitlines()
everything = names(T + "/shards.json")
assert everything == [x[0] for x in plan], everything
for mfile, whole in ((T + "/shards.json", everything), (root + "/tests/mutations.json", names(root + "/tests/mutations.json"))):
    for n in (1, 2, 3, 4, 5, 6, 9, 12):
        parts = [names(mfile, "--shard", "%d/%d" % (i, n)) for i in range(1, n + 1)]
        flat = [x for part in parts for x in part]
        assert len(flat) == len(set(flat)), ("a shard overlaps another", n)
        assert sorted(flat) == sorted(whole), ("the shards miss or add an entry", n)
        for part in parts:
            assert part == [x for x in whole if x in set(part)], ("a shard is out of file order", n, part)
        again = [names(mfile, "--shard", "%d/%d" % (i, n)) for i in range(1, n + 1)]
        assert again == parts, ("the split is not deterministic", n)
# whole files stay together
by = {}
for n_, run in plan:
    by[n_] = run
for i in range(1, 4):
    runs = [by[x] for x in names(T + "/shards.json", "--shard", "%d/3" % i)]
    for other in range(1, 4):
        if other != i:
            assert not set(runs) & {by[x] for x in names(T + "/shards.json", "--shard", "%d/3" % other)}, "a test file is split over two shards"
for bad in ("0/3", "4/3", "1/0", "x", "1", "1/", "/3", "-1/3", "1/3/5"):
    r = subprocess.run(mutate + ["--mutations", T + "/shards.json", "--list", "--shard", bad], capture_output=True, text=True)
    assert r.returncode == 2 and "--shard needs I/N" in r.stderr, (bad, r)
r = subprocess.run(mutate + ["--mutations", T + "/shards.json", "a1", "--shard", "1/2"], capture_output=True, text=True)
assert r.returncode == 2 and "goes with --all or --list" in r.stderr, r
PY
# A shard runs only its own test files, once each: two files that each log their runs, one entry apiece.
for x in one two; do printf '#!/bin/bash\necho %s >> "%s/runs.log"\nif grep -q MUTATION-MARKER "$AGENTBUS_BIN"; then echo "FAIL: marker seen"; exit 1; fi\n' "$x" "$T" > "$T/$x.sh"; done
"$PY" - "$T" "$F" "$VER" <<'PY'
import json, sys
T, find, ver = sys.argv[1:4]
rep = '__version__ = "%s"  # MUTATION-MARKER' % ver
json.dump([{"name": n, "file": "bin/agentbus", "find": find, "replace": rep, "count": 1, "run": T + "/" + n + ".sh", "expect": "marker seen"} for n in ("one", "two")], open(T + "/m4.json", "w"))
PY
for i in 1 2; do
  : > "$T/runs.log"; rc=0; MUTATE_TIMEOUT=60 $M --mutations "$T/m4.json" --all --shard "$i/2" >"$T/sh.out" 2>&1 || rc=$?
  [ "$rc" = 0 ] && grep -q '^1 killed, 0 survived' "$T/sh.out" || fail "shard $i/2 did not kill its one entry: $(cat "$T/sh.out")"
  [ "$(sort "$T/runs.log" | uniq -c | wc -l | tr -d ' ')" = 1 ] && [ "$(wc -l < "$T/runs.log" | tr -d ' ')" = 2 ] || fail "shard $i/2 ran a test file it does not own, or more than a baseline and a mutated run: $(cat "$T/runs.log")"
done
ok "shards are disjoint, complete, in file order, deterministic, keep a test file whole, and run only their own baselines"

echo "TEST 8: every mutation in tests/mutations.json is killed${AGENTBUS_MUTATION_SHARD:+ (shard $AGENTBUS_MUTATION_SHARD)}"
# AGENTBUS_MUTATION_SHARD=I/N runs one shard of the entries (CI); without it every entry runs.
rc=0; GITHUB_STEP_SUMMARY="$STEP_SUMMARY" MUTATE_TIMEOUT=400 $M --all ${AGENTBUS_MUTATION_SHARD:+--shard "$AGENTBUS_MUTATION_SHARD"} >"$T/all.out" 2>&1 || rc=$?
cat "$T/all.out"
[ "$rc" = 0 ] || fail "a mutation survived, was killed for another reason, crashed, timed out or went stale (exit $rc)"
n=$(grep -c '^KILLED ' "$T/all.out")
[ "$n" -ge 1 ] || fail "no mutation ran"
[ "$(grep -c '^SURVIVED \|^STALE \|^WRONG \|^CRASHED \|^TIMEOUT \|^BROKEN ' "$T/all.out")" = 0 ] || fail "a mutation was not a clean kill"
# A skipped entry is an untested mutation: say so, and let run_all count this file as skipped.
while IFS= read -r line; do skip_part "${line#SKIP }"; done < <(grep '^SKIP ' "$T/all.out")
all_passed "All mutations killed ($n)"
