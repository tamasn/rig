# Registries

Derived routing indexes — committed (cold-start routing beats gitignore-and-rebuild), read
first, followed into the authoritative doc, **never a source of truth**: every field
denormalizes from a home (feature.md, summary.md, mani.yaml); a field with no such home is
a defect there, never inferred. Rebuildable anytime; no rebuild reads prior registry
output. A refresh never blanks a field (backfill the home first). `Landed: pending` only
mirrors a home whose own `Landed:` is set.

**Verbatim is per-field, and binds exactly four.** `Status`, `Phase`, `Scope`, `Summary` are
copied from the home — never invented or reformatted. Any other field may carry
markup; `Docs`, `Tracker` and `PR`, rendered as links, reformat by construction. One
exception: `## Repos` roll-up headings, whose repo keys stay unbackticked because
`tools/docs-audit.sh` reads the key as the bare second field.

## Per-repo registry — `<DOCS_DIR>/registry.md`

`## Active tasks`, newest first, one per open task:

```
### <slug> (<TASK-ID>) — <brief>  ·  `<status>` · <phase>
- Docs: [summary.md](tasks/<TASK-ID>/summary.md) · Feature: <FEAT-ID | —>
- Scope: <area> — <keyword, …> · Summary: <one line>
- Tracker: <link | —> · PR: <url | —> · Landed: <pending | — >
- Owner: <author> · Updated: <YYYY-MM-DD>
```

Keep an empty section when no tasks are open; never delete the file.

## Hub registry — `<hub>/specs/registry.md`

`## Features`: one per feature, same bullet shape —
`### <slug> (<FEAT-ID>) — <Name> · `<status>`` with Docs / Repos + merge order / Scope /
Summary / Tracker + PRs / `Owner · Updated · Roadmap <done>/<total> done`.
`## Repos`: one per `specs/repo-docs/<key>/` — the `mani.yaml` projects **plus the hub's
own tier**, which has real tasks — with registry link, active-task count (its
`## Active tasks` entries, `draft` included), and in-flight features. **In-flight** =
features with an active task, or a closed task still `Landed: pending`, in that repo —
derived from registry entries and task frontmatter, never branch scanning.

## Shape and refresh

Every bullet is one line; **no narrative in registry entries** — anything longer than the
grammar above belongs in the home (two registries reached 27KB and 147KB of single-line
narrative). `tools/budget-check.sh` enforces the line shape; `tools/docs-audit.sh`
compares every entry field against its home and every roll-up count against the registry
counted.

Refresh edits each affected block in the mutation's commit: promotion adds the task entry
(bumping the linked feature's roadmap count); phase/status changes refresh it; close
removes it and updates the feature step; feature kickoff/close edits the feature entry.
Adding or removing a task entry moves its repo's `Active tasks:` count in `## Repos`; other
roll-up fields are rebuilt. Full rebuild order: per-repo registries first, hub second (the
roll-up reads them).
