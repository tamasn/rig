# Hub Migration

A hub whose `Hub structure version` (root `AGENTS.md` §Hub Settings) is behind
`HUB_STRUCTURE_VERSION` in `tools/structure-versions` runs every step below between its
stamp and the current value, in order; each step ends by stamping its own target, so a hub
stopped between steps is stamped where it is. `tools/docs-audit.sh <hub>` reports a behind stamp,
and each layout drift a step repairs. A stamp below 11.0 predates these steps → stop and
surface it to the user.

Preconditions: hub pulled fresh, clean tree — or dirt the step itself repairs, named in
the commit message. One commit per hub, under the hub's own propagation policy; re-run
`docs-audit.sh` against the hub before pushing.

Each step adds no claims beyond its own list: a migration reshapes, it does not edit.

## 11.0 → 12.0 — mani stops writing the hub `.gitignore`

1. `mani.yaml`: add the top-level `sync_gitignore: false` and its comment, copied from
   `project-bootstrap/mani-tasks.yaml`, directly above `projects:`.
2. `.gitignore`: delete the `# mani #`-delimited block, both delimiters included; keep
   every other line:

   ```
   awk '/^# mani #$/{skip=!skip; next} !skip' .gitignore > .gitignore.new && mv .gitignore.new .gitignore
   ```

   `repos/*` and `!repos/.gitkeep` must remain — they are now the only clone ignore.
3. Stamp `Hub structure version` 12.0.

## 12.0 → 13.0 — the hub lists its records for the restatement check

1. `.restatement-ignore`: absent → copy `hub-bootstrap/restatement-ignore` to the hub root.
   Present → leave it; the hub owns its list.
2. Stamp `Hub structure version` 13.0.
