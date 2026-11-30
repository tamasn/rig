---
name: task-draft
description: Seed a Status:draft task directory so a brief can be authored outside the session; promotion completes when work starts.
argument-hint: "[brief or doc path]"
model: inherit
---

# /rig:task-draft

Create `<DOCS_DIR>/tasks/<TASK-ID>/summary.md` with `Status: draft`, `Source: doc`, minted
ID and stored slug (`mechanics/ids.md`), frontmatter per `core/loop.md` §Task state, and
whatever context the argument supplies. Register it. Draft tasks skip StartSha and branch —
promotion completes both when `/rig:work` picks the draft up (re-running the backlog scope
check then). One bookkeeping commit: `docs(<TASK-ID>): draft — <slug>`.
