---
name: handoff
description: Compact the current conversation into an ephemeral handoff document (written to the OS temp dir, never committed) so a fresh session can resume the work. Produces a paste-ready addendum for the next session's opening prompt.
argument-hint: "[what the next session will focus on]"
model: sonnet
effort: low
---

# Session Handoff

Compress the current conversation into a handoff document so a fresh session — yours later, or
another agent — can pick the work up without re-deriving context. The document lives in an
**ephemeral location** and is **never committed** unless the user explicitly asks.

## Input

`$0` — optional description of what the next session will focus on. If given, tailor the document and
the recommended next step to it. If absent, summarise the work as it currently stands.

## Where to write it

Write to the OS temporary directory, **never inside the hub**, so the file can never be
accidentally committed:

- Resolve the temp dir: `${TMPDIR:-/tmp}` on macOS/Linux (macOS sets a per-user `$TMPDIR`). Use an
  **absolute** path.
- Filename: `handoff-<slug>-$(date +%Y%m%d-%H%M).md`, where `<slug>` comes from the active task ID
  or the topic. The user may pass an explicit path instead.

**Do not put the handoff in the repo unless the user explicitly asks.** If they do: warn that a file
inside the working tree is trackable, prefer a gitignored path (e.g. `<DOCS_DIR>/tasks/.scratch/`),
and confirm the path before writing. The handoff is throwaway working state, not durable documentation
— durable decisions belong in committed task docs / architecture docs, not here.

> **Why durable docs, not a chain of handoffs.** Summarize-and-continue is a pragmatic way to fit a
> filling window, not a proven quality-preserver: there is no independent measurement that compaction
> recovers output quality, and information loss plausibly accumulates across repeated
> compactions (see the context-window management guide in `<DOCS_DIR>/design-documents/`,
> F11). So minimize how often work relies on a long chain of handoffs — prefer a fresh session that
> reads the committed task/architecture docs, and keep anything load-bearing anchored in those
> committed artifacts (referenced by path in §4/§7), never only in this file.

## Document structure

Write these sections, in this order. Keep the whole thing skimmable in one pass.

### 1. Paste-into-next-session addendum (top of file)

A fenced block the user copies verbatim into the **opening prompt** of the next session. It must
reference the handoff file by absolute path so the new agent reads the full document, then state the
focus and the entry point:

````
```
Resuming a previous session. First, read the handoff at:
  <ABSOLUTE_PATH_TO_THIS_FILE>
Focus for this session: <one line — from $0 if provided, else the open thread>.
Suggested entry point: <the single recommended command from §6, or "none — start by reading the handoff">.
```
````

This is the deliverable the user asked for — make it self-contained, since the user pastes it before
the new agent has any context.

### 2. Goal

What we are ultimately trying to achieve. One short paragraph.

### 3. State

What is done, what is in progress, what is left. Bullet points. Be honest about half-finished work
and anything verified vs. assumed.

### 4. Key decisions & constraints

Decisions made and constraints discovered **during this conversation that are not already written
down elsewhere**. Reference committed artifacts by path/URL rather than restating them (see Rules).

### 5. Open questions / blockers

Unresolved questions, blockers, and anything waiting on the user or an external system.

### 6. Recommended next step

A single concrete entry point into **this repo's workflow** — not a generic list of skills. Read the
current state and name the one command that fits:

- **Active task** → `/rig:work` to resume the loop from the task's current `Phase` field in `summary.md`,
  or `/rig:hub-sync` first if inside a `project-hub`.
- **Nothing structured yet** → `/rig:work` to start; the loop promotes to a tracked task automatically on
  the first edit (see [loop.md](../../core/loop.md)).

Only reference skills that actually exist in this skill set; never invent commands. If no skill
cleanly applies, say so and describe the next action in plain words.

### 7. Artifacts & references

Branch, task directory path, PR/issue URLs, and the key files touched — by path or URL. Do not paste
file contents or diffs; point to them.

## Rules

- **Do not duplicate** content already captured in committed artifacts — task `summary.md`
  (`## Context`, `## Changes`, `## Learnings`), ADRs, PRDs, issues, commits, diffs. Reference them
  by path or URL. The handoff is the connective tissue between those, not a copy of them.
- **Redact secrets** — API keys, tokens, passwords, and PII must not appear in the document.
- **Ephemeral by default** — temp dir, never committed, no `<DOCS_DIR>/registry.md` updates, no task
  status changes. This skill only writes the handoff file.

## Completion

Tell the user the absolute path of the handoff file and show the paste-block (§1) inline so they can
copy it straight into the next session without opening the file.
