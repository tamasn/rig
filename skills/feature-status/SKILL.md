---
name: feature-status
description: Report a feature's progress — roadmap vs linked tasks, drift, what's done, in flight, and outstanding.
argument-hint: "[feature-ref]"
model: inherit
---

# /rig:feature-status

Read-only. Resolve the feature (no argument: report all `active` features briefly). Read
`feature.md`, each linked task's `summary.md`, and the registries. Report: steps done /
in-progress / planned / dropped; active tasks with phase and `Landed:` state; drift
(step marked done whose task is open, task-ref pointing at a missing dir, registry
disagreeing with homes — say which side is right per `mechanics/registry.md`'s
never-invent rule); achieved-candidate status. Display refs as `<slug> (<ID>)`. Change
nothing.
