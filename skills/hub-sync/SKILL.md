---
name: hub-sync
description: Read-only snapshot of every repo in the hub — branch, dirty state, ahead/behind, open tasks, unlanded closes, active features.
model: inherit
---

# /rig:hub-sync

Read-only; changes nothing. A `git -C <path>` loop over `mani.yaml` projects for clone
state — branch, dirty, ahead/behind (`mani sync --status` reports clone presence only, not
these fields);
each repo's registry for open tasks; task frontmatter for `Landed: pending` closes (offer
to run the sit-down flip of `core/git.md` — that single write is the one exception, done
only on request); hub registry for active features. Report per repo: branch, dirty,
ahead/behind, open tasks `<slug> (<ID>)` with phase, unlanded closes, in-flight features.
Flag registry-vs-home disagreements; fix nothing.
