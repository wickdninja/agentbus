# Changelog

## 0.6.0 - unreleased

agentbus is now one skill file and no program.

### Changed

- Lasting rules and decisions belong in the repo's tracked instruction files, one subject in one place, edited where they stand.
- `.agentbus/` folders form a ladder: work (a worktree), repo (the main checkout, seen from all of its worktrees), the directories above up to the workspace, and the machine (the home directory). `AGENTBUS_SEE_MAIN=0` keeps a repo's rung out of its linked worktrees.
- Each kind of entry travels one way: orders flow down from the rung they are written on, every lock lives in `~/.agentbus/locks` (the real home directory, whatever `$HOME` says; `AGENTBUS_MACHINE` names another), and asks go to the highest rung below the machine's and are read from every rung.
- `.agentbus/` holds only short-lived state: orders, one file each, that say how they end (`orders/`), named locks (`~/.agentbus/locks/NAME`), and asks between agents (`asks.md`).
- Every regular file in a rung's `orders/` is an order and binds until the lead moves it to `ended/`. What it says after `until:` is words for people and agents: no script reads an end into it, and nothing lapses.
- `skills/agentbus/orders.sh` prints every rung, highest first: each order's path, first line and `until:` text, under one of three headings by the age of its file (8 hours, 3 days), and the locks held. `--folders` lists the rungs, `--locks` prints the lock directory and `--asks NAME` prints the asks to and from one agent. `--check` fails while anything needs a lead. A rung, folder, order or asks file that cannot be read is named, never shown as empty, and orders past the limit (30 in full, 200 by path) are counted.
- The script finds checkouts by reading their `.git` entries and runs no git. When an entry cannot be followed it says the ladder is incomplete. For a worktree of a bare repo or of a separate git folder it uses the rungs at and above that folder and says so.
- The plugin ships the skill, that script and one session-start hook that prints its output.

### Removed

- The `agentbus` command, its SQLite store, its hooks, `watch`, the protocol document and its conformance tests, and the wheel. An existing `.agentbus/bus.db` is left where it is and nothing reads it.
- File claims, handoffs, todos, presence and unread tracking. Use one git worktree per agent, and your issue tracker.

The last release of the command-line tool is [`v0.5.0`](https://github.com/wickdninja/agentbus/tree/v0.5.0). Its changelog is [there](https://github.com/wickdninja/agentbus/blob/v0.5.0/CHANGELOG.md).
