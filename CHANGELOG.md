# Changelog

## 0.6.0 - unreleased

agentbus is now one skill file and no program.

### Changed

- Lasting rules and decisions belong in the repo's tracked instruction files, one subject in one place, edited where they stand.
- `.agentbus/` folders form a ladder: work (a worktree), repo (the main checkout, seen from all of its worktrees), the directories above up to the workspace, and the machine (the home directory). `AGENTBUS_SEE_MAIN=0` keeps a repo's rung out of its linked worktrees.
- Each kind of entry travels one way: orders flow down from the rung they are written on, every lock lives in `~/.agentbus/locks` (the real home directory, whatever `$HOME` says; `AGENTBUS_MACHINE` names another), and asks go to the highest rung below the machine's and are read from every rung.
- `.agentbus/` holds only short-lived state: orders that each say how they end (`orders.md`), named locks (`~/.agentbus/locks/NAME`), and asks between agents (`asks.md`).
- `skills/agentbus/orders.sh` prints every rung, highest first: the orders in force, the ones that lapsed without renewal, and the locks held. `--folders` lists the rungs, `--locks` prints the lock directory and `--asks NAME` prints the asks to and from one agent. One 10 second deadline covers a run (`AGENTBUS_BUDGET`); a git call still running then is killed and its order is listed as one that cannot be checked. A rung or an asks file that cannot be read is named, never shown as empty. An order whose end cannot be established, because git failed or a path cannot be seen, stays in the view, and so does a line that is not understood. Orders ended in the last 24 hours are listed apart. An order ends by itself when its file is gone, its date passes or its phrase reaches the tracked instruction files; any other order lapses after 8 hours unless renewed.
- The plugin ships the skill, that script and one session-start hook that prints its output.

### Removed

- The `agentbus` command, its SQLite store, its hooks, `watch`, the protocol document and its conformance tests, and the wheel. An existing `.agentbus/bus.db` is left where it is and nothing reads it.
- File claims, handoffs, todos, presence and unread tracking. Use one git worktree per agent, and your issue tracker.

The last release of the command-line tool is [`v0.5.0`](https://github.com/wickdninja/agentbus/tree/v0.5.0). Its changelog is [there](https://github.com/wickdninja/agentbus/blob/v0.5.0/CHANGELOG.md).
