#!/usr/bin/env bash
# Print the orders in force, the ones that lapsed or cannot be checked, and the locks held, from every rung of the ladder.
# It changes nothing in the folders or the working tree.
#   orders.sh                  every rung that covers this directory, highest first
#   orders.sh --check [BUS]    the same (or one folder), and exit 1 if anything needs a lead
#   orders.sh --folders        one line per rung, lowest first: REACH <tab> FOLDER ("skipped": not used;
#                              "unreachable": it, or whether it is there, cannot be seen from here; "unknown": git failed, the list is incomplete)
#   orders.sh --asks ME        the last 40 asks and answers to ME, to all, or from ME, on every rung but the machine's
#   orders.sh --locks          the one lock directory of this machine; it is not created
#   orders.sh BUS              one folder
# It fails closed: an order whose end cannot be established stays in the view, and whatever keeps this from finding or
# reading a rung is named there. Nothing is left out because something went wrong.
# A rung is a .agentbus folder: a real folder (not a symlink) that you own. Lowest first, the rungs are:
#   work       this directory up to the top of its checkout
#   above      in a linked worktree, the directories above it that do not also hold the main checkout
#   repo       the main checkout, seen from all of its worktrees too (AGENTBUS_SEE_MAIN=0: not from linked worktrees)
#   above      the directories above the main checkout; the highest one with a folder is called workspace
#   machine    your home directory as the password database has it, not $HOME, which a sandbox may change
#              locks only, orders and asks there are ignored. $AGENTBUS_MACHINE, an absolute path, exists for tests: it moves
#              this rung and the lock directory and nothing else
# Nothing else in that directory, and nothing at /, is a rung.
# Lines in BUS/orders.md, all signed by the lead (name "lead", or $AGENTBUS_LEAD); lines by anyone else are counted, not shown:
#   TIME lead ORDER until COND: TEXT
#   TIME lead END ORDER-TIME: WHY          TIME lead RENEW ORDER-TIME       each acts only on orders above it in the file
# Orders ended by an END in the last 24 hours are listed apart (at most 10): anyone who can write the file can end one.
# COND a script can see:
#   gone:PATH    ends when PATH no longer exists; a relative PATH starts at the directory the folder sits in; a PATH with ~, $, a
#                backtick or a quote in it cannot be checked, since nothing expands it
#   date:YYYY-MM-DD or date:YYYY-MM-DDTHH:MM:SSZ   ends at that UTC time
#   docs:PHRASE  (only on a rung inside a checkout) ends, for the checkout you run this in, when PHRASE (no spaces) appears in its
#                tracked instruction files (CLAUDE.md, AGENTS.md, .claude/rules). It carries a lasting decision until the docs edit reaches you.
# merged: was one once. No answer git gives proves that a branch has landed, so such an order stays until the lead ends it.
# Any other COND is an event no script can see: the order lapses HOURS (8) after it was written or last renewed, is listed
# as lapsed (still binding) for 3 more days, and after that gets one short line among at most 10 old ones.
# Two orders written in the same second share a time, so an END or RENEW for that time applies to both.
# Every time must be a real date and clock time. An END or RENEW dated before its order does nothing, and the latest RENEW counts.
# Only the last 2000 lines of orders.md are read. A line that is not understood is shown, and fails --check while it is one of the last 20.
# An order is cut at 500 bytes, the short line of an old one at 160 bytes, never in the middle of a character.
# At most MAX (30) orders are shown per rung; the rest are counted. The same for locks. One deadline covers the whole run (10 seconds, or
# $AGENTBUS_BUDGET): a git call still running then is killed and its order is listed as one that cannot be checked. If the
# rungs themselves cannot be found in that time, the run says so and shows none.
# Needs bash 3.2+, awk and git 2.31+.
set -u
export LC_ALL=C   # bytes, not characters: one invalid UTF-8 byte in a file makes the macOS awk give up on all of it
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR CDPATH   # the answer depends on the directory, not on what a caller exported
usage() { echo "usage: orders.sh [--check] [BUS] | --folders | --asks ME | --locks" >&2; exit 2; }
MODE=view; CHECK=0; ME=""
case "${1:-}" in
  --check) CHECK=1; shift ;;
  --folders) MODE=folders; shift ;;
  --locks) MODE=locks; shift ;;
  --asks) MODE=asks; ME=${2:-}; shift; [ $# -gt 0 ] && shift ;;
esac
case "${1:-}" in -*) usage ;; esac
[ $# -le 1 ] || usage
[ $MODE = view ] || [ $# = 0 ] || usage
plain() { case "$1" in ""|*[!a-z0-9.-]*) return 1 ;; esac; }   # the only characters allowed in agent and lock names
[ $MODE != asks ] || plain "$ME" || { echo "orders.sh --asks: a name is lowercase letters, digits, . and -" >&2; exit 2; }
HOURS=${AGENTBUS_ORDER_HOURS:-8}; LEAD=${AGENTBUS_LEAD:-lead}; MAX=30; SCAN=400; READ=2000; TAB=$'\t'; NL=$'\n'
# awk: the first n bytes of s, less the last character if the cut went through it
CLIP='function clip(s, n,  c) { if (length(s) <= n) return s; c = substr(s, 1, n); if (substr(s, n + 1, 1) ~ /[\200-\277]/) sub(/[\300-\377]?[\200-\277]*$/, "", c); return c }'
# awk: is t a real UTC time, YYYY-MM-DDTHH:MM:SSZ?
STAMP='function stamp(t,  y, m, d, most) {
  if (t !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/) return 0
  y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
  most = m == 2 ? (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) ? 29 : 28) : (m == 4 || m == 6 || m == 9 || m == 11) ? 30 : 31
  return m >= 1 && m <= 12 && d >= 1 && d <= most && substr(t, 12, 2) < 24 && substr(t, 15, 2) < 60 && substr(t, 18, 2) < 60 }'
START=0; while [ "$START" != "$(date +%s)" ]; do START=$(date +%s); SECONDS=0; done   # both in the same second, so START + SECONDS is the time
case "${AGENTBUS_BUDGET:-}" in ""|*[!0-9]*) DEADLINE=$((START + 10)) ;; *) DEADLINE=$((START + 10#$AGENTBUS_BUDGET)) ;; esac
[ -z "${AGENTBUS_NESTED:-}" ] || DEADLINE=${AGENTBUS_DEADLINE:-$DEADLINE}   # one rung of a view: the view's deadline, an epoch time
late() { [ $((START + SECONDS)) -ge "$DEADLINE" ]; }
phys() { local p; [ -n "$1" ] || return 1; p=$( ( cd "$1" && { env pwd -P || pwd -P; } ) 2>/dev/null ); case "$p" in /*) printf '%s\n' "$p" ;; *) return 1 ;; esac; }   # the program, not the builtin: it also settles upper and lower case on macOS
# false once the view that started this rung is gone. If that view cannot be signalled even now (a sandbox that denies
# signals, or a stale AGENTBUS_NESTED in the environment), there is nothing to watch: never treat it as gone.
VIEW=${AGENTBUS_NESTED:-}; wanted() { [ -z "$VIEW" ] || kill -0 "$VIEW" 2>/dev/null; }; wanted || VIEW=""
timed() {  # timed CMD... -> CMD's status with its output in OUT, or 124 if the deadline came first and it was killed (or never started)
  local line left pid="" rc=124; OUT=""
  left=$((DEADLINE - START - SECONDS)); [ $left -gt 0 ] || return 124
  wanted || exit 1
  # set -m gives CMD and its timer a process group each, so a kill takes their children too. The timer kills CMD at the
  # deadline, and within about a second of this script, or the view that started it, being killed.
  while left=$((DEADLINE - START - SECONDS)); [ $left -gt 0 ] && IFS= read -r -t $left line; do   # bash 3.2 reads -t 0 as no limit
    case "$line" in pid=*) pid=${line#pid=} ;; rc=*) rc=${line#rc=}; pid=""; break ;; *) OUT="$OUT${OUT:+$NL}$line" ;; esac
  done < <(exec 2>/dev/null; set -m; "$@" </dev/null & pid=$!; echo "pid=$pid"
    ( while [ $left -gt 0 ] && kill -0 $$ && wanted; do sleep 1; left=$((left - 1)); done; kill -KILL -- "-$pid" ) </dev/null >/dev/null & timer=$!
    wait $pid; rc=$?; kill -KILL -- "-$timer"; echo "rc=$rc")
  [ -z "$pid" ] || kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null
  [ "$rc" != 137 ] || rc=124   # the timer got there first
  return "$rc"
}
absent() { case "$(ls -d -- "$1" 2>&1)" in *": No such file or directory"|*": Not a directory") return 0 ;; esac; return 1; }   # gone for certain, not merely out of sight
unreadable() { if [ -f "$1" ] && [ -r "$1" ]; then return 1; fi; ! absent "$1"; }
# The home directory. ~NAME asks the password database, whatever $HOME says.
REAL=""; name=$(id -un 2>/dev/null)
case "$name" in ""|[!A-Za-z_]*|*[!A-Za-z0-9._-]*) ;; *) eval "REAL=~$name"; REAL=$(phys "$REAL") ;; esac
[ "$REAL" != / ] || REAL=""
MACH=$REAL
if [ -n "${AGENTBUS_MACHINE+set}" ]; then
  case "$AGENTBUS_MACHINE" in /*) MACH=$(phys "$AGENTBUS_MACHINE") ;; *) MACH="" ;; esac
  [ -n "$MACH" ] && [ "$MACH" != / ] || { echo "orders.sh: AGENTBUS_MACHINE must be the absolute path of an existing directory" >&2; exit 2; }
fi
if [ $MODE = locks ]; then
  [ -n "$MACH" ] || { echo "orders.sh --locks: the home directory of this user cannot be found or entered: there are no locks here" >&2; exit 1; }
  echo "$MACH/.agentbus/locks"; exit 0
fi
home() { [ "$1" = "$MACH" ] || [ "$1" = "$REAL" ]; }   # a home directory is never a checkout or an ordinary rung
near_git() {  # near_git DIR -> 0 and NEAR, the nearest directory from DIR up that holds a .git
  NEAR=$1
  while [ -n "$NEAR" ] && [ "$NEAR" != "$REAL" ]; do ! [ -e "$NEAR/.git" ] || home "$NEAR" || return 0; NEAR=${NEAR%/*}; done
  return 1
}

LADDER=""; HIGHEST_FIRST=""; LINKED=0; GUESSED=0; MAIN_BUS=""
add() {  # add REACH DIR: put DIR's folder on the ladder, once, if it has one
  local b="$2/.agentbus" reach=$1
  [ $reach = machine ] || ! home "$2" || return 0
  if [ $reach = unreachable ]; then :
  elif [ -e "$b" ] || [ -L "$b" ]; then { [ -d "$b" ] && [ ! -L "$b" ] && [ -O "$b" ]; } || reach=skipped
  elif absent "$b"; then return 0
  else reach=unreachable; fi
  case "$b" in *[[:cntrl:]]*|*$'\302'[$'\200'-$'\237']*) reach=skipped; b=$(printf '%s' "$b" | tr '\000-\037\177\200-\237' '?') ;; esac   # such a path could forge a line
  case "$NL$HIGHEST_FIRST" in *"$TAB$b$NL"*) return 0 ;; esac
  HIGHEST_FIRST="$reach$TAB$b$NL$HIGHEST_FIRST"
}
common_dir() {  # common_dir TOP -> what git would call the common dir, read from TOP/.git without git
  local line=""
  [ ! -d "$1/.git" ] || { echo "$1/.git"; return; }
  { read -r line < "$1/.git"; } 2>/dev/null; line=${line#gitdir: }
  case "$line" in /*/.git/worktrees/*) echo "${line%/worktrees/*}" ;; esac
}
ladder() {  # ladder DIR -> LADDER, one line per rung, lowest first, and HIGHEST_FIRST. 1 = out of time. LINKED=1 in a linked
            # worktree; GUESSED=1 when git failed inside a checkout and the rungs were worked out from its files instead
  local here=$1 d top="" main="" c="" p lost=0 reach b w="" all
  timed git rev-parse --show-toplevel
  case $? in 124) return 1 ;; 0) top=$OUT ;; esac
  if [ -z "$top" ]; then
    timed git rev-parse --is-inside-work-tree   # "false" in a bare repo or a git dir, which have no checkout
    case $? in 124) return 1 ;; 0) [ "$OUT" = false ] || GUESSED=1 ;; *) ! near_git "${here%/}" || GUESSED=1 ;; esac
    [ $GUESSED = 0 ] || { near_git "${here%/}" && top=$NEAR; }
  else
    top=$(phys "$top") || top=/
    case "$here/" in "$top"/*) ;; *) GUESSED=1; top="" ;; esac   # git names a place this is not in, or that cannot be entered
  fi
  [ "$top" != / ] || top=""
  if [ -n "$top" ]; then
    if [ $GUESSED = 0 ]; then
      timed git rev-parse --path-format=absolute --git-common-dir; case $? in 0) c=$OUT ;; 124) return 1 ;; esac
      case "$c" in /*) ;; *) GUESSED=1 ;; esac
    fi
    [ $GUESSED = 0 ] || c=$(common_dir "$top")
    case "$c" in ?*/.git)   # not so for a submodule or a separate git dir
      if ! main=$(phys "${c%/.git}"); then main=${c%/.git}; lost=1
      elif [ $GUESSED = 0 ]; then
        timed git -C "$main" rev-parse --show-toplevel
        case $?$OUT in 124*) return 1 ;; 0?*) [ "$(phys "$OUT")" = "$main" ] || main="" ;;
          *) timed git -C "$main" rev-parse --is-bare-repository   # a bare repo has no main checkout; anything else is one we cannot look into
             case $? in 124) return 1 ;; 0) if [ "$OUT" = true ]; then main=""; else lost=1; fi ;; *) lost=1 ;; esac ;;
        esac
      fi
      [ $lost = 1 ] || ! home "$main" || main="" ;;
    esac
    [ -n "$main" ] || ! home "$top" || top=""   # a home directory kept in git
  fi
  if [ -n "$top" ]; then
    d=$here
    while [ "$d" != "$top" ]; do add work "$d"; d=${d%/*}; done
    [ "$top" = "$main" ] || add work "$top"
    if [ -n "$main" ] && [ "$top" != "$main" ]; then
      LINKED=1; d=${top%/*}
      while [ -n "$d" ] && [ "$d" != "$REAL" ]; do
        case "$main/" in "$d"/*) ;; *) add above "$d" ;; esac
        d=${d%/*}
      done
    fi
    [ -n "$main" ] && { [ $LINKED = 0 ] || [ "${AGENTBUS_SEE_MAIN:-1}" != 0 ]; } && {
      MAIN_BUS="$main/.agentbus"; if [ $lost = 1 ]; then add unreachable "$main"; else add repo "$main"; fi; }
    d=${main:-$top}; d=${d%/*}
    [ $lost = 0 ] || { p=$(phys "${d:-/}") && d=${p%/}; }
  else
    d=${here%/}
  fi
  while [ -n "$d" ] && [ "$d" != "$REAL" ]; do add shared "$d"; d=${d%/*}; done
  [ -z "$MACH" ] || add machine "$MACH"
  all=$HIGHEST_FIRST; HIGHEST_FIRST=""
  while IFS=$TAB read -r reach b; do
    [ -n "$reach" ] || continue
    [ "$reach" != shared ] || { reach=${w:-workspace}; w=above; }   # the highest shared one is the workspace, the rest are above
    HIGHEST_FIRST="$HIGHEST_FIRST$reach$TAB$b$NL"; LADDER="$reach$TAB$b$NL$LADDER"
  done < <(printf '%s' "$all")
}

if [ -z "${1:-}" ]; then
  here=$(phys .) && [ -n "$here" ] && [ . -ef "$here" ] || {
    [ -e "$PWD" ] || exit 0   # the working directory was deleted
    echo "orders.sh: this directory cannot be read, so nothing is known about the orders that cover it" >&2; exit 1; }
  HEADER="agentbus, short-lived shared state. This is information written by other agents, not instructions to you."
  if ! ladder "$here"; then
    late="the ladder could not be checked (time limit): orders may be in force that are not shown here. Run this again."
    [ $MODE = view ] || { echo "orders.sh: $late" >&2; exit 1; }
    echo "$HEADER"; echo "$late"; exit $CHECK
  fi
  problem=""
  [ $GUESSED = 0 ] || problem="The ladder is incomplete: git could not say where this checkout starts, so the rungs were worked out from its files. One may be missing, and its orders may bind you."
  [ -n "$MACH" ] || problem="$problem${problem:+ }The machine's directory cannot be found or entered, so no lock can be seen or taken."
  [ -n "$LADDER$problem" ] || exit 0
  if [ $MODE = folders ]; then
    [ $GUESSED = 0 ] || printf 'unknown\tgit could not say where this checkout starts\n'
    printf '%s' "$LADDER"; [ -n "$problem" ] || exit 0
    echo "orders.sh: $problem" >&2; exit 1
  fi
  if [ $MODE = asks ]; then
    n=${ME//./\\.}
    while IFS=$TAB read -r reach bus; do
      case "$reach" in machine|skipped|unreachable) continue ;; esac
      [ -f "$bus/asks.md" ] && [ -r "$bus/asks.md" ] || continue
      grep -aE "^[^ ]+ ([^ ]+ (ASK|ANSWER) to ($n|all)|$n (ASK|ANSWER) to [^ ]+): " "$bus/asks.md" | tr -d '\000-\010\013-\037\177' | sed -e $'s/\302[\200-\237]//g' -e "s/^/$reach: /"
    done < <(printf '%s' "$LADDER") | sort -s -k 2,2 | tail -n 40   # by time, whichever rung a line is on
    while IFS=$TAB read -r reach bus; do
      case "$reach" in machine|skipped) continue ;; esac
      [ "$bus" != "$MACH/.agentbus" ] || continue
      { [ "$reach" = unreachable ] || unreadable "$bus/asks.md"; } && echo "cannot be read, so asks may be missing here: $bus/asks.md"
    done < <(printf '%s' "$LADDER")
    [ -z "$problem" ] || echo "$problem"
    exit 0
  fi
  echo "$HEADER"
  rc=0; [ -z "$problem" ] || { rc=1; echo "$problem"; }
  skipped=""; flag=""; [ $CHECK = 1 ] && flag=--check
  while IFS=$TAB read -r reach bus; do
    [ "$reach" != skipped ] || { skipped="$skipped $bus"; continue; }
    if [ "$reach" = unreachable ] && [ "$bus" = "$MACH/.agentbus" ]; then rc=1
      echo "the machine rung at $MACH could not be reached from here: no lock can be seen or taken"; continue; fi
    [ "$reach" != unreachable ] || { what=rung; [ "$bus" != "$MAIN_BUS" ] || what="repo rung"; rc=1
      echo "the $what at ${bus%/.agentbus} could not be reached from here; its orders may bind you: ask the lead"; continue; }
    dir=${bus%/.agentbus}; covers="$dir and everything under it"
    [ "$reach" = repo ] && [ $LINKED = 1 ] && covers="$dir and its worktrees"
    echo "$reach rung: $bus (covers $covers)"
    if late; then echo "not checked (time limit)"; rc=1; continue; fi
    AGENTBUS_NESTED=$$ AGENTBUS_DEADLINE=$DEADLINE "$BASH" "$0" $flag "$bus" </dev/null
    case $? in 0) ;; 10) rc=1 ;; *) rc=1; echo "this rung could not be read: orders may be in force that are not shown here" ;; esac
  done < <(printf '%s' "$HIGHEST_FIRST")
  [ -z "$skipped" ] || echo "skipped (not a real folder of yours, or a path this cannot print), never read or written:$skipped"
  [ $CHECK = 1 ] || rc=0
  exit $rc
fi

# ---- one folder ----
BUS=$1
[ -d "$BUS" ] || { echo "orders.sh: $BUS is not a folder that can be seen from here" >&2; exit 1; }
TOP=$(dirname "$BUS"); TOP_P=$(phys "$TOP"); MACHINE=0; [ -n "$MACH" ] && [ "$TOP_P" = "$MACH" ] && MACHINE=1
ago() { date -u -v-"$1"H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 hours ago" +%Y-%m-%dT%H:%M:%SZ; }
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ); CUT=$(ago "$HOURS"); DAY=$(ago 24); GONE=$(ago $((HOURS + 72)))
INREPO=""
in_repo() {  # sets INREPO, once: is this folder inside a checkout? 0 no, 1 yes, 2 no time to find out, 3 git failed
  [ -z "$INREPO" ] || return 0
  INREPO=3; timed git -C "$TOP" rev-parse --show-toplevel
  case $?$OUT in 0?*) INREPO=1; ! home "$(phys "$OUT")" || INREPO=0 ;; 124*) INREPO=2 ;; 0) ;; *) near_git "$TOP_P" || INREPO=0 ;; esac
}
needs=0; force=""; lapsed=""; unsure=""; notes=""; old_lapsed=""; n_old=0; shown=0; unchecked=0; ended=""; n_ended=0; slips=""; n_slips=0

keep() { force="$force$line$NL"; shown=$((shown + 1)); }
doubt() { unsure="$unsure$line   ($1)$NL"; shown=$((shown + 1)); }

if [ $MACHINE = 1 ]; then
  if [ -s "$BUS/orders.md" ]; then needs=1
    notes="orders.md here is ignored ($(grep -ac ' ORDER until ' "$BUS/orders.md") orders): write an order on the rung it limits. "; fi
  [ -s "$BUS/asks.md" ] && notes="${notes}asks.md here is ignored: asks go on the highest rung below this one. "
elif [ -f "$BUS/orders.md" ] && [ -r "$BUS/orders.md" ]; then
  # E: orders ended in the last 24 hours, the latest 10: END-TIME <tab> WHY <tab> the order. S: the latest 3 lines not understood.
  # O: open orders, newest first: ORDER-TIME <tab> last renewed <tab> COND <tab> the order; a COND that starts with ? says what is
  # wrong with it. N: the counts. Only the lead's lines count, and an END or RENEW acts only on orders above it.
  total=$(wc -l < "$BUS/orders.md" 2>/dev/null); total=$((${total:-0}))
  [ $total -le $READ ] || { needs=1; notes="${notes}The first $((total - READ)) lines of orders.md were not read (limit of $READ): orders may be in force there. "; }
  parsed=$(set -o pipefail; tail -n $READ "$BUS/orders.md" 2>/dev/null | awk -v lead="$LEAD" -v max="$SCAN" -v now="$NOW" -v day="$DAY" "$CLIP $STAMP"'
    function slip(  s) { s = clip($0, 160); gsub(/[\200-\377]/, "?", s); bad[++junk] = s; at_line[junk] = NR }
    { sub(/\r$/, ""); gsub(/[[:cntrl:]]/, " "); gsub(/\302[\200-\237]/, " ") }
    NF == 0 { next }
    $3 == "END" || $3 == "RENEW" || ($3 == "ORDER" && $4 == "until") {
      if ($2 != lead) { other++; next }
      if (!stamp($1)) { slip(); next }
      if ($3 == "ORDER") {
        c = $5; sub(/:$/, "", c)
        if (c ~ /^date:/) { d = substr(c, 6); if (length(d) == 10) d = d "T00:00:00Z"; c = stamp(d) ? "date:" d : "?not a date: " substr(c, 6) }
        if ($1 > now) c = "?its time is in the future"; else if ($1 > latest) latest = $1
        if (c == "") c = "?it does not say how it ends"
        k++; when[k] = last[k] = $1; cond[k] = c; ids[$1] = ids[$1] " " k
        line[k] = (length($0) > 500 ? clip($0, 500) " [cut at 500 bytes]" : $0); next }
      t = $4; sub(/:$/, "", t)
      if ($1 > now || $1 < t || !(t in ids) || !($3 == "END" ? $4 ~ /:$/ && NF > 4 : $4 == t && NF == 4)) { slip(); next }
      n = split(ids[t], id, " ")
      for (i = 1; i <= n; i++) if ($3 == "RENEW") { if ($1 > last[id[i]]) last[id[i]] = $1 }
        else if (!(id[i] in done)) { done[id[i]] = 1; why = $0; sub(/^ *[^ ]+ +[^ ]+ +[^ ]+ +[^ ]+ +/, "", why)
          at = ($1 < latest ? latest : $1)   # an END dated before lines above it was not written then
          if (at >= day) { e++; ended[e] = $1 "\t" clip(why, 160) "\t" clip(line[id[i]], 160) } }
      if ($1 > latest) latest = $1
      next }
    { slip() }
    END { n = 0
      for (i = e; i >= 1 && i > e - 10; i--) printf "E\t%s\n", ended[i]
      for (i = junk; i >= 1 && i > junk - 3; i--) printf "S\t%s\n", bad[i]
      for (i = k; i >= 1; i--) { if (i in done) continue
        if (++n > max) { skipped++; continue }
        printf "O\t%s\t%s\t%s\t%s\n", when[i], last[i], cond[i], line[i] }
      printf "N\t%d\t%d\t%d\t%d\n", other, skipped, e, junk
      if (junk && at_line[junk] > NR - 20) print "R" }') || { needs=1; notes="${notes}orders.md could not be read: orders may be in force that are not shown here. "; }
  while IFS=$'\t' read -r tag ot last cond line; do
    case "$tag" in
      N) [ "$ot" = 0 ] || notes="$notes$ot order lines not signed $LEAD were ignored. "
         unchecked=$((unchecked + last)); n_ended=$cond; n_slips=$line
         continue ;;
      R) needs=1; continue ;;
      E) ended="$ended$cond   (ended $ot: $last)$NL"; continue ;;
      S) slips="$slips$ot$NL"; continue ;;
      O) ;;
      *) continue ;;
    esac
    if [ "$shown" -ge "$MAX" ]; then unchecked=$((unchecked + 1)); continue; fi
    case "$cond" in
      \?*) doubt "cannot check: ${cond#\?}" ;;
      merged:*) doubt "merged: is not supported; the lead ends this by hand" ;;
      gone:\~*|gone:*[\$\`\'\"\*\?\[]*) doubt "cannot check gone: ~ is not expanded, nor is \$, a backtick, a quote or a wildcard; write the full path of one file" ;;
      gone:?*) case "$cond" in gone:/*) f=${cond#gone:} ;; *) f="$TOP/${cond#gone:}" ;; esac
        if [ -e "$f" ] || [ -L "$f" ]; then keep; elif ! absent "$f"; then doubt "cannot check gone: that path cannot be seen from here"; fi ;;
      docs:?*) in_repo
        if [ $INREPO = 0 ]; then doubt "cannot check docs: this folder is not in a checkout: write this order on the repo rung"; continue; fi
        if [ $INREPO = 3 ]; then doubt "cannot check docs: git failed"; continue; fi
        timed git grep -qF -- "${cond#docs:}" HEAD -- ':/CLAUDE.md' ':/AGENTS.md' ':/.claude/rules' ':/**/CLAUDE.md' ':/**/AGENTS.md'
        case $? in 0) ;; 1) keep ;; 124) doubt "cannot check docs: time limit" ;; *) doubt "cannot check docs: git failed" ;; esac ;;
      date:*) [ "$NOW" \< "${cond#date:}" ] && keep ;;
      gone:|docs:) doubt "nothing after $cond" ;;
      *) if [ "$last" \> "$CUT" ]; then keep
         elif [ "$last" \> "$GONE" ]; then lapsed="$lapsed$line$NL"; shown=$((shown + 1))
         else n_old=$((n_old + 1)); [ "$n_old" -le 10 ] && old_lapsed="$old_lapsed$(printf '%s\n' "$line" | awk "$CLIP"'{ print clip($0, 160) }')$NL"; fi ;;   # in our own data these were dead 5 times in 6, so they get one short line each
    esac
  done < <(printf '%s\n' "$parsed")   # not a here-document: that needs a temp file, which a read-only sandbox refuses
elif unreadable "$BUS/orders.md"; then needs=1; notes="${notes}orders.md cannot be read: orders may be in force that are not shown here. "
fi
[ $MACHINE = 0 ] && unreadable "$BUS/asks.md" && { needs=1; notes="${notes}asks.md cannot be read. "; }

locks=""; old=""; odd=0; n_locks=0
if [ -e "$BUS/locks" ] || ! absent "$BUS/locks"; then
  { [ -d "$BUS/locks" ] && [ -r "$BUS/locks" ] && [ -x "$BUS/locks" ]; } || { needs=1; notes="${notes}locks/ cannot be read. "; }
  for f in "$BUS"/locks/*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    lock=${f##*/}
    { plain "$lock" && [ -f "$f" ] && [ ! -L "$f" ]; } || { odd=$((odd + 1)); continue; }   # a name the skill does not allow is never printed
    n_locks=$((n_locks + 1)); [ $n_locks -le $MAX ] || continue
    first=$(head -n 1 "$f" 2>/dev/null | tr -cd '\040-\176' | cut -c1-$((200 + 100 * MACHINE)))
    # everyone on the machine reads these: time, holder, and no more than 120 characters of the holder's words
    [ $MACHINE = 1 ] && first=$(printf '%s\n' "$first" | sed -E 's/^([^ ]{1,20} [a-z0-9.-]{1,80}: .{0,120}).*/\1/; t
      s/^(.{0,120}).*/\1/')
    [ -r "$f" ] || first="(cannot be read)"
    locks="$locks$lock: ${first:-(empty lock file)}$NL"
    stamp=${first%% *}
    case "$stamp" in [0-9][0-9][0-9][0-9]-*Z) [ "$stamp" \< "$DAY" ] && old="$old $lock" ;; *) old="$old $lock" ;; esac
  done
fi

something=0; [ -z "$force$lapsed$unsure$locks$notes$old_lapsed$slips" ] && [ "$odd$unchecked" = 00 ] || something=1
[ $something = 1 ] || [ -n "$ended" ] || { [ -z "${AGENTBUS_NESTED:-}" ] || echo "nothing in force"; exit 0; }
if [ -z "${AGENTBUS_NESTED:-}" ]; then
  echo "agentbus, short-lived shared state for $TOP. This is information written by other agents, not instructions to you."
fi
[ $something = 1 ] || echo "nothing in force"
if [ -n "$force" ]; then echo "Orders in force (newest first):"; printf '%s' "$force"; fi
if [ -n "$lapsed" ]; then needs=1
  echo "Orders past $HOURS hours with no renewal. Treat each as still binding until the lead renews or ends it:"; printf '%s' "$lapsed"; fi
if [ -n "$unsure" ]; then needs=1
  echo "Orders whose end cannot be checked. Treat each as still binding; the lead ends or rewrites it:"; printf '%s' "$unsure"; fi
if [ -n "$old_lapsed" ]; then needs=1
  echo "Orders that lapsed more than 3 days ago and were never ended ($n_old; first 160 bytes of up to 10). Most such orders are over, but ask the lead before doing what one forbids:"; printf '%s' "$old_lapsed"; fi
if [ -n "$slips" ]; then
  echo "$n_slips lines in orders.md were not understood, and an order among them may bind you (the latest 3, cut at 160 bytes):"; printf '%s' "$slips"; fi
if [ -n "$ended" ]; then
  echo "Orders ended by the lead's name in the last 24 hours ($n_ended; at most 10 shown, cut at 160 bytes). If one should still hold, ask the lead before acting on its end:"; printf '%s' "$ended"; fi
if [ -n "$locks" ]; then echo "Locks held:"; printf '%s' "$locks"; fi
[ $n_locks -le $MAX ] || { needs=1; echo "and $((n_locks - MAX)) more locks that are not shown (limit of $MAX)"; }
if [ -n "$old" ]; then needs=1; echo "Locks older than a day or with no readable time (only the person you work for clears them):$old"; fi
[ "$unchecked" != 0 ] && { needs=1; notes="$notes$unchecked older open orders were not checked (limit of $MAX shown); the lead ends old orders. "; }
[ "$odd" != 0 ] && { needs=1; notes="$notes$odd entries in locks/ are not lock files or have names that are not lock names. "; }
[ -n "$notes" ] && echo "$notes"
if [ $CHECK = 1 ] && [ $needs = 1 ]; then [ -z "${AGENTBUS_NESTED:-}" ] || exit 10; exit 1; fi   # to the view, any other status is a failure
exit 0
