# Knowledge

Open this file on entering Gather and at Close.

## The durable layer

Two sinks, one file per entry (`mechanics/hub.md` §Entry sinks for paths, filename grammar
`<date>-<writer>-<slug>.md`):

- **decisions/** — why things are the way they are: the ruling, the why, alternatives
  rejected. Recorded only when the user actually decided — never a fabricated rationale.
- **gotchas/** — traps that actually bit: the incident, the mechanism, the prevention rule
  written as a command (a caution does not fire; a command does).

Plus per-repo `architecture/` intent docs (differential: what the code cannot say — intent,
rationale, constraints — never a mirror of the code) and `glossary.md` (a term earns an
entry only when no surface the reader actually reaches defines it in situ).

**Freshness marker.** Every durable doc *except* the two sinks carries
`verified-against: <commit-sha-or-date>` in its frontmatter, updated when the doc is
confirmed against the code; a marker far behind `HEAD` says re-validate, not that the doc
is wrong. The sinks carry none — a dated entry filename is their freshness signal, and a
per-entry marker would make every refresh a write on an entry the change is not about.

**Mode.** If `<hub>/specs/system/external-docs.md` exists, the hub is in **external** mode:
the durable layer lives in the external system named there, and its prose defines how to
read and capture. The in-hub sinks are not a fallback — degrade visibly, never silently.
Exactly two seams branch on mode: every durable read (Gather's, a skill's lens) and every
capture (Close's, a skill's). The never-externalize carve-outs (task dirs, backlog,
navigation, and the hub tier's entries about the hub workflow itself) stay in-hub in both
modes; both seams route by audience (`mechanics/external-docs.md` §The two seams).

## Reading (Gather)

Read the sinks before acting: every entry in `decisions/` and `gotchas/` for the repo, plus
the hub-level sinks (hub inherits down; repo extends). In external mode, read the external
system plus the in-hub hub-workflow entries (**Mode** above). An entry is superseded only if a
later entry's first body line names it with no scope (`mechanics/hub.md` §Entry sinks) —
visible only by reading the whole directory.
Delegate the bulk read; keep the conclusions.

## Capture (Close)

Promote from `## Learnings`, differentially — record what a future session cannot infer,
never a restatement of the fix. In external mode each entry goes to its audience's sink
(**Mode** above):

- A settled choice → a new `decisions/` entry.
- A trap that bit → a new `gotchas/` entry. Two prior entries naming the same trap that
  recurred anyway is a signal the defense must become mechanical, not a third entry.
- Intent drift → the architecture doc it drifted from.
- Feature-scoped knowledge → the feature doc's Specification.

Rules: entries are append-only — correct a wrong entry in place only for gotchas (they have
no supersession); a decision is superseded by a **new** entry that names the old one and
carries the predecessor's full surviving content forward (a summary once silently dropped
two live rulings). One addition is not an edit: a dead pointer in the body of a live
decision whose ruling does not turn on the named file gets a **pointer note** appended, body
untouched — ``**Pointer note (<YYYY-MM-DD>):** `<old>` → `<new>` ``, or `→ gone; <where the
content lives>`; `<new>` is a path from the entry or the hub root, an entry filename, a
`~/.rig/` path, or a URL (checked by `tools/docs-scan.py`). A name the ruling turns on is superseded
instead. Docs cite rig files as `~/.rig/<path>`, verbs as `/rig:<verb>` (`tools/docs-scan.py`).
Never fabricate; never delete a task's non-inferable knowledge before
confirming it is recorded — the close-check gates this.

## Deferred findings and the backlog

Deferred items live in their task's `## Deferred` from the moment of discovery — task dirs
are permanent, so nothing is orphaned by close. `<hub>/specs/backlog.md` is a **derived**
index of open deferred items, rebuilt by `tools/backlog.sh` from the hub's committed tree;
never hand-edited. It drains at
intake time: promotion greps it for items matching the new work's scope and offers them.
Every discovered gap gets its owner at discovery time: a Deferred entry, a flagged
out-of-scope report, or a fix — never a silent mental note.
