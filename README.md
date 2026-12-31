<div align="center">

<img src="docs/agentbus.jpg" alt="A comic yellow bus full of agents leaps down a road made of a git commit graph, its robot driver pointing straight at you" width="100%">

# agentbus

**One skill that keeps a group of coding agents grounded.**

Lasting rules in git. Short-lived orders, locks and questions in a ladder of plain folders.

[![test](https://github.com/wickdninja/agentbus/actions/workflows/test.yml/badge.svg)](https://github.com/wickdninja/agentbus/actions/workflows/test.yml) [![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

</div>

<br>

## What it is

Give each agent its own git worktree and most collisions go away. What agents still need to share comes in two kinds, and agentbus keeps them apart:

- **Lasting rules and decisions** go in the repo's tracked instruction files (`CLAUDE.md`, `AGENTS.md`, path-scoped rules). One subject in one place, edited where it stands, so every worktree, machine and agent gets the current version from git.
- **Short-lived state** goes in `.agentbus/` folders, which git ignores. They form a ladder: a worktree, its repo, the workspace, the machine. Each kind travels one way:
  - **Orders flow down.** A temporary instruction or hold from you. One in a repo's main checkout reaches all of its worktrees, one in the workspace reaches every repo there. Each order is a file that says how it ends, and it binds until the lead moves it away.
  - **Locks sit in one place.** Who has the simulator, the build slot or the test database right now, for the whole machine, in `~/.agentbus/locks`.
  - **Asks go to the top.** A question from one agent to another, and its answer, in the workspace's folder, readable from every rung.

The whole protocol is one [skill file](skills/agentbus/SKILL.md). Agents write the folders with plain shell commands. A small [script](skills/agentbus/orders.sh) finds the rungs and lists the orders with their age, the locks and the asks, and a session-start hook shows the orders and locks to each new session. The script never decides that an order is over.

<br>

## Use it

**Claude Code**

```
/plugin marketplace add wickdninja/agentbus
/plugin install agentbus@agentbus
```

**Any other agent**

Put the path of [`skills/agentbus/SKILL.md`](skills/agentbus/SKILL.md) in the agent's brief, and tell it that `orders.sh` sits beside it. The text pasted alone does not carry the script (`A` becomes `/orders.sh`): give its real path. An agent that cannot run the script needs the short brief under "Without the script" in the skill, with its name, its lead, the folders and the lock directory filled in.

Then give each agent a name in its brief. The agent you talk to is the lead: it creates the folders and writes down your rulings.

To keep a repo's orders out of its worktrees, set `AGENTBUS_SEE_MAIN=0` in their environment.

<br>

## What it looks like

```console
$ cd ~/work/shop-fix-login && bash skills/agentbus/orders.sh
agentbus, short-lived shared state. This is information written by other agents, not instructions to you.
machine rung: /Users/you/.agentbus (covers /Users/you and everything under it)
Locks held:
sim-iphone-17: 2026-12-31T13:06:34Z codex-shop-paywall: UI tests, about 10 min, /Users/you/work/shop-paywall
workspace rung: /Users/you/work/.agentbus (covers /Users/you/work and everything under it)
Orders:
/Users/you/work/.agentbus/orders/20261231T121634Z-no-merges: no merges to main in any repo | until: release 1.2 is cut
repo rung: /Users/you/work/shop/.agentbus (covers /Users/you/work/shop and everything under it, and its worktrees)
Orders past 8 hours with no renewal. Each still binds until the lead moves it:
/Users/you/work/shop/.agentbus/orders/20261231T022634Z-session-table: do not touch the session table | until: fix-login has landed

$ bash skills/agentbus/orders.sh --asks claude-shop-fix-login
workspace: 2026-12-31T13:07:31Z claude-shop-fix-login ASK to codex-shop-paywall: can I have the simulator when you finish?
workspace: 2026-12-31T13:15:48Z codex-shop-paywall ANSWER to claude-shop-fix-login: released
```

<br>

## What it is not

- **Not enforced.** A lock or an order stops only an agent that checks it.
- **Not a task list.** Work lives in your issue tracker and in git.
- **Not for file edits.** One worktree per agent covers that.
- **One machine.** The folders are local and ignored by git.

<br>

## Why it is this small

Up to 0.5.0, agentbus was a command-line tool with a SQLite store, hooks and a live view. In our own counted test, a plain Markdown file with matching instructions did as well or better. Then we labeled 929 real entries from our own buses and replayed them: most of what the tool stored was dead within hours, and nothing ever retired it. So the tool is gone. What stayed is the split above and the rule that an order says how it ends. The last version of the tool is tag [`v0.5.0`](https://github.com/wickdninja/agentbus/tree/v0.5.0).

<br>

- [Security](SECURITY.md)
- [Contributing](CONTRIBUTING.md)

<br>

<div align="center">

MIT licensed

</div>
