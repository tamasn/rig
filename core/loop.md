# The Task Loop

A **task** is one unit of tracked work: one repo, one branch (when its policy branches), one
close. This file is mandatory preload at task start, together with `delegation.md`. Open the
other core files at their trigger points: `git.md` before the first git operation,
`review.md` on entering Review, `knowledge.md` on entering Gather and at Close.

## Task state

A task is one committed directory `<DOCS_DIR>/tasks/<TASK-ID>/` holding a single
`summary.md`. Frontmatter is YAML-fenced (`---` above and below) with single-line plain
scalars — the fences are load-bearing, not decoration: `tools/docs-audit.sh` reads the
fields through them and reports an unfenced record as having no fields at all. The column
alignment below is illustrative only; write one space after each colon.

```
---
ID:        <PREFIX>-<12 hex>        (mechanics/ids.md — generated, never model-invented)
Slug:      <permanent, stored at creation, never re-derived>
Source:    chat | doc | ticket:<KEY> | feature-step:<FEAT-ID>#<STEP-ID> | debug
Feature:   <FEAT-ID or empty>
Scope:     <area> — <keywords>
Summary:   <one line>
Author:    <set once, never changed>
Phase:     gather | change | review | propagate | close
Status:    draft | active | done | abandoned
Landed:                             (empty until Close writes it — propagation axis,
                                     independent of Status; value set in Close)
Branch:    <branch name>            (written at branch cut — omit under a direct policy)
PR:        <url>                    (written when the PR opens; the registry's PR field
                                     denormalizes from here — omit under a direct policy)
Propagation: <optional per-task policy override — core/git.md cascade; omit to inherit>
Created:   <YYYY-MM-DD>
StartSha:  <landing-tree HEAD at promotion>
EndSha:    (empty until Close writes it)
---
```

Body sections: `## Context`, `## Changes` (plan and running notes), `## Deferred`,
`## Learnings`. `Phase` is the resume pointer: any machine or session reads `summary.md` and
continues. Supervision modes are defined in §The loop below; they are session-ephemeral
and never written to the doc.

**Task directories are permanent.** They are never deleted; they are the durable record and
the home of deferred findings. Their IDs make them addressable forever. A summary records
what was true at its `StartSha`, so **a bulk sweep never edits `tasks/` or
`design-documents/`** — retarget a moved link there only where a real target exists, and
classify what stays dead by provenance (dead before this change, or introduced by it),
never by whether it is dead now.

## Intake

Three verbs, one promotion procedure:

- `/rig:task` — promote the current conversation.
- `/rig:task-draft` — seed a `Status: draft` summary for a brief authored outside the session;
  promotion completes when work starts.
- `/rig:from-feature-step` — intake from a feature roadmap step (any number of repos); `Source`
  carries `feature-step:<FEAT-ID>#<STEP-ID>` and the feature doc links back.

**Promotion** fires on the first repo edit, the first durable learning, or when the work is
projected to span sessions. Before it, nothing is registered, branched, or committed (the
draft gate). Promotion, in order:

1. Resolve the landing tree and its propagation policy (`git.md`); verify the current
   branch **before** stamping anything.
2. Mint the ID and derive the slug once (`mechanics/ids.md`); store both. When the policy
   branches, the slug is the branch name and is collision-checked first (§Branch naming).
3. Stamp `StartSha` = landing-tree HEAD, resolved with `git -C <landing-tree>` — never the
   hub's HEAD for a clone task.
4. Search the backlog for open deferred items matching the new task's scope and offer them:
   "N open items touch this area — fold any in?" (`knowledge.md`).
5. Write `summary.md`, register the task in the repo's registry, and, if the policy
   branches, create the branch and write `Branch:`.
6. Commit the task doc to the hub: `docs(<TASK-ID>): open task — <slug>`. This is
   bookkeeping commit 1 of 2.

## The loop

**Gather → Change → Review**, repeated per unit of work; **Propagate → Close** once.

**Supervision** — two modes, session-ephemeral: `supervised` (the default) makes the
Gather→Change boundary a gate: before the first edit the plan names, print the unit's plan in
full in chat — the newest block of `## Changes`, from its opening `Plan (` line to the
section's end — and in the same message ask a brief `AskUserQuestion` headed `Plan gate`
naming the task. A summary, a pointer to `summary.md`, or an option `preview` (unrendered in
the Code tab) is not a plan shown. Unenforced. Loop telemetry counts answered gates as the supervision mode. `auto`
(explicit, per session) runs without pausing between units but never skips the
structural-findings list, the verification gate, or a stop `git.md` names.

**Approval form**, for any dialog: it renders no formatting, so structured content is printed
in chat first — a table when it spans several aspects, a nested list for an action plan of
edits — and each question is brief and names the part it refers to. Every dialog carries
one option `Plan not shown`, in a question with room (a displaced direction rides the
free-text answer): on it, discard the dialog's answers, re-send the content as a turn-ending
message's last text, and take the typed reply as the answer, re-asking in text what it leaves
open. Content needing no structure goes in the question text.

- **Gather** — read what the change needs: the sinks first (`knowledge.md`), then code and
  docs. Delegate bulk reading (`delegation.md`). New information that invalidates gathered
  context re-enters Gather at any time.
- **Change** — plan in `## Changes`, each unit's plan opened by a `Plan (` line, then edit. Small commits where `git.md` puts them, message
  `<type>(<scope>): <subject>` (`feat`/`fix`/`docs`/`test`/`refactor`/`chore`). In the hub
  the scope is the `<TASK-ID>`. Elsewhere it follows the repo's own convention (its recent
  `git log`), else an area (`feat(tools)`) or none — never a hub ID (`mechanics/ids.md`
  §Display). Verify as
  you go: run the build/tests the repo defines. A bulk generator runs dry first and one
  generated artifact is read end to end before `--apply` — its failure mode is a plausible
  artifact, not an error (anchor frontmatter patterns with `[ \t]*`; `\s*` spans the
  newline of an empty field and captures the next one). An empty search result is reported
  as unverified, never as absence. After 2 consecutive fix-verify failures on the same
  problem, hand the cycle to a sub-agent (`delegation.md`).
- **Review** — every change is reviewed before it lands; procedure and scope tiers in
  `review.md`. Findings are triaged there; structural findings go to the user.
- **Propagate** — land the change per the tree's policy (`git.md`): land `direct` commits,
  or open the PR (no hub ID or other pointer to hub-side state in its title or body, `mechanics/ids.md`
  §Display) and record its URL in `PR:`. When the task's landing trees resolve to
  different policies, the `direct`-tree record of the PR-borne change waits for the merge
  (`git.md` §Propagation policy). The verification gate (build + test, blocking) guards the push on every
  policy. Update secondary surfaces per the single-home rule: move a value, or write a
  description plus a pointer — never a copy.
- **Close** — see below.

In-scope follow-up discovered mid-task goes to `## Deferred` **at the moment of discovery**,
one bullet each, `- [open] …` or `- [closed] …` (the status grammar `close-check.sh` and
`backlog.sh` read). The first line is a self-contained summary; detail goes on continuation
lines, because the derived backlog indexes that line alone. An item deferring to a known
step or feature names that ID on the first line — a pointer on a continuation line is
unreachable at intake. Out-of-scope discoveries are flagged to the user, not
silently queued and not silently fixed.

## Close

`/rig:task-done` (work finished) or `/rig:task-abandon` (work stopped; record why). The task
lifecycle is independent of the PR lifecycle — close when the work is done, even if the PR
waits for review.

1. Write `EndSha`: branch head under a branching policy; the pushed landing commit under
   `direct`.
2. Promote durable learnings from `## Learnings` to their homes (`knowledge.md`) — or record
   explicitly that there are none. In external mode, each entry goes to its audience's sink
   (`mechanics/external-docs.md` §The two seams); an external capture PR merges only after
   the original PR merges.
3. Scan the finished task for process failures — a defect an earlier phase should have
   caught — and record the root cause plus the prevention rule with the learnings.
4. Confirm every `## Deferred` item has a status and a self-contained first line
   (`close-check.sh` verifies both; open items surface via the backlog index — nothing is
   lost by closing).
5. Set `Status: done` (or `abandoned`), `Phase: close`, and `Landed:` — the push date
   under `direct`, `pending` while a PR is unmerged. Commit: `docs(<TASK-ID>): close — <slug>`. Bookkeeping commit 2 of 2.
6. `tools/close-check.sh` verifies the close: EndSha present and, under `direct`, reachable
   from the pushed base; on a done task under a branching policy, `Branch:` set (and `PR:`
   under `pr`), since without them git cannot find the task; learnings promoted or declared none; deferred items all carry a
   status. It fails loudly, and the claim is wired, not prose: the hub's close guard —
   PreToolUse and git pre-commit — denies any commit whose staged summary flips `Status:`
   to `done`/`abandoned` unless this check passes on the staged content (installed with the
   registry guard, `project-bootstrap/install-registry-guard.sh`).

`Landed:` is flipped to the merge date by the sit-down check (`git.md`) when the PR is
observed merged. A closed-but-unlanded task is visible in the registry, never lied about.

**Ceremony budget: two bookkeeping commits per task** — promotion and close. Bookkeeping
means frontmatter-only edits: phase and status transitions between those two fold into the
next substantive commit, never commits of their own. Task-doc **body** content — the plan,
deferred items recorded at discovery, running notes — is substantive in its own tree and
commits as `docs(<TASK-ID>): …` when written: a hub-hosted task has no other commit for it
to ride, and the sit-down protocol's push-promptly rule wins over holding content for
close.

## Referring to things

Refer to tasks, features, and steps by slug and ID together, in the display form
`mechanics/ids.md` §Display owns; outside the hub no hub ID or other pointer to hub-side state
appears (same section). A user's slug reference that resolves ambiguously is asked about, never
guessed (`mechanics/ids.md`).

## Branch naming

When the policy branches, the branch name is the task's slug. Before storing the slug,
promotion checks it against the landing tree's local and remote branches —
`refs/heads/<slug>`, plus any `refs/heads/<slug>/…`, which also blocks the name
(`git for-each-ref refs/heads/<slug>`;
`git ls-remote --heads origin refs/heads/<slug> 'refs/heads/<slug>/*'`; both empty when
free). On a collision it cuts a different slug from the title — never a suffix, which is an
ID by another name. Task → branch reads `Branch:`; branch → task is a reverse lookup over
the summaries' `Branch:` fields, and more than one match is asked about. Legacy branches
named `<slug>-<FEAT-ID/6>-<TASK-ID/6>` keep resolving through their truncated IDs
(`mechanics/ids.md` §Truncation) until merged or pruned.
