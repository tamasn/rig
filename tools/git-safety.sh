#!/usr/bin/env sh
#
# git-safety.sh — PreToolUse(Bash) backstop for destructive git ops.
#
# Wired as a PreToolUse(Bash) hook. It is the regex
# counterpart to `permissions.ask` globs in the user's settings: those globs
# catch a destructive flag only when it sits immediately after the command or
# after positional args, so a git option *before* the subcommand slips past
# (e.g. `git -c foo=bar push --force` — the command starts `git -c ...`, not
# `git push ...`, so `Bash(git push --force*)` never matches). This hook closes that gap.
#
# Behavior: emit permissionDecision "ask" (a confirmation prompt) for a
# force-push / hard-reset / clean-force / branch-delete in ANY flag position,
# then let the user confirm. It never hard-denies — "ask" matches the existing
# gate's philosophy (deny > ask > allow) and, being ask-only, a liberal regex
# costs at most one extra confirmation, never a wrongful block. Overlap with the
# globs is harmless: ask + ask = one prompt.
#
# Contract (the PreToolUse hook protocol):
#   - stdin: JSON with .tool_name and .tool_input.command (Bash).
#   - To ASK: print hookSpecificOutput.permissionDecision = "ask" on stdout, exit 0.
#   - Otherwise: exit 0 silent (normal permission flow, incl. the globs, applies).

set -u

INPUT="$(cat)"

if command -v jq >/dev/null 2>&1; then
  TOOL_NAME="$(printf '%s' "$INPUT" | jq -r '.tool_name // empty')"
  CMD="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty')"
else
  TOOL_NAME="$(printf '%s' "$INPUT" | sed -n 's/.*"tool_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
  CMD="$(printf '%s' "$INPUT" | sed -En 's/.*"command"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)".*/\1/p' | head -n1 | sed 's/\\[nt]/ /g')"
fi

[ "$TOOL_NAME" = "Bash" ] || exit 0
[ -n "$CMD" ] || exit 0

# Only git commands are interesting.
case "$CMD" in
  *git*) ;;
  *) exit 0 ;;
esac

REASON=""
# Token match: subcommand and flag are checked independently (as whitespace- or
# edge-delimited tokens) so a combined flag cluster (`-fd`, `-xdf`) or a flag
# that immediately follows the subcommand still matches. Flag position relative
# to the subcommand does not matter — that is the whole point of the backstop.
has() { printf '%s\n' "$CMD" | grep -Eq "$1"; }
# tok PATTERN -> a regex matching PATTERN as a whitespace/edge-delimited token.
# PATTERN is always the format ARGUMENT (printf's format string is the first
# operand), so a leading-dash pattern like -f / --hard is not read as an option.
tok() { printf '(^|[[:space:]])%s([[:space:]]|$)' "$1"; }

if has "$(tok 'push')" && { has "$(tok '--force(-with-lease)?')" || has "$(tok '-f')"; }; then
  REASON="Force-push detected. This can overwrite remote history — never force-push a shared branch (main/develop/release). Confirm the target is your own branch."
elif has "$(tok 'reset')" && has "$(tok '--hard')"; then
  REASON="\`git reset --hard\` discards uncommitted changes irreversibly. Confirm nothing valuable is uncommitted."
elif has "$(tok 'clean')" && has "$(tok '-[A-Za-z]*f[A-Za-z]*')"; then
  REASON="\`git clean -f\` permanently deletes untracked files. Confirm none are wanted (investigate unexpected files first)."
elif has "$(tok 'branch')" && has "$(tok '(-[dD]|--delete)')"; then
  REASON="Branch deletion detected. Confirm the branch is merged / no longer needed."
fi

[ -n "$REASON" ] || exit 0

if command -v jq >/dev/null 2>&1; then
  jq -n --arg r "$REASON" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "ask",
      permissionDecisionReason: $r
    }
  }'
else
  _safe="$(printf '%s' "$REASON" | tr '\n' ' ' | sed 's/"/\\"/g')"
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$_safe"
fi
exit 0
