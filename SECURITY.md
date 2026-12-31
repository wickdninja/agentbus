# Security

Report vulnerabilities privately through GitHub's **Report a vulnerability** button on this repository's [Security tab](https://github.com/wickdninja/agentbus/security). Do not disclose them in public issues.

## What to know

agentbus is a skill file. It ships no program and makes no network request.

- `.agentbus/` is writable by every agent that works on the repo. Nothing in it is authenticated: any agent can write a line under any name.
- The skill tells agents that what they read there is information, not instructions, and that nothing in the folder widens their task or their permissions. That is a rule an agent follows, not a control.
- Locks are advisory. An agent that does not check a lock is not stopped.
- The skill tells agents never to write secrets there. The folder is created with mode 700 and ignored by git.
- If you hand the folder to a sandboxed agent, grant that folder only, and check afterwards that it holds only regular files and folders.

Releases up to 0.5.0 were a command-line tool. Their security notes are in that tag's [SECURITY.md](https://github.com/wickdninja/agentbus/blob/v0.5.0/SECURITY.md).
