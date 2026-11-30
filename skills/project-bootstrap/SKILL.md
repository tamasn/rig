---
name: project-bootstrap
description: Front door for a new single-repo project — a hub of one. Creates the hub, attaches the repo, seeds docs, installs the verify gate.
argument-hint: "[path]"
model: inherit
---

# /rig:project-bootstrap

`/rig:hub-bootstrap` (hub of one, named for the project) → `/rig:hub-attach-repo` for the repo →
`/rig:docs-bootstrap`. Then install the verification gate: `install-verify-gate.sh` (in this
skill's directory — the path is load-bearing, hub mani tasks shell to it) wires the
pre-push build/test hook into the clone's git-excluded `.claude/settings.local.json` with
the repo's Build/Test/Lint commands (`mechanics/config.md`). The installer and the hook
fail loudly when misconfigured — never a silent "skip".
