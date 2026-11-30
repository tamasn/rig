# Features

A feature is an aspirational goal spanning multiple tasks, owned by the hub — one feature
namespace for every repo. Directory: `<hub>/specs/features/<FEAT-ID>-<slug>/` holding
`feature.md` (the document) and, for multi-repo features, `coordination-index.md` — routing
links only (each affected repo's registry, its in-flight PRs); never a registry source. Ephemeral
coordination memory for an active feature lives in the hub's gitignored `specs/epics/`.

## feature.md

Frontmatter (single-line plain scalars; quote values containing `: `):

```
ID:       FEAT-<12 hex>            (mechanics/ids.md)
Slug:     <permanent; matches the directory slug>
Name:     <human-readable>
Author:   <set once>
Created:  <YYYY-MM-DD>
Status:   draft | active | paused | achieved | abandoned
Repos:    <repo-key, … in merge order | — >   (registry source: Repos + merge order)
Scope:    <area> — <keyword, …>    (registry source; tail optional)
Summary:  <one line, what and why> (registry source)
Achieved: <YYYY-MM-DD>             (present iff Status: achieved)
```

Body: `## Vision` (what done looks like), `## Motivation`, `## Path to the goal`,
`## Roadmap` (below), `## Specification` (accumulated knowledge — empty at draft, the
authoritative spec once achieved), `## Open questions`.

Status transitions to `achieved`/`abandoned` are always a deliberate human decision, never
automated. A feature is an *achieved candidate* when every roadmap step is `done` or
`dropped` with at least one `done` — the predicate marks candidates; the transition stays
human. `achieved` sets `Achieved:` to today.

## Roadmap steps

Each step is a `###` heading under `## Roadmap` with an explicit anchor equal to its
permanent ID, one metadata bullet, then a one-two sentence description:

```
### <Step name> {#STEP-<12 hex>}
- Slug: <stored step slug> · Status: `planned` · Task: (no task yet)

<Description.>
```

- The step ID is generated per `mechanics/ids.md` at step creation (kickoff, or any later
  roadmap edit that adds a step) — never hand-authored, never regenerated. As the heading
  anchor, `feature-step:<FEAT-ID>#<STEP-ID>` is both the task↔step identity key and a
  resolving link. Step IDs are feature-scoped and always cited with the parent prefix.
- The slug is stored in the bullet per the universal slug rule.
- Step status: `planned | in-progress | done | dropped`.
- Task ref: repo-qualified `<repo-key>:<TASK-ID>` while a task is active; `(no task yet)`
  before; `—` after the ref is dropped. Task-refs in bullets are bare, never backticked. A
  bare `<TASK-ID>` is ambiguous across repos and is never used; `<repo-key>` resolves per
  `mechanics/hub.md` §Repo docs layout.

**Position carries no identity; identity is the anchor.** No stored reference addresses a step
by order. Reordering, renaming, and rescoping keep the ID; a split keeps the ID on one half
and mints a fresh ID for the other; a dropped step keeps its heading, bullet, and
description in document order indefinitely — its ID retires with it, never reused. There is
no archive section.

## Task linking

Active tasks only, symmetric:

- The task's frontmatter carries `Feature: <FEAT-ID>` (bare) while active; a task without a
  feature omits the field.
- **Task starts against a step**: set the step `in-progress` with the task-ref; refresh the
  registry entry; fold the link edit into the promotion commit or commit
  `docs(<FEAT-ID>): link task <repo-key>:<TASK-ID>`.
- **Task closes**: integrate durable knowledge into `## Specification`; rewrite the step as
  completed prose, status `done`, task-ref → `—`; add stable evidence (PR URL, merge
  commit); refresh the registry; commit `docs(<FEAT-ID>): integrate <repo-key>:<TASK-ID>`.
  The close then ends with the next-step prompt (§Next step) as its last text, in
  a fenced block, plus a work chip where the client offers one.
- **Task abandoned**: drop the ref, return the step to `planned` (or `dropped`); capture
  rejected-approach knowledge in `## Specification` or `## Open questions`; the feature's
  own `Status` does not change.

## Next step

At a task's close: an open sibling task of the same step comes first, as a `/rig:work` prompt
for that task. Otherwise it is the first `planned` step in document order:
`/rig:from-feature-step <FEAT-ID>#<STEP-ID>`. When none is left, the prompt is
`/rig:feature-status <FEAT-ID>`.

## Sibling branches

A feature's per-repo branches and PRs are found through its linked tasks: each step's
task-ref leads to a `summary.md` whose `Branch:` and `PR:` name them. Branch names carry no
feature marker (`core/loop.md` §Branch naming). Legacy branches with the FEAT-ID infix
(`<slug>-<FEAT-ID/6>-<TASK-ID/6>`) are still found by the FEAT-ID **substring** — never by
prefix or position — until merged or pruned.
