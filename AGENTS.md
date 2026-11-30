# Skills

core: 2.0. This directory is the rig plugin root, reachable as `~/.rig` once installed (how docs
cite it: `core/knowledge.md` §Capture). All references in skill files are
relative to this directory (so `../../core/loop.md` from inside a skill, `core/loop.md` from
here). `core/` and `mechanics/` are the normative corpus, not skills; a directory without
`SKILL.md` is not a verb.

## The corpus

- `core/` — loop, review, git, delegation, knowledge (read at their trigger points —
  `core/loop.md` opens with the map)
- `mechanics/` — ids, features, hub, hub-migration, external-docs, registry, config (exact
  procedures)

## Verbs

Task loop: `work` (the driver), `task`, `task-draft`, `task-done`, `task-abandon`,
`from-feature-step`.
Features: `feature-kickoff` (create/draft/reconcile), `feature-status`.
Hub and docs: `hub-bootstrap`, `hub-attach-repo`, `hub-sync`, `project-bootstrap`,
`docs-bootstrap`, `docs-audit`, `docs-repair`, `externalize`, `internalize`.
Utilities (not loop-coupled): `grill`, `handoff`, `wrap-up`, `brainstorm`, `peer-review`,
`task-retro`, `adhoc-debug`.

Retired verbs and where their duty went: `feature-orchestrate`/`feature-draft`/
`feature-validate` → folded per above; `docs-migrate`/`hub-migrate` → schema changes ship
their own migration; `refactor`/`test-harden` → checklists in design-documents.
