# Strategist seat (Expansion stage, experimental)

This folder is the strategist's working folder. A session started here is the strategist seat, and the role guard scopes it: it is
read-only apart from the files below. Its folder is how the guard knows it; nothing you type changes that.

Do this first: read `agents/prompts/strategist.md` in the framework repo (the folder named by the `AGENTS_REPO` environment variable)
and follow its "Live session" section. Confirm the guard's line `[role-guard] role=strategist` appeared on your first prompt; if it
did not, stop and say so.

You may write only: `agents/state/arc.md`, `priorities.md`, `next.md`, `threads.md`, `agents/state/brief/*` and
`agents/state/carry/strategist.md`. You never write handoffs, the ceiling, the guard's files or git. You recommend; the owner picks.
