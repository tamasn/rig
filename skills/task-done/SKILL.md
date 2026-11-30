---
name: task-done
description: Close a finished task — write EndSha, promote learnings (mode-aware), set status, verify the close mechanically.
argument-hint: "[task-ref]"
model: inherit
---

# /rig:task-done

Run Close per `core/loop.md` §Close, steps 1–6, with `core/knowledge.md` open for the
capture step (external mode: route each entry per `mechanics/external-docs.md` §The two
seams; an external capture PR merges only after the original PR).

`tools/close-check.sh` must pass before the close commit; a failure is surfaced, never
worked around. If the PR is unmerged, set `Landed: pending` — the sit-down check
(`core/git.md`) flips it later; do not wait for the merge to close.

Update the feature link if `Feature:` is set (`mechanics/features.md` §Task linking) and
remove the registry entry (`mechanics/registry.md`) in the same commit.
