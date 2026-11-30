---
name: task-abandon
description: Close a task as abandoned — record why, capture rejected-approach knowledge, keep the record.
argument-hint: "[task-ref]"
model: inherit
---

# /rig:task-abandon

Close per `core/loop.md` §Close with `Status: abandoned`: record **why** in `## Changes`
(the reason is the artifact — a rejected approach is durable knowledge), promote learnings
as usual, set `EndSha` to the last commit if any work landed (else leave empty with a
one-line note), run `close-check.sh`. Revert or delete nothing without asking. Return a
linked feature step to `planned` or `dropped` per `mechanics/features.md`. The task
directory remains, like every task directory.
