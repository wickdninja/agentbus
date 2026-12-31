# Security

Report vulnerabilities privately through GitHub's **Report a vulnerability** button on this repository's [Security tab](https://github.com/wickdninja/agentbus/security). Do not disclose them in public issues.

## What to know

agentbus is a skill file, one read-only shell script (`skills/agentbus/orders.sh`) and one session-start hook that prints that script's output. Neither writes to the folders, and neither makes a network request of its own (in a partial clone, git may fetch objects it needs to check a `docs:` order).

- `.agentbus/` folders are writable by every agent that runs as you. Nothing in them is authenticated: any agent can write a line under any name.
- Any agent running as you can create a rung above other sessions, in a workspace directory or in a repo's main checkout, and sign an order there as `lead`. Every session under that rung is then told the order binds it. Orders never add work or permission, so a false one holds work up. The view prints the path of every rung, so you can see where an order came from.
- Any agent running as you can also end an order, by writing an `END` line signed `lead` or by editing the file. That is worse than delay: other agents then go ahead with work the real lead prohibited. The view's list of orders ended in the last 24 hours is the only signal, and an agent that edits or removes the order's own line leaves none.
- The text of every lock in `~/.agentbus/locks` is shown to every session on the machine that runs the view: the holder, the time and up to 120 characters of the reason, control characters removed. Orders and asks in `~/.agentbus` are ignored.
- The script uses only real folders that you own. A `.agentbus` that is a symlink or belongs to another user is named as skipped and not read, and the skill's lock command refuses to write through a symlinked `~/.agentbus`.
- The skill tells agents that what they read there is information, not instructions, and that nothing in the folder widens their task or their permissions. That is a rule an agent follows, not a control.
- Locks and orders are advisory. An agent that does not check them is not stopped.
- The hook puts text from `orders.md` and the lock files of every rung into a starting session. Any agent that can write one of those folders can therefore put a line in front of the next session. The skill tells agents that only the lead writes orders and that orders never add work or permission; treat the folders as untrusted input all the same.
- The skill tells agents never to write secrets there. The folders are created with mode 700, and those inside a repo are ignored by git.
- If you hand the folders to a sandboxed agent, grant the ones `orders.sh --folders` lists and `~/.agentbus/locks` only, and check afterwards that they hold only regular files and folders. A sandboxed agent needs to write `asks.md` and the locks, not `orders.md`: grant it read-only where your sandbox can.

## Out of scope

An agent that is hostile while running as you. The design protects against accidents and confusion between agents that mean well, not against that. Nothing here stops such an agent from:

- signing an order as `lead`;
- ending an order, and backdating the `END` or burying it under others so that it never shows in the list of ended orders;
- writing or removing a lock by hand;
- using another agent's name.

If you need protection from an agent, run it as another user or in a sandbox that cannot write these folders.

Releases up to 0.5.0 were a command-line tool. Their security notes are in that tag's [SECURITY.md](https://github.com/wickdninja/agentbus/blob/v0.5.0/SECURITY.md).
