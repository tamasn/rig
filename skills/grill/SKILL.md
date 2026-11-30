---
name: grill
description: Stress-test a plan or design by interrogating it one question at a time against the project's glossary, decisions, gotchas, and constraints. Captures resulting decisions and terms back into the docs. Use to pressure-test an approach before implementing.
argument-hint: "[plan file or description]"
model: opus
effort: xhigh
---

# Grill the Plan

Adversarially interrogate a plan or design before any code is written — surfacing unstated
assumptions, edge cases, and conflicts with what the project has already decided. The act of grilling
is also the moment decisions and vocabulary get captured, so it doubles as the write path for the
project's living docs.

## Configuration

Read [config.md](../../mechanics/config.md) to resolve `<DOCS_DIR>`.

Then detect the hub's **documentation mode** per [external-docs.md](../../mechanics/external-docs.md): if
`<hub>/specs/system/external-docs.md` is present the hub is in **external** mode, otherwise
**internal**. This gates every durable-doc read and capture below. In external mode the in-hub
`decisions/` / `gotchas/` entry directories ([hub.md §Entry sinks](../../mechanics/hub.md)) and
`glossary.md` are ignored for content, except the hub-workflow entries under `<hub>/specs/system/`
([external-docs.md §The two seams](../../mechanics/external-docs.md)); you read and write all other
durable docs in the external system per the `external-docs.md` prose (always-pull, no in-hub fallback).

## Input

`$0` — a plan file or the `## Changes` section of a task `summary.md`, or a free-text description of the approach. If omitted, ask the user what plan/design to grill.

## Reads

- The plan/design under scrutiny
- **Internal mode:** every entry under `<DOCS_DIR>/architecture/decisions/` and `gotchas/` (per
  [hub.md §Entry sinks](../../mechanics/hub.md)), plus `glossary.md` and `error-handling.md` (whichever
  exist), and `<DOCS_DIR>/architecture/` more broadly for constraints/intent
- **External mode:** the same durable knowledge (decisions, glossary, gotchas, error-handling conventions, constraints), pulled from the external system per `<hub>/specs/system/external-docs.md`, plus the in-hub hub-workflow entries in `<hub>/specs/system/decisions/` and `gotchas/`

## Writes (only with the user's answers — never fabricated)

The write targets follow the mode. **Internal mode** writes to the in-hub sinks below — a new entry
file for a decision or gotcha, an append to `glossary.md` ([hub.md §Entry sinks](../../mechanics/hub.md));
**external mode** captures the same entries in the external system per the `external-docs.md` prose,
except a hub-workflow decision or gotcha, which goes in-hub to `<hub>/specs/system/decisions/` or
`gotchas/` ([external-docs.md §The two seams](../../mechanics/external-docs.md)).

- A decision settled during the grill → a new entry in `decisions/` (internal) / a decision entry (external)
- A domain term that surfaced undefined → `glossary.md` (internal) / a glossary term (external)
- A trap the grill exposes → a new entry in `gotchas/` (internal) / a gotcha entry (external)

## Instructions

### 1. Load the context

Read the plan and the project's durable knowledge — decisions, glossary, gotchas, and error-handling
conventions. **Internal mode:** read every entry under `<DOCS_DIR>/architecture/decisions/` and
`gotchas/` (per [hub.md §Entry sinks](../../mechanics/hub.md)), plus whichever of `glossary.md` /
`error-handling.md` exist under `<DOCS_DIR>/architecture/`. An entry is superseded iff another entry's
first-body-line `**Supersedes:**` names it with no scope, which you only see by having read the whole
directory — so read all of it before grilling. **External mode:** pull the same knowledge from the external system per
`<hub>/specs/system/external-docs.md`, and read every in-hub hub-workflow entry under
`<hub>/specs/system/decisions/` and `gotchas/` (always-pull; if the external system is unreachable its
part of the lens is simply empty — do not fall back to any stale in-hub file).
These are the lens you grill against — the plan must be consistent with prior decisions and must not
silently re-open them.

### 2. Interrogate — one question at a time

Ask **a single, pointed question**, wait for the answer, then ask the next. Do not batch a wall of
questions. Each question should target a real weakness, drawn from:
- **Unstated assumptions** — what is the plan taking for granted that might not hold?
- **Edge cases & failure modes** — empty input, partial failure, retries, concurrency, idempotency.
- **Conflicts with a recorded decision (`decisions/`)** — does this contradict or quietly reverse a recorded decision?
- **Undefined vocabulary** — does the plan use a domain term not in `glossary.md`?
- **Known traps** — does it walk into something in `gotchas/`?
- **Constraint/layer violations** — does it put logic in the wrong layer or break a documented constraint?
- **Error-handling fit** — does it follow the convention in `error-handling.md`?

Stop when the plan's significant risks have been probed — not after a fixed count. Quality over volume.

### 3. Capture as you go

When an answer settles a real architectural choice, capture it as a decision (date, status, decision,
why, alternatives rejected). When a domain term surfaces that isn't defined, capture a glossary term.
When a trap is exposed, capture a gotcha. **Only record what the user actually decided or confirmed —
never invent a rationale.**

- **Internal mode:** create one new file per entry under `<DOCS_DIR>/architecture/decisions/` and
  `gotchas/`, named `<date>-grill-<slug>.md` per [hub.md §Entry sinks](../../mechanics/hub.md) — use the
  owning `<TASK-ID>` in place of `grill` when this grill runs inside a task. Append glossary terms to
  `glossary.md` under `<DOCS_DIR>/architecture/` as before — it is a single edited file, not a sink.
  Never edit an existing decision or gotcha entry — a supersession is a new entry naming the old one.
  If the target directory doesn't exist, note the decision/term in your summary instead and
  suggest running `/rig:docs-bootstrap` to seed it.
- **External mode:** route each entry by audience
  ([external-docs.md §The two seams](../../mechanics/external-docs.md)). A hub-workflow decision or
  gotcha is a new file under `<hub>/specs/system/decisions/` or `gotchas/`, named as in internal mode.
  Everything else is captured in the external system per the `external-docs.md` prose. If the prose
  doesn't document how to capture that kind of entry (or the system is unreachable), note it in your
  summary and surface the gap rather than writing it to any in-hub file.

### 4. Summarize

Report: the weaknesses found, how each was resolved (or that it's still open), and which doc entries
were added. If the plan changed materially, recommend updating the plan document before implementing.

## Completion

Tell the user the grill is done and what was captured. If the plan changed materially, suggest updating it before proceeding to the Change action via `/rig:work`.

## Guidance

- One question at a time — the back-and-forth is what produces signal.
- Grill the *plan*, not the person; the goal is a stronger approach, not a gotcha hunt.
- Never fabricate doc entries — the user leads on decisions and definitions, you scaffold.
- If the plan survives the grill cleanly, say so plainly — don't manufacture objections.
