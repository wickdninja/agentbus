#!/usr/bin/env bash
# Print the orders that are in force, the ones that lapsed without being renewed, and the locks held.
#   orders.sh [BUS]            BUS defaults to <main checkout>/.agentbus
#   orders.sh --check [BUS]    the same, and exit 1 if anything needs the lead (lapsed orders, old locks)
# An order line:  TIME NAME ORDER until COND: TEXT
#   COND a script can see:  merged:REF  (REF is on the default branch)   gone:PATH   date:YYYY-MM-DD[THH:MM:SSZ]
#   any other COND is free text: the order lapses HOURS (8) after it was written or last renewed.
# Closing lines:  TIME NAME END ORDER-TIME: WHY      TIME NAME RENEW ORDER-TIME
# Two orders written in the same second share a time, so an END or RENEW for that time applies to both.
# Needs bash 3.2+, awk and git. Reads only; never writes.
set -u
CHECK=0; [ "${1:-}" = "--check" ] && { CHECK=1; shift; }
HOURS=${AGENTBUS_ORDER_HOURS:-8}
if [ -n "${1:-}" ]; then BUS=$1; else
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || { echo "agentbus: not in a git checkout; pass the folder" >&2; exit 2; }
  BUS="$(dirname "$common")/.agentbus"
fi
[ -d "$BUS" ] || exit 0
TOP=$(dirname "$BUS")
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
CUT=$(date -u -v-"${HOURS}"H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$HOURS hours ago" +%Y-%m-%dT%H:%M:%SZ)
DAY=$(date -u -v-24H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "24 hours ago" +%Y-%m-%dT%H:%M:%SZ)
DEF=$(git -C "$TOP" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || echo main)
needs=0; force=""; lapsed=""

if [ -f "$BUS/orders.md" ]; then
  # one line per open order: ORDER-TIME <tab> last-renewed <tab> COND <tab> the whole order line
  open=$(awk '
    $3 == "END"   { t = $4; sub(/:$/, "", t); done[t] = 1; next }
    $3 == "RENEW" { last[$4] = $1; next }
    $3 == "ORDER" && $4 == "until" { c = $5; sub(/:$/, "", c); k++; when[k] = $1; cond[k] = c; line[k] = $0 }
    END { for (i = 1; i <= k; i++) { t = when[i]; if (!(t in done)) printf "%s\t%s\t%s\t%s\n", t, (t in last ? last[t] : t), cond[i], line[i] } }' "$BUS/orders.md")
  while IFS=$'\t' read -r ot last cond line; do
    [ -n "$ot" ] || continue
    case "$cond" in
      merged:*) ref=${cond#merged:}
        if git -C "$TOP" rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then
          git -C "$TOP" merge-base --is-ancestor "$ref" "$DEF" 2>/dev/null && continue
          force="$force$line"$'\n'
        else lapsed="$lapsed$line   (cannot find $ref to check)"$'\n'; fi ;;
      gone:*) [ -e "$TOP/${cond#gone:}" ] && force="$force$line"$'\n' ;;
      date:*) d=${cond#date:}; [ ${#d} -le 10 ] && d="${d}T00:00:00Z"
        [ "$NOW" \< "$d" ] && force="$force$line"$'\n' ;;
      *) if [ "$last" \> "$CUT" ]; then force="$force$line"$'\n'; else lapsed="$lapsed$line"$'\n'; fi ;;
    esac
  done <<EOF
$open
EOF
fi

if [ -n "$force" ]; then echo "Orders in force in this repo (from $BUS/orders.md):"; printf '%s' "$force"; fi
if [ -n "$lapsed" ]; then needs=1
  echo "Orders that lapsed after $HOURS hours without being renewed or ended. They may or may not still hold; the lead renews or ends each one:"; printf '%s' "$lapsed"; fi
if [ -d "$BUS/locks" ]; then
  locks=$(grep -r '' "$BUS/locks" 2>/dev/null | sed "s|^$BUS/locks/||")
  if [ -n "$locks" ]; then echo "Locks held:"; printf '%s\n' "$locks"
    old=$(printf '%s\n' "$locks" | awk -v day="$DAY" -F: '{ split($2, a, " "); t = a[1] ":" $3 ":" substr($4, 1, 3); if (t < day) print $1 }')
    [ -n "$old" ] && { needs=1; echo "Locks older than a day (the lead decides): $(echo $old)"; }
  fi
fi
[ $CHECK = 1 ] && [ $needs = 1 ] && exit 1
exit 0
