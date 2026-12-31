#!/usr/bin/env bash
# SessionStart hook: show a starting session what orders.sh shows, every rung of the ladder that covers its directory:
# orders in force and locks held. Prints nothing when there is no rung. Never blocks, never writes.
# orders.sh stops its slow checks after 10 seconds and shows at most 30 orders per rung; the line cap here is a second guard.
dir=$(cd "$(dirname "$0")" && pwd)
script="$dir/../skills/agentbus/orders.sh"; [ -f "$script" ] || script="$dir/orders.sh"
[ -f "$script" ] || exit 0
bash "$script" 2>/dev/null | head -n 400
exit 0
