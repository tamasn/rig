---
name: hub-bootstrap
description: Set up a project-hub — manifest, specs skeleton, org-tier AGENTS.md, git repo — then register each repo via /rig:hub-attach-repo.
argument-hint: "[hub-name]"
model: inherit
---

# /rig:hub-bootstrap

Create the hub layout of `mechanics/hub.md` §Hub layout exactly: root AGENTS.md (+CLAUDE.md
symlink) with the `## Hub Settings` block — Hub name; Hub structure version read from
`tools/structure-versions`; Task prefix for the hub's own tier (chosen with the user);
Propagation (hub default `direct`) — `mani.yaml` with the root keys and standard tasks —
copy everything below the header of `project-bootstrap/mani-tasks.yaml` verbatim
(`sync_gitignore: false`; build, test, preflight, claude-link, verify-gate), `.gitignore`
(`repos/*`, `!repos/.gitkeep`, `specs/epics/*/` — no per-repo lines), `.restatement-ignore`
(a copy of `hub-bootstrap/restatement-ignore`),
the `specs/` tree with tier AGENTS.md files and a `.gitkeep` in every layout directory
(empty dirs do not survive a clone), the hub's own repo-docs tier
`specs/repo-docs/<hub-key>/` (`mechanics/hub.md` §Repo docs layout), empty `registry.md`
and `backlog.md`, `git init`, the registry and close guards (committed `.claude/settings.json`
plus local-config pre-commit) via `project-bootstrap/install-registry-guard.sh`, initial
commit. The hub
gets no verify gate — deliberately ungated for build/test (`mechanics/config.md` §Hook
homes).

Ask the documentation mode: internal (default) or external — external requires the user to
supply `specs/system/external-docs.md` per `mechanics/external-docs.md` before bootstrap
completes. Then `/rig:hub-attach-repo` per repo.
