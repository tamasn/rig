#!/usr/bin/env sh
# leak-gate.sh — the entry for leak-gate.py's three modes: hub identifiers never leave the hub.
# What it blocks, where it fires and its limits are stated in leak-gate.py's header, never here.
# `--git <event> [args]`: called by git's config-based hooks (hooks/session-start.sh's env block), from
# the repo's top level, stdin passed through; python3's exit 0 or 1 is git's answer. `--tree <dir>
# --hub <hub> [--deny <file>] [--exclude-standard]`: asked for explicitly, so python3's exit 0 or 1
# passes through and a check that cannot run exits 2 wherever it runs (python3 reports its own exit
# 2). Otherwise:
# the PreToolUse(Bash) hook, wired in the rig plugin's hooks/hooks.json, so it runs on every Bash
# call in every project: the glob below, matched on the command alone, keeps python3 off every
# command that cannot be a git commit, push, merge, cherry-pick, rebase, am or revert or a gh pr
# write. When the check itself cannot run — python3 absent, or (git mode) exiting other than 0
# or 1, or (PreToolUse) exiting non-zero — it stops the operation only when it plausibly aims at
# a hub clone (a hub above the cwd as given or as its physical path, a repos/ path in the command,
# or in git mode a hub above the clone the git dir belongs to, so a linked worktree outside the hub
# counts); elsewhere it passes, as it would have with a working check. Deny JSON here is a fixed
# literal, so no jq is needed.
set -u
near_hub() {
  case "$CMD" in *repos/*) return 0 ;; esac
  B="${CWD:-${CLAUDE_PROJECT_DIR:-$PWD}}"
  for D in "$B" "$(CDPATH= cd -- "$B" 2>/dev/null && pwd -P)" ${CLONE:+"$CLONE"}; do
    while [ -n "$D" ] && [ "$D" != "/" ] && [ "$D" != "." ]; do
      grep -q 'Hub structure version' "$D/AGENTS.md" 2>/dev/null && return 0
      D="$(dirname "$D")"
    done
  done
  return 1
}
CLONE=""
HERE="$(cd "$(dirname "$0")" && pwd -P)"
if [ "${1:-}" = "--git" ]; then
  CMD=""; CWD="$PWD"
  if command -v python3 >/dev/null 2>&1; then
    python3 "$HERE/leak-gate.py" "$@"
    RC=$?
    [ "$RC" -le 1 ] && exit "$RC"
    MSG="Leak gate failed (python3 exited $RC), so this git operation was not checked for hub identifiers. Run tools/leak-gate.py --git by hand to see the error."
  else
    MSG="Leak gate cannot run: python3 is not on PATH, so this git operation cannot be checked for hub identifiers. Install python3, then retry."
  fi
  CLONE="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  CLONE="${CLONE:+$(dirname "$CLONE")}"
  near_hub || exit 0
  echo "$MSG" >&2
  exit 1
fi
if [ "${1:-}" = "--tree" ]; then
  command -v python3 >/dev/null 2>&1 \
    || { echo "Leak gate cannot run: python3 is not on PATH, so the tree was not checked for hub identifiers. Install python3, then retry." >&2; exit 2; }
  python3 "$HERE/leak-gate.py" "$@"
  RC=$?
  [ "$RC" -le 2 ] && exit "$RC"
  echo "Leak gate failed (python3 exited $RC), so the tree was not checked for hub identifiers. Run tools/leak-gate.py --tree by hand to see the error." >&2
  exit 2
fi
INPUT="$(cat)"
if command -v jq >/dev/null 2>&1; then
  F="$(printf '%s' "$INPUT" | jq -r '(.cwd // ""), (.tool_input.command // "")' 2>/dev/null)"
  CWD="${F%%
*}"
  CMD="${F#*
}"
else
  # Claude Code sends the payload on one line: each value is captured to its own closing quote,
  # stepping over escaped ones; \\ is set aside so that its second backslash pairs with nothing
  # after it.
  _J1="$(printf '\001')"; _JT="$(printf '\t')"
  _jstr() {
    printf '%s' "$INPUT" | sed -En 's/.*"'"$1"'"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)".*/\1/p' \
      | sed -e '2,$d' -e 's/\\\\/'"$_J1"'/g' -e 's/\\"/"/g' -e 's/\\t/'"$_JT"'/g' -e 's/\\n/\
/g' -e 's/'"$_J1"'/\\/g'
  }
  CMD="$(_jstr command)"
  CWD="$(_jstr cwd)"
fi
case "$CMD" in
  *git*commit*|*git*push*|*git*merge*|*git*cherry-pick*|*git*rebase*|*git*revert*|*git*[[:space:]]am*|*gh*pr[[:space:]]*) ;;
  *) exit 0 ;;
esac
deny() {
  near_hub || exit 0
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}' "$1"
  exit 0
}
command -v python3 >/dev/null 2>&1 \
  || deny "Leak gate cannot run: python3 is not on PATH, so it cannot check this git or gh pr command for hub identifiers. Install python3, then retry."
OUT="$(printf '%s' "$INPUT" | python3 "$HERE/leak-gate.py" 2>/dev/null)" \
  || deny "Leak gate failed (python3 exited non-zero), so this git or gh pr command was not checked for hub identifiers. Run tools/leak-gate.py by hand on the payload to see the error."
printf '%s' "$OUT"
exit 0
