#!/usr/bin/env sh
# restatement-check.sh — the entry for restatement-check.py: a commit that rewords a claim is
# refused while a copy of the old wording still stands in the tree.
# What it compares, when it refuses, the acknowledgement and its limits are stated in
# restatement-check.py's header, never here.
# Called by git's config-based hooks (hooks/session-start.sh's env block) as a pre-commit hook, from the
# top level of the worktree being committed in. The tool's exit 0 passes and its exit 3 is
# git's refusal. When the check cannot run — python3 absent, or exiting anything else, a 1 from
# an interpreter that failed before the tool ran included — it says so on stderr and passes. It
# runs in every repository the session commits in, so a refusal there would stop every commit
# the session makes, and git shows a passing hook's stderr: the commit's output carries the
# notice.
set -u
HERE="$(cd "$(dirname "$0")" && pwd -P)"
if command -v python3 >/dev/null 2>&1; then
  python3 "$HERE/restatement-check.py"
  RC=$?
  [ "$RC" = 0 ] && exit 0
  [ "$RC" = 3 ] && exit 1
  echo "restatement check: failed (python3 exited $RC), so this commit was not checked for surviving copies of the wording it removes. Run tools/restatement-check.py by hand, from the worktree's top level, to see the error." >&2
else
  echo "restatement check: cannot run — python3 is not on PATH — so this commit was not checked for surviving copies of the wording it removes." >&2
fi
exit 0
