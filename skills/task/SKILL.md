---
name: task
description: Promote the current conversation to a tracked task immediately, then continue via the task loop.
argument-hint: "[brief]"
model: inherit
---

# /rig:task

Explicit task start from chat. Run the promotion procedure of `core/loop.md` §Intake with
`Source: chat` (or `ticket:<KEY>` if the conversation is about a tracker issue — enrich
context by reading the issue with the tracker's own tool, e.g. `gh issue view`). Seed `## Context` from the conversation — what was decided and
why, not a transcript. Then hand off to `/rig:work`.
