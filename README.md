# overlord: let agents run real systems, without letting them do what you cannot undo

A Claude Code plugin and template repo. It gives agents roles, limits and a way to have their claims
checked, so they can do operational work on infrastructure and long-running projects while a person
keeps the few decisions that matter.

It is extracted from the framework that runs my own homelab. Everything is plain files in a git repo:
rules, prompts, routing tables and state.

| You want to | Go to |
|---|---|
| Install it | [`START-HERE.md`](START-HERE.md), the only install document. It starts with a no-install try in a plain chat. |
| Understand the thinking, and what it means for a team | [rontosaurus/agent-run-infrastructure](https://github.com/rontosaurus/agent-run-infrastructure): the live framework, its lessons, and its history day by day |
| See the design of this kit | [`kit/ARCHITECTURE.md`](kit/ARCHITECTURE.md), about fifteen minutes |
| Read the honest version | [`kit/DESIGN.md`](kit/DESIGN.md): how it changed, what it missed, and the numbers |

## The problem

Point one agent at a long list of operational chores and three things go wrong, reliably.

1. **It does everything itself.** The thing that checks the work is the thing that did the work.
2. **Its reports are unverified.** A confident "done" reads the same whether the change worked or not.
3. **Its authority is unbounded.** Nothing separates "restart a pod" from "delete a volume" except the
   agent's own judgment in the moment.

## What the kit does about it

- **Splits the roles.** An *overlord* you talk to hands out work and checks it. *Overseers* each own one
  initiative. *Specialists* review and cannot edit. A periodic *overmind* session reviews the
  framework itself, with you.
- **Makes claims checkable.** Every report ends in a table: the claim, one read-only command that would
  prove it, and the expected output. The overlord has those commands re-run before it believes the report.
- **Enforces limits with hooks.** A short *never* list is refused in every mode. A short *owner's hand*
  list waits for your approval, or is refused when nobody is there. Everything else is fair game, logged.
- **Keeps state in files.** Sessions can die without losing anything, and git can show and revert every
  decision.
- **Learns from its own log.** Blocks, waivers and failed checks are recorded, and reviews turn the
  repeated ones into new rules, or delete rules that only get in the way.

You adopt it in stages, and can stop at any of them: the gates first, then a roadmap with delegated
work, and last, if you want it, a scheduled loop under a spending ceiling. The
[stages](kit/README.md#stages) each have a check you can run.

## Check it yourself

```bash
bash kit/run-tests.sh
```

This runs the gate cases, the role-guard cases and the tool tests. It needs bash, git, jq and Python 3,
with no network and no model. The same script runs on every push.

## Status and limitations

- **One maintainer, one real deployment.** It is a worked example and a usable kit, not a supported product.
- **Claude Code only.** It relies on plugins, skills, subagents and hooks. Browser cloud sessions do not
  load local plugins.
- **The gates match patterns in command text.** They stop mistakes, not a model actively working around
  them. See [`kit/SECURITY.md`](kit/SECURITY.md).
- **Platforms.** Tested on Linux. macOS is untested. Windows is unverified and needs Git for Windows and
  `jq`; without them every gate is silently off, which setup checks for.
- **Unattended parts ship switched off,** and the newest stage, Expansion, is experimental: it has been
  tested on fixtures, not yet in daily use from this kit.

## More

[Setup](kit/SETUP.md) · [First hour](kit/WALKTHROUGH.md) · [Reference](kit/README.md) ·
[What I have pointed it at](kit/INTEGRATIONS.md) · [An outage, start to finish](kit/EXAMPLE-INCIDENT.md) ·
[Security](kit/SECURITY.md) · [Changelog](kit/CHANGELOG.md)

In the framework repo the role called *overlord* here is called *adjutant*. It was renamed there in
October 2026; the kit keeps the old name so that existing installs do not break.

MIT licensed. See [`LICENSE`](LICENSE).
