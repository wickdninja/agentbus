#!/usr/bin/env bash
# SessionStart hook: tell a starting session which orders are in force in this repo and which locks are held.
# Prints nothing outside a git checkout or in a repo with no .agentbus folder. Never blocks, never writes.
dir=$(cd "$(dirname "$0")" && pwd)
script="$dir/../skills/agentbus/orders.sh"; [ -f "$script" ] || script="$dir/orders.sh"
[ -f "$script" ] || exit 0
out=$(bash "$script" 2>/dev/null | head -c 6000)
[ -n "$out" ] || exit 0
printf 'agentbus: short-lived shared state for this repo. Lasting rules are in its instruction files, not here.\n%s\n' "$out"
exit 0
