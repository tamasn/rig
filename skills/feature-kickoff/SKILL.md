---
name: feature-kickoff
description: Create or finalize a feature — vision, roadmap with permanent step IDs, registry entry. Absorbs the old draft and validate verbs.
argument-hint: "[name | feature-ref] [--draft]"
model: inherit
---

# /rig:feature-kickoff

Create `<hub>/specs/features/<FEAT-ID>-<slug>/` per `mechanics/features.md`: mint ID and
slug (`mechanics/ids.md`), write `feature.md` collaboratively (Vision and Roadmap are the
user's — scaffold, don't invent), mint a STEP ID and slug per roadmap step,
`Repos:` in merge order and `coordination-index.md` for multi-repo features, hub registry entry
(`mechanics/registry.md`), one commit `docs(<FEAT-ID>): kickoff — <slug>`.

`--draft`: write `Status: draft` with placeholder steps and stop — the user authors the
vision externally; a later plain kickoff on the ref finalizes it to `active`.

Called on an existing ref, it **reconciles** (the old validate verb): frontmatter complete
and well-formed, step bullets in grammar, task-refs live, registry entry faithful,
achieved-candidate check (`mechanics/features.md`). Report findings; fix formatting after
approval; status transitions stay the user's.
