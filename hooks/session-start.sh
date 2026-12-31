#!/usr/bin/env bash
# SessionStart hook: show a starting session what orders.sh shows, every rung of the ladder that covers its directory:
# orders in force and locks held. Prints nothing when there is no rung. Never blocks, never writes.
# orders.sh stops its slow checks after 10 seconds and caps every list, so a rung is at most about 90 lines; the cap here
# is a second guard, and it says so when it cuts.
dir=$(cd "$(dirname "$0")" && pwd)
script="$dir/../skills/agentbus/orders.sh"; [ -f "$script" ] || script="$dir/orders.sh"
[ -f "$script" ] || exit 0
bash "$script" 2>/dev/null | {
  n=0; while IFS= read -r line; do n=$((n + 1)); [ $n -gt 600 ] || printf '%s\n' "$line"; done
  [ $n -le 600 ] || echo "This view was cut at 600 of $n lines: orders may be in force that are not shown here. Run orders.sh yourself."
}
exit 0
