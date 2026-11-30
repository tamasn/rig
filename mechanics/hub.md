# Hubs

A **hub** is the root for a group of related repositories: no application code — only
cross-repo documentation, the repo manifest, playbooks, and ephemeral coordination memory.
The actual repos are cloned (gitignored) under `repos/`. A single-repo project is a hub of
one. **Single-home rule**: a fact constraining more than one repo lives in the hub
(`specs/system/`); a repo-internal fact lives in that repo's `<DOCS_DIR>`; a shared
term/decision lives only in the hub, repo docs link up.

## Hub layout

```
<hub-root>/
  AGENTS.md (+ CLAUDE.md symlink)   # org tier; ## Hub Settings: Hub name, Hub structure
                                    # version, Task prefix (hub tier), Propagation
                                    # (hub default direct). Version values come from
                                    # tools/structure-versions — the single home
  mani.yaml                         # repo inventory + native mani config: per project —
                                    # path, url, branch, tags, desc, env (TASK_PREFIX,
                                    # DOCS_STRUCTURE_VERSION, ISSUE_TRACKER, BUILD_CMD,
                                    # TEST_CMD, LINT_CMD); tasks: build/test/preflight/
                                    # claude-link/verify-gate. No root-level env;
                                    # sync_gitignore: false
  .gitignore                        # repos/* (keeps repos/.gitkeep), specs/epics/*/;
                                    # no per-repo lines
  .restatement-ignore               # paths the restatement check skips; seeded from
                                    # hub-bootstrap/restatement-ignore, format in
                                    # tools/restatement-check.py's header
  specs/
    AGENTS.md (+ CLAUDE.md)         # routing tier
    registry.md                     # derived routing index (mechanics/registry.md)
    backlog.md                      # derived deferred-findings index (core/knowledge.md)
    system/                         # cross-repo: decisions/, gotchas/; as needed:
                                    #   dependency-graph.md, contracts.md, glossary.md
                                    #   external-docs.md iff external mode (then
                                    #   decisions/, gotchas/ hold hub-workflow entries)
    features/<FEAT-ID>-<slug>/      # ALL features (mechanics/features.md)
    epics/<FEAT-ID>/                # ephemeral, gitignored
    workflows/                      # cross-repo playbooks
    repo-docs/<repo-key>/           # every repo's own docs (below)
  repos/<repo>/ …                   # gitignored clones
```

Every layout directory carries a `.gitkeep` — empty directories do not survive a clone
(6 of 8 vanished on a real one), and the layout must hold on every machine. Verbs still
`mkdir -p` before writing into a sink.

Every `AGENTS.md` has a `CLAUDE.md` symlink alongside. Deeper directories take precedence.
No tier file restates a rule the corpus owns; it names the per-repo facts and points
(68 repo tier files restating the task model is how a hub ends up teaching the retired one).

## Repo docs layout

`<DOCS_DIR>` always resolves to `<hub>/specs/repo-docs/<repo-key>/`, where `<repo-key>` is
the `projects:` key in `mani.yaml` whose `path` matches the clone — or, for the hub's own
tier, the hub directory name: the hub has real tasks and needs no `mani.yaml` entry; its
task prefix is homed per `mechanics/config.md` §The settings. `/rig:hub-bootstrap` creates
the hub tier:

```
specs/repo-docs/<repo-key>/
  AGENTS.md (+ CLAUDE.md)           # repo stack/standards + ## AI Workflow Settings
                                    # (Propagation policy, prefixes)
  architecture/                     # differential intent docs; as needed: overview.md
                                    #   (canonical home for a relocated legacy
                                    #   architecture doc), glossary.md, error-handling.md,
                                    #   navigation.md, test-exemplars.md
    decisions/  gotchas/            # entry sinks (below)
  tasks/
    AGENTS.md (+ CLAUDE.md)         # thin: names the sinks and points — core/loop.md for
                                    #   the task model, config.md §The settings for the
                                    #   prefix, external-docs.md §Detection for the mode.
                                    #   It restates neither value.
    <TASK-ID>/summary.md            # permanent task dirs (core/loop.md)
  design-documents/                 # externally-authored source material + index.md
  loop-telemetry/                   # /rig:task-retro reports + derived index.md
  registry.md                       # active tasks roll-up (mechanics/registry.md)
```

## Locating the hub

Walk up from cwd; a directory is the hub root when its `AGENTS.md` carries
`Hub structure version` under `## Hub Settings` (normally beside `mani.yaml`). Found → read
`specs/registry.md` first for routing. Not found → the repo is not adopted into a hub: stop
and surface (`/rig:hub-attach-repo`), don't improvise a layout. A stamp behind
`tools/structure-versions` → migrate first (`hub-migration.md`).

**Per-clone guide link**: upward traversal from `repos/<key>/` reaches the hub's org tier
but never the sibling subtree `specs/repo-docs/<key>/`. The `claude-link` mani task drops a
git-excluded `CLAUDE.local.md` symlink → `../../specs/repo-docs/<key>/CLAUDE.md` in each
clone; run `mani run claude-link` after `mani sync`.

## mani vs git

Single-repo work (stage, commit, branch, push, PR) → direct `git` inside that clone.
Hub-wide fan-out → `mani`: `mani sync` (clone/update all), `mani sync --status`,
`mani exec --tags <tag> 'git <cmd>'`, `mani run <task> --projects <key>`. The manifest is
the source of truth, not the tool — fall back to `git -C <path>` loops if `mani` is absent.

## Worktrees

Linked worktrees live beside their clone under `repos/`, `@`-separated:

```
git -C repos/<repo-key> worktree add ../<repo-key>@<slug> <branch>
```

`<slug>` = branch name with `/` → `-`; a detached task worktree (`core/git.md` §Direct
landing) takes the task's slug. Safe: the path is hub-gitignored, and `mani` touches only
registered `path:` entries. A clone `tools/clone-worktree-guard.sh` refuses takes a full local
clone at that path instead; the refusal prints the recipe. The hub's own go under
`.claude/worktrees/<slug>`; add `.claude/worktrees/` to `.git/info/exclude`. Provision the
gate: copy the clone's git-excluded `.claude/` files (`git status --ignored`, bar
`worktrees/`) into the worktree's, which may exist; `mani` sees neither kind
(`mechanics/config.md` §Hook homes).

## Entry sinks

Sinks: `specs/system/{decisions,gotchas}/` (hub tier) and
`<DOCS_DIR>/architecture/{decisions,gotchas}/` (repo tier) — one file per entry, no index,
no frontmatter. Read both tiers: hub inherits down, repo extends; never duplicate an entry
across tiers.

**Filename**: `<YYYY-MM-DD>-<WRITER>-<slug>.md`, writer = owning `<TASK-ID>`, else one of
`grill|brainstorm|debug|repair|bootstrap|manual`. Canonical regex:

```
^[0-9]{4}-[0-9]{2}-[0-9]{2}-([A-Z]{2,6}-([0-9]{4}|[0-9a-f]{12})|grill|brainstorm|debug|repair|bootstrap|manual)-[a-z0-9-]+\.md$
```

Filename collision → append `-2`, `-3`; never overwrite. **Read predicate**: `[0-9]*.md` is
exactly the entry set (every entry starts with a digit; no schema file does).

**Supersession (decisions only)**: a changed decision is a *new* entry whose first body
line is `**Supersedes:** <filename>[, ...]`, carrying the predecessor's full
surviving content forward. `<filename> (<scope>)` supersedes only that scope; the entry stays
live (grammar: `tools/docs-scan.py`). Once per session before relying on decisions:

```
awk 'FNR<=3 && /^\*\*Supersedes:\*\*/ {print FILENAME": "$0}' <sink>/[0-9]*.md
```

**Governing invariant**: a write touches only the entry it is about. Correcting a gotcha
edits that gotcha's own file (gotchas have no supersession); marking A superseded is a
write on B's first line, never on A.
