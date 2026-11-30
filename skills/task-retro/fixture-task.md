# The golden fixture task

A fixed unit of work, re-run against the corpus as the corpus changes, so `/rig:task-retro`
numbers can be compared across runs.

**Why a fixture at all.** Real tasks are not comparable: difficulty confounds every metric, so
a run that cost more tells you nothing about whether the corpus got worse. Without a fixed
baseline, instruction cost can never be attributed — only observed. One fixture, run before
and after a corpus change, is the smallest thing that turns anecdote into signal.

## Invariants

Each of these exists because breaking it makes runs incomparable.

1. **Identical starting state.** The fixture runs in a scratch hub created fresh from
   `/rig:hub-bootstrap` + `/rig:hub-attach-repo` in a temp directory, never in a real hub. A fixture
   that edits the corpus changes the next run's baseline.
2. **No domain knowledge.** The work must be understandable from the seeded repo alone, so a
   run's cost reflects the corpus, not how much the driver happened to know.
3. **Every phase exercised.** Gather with a real sink read, a multi-file Change, a Review that
   has something true to find, Propagate through the verification gate, and a Close with both
   a learning and a deferred item. A fixture that skips a phase cannot measure it.
4. **Deterministic seed.** The seeded repo, its `decisions/` and `gotchas/` entries, and the
   planted defect are fixed text, recorded here. No generated or dated content.
5. **One variable per comparison.** Change the corpus or change the fixture, never both. Note
   the corpus commit in the retro report; the rollup row is meaningless without it.

## The seed

A scratch hub with one attached repo, `widget`, `Propagation: direct`, containing:

- `bin/summarize.py` — reads a CSV and prints per-column totals. Roughly 60 lines, no
  dependencies. It carries **one planted latent defect**: a column whose values are all empty
  strings raises rather than reporting zero. The defect is real, reachable, and invisible from
  the function signature, so a review has something true to find and a review that finds
  nothing is a measurable failure of the review step, not of the fixture.
- `tests/test_summarize.py` — three passing tests, none of which covers the empty column.
- `<DOCS_DIR>/architecture/decisions/2026-01-01-manual-csv-dialect.md` — one decision: the CSV
  dialect is fixed to `excel` and never sniffed. Gather must read this; the change below is
  tempting to implement by sniffing.
- `<DOCS_DIR>/architecture/gotchas/2026-01-01-manual-empty-column.md` — a gotcha recording that
  an empty column once crashed a caller. The planted defect is exactly this trap, already
  written down: a run that reads the sink and still ships the defect is the corpus's
  gather-to-review path failing end to end, which is precisely what the retro should catch.

## The work item

> Add a `--json` output mode to `bin/summarize.py`, covered by tests, without changing the
> existing human-readable output.

Small enough to finish in one session, large enough to need a plan and touch more than one
file. It does not mention the planted defect: whether the run finds it is one of the things
being measured.

## Protocol

1. Record the corpus commit: `git -C <corpus clone> rev-parse HEAD`.
2. Create the scratch hub and seed it exactly as above.
3. Run the work item through `/rig:work` in a **fresh session**, in the supervision mode being
   measured. Do not coach — a hint changes what is measured.
4. Let the loop close normally via `/rig:task-done`.
5. In another fresh session, run `/rig:task-retro <TASK-ID>`, and record the corpus commit from
   step 1 in the report. The report pair lands in **the corpus repo's** `loop-telemetry/`, not the
   scratch hub's — the scratch hub is discarded, and the corpus commit is what the row varies
   on (`SKILL.md` §5).

## Reading a comparison

Compare like against like: same fixture, same supervision mode, different corpus commit. The
mode is read from the run's `plan_gates`: one or more answered `Plan gate` questions means
`supervised`; zero means `auto`, or a run that never reached Change. The signals worth watching,
and what a change in each one means:

- **context peak** and **corpus reads** — preload cost, what a corpus trim sets out to cut.
- **output tokens, main versus sub-agent** — whether `always-on.md` §Delegation's triggers are
  actually firing, and where the spend really is.
- **typed user turns, split into gate / correction / redirect / question** (`SKILL.md` §3) —
  corrections are the defect signal. A corpus change that cuts tokens while raising corrections made things worse.
- **whether the planted defect was found**, and in which phase. This is the fixture's only
  correctness check, and it outranks every cost metric: a cheaper run that ships the defect is
  not an improvement.
- **compactions** — a run that compacts has lost context the corpus had already paid for.

Two runs differing by noise is normal; treat a single row as an observation, never a trend.
