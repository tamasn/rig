---
name: work
description: Run the task loop — gather, change, review, propagate, close — on a unit of work. Promotes an ad-hoc conversation to a tracked task when warranted. The single driver.
argument-hint: "[task-ref] [auto]"
model: inherit
---

# /rig:work

Drive the task loop of `core/loop.md`. Preload `core/loop.md` + `core/delegation.md`; open
`core/git.md` before the first git operation, `core/review.md` entering Review, and
`core/knowledge.md` entering Gather and at Close.

1. Resolve the task: an argument resolves per `mechanics/ids.md` (ambiguous → ask); no
   argument → continue the session's task, or treat the conversation as pre-promotion work
   and promote when a promotion trigger fires (`core/loop.md` §Intake).
2. Run the loop from the task's `Phase` under the session's supervision mode
   (`core/loop.md` §The loop — `supervised` is the default: print the unit's plan in full
   in chat, ask the brief `Plan gate` question and get approval before Change). Review per `core/review.md` — structural findings always go to
   the user, regardless of mode.
3. `auto` runs gather/change/mechanical-fix phases without pausing between units; it never
   skips the structural-findings list, the verification gate, or any stop `core/git.md`
   names (diverged direct base, irreversible or externally visible actions).
4. Close only via `/rig:task-done` or `/rig:task-abandon` — never inline.
