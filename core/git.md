# Git and Repo Targeting

Open this file before the first git operation of a session or task.

## Which repo am I in

Run `git rev-parse --show-toplevel` before any git operation and confirm it names the tree
you intend. In a hub, commands at the hub root act on the *hub* repo; commands for a service
must run inside its clone under `repos/` (use `git -C <path>` rather than `cd`). Task docs
commit to the hub; code commits to the clone — one task routinely commits to both trees
under two different policies.

Two reads of a working-tree file are not corroboration — for inventory or census decisions,
read the committed object (`git show`), and re-verify counts immediately before acting.

## Propagation policy

Resolved per **landing tree** — the tree a change lands in — via the cascade:
**per-task override → repo setting → hub setting → default `pr`**. Never special-case a
rule on "being the hub"; key it on the resolved policy.

- `direct` — changes land on the base branch, no PR. Review still runs (range from
  `StartSha`, two-dot); the verification gate still guards the push. Where the commits are
  made: §Direct landing.
- `branch` / `pr` — work on a task branch (naming: `loop.md`), land via merge/PR.

The hub setting lives in `## Hub Settings` (hub default `direct`). Policies differing
across one task's landing trees cannot land atomically: the `direct`-tree record of a
change that lands elsewhere by PR is written **after** that PR merges — a deferred item or
follow-up task, never a hub commit that is false while the PR is open. The same split
governs a cross-tree doc move: a filesystem move plus one commit per tree, each under its
own policy.

## Freshness gate

Before the first write to any tree (and after every resume):

1. `git fetch` the tree's remote.
2. Classify base vs `origin/<base>`: behind, ahead, diverged — and dirty, **separately**.
   Freshness and cleanliness are different concerns: staleness can stop you; dirt is
   informational (investigate — it may be another session's in-progress work; never sweep
   it into your commit).
3. Behind and fast-forwardable → fast-forward. **Diverged on a tree whose policy is
   `direct` → stop and ask**, even in autonomous mode.
4. Branches and task worktrees fork from the **fetched ref** (`origin/<base>`), never the
   local base — this gives freshness with no clean-tree requirement.

Use a bidirectional rev-list count to distinguish ahead from diverged; `--is-ancestor`
alone conflates them.

## Sit-down protocol (solo, many machines)

- **Sit down / resume**: pull the hub and any tree you'll touch, first thing — not just in
  the pre-write instant. Resuming an in-flight branch on another machine needs an explicit
  pull of that branch; preflight only moves the base.
- **Flip `Landed:`**: list tasks with `Landed: pending`; for each, check whether its PR has
  merged (`gh pr view` / merge-base test) and stamp the date.
- **Push each small commit promptly** so the next machine sees it — except one in a
  detached task worktree, which waits for its landing (§Direct landing). A pull's success says
  nothing about which branch you are on — verify with `git rev-parse --abbrev-ref HEAD`
  before committing (a task worktree is detached and answers `HEAD`).

## Integrating before push

Before every push: fetch, then rebase onto the **ref's own upstream** — never onto the
default branch, never `--force`. A rejected push is the good outcome (it caught divergence);
integrate and retry. If the rebase moved anything, re-run verification — and re-resolve
every sha the task doc cites, checking reachability with an ancestor test: a recorded sha's
existence does not survive history rewriting.

## Direct landing

A push publishes every ancestor of the ref it sends, and every session on a machine shares
a tree's local base. So under `direct` a change commit is never made on the base in the
tree's main worktree, where a sibling session's push would publish it before its review
returns (four times, before this was a rule). `tools/base-commit-guard.sh` refuses such a
commit; its header states exactly when, and its limits.

1. **Change** — fetch, cut a detached task worktree from the fetched base, commit there
   (`<location>`, or a full clone where a linked worktree cannot build: `mechanics/hub.md`
   §Worktrees):
   `git -C <tree> worktree add --detach <location> origin/<base>`
2. **Review** — the range is run in the task worktree.
3. **Land**, once Review exits. A clone lands from the task worktree, linked or full, at
   its absolute `<location>`: `git -C <location> fetch origin`, then
   `git -C <location> rebase origin/<base>` — if that moved anything, re-verification and sha
   re-resolution apply (§Integrating before push) — then
   `git -C <location> push origin HEAD:<base>` at once, and remove it
   (`git -C <tree> worktree remove <location>`; a full clone is deleted). The clone's main
   worktree never moves its `<base>` to land: a commit ahead there is another session's,
   which pushing would publish. The hub lands through its main worktree on `<base>`:
   integrate the base there (§Integrating before push), `git rebase <base>` in the task
   worktree (the same re-verification and sha re-resolution if that moved anything),
   fast-forward, push at once, remove the worktree:
   `git -C <tree> merge --ff-only <tip>`, `git -C <tree> push origin <base>`,
   `git -C <tree> worktree remove <location>`. A commit already ahead there is bookkeeping or
   a reviewed tip, and rides along.

A fast-forward is not a commit, so the guard does not see it. Any commit of other than
bookkeeping paths takes this route, task or not: a verb that runs no review names the worktree
for itself and lands once its own checks pass. Bookkeeping commits
(`review.md` §Scope by artifact; the guard holds the path list) stay on the base in the
main worktree and push promptly — nothing on a shared base waits for a review.

## Concurrency

- One worktree per branch for anything running in parallel. Disjoint file sets do **not**
  make one tree safe: all paths share one `.git/index` (measured: 8 concurrent commits in
  one tree landed 1 of 8; across worktrees, 8 of 8). Per-agent `GIT_INDEX_FILE` trades
  loud lock errors for silent tree reverts — never use it.
- Worktrees share refs and stash with the main clone; `git commit -- <path>` bypasses the
  index. Never infer isolation from a flag's name — verify in a scratch repo.
- On a shared base (bookkeeping commits, §Direct landing): stage only your own paths,
  commit tiny, integrate often. A concurrent session's commit can absorb your unstaged files — stage promptly and
  check `git status` before committing.

## Hygiene

- Never force-push shared branches; never rewrite pushed history. Enforce conventions
  before push — residue in pushed history is permanent.
- Sub-agents never run git state changes; the driver commits (`delegation.md` — enforced
  by hook, and verify index + reflog after any delegation that touched the tree).
- Generated artifacts are verified in a clean worktree, not a working tree with unrelated
  edits.
- A commit that rewords a comment, string or doc line is refused while the phrase it removed
  still stands elsewhere in the tree, where no fix-scoped review pass looks.
  `tools/restatement-check.sh` is the control; `restatement-check.py`'s header states what it
  compares and skips, the acknowledgement, and its limits.
