# Changelog

## 0.6.0 - unreleased

agentbus is now one skill file and no program.

### Changed

- Lasting rules and decisions belong in the repo's tracked instruction files, one subject in one place, edited where they stand.
- `.agentbus/` folders compose by directory: a folder covers the directory it sits in and everything under it, and a session sees every folder above where it works, nearest first. So a workspace, a repo's main checkout and a worktree can each have one.
- `.agentbus/` holds only short-lived state: orders that each say how they end (`orders.md`), named locks (`locks/NAME`), and asks between agents (`asks.md`).
- `skills/agentbus/orders.sh` prints the orders in force, the ones that lapsed without renewal, and the locks held. An order ends by itself when its branch is merged, its file is gone or its date passes; any other order lapses after 8 hours unless renewed.
- The plugin ships the skill, that script and one session-start hook that prints its output.

### Removed

- The `agentbus` command, its SQLite store, its hooks, `watch`, the protocol document and its conformance tests, and the wheel. An existing `.agentbus/bus.db` is left where it is and nothing reads it.
- File claims, handoffs, todos, presence and unread tracking. Use one git worktree per agent, and your issue tracker.

The last release of the command-line tool is [`v0.5.0`](https://github.com/wickdninja/agentbus/tree/v0.5.0). Its changelog is [there](https://github.com/wickdninja/agentbus/blob/v0.5.0/CHANGELOG.md).
