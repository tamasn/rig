---
name: task-retro
description: Retrospective on a finished task-loop run, measured from its session transcripts — context and token cost, sub-agent usage, wall-clock, mistakes, inconsistencies, and which instructions cost time or loops. Writes a committed report plus a machine-readable sidecar, and rebuilds the cross-run index. Use to feed real run data back into corpus optimization.
argument-hint: "<TASK-ID or slug>"
model: inherit
effort: high
---

# /rig:task-retro

Measure one finished task-loop run and record what it says about the corpus. **Run this in a
fresh session, not in the session that ran the loop.**

Thinking blocks are persisted verbatim in the transcript, so a fresh reader sees more than the
driver did — the driver's context was compacted and the file was not. A driver reporting on
itself is also the defendant judging its own case, and its report's tokens land inside the
measurement. Independence here is the mechanism, exactly as in `core/review.md`.

This verb reads and reports. It never edits the task it analyzes.

## 1 — Resolve the run

```
tools/task-session-resolver.py <TASK-ID> --hub <hub-root> --list
```

Resolve the argument to a task first (`mechanics/ids.md`; ambiguous → ask). The resolver ranks
candidate sessions by authorship, density, and the task's git bracket. Take its verdict:

- **Authored** sessions are the run.
- **Probable** sessions are a question for the user, never an answer — the highest-density
  false positive is a later task *about* this task. Ask, then add with `--include`.
- **Refusal** means no session here authored the task. Say so and stop: the run happened on
  another machine, or its transcript is gone. Transcripts are culled after
  `cleanupPeriodDays` in `~/.claude/settings.json` — read the value, never restate it here —
  which bounds what can ever be analyzed. That is a fact to report, not a failure to work
  around.

## 2 — Extract the facts

```
RUN=$(mktemp)
tools/task-session-resolver.py <TASK-ID> --hub <hub-root> > "$RUN"
tools/loop-telemetry.py - --task-id <TASK-ID> --repo-root <hub-root> --text < "$RUN"   # to read
tools/loop-telemetry.py - --task-id <TASK-ID> --repo-root <hub-root>        < "$RUN"   # to keep
rm -f "$RUN"
```

Save the resolver's output rather than piping twice: `--text` and JSON are separate
invocations, and re-running the resolver rescans the whole transcript store. `--repo-root`
relativizes the read and edit path statistics; the session's own transcript path and cwd stay
absolute either way.

The extractor's numbers are the facts of the report; never restate them from your own reading
of the transcript, and never round them into prose. It emits counts, paths, executable names,
line numbers and session metadata only — never message or command content, by design.

## 3 — Read the evidence

Open the transcript at the line numbers the extractor gives, and only there. Cover:

- every **friction candidate** — repeat reads, repeat edits, Bash failure streaks, re-reads
  after compaction
- every **tool error** and what followed it
- every **typed user turn**, classified `gate` (an approval typed in chat; a dialog's answers
  are counted by the extractor, not here), `correction` (the user fixing something wrong),
  `redirect` (a change of direction), or `question`. Corrections are the strongest available
  defect signal — a run's correction count matters more than its token count.
- every **non-returning sub-agent**

## 4 — Interview the user

The transcript holds what the agent thought; only the user holds what the *user* felt. Ask,
briefly: what felt slow, what read as ceremony, where the instructions fought them, and
whether the task's scope was right. Record the answers as testimony, attributed, not merged
into your own findings.

## 5 — Write the report

Two files in the owning repo's docs, both committed (`<DOCS_DIR>` resolves per
`mechanics/config.md`):

```
<DOCS_DIR>/loop-telemetry/<YYYY-MM-DD>-<TASK-ID>.json   facts + classifications
<DOCS_DIR>/loop-telemetry/<YYYY-MM-DD>-<TASK-ID>.md     judgment
```

**A fixture run is the exception.** Its owning repo is the throwaway clone inside a scratch
hub (`fixture-task.md` §Invariants), which is discarded — so its report would vanish with it,
and the only rows the fixture exists to produce could never accumulate. A fixture retro's
report goes to **the corpus repo's** own `loop-telemetry/`, because the corpus commit is the
variable under test.

The `.json` is the extractor's output plus `slug`, `date`, `corpus_commit`, and your
classifications; it must carry `task_id`, `slug`, `date`, `corpus_commit`, and `run` or the
rollup rejects it.

`corpus_commit` is the commit **the run executed against**, not the commit HEAD happens to be
at now — a retro can run days later, against a corpus that has moved. For a fixture run, take
the value the protocol recorded at its step 1 (`fixture-task.md`). Otherwise resolve the
deployed clone's commit as of the run's first timestamp, which the extractor reports, and say
in the `.md` that it was reconstructed rather than recorded. The `.md` covers, in
order: the run in one paragraph; cost (context, tokens, main-versus-sub-agent split, time);
sub-agent usage against `always-on.md` §Delegation's triggers and tier rule; mistakes,
each with the `session:line` that evidences it; inconsistencies found; instruction cost; and
scope effect.

**Observation and attribution are separately labelled, always.** "`core/review.md` was read
three times in one session" is an observation. "Re-reading it cost tokens because the verb
does not state its trigger" is a hypothesis — mark it as one, with its confidence, and name
what would confirm it. A hypothesis promoted to a finding is how a corpus change gets made
for a reason that was never true.

Report **scope effect** as correlates against the task's stated `Scope`, not as a verdict: one
run has no baseline. Say so plainly rather than implying a trend from a single row.

## 6 — Rebuild the index and land it

```
tools/loop-telemetry-rollup.py <hub-root>
```

Commit both files and the index together: `docs(<TASK-ID>): retro — <slug>`. This is a
retro's own commit in the docs tree, not a bookkeeping commit against the analyzed task, and
it never edits that task's `summary.md`.

Finally, tell the user which findings are **candidates** for `decisions/` or `gotchas/`
(`core/knowledge.md`) — and leave them as candidates. A retro proposes; it does not promote.

## Comparing runs

A single retro has no baseline, so its cost numbers cannot say the corpus got better or worse.
`fixture-task.md` in this directory defines the fixed unit of work that makes runs comparable,
and how to read a comparison. Cite the corpus commit in every report; a rollup row without one
cannot be compared to anything.
