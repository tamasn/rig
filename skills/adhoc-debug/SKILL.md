---
name: adhoc-debug
description: Systematically debug a failure by finding the root cause before fixing it. Hypothesis-driven loop with instrumentation and cleanup. Use when something is broken, failing, throwing, or behaving unexpectedly and the cause is not obvious.
argument-hint: "[what's broken]"
model: inherit
effort: high
---

# Systematic Debugging

Find and fix the root cause of a failure — without guessing-and-patching. Use for any non-obvious
bug: a failing test, an exception, wrong output, a flaky behavior.

The **investigation** (reproduce → hypothesize → instrument → confirm) is delegated to an Opus /
`high` subagent, whose isolated context absorbs the noisy instrumentation passes; the **fix** stays
in the main loop, gated by the Iron Law below.

## Iron Law

**NO FIX WITHOUT A CONFIRMED ROOT CAUSE.** The failure must be reproduced and the cause confirmed
from evidence before any code changes. This holds across the delegation boundary too: only fix once
the investigation subagent returns a **confirmed** cause with the evidence that proves it. A
"couldn't confirm" return means keep investigating — never guess. Common rationalizations that are
NOT acceptable:

| Excuse | Reality |
|--------|---------|
| "The fix is obvious, I'll just change it." | Obvious fixes to unconfirmed causes create new bugs and mask the real one. Confirm first. |
| "I don't have time to reproduce it." | An unverified fix you have to redo costs more time. Reproduce. |
| "The error message says exactly what's wrong." | The message names the symptom's location, not always the cause. Verify the chain. |
| "Adding logging is overkill here." | If the cause were truly certain you'd already have a repro proving it. Instrument. |

## Configuration

Read [config.md](../../mechanics/config.md) to resolve `<DOCS_DIR>` (used for the optional Gotchas step).
Read [delegation.md](../../core/delegation.md) only for the delegation rationale —
the actionable steps are inline below.

## Input

`$0` — optional description of what's broken. If omitted, ask the user for the symptom and how they hit it.

## Model and mode

This skill is `model: inherit` — triage, the fix, and discussion run at the **session model**; the
investigation pass is delegated to a subagent pinned to `opus` / `high`. Recommended session: plain
`opus`, so the in-loop fix reasoning is also strong.

## Instructions

### 0. Triage (main loop — skip the heavy loop for trivial bugs)

If the bug is genuinely trivial and the cause is *certain* (a typo, an obvious off-by-one you can see
in the diff), say so, fix it, verify, and skip delegation entirely. The loop below is for bugs whose
cause is **not** obvious. When unsure, run the loop — guessing is what this skill exists to prevent.

### 1. Scope (main loop)

Confirm the symptom and how it's triggered. If `$0` was omitted or vague, ask the user for the exact
failure and a trigger. Agree what "fixed" looks like.

**Model reminder (once per session).** From the running model (injected context, "You are powered
by…"), mapped onto `haiku < sonnet < opus`:
- if the session is **below `opus`**, emit one terse line: the investigation runs at Opus in the
  subagent, but the in-loop fix and regression-test design will run weaker — consider `/model opus`;
- if pinned to always-on `opus[1m]`, note the anti-pattern (§2).
Skip if neither holds. Debounce: skip if `<DOCS_DIR>/tasks/.scratch/.model-reminded` exists;
otherwise, if you emitted a line, create that flag (do not commit it).

### 2. Delegate the investigation (subagent)

Spawn one Agent (`subagent_type: "general-purpose"`, `model: opus`, `effort: high`) to run the
hypothesis-driven investigation and return a confirmed cause — no fix:

> You are the investigation pass of a debugging session. Find the **confirmed root cause** of a
> failure from evidence. Do NOT fix it. Do NOT guess. Your instrumentation noise stays in your
> context — only your conclusion returns.
>
> **Project root**: `<absolute path to project root>`
> **Symptom / trigger**: <paste the agreed symptom and how to reproduce it>
>
> 1. **Reproduce.** Establish a reliable reproduction before touching anything — prefer a failing
>    test that captures the symptom; otherwise an exact command/sequence that triggers it every time.
>    If you cannot reproduce it, stop and report that with what you tried — do not proceed.
> 2. **Hypothesize.** Write 3-5 falsifiable candidate root causes, ranked by likelihood.
> 3. **Instrument.** Add tagged diagnostic logging (`[DEBUG H1] …`, `[DEBUG H2] …`) where each
>    hypothesis would manifest. Re-run the repro and read the evidence. Gather data; do not fix.
> 4. **Confirm.** From the evidence, identify the actual cause. If no hypothesis holds, form new ones
>    (back to step 2) — never fall back to guessing.
> 5. **Clean up your instrumentation.** Remove every `[DEBUG …]` log and scratch change you added, so
>    the working tree is clean for the fix step. (The fix happens in the main loop, not here.)
> 6. Return: the **reliable reproduction** (the failing test or exact command), the **confirmed root
>    cause** stated explicitly, the **evidence** that proves it, and a **reference index** — the
>    files / symbols / call chain involved (where the fix will land and where a regression test
>    belongs). If you could not confirm a cause, say so and report the leading hypotheses and what
>    evidence is still missing.
> 7. DO NOT FIX THE BUG. DO NOT leave instrumentation behind.

### 3. Fix and verify (main loop — Iron Law gate)

**Gate:** proceed only if the subagent returned a *confirmed* cause with evidence. If it returned
"couldn't confirm", do not guess — work with the user on a trigger or re-delegate with new
information.

1. **Fix at the source**, not the symptom. If the real fix is large or risky, describe it and confirm
   the approach with the user before sweeping changes.
2. **Regression-test.** Confirm the repro now passes. Turn the reproduction into a permanent test so
   the bug cannot silently return (a real test that exercises the code path — not a fake test that
   passes without testing it).
3. **Confirm cleanliness.** The diff should contain only the fix and the regression test — no stray
   `[DEBUG …]` logs. If any instrumentation survived the handoff, remove it.

### 4. Capture the trap (optional, offered)

If the root cause was a **non-obvious trap** — a silent behavior, a plausible-but-wrong assumption an
agent would naturally make — offer to record it as a new entry file
`<DOCS_DIR>/architecture/gotchas/<date>-<WRITER>-<slug>.md` (per
[hub.md §Entry sinks](../../mechanics/hub.md); if that directory exists), where `<WRITER>` is the task ID
if this debug was promoted to a task, else `debug`. In external mode
([external-docs.md §The two seams](../../mechanics/external-docs.md)), a trap about the hub workflow itself
goes to `<hub>/specs/system/gotchas/` instead, and any other trap to the external system per its
`external-docs.md` prose. Never fabricate; only record what the investigation actually proved.

### 5. Documentation drift gate

Check whether the fix reveals any drift in the durable architecture docs (`<DOCS_DIR>/architecture/`).
If drift exists, queue it as a deferred step in the task doc (`## Deferred`) or record it in
`## Learnings` for Close to promote to the architecture doc ([knowledge.md §Capture](../../core/knowledge.md)).
If no drift exists, include the no-op reason in the completion summary.

## Completion

Summarize: the confirmed root cause, the fix, and the regression test added.

If a task doc was promoted, the investigation (Gather) and the fix + regression test (Change) are
already done — so record the repro / root cause / fix into the task's `## Changes`, set `Phase: review`
on the `summary.md`, then hand off to `/rig:work`. The driver resumes at the always-isolated **Review** of
the applied diff rather than re-running Gather/Change. If no task doc was promoted, the fix is ready to
commit directly.

## Guidance

- The discipline is the point: evidence before edits, cause before fix — across the delegation
  boundary as much as within it.
- The investigation subagent gathers and removes its own instrumentation; the main loop owns the fix.
- A reproduction that becomes a test is worth more than the fix itself.
- If the fix is part of a tracked task, record the reproduction, confirmed root cause, instrumentation
  used, and fix in the task's `## Changes`. Durable learnings go to `## Learnings`, which Close
  promotes to their homes ([loop.md §Close](../../core/loop.md)).
