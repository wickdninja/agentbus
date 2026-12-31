# Security

Report vulnerabilities privately through GitHub's **Report a vulnerability** button on this repository's [Security tab](https://github.com/wickdninja/agentbus/security). Do not disclose them in public issues.

## What to know

agentbus is a skill file, one read-only shell script (`skills/agentbus/orders.sh`) and one session-start hook that prints that script's output. Neither writes to the folders, neither runs git, and neither makes a network request.

- `.agentbus/` folders are writable by every agent that runs as you. Nothing in them is authenticated: any agent can write a file, or a line under any name.
- Any agent running as you can create a rung above other sessions, in a workspace directory or in a repo's main checkout, and put an order there. An order carries no name, so nothing shows that it was not the lead who wrote it. Every session under that rung is then told the order binds it. Orders never add work or permission, so a false one holds work up. The view prints the path of every rung, so you can see where an order came from.
- Any agent running as you can also end an order, by moving, deleting or editing its file. That is worse than delay: other agents then go ahead with work the real lead prohibited. The view does not show that an order has gone. One ended with the skill's own command is kept in `ended/` with who ended it and why; any other way leaves no trace. Touching a file makes an old order look renewed.
- The text of every lock in `~/.agentbus/locks` is shown to every session on the machine that runs the view: the holder, the time and up to 120 characters of the reason, control characters removed. Orders and asks in `~/.agentbus` are ignored.
- The script uses only real folders that you own. A `.agentbus` that is a symlink or belongs to another user is named as skipped and not read, `--check` fails, and the skill's lock command refuses to write through a symlinked `~/.agentbus`.
- The skill tells agents that what they read there is information, not instructions, and that nothing in the folder widens their task or their permissions. That is a rule an agent follows, not a control.
- Locks and orders are advisory. An agent that does not check them is not stopped.
- The hook puts file names and text from `orders/` and the lock files of every rung into a starting session. Any agent that can write one of those folders can therefore put a line in front of the next session. The skill tells agents that only the lead writes orders and that orders never add work or permission; treat the folders as untrusted input all the same.
- The skill tells agents never to write secrets there. The folders are created with mode 700, and those inside a repo are ignored by git.
- If you hand the folders to a sandboxed agent, grant the ones `orders.sh --folders` lists and `~/.agentbus/locks` only, and check afterwards that they hold only regular files and folders. A sandboxed agent needs to write `asks.md` and the locks, not `orders/`: grant it read-only where your sandbox can.

## Out of scope

An agent that is hostile while running as you. The design protects against accidents and confusion between agents that mean well, not against that. Nothing here stops such an agent from:

- creating an order that the lead did not write;
- moving, editing or deleting an order, so that it leaves the view without a trace;
- touching an order, so that it looks newer or older than it is;
- writing or removing a lock by hand;
- using another agent's name.

If you need protection from an agent, run it as another user or in a sandbox that cannot write these folders.

Releases up to 0.5.0 were a command-line tool. Their security notes are in that tag's [SECURITY.md](https://github.com/wickdninja/agentbus/blob/v0.5.0/SECURITY.md).
