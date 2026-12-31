# Contributing

The product is one file, [`skills/agentbus/SKILL.md`](skills/agentbus/SKILL.md). Keep it short enough to read in one pass (the test caps it at 160 lines, and the script beside it at 250).

The script never decides that an order is over. A change that makes it read an end into an order, or skip a file in `orders/`, goes against the design.

```bash
bash tests/test_skill.sh
```

The test pulls every code block out of the skill and runs it in a scratch home holding a workspace, two repos and their worktrees (your real home directory is not touched), so a change to a command is a change to the test. It needs bash 3.2+, git 2.31+ (the script itself runs no git) and python3, and ends with `All skill tests passed`.

A new job for the skill needs evidence that agents use it. Open an issue with the transcript or the numbers first.
