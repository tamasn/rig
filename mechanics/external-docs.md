# External Docs Mode

A hub may delegate its durable-knowledge layer to an external system instead of the in-hub
sinks. One mode per hub, no per-repo split.

## Detection

`<hub>/specs/system/external-docs.md` exists → **external** mode; absent → **internal**
(the default). A single file-existence check, run at the two seams below — no other
procedure runs this check to determine mode.

## The two seams

Exactly two kinds of procedure branch: **every durable read** (Gather's, or a skill's lens)
and **every capture** (Close's, or a skill's), per `core/knowledge.md`. In external mode,
durable knowledge (glossary terms, decisions, gotchas, contracts, dependency graph, repo
architecture) is read from and captured to the external system per the `external-docs.md`
prose, except as **Routing by audience** below directs. Other in-hub durable files are ignored
for content even if physically present (leftovers from a prior internal-mode life).

**Routing by audience.** One class of entry stays in-hub: a hub-tier decision or gotcha
about the hub workflow itself, in `specs/system/decisions/` or `gotchas/` — the external
system cannot record it without describing the hub. A hub-workflow entry is captured
there even when it arises in the hub's own tier (`mechanics/hub.md` §Repo docs layout).
Anything a teammate without the hub could use is team knowledge and goes external, as does
every other repo-tier entry and glossary term. An entry with both halves splits: the team
half goes external, phrased without the hub. Each seam applies this per entry: each durable
read takes in the in-hub hub-workflow entries beside the external read; each capture writes
each entry to its audience's sink.

**Degrade visibly, never fall back.** If the external system is unreachable, the read
returns nothing and says so — no fallback to stale in-hub files, no cache; reads re-fetch
per invocation. A visible miss beats a silent stale read. The in-hub hub-workflow entries
are a separate sink, never a stand-in for the external read.

**Capture ordering**: when the external system itself lands changes via PR, the capture PR
is merged only after the originating work's PR merges — capture never gets ahead of the
work it records.

## What external-docs.md must document

Free prose, provider-authored, never auto-validated — sufficiency is empirical (an agent
succeeds or the user refines the prose). Required capability set:

- **Read path** — how to: resolve a glossary term; read a decision; read/query gotchas;
  read contracts and the dependency graph; read a named repo's architecture. Each op:
  where the information lives, how to access it (read-only; access assumed provisioned —
  no credentials in the prose), response shape if not obvious.
- **Capture path** — how to: capture a decision; capture a gotcha; add/update a glossary
  term; record a repo's architecture; update contracts/dependency-graph. Each op: write
  mechanism (append / overwrite / API / PR), concurrency behavior, write→read latency.
- **Activation** — host-side wiring, three parts: **Activate** (idempotent, no secrets),
  **Verify** (a probe an agent can run to confirm wiring took), **Deactivate** (clean
  reverse of this system's wiring only). If no wiring is needed, say so explicitly and the
  switch commands treat it as a no-op.
- Optional **migrate-in** (bulk transform+upload of existing in-hub content other than
  hub-workflow entries, offered by `/rig:externalize`) and **export-out** (bulk import, offered
  by `/rig:internalize`). Absent ⇒ externalize proceeds without migration (git history is the
  safety net) and internalize scaffolds empty skeletons.

## Never externalized

In-hub in both modes: the task and feature machinery entirely (including task
`## Learnings` until Close promotes them), `backlog.md` and the deferred-findings layer,
code-derived indexes (`navigation.md`, `test-exemplars.md` — regenerable, not authored
knowledge), and the hub-workflow entries in `specs/system/decisions/` and `gotchas/`
(§The two seams).

## Switching

`/rig:externalize`: user supplies the `external-docs.md` prose (the command does not proceed
until the file exists and is non-empty), activation runs and is verified, then in-hub
durable content outside §Never externalized is removed (after the migrate-in offer, if
documented); which entries of the hub tier and the hub's own tier are hub-workflow
entries is the user's call, confirmed per entry — they stay, the hub's own tier's moved
into `specs/system/`. `/rig:internalize`: deactivation runs, skeletons are scaffolded
beside the hub-workflow entries already there (or export-out imports), the mode file is
deleted. Both are explicit, confirmed, user-driven switches — never inferred.
