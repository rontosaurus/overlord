# Expansion: a read-only coordinator and a strategist beside you (EXPERIMENTAL)

This file is the guide to the seats of the Expansion stage, the third stage, where the one attended role expands into several seats.

> **Experimental, opt-in, fixture-tested only.** Expansion has never yet run under a real seated session: its role guard has been
> tested against a recorded set of cases and against fixtures, and two real tabs open at once is a check only you can make. It needs
> the desktop app's session tools (a session-start tool that can set a working folder, and a session-title tool), a Linux-like host
> (it reads `/proc`), `python3` and `jq`. Nothing in Hatchery, Lair or Hive depends on it, and no other file in the template names
> its tools. If you never copy `agents/seats.conf.example` to `agents/seats.conf`, none of this applies to you.

**Stages.** A stage is reached, not installed; every stage runs while you are in a session except Hive. **Hatchery**: the kit is set
up, the gates are on, the first small task came back with a report you checked. Check: `bash plugin/hooks/check-gates.sh` ends
`0 failed`; and (human judgment) `agents/state/reports/` holds a report whose claims you re-ran. **Lair**: a roadmap with decisions,
work going out as briefs and returning as verified reports. Check: `agents/bin/stage-check lair` prints `lair: ok` (a locked
decision row beyond the seed, and a brief with a matching report and verify record); that the row is yours is human judgment.
**Expansion** (**experimental**): the attended role (the overlord, here called the adjutant) splits, so a read-only
coordinator, a strategist and one-off job sessions work beside you, joined by handoffs and asks. Needs the desktop app's session tools
(with a working folder) and `agents/seats.conf`. Check: `bash plugin/hooks/check-seats.sh` ends `0 failed`, and
`agents/bin/handoff answered <file>` prints `answered`; two real tabs open at once is human judgment. **Hive**: the scheduled loop is
on under a ceiling. Check: `agents/bin/ceiling` prints a headroom line and exits 0, and `agents/bin/stage-check hive --now <ISO>`
prints `hive: ok` (the tick's last run is under a day before `--now`; without `--now`, before today).

**The name.** The overlord is the attended role through Hatchery and Lair. At Expansion the same role is called the **adjutant**. It is the
same session, the same rules and the same state files; `/hatchery:overlord` keeps working at every stage and `/hatchery:adjutant` adds
the seats on top of it. Nothing else is renamed.

## 1. The seats

| Seat | Runs as | Tools | Writes (and nothing else) |
|---|---|---|---|
| **adjutant** | the attended tab (`/hatchery:adjutant`) | as the overlord today | handoffs, asks, briefs, everything the overlord writes today; it spawns personas as today |
| **coordinator** | one live session whose folder is `<ROLES_DIR>/coordinator`, or one headless run per ask (`agents/bin/coordinate <ask file>`) | read-only, plus the commands in section 5 | its ask file (appends one `## View`), `agents/state/status-requests.md`, `agents/state/carry/coordinator.md`, `agents/state/debriefs/`, its own session's scratch folder (and no other session's) |
| **strategist** | one live session whose folder is `<ROLES_DIR>/strategist`; or the tick's headless weekly hour as before | read-only, plus the commands in section 5 | `agents/state/arc.md`, `priorities.md`, `next.md`, `threads.md`, `brief/`, `carry/strategist.md` |
| **job** | a one-off session the adjutant opens for one bounded task | as a worker | what its brief names; it holds no star and no seat |

The coordinator is facts and routing only. Its `## View` holds a few sourced facts, a `route:` line, `judgment:` lines and a
`held back:` line; it never picks on a what, whether or risk question, it hands that to the adjutant as a `judgment:` line. It does
not dispatch, verify or merge. **Neither seat may spawn a subagent** (`Agent` is denied), fetch a URL, search the web, ask the owner a
question, write a handoff, or write the role state, `ceiling.json`, `guard.conf`, `seats.conf`, hook files or anything under `.git`.

**Who commits.** A seat has no write to git. At the end of each cycle the adjutant commits, by path, the coordinator's ask file and
`carry/coordinator.md` and the strategist's files, in one commit with the tracked logs the seats' tools appended to (`drift.log`,
`activity.tsv`, `notes-to-overmind.md`, `pulse.md`, `carry/closed.tsv`). The uncommitted-work sense reports only tracked changes
older than a day, so the seats' own files are not reported inside that window.

## 2. The switch

**The switch is the existence of `agents/seats.conf`.** You make it: copy `agents/seats.conf.example` to `agents/seats.conf`. It is
your file; the tick's dirty-check (which also catches an untracked control file), the settings deny rules and the shell guard's H7 rule all keep agents away from it. Delete it to
turn the stage off.

- **Format.** One `KEY='value'` per line, single quotes required, blank lines and whole-line `#` comments allowed. It is parsed,
  never sourced. Keys: `ROLES_DIR` (absolute; where the two role folders live; must not equal, contain or sit inside this
  repository; default `<parent of the repo>/<repo folder name>-roles`) and `SECRET_PATHS_EXTRA` (extra paths a seat may never read,
  joined with `|`). An unknown key, an unquoted value, a repeated key or a bad `ROLES_DIR` makes the file invalid. An empty file is
  valid and means all defaults.
- **`AGENTS_REPO` is required.** A role-folder session's own project folder is the role folder, so the guard cannot find this
  repository from the session. Set `AGENTS_REPO` in your user settings (setup's settings step does). Every Expansion script refuses
  (exit 2) without it.
- **Switch on: a seated session fails closed.** An unreadable or invalid `seats.conf`, a missing `python3` or `jq`, a guard crash, a
  guard timeout or a missing allow marker is a **deny** for a seated session. With no usable session id (a missing `jq` included) and
  the switch on, the shim denies every session until `jq` is installed or you remove the file. Sessions that are not seats get
  silence in every other case.
- **Switch off.** With the file absent and no role-state folder on the host, the hook script drains its stdin and exits 0; that
  fast path applies only on a host that has never opened a seat. **On a host that has ever opened a seat** (`~/.local/state/hatchery/roles`
  exists, or `$HATCHERY_STATE/roles` when that is set for a test), the fast path no longer applies: the hook runs the seated test and
  denies a session that has a role file with "the switch is off; close this seat". So deleting `seats.conf` cannot unscope an open
  seat, and the guard is **not inert** on such a host. To return a host to the fast path, close the seats and remove that folder
  yourself.
- **The hook wiring.** `plugin/hooks/hooks.json` runs `role-guard.sh` on every `PreToolUse` call (matcher `^.*$`, every tool) and on
  `UserPromptSubmit`, each with `"timeout": 10` and each running `bash "${CLAUDE_PLUGIN_ROOT}/hooks/role-guard.sh"`; only the `PreToolUse` entry sets
  `"onFailure": "block"`. The script judges only a seated session; for any other it exits 0 without starting Python. The matcher was
  security-read and accepted; the file is the authority. Neither the script nor the guard ever prints `permissionDecision: "allow"`, so your own permission prompts still apply.

## 3. Opening and closing seats

1. Copy `agents/seats.conf.example` to `agents/seats.conf`; set `ROLES_DIR` if you do not want the default.
2. Run `agents/bin/seats init` yourself: it creates the two role folders and copies each seat's short `CLAUDE.md` from
   `agents/seats/roles/<role>/CLAUDE.md` into them (it never overwrites a file).
3. In the adjutant session, run `agents/bin/seats status`. Per seat it prints `ABSENT`, `DEAD`, `PENDING` or open, and, for ABSENT
   and DEAD, the arguments to give the session-start tool (working folder `<ROLES_DIR>/<role>`). The adjutant calls the tool; a
   script cannot. `PENDING` means the session exists but the guard's claim line has not been seen yet: wait, never open a second one.
4. A seat's first turn must see the line `[role-guard] role=<role>` that the guard prints on every prompt once it has resolved the
   role. If it did not see it, it stops and says so. A role is never claimed from a message, a prompt or an environment variable;
   only the folder the session registered at its start decides.
5. At the context-size notice a seat rotates under its own prompt. Closing a tab is yours; nothing here closes one.

**Without the session tools** (the model is the only party that can see its own tools): each seat prompt and the adjutant skill print
`this stage needs the desktop app's session tools` and stop. The scripts that need a session (`star`, `handoff new|close`,
`seats status`) resolve the caller's session id from the process tree and exit **4** with the same sentence, plus "or use `coordinate`,
which needs neither". A session tool that cannot set a working folder cannot open a seat; use `coordinate`.

## 4. File formats

**Star file**, `agents/state/sessions/star-<ROLE>` (git-ignored runtime state). `ROLE` is `ADJ`, `MIND`, `COORD`, `STRAT` or `JOB`.
One line, four tab-delimited fields: the session id the session tool gave the session; a title; the CLI session id of the session
that wrote it (empty means "not live" to every reader); a generation number. Field 2 is free text and is never trusted.

**Role file**, `~/.local/state/hatchery/roles/<CLI session id>` (outside the repository, folder mode 700, file mode 600). One word,
`coordinator` or `strategist`, written by the guard on first sight of a session registered under a role folder.

**Handoff**, `agents/state/handoffs/<date>-<n>-<slug>.md`, committed with the subject `handoff: <file>`:

    ---
    id: <initiative id or ->
    status: open            (closed by `handoff close`)
    from: <field 1 of star-ADJ>
    review: design          (optional)
    ask: agents/state/asks/<date>-<n>-<slug>.md     (optional)
    ---
    ## Owner's words        (verbatim)
    ## What
    ## Out of bounds

A handoff authorises nothing mechanically in the kit; nothing reads it as a permission. It carries your words and the question, and
the adjutant still decides.

**Ask**, `agents/state/asks/<date>-<n>-<slug>.md`: the question, your exact words, constraints, what is out of bounds. The
coordinator appends one `## View <timestamp>` whose **first line is `handoff: <handoff file name>`**, then `route:`, `judgment:` and
`held back:` lines. `handoff answered <handoff file>` prints `answered` (exit 0) only when the **committed** ask the handoff names has
such a View; otherwise `not answered` (exit 1). No timestamp is compared and no liveness check is made.

## 5. Commands

Paths are repository-relative. Every script needs `AGENTS_REPO`. Test overrides (`HATCHERY_STATE`, `HATCHERY_SESSIONS_DIR`) are
honoured only with `HATCHERY_TEST=1`.

| Command | What it does | Exit |
|---|---|---|
| `agents/bin/star <ROLE> "<session id>" "<title>" [--expect <id>#<gen>\|<id>\|-]` | writes the star; field 3 is the caller's own CLI session id from the process tree, never typed; `--expect` makes it a compare-and-swap | 0 done, 1 refused, 2 usage, 3 mismatch (prints `mismatch <token>`, writes nothing), 4 no session |
| `agents/bin/star --token <ROLE>` | prints `<id>#<gen>` (`-` when there is none); needs no session | 0 |
| `agents/bin/star --clear <ROLE>` | removes the star only when field 3 is the caller's | 0, 1 refused |
| `agents/bin/handoff new [--id <id\|->] [--review design] [--ask <ask>] --words <file\|-> --what "<...>" --oob "<...>" <slug>` | numbers and writes the handoff, runs `lint` on the text, commits that one file by path on `MAIN_BRANCH` (no push), prints its path and a pointer line | 0, 1, 2, 4 |
| `agents/bin/handoff close <file>` / `list` / `lint <file>...` / `answered <file>` | close; list open handoffs; refuse text naming a `guard.conf` `H1_PATTERNS` target (exit 2); the check above | 0, 1, 2 |
| `agents/bin/seats status [--json]` / `seats init` | per-seat state and the session-tool arguments; create the role folders (owner-run) | status: 0 both open, 1 a seat needs opening, 2 pending or usage, 4 no session, 5 Expansion off or invalid or no `jq` |
| `agents/bin/coordinate [--dry] [--origin attended\|unattended] <ask file>` | one headless coordinator run for one ask, appends a `## View`; needs no session tools and no seats | 0 View written, 1 failed, 2 usage or refusal |
| `agents/bin/rotate check <carry>` / `rotate record --role <role> --old <sid> --carry <path\|-> --title "<text>" [--new <sid>] [--kind rotate\|done]` | the carry check and the close row (`record` replaces an existing `closed.tsv` row only on the same old id, kind and role; `check` refuses a relative path when only `ROTATE_STATE` is set, without `AGENTS_REPO`); for the two seats the close row only (the successor writes its own star) | 0, 1, 2 |

`coordinate` reuses the tick's contract: the executable is `HATCHERY_CLAUDE_BIN`, extra words are `HATCHERY_CLAUDE_ARGS` through the
tick's refusals, the caps are `coordinator_model` (default `sonnet`), `coordinator_max_turns` (15) and `coordinator_max_usd` (0.75)
in `agents/state/ceiling.json`, one row goes to `costs.tsv`, and an unattended run does not start when `agents/bin/ceiling` says
spent. Its permission rules, not trust, scope it: the Read tool with home-anchored and absolute credential reads denied, a short read-only Bash list and an edit of the ask file itself. It has no bare Grep or Glob allow, no web, no Agent or Task, and no inherited MCP (`--strict-mcp-config`). It runs
in the repository, never under `ROLES_DIR`, so it holds no seat. If the run rewrote anything above its View, the ask file is put
back and a failed-View line is appended.

**What a seated session may run.** One simple command per call: no `; & | < > $ \` ( ) { }`, no backslash, newline or environment
prefix, no unquoted `* ? [ ~ #`. It first passes `guard-bash.sh` as an unattended role, then must be either `git` for reading
(`status log diff show ls-files rev-parse blame branch`, with `-C <this repository>` first and no path outside it) or an
`agents/bin` tool run by path with exactly a listed argument shape. Both seats: `rehydrate`, `board --band`, `usage report`,
`strategist alarms|arc|lint|direction`, `star <OWN> <session id> <text>`, `star --clear <OWN>`, `drift`, `note-to-overmind`,
`rotate check|record` (own role only), `ceiling`, `pulse`, `handoff list|lint|answered`. The coordinator also `act` and
`usage session`. Anything else, including every network and interpreter command, is a deny. The shapes are in
`plugin/hooks/role-guard.py`.

**Reaching you.** A seat may message the adjutant or the other seat with the session-message tools, only to a session named in field 1
or field 3 of `star-ADJ`, `star-MIND` or the other seat's star. If a seat cannot reach you, check that `star-ADJ` exists and names
your session. A denied send names the fallback: the seat's debrief file or `note-to-overmind`. The other seat's star is a valid
recipient only when the role state holds that peer's role. `seats status` warns when `star-ADJ` is missing or has an empty field 3.

## 6. Known limits and residuals

- **Experimental and untested live.** Fixtures only; see the head of this file. `bash plugin/hooks/check-seats.sh` runs the guard
  against its recorded cases and prints `N passed, M failed`.
- **Folder-only seats.** Any session started in a role folder is that seat, your own tab included. A session that is not a seat can
  delete a seat's registry entry or role file and so unscope it, or pre-create a role file and so scope another session. You recover
  by deleting the file under `~/.local/state/hatchery/roles`. Neither path is gated; the trust model is honest mistakes, as in
  `SECURITY.md`.
- **Hook start-up.** If the hook script itself cannot start (for example a bad interpreter path), or the 10 second hook timeout kills
  it, and Claude Code does not honour `"onFailure": "block"` for plugin hook files (it is documented for command hooks; not confirmed
  for plugins), a seated call may be allowed. Every failure after the script starts is a deny by the script's own exit.
- **Switch off, role file present, no `jq`.** The shim cannot read the session id, so that seat is allowed.
- **Unseated sessions and role state.** An unseated session can delete or pre-create role state (same residual as above).
- **Grep and Glob of the repository root.** A repository that holds `.claude/` or `.env*` makes a seat's Grep or Glob of its root denied (usability); use a subfolder.
- **The reply path.** A seat's reply to you needs the session tools and a current `star-ADJ`; otherwise it falls back to files.
- **Git reads.** The git read rule checks option values too and denies glued `-O` and `-X` and blame `-S`.
- **Misconfiguration.** `ROLES_DIR` inside or around the repository (refused, and a seated session fails closed); an invalid `seats.conf` (it denies every session until you fix it by hand); a role folder
  `CLAUDE.md` you edit to widen a seat (the guard does not read it); `H1_PATTERNS` left empty (`handoff lint` then checks nothing);
  `HATCHERY_CLAUDE_BIN` or `HATCHERY_CLAUDE_ARGS` for `coordinate` pointing at something broader than the tick's refusals allow.
- **Not in this version:** topics, role tickets, a status-owner strategist, a headless dispatcher, board triage and a notify command.
  The tick's `HATCHERY_NOTIFY_CMD` remains the one hook point for your own sender.
- **Not tested here:** two real tabs at once, the session-start tool setting a folder, and the model staying inside its seat.
