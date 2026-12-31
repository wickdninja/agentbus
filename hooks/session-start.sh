#!/usr/bin/env bash
# SessionStart hook: show a starting session what orders.sh shows, every rung of the ladder that covers its directory:
# its orders and the locks held. Prints nothing when there is no rung. Never blocks, never writes, never cuts.
bash "$(cd "$(dirname "$0")" && pwd)/../skills/agentbus/orders.sh" 2>/dev/null
exit 0
