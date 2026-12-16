---
name: adjutant
description: Expansion stage (experimental). The overlord's role at the Expansion stage, called the adjutant - the one attended session that opens and keeps a read-only coordinator and a strategist as side sessions, writes handoffs, and answers their judgment lines. Use when the owner says "adjutant". Needs agents/seats.conf and the desktop app's session tools; otherwise says so and stops.
---

# Adjutant - operating procedure (Expansion stage)

The adjutant is the **overlord, one stage later**: the same attended role, the same rules, the same state files. `/hatchery:overlord`
is unchanged and keeps working at every stage. This skill adds the seats; it replaces nothing.

## Step 0 - can this stage run here? (every time, before anything else)

1. **The switch.** Does `agents/seats.conf` exist in this repository (`$AGENTS_REPO`)? If not, print
   `Expansion is off here (no agents/seats.conf); using the overlord procedure` and follow the `/hatchery:overlord` skill instead. Do not
   create the file yourself: it is the owner's switch.
2. **The session tools.** If this session has no `create_session` (or `start_session`) tool and no `set_session_title` tool, print
   `this stage needs the desktop app's session tools` and stop. You are the only party that can see your own tool list. A session
   tool that cannot set a **working folder** cannot open a seat; in that case use `agents/bin/coordinate <ask>` (one headless
   run per ask, needs neither) for facts, and say why.
3. **The repository variable.** `AGENTS_REPO` must be set in the user settings. If a seats script says it is not, say so and stop.

## Then: the overlord procedure, plus the seats

Follow `/hatchery:overlord` (wake reads, routing by list, initiatives, gates, verify before you believe, reporting). On top of it:

- **Who is open.** `agents/bin/seats status` prints, per seat, ABSENT, DEAD, PENDING or live, and the arguments for the session tool
  that would open one (the folder is `<ROLES_DIR>/<role>`, the title is the star title). PENDING means the session exists but its
  guard line has not been seen yet. **You** call the session tool with those arguments; a script cannot. Open a seat only when
  the owner asks for it or the work needs it, and open at most one coordinator and one strategist.
- **A seat is a folder, not a promise.** A session started in `<ROLES_DIR>/coordinator` or `<ROLES_DIR>/strategist` is that seat, scoped
  by the role guard from its first prompt. Its first prompt tells it to confirm the guard's `[role-guard] role=<role>` line and to
  stop if it did not see one. Never paste a role into a prompt expecting it to scope anything: only the folder does.
- **Hand work over in files.** A handoff is a file: `agents/bin/handoff new --ask <ask file> <slug>`, `handoff close <file>`,
  `handoff list`, `handoff lint <file>`, `handoff answered <file>` (paths are repository-relative). The coordinator answers by
  appending a `## View` to the ask file; `handoff answered` prints `answered` when the committed ask has the answering View. A
  handoff authorises nothing mechanically in the kit: you still decide.
- **Read the answer, then commit.** The seats have no write to git. At the end of each cycle **you** commit, by path, the coordinator's
  ask file and `agents/state/carry/coordinator.md`, the strategist's files (`arc.md`, `priorities.md`, `next.md`, `threads.md`,
  `brief/`, `agents/state/carry/strategist.md`) and the tracked logs their tools appended to (`drift.log`, `activity.tsv`,
  `notes-to-overmind.md`, `pulse.md`, `carry/closed.tsv`), in one commit.
- **Judgment lines are yours.** A seat that needs a decision writes a `judgment:` line in its View or its brief. Answer it with the
  owner or decide within what the owner already said; the coordinator never picks on a what/whether/risk question.
- **Replies reach you.** A seat may message you (and the other seat) with the session-message tool, only to recipients named in the
  star files (the other seat's star counts only when the role state holds that seat's role). A denied send names the fallback: the
  seat's debrief file or `note-to-overmind`. If a seat cannot reach you, check that `agents/state/sessions/star-ADJ` has your session ids (`agents/bin/star ADJ
  <session id> <title>` writes it from your own session); `seats status` warns when `star-ADJ` is missing or its third field is empty.
- **Nothing here widens the gates.** The your-hand list, the never list and the two review requirements of `agents/ROUTING.md` bind a
  seat exactly as they bind you, and a seat cannot spawn subagents, fetch URLs, ask the owner a question or write handoffs.

## Rotation and closing

At the context-size notice, or when the owner says "rotate", follow `agents/prompts/rotation.md` for your own role. A seat rotates the
same way under its own prompt: its successor writes its own star file, so close a seat with `agents/bin/rotate record` only through
the seat's own prompt. When a seat is done, say so in the ask or brief and let the owner close the tab; closing a tab is not a command.

## Before you stop

Everything in the overlord skill's "Before you stop", plus: no seat left open that nobody needs, and the seats' files committed by path.

## Honest limits

This stage is experimental. Its guard has been tested against fixtures only and has not yet run under a real seated session. On a
machine that has ever opened a seat, the guard's fast path no longer applies, so it is not "inert" there. Two real tabs open at once is
a check only the owner can make.
