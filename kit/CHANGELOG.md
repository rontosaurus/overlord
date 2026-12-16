# Changelog

What changed in each version of the kit, newest first. Versions only: the plugin's and the mod's own
version numbers are given where they changed. Paths are relative to this `kit/` folder.

## 1.2.0

The kit catches up with the framework it was cut from, adds four named stages, a few small portable tools and an **optional,
experimental** stage called Expansion. The plugin moves to 0.3.0 (a skill, a hook script, a guard, `hooks.json` entries, a persona
paragraph and gate changes). The overlord-board mod is unchanged (0.3.0). Nothing you have set up stops working: every new piece
is read-only, opt-in or off by default, and Expansion does nothing unless you create a file.

**Stages**

- `README.md` gains a **Stages** section: Hatchery, Lair, Expansion (experimental) and Hive, each with a check you can run, and each
  saying which half is your judgment. A stage is reached, not installed. **Lair** now means a roadmap with decisions and work going
  out as briefs and returning as verified reports; **Hive** is the scheduled loop. (Earlier wording called the first always-on thing
  "Lair".) The overlord is the attended role through Hatchery and Lair; at Expansion the same role is called the adjutant. No
  command is renamed.
- `SETUP.md` step 9 lists the ladder; `WALKTHROUGH.md` § Later names each stage's check; `ARCHITECTURE.md` gains an Expansion
  subsection, the role guard in the hook and gate tables, the new state files, and a rewritten section 11.
- `agents/bin/stage-check` runs the scripted half of each check (see New tools).

**Catch-up with the live framework**

- `rehydrate` prints a `NEXT` line (the bullets of `next.md`) and takes `--now <ISO>`: the 14-day `STALE` window becomes a git
  `--since` and `--until` from that value and the same value is passed on to `strategist alarms`, so a fixture can pin the clock.
  The kit's own safeguards (tables read by header name, `size_caps` kept inside the repo) are kept.
- `rotate` keeps its star file as one line of four tab-delimited fields (session id, title, the writer's CLI session id, a
  generation) and moves it by compare-and-swap under a lock: only while the star still names the session being closed. A star that
  names another session is left alone and the output says `NOT moved`. With no `flock` (macOS) it writes without the lock and says
  so. Persona names map to star codes (`overlord` and `adjutant` to `ADJ`, `overmind` to `MIND`, and so on). For the two Expansion roles
  only the close row is written.
  **What an upgrader sees:** the star file for the attended role is now `star-ADJ`, not `star-overlord`. Both are git-ignored runtime
  state. The first rotation after the upgrade finds no `star-ADJ` and writes one (generation 1); an old `star-overlord` is left in
  place and nothing in the kit reads it. So the first rotation starts a fresh `star-ADJ` rather than carrying the old one over. The
  close rows in `carry/closed.tsv` are unaffected. `rotate check` also resolves a relative carry path against `AGENTS_REPO`
  instead of the current folder, and refuses one when only `ROTATE_STATE` is set. `rotate record` replaces a `closed.tsv` row only on the same old id, kind and role.
- `context-watch.sh` picks the newest main-chain assistant line by parsing JSON over the last 400 lines that carry `usage`. The old
  pattern assumed a key order and missed transcript lines that put `message` first, so the notice could not fire on those.
  Three of the new gate cases pin it.
- `strategist`: a new `direction` subcommand (what open work serves each goal, which goals nothing serves, which rows have no goal;
  the weekly gains a Direction section), a new `lint --apply-check <brief>` (exit 1 if the weekly brief differs from its committed
  copy anywhere outside `## Decided`), and the `SPEC STALE` git window now follows `--now`. `prompts/strategist.md` documents all
  three and says daily and weekly never go to a live session.
- `usage` labels a session whose first user turn contains the job-brief sentence as `job`.
- `archive-state --now` accepts a full ISO value (the first 10 characters count), so one clock value can drive every tool.
  `board --now` is unchanged; one test now pins it.
- `prompts/rotation.md`: a close-out sequence (`usage session`, commit, record the close and move the star in one command, retitle
  or clear), the `clear_session` option where that tool exists, and one paragraph per Expansion role marked "Expansion stage only".
  `prompts/debrief.md`: the file name uses the first 8 characters of the CLI session id. The `design-review` persona gains a
  model-fallback paragraph (rerun on the next model down, log `drift model-fallback`, say which model ran; it is not a waiver).

**New tools** (`template/agents/bin/`; each has a test)

- `pulse`: ranks recurring patterns in the drift log, the notes, the debriefs and the reports into `state/pulse.md`; the input of
  the review. `--now`, `--days`, `--threshold`. Its only write is that file.
- `ceiling`: the unattended ceiling as a readout (today's unattended spend and turns against `daily_usd` and `daily_turns`). Exit 0
  with headroom, exit 1 when spent **or on any error**. `--json`, `--now`.
- `stage-check [hatchery|lair|expansion|hive] [--now <ISO>]`: prints a headline per stage (`<stage>: ok` and exit 0, `<stage>: missing
  <what>` and exit 1, or `<stage>: your judgment (<why>)` and exit 3 when a scripted check could not run here), one line per check,
  and a `read:` line naming its files. It never counts a human check as a pass.
- `senses.d/uncommitted-work.sh`: a finding for each repo (this one, plus `SENSE_REPOS` in `estate.env`) whose tracked files have
  differed from HEAD for more than a day; `prompts/tick.md` and `ROUTING.md` treat an uncommitted worker edit as a finding.
- New keys: `MAIN_BRANCH` and `SENSE_REPOS` in `estate.env.example`; `coordinator_model`, `coordinator_max_turns` and
  `coordinator_max_usd` in `ceiling.json` (read only by the Expansion stage's headless `coordinate`).

**Gates**

- `agents/seats.conf` is protected like the other control files: the tick refuses to run while it differs from the last commit (the dirty-check also catches an untracked control file, which is visible to a Hatchery user whose tick now stops for one),
  `dropin/hatchery-settings.json` gains Edit and Write deny rules for it (rerun the settings merge to receive them), and H7 in
  `guard-bash.sh` names it. Nine new gate cases; `check-gates.sh` ends `350 passed, 0 failed`, up from 338.
- The settings drop-in is the only way those deny rules reach an existing install: after unpacking this version, run the merge again
  (setup's step 5 shows it as a dry run first).

**Expansion (experimental, opt-in)**

- New optional stage; **fixture-tested only, never yet run under a real seated session.** Needs the desktop app's session tools, a
  Linux-like host (`/proc`), `python3` and `jq`. Off unless `agents/seats.conf` exists. `template/agents/SEATS.md` is the whole
  description: the seats, what each may write, the file formats, the switch, the commands and the named residuals.
- Scripts: `star`, `handoff` (`new`, `close`, `list`, `lint`, `answered`), `seats` (`status`, `init`) and the headless `coordinate`
  (one coordinator run per ask file; needs no session tools). Library files `lib/role.sh` and `lib/handoff.py`; role folder files
  under `template/agents/seats/roles/`; prompts `adjutant.md`, `coordinator.md`, `job.md`, `session-title.md` and a live-session
  section in `strategist.md`; `seats.conf.example`.
- Plugin: the `adjutant` skill (`/hatchery:adjutant`); `hooks/role-guard.sh` and `hooks/role-guard.py`; two `hooks.json` entries
  for the guard (every tool on `PreToolUse`, matcher `^.*$`, and `UserPromptSubmit`, each with `"timeout": 10`; the `PreToolUse` entry also
  sets `"onFailure": "block"`); `hooks/check-seats.sh` with `hooks/role-cases.jsonl`. Both entries run `bash "${CLAUDE_PLUGIN_ROOT}/hooks/role-guard.sh"`; `onFailure: block` is on `PreToolUse` only. With no `seats.conf` and
  no role-state folder the hook drains its input and exits 0; on a machine that has ever opened a seat it does not, so it is not inert there. The matcher was security-read and accepted.
- Expansion scope and replies: a coordinator's scratch scope is its own session's scratch folder only; the git read rule checks option values and denies glued `-O`/`-X` and blame `-S`; a peer seat's star is a valid recipient only when the role state holds that peer's role; a denied send names the fallback (the debrief file or `note-to-overmind`); `seats status` warns when `star-ADJ` is missing or has an empty third field.
- The headless `coordinate` run has no bare Grep or Glob allow, no web, no Agent or Task and no inherited MCP (`--strict-mcp-config`), and denies home-anchored and absolute credential reads.
- `coordinate` accepts an ask file that a tool saved by rename (Claude Code's Edit does), which gives it a new inode, but only while the
  path is still a regular file with one link, owned by you, not a symlink, in the same directory as before the run; anything else (a
  link, a FIFO, a hard link, a replaced folder) is still refused. The file is opened by name through the folder's descriptor taken before
  the run, without following links or blocking, and every later write goes through that descriptor. Text rewritten above the View is
  still restored, and what the run left there is first saved to `state/runs/coordinate-<ts>.rejected` and named in the failed View.
  `test_coordinate.sh` models the rename as a good run and adds the refusals, a FIFO, and a timeout kill after a replacement.
- `kit/run-tests.sh` runs every check the kit ships (the gate cases, the seat cases and every `test_*` under `template/agents/bin/`) from
  any clone path, each suite under `env -i` with its own empty home and temp folder (so an exported `GIT_DIR` or `GIT_INDEX_FILE` cannot
  steer a test's git commands at your repository): one line per suite, a total, non-zero on any failure. The public repository's CI
  workflow calls it.
- Named residuals added to `SECURITY.md` and `SEATS.md`: a hook that cannot start may allow a seated call; switch off plus a role file plus no `jq` allows the seat; an invalid `seats.conf` denies every session; a repository with `.claude/` or `.env*` makes a seat's Grep or Glob of its root denied; the reply path needs the session tools and a current `star-ADJ`.
- Thirteen new test files under `template/agents/bin/` (plus additions to `test_board.py` and `test_usage.py`) and the `check-seats.sh`
  case run (2208 cases); the export runs them all and fails if any of them does.

**Editions**

- The three editions' path files now say Lair is the roadmap and delegation stage and Hive is the scheduled loop, and name the four
  stages once. Wording only; node ids (`lair-*`) are unchanged.

**Not included in this version**

- A notify command or stub: the tick's `HATCHERY_NOTIFY_CMD` remains the hook point for your own sender.
- Topics (a register of simultaneous conversation threads).
- Role tickets (a seat is the folder a session registered in).
- The status-owner strategist (the one writer of every status row and spec `Status:` line).
- The headless dispatcher (`agents/bin/dispatch`) and its merge and verify gates.
- Board triage (the deployment-specific category view, plan usage, pipelines and the agents view).

## 1.1.1

A documentation release, plus two small rule changes and a reworked mod. The plugin moves to 0.2.1 (a persona and two prompt files changed); the overlord-board mod moves to 0.3.0.

**Documentation**

- New `ARCHITECTURE.md`: the components, the roles and who may write what, the gate model with a
  runtime permission flow, the state files, the governor loop, verification, the session lifecycle,
  design principles, and what is deliberately not here.
- New `SECURITY.md`: the trust model, what to report and how, what is in scope, the known limits.
- New `CHANGELOG.md` (this file).
- The top-level README gains an Architecture section and a repository map in reading order;
  `START-HERE.md` points readers who want the design first at `ARCHITECTURE.md`; `README.md` lists
  the three new files.
- A wording pass over every document: one name per role (the overlord), the board page titled
  "overlord board", and the stakeholder-impact persona's opening line now says who its stakeholders
  are. Smaller fixes: `SETUP.md` step 5 now names the deny rules it adds (which `WALKTHROUGH.md`
  relies on); `README.md` says on-call is required first on any incident; one-line fixes in
  `WALKTHROUGH.md`, `INTEGRATIONS.md` and `EXAMPLE-INCIDENT.md`.
- `board.json`: the triage count for initiatives in progress is now keyed `in_flight`. Anything that
  reads the old key must be updated; the mod does not read it.

**Mod** (`mods/overlord-board`, 0.3.0)

- overlord-board 0.3.0: a configurable template. The band is built from four blocks (priorities, roles, alarms, the
  overmind review line) in an order you choose, laid out by an optional `agents/board-mod.json` (title, order, priority rows,
  one-line or full alarms, the foot fields, the stale limit, the extra lines, the board path). Every key is optional and an
  invalid one is ignored on its own; with no file it draws its defaults. Setup (`SETUP.md` step 8) asks five questions and
  writes the file; `template/agents/board-mod.json.example` and the mod README's Configuration table list every key.
- A short band now has no headings and one alarm count line (`▲ 3 alarms: …`); a tall one (12 rows or more) has the
  headings, every alarm row and the extra lines. The priorities show the next step, with the whole row in the hover card.
  The title line shows a spinner while the session is working and today's attended spend. The pane's first four sections
  follow your order.
- 51 tests, up from 27. No new engine calls: it still only reads files (the board and the config) and runs
  `agents/bin/board` on `/board refresh`.

**Rules**

- **The tick never commits or pushes.** `template/agents/prompts/tick.md`: the headless run writes its
  files and exits; the wrapper (`agents/bin/tick`) commits them and publishes them only when
  `tick_push` is on. Running `git push`, `git commit` or a commit-and-push helper from the tick is a
  blocked shape and a wasted turn, never a reason to find another route.
- **The overmind may answer questions about the framework.** `plugin/skills/overmind/SKILL.md`:
  questions that change nothing (describing the framework, a paragraph for a document, which rule
  applies) may be answered in the overmind session; only work that is not framework work goes to a
  fresh overlord session.

**Numbers** (the README's "Numbers, from my own deployment")

- The golden replay set in my deployment is now 23 cases; it was 29 at 1.1. I removed two reviewer
  personas there, optimization and stakeholder-impact, because both had become checklists the overseer
  applies itself in its report, and the six golden cases written for the optimization reviewer were
  retired with it.
  The kit keeps all nine personas.

## 1.1

Plugin 0.2.0, overlord-board mod 0.2.0.

**Hooks** (`plugin/hooks/guard-bash.sh`)

- **Heredoc data by allowlist.** A heredoc body is treated as text only when the whole command is one
  `cat` or `tee` opener line, its body and the exact delimiter line. Anything else is judged on the
  full text, failing closed. This closes four shapes that could hide a command behind heredoc data: a
  here-string (`<<<`), `$(…)` or a backtick inside an unquoted body, a function that redefines `cat`,
  and an opener line that ends in a backslash.
- **Line continuations.** Every full-text check reads both the raw text and the text with
  backslash-newline joined, so `rm -rf \` followed by a path on the next line is seen, and a comment
  ending in a backslash cannot hide the line after it.
- **Never-list deletes.** `rm -r` with the flags before or after the path, `xargs rm -r` fed from a
  command that names the path, `find … -delete` / `-exec rm` / `-ok rm`, `rsync --delete*` and
  `--remove-source-files`, `unlink` and `shred`, all against `H4_NEVER_PATHS`.
- **Host power.** Power verbs in command position through prefixes such as `sudo`, `env`, `nohup` and
  `timeout`, with redirects (`reboot>/dev/null`), `init` / `telinit` runlevels, `systemctl` power verbs
  and targets, `ssh host sudo reboot`, `bash -c`, and writes to `/proc/sysrq-trigger`.
- **The quoted-grep fix.** A `|` inside a quoted `grep` or `rg` pattern is alternation, not a pipe, so
  `journalctl | grep 'battery|shutdown'` no longer asks. Only literal patterns are blanked, which also
  closes the hole the release's security read found (an apostrophe inside a double-quoted string
  hiding a reboot).
- **H2.** A secret fetch inside an unquoted heredoc body is blocked: the value would land in the file.
- **Unattended git.** Hand-written refs and objects (`update-ref`, `commit-tree`) and moving a branch
  by hand (`branch -f/-M/-C`) are blocked; `git merge --ff-only origin/main` is allowed only as the
  whole command.
- **Session registry (H5).** `session-start.sh` finds the real Claude Code process by walking the
  parent chain and matching the session id, instead of a substring match on a command line that could
  record the wrong process; a registration superseded in the same process (`/clear`, a resume) is
  pruned.
- **Gate suite: 200 to 338 passing.** `cases.txt` has 309 cases plus 29 built-in tests in
  `check-gates.sh`. About 130 cases are new in this release, and some 70 of them fail against the
  1.0 guard.

**Personas and skills**

- **A refusal is a stop** (worker): a refusal from the harness, a hook or the classifier, read-only
  commands included, is reported verbatim, logged as `classifier-deny`, and never reached another way.
- **`Unspecified:` trailers** on worker, scout and verifier output: what the brief left open and how
  it was resolved. An attestation's `Expected` may be `~text` (the output contains the text).
- **Security persona:** hooks that are parsed rather than sandboxed are judged against honest mistakes
  and drift; a bypass only a deliberately adversarial agent would build is a note, not a BLOCK.
- **Overlord:** two BLOCKs of the same class from a required review stop the work with one question:
  is the bar wrong, or the approach?
- **Overmind:** owns framework work end to end and delegates the doing.
- **Debriefs:** new `template/agents/prompts/debrief.md`, five close-out questions that both skills
  answer into `agents/state/debriefs/`.

**Tools** (`template/agents/bin/`)

- `tick` refuses any argument other than `daily`, `weekly`, `senses` or `-h` before it reads the
  ceiling or calls the model.
- `act`, `drift` and `note-to-overmind` take `-h` / `--help`, refuse a leading dash, and fold line
  breaks so one call is one line.
- `archive-state` closes an ask only on the owner's quoted words with a closing verb.
- `board`: `board.json` gains a `review` block (last review, days since, debriefs and drift since) and
  `alarms.recent_denies` (hook blocks on attended sessions and classifier denies in the last
  15 minutes; only the drift log's last megabyte is read).

**Mod** (`mods/overlord-board`, 0.2.0)

- Headed blocks (OVERLORD, Priorities, Overmind review, Alarms) that collapse to heading plus first
  lines in a short terminal, with alarm rows reserved first.
- The guard-deny alarm and the review line, from the new `board.json` blocks.
- Size caps: strings cut at 300 characters, lists at 50 entries, hover cards at 500; a file over
  8 MiB is ignored.
- 27 tests.

## 1.0

The first public release: the kit as the README describes it.

- **Plugin 0.1.0:** the `overlord` and `overmind` skills; nine personas (worker, scout, verifier,
  researcher, on-call, security, stakeholder-impact, optimization, design-review); hooks H1, H2 and
  H4 to H7 (H3, the pre-commit hook, not shipped); `check-gates.sh` with 175 cases and its built-in
  tests, 200 passing.
- **Template repo:** the rules, a roadmap with a locked decision log, goals, the home-setup interview
  file, the routing table with the two lists, the state files, the governor loop (`tick`,
  `strategist`) shipping in propose mode behind a fail-closed daily ceiling, senses, session rotation,
  the usage ledger and the board.
- **Settings drop-in:** merges next to your settings, lists the plugin off, and adds deny rules on
  the files that govern the agent.
- **Documents:** guided setup, the first-hour walkthrough, the integrations map and a reconstructed
  example incident.
- **overlord-board mod 0.1.0**, off by default.
