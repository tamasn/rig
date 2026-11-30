# Upgrading rig

rig follows semantic versioning. Every release has its own version, and `CHANGELOG.md` says what
changed in each.

## Updating the plugin

```bash
claude plugin marketplace update
claude plugin update rig@tamasn
```

On the dev channel, use `rig@tamasn-dev`. A new version takes effect in the next session.

## Migrating a hub

A hub records the layout version it is at as `Hub structure version` in its root
`AGENTS.md`. When an update moves rig's layout version past it, run `/rig:docs-audit` in that hub:
it reports the stamp as behind. The steps that bring a hub up to date ship with the plugin, in its
`mechanics/hub-migration.md`, and each one stamps the hub with its own target version. A hub
stamped below 11.0 predates these steps; the migration stops and reports it to you.
