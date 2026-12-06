# Changelog

What changed in each release of rig, newest first.

## 0.4.0 — 2026-12-06

One fix and one new option. Update the plugin. In each hub, replace the `preflight` and
`verify-gate` tasks in `mani.yaml` with the ones in `skills/project-bootstrap/mani-tasks.yaml`,
then run `mani run verify-gate --all` to reinstall each clone's gate against its base branch.

- The `preflight` and `verify-gate` mani tasks now take a clone's base branch from its mani
  project `branch:`, read through `mani describe projects --cwd`. They fall back to
  `origin/HEAD` when the project sets none. Before, they read `origin/HEAD`, which names the
  remote's default branch. A project whose work branch differs from it, such as a dev branch
  beside a prod default, got the wrong base: `verify-gate` installed the gate against the
  default branch, and `preflight` refreshed that branch and reported `ON-OTHER-BRANCH`.
  `preflight` now prints `SKIP` for a base branch that origin does not have, where it could
  stop with no status line, and its `AHEAD` line no longer says "push needed".
- `tools/range-check.sh --draft` checks the working tree against HEAD in place of a commit
  range, so a drafted fix runs through `--claims --at` before it is recommended. With `--at`,
  a second report lists each cited line whose hunk drops some of its words. `core/review.md`
  §Step 2 now has the driver draft and check a structural fix this way before recommending
  it, and, for a deletion, name the case where the deleted claim still held.

## 0.3.1 — 2026-11-30

Two fixes. Update the plugin; nothing to re-run.

- The Leak-gate hub word setting (`LEAK_GATE_HUB_WORD: allow`) now also applies in a task
  checkout that is a full clone named `<path>@<slug>` beside the repo's `mani.yaml` path.
  Before, the allow reached the repo's clone and its linked worktrees. A full clone has its
  own git directory, though, so the gate could not tie it back to the repo and warned on the
  word "hub" there. The gate now recognizes such a clone beside the path's real location, and
  beside the link itself when the `mani.yaml` path is a symlink. A full clone anywhere else
  still gets the warning.
- A task in a linked worktree of a repo clone now lands the way a full-clone task already did:
  rebase onto `origin/<base>`, then push `HEAD:<base>`. Before, the landing route
  fast-forwarded the clone's main worktree base and pushed from there. That could publish
  another session's commit sitting on that base ahead of origin. The hub's own landing keeps
  the fast-forward route.

## 0.3.0 — 2026-11-30

Fixes and one new setting. Update the plugin, then re-run `install-registry-guard.sh` in each
project where you installed the registry guard.

- The registry and close guard hooks now start from a project path that contains a space.
  `install-registry-guard.sh` wrote each guard's PreToolUse entry as a shell-form command with
  an unquoted `${CLAUDE_PROJECT_DIR}`, so a space in the path split the command and the hook
  never ran. It now writes the entry in exec form (`"args": []`). A re-run puts an entry that
  an older run wrote into exec form. An entry you edited by hand is still recognized by the
  hook's filename and left as it is.
- `tools/docs-scan.py` now checks the pointers in the tier guide of `tasks/` and
  `design-documents/`: the `AGENTS.md` there, or a `CLAUDE.md` that is not a symlink. Before,
  the scan skipped those directories whole, so dead or old-form pointers in their guides passed
  a clean audit. Task records and design documents are still skipped. A docs audit may now
  report pointers it missed before.
- New setting, Leak-gate hub word (`LEAK_GATE_HUB_WORD`, in a repo's `env` in `mani.yaml`).
  `allow` turns off the leak gate's warning on the word "hub" toward a repo whose own docs
  define the term. Every blocking check still runs there, and every other repo keeps the
  warning.

## 0.2.0 — 2026-11-30

A new check in the review step. Update the plugin. To turn the check on in a repo, set its
Test paths setting.

- New tool `tools/base-pass-check.sh` lists each new or changed test case that already passes
  on the code before the change. Such a case could pass without the change, so it may not be
  able to fail. The tool runs the repo's test command twice in temporary worktrees: once at the
  review range's head, and once at the range's base with the head's test files. It reads
  verdicts from `PASS <name>` / `FAIL <name>` lines in the suite's output. A
  `# pins-existing: <why>` comment on or directly above a case exempts a case that deliberately
  pins existing behavior. The review step now runs it in the background on every range. Its
  output stays out of the reviewer's brief, a flagged case is triaged as a mechanical finding,
  and the reviewer judges each `pins-existing` reason the diff adds. It never blocks a push.
- New setting, Test paths (`TEST_PATHS`, under `## AI Workflow Settings`, projected to `env`).
  It holds the repo's test files as git pathspecs separated by whitespace. While it or the
  test command is empty, the tool reports the repo as unconfigured and checks nothing.
- `tools/backlog.sh` now indexes the committed tree instead of the working tree. A rebuild in
  a checkout shared between sessions no longer picks up another session's uncommitted edits. A
  hub with no commits still falls back to the working tree, with a note on stdout.

## 0.1.2 — 2026-11-30

Fixes. Update the plugin; nothing else to do.

- The clone push gate's settled `cd` chain now admits quoted arguments. A leading
  `cd` followed by, for example, `git commit -m "a quoted message"` and a push was
  treated as unsettled because of the quotes, so the gate still tested the shell's
  stale current directory, and a failing suite there could deny a push to the
  directory the `cd` named. Quoted strings in the commands after the `cd`s are now
  read as data: they cannot change the shell's directory, and a push inside one is
  still judged on its own. A word that quoting disguises as `cd` still unsettles
  the chain, and `eval` now unsettles it too, since a quoted argument could hand
  it a directory change.

## 0.1.1 — 2026-11-30

Fixes. Update the plugin; nothing else to do.

- The clone push gate no longer runs an unrelated checkout's tests. When the commands
  before a push are only literal `cd` commands into existing directories, followed by
  plain commands that do not change directory, the gate now tests only the directory
  that `cd` chain names. Before, it also tested the shell's current directory, so a
  failing suite in a clone the shell had been left in could deny a push to a different
  clone. Any other command shape still gates both directories, as before.
- `range-check` now exits 3 when a fix narrows a list at a cited line (for example,
  "a, b, c and d" cut to "a and b"), so the review step's deletion rule catches a
  narrowing that carries no marker word.

## 0.1.0 — 2026-11-29

Initial dev release. The task loop — gather, change, review, propagate, close — as a
Claude Code plugin: thin verb skills over a normative core, a mechanical guard suite
(word budgets, leak gate, verification and review gates), and multi-repo hub support.
