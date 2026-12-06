# Review

Nothing reaches shared or merged state unreviewed and unverified. Read this file on entering
Review.

## Scope by artifact

- **Code** — full review, both steps below.
- **Normative corpus** (core/, mechanics/, skills — text that instructs agents) — reviewed
  for checkable claims only: every cited file was opened and the premise verified, every
  pointer resolves, no operative value is duplicated from its home, budgets hold. Never
  style.
- **Bookkeeping** (task summaries, sink entries, feature-doc updates) — no adversarial
  review. `close-check.sh` verifies structure; for content, apply the recorded test — would
  this error mislead a future reader into a wrong action, or merely embarrass? Only the
  former earns a correction.
- **Commit messages and changelog entries** — checkable claims only, same standard as the
  normative corpus: a history assertion is verified against `git log` before it is
  written. They are written last, under the impression the work is finished, and no
  reviewer reads them afterwards — a false history once rode one into `origin`.

A mixed diff is tiered per file by these classes; the reviewer is told which files sit in
which tier. In a repo other than the hub, every tier is also checked for pointers to hub-side
state that `tools/leak-gate.py` does not block (`mechanics/ids.md` §Display). The reviewer checks
the diff and the range's commit messages; the driver checks the commit and PR text it writes
after review.

## Step 1 — independent review

- The reviewer is a **fresh sub-agent** and never receives the implementer's notes,
  reference index, or rationale. The independence is the mechanism; do not "help" it.
- The driver resolves the review range explicitly and passes it in; the reviewer runs git
  itself against that range. `tools/range-check.sh` validates the range first and **refuses
  an empty one** — under `direct` the range is two-dot from `StartSha` (`git.md` §Direct landing); under a branching
  policy, merge-base against the fetched base. An empty three-dot range once silently
  disabled review for every `direct` repo — the trap is the local base against itself:
  once `direct` work is *on* the base, `<base>...HEAD` is `A...A`, nothing.
- On every range, fix-scoped and final passes included, the driver also runs
  `tools/base-pass-check.sh` in the background with the repo's `TEST_CMD` and `TEST_PATHS`
  (`mechanics/config.md` §The settings). `base-pass-check.py`'s header owns the call and the
  report; its output goes to triage, never into the reviewer's brief. The reviewer judges each
  `# pins-existing:` reason the diff adds.
- Every finding cites a `file:line` the diff adds or changes. Defects in untouched code go
  on a separate pre-existing list — reported, never mixed into the change's findings.
  Without this attribution, finding count scales with corpus size, and a reviewer with
  nothing real to report manufactures nits.
- The reviewer classifies each finding **substantive** (would change behavior, correctness,
  or a decision) or **minor** (would not). The classification feeds triage; it gates
  nothing by itself.
- A correction the reviewer suggests adds no list, no completeness word such as `every` or
  `only`, and no `because`. Where only such a correction would fix the defect, it suggests
  deleting the claim.

## Step 2 — triage and directed fix

The driver triages the findings into two buckets:

- **Mechanical** — the fix is objectively machine-verifiable: doesn't compile, test fails,
  broken reference, missing required field, typo-grade, a case `tools/base-pass-check.sh`
  flags. Fix immediately; re-running the verification gate is the proof, and for a flagged
  case the tool's re-run against the same code base. The bucket is self-policing: a fix whose correctness the
  gate cannot prove is by definition structural.
- **Structural** — everything requiring judgment. Never fixed unilaterally. Present the
  full list to the user with a recommendation per finding, in the approval form of `loop.md`
  §The loop; the user directs each: fix as
  proposed, fix differently, defer (to `## Deferred`), or reject. Apply the directions,
  re-run the gate.

**A wrong claim is deleted, not repaired.** For a structural finding, before writing the
recommendation, draft the fix the driver would recommend, including one the reviewer proposed,
in the working tree and run `tools/range-check.sh --claims --draft`, one `--at <path>:<line>`
per line the finding cites in a file the fix changes; the recommendation quotes its
`new claims at cited lines` line. On exit 3, the recommendation is to delete the claim or
replace it with one making no such claim, drafted in turn; the first draft is offered only as the alternative:
it is a fresh assertion for the next pass to find wrong, and approving the recommendation does
not choose it. A drafted deletion's recommendation names, per line listed under
`removed at cited lines`, the case where the claim still holds and what a reader loses there,
or says it holds nowhere. Before the fix-scoped pass, run the check on the fix's range in
place of `--draft`; on exit 3, redo it as a deletion unless the user chose the alternative.

**The applied fix is itself review scope** — reworks ship defects (measured: four
directed fixes, four-for-four introducing new ones). Pass 1 reviews the full range; after
each directed fix, the next pass reviews the **fix's diff only** — O(fix) in review surface,
not in cost. Budget it as a full pass, and narrow it anyway — the narrowing buys the
reviewer's attention on the rework, which is where the defects are, not a cheaper pass. Its
brief carries `tools/range-check.sh --claims` output for the fix's range, and the reviewer
reports each listed line it cannot verify against its source as a finding. When the loop exits
— a clean fix-scoped pass, or the user ruling to stop — run **one final full-range pass** to
catch cross-fix interactions the narrow passes cannot see; its findings triage as usual, and a
rework re-enters the fix-scoped loop, never another full pass. The bound on the loop is the
user touch itself — no round counting. A driver-reviewer disagreement is just a structural
finding: it goes on the user's list with both positions stated.

A finding handed to an applier can itself be wrong — verify its premise against the cited
source before applying. The applier owns the route to a fix, never the finding's validity,
and whoever applies a fix never certifies it.

## The verification gate

Build and test green, blocking, before anything lands — every policy, including `direct`.
The gate guards the outward act (the push), not entry into Propagate. It is enforced by the
repo's verify-gate hook, not by prose. If the gate cannot run in this environment, say so
and stop — a skipped gate is a user decision, never a silent one.

A gate guards ONE repo — the clone it is installed in, worktrees included. A push aimed
elsewhere passes untouched; into a hub clone, `tools/clone-push-gate.sh` runs its mani.yaml commands.

One sanctioned resolution exists — the **declared equivalent**: run the repo's real
verification suite by hand immediately before the push, and record in the task doc the
exact command plus its pasted exit line (evidence, not assertion); the user authorizes the
push. The same doctrine governs any **derived file** the corpus routes to a named
generator: substituting another process is legal only as a declared deviation — record
what ran and why the canonical tool could not, show the derived file's own consistency
check passing, and surface it to the user.
