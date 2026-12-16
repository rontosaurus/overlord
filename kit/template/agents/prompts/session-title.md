# Session titles and lifecycle (Expansion stage, experimental; fixture-tested)

Run this first when `/hatchery:adjutant`, a seat or a job starts. Titles keep the desktop app's session list readable.

If this session has no `get_session` tool and no `set_session_title` tool, print `this stage needs the desktop app's session tools`
and stop. A plain terminal session skips every title step in this file without comment.

| Title | Means |
|---|---|
| `* ADJ - <what>` | the newest open adjutant, the one to talk to |
| `ADJ - <what>` | an older adjutant, still open (the star moved on) |
| `* COORD - <date>` / `COORD - <date>` | the live coordinator, starred while open; titled by date, not topic |
| `* STRAT - <date>` / `STRAT - <date>` | the live strategist, same rule |
| `JOB - <what>` | a one-off job session, running (no star: several can run at once) |
| `? JOB - <what>` | the job is waiting on the owner (a go, a question): open it |
| `* <ROLE> - <what> (cont.)` | the successor of a rotated session; it carries the star |
| `done - <ROLE> - <what>` | finished, do not reopen |

`<what>` is two to five words naming the owner's request; if they only said hello, use `wake`. The adjutant is the overlord after the
split: `/hatchery:overlord` keeps working at every stage, and `ADJ` is the star code for whichever of the two is open.

## On start (adjutant)

1. `get_session` with no argument gives this session's id.
2. `agents/bin/star --token ADJ` prints the star's token (`-` when there is none). If the star names a different session, retitle that
   session without its leading `* ` (ignore a failure: it may be gone).
3. `set_session_title` on this session: `* ADJ - <what>`.
4. `agents/bin/star ADJ <id> "<title>" --expect <token>`. Exit 3 means another session wrote the star since step 2: redo steps 2 to 4
   once; a second exit 3 means retitle without `* `, stop and tell the owner. Exit 4 means no session resolves: print the degrade
   sentence and stop.

## On start (a seat)

The coordinator and strategist have a shorter path, because the role guard scopes them and they may run only their own star shape:
`get_session`, `set_session_title` as `* COORD - <date>` (or `* STRAT - <date>`), then `<repo>/agents/bin/star COORD <id> "<title>"`
(or `STRAT`). They take no `--expect`. A successor is titled `* <ROLE> - <date> (cont.)` and writes its own star on its first turn,
because only it knows its own session id.

A job titles itself `JOB - <what>` and writes no star.

## On close (every role, the last thing a session does)

1. If the role answers the debrief (`agents/prompts/debrief.md`), do that first.
2. `set_session_title`: replace the leading `* ` (or `? `, or nothing) with `done - `.
3. The adjutant clears its star with `agents/bin/star --clear ADJ`; a seat with `<repo>/agents/bin/star --clear COORD` (or `STRAT`). The
   command clears it only while field 3 is this session's, so a live successor's star stays.
4. Say "closed" in the last message. Where the role may run it, `agents/bin/usage session` goes in that message as a code block.

Ongoing work lives in the state files and the board, never only in a session: a session can be archived at any time.
