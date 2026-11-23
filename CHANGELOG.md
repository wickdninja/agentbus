# Changelog

## 0.5.0 - 2026-11-30

Which of the [six versioned things](docs/explanation/versions.md) change: the tool is 0.5.0 (the claims listing changes, `who` and `brief` list only agents that acted, and `demo`, `completion` and the `log` command are gone); the copy in each bus folder is replaced by `agentbus upgrade` (or `update`); the schema is still 1, so there is no migration; the skill changes (a holder in another worktree only warns, `claim area:NAME` locks a simulator or device, and the last link points at the protocol); the hooks change (the Stop hook is removed, and the prompt note counts only messages sent to the agent's own name); plugin users update the plugin; the protocol is new in this release, at 1.0 (`"protocol": "1.0"` in `schema --json`), the first release to carry it.

### Added

- [`docs/protocol.md`](docs/protocol.md): protocol 1.0, the rules agentbus 0.5.0 follows, with an id on every requirement, a core and optional profiles, and the known gaps. `agentbus schema --json` (and `--index`) carries `"protocol": "1.0"` beside `"contract"`; `--version` is unchanged.

### Changed (learning cycle 0, [#86](https://github.com/wickdninja/agentbus/issues/86))

- Hooks (issue #86): the prompt note counts only messages sent to the agent's own name, and speaks only when one of them is new since it was last said. After a compact or a resume, SessionStart says one line (the name and that count) instead of the whole orientation. There is no Stop hook: `setup claude` writes four hooks and `setup codex` three, and rerunning setup removes an old Stop entry, which does nothing meanwhile. A main session (and Codex) is no longer told that a file it edits has no claim.
- A Claude Code subagent is itself in the hooks: it is known by the `--as` name its own commands used, so it is not warned about its own claims (or its parent's), and it is never told to act under its parent's name. [Contract, section 12](docs/design/claude-hook-contract.md).
- `brief` lists the rulings that still stand (decisions, and posts on topic `ruling`; a later one on the same subject or replying to it replaces it), and lists agents holding a live claim first, so a lane needs `brief` alone instead of `read --topic ruling --limit 50` and `claims`.
- `claims` (and `status`) list live claims only; expired rows are never shown. `brief` still names expired claims of holders on the roster.
- A text-mode error starts `agentbus: error:` or `agentbus: refused:`, and one that wraps ends with the same word, the code and the exit status (`agentbus: error (CODE, exit N)` or `agentbus: refused (CODE, exit N)`), so `| head` and `| tail` both show it. `--json` errors are unchanged.
- `post --kind` with a word that is not a kind posts a note with an `unknown_kind` warning naming the kinds; `send` is `post`; `--to all` and `--to everyone` broadcast. A name not on the roster still gets its message.
- A path claim held by an agent in another git worktree warns (`held_in_other_checkout`) and names the holder instead of refusing; the same resource stays the holder's (`recorded: false`). In the same checkout, and for scheme names such as `area:ios-sim`, a claim is refused as before.
- The PreToolUse hook's held-file warning follows the same worktree rule: for a path held by an agent that joined in another git checkout it says so and to post what you are touching, as `claim` does, instead of telling the agent to wait for the holder (a scheme name, and a holder in the same checkout, get the held warning as before). `join` refuses the names `all` and `everyone` (any case), since a post to them broadcasts.
- The skill teaches `claim area:NAME --ttl-min N` to lock a simulator, build slot, device or database.

### Removed (learning cycle 1, [#89](https://github.com/wickdninja/agentbus/issues/89))

- `agentbus demo` and `agentbus completion` are gone: no help line, no schema entry, and running either gets the ordinary unknown-command error. To see two agents hand off work on a temporary bus, run `examples/two-agent-handoff.sh` (README).
- `log` is no longer a command. Any `agentbus log ...` exits 2 (`bad_input`) with `agentbus: error: log is not a command; rulings: agentbus brief; messages by topic: agentbus read --topic T`. The log table still gets its rows (join, leave, claim, release, goal, `claim_refused`, `claim_taken`), and `scripts/wave_review.py` and the usage collector read it from the bus file. Protocol 1.0 ships without P-LOG-2 (`log add`) and without `log` in its operations table.

### Changed (learning cycle 1, [#89](https://github.com/wickdninja/agentbus/issues/89))

- `who` and `brief` list only the agents that acted (posted, claimed, read with `inbox` or set a fact) and count the rest of the roster in one line, so names a hook joined for a session that never used the bus no longer bury the agents that did. Under `--json`, `who` has `inactive` beside `items`, and `brief` has `agents.inactive`. Protocol: P-ID-11.

### Fixed

- `claims` showed a claim as `held` in the second it expired, while `claim` already let another agent take it and `brief` listed it as expired. A claim is now expired from `expires_at <= now` everywhere.
- The docs said a crashed holder drops off the roster and the next claim releases its claims. It stays on the roster (only `leave` or the SessionEnd hook removes a name), so its claims hold until they expire or are taken with `claim --from`.
- `who`, `brief`, `ctx get`, `ctx history`, `status` and `watch` read every fact value whole to reach its setter, so one planted 100 MB fact slowed every one of them. They now skip fact rows over 64 KB, read from the row header; `ctx set` and `goal` never write one. Protocol: P-FACT-10.
- `brief` decides which rulings still stand from the newest 500. An older one that still stood was not shown, and `omitted.rulings` said nothing was left out. `brief` now counts those older rulings (`omitted.rulings_unchecked`) and prints the `read` command that reaches them.

## 0.4.0 - 2026-11-19

Which of the [five versioned things](docs/explanation/versions.md) change: the tool is 0.4.0; the copy in each bus folder is replaced by `agentbus upgrade` (or `update`); the schema is still 1, so there is no migration; the skill changes (the todo and dropped kinds, and shorter); the hooks keep their commands but say new things (SessionStart counts open todos, the Stop hook ignores a `done` that is a reply), and `agentbus update` refreshes what setup installed; plugin users update the plugin.

For agents, what changes:

- Record work before you start it: `post "WHAT" --kind todo`. It stays open until a `done` or `dropped` replies to it with `--reply-to ID`. `brief` lists every open todo; SessionStart says how many are open.
- An answer closes only the question it replies to. An answer to a clarifying question no longer closes the question above it (#63).
- Record your own jobs. At start, post each job you own as its own todo; close each with a linked `done`; before you stop with work left, every unfinished job must be an open todo, never a line inside a `done`. You may finish a todo whose owner left. A live trial found fresh agents finished one of three jobs and never recorded the other two; `brief` can only list todos.
- `brief`'s `next:` points at a todo you may take (`read --id ID`, and a line saying how to close it) instead of `claim PATH`: your own first, else the oldest whose owner joined and then left (the log shows it leaving at or after the todo was posted), never one whose owner is still here or never joined (a todo sent `--to` a name that has not joined waits for it). A row cut short says so and names the command that reads it whole. `--limit 0` shows each section's total instead of "none" and still points `next:` at the todo or the question waiting for you. The commands `brief` and a claim refusal print also parse for a name, fact key or path that starts with `-`, and a cut fact's marker names the real key. The skill's decision line is `post "WHAT" --kind decision --topic decision`, which `read --topic decision` returns.

### Added

- Message kinds `todo` and `dropped`. A `todo` is open until a `done` or `dropped` replies to it directly; any name may close one, and the closing row records who. Nothing else closes it: not a reply of another kind, not a reply to a reply, not reading, leaving or a claim expiring. `dropped` needs `--reply-to`. Closing an already closed todo is allowed and closes nothing further. `post --json` reports `closed` (the todo's id, or null) for a `done` or `dropped` that replies to something.
- `brief` lists open todos (owner, age, when the owner was last seen, or that the owner is not on the roster), with no name filter, and one line for expired claims whose holder is still on the roster, with the plain `claim` command. `--json` has `todos` and `expired_claims`.
- SessionStart says how many todos are open when any are, or `run brief` when it could not count within the hook's time budget.

### Changed

- The Stop hook's claim reminder ignores a `done` that is a reply, so closing a todo does not silence it.
- Open questions use the direct-answer rule in `brief` (open questions and pending between others), and `watch` uses the same rule (#66). Its header counts the whole bus instead of the 200 messages it holds, adds `N open todos` when any are open, and `watch --json` has `open` with the counts. An alert is open until any message replies to it.
- A question is answered only by an `answer` that replies to it directly. A reply chained through a note (question, note, answer) no longer closes the question, so a thread that the old rule counted as closed can show as open again. That is deliberate: a false open costs a glance, a false close loses work.
- The Stop hook's text now reads "has not posted a handoff or a done that is not a reply", and a `handoff` that is a reply still counts.
- The skill is shorter to fit the new kinds: it no longer says "Writes need a joined name." (the `not_on_roster` error names `join`), "check the exit status first", "at the beginning of" each turn, or "set it" for the goal.

## 0.3.0 - 2026-11-06

Which of the [five versioned things](docs/explanation/versions.md) change: the tool is 0.3.0; the copy in each bus folder is replaced by `agentbus upgrade` (or `update`); the schema is still 1, so there is no migration; the skill is rewritten; the hooks change (`agentbus update` refreshes what setup installed; plugin users update the plugin).

For agents, what changes:

- A refused `claim` now says who holds the file, why and since when, and gives two ways on: in a shared checkout, leave it until the holder answers or releases it; on a separate branch, post what you are touching. It no longer offers `--as HOLDER leave`.
- `claim RESOURCE... --from HOLDER` takes the claims in the way when your user or a handoff gave you that agent's work. Use it only then.
- `join NAME` works, the same as `--as NAME join`. Later commands still need `--as NAME`.
- Run `brief` before `inbox`. `brief` now shows every fact to an agent that has read only mail sent before it joined.

### Added

- `claim` and `release` take several resources in one call, all or none (up to 100). If another agent holds any of them, nothing is claimed and the error names every blocked resource and its holder. `--json` keeps the claim object for one resource and returns `{"claims": [...], "claimed_count": N}` for several; the error gains `conflicts`. `release` refuses the lot, naming every resource you do not hold, unless `--if-held`.
- A claim conflict says when the holder was last seen. Once the holder has been silent for 30 minutes it says the holder may be gone and, if no answer comes, to ask your user; `takeover` in `--json` then holds the `claim --from` command.
- `claim RESOURCE... --from HOLDER` (repeatable) takes the claims in the way from the named holders, all or none, under your own name. A claim moves whole: a folder the holder claimed above the resource is named, never split. It refuses when someone not named is in the way, and when a named holder holds nothing in the way. A repeat renews your claims; if the holder took them back, it takes them again. Each holder gets a `claim_taken` log row and an alert (topic `claim`) saying who took what. Every refusal ends with the `--from` command (`claim_from` in `--json`), or says plainly when more than 100 agents are in the way.
- `agentbus --as NAME wait [--timeout SECONDS]` blocks until you have an unread message, then prints how many and the command that reads them. It marks nothing read. Exit 0 on messages, 124 (`wait_timeout`) when the timeout (600 s by default, at most 1800) ends first. Run it as a background command to be told when work arrives; it does not wake an idle session.
- The hook before an edit (Claude Code and Codex) also says how many messages wait for this session's name: those sent to it, plus broadcast decisions and alerts. It says so once for each message not already announced, so an agent deep in edits hears of a question without a new prompt. A subagent is not told: its parent hears it. More than 1000 of a kind is said as `1000+`.

### Changed

- A claim refusal says who holds the file, why and since when, then both branches (see above). `--json` errors, and each entry of `conflicts`, carry the holder's `claimed_at`.
- Every refused claim writes a `claim_refused` row to the log, with JSON detail `{"conflicts": [{resource, held, holder, claimed_at}]}`, so refusals can be counted. A busy bus never turns the refusal into another error.
- The hook note that another name holds a claim on a file comes once per file and holder per session, not on every edit of it, and again after a resume or compact. It gives the same two branches and, for work you were given, the `claim --from` command.
- The SessionStart note says to read with `brief` before `inbox` (was `status`).
- `brief` shows every fact to an agent that has read only mail sent before it joined, so a decision recorded before a handoff is no longer hidden behind it.
- The skill says to record what only you know at once with `ctx set`, and to take a holder's work with `claim --from` only when your user or a handoff gave it to you.
- `join NAME` joins as NAME and the success line says to keep using `--as NAME`. `--as bob join alice` is a usage error naming both names, and `join ''` is a bad name, never the name in `AGENTBUS_AGENT`.
- The goal reads `goal (alice, 2d ago): TEXT` in `join`, `brief`, `goal` and `status`, and the SessionStart note says how old the goal is once it is a day old. `--json` is unchanged.
- `--request-id` replays a write only for `post` and `join`, where the bus stores the token. On `leave`, `claim`, `release`, `ctx set` and `goal` it is accepted and ignored: the help, `schema`, the skill and the reference say what a repeat really does, and an error after one of them saved is `retryable: false`.
- Every open sets `PRAGMA synchronous=FULL`, so a write is synced before its command reports it.
- The wait for a busy bus is timed on the monotonic clock; a wall-clock change no longer ends it early or stretches it.
- The reference says what a second SQLite connection to the bus does to agentbus commands, and the skill says where a batch cut by `inbox | head` can be read again (`read --since ID`).

### Fixed

- The hooks' once-per-session memory is kept per bus and keeps file paths apart from its other entries, so a file named like one of them can no longer silence a note, and a payload with an empty session id no longer shares one memory file with every other such payload. A memory file or folder that cannot be used no longer silences SessionStart, the prompt note or a notice, and no longer stops SessionEnd from leaving.
- `log show` opens the bus read-only when run without a name, like `read`: it no longer rewrites stored claims or logs while it reads.
- `schema --json` marks the same arguments required on every Python. Below 3.12 it marked `goal TEXT`, `schema COMMAND`, `help COMMAND` and `update DIR` required, and 3.12 and later did not mark `ctx set VALUE` or `log add DETAIL`; both now follow the command's real rule.
- `watch` shows a span from a clock that ran backwards as `0s`, not `-1m`, and a field squeezed to zero columns is empty, not a one-column ellipsis.
- A path field `watch` cuts from the left is empty at zero columns, and in `--ascii` one or two columns hold one or two dots, not three: a narrow field no longer widens the row.
- `setup` can no longer be redirected by a folder swapped for a link while it runs: every write, backup and removal goes through a folder held open with `O_NOFOLLOW`, and a link that appears in the way is refused by name.
- `agentbus init` on the home folder no longer prints a `cd` and `join` step that fails: discovery never looks in the home folder, so it says to pick a project folder instead.
- `doctor` finds a second bus above worktrees made with `worktree.useRelativePaths`, and prints a path in its hints as `~/'my dir'`, never `'~/my dir'`.
- `setup --refresh` names the real step for a skill agentbus did not write: move it aside, then run setup.
- The hint after `release` with no resource carries `--up N` when you gave it.
- `examples/two-agent-handoff.sh` leaves `XDG_STATE_HOME` and `XDG_CACHE_HOME` alone, so on Linux the demo bus stays out of your bus list.
- The SessionStart text is shortened, not dropped, when the bus copy sits at a long path.
- The `watch` hints quote a fact key and show `NAME` for an agent name that is not a plain word.
- `join` by the session that already holds a hook-given name (it carries `AGENTBUS_AGENT`) succeeds; for any other caller the error says to skip `join` if a hook named you. The skill says to skip `join` when a hook gave you a name, and has a "Use when" line.
- The Codex steps say Codex shows a "Hooks need review" screen (or type `/hooks`).

## 0.2.0 - 2026-11-04

All five versioned things change (see [How versions fit together](docs/explanation/versions.md)): the tool is 0.2.0; the copy in each bus folder is replaced by `agentbus upgrade` (or `update`); the schema is now stamped 1, the v0.1.0 shape, so a v0.1.0 bus is adopted with no other change; the skill is rewritten; and the hooks are new.

From v0.1.0, which has no `update`: install once from the [README](README.md), then run `agentbus upgrade --all PARENT_DIR` for your bus folders. After that, `agentbus update` installs each release and upgrades the bus folders it knows.

### Added

- `agentbus init` makes the bus database, so the hooks work as soon as it returns. It refuses a folder that holds worktrees of a repo that already has a bus, and a folder inside a linked worktree, where discovery never looks (`bad_input`: one repo, one bus; `--second-bus` makes the bus anyway, except at a worktree's top folder). Re-running it on a folder with a bus leaves the database as it is.
- `agentbus update` installs the latest release wheel, checks it against the release's `SHA256SUMS`, upgrades your bus folders and refreshes the skill. `--check` only says whether a newer release exists. At a terminal, a command may tell you once a day that a release is out (never in CI, with `--json` or in an agent session; `AGENTBUS_NO_UPDATE_CHECK=1` turns it off). What it sends is in [SECURITY.md](SECURITY.md).
- The Claude Code plugin: `/plugin marketplace add wickdninja/agentbus`, then `/plugin install agentbus@agentbus`. Five hooks join the folder's bus when a session starts and say its name and how many messages wait, note a claim held by another agent before an edit, remind you at the end of a turn about claims still held, and leave when the session ends. They never create a bus, claim for you or block a turn. See [Use agentbus in Claude Code](docs/how-to/claude-code.md).
- `agentbus setup claude` and `agentbus setup codex` install the skill and hooks for Claude Code (five hooks), or the agentbus block in Codex's `AGENTS.md` and four Codex hooks (approve them with `/hooks` in Codex). `--dry-run` shows the plan, `--uninstall` removes only what setup added, `--refresh` brings it up to date. See [Set up your agents](docs/how-to/setup.md).
- `agentbus brief` is the first call after `join`: the goal, who is here and what each holds, open questions, your unread handoffs and alerts, facts changed since you last read your inbox, what waits between other agents, and a `next:` command. It only reads and never marks anything read. A realistic four-agent bus fits in under 1,600 characters. `--limit N` bounds each section.
- `agentbus demo`: a 30-second tour of two agents on a temporary bus. It never touches the bus of the folder you run it in and removes its directory when it ends.
- `agentbus doctor` checks the tool, this folder's bus, the bus folder's copy, the Claude Code skill, the Codex block and the hooks, an `AGENTBUS_DB` that names another bus, and a bus folder directly above this repo's worktrees that they do not use. It prints the fix for each problem, or what to look at when no command can fix it, and fixes nothing itself. See [Check your install](docs/how-to/doctor.md).
- `agentbus skill` prints the bundled skill; `agentbus skill --agents-md` prints the `AGENTS.md` block. `agentbus schema` prints every command's arguments, result shape, error codes and retry rule (`--json` for tools).
- `agentbus upgrade --all DIR` upgrades the copy and the database of every bus folder under DIR, one line per bus. A bus copy older than the tool shows a notice on stderr from `join`, `status` and `buses`, naming `agentbus upgrade DIR`.
- `watch` opens any row with `Enter`, filters with `/` and lists its keys with `?`. See [Watch your agents](docs/how-to/watch.md).
- `join`, `leave`, `post`, `claim`, `release`, `goal` and `ctx set` take `--request-id TOKEN`. A `post` or `join` repeated with the same token returns the first result (`duplicate: true`) and writes nothing. `release RESOURCE --if-held` succeeds, releasing nothing, when you do not hold the claim. `post` to a name that has not joined still delivers, with a warning that lists the roster.
- Every `--json` error carries `code`, `message`, `retryable`, `committed` and `next`, the command to recover (or `null`). A claim conflict gives the whole command to ask the holder.

### Changed (breaking)

- Agents run `agentbus` from `PATH`, and tell you to install it when it is not there and the folder has a bus. The skill and the `AGENTS.md` block no longer offer `.agentbus/bin/agentbus`; a repository can ship that file. Install the tool on any machine where agents join a bus. A dispatcher can still assign a sandboxed worker the copy by absolute path, with `AGENTBUS_DB`. From a clone, `init` says to install it first.
- Every `--json` result starts with `"contract": 1`. Listings (`who`, `inbox`, `read`, `claims`, `ctx get`, `ctx history`, `log show`, `buses`) return `{"contract": 1, "items": [...], "has_more": false, "next": null}`; before, a bare array. Scripts read `.items`; `--before NEXT` (and `--after NEXT` for `inbox --peek`) continues a listing.
- Exit codes are the same with and without `--json`: 0 ok, 1 the command ran and refused, 2 usage, 3 the bus is unavailable, 4 internal error.
- A write needs a name on the roster: `post`, `ctx set`, `goal` and `log add` under a name that has not joined fail with `not_on_roster`. Run `agentbus --as NAME join` first.
- `post --to X --to Y` is `bad_input`; before, the last `--to` won. `goal` is a reserved fact key (`ctx set goal ...` is `bad_input`; use `agentbus goal TEXT`). `join` accepts only `[A-Za-z0-9._-]` names of 1 to 40 characters. Names, topics, `ctx` keys and claim resources refuse control characters.
- In `watch`, `Esc` goes back and `q` quits only from the main view; before, `Esc` quit.
- The skill moved to `skills/agentbus/SKILL.md`; `skill/SKILL.md` stays as a link, so the v0.1.0 README line still works from a clone.
- GitHub Releases is the only release channel, and the README installs the release wheel. The name `agentbus` on PyPI is a different project: do not install it.

### Fixed

- Deleting claims no longer rewrites the freed pages. On SQLite as Debian and Ubuntu build it, releasing or leaving over 500 large claims wrote hundreds of megabytes with the bus held; agentbus now sets `secure_delete=FAST`.
- `AGENTBUS="python3 bin/agentbus" bash examples/two-agent-handoff.sh` works from a clone.

## 0.1.0 - 2026-11-01

Initial release: a workspace bus in any directory, shared by its repos and linked worktrees. Buses nest; --up selects an outer bus and buses lists the chain. AGENTBUS_DB assigns an explicit bus to sandboxed lanes.

Per-agent inboxes, shared facts and history, advisory expiring claims, an activity log, JSON output, a live watch view, a shared goal (`goal`, shown by join, status and watch), emoji in watch on a terminal (`AGENTBUS_NO_EMOJI=1` turns them off), and an agent coordination skill. Init installs a local copy; path claims are relative to the bus directory.

Supports macOS and Linux, Python 3.9+, and Git 2.31+. One file, standard library only.
