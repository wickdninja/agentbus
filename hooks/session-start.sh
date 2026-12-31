#!/usr/bin/env bash
# SessionStart hook: show a starting session the orders in force and the locks held, from every .agentbus folder in its
# directory and the directories above it. Prints nothing when there is none. Never blocks, never writes.
# orders.sh shows at most 50 orders, cuts each at 500 characters and stops checking after 8 seconds; the line cap here is a second guard.
dir=$(cd "$(dirname "$0")" && pwd)
script="$dir/../skills/agentbus/orders.sh"; [ -f "$script" ] || script="$dir/orders.sh"
[ -f "$script" ] || exit 0
bash "$script" 2>/dev/null | head -n 160
exit 0
