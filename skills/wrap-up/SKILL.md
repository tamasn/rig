---
name: wrap-up
description: Review the session before it closes for outstanding work and for information that would be lost, then route every item to the verb or sink that already owns it — one ranked plan, one confirmation, then execution. Use when the user is closing a session, says they are done for now or for today, asks what they might be forgetting, or wants loose ends tied off. Generic — works with or without a hub, and needs no active task.
argument-hint: "[what to focus the sweep on]"
model: opus
effort: high
---

# Wrap Up

Close a session without losing what it produced.

This verb **detects, classifies, ranks, routes, and reports**. It owns no sink and writes no
summary of the session: every item either reaches the place that already owns that kind of thing,
or is dropped on the record. A second sink for session knowledge is the failure this verb exists
to avoid, not a feature it may grow.

Not part of the task loop — it sets no `Phase`, promotes nothing, closes nothing. Where a loop verb
owns an item, it hands off to that verb.

## Input

`$0` — an optional focus ("just the git state", "the auth decisions"). It narrows what is
*reported*, never what is *swept*: the sweep in §1 runs whole every time, because an item the user
did not think to name is the one most likely to be lost.

## 1. Detect

Two surfaces. Both run on every invocation; neither is conditional on what the other found.

### The conversation

Read this session for:

- Decisions reached in discussion and not yet written anywhere.
- Constraints, traps, and domain terms learned by hitting them.
- Statements of intent — "next I'll…", "we should also…", "remind me to…".
- Questions asked of the user that were never answered.
- Findings flagged as out of scope that were never given an owner.
- Corrections the user made to how the work should be done.

State plainly in the report that this surface covers only what is still in context. Anything
compacted away is already gone, and the sweep below is what recovers its traces.

### The mechanical sweep

Read-only throughout, and all of it every time.

1. **Locate the trees.** `git rev-parse --show-toplevel`, then walk up for the hub per
   [hub.md §Locating the hub](../../mechanics/hub.md). Where no hub is found, surface that and sweep
   the one tree: this verb adopts nothing and improvises no layout, so it does not stop there.
2. **The clones, where there is a hub**: run [`hub-sync`](../hub-sync/SKILL.md) and carry its
   report in as findings. That verb owns this snapshot; never re-derive it here. A manifest repo
   whose clone its report cannot reach is carried in by name, never as a silent skip. **Decline any
   write it offers** — an unlanded close it surfaces is a finding here and is executed in §4 after
   the §3 confirmation, never from inside the sweep. Its ahead/behind figures carry the same
   no-fetch caveat as step 3.
3. **Every tree step 2's loop does not reach** — the hub's own tree, which is not a `mani.yaml`
   project; any linked worktree, which `mani` never touches
   ([hub.md §Worktrees](../../mechanics/hub.md)); and the single tree when there is no hub at all.
   Find the worktrees with `git -C <tree> worktree list` run for **every** tree reached so far, the
   step-2 clones included, because a worktree is created off its clone and no manifest entry names
   it. Any member of a set reports the whole set, so dedupe by path. Then run these three against
   **this step's trees only** — never against a step-2 clone, whose state that step already owns —
   and always by path, never from whatever directory the session happens to sit in:
   `git -C <tree> status --porcelain` for uncommitted work; `git -C <tree> rev-parse --abbrev-ref
   HEAD` for the branch it actually sits on, where a literal `HEAD` means a detached tree and is
   itself a finding; and `git -C <tree> rev-list --left-right --count @{u}...HEAD` for the counts —
   right-hand figure unpushed commits, left-hand figure commits behind **as of the last fetch**,
   since this sweep performs no fetch and is not a freshness check. That last command has several
   failure modes and every one of them is a finding, not an error to report as one. Two are common:
   `no upstream configured for branch` means git cannot say what on that branch is unpushed, which
   makes the tree something to check by hand rather than a branch proven to exist only here; and
   `HEAD does not point to a branch` is the detached tree already found above.
4. **Session leftovers**: unfinished todo items; background shells still running; debug
   instrumentation added during the session; files written to the scratchpad or a temp path that
   something durable now depends on.
5. **Captured-knowledge drift**, where the repo is attached to an external knowledge system and its
   check verb is installed — run that verb's read-only check and carry its report in as findings.
   For tech-brain that is `tb-reflect --check`.

An empty sweep result is a finding to interrogate — which locations were actually enumerated — and
never reported as absence.

## 2. Classify and rank

Every item gets exactly one kind, and each kind has exactly one default action. An item that fits
none is reported as unclassified with what is known about it; it is never dropped for not fitting.

| Kind | Default action |
|---|---|
| **Durable fact** — a decision, a trap, a constraint, a term | the sink that owns that fact: an active task's `## Learnings` for promotion at close ([knowledge.md](../../core/knowledge.md)); the external knowledge system's own record verb where the repo is attached; a memory file per the harness's memory instructions when the fact is about the user or their standing intent; the repo's own docs when it is internal to one repo |
| **Situational resume state** — what a fresh session needs to continue | [`handoff`](../handoff/SKILL.md) |
| **Pending mechanical obligation** — uncommitted or unpushed work, a task to close via `/rig:task-done` (one whose Propagate is done, [loop.md §The loop](../../core/loop.md)), an unopened PR, instrumentation still in the tree, a `Landed:` to flip | run it in this session |
| **Next-session work** — anything needing its own loop | an inline pasteable prompt **and** a work chip; a time-based one gets a schedule instead of a chip |
| **Explicitly dropped** | named in the report, written nowhere |

Rank every item by what losing it would cost:

- **lost-forever** — exists only in this context window.
- **recoverable** — reconstructable from git, a PR, or a doc, at some cost.
- **already recorded** — verify it is genuinely in the sink, cite where, and skip it.

Verify the "already recorded" tier by reading the sink, not by recalling that it was written. This
is what makes a second `wrap-up` in one session cheap instead of a re-interrogation.

## 3. Plan, once

Print one table in chat: item, kind, severity, default action, and the exact target — a path, a
verb name, a chip title, or a schedule. Then take one confirmation for the whole table, in the
approval form of [loop.md §The loop](../../core/loop.md).

Nothing from §4 runs before that confirmation, and the plan shown is the plan executed: an item
whose action changes after approval goes back to the user, it does not quietly change.

A long table still prints whole: no row is folded into a count.

## 4. Execute

In this order, and single-actor throughout ([git.md §Concurrency](../../core/git.md)):

1. **Durable writes**, sequentially, one at a time. Where the plan's target is a path — a task's
   `## Learnings`, a memory file, a repo doc — write it here. Where the target is a verb, hand off
   from **this** session, not from a sub-agent, for two reasons that between them cover every verb
   this table can name: a verb that commits (`/rig:task-done`, `/rig:task-abandon`, a record verb that
   opens a PR) is out of a sub-agent's reach, which runs no git state change
   ([delegation.md](../../core/delegation.md)); and a verb whose input *is* this conversation
   (`handoff`) has nothing to work from in a sub-agent, which cannot see it. Delegate a hand-off
   only to a verb that trips neither — none does today. Never slash-invoke a verb from inside a
   sub-agent, never let a sub-agent stand in for the approval §3 obtained, and hand off to a
   terminal loop verb explicitly rather than relying on it to trigger itself. `/rig:task-done` alone
   waits for step 3.
2. **Mechanical obligations.** Only bounded ones belong here: a single command, one file write, a
   commit, a push, removing instrumentation. Anything needing a Gather–Change–Review pass is
   next-session work no matter how small it looks — this verb must not recurse into the loop it is
   wrapping up.
3. **Commit and push**, per approved line item, per tree, under that tree's own policy
   ([git.md §Propagation policy](../../core/git.md)). Then hand each task the plan routes to
   `/rig:task-done` to it, and push what it commits.
4. **Chips and schedules, last**, so their prompts can cite what actually landed. For every
   next-session item, emit the prompt inline in a fenced block. Then carry it: a plain item becomes
   a work chip via `spawn_task` (`cwd` = the repo the work belongs in); an item the plan marked
   time-based goes to the harness's own scheduling tool instead, and where the harness offers none
   it stays a chip whose prompt states when to run it. The inline prompt is emitted
   unconditionally — the chip tool is absent in some clients and unreliable under remote control,
   so the fenced block is the deliverable and the chip or schedule is the convenience. Either
   prompt is production text: verify every claim in it, and make it self-contained. A next-step
   prompt that `/rig:task-done` emitted in step 3 ([features.md §Task linking](../../mechanics/features.md))
   is carried here verbatim in a fenced block, with no second chip: text printed before later
   tool calls can go unseen.

Chips here are per-item rows of the §3 table and ride its one confirmation. This verb never
drains its findings into a queue wholesale. That shape was considered and rejected once already,
as a queue whose backlog nobody is accountable for.

## Rules

- **Everything emitted is a command to run**, never a description of a hazard. A carry-forward note
  written as prose does not fire; it has failed to fire three times in this corpus's own history.
- **Redact secrets** — API keys, tokens, passwords, PII — from every written artifact, chip prompt,
  and report line. This applies on every path, under every classification, always. It is never
  reached through a branch.
- **Never invent an item.** A durable fact is captured only as the session actually produced it; a
  rationale nobody stated is not written down.
- **Never silently fix or queue** something the sweep surfaced outside the session's scope: it is
  reported, and the user decides.
- **Read a sink before claiming an item is in it.**

## Completion

Report, in one pass:

- What was written, by path.
- What was run, and its result.
- What became a chip, with the chip title and whether the chip tool actually accepted it.
- What was dropped, by name.
- What could **not** be recovered — context compacted away, a clone that could not be reached, a
  check verb that was not installed. Absence of a finding is never reported as absence of the
  thing.

A sweep that enumerated its locations and found nothing, with a conversation that produced nothing,
is a quiet session: say so in one line and stop, no ceremony. A sweep that enumerated *nothing* is
not that — it is §1's finding, and it is reported as one.
