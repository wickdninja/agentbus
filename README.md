<div align="center">

<img src="docs/agentbus.jpg" alt="A comic yellow bus full of agents leaps down a road made of a git commit graph, its robot driver pointing straight at you" width="100%">

# agentbus

**One skill that lets the coding agents on a repo share rulings, locks and questions.**

Plain files in one folder. Nothing to install, nothing running.

[![test](https://github.com/wickdninja/agentbus/actions/workflows/test.yml/badge.svg)](https://github.com/wickdninja/agentbus/actions/workflows/test.yml) [![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

</div>

<br>

## What it is

Give each agent its own git worktree and most collisions go away. Three things still need a shared place:

- **Rulings.** A decision from you that every agent on the repo follows.
- **Locks.** Who has the simulator, the build slot or the test database right now.
- **Asks.** A question from one agent to another, and its answer.

agentbus is one [skill file](skills/agentbus/SKILL.md) that teaches an agent to keep those in `.agentbus/`, a folder in the repo's main checkout that every worktree shares. Agents read it with `cat` and `grep` and write it with `>>` and `mkdir`.

<br>

## Use it

**Claude Code**

```
/plugin marketplace add wickdninja/agentbus
/plugin install agentbus@agentbus
```

**Any other agent**

Paste [`skills/agentbus/SKILL.md`](skills/agentbus/SKILL.md) into the repo's `AGENTS.md`, or put its path in the agent's brief.

Then give each agent a name in its brief. The agent you talk to is the lead: it creates the folder and writes down your rulings.

<br>

## What it looks like

```console
$ cat .agentbus/rulings.md
2026-12-31T09:14:02Z lead RULING: no schema changes this week
2026-12-31T11:40:55Z lead RULING: merges go through the lead, one at a time

$ grep -r '' .agentbus/locks
.agentbus/locks/sim-iphone-17/owner:2026-12-31T12:02:10Z codex-fix-login: UI tests, about 10 min

$ tail -n 2 .agentbus/asks.md
2026-12-31T12:03:31Z claude-paywall ASK to codex-fix-login: can I have the simulator when you finish?
2026-12-31T12:11:48Z codex-fix-login ANSWER to claude-paywall: released (re 12:03:31Z)
```

<br>

## What it is not

- **Not enforced.** A lock stops only an agent that checks it.
- **Not a task list.** Work lives in your issue tracker and in git.
- **Not for file edits.** One worktree per agent covers that.
- **One machine.** The folder is local and ignored by git.

<br>

## Why it is this small

Up to 0.5.0, agentbus was a command-line tool with a SQLite store, hooks and a live view. In our own counted test, a plain Markdown file with matching instructions did as well or better. In real use, the value was in the three jobs above. So the tool is gone and the instructions stayed. The last version of the tool is tag [`v0.5.0`](https://github.com/wickdninja/agentbus/tree/v0.5.0).

<br>

- [Security](SECURITY.md)
- [Contributing](CONTRIBUTING.md)

<br>

<div align="center">

MIT licensed

</div>
