---
name: docs-repair
description: Remediate docs-audit findings — front-load the questions, then apply mechanically checkable fixes and rebuild derived files.
argument-hint: "[repo-key]"
model: inherit
---

# /rig:docs-repair

Run `/rig:docs-audit`, build an ordered fix queue, and ask every question up front in one
batch. Then apply: mechanical fixes (dead pointers, shape violations, filename grammar)
directly; derived files (`registry.md`, `backlog.md`) by rebuild-from-homes
(`mechanics/registry.md` §Shape and refresh — per-repo before hub; stop rather than write
a blank field); landing flips per the sit-down check. A dead pointer in a decision entry's
body is never retargeted: it gets a pointer note (`core/knowledge.md` §Capture (Close)),
once the user rules whether the decision turns on the dead name — if so, the repair is a
superseding entry. A `**Supersedes:**` line naming a missing entry is not answered by a
note: restore or rename the entry it names. Anything judgment-bearing goes on the user's list, never
fixed unilaterally (`core/review.md` triage rule applies to docs repairs too).
Small commits per `core/git.md`; one summary at the end.
