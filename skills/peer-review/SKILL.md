---
name: peer-review
description: Independent read-only review of a PR or branch against a base branch. Gathers external and deployment context, runs compilation/tests, hunts regressions and inconsistencies (context vs. code and within the code), and returns a findings report — title, severity, confidence, location, description. Never comments on the PR and never fixes anything. Use to review a change before it merges.
argument-hint: "[PR number/URL or branch]"
model: inherit
effort: high
disallowed-tools: Write, Edit, NotebookEdit
---

# Peer Review (independent PR/branch review — report only)

Review a PR or branch as an independent reviewer and produce a **findings report**. This is not the
loop's Review action (which self-reviews a task's own diff on the way to Propagate); it is a
standalone lens you point at *any* change — your own or someone else's — before it merges.

**Hard contract, both stated and machine-enforced (`disallowed-tools`):**
- **Read-only.** It reads, runs the build/tests, and reports. It never edits code.
- **Never comments on the PR.** No `gh pr comment`, no review submission, no inline comments. Findings
  go to the chat only.
- **Never fixes anything.** It surfaces issues; acting on them is separate work (`/rig:work`).

The heavy read-the-diff / judge / draft-findings pass is delegated to an Opus / `high` subagent
(adversarial review tier + context hygiene — the raw diff reads stay in the subagent), with the
scope-agreement and findings-discussion bookends on the session model. It reuses the per-tier
checks in [review.md](../../core/review.md) and adds three review lenses:
**regression**, **context↔code inconsistency**, and **within-code inconsistency**.

## Configuration

Read [config.md](../../mechanics/config.md) to resolve `<DOCS_DIR>`, `<DEFAULT_BRANCH>`, and the repo's
**Build / Test commands** (used for the compile/test step). Read
[review.md](../../core/review.md) §Scope by artifact for the checks the delegated
pass applies to each file's tier. Read [delegation.md](../../core/delegation.md) only for the
delegation rationale — the actionable steps are inline below.

## Input

`$0` — the PR (number or URL) or branch to review. If omitted, ask which PR or branch, and how it is
identified (a PR usually implies its head branch; a bare branch is fine too).

## Model and mode

This skill is `model: inherit` — scope and discussion run at the **session model**; the review pass is
delegated to a subagent pinned to `opus` / `high` (independent adversarial review is concentrated
reasoning). Recommended session: plain `opus`, so the follow-up discussion also runs strong.

## Instructions

### 1. Scope (main loop) — resolve the target and ask the framing questions

Establish what is under review and the context that calibrates it. Ask these up front (skip any the
user already answered in `$0` or the surrounding conversation) and wait for the answers — they change
what counts as a finding and how severe it is:

1. **Base branch.** What should the change be diffed against? Offer `<DEFAULT_BRANCH>` as the default,
   but ask — a PR may target a feature/integration branch, not the trunk.
2. **External context.** Is there external information to consider — a ticket, a design doc, a spec, a
   Slack thread? If a ticket key/URL is given, fetch it with the tracker's own tool
   (e.g. `gh issue view` / `gh pr view`) so the review can check the code against its stated intent.
3. **Deployment disposition.** Will this PR be deployed to production **on its own**, or not? Common
   answers and how they shift severity:
   - *Deploys standalone* → full severity; user-facing regressions are top severity.
   - *Early phase of a new service / not yet in the deploy path* → correctness still matters, but
     "breaks production behavior" findings are downgraded (nothing consumes it yet); flag them as
     latent instead.
   - *Ships together with a larger initiative* → cross-change assumptions matter; a gap another PR is
     expected to fill is noted, not scored as a bug.
   - *Adds a code path not yet wired up* (e.g. a new endpoint nothing calls) → dead-on-arrival
     regressions are low severity; focus on the code's internal correctness and its contract for when
     it *is* wired up.

Resolve the diff mechanically once the base is known:
- **PR:** `gh pr view <id> --json headRefName,baseRefName,url,headRepositoryOwner,headRepository` for
  metadata, `gh pr diff <id>` for the diff. Prefer the PR's real base unless the user overrode it.
- **Branch:** `git diff <base>...<branch>` (three-dot: the change since the merge-base).
- Capture the **head SHA** and the **repo `owner/name`** (from `git remote get-url origin` or the PR
  metadata) — needed to build permalinks in the report.

**Model reminder (once per session).** From the running model (injected context, "You are powered
by…"), mapped onto `haiku < sonnet < opus`:
- if the session is **below `opus`**, emit one terse line: the review runs at Opus in the subagent,
  but the in-loop discussion will run weaker — consider `/model opus`;
- if pinned to always-on `opus[1m]`, note the anti-pattern (`always-on.md` §Delegation assigns a tier per kind of work).
Skip if neither holds. Debounce: skip if `<DOCS_DIR>/tasks/.scratch/.model-reminded` exists;
otherwise, if you emitted a line, create that flag (do not commit it).

### 2. Compile and test (main loop, if applicable)

If the repo defines a **Build command** and/or **Test command** (config.md), run them against the
checked-out change and record the outcome. These are factual inputs to the review, not the verification
gate (there is no propagation here):
- A build/compile failure or a failing/red test is itself a **finding** (high severity, high
  confidence) — include it with the exact failing target and the shortest decisive error line.
- If a command is empty/undefined, or the repo ships no build (like this template), skip it and say so
  in the report rather than inventing a command.
- Do not modify code to make anything pass. If tests can't run for an environmental reason, note that
  as a limitation of the review, not a pass.

### 3. Delegate the review (subagent)

Spawn an Agent (`subagent_type: "general-purpose"`, `model: opus`, `effort: high`) to review the diff
and draft the findings — no edits, no PR comments. **When the diff is large or spans clearly
independent areas** (separate modules/subsystems), default to fanning out: one review subagent per
area, **all the Agent calls in one message so they run concurrently**, then merge and de-duplicate
their findings into one report ([delegation.md](../../core/delegation.md)). Use a
single subagent for a small, cohesive diff.

> You are an independent peer reviewer. You did **not** write this change; do not assume the author's
> intent was correct. Review the diff and return a findings report. Do NOT edit code. Do NOT comment
> on the PR or submit a review — findings go back to me as text only.
>
> **Project root**: `<absolute path to the repo clone>`
> **Under review**: <PR id/URL or branch> diffed against `<base branch>`; head SHA `<sha>`, repo
> `<owner/name>`.
> **External context**: <the ticket/doc intent, pasted or referenced; or "none provided">
> **Deployment disposition**: <standalone | early-phase | ships-with-initiative | not-yet-wired> —
> calibrate severity accordingly (see the disposition rules I give below).
> **Build/test outcome**: <pass | fail with the decisive line | skipped, and why>
> **Diff**: <the diff, or the exact `git diff` / `gh pr diff` command to produce it>
>
> Apply the checks `<absolute path to core/review.md>` §Scope by artifact sets for each changed
> file's tier (I have attached it / it is at that path), plus these three lenses, which are the
> focus of this review:
> 1. **Regression** — could this change break existing behavior? Look for altered/removed logic paths,
>    changed defaults, tightened/loosened conditions, signature or contract changes, and callers not
>    updated to match. Trace the blast radius of each changed symbol, not just the changed lines.
> 2. **Context↔code inconsistency** — does the code do what the external context (ticket/doc/spec)
>    says it should? Flag scope the ticket asked for but the diff omits, behavior the diff adds that
>    the context never asked for, and any contradiction between stated intent and implementation.
> 3. **Within-code inconsistency** — contradictions *inside* the change: a comment/docstring that
>    disagrees with the code, a name that implies different behavior than the body, one code path
>    handling a case another ignores, duplicated logic that has drifted, error handling applied
>    unevenly, tests asserting something the implementation doesn't do.
> Also apply the deployment-disposition calibration: down-score findings that cannot bite given the
> disposition (nothing consumes the code yet, a sibling PR is expected to complete it) to "latent"
> rather than dropping them.
>
> Return findings as a list. For **each** finding:
> - **title** — one line naming the issue;
> - **severity** — `critical | high | medium | low` (blast radius × likelihood, after disposition
>   calibration);
> - **confidence** — `high | medium | low` (how sure you are it is a real problem, not a
>   false positive — say what would confirm it when confidence is not high);
> - **location** — `path:line` (and the symbol), for every site involved;
> - **description** — what is wrong, why it matters, and the reasoning/evidence. A correction you
>   suggest follows `<absolute path to core/review.md>` §Step 1 on suggested corrections.
> Rank most-severe first. If the change is clean, say so and return an empty findings list with a
> one-line rationale. Return **only** the findings plus a reference index (`file:line — note`); do not
> paste whole files. DO NOT EDIT CODE. DO NOT COMMENT ON THE PR.

### 4. Report (main loop) — assemble and present

Merge the subagent findings (de-duplicate across fan-out), fold in any build/test-failure finding from
step 2, and present the report in chat. Do not comment on the PR; do not open a fix.

For each finding render:
- **Title** — the one-liner.
- **Severity** — `critical | high | medium | low`.
- **Confidence** — `high | medium | low`.
- **Location** — a **GitHub permalink** when the repo/SHA are known, built as
  `https://github.com/<owner>/<name>/blob/<head-sha>/<path>#L<line>` (range: `#L<start>-L<line>`); for a
  line the PR itself changed, a PR-file link
  (`https://github.com/<owner>/<name>/pull/<id>/files`) is also fine. Fall back to `path:line` when
  the remote/SHA can't be resolved (say why).
- **Description** — what's wrong, why it matters, and how the disposition affected the score.

Lead with a one-line verdict (e.g. "3 findings: 1 high, 2 medium — no regressions to shipped behavior")
and note the review's inputs (base, context used, build/test outcome) and any limitation (tests
couldn't run, context not provided). If nothing was found, say the change looks clean and why.

## Completion

The report *is* the deliverable — findings ranked by severity with confidence and locations, plus the
verdict line and inputs. State plainly if the change is clean. Remind the user this review did **not**
comment on the PR or change any code; if they want to act on a finding, that is a separate `/rig:work` pass.

## Guidance

- Independence is the point — review the diff on its own terms; do not trust the author's rationale
  (including your own if you wrote it).
- Regression and inconsistency are the focus; general code-quality nits are secondary — surface the
  consequential problems, not a lint dump.
- Severity is blast radius × likelihood *after* the deployment disposition; confidence is a separate
  axis — a high-severity, low-confidence finding is worth reporting, flagged as needing confirmation.
- A failing build or test is a finding, not a reason to stop — report it and continue reviewing what
  you can.
- Never comment on the PR and never fix. Reporting only keeps the reviewer independent of the change.
