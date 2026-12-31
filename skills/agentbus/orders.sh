#!/usr/bin/env bash
# Print the orders and the locks on every rung of the ladder that covers this directory. It only reads, runs no git, and never
# decides that an order is over.
#   orders.sh                  every rung, highest first
#   orders.sh --check [BUS]    the same (or one folder), and exit 1 if anything needs a lead
#   orders.sh --folders        one line per rung, lowest first: REACH <tab> FOLDER ("skipped": not used; "unreachable": it, or
#                              whether it is there, cannot be seen from here; "unknown" <tab> REASON: the list is incomplete)
#   orders.sh --asks ME        the last 40 asks and answers to ME, to all, or from ME, on every rung but the machine's
#   orders.sh --locks          the one lock directory of this machine; it is not created
#   orders.sh BUS              one folder
# A rung is a .agentbus folder: a real folder (not a symlink) that you own. Lowest first, the rungs are:
#   work       this directory up to the top of its checkout
#   above      in a linked worktree, the directories above it that do not also hold the main checkout
#   repo       the main checkout, seen from all of its worktrees too (AGENTBUS_SEE_MAIN=0: not from linked worktrees)
#   above      the directories above the main checkout; the highest one with a folder is called workspace (/ is always above)
#   machine    your home as the password database has it, not $HOME, which a sandbox may change. Locks only: orders and asks there
#              are ignored. $AGENTBUS_MACHINE, an absolute path, exists for tests and moves this rung and nothing else
# Checkouts are found by .git entries. A .git folder marks a main checkout; a .git file pointing to G/worktrees/NAME a linked
# worktree, of P if G is P/.git or in P/.git/modules. For any other G (a bare repo) its parent stands in for the main checkout, G's
# own folder is a rung too, and the view says so. Other pointers (a submodule's) change nothing; one that cannot be followed makes
# the ladder incomplete. If $PWD leads here through a symlink, the directories above it on that path are walked in the same way.
# An order is any regular file in BUS/orders/. Printed: its path, its first line that is not blank, [more] if other text follows, and
# the words after "until:". Only the first 64 KB are read. The file's modification time picks its heading, and nothing else.
set -u +e +f +a +k +v +x +o posix +o pipefail   # exported shell options change nothing here, except noexec and onecmd, which stop any script
unset CDPATH POSIXLY_CORRECT GLOBIGNORE; shopt -u failglob nocasematch nocaseglob xpg_echo; shopt -s nullglob dotglob
export LC_ALL=C   # bytes, not characters: one invalid UTF-8 byte in a file makes the macOS awk give up on all of it
usage() { echo "usage: orders.sh [--check] [BUS] | --folders | --asks ME | --locks" >&2; exit 2; }
MODE=view; CHECK=0; ME=""
case "${1:-}" in
  --check) CHECK=1; shift ;;
  --folders|--locks) MODE=${1#--}; shift ;;
  --asks) MODE=asks; ME=${2:-}; shift; [ $# -gt 0 ] && shift ;;
esac
case "$MODE $# ${1:-}" in "view 0 "|"view 1 "[!-]*|[!v]*" 0 ") ;; *) usage ;; esac
plain() { case "$1" in ""|*[!a-z0-9.-]*) return 1 ;; esac; }   # the only characters allowed in agent and lock names
[ $MODE != asks ] || plain "$ME" || { echo "orders.sh --asks: a name is lowercase letters, digits, . and -" >&2; exit 2; }
FULL=30; PATHS=200; RC=0; TAB=$'\t'; NL=$'\n'
phys() { local p; [ -n "$1" ] || return 1; p=$( ( cd "$1" && { env pwd -P || pwd -P; } ) 2>/dev/null ); case "$p" in /*) printf '%s\n' "$p" ;; *) return 1 ;; esac; }   # the program, not the builtin: it also settles upper and lower case on macOS
real() { local up; phys "$1" || { up=$(phys "$(dirname "$1")") && printf '%s\n' "${up%/}/${1##*/}"; }; }   # one that cannot be entered is still named
there() { [ -e "$1" ] || [ -L "$1" ]; }
absent() { ! there "$1" && case "$(ls -d -- "$1" 2>&1)" in *": No such file or directory"|*": Not a directory") ;; *) false ;; esac; }   # gone for certain, not merely out of sight
odd_path() { case "$1" in *[[:cntrl:]]*|*$'\302'[$'\200'-$'\237']*) ;; *) return 1 ;; esac; }   # such a path could forge a line
safe() { if odd_path "$1"; then printf '%s' "$1" | tr '\000-\037\177\200-\237' '?'; else printf '%s' "$1"; fi; }
# The home directory. ~NAME asks the password database, whatever $HOME says.
REAL=""; name=$(id -un 2>/dev/null)
case "$name" in ""|[!A-Za-z_]*|*[!A-Za-z0-9._-]*) ;; *) eval "REAL=~$name"; REAL=$(phys "$REAL") ;; esac
[ "$REAL" != / ] || REAL=""; MACH=$REAL
if [ -n "${AGENTBUS_MACHINE+set}" ]; then
  case "$AGENTBUS_MACHINE" in /*) MACH=$(phys "$AGENTBUS_MACHINE") ;; *) MACH="" ;; esac
  [ -n "$MACH" ] && [ "$MACH" != / ] || { echo "orders.sh: AGENTBUS_MACHINE must be the absolute path of an existing directory" >&2; exit 2; }
fi
if [ $MODE = locks ]; then
  [ -n "$MACH" ] || { echo "orders.sh --locks: the home directory of this user cannot be found or entered: there are no locks here" >&2; exit 1; }
  echo "$MACH/.agentbus/locks"; exit 0
fi
home() { [ "$1" = "$MACH" ] || [ "$1" = "$REAL" ]; }   # a home directory is never a main checkout or an ordinary rung

# ---- the ladder ----
LADDER=""; HIGHEST_FIRST=""; UNKNOWN=""; LINKED=""; IN_CHECKOUT=0; NOTES=""; HIDDEN=""; ROOT=0
unknown() { local u; u="$(safe "$1") $2"; case "; $UNKNOWN; " in *"; $u; "*) ;; *) UNKNOWN="$UNKNOWN${UNKNOWN:+; }$u" ;; esac; }
add() {  # add REACH DIR: put DIR's folder on the ladder, once, if it has one
  local b="${2%/}/.agentbus" reach=$1
  [ "$1" = machine ] || ! home "$2" || return 0
  if there "$b"; then { [ -d "$b" ] && [ ! -L "$b" ] && [ -O "$b" ]; } || reach=skipped
  elif absent "$b"; then return 0
  else reach=unreachable; fi
  ! odd_path "$b" || { reach=skipped; b=$(safe "$b"); }
  case "$NL$HIGHEST_FIRST$NOTES" in *"$TAB$b$NL"*|*"is left out: $b$NL"*) return 0 ;; esac
  case "$1$NL$HIDDEN" in machine*) ;; *"$NL$2$NL"*) NOTES="${NOTES}AGENTBUS_SEE_MAIN=0: this rung of the main checkout is left out: $b$NL"; return 0 ;; esac
  HIGHEST_FIRST="$reach$TAB$b$NL$HIGHEST_FIRST"
}
main_of() {  # main_of DIR -> MAIN: DIR if it is a main checkout, another directory if DIR is a linked worktree's top, else empty
  local g="$1/.git" x="" more="" p; MAIN=""; STORE=""   # STORE: the worktree's git folder, when that is not a main checkout's .git
  if [ -d "$g" ]; then home "$1" || MAIN=$1; return; fi
  if ! there "$g"; then absent "$g" || unknown "$g" "cannot be seen from here"; return; fi
  [ ! -f "$g" ] || { { IFS= read -r x; more=$(tr -d '[:space:]' | head -c 1); } < "$g"; } 2>/dev/null
  x=${x%$'\r'}
  case "$more|$x" in "|gitdir: "?*) x=${x#gitdir: } ;; *) unknown "$g" "cannot be read as a pointer to a git folder"; return ;; esac
  case "$x" in /*) ;; *) x="$1/$x" ;; esac
  while case "$x" in *//*) ;; *) false ;; esac; do x="${x%%//*}/${x#*//}"; done; x=${x%/}
  case "$x" in */worktrees) [ -f "$x/HEAD" ] || { unknown "$g" "is a worktree pointer with no name"; return; } ;; esac; case "${x##*/worktrees/}" in ""|*/*) return ;; esac   # no worktree's, or a submodule's inside a linked worktree
  [ -f "$x/commondir" ] || [ ! -d "$x/objects" ] || return 0   # a whole git folder that sits in a directory called worktrees
  [ -d "$x" ] || unknown "$g" "points to a place that is not there or cannot be seen"; p=${x%/worktrees/*}
  case "$p" in */.git|*/.git/modules/*) p=${p%/.git/modules/*}; p=${p%/.git}; MAIN=$(real "${p:-/}") ;;
    *) STORE=$(real "${p:-/}") && MAIN=${STORE%/*} && MAIN=${MAIN:-/} ;; esac; [ -n "$MAIN" ] || unknown "$g" "leads to a main checkout that cannot be reached from here"
}
climb() {  # climb DIR LABEL SKIP: add the rungs from DIR up, leaving out SKIP, a main checkout, and everything above it
  local d=$1 label=$2 main store next used
  while [ -n "$d" ] && [ "$d" != "$REAL" ]; do
    case "$3/" in "$d"/*) return ;; esac
    main_of "$d"; main=$MAIN; store=$STORE; next=${d%/*}
    case "$NL$LINKED" in *"$NL$d$NL"*) main="" ;; esac   # already followed: two checkouts can sit under each other's worktrees
    if [ -z "$main" ]; then add "$label" "$d"; d=$next; continue; fi
    if [ "$main$store" = "$d" ]; then add repo "$d"
    else
      LINKED="$LINKED$d$NL"; add "$label" "$d"
      used=": the rungs at and above it are used"; [ "${AGENTBUS_SEE_MAIN:-1}" != 0 ] || { used=""; HIDDEN="$HIDDEN$main$NL$store$NL"; }
      [ -z "$store" ] || NOTES="${NOTES}this worktree's git folder is $(safe "$store"), not a main checkout's .git$used; if the repo's main checkout is somewhere else, its rung is not shown$NL"
      home "$main" || { climb "$next" above "$main"; next=$main; }
      [ -z "$store" ] || add repo "$store"
      add repo "$main"; fi
    [ "$label" != low ] || { label=shared; IN_CHECKOUT=1; }; d=$next
  done
  [ -n "$d" ] || ROOT=1   # the walk got to /, whose folder goes on last, above everything else
}

# ---- one folder ----
# awk: the first n bytes of s, less the last character if the cut went through it, and CUT set if anything was cut
FIRST_LINES='function clip(s, n) { if (length(s) <= n) return s; CUT = 1; n = substr(s, n + 1, 1) ~ /[\200-\277]/ ? substr(s, 1, n) "\001" : substr(s, 1, n)
    sub(/[\300-\377]?[\200-\277]*\001$/, "", n); return n " [cut]" }
  NR == 1 { sub(/^\357\273\277/, "") }
  { until = !found && /^until:/; over = /^ended:/; gsub(/\302[\200-\237]|[[:cntrl:]]/, " "); gsub(/^ +| +$/, "") }
  until { found = 1; ends = substr($0, 7); sub(/^ +/, "", ends) }
  text == "" { text = $0; next }
  $0 != "" && !until && !over { more = " [more]" }
  END { text = (text == "" ? "(empty)" : clip(text, 300)) more; ends = ends == "" ? "states no end" : "until: " clip(ends, 120)
    print (CUT || ends == "states no end" ? "!" : "-") text " | " ends }'
list_orders() {  # list_orders DIR: print the orders in it; sets needs
  local f i held n_rest odd gone age text mark fresh late old new rest
  for _ in 1 2; do
    held=0; n_rest=0; odd=0; gone=0; fresh=""; late=""; old=""; new=(); rest=()
    { [ -d "$1" ] && [ ! -L "$1" ] && [ -r "$1" ] && [ -x "$1" ] && ls -A "$1" >/dev/null 2>&1; } || {
      needs=1; echo "orders/ here is not a folder that can be read: orders may be in force that are not shown"; return; }
    for f in "$1"/*; do
      if [ -L "$f" ] || { [ -e "$f" ] && [ ! -f "$f" ]; }; then odd=$((odd + 1)); continue; fi
      if absent "$f"; then gone=1; continue; fi
      i=$held   # new: the newest FULL of them, newest first; of two with one time, the later name first
      while [ $i -gt 0 ] && ! [ "${new[i-1]}" -nt "$f" ]; do new[i]=${new[i-1]}; i=$((i - 1)); done
      new[i]=$f
      if [ $held -lt $FULL ]; then held=$((held + 1)); else rest[n_rest]=${new[FULL]}; n_rest=$((n_rest + 1)); fi
    done
    i=0; while [ $i -lt $held ]; do f=${new[i]}; i=$((i + 1)); mark=""
      # "! -mmin 0": the macOS find calls a file written this very second one from the future
      age=$(find "$f" -mmin -0 ! -mmin 0 -exec echo future \; -o -mmin -480 -exec echo fresh \; -o -mmin -4320 -exec echo late \; -o -exec echo old \; 2>/dev/null)
      text=$(set -o pipefail; { head -c 65536 < "$f" | tr -d '\000' | awk "$FIRST_LINES"; } 2>/dev/null) || {
        ! absent "$f" || { gone=1; continue; }
        text="!(cannot be read)"; }
      case "$age" in fresh|late|old) ;; *) age=late; mark=" (time unknown)" ;; esac
      case "$text" in !*) needs=1 ;; esac
      text="$(safe "$f"): ${text#?}$mark$NL"
      case $age in fresh) fresh="$fresh$text" ;; late) late="$late$text" ;; old) old="$old$text" ;; esac
    done
    [ $gone = 1 ] || break   # one was moved while this was reading: list again, once
  done
  [ -z "$late$old" ] && [ $((n_rest + odd + gone)) = 0 ] || needs=1
  [ -z "$fresh" ] || printf 'Orders:\n%s' "$fresh"
  [ -z "$late" ] || printf 'Orders past 8 hours with no renewal. Each still binds until the lead moves it:\n%s' "$late"
  [ -z "$old" ] || printf 'Orders older than 3 days. Each still binds; ask the lead before doing what one forbids:\n%s' "$old"
  if [ $n_rest -gt 0 ]; then
    echo "More orders, by path only (limit of $FULL shown in full). Each binds; read the file:"
    i=$n_rest; while [ $i -gt 0 ] && [ $i -gt $((n_rest - PATHS)) ]; do i=$((i - 1)); safe "${rest[i]}"; echo; done
    [ $i = 0 ] || echo "and $i more orders in $(safe "$1") that are not shown. Each binds"
  fi
  [ $odd = 0 ] || echo "$odd entries in orders/ are not regular files and were not opened: an order may be among them"
  [ $gone = 0 ] || echo "orders/ kept changing while it was read: an order may be missing here. Run this again"
}
rung() {  # rung BUS: print what one folder holds; exit 10 if it needs a lead
  local bus=$1 machine=0 needs=0 f lock first stamp day locks="" old="" odd=0 n=0
  [ -z "$MACH" ] || [ "$(phys "$bus/..")" != "$MACH" ] || machine=1
  if [ -s "$bus/orders.md" ]; then needs=1
    echo "orders.md here is the old format and its lines are not read: the lead rewrites each as a file in orders/ on the rung it limits"
  elif ! there "$bus/orders.md" && ! absent "$bus/orders.md"; then needs=1; echo "orders.md, the old format, cannot be seen from here"; fi
  if absent "$bus/orders"; then :
  elif [ $machine = 0 ]; then list_orders "$bus/orders"
  elif [ -n "$(ls -A "$bus/orders" 2>&1)" ]; then needs=1; echo "orders/ here is ignored: write an order on the rung it limits"; fi
  if [ $machine = 1 ]; then [ ! -s "$bus/asks.md" ] || echo "asks.md here is ignored: asks go on the highest rung below this one"
  elif ! absent "$bus/asks.md" && ! { [ -f "$bus/asks.md" ] && [ -r "$bus/asks.md" ]; }; then needs=1; echo "asks.md cannot be read"; fi
  if ! absent "$bus/locks"; then
    { [ -d "$bus/locks" ] && [ -r "$bus/locks" ] && [ -x "$bus/locks" ]; } || { needs=1; echo "locks/ cannot be read"; }
    day=$(date -u -v-24H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "24 hours ago" +%Y-%m-%dT%H:%M:%SZ)
    for f in "$bus"/locks/*; do
      lock=${f##*/}
      { plain "$lock" && [ -f "$f" ] && [ ! -L "$f" ]; } || { odd=$((odd + 1)); continue; }   # a name the skill does not allow is never printed
      n=$((n + 1)); [ $n -le $FULL ] || continue
      first=$(head -n 1 "$f" 2>/dev/null | tr -cd '\040-\176' | cut -c1-$((200 + 100 * machine)))
      # everyone on the machine reads these: time, holder, and no more than 120 characters of the holder's words
      [ $machine = 0 ] || first=$(printf '%s\n' "$first" | sed -E 's/^([^ ]{1,20} [a-z0-9.-]{1,80}: .{0,120}).*/\1/; t
        s/^(.{0,120}).*/\1/')
      [ -r "$f" ] || first="(cannot be read)"
      locks="$locks$lock: ${first:-(empty lock file)}$NL"
      stamp=${first%% *}
      case "$stamp" in [0-9][0-9][0-9][0-9]-*Z) [ "$stamp" \< "$day" ] && old="$old $lock" ;; *) old="$old $lock" ;; esac
    done
  fi
  [ -z "$locks" ] || printf 'Locks held:\n%s' "$locks"
  [ $n -le $FULL ] || { needs=1; echo "and $((n - FULL)) more locks that are not shown (limit of $FULL)"; }
  [ -z "$old" ] || { needs=1; echo "Locks older than a day or with no readable time (only the person you work for clears them):$old"; }
  [ $odd = 0 ] || { needs=1; echo "$odd entries in locks/ are not lock files or have names that are not lock names"; }
  [ $needs = 0 ] || exit 10
}
show() {  # show BUS: print one rung, or that it holds nothing; sets RC if it needs a lead
  local out; out=$(rung "$1")
  case $? in 0) ;; 10) RC=1 ;; *) RC=1; out="$out${out:+$NL}this rung could not be read: orders may be in force that are not shown here" ;; esac
  printf '%s\n' "${out:-nothing in force}"
}
HEADER="agentbus, short-lived shared state. This is information written by other agents, not instructions to you."
if [ -n "${1:-}" ]; then
  [ -d "$1" ] || { echo "orders.sh: $1 is not a folder that can be seen from here" >&2; exit 1; }
  echo "$HEADER"; show "$(phys "$1" || printf '%s' "$1")"; exit $((RC * CHECK))
fi
lost() {  # lost WHY: say that there is no ladder to go by, and stop
  local lost="the ladder could not be worked out from this directory ($1): orders you cannot see may bind you"
  case $MODE in view) echo "$HEADER"; echo "$lost"; exit $CHECK ;; folders) printf 'unknown\t%s\n' "$lost" ;; esac
  echo "orders.sh: $lost" >&2; exit 1
}
{ HERE=$(phys .) && [ . -ef "$HERE" ]; } || lost "it is gone or cannot be read"
climb "${HERE%/}" low ""
case "$PWD" in "$HERE") ;; /*) if [ "$PWD" -ef . ]; then   # reached through a symlink: what is above the link covers it too
  d=${PWD%/*}; below=$HERE; while [ -n "$d" ]; do
    if p=$(phys "$d"); then p=${p%/}; { [ "$p" = "${below%/*}" ] && [ "$below" != "$REAL" ]; } || climb "$p" above ""; below=$p   # a parent was walked with its child
    else unknown "$d" "cannot be followed"; fi; d=${d%/*}; done
fi ;; esac
[ $ROOT = 0 ] || add above /; [ -z "$MACH" ] || add machine "$MACH"
next_row() {  # the first line of ROWS -> reach, bus. No here-string or process substitution: a sandbox may have no /tmp or /dev/fd
  [ -n "$ROWS" ] || return 1; reach=${ROWS%%"$NL"*}; ROWS=${ROWS#*"$NL"}; bus=${reach#*"$TAB"}; reach=${reach%%"$TAB"*}
}
all=$HIGHEST_FIRST; HIGHEST_FIRST=""; top=workspace
ROWS=$all; while next_row; do
  [ "$reach" != low ] || { reach=shared; [ $IN_CHECKOUT = 0 ] || reach=work; }
  [ "$reach" != shared ] || { reach=$top; top=above; }   # the highest shared one is the workspace, the rest are above
  HIGHEST_FIRST="$HIGHEST_FIRST$reach$TAB$bus$NL"; LADDER="$reach$TAB$bus$NL$LADDER"
done; problem=""
[ -z "$all" ] || [ -n "$LADDER" ] || lost "the rungs found could not be listed"
[ -z "$UNKNOWN" ] || problem="The ladder is incomplete: $UNKNOWN. A rung may be missing, and its orders may bind you."
[ -n "$MACH" ] || problem="$problem${problem:+ }The machine's directory cannot be found or entered, so no lock can be seen or taken."
[ -n "$LADDER$problem$NOTES" ] || exit 0
if [ $MODE = folders ]; then
  [ -z "$UNKNOWN" ] || printf 'unknown\t%s\n' "$UNKNOWN"
  printf '%s' "$LADDER"; [ -n "$problem" ] || exit 0
  echo "orders.sh: $problem" >&2; exit 1
fi
if [ $MODE = asks ]; then
  n=${ME//./\\.}
  ROWS=$LADDER; while next_row; do
    case "$reach" in machine|skipped|unreachable) continue ;; esac
    [ -f "$bus/asks.md" ] && [ -r "$bus/asks.md" ] || continue
    grep -aE "^[^ ]+ ([^ ]+ (ASK|ANSWER) to ($n|all)|$n (ASK|ANSWER) to [^ ]+): " "$bus/asks.md" | tr -d '\000-\010\013-\037\177' | sed -e $'s/\302[\200-\237]//g' -e "s/^/$reach: /"
  done | sort -s -k 2,2 | tail -n 40   # by time, whichever rung a line is on
  ROWS=$LADDER; while next_row; do
    case "$reach:$bus" in machine:*|skipped:*|*":$MACH/.agentbus") continue ;; esac
    absent "$bus/asks.md" || { [ -f "$bus/asks.md" ] && [ -r "$bus/asks.md" ]; } || echo "cannot be read, so asks may be missing here: $bus/asks.md"
  done
  [ -z "$problem" ] || echo "$problem"; exit 0
fi
echo "$HEADER"; skipped=""; [ -z "$problem" ] || { RC=1; echo "$problem"; }
printf '%s' "$NOTES"
ROWS=$HIGHEST_FIRST; while next_row; do
  dir=${bus%/.agentbus}; dir=${dir:-/}; covers="$dir and everything under it"
  case "$reach" in
    skipped) RC=1; skipped="$skipped $bus"; continue ;;
    unreachable) RC=1
      if [ "$dir" = "$MACH" ]; then echo "the machine rung at $dir could not be reached from here: no lock can be seen or taken"
      else echo "the rung at $dir could not be reached from here; its orders may bind you: ask the lead"; fi
      continue ;;
    repo) covers="$covers, and its worktrees" ;;
  esac
  echo "$reach rung: $bus (covers $covers)"; show "$bus"
done
[ -z "$skipped" ] || echo "skipped (not a real folder of yours, or a path this cannot print), never read or written:$skipped. Its orders may bind you: ask the lead."
exit $((RC * CHECK))
