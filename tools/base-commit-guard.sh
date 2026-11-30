#!/usr/bin/env sh
# base-commit-guard.sh — a git pre-commit hook: change commits never sit on a shared base branch.
# Why: a push publishes every ancestor of the ref it sends, so a commit made on the base in a
# tree's main worktree is published by any other session's push, before its review returns. The
# flow that replaces it — a detached task worktree, landed after review — is core/git.md
# §Direct landing's; this hook is its control.
#
# Called by git's config-based hooks (hooks/session-start.sh's env block), from the top level of the
# worktree being committed in. It refuses (stderr, exit 1) only when all of these hold:
#   - the tree is a hub root, or a clone under a hub's repos/ (the hub is the directory whose
#     AGENTS.md carries `Hub structure version`, mechanics/hub.md §Locating the hub);
#   - it is the tree's main worktree — a linked worktree always passes;
#   - origin has at least one remote-tracking ref, so there is a shared base to protect;
#   - HEAD is on the base branch, the target of refs/remotes/origin/HEAD, compared by full
#     ref name — a detached HEAD or any other branch passes;
#   - a staged path is not bookkeeping. A clone has no bookkeeping paths, so there any staged
#     path refuses. In a hub the bookkeeping paths are core/review.md §Scope by artifact's
#     Bookkeeping tier, by path, plus the derived indexes and a repo's loop-telemetry reports:
#     `bookkeeping` below is the list.
#     A tier guide (AGENTS.md, CLAUDE.md) is never bookkeeping, wherever it sits.
# With origin/HEAD unset in such a tree, or pointing outside refs/remotes/origin/, the base
# cannot be named, so it refuses and prints the fix; passing there would switch the guard off
# with no sign. For the same reason it refuses when the staged paths cannot be read.
#
# Threat model: an agent committing where it always has. Not an agent evading the guard.
# Limits:
#   - git runs no pre-commit hook for a clean merge, a cherry-pick, a revert or
#     `rebase --continue`. Landing depends on the first: a fast-forward of the base is not a
#     commit. A merge concluded by hand does run it and passes here (MERGE_HEAD), or the
#     incoming side's published paths would refuse: merges are outside this guard. A
#     cherry-pick or revert that stopped on a conflict also runs it when concluded, and is
#     refused like any other commit.
#   - `--no-verify` and a hook or config override are not denied here.
#   - A path cannot say what a file is: a task whose deliverable is sink entries still commits
#     them on the base.
#   - A clone symlinked into repos/ is not seen as one: git reports its physical path.
#   - It gates only git processes the session env reaches, and needs git 2.54 or later for
#     config-based hooks.
# Paths are read one per line with core.quotePath off. A path git still quotes — one holding a
# newline, a double quote, a backslash or a control character — is never bookkeeping.
set -u
export LC_ALL=C
unset GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS

TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
[ -n "$TOP" ] || exit 0
GD="$(git rev-parse --absolute-git-dir 2>/dev/null)"
CD="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
[ -n "$GD" ] && [ "$GD" = "$CD" ] || exit 0

is_hub() { grep -q 'Hub structure version' "$1/AGENTS.md" 2>/dev/null; }
KIND=""
if is_hub "$TOP"; then
  KIND=hub
else
  D="$(dirname "$TOP")"
  while [ -n "$D" ] && [ "$D" != "/" ] && [ "$D" != "." ]; do
    if is_hub "$D"; then
      case "$TOP/" in "$D/repos/"*) KIND=clone ;; esac
      break
    fi
    D="$(dirname "$D")"
  done
fi
[ -n "$KIND" ] || exit 0

[ -n "$(git for-each-ref --count=1 refs/remotes/origin 2>/dev/null)" ] || exit 0
HEADREF="$(git symbolic-ref -q HEAD)" || exit 0
BASEREF="$(git symbolic-ref -q refs/remotes/origin/HEAD)" || BASEREF=""
case "$BASEREF" in refs/remotes/origin/?*) BASE="${BASEREF#refs/remotes/origin/}" ;; *) BASE="" ;; esac
if [ -z "$BASE" ]; then
  echo "base commit guard: cannot name the base branch of $TOP — refs/remotes/origin/HEAD is unset or does not point under refs/remotes/origin/, so this commit is refused. Set it once: git -C \"$TOP\" remote set-head origin -a" >&2
  exit 1
fi
[ "$HEADREF" = "refs/heads/$BASE" ] || exit 0
[ -f "$GD/MERGE_HEAD" ] && exit 0

# $1: a staged path, relative to the hub root.
bookkeeping() {
  case "$1" in
    AGENTS.md|CLAUDE.md|*/AGENTS.md|*/CLAUDE.md) return 1 ;;
    specs/backlog.md|specs/registry.md) return 0 ;;
    specs/features/?*/?*|specs/system/decisions/?*|specs/system/gotchas/?*) return 0 ;;
    specs/repo-docs/?*/?*) ;;
    *) return 1 ;;
  esac
  REST="${1#specs/repo-docs/}"; REST="${REST#*/}"
  case "$REST" in
    registry.md|tasks/?*/?*|loop-telemetry/?*|architecture/decisions/?*|architecture/gotchas/?*) return 0 ;;
  esac
  return 1
}

unreadable() {
  echo "base commit guard: cannot read the staged paths in $TOP ($1), so this commit on $BASE is refused." >&2
  exit 1
}
git diff --cached --quiet --no-renames 2>/dev/null; RC=$?
[ "$RC" -eq 0 ] && exit 0
[ "$RC" -eq 1 ] || unreadable "git diff --cached exited $RC"
N=0; READ=0; SHOWN=""
STAGED="$(git -c core.quotePath=false diff --cached --no-renames --name-only 2>/dev/null)" \
  || unreadable "git diff --cached --name-only failed"
while IFS= read -r P; do
  [ -n "$P" ] || continue
  READ=$((READ+1))
  [ "$KIND" = hub ] && bookkeeping "$P" && continue
  N=$((N+1))
  [ "$N" -le 5 ] && SHOWN="$SHOWN
  $P"
done << EOF
$STAGED
EOF
[ "$READ" -gt 0 ] || unreadable "the index differs from HEAD but its path list came back empty"
[ "$N" -gt 0 ] || exit 0

[ "$N" -gt 5 ] && SHOWN="$SHOWN
  … and $((N-5)) more"
if [ "$KIND" = hub ]; then
  WHAT="$N staged path(s) that are not bookkeeping"; WT="$TOP/.claude/worktrees/<task-slug>"
else
  WHAT="$N staged path(s)"; WT="$TOP@<task-slug>"
fi
cat >&2 << EOF
base commit guard: refusing a commit on $BASE in the main worktree of $TOP — $WHAT:$SHOWN
A commit on a shared base is published by any other session's push, before its review returns.
Make change commits in a detached task worktree and land them after review
(core/git.md §Direct landing; location, mechanics/hub.md §Worktrees):
  git -C "$TOP" worktree add --detach "$WT" origin/$BASE
EOF
exit 1
