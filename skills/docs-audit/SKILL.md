---
name: docs-audit
description: Read-only documentation audit against the current corpus — dead pointers, budget breaches, backlog and registry drift, landing staleness.
argument-hint: "[repo-key]"
model: inherit
---

# /rig:docs-audit

Read-only. Audit the hub (or one repo's docs) for:

1. **Pointers** — the script resolves the decidable forms (item 2). Sweep the rest by
   hand: backticked paths with no stated base, pointers into a clone (against the fetched
   base ref, never the working tree), task and feature refs (`mechanics/ids.md`), and
   targets that resolve but are wrong.
2. **Mechanical checks** — run `tools/docs-audit.sh <hub>`: budgets and registry line
   grammar (`budget-check.sh`), derivation drift (`backlog.sh --check`, registry vs homes —
   task entries and feature entries), sink integrity (filename grammar, supersession
   targets, cross-tier duplicates), hub structure (stamp missing or off
   `tools/structure-versions`, mani gitignore drift — a behind stamp and the drift are fixed
   by `mechanics/hub-migration.md`), settings-home completeness (`mechanics/config.md`), and
   content (`tools/docs-scan.py`: text encoding; relative links and anchors, sink-entry
   citations, step IDs, corpus citations, pointer notes). The script owns these; do not
   hand-roll them.
3. **Landing staleness** — `Landed: pending` tasks whose PR has merged.
4. **Structure** — required files/dirs of `mechanics/hub.md` present; settings resolvable
   per `mechanics/config.md` (the script checks only that each projected setting has its
   home line, not the values, Propagation or the task prefix).

Report findings with file:line where a line exists (value-drift findings cite the two
files), most severe first. Fix nothing — remediation is
`/rig:docs-repair`.
