# Changelog

## 0.6.0 - unreleased

agentbus is now one skill file and no program.

### Changed

- The skill teaches three jobs through plain files in `.agentbus/`: the owner's rulings (`rulings.md`), named locks (`locks/NAME/`), and asks between agents (`asks.md`).
- The plugin ships the skill only. It has no hooks.

### Removed

- The `agentbus` command, its SQLite store, the hooks, `watch`, the protocol document and its conformance tests, and the wheel. An existing `.agentbus/bus.db` is left where it is and nothing reads it.
- File claims, handoffs, todos, presence and unread tracking. Use one git worktree per agent, and your issue tracker.

The last release of the command-line tool is [`v0.5.0`](https://github.com/wickdninja/agentbus/tree/v0.5.0). Its changelog is [there](https://github.com/wickdninja/agentbus/blob/v0.5.0/CHANGELOG.md).
