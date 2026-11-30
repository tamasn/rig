# Settings

Workflow settings, their homes, and how to read them. The hub-hosted `AGENTS.md` plus
`mani.yaml` `env` are the single source of truth — never read project settings from
`~/.claude/CLAUDE.md` (user preferences, not project config).

## The settings

| Setting | Default | Home |
|---|---|---|
| Docs directory | `<hub>/specs/repo-docs/<key>/` (fixed) | structural (`mechanics/hub.md`) |
| Propagation | `pr` (hub tier: `direct`) | `## AI Workflow Settings`; hub tier: `## Hub Settings` |
| Default branch | auto-detect | `## AI Workflow Settings` (projected to mani `branch:`) |
| Issue tracker | auto-detect → `github`/`jira`/`none` | `## AI Workflow Settings` (projected to `env`) |
| Build / Test / Lint command | empty = auto-detect/skip | `## AI Workflow Settings` (projected to `env`, then each clone's `settings.local.json`) |
| Test paths | empty = `tools/base-pass-check.sh` reports unconfigured | `## AI Workflow Settings` (projected to `env`) |
| Task prefix | derived 2–6 letter tag, stable once chosen | `mani.yaml` `env.TASK_PREFIX`; hub tier: `## Hub Settings` |
| Docs structure version | current value: `tools/structure-versions` | `mani.yaml` `env.DOCS_STRUCTURE_VERSION` |
| Leak-gate hub word | `warn` | `mani.yaml` `env.LEAK_GATE_HUB_WORD`; `allow` = "hub" is the repo's own documented term, so the word-warn is off toward it (blocks unchanged) |

Two axes: **choice** (user-set — except the structure version, stamped by
the bootstrap/attach verbs from `tools/structure-versions`) and **storage** (the home vs
*projections*). The `env` copy serves tooling that cannot parse prose; the prose block
wins (§How to read).

## How to read

1. Resolve the hub and `<repo-key>` (`mechanics/hub.md` §Locating). No hub → hard stop;
   every repo is hub-adopted.
2. Read `## AI Workflow Settings` in `<hub>/specs/repo-docs/<key>/AGENTS.md` plus the
   project's `mani.yaml` `env`.
3. Per setting: prose-block value wins over its projection.
4. Missing setting → auto-detect, but detected values are **proposals**: the verb
   presents the filled block for one confirmation round, never writing a default the user
   did not see. An **absent block** is reported, never silently auto-detected (7 of 67
   repos had none; the projection carried the right values, so it went unseen for months).
   Detection: branch via `git symbolic-ref` / `git remote show origin` /
   first of `main`/`develop`/`master`; tracker via the GitHub remote check, else JIRA-key
   heuristics, else `none`; prefix as a short tag from the project name or tracker key.

## Hook homes

The verification-gate hook (pre-push build/test, `core/review.md`) lives by default in each
clone's git-excluded `.claude/settings.local.json`, installed by
`project-bootstrap/install-verify-gate.sh` (path load-bearing — hub mani tasks shell to it;
a missing installer fails loudly, never "skip"). A linked worktree or full clone gets those
git-excluded `.claude/` files (`mechanics/hub.md` §Worktrees). A repo may instead
**commit** hook and `env` to `.claude/settings.json` — the gate then arrives with a pull, at
the cost of an unpolluted shared repo. The hook reads either home, local first.
`project-bootstrap/install-registry-guard.sh` installs two hub guards — registry, and close
(`close-check.sh` on the close commit, `core/loop.md` §Close) — as PreToolUse hooks in the
committed `.claude/settings.json` and as pre-commit hooks in local git config, which see a
one-call stage-and-commit; `--git-hooks` per clone. The hub has no build gate.
`tools/leak-gate.sh` (also PreToolUse), `tools/base-commit-guard.sh` and
`tools/restatement-check.sh` are git hooks `hooks/session-start.sh` defines,
`tools/clone-push-gate.sh` a PreToolUse one in `hooks/hooks.json`. `docs-audit.sh` (with
`budget-check.sh --registry` and `--hub`) runs under `/rig:docs-audit`.
