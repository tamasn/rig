---
name: hub-attach-repo
description: Add a repository to a hub — manifest entry, clone, repo-docs scaffold or relocation, per-clone guide link.
argument-hint: "<repo-url-or-path> [repo-key]"
model: inherit
---

# /rig:hub-attach-repo

1. Add the `projects:` entry to `mani.yaml` — path `repos/<key>`, url, branch, tags, desc,
   `env` (TASK_PREFIX chosen with the user, DOCS_STRUCTURE_VERSION read from
   `tools/structure-versions`, projections per `mechanics/config.md`). Clone into
   `repos/<key>`.
2. Scaffold `specs/repo-docs/<key>/` per `mechanics/hub.md` §Repo docs layout — or, if the
   repo carries legacy in-repo docs, relocate them here (a legacy architecture doc lands as
   `architecture/overview.md`; ask on anything ambiguous). The relocation crosses two git
   trees: a filesystem move, then one commit per tree under its own policy (`core/git.md`
   §Propagation policy) — the hub-side add lands `direct`; under a repo `pr` policy the
   deletion goes up as a small attach PR immediately, the open PR marking the duplication
   window. `tasks/AGENTS.md` is written thin: the per-repo facts, then a pointer to
   `core/loop.md` — never a second home for the task model. Fill `## AI Workflow Settings`
   with the user — auto-detected values are proposals, presented as one block for a single
   confirmation round (`mechanics/config.md` §How to read), never written silently.
3. Run `/rig:docs-bootstrap` for the differential docs if the repo has none.
4. Drop the per-clone `CLAUDE.local.md` link (claude-link, `mechanics/hub.md`); install the
   verify-gate hook (`project-bootstrap/install-verify-gate.sh`). Check the repo's
   `.gitignore` covers what its recorded `BUILD_CMD`/`TEST_CMD` leave behind — report a
   miss to the user (running the gate before first commit litters the tree, and `git add
   -A` has swept artifacts into pushed history).
5. Registry entry, one commit per touched tree.
