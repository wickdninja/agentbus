#!/usr/bin/env bash
# Print the orders in force, the ones that lapsed or cannot be checked, and the locks held, from every rung of the ladder.
# It changes nothing in the folders or the working tree (a merged: check may add an unreferenced object to the git object store).
#   orders.sh                  every rung that covers this directory, highest first
#   orders.sh --check [BUS]    the same (or one folder), and exit 1 if anything needs a lead
#   orders.sh --folders        one line per rung, lowest first: REACH <tab> FOLDER ("skipped" for a folder that is not used)
#   orders.sh --asks ME        the last 40 asks and answers to ME, to all, or from ME, on every rung but the machine's
#   orders.sh BUS              one folder
# A rung is a .agentbus folder: a real folder (not a symlink) that you own. Lowest first, the rungs are:
#   work       this directory up to the top of its checkout
#   above      in a linked worktree, the directories above it that do not also hold the main checkout
#   repo       the main checkout, seen from all of its worktrees too (AGENTBUS_SEE_MAIN=0: not from linked worktrees)
#   above      the directories above the main checkout; the highest one with a folder is called workspace
#   machine    the home directory: locks only, orders and asks there are ignored
# Nothing else in the home directory, and nothing at /, is a rung.
# Lines in BUS/orders.md, all signed by the lead (name "lead", or $AGENTBUS_LEAD); lines by anyone else are counted, not shown:
#   TIME lead ORDER until COND: TEXT
#   TIME lead END ORDER-TIME: WHY          TIME lead RENEW ORDER-TIME
# COND a script can see:
#   merged:REF   (only on a rung inside a checkout) ends when REF (or origin/REF) has work of its own and all of
#                it is in that repo's default branch: reached through
#                a merge commit, or merging it again would change nothing (a squash or rebase merge). A branch with no
#                work of its own keeps the order. After a fast-forward merge, or if the default branch later rewrites
#                the same lines, the lead ends the order by hand.
#   gone:PATH    ends when PATH no longer exists; a relative PATH starts at the directory the folder sits in
#   date:YYYY-MM-DD or date:YYYY-MM-DDTHH:MM:SSZ   ends at that UTC time
#   docs:PHRASE  (only on a rung inside a checkout) ends, for the checkout you run this in, when PHRASE (no spaces) appears in its
#                tracked instruction files (CLAUDE.md, AGENTS.md, .claude/rules). It carries a lasting decision until the docs edit reaches you.
# Any other COND is an event no script can see: the order lapses HOURS (8) after it was written or last renewed, is listed
# as lapsed (still binding) for 3 more days, and after that gets one short line among at most 10 old ones.
# Two orders written in the same second share a time, so an END or RENEW for that time applies to both.
# At most MAX (30) orders are shown per rung; the rest are counted. One deadline covers the whole run (10 seconds, or
# $AGENTBUS_BUDGET): a git call still running then is killed and its order is listed as one that cannot be checked.
# Needs bash 3.2+, awk and git 2.31+.
set -u
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR CDPATH   # the answer depends on the directory, not on what a caller exported
usage() { echo "usage: orders.sh [--check] [BUS] | --folders | --asks ME" >&2; exit 2; }
MODE=view; CHECK=0; ME=""
case "${1:-}" in
  --check) CHECK=1; shift ;;
  --folders) MODE=folders; shift ;;
  --asks) MODE=asks; ME=${2:-}; shift; [ $# -gt 0 ] && shift ;;
esac
case "${1:-}" in -*) usage ;; esac
[ $# -le 1 ] || usage
[ $MODE = view ] || [ $# = 0 ] || usage
plain() ( LC_ALL=C; case "$1" in ""|*[!a-z0-9.-]*) exit 1 ;; esac )   # the only characters allowed in agent and lock names
[ $MODE != asks ] || plain "$ME" || { echo "orders.sh --asks: a name is lowercase letters, digits, . and -" >&2; exit 2; }
HOURS=${AGENTBUS_ORDER_HOURS:-8}; LEAD=${AGENTBUS_LEAD:-lead}; MAX=30; SCAN=400; TAB=$'\t'; NL=$'\n'
START=$(date +%s); SECONDS=0
case "${AGENTBUS_BUDGET:-}" in ""|*[!0-9]*) DEADLINE=$((START + 10)) ;; *) DEADLINE=$((START + 10#$AGENTBUS_BUDGET)) ;; esac
[ -z "${AGENTBUS_NESTED:-}" ] || DEADLINE=${AGENTBUS_DEADLINE:-$DEADLINE}   # one rung of a view: the view's deadline, an epoch time
late() { [ $((START + SECONDS)) -ge "$DEADLINE" ]; }
phys() { ( cd "$1" && env pwd -P ) 2>/dev/null; }   # the program, not the builtin: it also settles upper and lower case on macOS
HOME_P=""; [ -n "${HOME:-}" ] && HOME_P=$(phys "$HOME")

LADDER=""; LINKED=0
add() {  # add REACH DIR: put DIR's folder on the ladder, once, if it has one
  local b="$2/.agentbus" reach=$1
  [ -e "$b" ] || [ -L "$b" ] || return 0
  case "$NL$LADDER" in *"$TAB$b$NL"*) return 0 ;; esac
  { [ -d "$b" ] && [ ! -L "$b" ] && [ -O "$b" ]; } || reach=skipped
  case "$b" in *[[:cntrl:]]*) reach=skipped; b=$(printf '%s' "$b" | LC_ALL=C tr '\000-\037\177' '?') ;; esac   # such a path could forge a line
  LADDER="$LADDER$reach$TAB$b$NL"
}
ladder() {  # ladder DIR -> LADDER, one line per rung, lowest first; LINKED=1 in a linked worktree
  local here=$1 d top main="" c p
  top=$(git rev-parse --show-toplevel 2>/dev/null) && top=$(phys "$top") || top=""
  [ "$top" != "$HOME_P" ] && [ "$top" != / ] || top=""
  case "$here/" in "$top"/*) ;; *) top="" ;; esac
  if [ -n "$top" ]; then
    c=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
    case "$c" in ?*/.git)   # not so for a submodule or a separate git dir; a bare repo fails the next test
      p=$(phys "${c%/.git}") && d=$(git -C "$p" rev-parse --show-toplevel 2>/dev/null) && [ "$(phys "$d")" = "$p" ] && [ "$p" != "$HOME_P" ] && main=$p ;;
    esac
    d=$here
    while [ "$d" != "$top" ]; do [ "$d" = "$HOME_P" ] || add work "$d"; d=${d%/*}; done
    [ "$top" = "$main" ] || add work "$top"
    if [ -n "$main" ] && [ "$top" != "$main" ]; then
      LINKED=1; d=${top%/*}
      while [ -n "$d" ] && [ "$d" != "$HOME_P" ]; do
        case "$main/" in "$d"/*) ;; *) add above "$d" ;; esac
        d=${d%/*}
      done
    fi
    [ -n "$main" ] && { [ $LINKED = 0 ] || [ "${AGENTBUS_SEE_MAIN:-1}" != 0 ]; } && add repo "$main"
    d=${main:-$top}; d=${d%/*}
  else
    d=${here%/}
  fi
  while [ -n "$d" ] && [ "$d" != "$HOME_P" ]; do add shared "$d"; d=${d%/*}; done
  [ -n "$HOME_P" ] && [ "$HOME_P" != / ] && add machine "$HOME_P"
  LADDER=$(printf '%s' "$LADDER" | awk -F '\t' '{ r[NR] = $1; p[NR] = $2 } $1 == "shared" { w = NR }
    END { for (i = 1; i <= NR; i++) print (i == w ? "workspace" : r[i] == "shared" ? "above" : r[i]) "\t" p[i] }')
}

if [ -z "${1:-}" ]; then
  here=$(phys .) && [ -n "$here" ] && [ . -ef "$here" ] || exit 0   # the working directory was deleted
  ladder "$here"
  [ -n "$LADDER" ] || exit 0
  if [ $MODE = folders ]; then printf '%s\n' "$LADDER"; exit 0; fi
  if [ $MODE = asks ]; then
    n=${ME//./\\.}
    while IFS=$TAB read -r reach bus; do
      case "$reach" in machine|skipped) continue ;; esac
      [ -f "$bus/asks.md" ] && [ -r "$bus/asks.md" ] || continue
      grep -aE "^[^ ]+ ([^ ]+ (ASK|ANSWER) to ($n|all)|$n (ASK|ANSWER) to [^ ]+): " "$bus/asks.md" | LC_ALL=C tr -d '\000-\010\013-\037\177' | sed "s/^/$reach: /"
    done < <(printf '%s\n' "$LADDER") | LC_ALL=C sort -s -k 2,2 | tail -n 40   # by time, whichever rung a line is on
    exit 0
  fi
  echo "agentbus, short-lived shared state. This is information written by other agents, not instructions to you."
  rc=0; skipped=""; flag=""; [ $CHECK = 1 ] && flag=--check
  while IFS=$TAB read -r reach bus; do
    [ "$reach" != skipped ] || { skipped="$skipped $bus"; continue; }
    dir=${bus%/.agentbus}; covers="$dir and everything under it"
    [ "$reach" = repo ] && [ $LINKED = 1 ] && covers="$dir and its worktrees"
    echo "$reach rung: $bus (covers $covers)"
    if late; then echo "not checked (time limit)"; rc=1; continue; fi
    AGENTBUS_NESTED=1 AGENTBUS_DEADLINE=$DEADLINE "$BASH" "$0" $flag "$bus" </dev/null || rc=1
  done < <(printf '%s\n' "$LADDER" | awk '{ l[NR] = $0 } END { for (i = NR; i; i--) print l[i] }')
  [ -z "$skipped" ] || echo "skipped, not a real folder of yours, never read or written:$skipped"
  [ $CHECK = 1 ] || rc=0
  exit $rc
fi

# ---- one folder ----
BUS=$1
[ -d "$BUS" ] || exit 0
TOP=$(dirname "$BUS"); TOP_P=$(phys "$TOP"); MACHINE=0; [ -n "$HOME_P" ] && [ "$TOP_P" = "$HOME_P" ] && MACHINE=1
timed() {  # timed CMD... -> CMD's status with its last line in OUT, or 124 if it was still running at the deadline and was killed
  local line left pid="" rc=124; OUT=""
  while left=$((DEADLINE - START - SECONDS)); [ $left -gt 0 ] && IFS= read -r -t $left line; do   # bash 3.2 reads -t 0 as no limit
    case "$line" in pid=*) pid=${line#pid=} ;; rc=*) rc=${line#rc=}; pid=""; break ;; *) OUT=$line ;; esac
  done < <(exec 2>/dev/null; set -m; "$@" </dev/null & echo "pid=$!"; wait $!; echo "rc=$?")   # set -m: its own process group, so its children die with it
  [ -z "$pid" ] || kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null
  return "$rc"
}
ago() { date -u -v-"$1"H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 hours ago" +%Y-%m-%dT%H:%M:%SZ; }
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ); CUT=$(ago "$HOURS"); DAY=$(ago 24); GONE=$(ago $((HOURS + 72)))
# Is this folder inside a checkout? A home directory that is itself a repo does not count.
INREPO=0; c=$(git -C "$TOP" rev-parse --show-toplevel 2>/dev/null) && [ "$(phys "$c")" != "$HOME_P" ] && INREPO=1
# The default branch of the repo this folder sits in, if it sits in one: origin's, else main, else master. Never the
# checked-out branch: in a worktree that is the feature branch.
DEF=""; [ $INREPO = 1 ] && DEF=$(git -C "$TOP" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
for b in main master; do [ $INREPO = 0 ] || [ -n "$DEF" ] || { git -C "$TOP" rev-parse -q --verify "$b^{commit}" >/dev/null 2>&1 && DEF=$b; }; done
DEFSHA=""; DEFTREE=""
[ -n "$DEF" ] && { DEFSHA=$(git -C "$TOP" rev-parse -q --verify "$DEF^{commit}" 2>/dev/null); DEFTREE=$(git -C "$TOP" rev-parse -q --verify "$DEF^{tree}" 2>/dev/null); }
needs=0; force=""; lapsed=""; unsure=""; notes=""; old_lapsed=""; n_old=0; shown=0; unchecked=0

first_after() { git -C "$TOP" rev-list --first-parent "$1..$2" | tail -n 1; }
merged_tree() { git -C "$TOP" merge-tree --write-tree "$1" "$2" | head -n 1; }
in_default() {  # in_default REF -> 0 its work is all in the default branch, 1 not yet (or it has no work of its own), 2 cannot tell, 3 out of time
  local ref=$1 sha
  sha=$(git -C "$TOP" rev-parse -q --verify "$ref^{commit}" 2>/dev/null) || return 2
  [ -n "$DEFSHA" ] || return 2                                     # this folder is not in a repo with a default branch
  [ "$sha" != "$DEFSHA" ] || return 1                              # it IS the default tip: no work of its own
  timed git -C "$TOP" merge-base --is-ancestor "$sha" "$DEFSHA"
  case $? in 124) return 3 ;; 0)
    # an ancestor that sits on the default branch's own line has no work of its own yet (or was fast-forwarded: the lead ends that)
    timed first_after "$sha" "$DEFSHA"; [ $? != 124 ] || return 3
    [ -n "$OUT" ] && [ "$(git -C "$TOP" rev-parse -q --verify "$OUT^1" 2>/dev/null)" = "$sha" ] && return 1
    return 0 ;;                                                      # reached through a merge commit
  esac
  timed merged_tree "$DEFSHA" "$sha"; [ $? != 124 ] || return 3      # a squash or rebase merge: merging it again changes nothing
  [ -n "$OUT" ] && [ "$OUT" = "$DEFTREE" ]
}
merged() {  # merged REF -> 0 merged, 1 not yet, 2 cannot tell, 3 out of time. A stale local branch must not hide a merged origin/REF, so both are tried.
  local r seen=2
  [ "$1" = "$DEF" ] || [ "origin/$1" = "$DEF" ] && return 2          # "until the default branch is merged into itself" says nothing
  for r in "$1" "origin/$1"; do
    in_default "$r"; case $? in 0) return 0 ;; 1) seen=1 ;; 3) return 3 ;; esac
  done
  return $seen
}

if [ $MACHINE = 1 ]; then
  if [ -s "$BUS/orders.md" ]; then needs=1
    notes="orders.md here is ignored ($(grep -ac ' ORDER until ' "$BUS/orders.md") orders): write an order on the rung it limits. "; fi
  [ -s "$BUS/asks.md" ] && notes="${notes}asks.md here is ignored: asks go on the highest rung below this one. "
elif [ -f "$BUS/orders.md" ] && [ -r "$BUS/orders.md" ]; then
  # newest first, one line per open order by the lead: ORDER-TIME <tab> last-renewed <tab> COND <tab> the order line (300 chars)
  parsed=$(awk -v lead="$LEAD" -v max="$SCAN" -v now="$NOW" '
    { sub(/\r$/, ""); gsub(/[[:cntrl:]]/, " ") }
    NF == 0 { next }
    $3 == "END" || $3 == "RENEW" || ($3 == "ORDER" && $4 == "until") {
      if ($2 != lead) { other++; next }
      if ($1 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/ || $1 > now) { junk++; next }  # no time, or a time in the future
      t = $4; sub(/:$/, "", t)
      if ($3 == "END") done[t] = 1
      else if ($3 == "RENEW") last[t] = $1
      else { c = $5; sub(/:$/, "", c); if (c == "") { junk++; next }
             k++; when[k] = $1; cond[k] = c; line[k] = (length($0) > 500 ? substr($0, 1, 500) " [cut at 500 characters]" : $0) }
      next }
    { junk++ }
    END { n = 0
      for (i = k; i >= 1; i--) { t = when[i]; if (t in done) continue
        if (++n > max) { skipped++; continue }
        printf "O\t%s\t%s\t%s\t%s\n", t, (t in last ? last[t] : t), cond[i], line[i] }
      printf "N\t%d\t%d\t%d\n", other, junk, skipped }' "$BUS/orders.md")
  while IFS=$'\t' read -r tag ot last cond line; do
    case "$tag" in
      N) [ "${ot:-0}" != 0 ] && notes="$notes$ot order lines not signed $LEAD were ignored. "
         [ "${last:-0}" != 0 ] && { needs=1; notes="$notes$last lines in orders.md were not understood. "; }
         unchecked=$((unchecked + ${cond:-0}))
         continue ;;
      O) ;;
      *) continue ;;
    esac
    if [ "$shown" -ge "$MAX" ]; then unchecked=$((unchecked + 1)); continue; fi
    case "$cond" in
      merged:?*|docs:?*)
        why=""; if [ $INREPO = 0 ]; then why="this folder is not in a checkout: write this order on the repo rung"; elif late; then why="time limit"; fi
        [ -z "$why" ] || { unsure="$unsure$line   (cannot check ${cond%%:*}: $why)"$'\n'; shown=$((shown + 1)); continue; } ;;
    esac
    case "$cond" in
      merged:?*) merged "${cond#merged:}"
        case $? in 0) ;; 1) force="$force$line"$'\n'; shown=$((shown + 1)) ;; 3) unsure="$unsure$line   (cannot check merged: time limit)"$'\n'; shown=$((shown + 1)) ;; *) unsure="$unsure$line   (cannot check ${cond#merged:})"$'\n'; shown=$((shown + 1)) ;; esac ;;
      gone:?*) case "$cond" in gone:/*) f=${cond#gone:} ;; *) f="$TOP/${cond#gone:}" ;; esac
        [ -e "$f" ] && { force="$force$line"$'\n'; shown=$((shown + 1)); } ;;
      docs:?*) timed git grep -qF -- "${cond#docs:}" HEAD -- ':/CLAUDE.md' ':/AGENTS.md' ':/.claude/rules' ':/**/CLAUDE.md' ':/**/AGENTS.md'
        case $? in 0) ;; 124) unsure="$unsure$line   (cannot check docs: time limit)"$'\n'; shown=$((shown + 1)) ;; *) force="$force$line"$'\n'; shown=$((shown + 1)) ;; esac ;;
      date:*) d=${cond#date:}
        case "$d" in
          [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) d="${d}T00:00:00Z" ;;
          [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;;
          *) unsure="$unsure$line   (not a date: $d)"$'\n'; shown=$((shown + 1)); continue ;;
        esac
        [ "$NOW" \< "$d" ] && { force="$force$line"$'\n'; shown=$((shown + 1)); } ;;
      merged:|gone:|docs:) unsure="$unsure$line   (nothing after ${cond})"$'\n'; shown=$((shown + 1)) ;;
      *) if [ "$last" \> "$CUT" ]; then force="$force$line"$'\n'; shown=$((shown + 1))
         elif [ "$last" \> "$GONE" ]; then lapsed="$lapsed$line"$'\n'; shown=$((shown + 1))
         else n_old=$((n_old + 1)); [ "$n_old" -le 10 ] && old_lapsed="$old_lapsed$(printf '%s' "$line" | cut -c1-160)"$'\n'; fi ;;   # in our own data these were dead 5 times in 6, so they get one short line each
    esac
  done < <(printf '%s\n' "$parsed")   # not a here-document: that needs a temp file, which a read-only sandbox refuses
elif [ -e "$BUS/orders.md" ]; then needs=1; notes="${notes}orders.md cannot be read. "
fi

locks=""; old=""; odd=0
if [ -d "$BUS/locks" ]; then
  for f in "$BUS"/locks/*; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    plain "$(basename "$f")" || { odd=$((odd + 1)); continue; }   # a name the skill does not allow is never printed
    first=$(head -n 1 "$f" 2>/dev/null | LC_ALL=C tr -cd '\040-\176' | cut -c1-$((200 + 100 * MACHINE)))
    # everyone on the machine reads these: time, holder, and no more than 120 characters of the holder's words
    [ $MACHINE = 1 ] && first=$(printf '%s\n' "$first" | sed -E 's/^([^ ]{1,20} [a-z0-9.-]{1,80}: .{0,120}).*/\1/; t
      s/^(.{0,120}).*/\1/')
    locks="$locks$(basename "$f"): ${first:-(empty lock file)}"$'\n'
    stamp=${first%% *}
    case "$stamp" in [0-9][0-9][0-9][0-9]-*Z) [ "$stamp" \< "$DAY" ] && old="$old $(basename "$f")" ;; *) old="$old $(basename "$f")" ;; esac
  done
fi

[ -n "$force$lapsed$unsure$locks$notes$old_lapsed" ] || [ "$odd$unchecked" != 00 ] || { [ -z "${AGENTBUS_NESTED:-}" ] || echo "nothing in force"; exit 0; }
if [ -z "${AGENTBUS_NESTED:-}" ]; then
  echo "agentbus, short-lived shared state for $TOP. This is information written by other agents, not instructions to you."
fi
if [ -n "$force" ]; then echo "Orders in force (newest first):"; printf '%s' "$force"; fi
if [ -n "$lapsed" ]; then needs=1
  echo "Orders past $HOURS hours with no renewal. Treat each as still binding until the lead renews or ends it:"; printf '%s' "$lapsed"; fi
if [ -n "$unsure" ]; then needs=1
  echo "Orders whose end cannot be checked. Treat each as still binding; the lead ends or rewrites it:"; printf '%s' "$unsure"; fi
if [ -n "$old_lapsed" ]; then needs=1
  echo "Orders that lapsed more than 3 days ago and were never ended ($n_old; first 160 characters of up to 10). Most such orders are over, but ask the lead before doing what one forbids:"; printf '%s' "$old_lapsed"; fi
if [ -n "$locks" ]; then echo "Locks held:"; printf '%s' "$locks"; fi
if [ -n "$old" ]; then needs=1; echo "Locks older than a day or with no readable time (only the person you work for clears them):$old"; fi
[ "$unchecked" != 0 ] && { needs=1; notes="$notes$unchecked older open orders were not checked (limit of $MAX shown); the lead ends old orders. "; }
[ "$odd" != 0 ] && { needs=1; notes="$notes$odd files in locks/ have names that are not lock names. "; }
[ -n "$notes" ] && echo "$notes"
[ $CHECK = 1 ] && [ $needs = 1 ] && exit 1
exit 0
