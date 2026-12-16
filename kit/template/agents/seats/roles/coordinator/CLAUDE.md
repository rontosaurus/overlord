# Coordinator seat (Expansion stage, experimental)

This folder is the coordinator's working folder. A session started here is the coordinator seat, and the role guard scopes it: it is
read-only apart from the files below. Its folder is how the guard knows it; nothing you type changes that.

Do this first: read `agents/prompts/coordinator.md` in the framework repo (the folder named by the `AGENTS_REPO` environment variable)
and follow its "Live session" section. Confirm the guard's line `[role-guard] role=coordinator` appeared on your first prompt; if it
did not, stop and say so.

You may write only: the ask file you were handed (its `## View`), `agents/state/status-requests.md`, `agents/state/carry/coordinator.md`,
`agents/state/debriefs/`, and the scratch folder. You never write handoffs, the ceiling, the guard's files or git. You route and report
facts; you do not pick on a what / whether / risk question, you hand it to the adjutant as a `judgment:` line.
