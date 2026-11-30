#!/usr/bin/env bash
# SessionStart — rig's per-session setup, on every source. Four jobs:
#
# 1. Context. Prints always-on.md as additionalContext: the rules every session needs before any
#    corpus file loads at its trigger point.
# 2. Git hooks. Appends to $CLAUDE_ENV_FILE the GIT_CONFIG_* entries that define config-based git
#    hooks, so they gate only the git processes Claude Code spawns (main session and subagents):
#      hook.leak-gate-{pre-commit,commit-msg,pre-push}  tools/leak-gate.sh --git <event>
#      hook.base-commit-guard (pre-commit)              tools/base-commit-guard.sh
#      hook.restatement-check (pre-commit)              tools/restatement-check.sh
#    The entries sit above the GIT_CONFIG_COUNT the session inherits, so entries the user's
#    settings define keep their indices. The env file is sourced before each Bash call and appended
#    to again on resume: the base is captured once (RIG_GIT_CONFIG_BASE) and every index is
#    absolute from it, so a repeated block overwrites itself instead of shifting. Values carry this
#    session's own plugin root, which stays valid for the session even after an update.
# 3. Shim. Points ~/.rig at this plugin root, the stable path persisted references use (committed
#    hooks, mani tasks, docs). Only an installed rig, one running from the plugin cache, writes it:
#    a --plugin-dir session would otherwise re-point every concurrent session's references at its
#    checkout. It is written on startup only: a resume, clear or compact can run in a process that
#    started before an update, so it leaves ~/.rig as is. A ~/.rig that is not a symlink is left
#    alone.
# 4. Stamp. Records this session id under ${XDG_STATE_HOME:-~/.local/state}/rig/sessions/.
#
# The PreToolUse guards are wired in hooks.json beside this file. Plugin hooks run in every
# session wherever it launches; a hub- or clone-installed .claude/settings.json loads only from the
# launch directory and would miss sessions launched elsewhere. What each guard blocks, and its
# limits, are stated in its own script's header, not restated here.
set -u
ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
INPUT=$(cat)

if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
  q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
  T="$ROOT/tools"
  i=0
  pair() {
    printf 'export GIT_CONFIG_KEY_$((RIG_GIT_CONFIG_BASE+%d))=%s\n' "$i" "$(q "$1")"
    printf 'export GIT_CONFIG_VALUE_$((RIG_GIT_CONFIG_BASE+%d))=%s\n' "$i" "$(q "$2")"
    i=$((i+1))
  }
  {
    printf '%s\n' 'export RIG_GIT_CONFIG_BASE="${RIG_GIT_CONFIG_BASE:-${GIT_CONFIG_COUNT:-0}}"'
    for ev in pre-commit commit-msg pre-push; do
      pair "hook.leak-gate-$ev.command" "sh $(q "$T/leak-gate.sh") --git $ev"
      pair "hook.leak-gate-$ev.event" "$ev"
    done
    pair hook.base-commit-guard.command "sh $(q "$T/base-commit-guard.sh")"
    pair hook.base-commit-guard.event pre-commit
    pair hook.restatement-check.command "sh $(q "$T/restatement-check.sh")"
    pair hook.restatement-check.event pre-commit
    printf 'export GIT_CONFIG_COUNT=$((RIG_GIT_CONFIG_BASE+%d))\n' "$i"
  } >> "$CLAUDE_ENV_FILE"
fi

if command -v jq >/dev/null 2>&1; then
  SRC=$(printf '%s' "$INPUT" | jq -r '.source // empty' 2>/dev/null)
else
  SRC=$(printf '%s' "$INPUT" | sed -n 's/.*"source"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
fi
MSG=""
CACHE=$(cd "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/cache" 2>/dev/null && pwd -P) || CACHE=""
REAL=$(cd "$ROOT" 2>/dev/null && pwd -P) || REAL=""
[ "$SRC" = startup ] || CACHE=""
if [ -n "$CACHE" ] && [ -n "$REAL" ]; then
  case "$REAL" in
    "$CACHE"/*)
      if [ -e "$HOME/.rig" ] && [ ! -L "$HOME/.rig" ]; then
        MSG="rig: $HOME/.rig exists and is not a symlink; left as is, so ~/.rig paths do not reach this rig"
      else
        ln -sfn "$ROOT" "$HOME/.rig"
      fi ;;
  esac
fi

if command -v jq >/dev/null 2>&1; then
  SID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)
  case "$SID" in ""|.|..|*/*) SID="" ;; esac
  if [ -n "$SID" ]; then
    S="${XDG_STATE_HOME:-$HOME/.local/state}/rig/sessions"
    mkdir -p "$S" && : > "$S/$SID"
  fi
  jq -n --rawfile c "$ROOT/always-on.md" --arg m "$MSG" \
    '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $c}}
     + (if $m == "" then {} else {systemMessage: $m} end)'
else
  [ -z "$MSG" ] || echo "$MSG" >&2
  echo "rig: jq is not installed; the session stamp was not written" >&2
  cat "$ROOT/always-on.md"
fi
