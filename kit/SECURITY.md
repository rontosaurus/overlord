# Security

## Trust model

The kit's gates are guard rails, not a sandbox: they are pattern matches over command text that
catch mistakes and drift, not a model that is deliberately working around them. Everything in the
kit (the hooks, the skills, the scheduled tick and the optional mod) runs as you, with your
permissions. Read `plugin/hooks/` (and `mods/overlord-board/hooks/register.tsx`, if you load the mod)
before you turn anything on; setup lists the plugin as off and leaves the switch to you. Apart from
what Claude Code itself sends to Anthropic to run your session (`START-HERE.md` step 1), nothing in
the kit sends anything off your machine unless you set a notify command yourself
(`HATCHERY_NOTIFY_CMD`, in the timer unit or cron line) or turn on `tick_push`. Secrets are never meant
to appear in output: fetch them inside a command into a variable, and never print, redirect or
commit a value.

### The Expansion stage (optional, experimental)

Expansion adds a role guard that scopes two read-only side sessions (a coordinator and a strategist). Its trust model is the same as the
rest of the kit's: **honest mistakes and drift, no adversary in the same process**. It is **experimental**: it has been tested
against a recorded set of cases and fixtures (`plugin/hooks/check-seats.sh`) and **has never yet run under a real seated session**.
It needs the desktop app's session tools, a Linux-like host (`/proc`), `python3` and `jq`. It is off unless you create
`agents/seats.conf`; do not create it until you have read `plugin/hooks/role-guard.sh`, `role-guard.py` and `agents/SEATS.md`. The role
guard's hook wiring has been security-read: it matches every tool, and both entries run as `bash "${CLAUDE_PLUGIN_ROOT}/hooks/role-guard.sh"`.

## Reporting a problem

Open an issue on the GitHub repository. Include the exact command text or file and line, what you
expected the kit to do, and what it did. For a gate problem, the most useful report is the case that
would pin it, in the format of `plugin/hooks/cases.txt` (`### <role> <expected>` followed by the
command), and the output of `bash plugin/hooks/check-gates.sh --live "<command>"`.

If the finding would help someone attack an installed kit before it is fixed, do not put the details
in a public issue. Use the repository's private vulnerability report (the **Security** tab, "Report a
vulnerability") if it is offered; otherwise open an issue that only asks for a private channel, and the
maintainer (GitHub account `rontosaurus`) will reply there. This is a one-person project: reports are
read and answered on a best-effort basis, with no response-time promise.

Never include a real secret, token or private key in a report, public or private.

## In scope

- **The hooks** (`plugin/hooks/`): a command shape on the never list or the owner's-hand list that an
  honest mistake or a drifting model could plausibly produce and that the guard allows; a way for
  the agent to write its own control files (`ceiling.json`, `guard.conf`, `estate.env`,
  `agents/bin/`, `agents/prompts/`, `agents/senses.d/`, the settings, the hooks) that neither the deny
  rules nor H7 catch; a configuration file being executed rather than parsed; a hook following a
  symlink out of your repo; a false positive that blocks routine work (an ordinary issue is fine).
- **The skills and personas** (`plugin/skills/`, `plugin/agents/`): an instruction that routes a
  never-list or owner's-hand action around the gates, or that puts a secret value into output.
- **The settings drop-in** (`dropin/`): anything that overwrites or prints a value you already had,
  or turns the plugin on.
- **The template's tools** (`template/agents/bin/`, `template/agents/prompts/`): a way for a file an
  agent can edit to choose what the unattended tick runs or whom it notifies; a way past the daily
  ceiling; a script that writes outside your repo.
- **The Expansion stage** (`plugin/hooks/role-guard.sh`, `role-guard.py`, `template/agents/bin/{star,handoff,seats,coordinate}`,
  `template/agents/lib/`): a way for a seated session to write outside its few files, to run a command that is not on its table, to
  read a credential path, to unscope itself, or to be mistaken for another role; a way for `seats.conf` to be executed rather than
  parsed; a way for a deny to become an allow.
- **The mod** (`mods/overlord-board/`): reading or running anything outside `AGENTS_REPO`, or
  mishandling a hostile `board.json`.

## Out of scope

- Claude Code itself, its permission system and its auto-mode classifier: report those to Anthropic.
- A bypass that only a deliberately adversarial or prompt-injected model would build. The hooks are
  judged against honest mistakes and drift (the security persona holds the same line); such a
  finding is welcome as a note, not treated as a vulnerability.
- Your own `guard.conf` patterns, and the services and integrations described in `INTEGRATIONS.md`,
  which are not shipped in the kit.

## Known limits

These are documented, not bugs:

- The owner's-hand list is common command shapes, not every shape: other verbs or flags for the same
  action, compound commands whose first part is a pod delete, and `find -delete` outside the never
  paths are missed.
- The shell side of H7 misses writes made by `git checkout`/`restore`/`apply`/`am`, `curl -o`,
  `wget -O`, `tar -x`/`unzip`, a path held in a variable, a `cd` first, and anything written from
  inside an interpreter. Make the control files read-only to the agent's user for real protection.
- The hooks fail open on their own errors (the optional role guard fails closed for a seat), and the gates are off without `jq`, without
  `agents/estate.env`, or on Windows without Git Bash. Setup step 7 proves they run.
- Hooks are tested on Linux; macOS is untested and Windows is unverified. The session registry needs
  `/proc`.
- Cloud sessions in the browser do not load local plugins, so no gate applies there.
- **Expansion (experimental), named residuals:**
  - **Fixture-tested only.** Never run under a real seated session; the guard's cases are recorded, not observed.
  - **Hook start-up.** If the role guard's script cannot start (for example a bad interpreter path), or its 10 second hook timeout
    kills it, and `"onFailure": "block"` is not documented as honoured in a plugin's `hooks.json` (it is documented for command hooks), a
    seated call may be allowed. Every failure after the script starts is a deny.
  - **Folder-only seats.** Any session started in a role folder is that seat, your own tab included. A session that is not a seat can
    delete a seat's registry entry or role file and so unscope it, or pre-create a role file and so scope another session; an unseated
    session can delete or pre-create role state. You recover by deleting the file under `~/.local/state/hatchery/roles`. Neither path is gated.
  - **The switch.** With `agents/seats.conf` absent and no role-state folder on the machine, the hook drains its
    input and exits 0. On a machine that has ever opened a seat that fast path does not apply, and the guard is **not inert** there: it denies a
    session that still has a role file ("the switch is off; close this seat"). With the switch on and no `jq`, every session is denied
    until `jq` is installed or the file is removed.
  - **Matcher.** The guard's `PreToolUse` entry matches every tool (`^.*$`) and runs on `UserPromptSubmit` too; the matcher was
    reviewed and accepted. Both entries run `bash "${CLAUDE_PLUGIN_ROOT}/hooks/role-guard.sh"`; only the `PreToolUse` one sets `"onFailure": "block"`.
  - **Switch off, role file present, no `jq`.** With `agents/seats.conf` absent but a role file on the host, a missing `jq` leaves the
    shim unable to read the session id, and the seat is **allowed**. (With the switch on, no `jq` denies every session.)
  - **Invalid `seats.conf`.** A `seats.conf` that does not parse denies every session, seated or not, until you fix or remove it by hand.
  - **Repository with `.claude/` or `.env*`.** A seat's Grep or Glob of the repository root is denied when the repository holds a
    `.claude/` folder or `.env*` files (usability, not a leak): point it at a subfolder.
  - **The reply path.** A seat can message the adjutant only with the session tools and a current `star-ADJ` (field 1 or 3 naming a
    live session). Without them it falls back to its debrief file or `note-to-overmind`. A peer seat's star is a valid recipient only
    when the role state holds that peer's role.
  - **What you can misconfigure.** `ROLES_DIR` in or around the repository (refused; a seat fails closed); `H1_PATTERNS` left empty
    (the handoff lint then checks nothing); a role folder `CLAUDE.md` you edit to widen a seat (the guard does not read it);
    `HATCHERY_CLAUDE_BIN` or `HATCHERY_CLAUDE_ARGS` for `coordinate` pointing at something broader than the tick's refusals allow;
    `AGENTS_REPO` missing from your settings (the scripts refuse, and a seated session is denied).
  - **Writes it adds.** `agents/state/handoffs/`, `agents/state/asks/`, `agents/state/sessions/star-*` and their lock files,
    `agents/state/pulse.md`, `agents/state/runs/role-guard.log` and, outside the repo, `~/.local/state/hatchery/roles/` (files mode
    600, folder mode 700). No secret is read or written by any of it; the credential paths in the guard are a denylist of locations.

The technical details are in [`README.md` § Security](README.md#security), and the project's wider
limits in the top-level README's
[Status and limitations](../README.md#status-and-limitations) (in the published repository).
