---
name: brainstorm
description: Act as a product manager brainstorming a new idea with the user — interrogate it one question at a time, research prior art and best practices, hunt for holes and risks, then scope it (same-session change | single task | full feature) and hand off to the right intake verb. Use to turn a raw idea into a scoped, de-risked plan.
argument-hint: "[idea description]"
model: inherit
effort: high
---

# Brainstorm the Idea

Act as a product manager thinking through a new idea *with* the user. Start from a description —
detailed or vague — and build it into a scoped, de-risked plan through conversation and research: ask
many questions, find prior art and best practices, expose holes and risks, then decide how big the
work really is and route it to the right unit of work. This is `/rig:grill`'s front half (elicitation,
research, hole-finding), except it **builds** the plan instead of critiquing an existing one, and ends
by **scoping and handing off** — it does not own a workflow.

## Model and mode

This skill is `model: inherit` — the interactive PM conversation (scope, questioning, hole-hunting,
routing) runs at the **session model** (recommended: plain `opus`, to match the depth `/rig:grill` needs);
the read/scan-heavy **research** is delegated to sub-agents — `Explore` at `haiku`/`medium` for
read-only lookups, `general-purpose` at `sonnet`/`medium` for prior-art synthesis that needs
reasoning (`always-on.md` §Delegation). The research sweep is the delegated bulk; only distilled
findings return to the main loop.

## Configuration

Read [config.md](../../mechanics/config.md) to resolve `<DOCS_DIR>`.

Then detect the hub's **documentation mode** per [external-docs.md](../../mechanics/external-docs.md): if
`<hub>/specs/system/external-docs.md` is present the hub is in **external** mode, otherwise
**internal**. This gates every durable-doc read and capture below. In external mode the in-hub
`decisions/` / `gotchas/` entry directories ([hub.md §Entry sinks](../../mechanics/hub.md)) and
`glossary.md` are ignored for content, except the hub-workflow entries under `<hub>/specs/system/`
([external-docs.md §The two seams](../../mechanics/external-docs.md)); you read and write all other
durable docs in the external system per the `external-docs.md` prose (always-pull, no in-hub fallback).

The hand-off targets are the intake verbs (/rig:task, /rig:task-draft, /rig:feature-kickoff, /rig:from-feature-step)
into, and [features.md](../../mechanics/features.md) for the single-task-vs-feature test.

## Input

`$0` — a description of the idea, anywhere from a one-line hunch to a detailed spec. If omitted, ask
the user what they want to brainstorm.

## Reads

- The idea under discussion.
- The [registry](../../mechanics/registry.md) — `<DOCS_DIR>/registry.md`, or `<hub>/specs/registry.md` in a
  hub — to see whether a feature or active task already owns this concern.
- **Internal mode:** every entry under `<DOCS_DIR>/architecture/decisions/` and `gotchas/` (per
  [hub.md §Entry sinks](../../mechanics/hub.md)), plus `glossary.md` and `error-handling.md` (whichever
  exist), and `<DOCS_DIR>/architecture/` more broadly for constraints/intent.
- **External mode:** the same durable knowledge, pulled from the external system per
  `<hub>/specs/system/external-docs.md`, plus the in-hub hub-workflow entries in
  `<hub>/specs/system/decisions/` and `gotchas/`.

## Writes (only with the user's answers — never fabricated)

The write targets follow the mode. **Internal mode** writes to the in-hub sinks below — a new entry
file for a decision or gotcha, an append to `glossary.md` ([hub.md §Entry sinks](../../mechanics/hub.md));
**external mode** captures the same entries in the external system per the `external-docs.md` prose,
except a hub-workflow decision or gotcha, which goes in-hub to `<hub>/specs/system/decisions/` or
`gotchas/` ([external-docs.md §The two seams](../../mechanics/external-docs.md)).

- A decision settled during the brainstorm → a new entry in `decisions/` (internal) / a decision entry (external)
- A domain term that surfaced undefined → `glossary.md` (internal) / a glossary term (external)
- A trap the brainstorm exposes → a new entry in `gotchas/` (internal) / a gotcha entry (external)

This skill does **not** create task or feature documents — that is the intake verbs' job (step 7). It
only captures durable knowledge, exactly as `/rig:grill` does.

## Instructions

### 1. Load the lens

Read the project's durable knowledge (decisions, glossary, gotchas, error-handling) mode-gated, and
skim `<DOCS_DIR>/architecture/` for constraints and intent. Then read the registry: if a feature or
active task already owns this concern, **surface it and offer to resume** (`/rig:work <TASK-ID>`) rather
than brainstorming a duplicate. These docs are the lens — the idea must fit the project's reality and
must not silently re-open a recorded decision.

### 2. Research — delegated, concurrent

Before interrogating, ground the idea in what already exists. **Spawn sub-agents in one message** (so
they run concurrently) to investigate independent angles — e.g. existing/competing products, prior
art, established best practices, and common pitfalls for this kind of idea. Use `subagent_type:
Explore` (`haiku`/`medium`) for read-only lookups; use a `general-purpose` agent (`sonnet`/`medium`)
for prior-art synthesis that needs reasoning. The agents use `WebSearch`/`WebFetch` and return
**distilled findings, not raw dumps**. Fold the findings into the questioning below — they
are where many of the sharpest questions and risks come from.

### 3. Interrogate — one question at a time

Ask **a single, pointed question**, wait for the answer, then ask the next. Do not batch a wall of
questions. Ask **as many as it takes** — err toward more; the back-and-forth is the point. Cover:

- **The real problem** — what problem does this solve, and who actually has it? Is the idea the
  solution, or a solution looking for a problem?
- **Goals & success criteria** — what does "done well" look like? How would you know it worked?
- **Scope & non-goals** — what is explicitly in, and what is deliberately out (for now)?
- **Users & workflow** — who uses it, in what context, and what do they do today instead?
- **Constraints & dependencies** — technical, product, time, existing systems it must fit.
- **Unknowns & assumptions** — what is the idea taking for granted that might not hold?

Let the research findings and the durable-knowledge lens drive the pointed questions.

### 4. Hunt for holes & risks

Actively probe for weaknesses — inconsistencies, unstated assumptions, edge and failure cases, and
places the idea conflicts with a recorded decision or walks into a known gotcha. Explicitly flag
anything that hits a **hard-escalation floor** (irreversible or externally visible → stop):
auth/permissions/security/privacy/billing/payments, DB migrations/schema/data changes, public API or
persistence contracts, deploys/queues/jobs/external integrations, or cross-repo coordination. Hitting
one of these is itself a signal that the work is bigger and riskier than it first looked — carry it
into the scoping decision.

### 5. Capture as you go

When an answer settles a real product/architectural choice, capture it as a decision (date, status,
decision, why, alternatives rejected). When a domain term surfaces that isn't defined, capture a
glossary term. When a trap is exposed, capture a gotcha. **Only record what the user actually decided
or confirmed — never invent a rationale.**

- **Internal mode:** create one new file per entry under `<DOCS_DIR>/architecture/decisions/` and
  `gotchas/`, named `<date>-brainstorm-<slug>.md` per [hub.md §Entry sinks](../../mechanics/hub.md) — use
  the owning `<TASK-ID>` in place of `brainstorm` when this brainstorm runs inside a task. Append
  glossary terms to `glossary.md` under `<DOCS_DIR>/architecture/` as before — it is a single edited
  file, not a sink. Never edit an existing decision or gotcha entry — a supersession is a new entry
  naming the old one. If the target directory doesn't exist, note the decision/term in your
  summary instead and suggest running `/rig:docs-bootstrap` to seed it.
- **External mode:** route each entry by audience
  ([external-docs.md §The two seams](../../mechanics/external-docs.md)). A hub-workflow decision or
  gotcha is a new file under `<hub>/specs/system/decisions/` or `gotchas/`, named as in internal mode.
  Everything else is captured in the external system per the `external-docs.md` prose. If the prose
  doesn't document how to capture that kind of entry (or the system is unreachable), note it in your
  summary and surface the gap rather than writing it to any in-hub file.

### 6. Scope it

Decide how big the work really is, using the existing cascade:

1. **Same-session change vs a tracked task** — does the work project any repo edit, durable learning,
   or multi-session effort ([loop.md §Intake](../../core/loop.md))? If not, it can stay
   ad-hoc — just do it in chat and let `/rig:work` auto-promote only if a trigger later fires.
2. **Single task vs feature** — a goal one task delivers is a single task; otherwise it is a
   **feature** ([features.md](../../mechanics/features.md)).

State the recommended tier and the reasoning (including any floor items from step 4 that push it up).

### 7. Confirm & hand off

Present the scoped plan and the recommended tier, then use `AskUserQuestion` to confirm the tier, in
the approval form of [loop.md §The loop](../../core/loop.md), and invoke the matching verb:

- **(a) Same-session change** → recommend proceeding in chat; `/rig:work` auto-promotes if a trigger
  fires. Offer `/rig:task` if the user wants it tracked immediately.
- **(b) Single task** → hand off to `/rig:task` (it seeds `## Context` straight from this conversation) —
  or `/rig:task-draft` if the user prefers to author the spec in an editor.
- **(c) Feature** → hand off to `/rig:feature-kickoff`, which also drafts a feature whose roadmap is
  still fuzzy; optionally kick the first step with `/rig:from-feature-step`.

For a non-trivial idea, offer to run `/rig:grill` on the resulting plan first — brainstorm builds it,
grill stress-tests it — before the intake verb.

## Completion

Summarize: the problem and who has it, which questions were resolved and which remain open, the risks
found (and any floor items), the key research findings, which durable-doc entries were captured, and
the chosen route with the verb invoked or recommended.

## Guidance

- One question at a time — the back-and-forth is what produces signal.
- Brainstorm the *idea*, not the person; the goal is a stronger, better-scoped idea.
- Never fabricate doc entries — the user leads on decisions and definitions, you scaffold.
- If the idea arrives already well-formed, say so and route quickly — don't manufacture questions.
- Keep the raw research out of the main context: delegate it to sub-agents that return summaries.
- Don't create task/feature docs yourself — hand off to the intake verb, which owns scaffolding.
