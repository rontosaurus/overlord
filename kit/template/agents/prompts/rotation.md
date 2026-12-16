# Rotation - carry, successor, close, archive

Run this at the context notice (the hook tells you when), at a close-out where work continues, or when the
owner says "rotate". Why: a successor session starts from a 2-5 KB carry plus your usual short start-up
reads instead of re-writing 150K+ tokens of context after an idle gap - the largest single cost component.

Session-tool steps (create a successor, retitle, archive) need the Claude desktop app's session tools. Without
them (headless, terminal), write the carry, run the checks, and stop at step 3 - say so in one line - then run
step 5 without `--new`; the owner starts the successor by hand with the prompt in step 4.

`<role>` is the persona name you run as (`overlord`, `overmind`, `job`; at the Expansion stage also `coordinator`,
`strategist`). `rotate record` maps it to the star code (`overlord` or `adjutant` to `ADJ`, `overmind` to `MIND`,
`coordinator` to `COORD`, `strategist` to `STRAT`, `job` to `JOB`); `<ROLE>` below is that code. `<carry>` is
`agents/state/carry/<role>.md`; a job session that runs alongside others uses
`agents/state/carry/job-<first 8 of its session id>.md`.

1. **Write the carry** (`<carry>`, replacing the previous one; 2-5 KB). Line 1:
   `<role> | <date> | <why rotating> | <this session's full id, or "unknown">`. Then five sections, in this order,
   with these exact headings:
   - `## URGENT in flight` - each item with its ask number / brief path / jobs file;
   - `## waiting on the owner` - asks, and the phrase that clears each;
   - `## done this session` - one line each, with commits;
   - `## open, not urgent`;
   - `## lost on clear:` - any running subagent or watcher, and what the successor must re-check.
   Run `agents/bin/rotate check <carry>`; fix what it names.
2. **Close the books.** `agents/bin/usage session` (keep the output for the last message), then
   `agents/bin/usage scan`.
3. **Commit** the carry and state if the repo is under git, the way your routing table says (a worker on a branch
   commits where the brief says; the carry file is the one thing that must land on the main branch).
4. **Create the successor** (session tool, if you have it): same model and permission mode as this session, prompt
   exactly `Run /hatchery:overlord (or /hatchery:overmind). Continue from carry: <carry> - read it first, then do your usual start-up reads.`
   Keep the returned id. If the call fails, stop: this session stays the live one; log a `drift` line of kind
   `rotation-failed` with the error and tell the owner.
5. **Record the close and move the star**, in one command:
   `agents/bin/rotate record --role <role> --old <this id> --new <successor id> --carry <carry> --title "done - <what>" --star-title "<successor title>"`
   (leave out `--new` and `--star-title` when there is no successor yet). It appends the `closed.tsv` row that
   `agents/bin/carry` audits and moves `agents/state/sessions/star-<ROLE>`, one line `id TAB title TAB cli-session-id
   TAB generation`, to the successor, but only while that file still names this session (or does not exist yet: the
   first rotation creates it). If it says `NOT moved`, a newer session holds the star and the successor's first turn
   settles it. It writes field 3 empty; the successor's first turn fills it. One `agents/bin/act` line per rotation
   if you use it: what, undo (unarchive the predecessor, restore the previous star file), proof (the `closed.tsv` row).
6. **Retitle and clear** (session tools, if you have them): retitle this session `done - <what>`, then archive it.
   If a `clear_session` tool exists for your session type, you may use it instead and keep the same id: no
   successor is needed, so run step 5 without `--new` and say so in the report. Without the tools, say
   "rotated -> <successor id or 'start a fresh session'>". Last message: that line and the `usage session`
   block from step 2.

**Expansion stage only.** Roles `coordinator` and `strategist` (opt-in, see `agents/SEATS.md`): `rotate record` writes
only the `closed.tsv` row for them and never the star; the successor writes its own star on its first turn, because
only it knows its CLI session id. Open the successor in the role folder under `<ROLES_DIR>` (the folder named for
the role), with the model you chose for the seat, and make the prompt start with the role word. The successor's first
turn must see the guard's `[role-guard] role=<role>` line; if it does not, it is not seated and must stop and say so.

## The successor's first turn

The session-start hook prints the first 40 lines of a carry written in the last 24 hours. Read the whole carry,
then your usual start-up reads, confirm `agents/state/sessions/star-<ROLE>` names this session in field 1 (if it
does not, write it, with your own CLI session id in field 3), and say in **one line** what you picked up and which
`lost on clear` items you re-checked. Do not reread the predecessor's transcript. Delete nothing from the carry;
the next rotation replaces it.

## Close without continuing

A close-out where nothing continues writes no carry: `agents/bin/rotate record --kind done --role <role> --old <id>
--carry - --title "done - <what>"`, then retitle if you can.

## Audit

`agents/bin/carry` lists any rotation in the last 7 days whose carry file was not written within 15 minutes
before its close row (`CARRY MISSING`). Evidence for the review session, never a gate.
