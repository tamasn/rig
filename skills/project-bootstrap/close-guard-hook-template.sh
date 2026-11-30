#!/usr/bin/env sh
#
# close-guard-hook.sh — PreToolUse(Bash) and git pre-commit close-commit gate (core/loop.md §Close).
# Makes "a failed close-check blocks the close commit" true mechanically:
# denies any git commit whose STAGED task summary flips Status: to done/abandoned
# unless close-check.sh passes on the staged content.
#
# Trigger is content, not the commit message (a message pattern is evadable): a
# MODIFIED tasks/*/summary.md whose cached diff adds a Status: done|abandoned line.
# ADDED files are deliberately out of scope — debt-carryover and imports create
# already-closed dirs whose EndSha is stamped in a documented second commit.
#
# Contract — two modes, as in registry-guard-hook-template.sh, which says why. PreToolUse (no
# argument): stdin JSON with .tool_name, .tool_input.command and .cwd; deny via
# hookSpecificOutput JSON; otherwise exit 0 silent. Without jq the payload is parsed by sed and
# the deny built by printf, as in the registry guard. git (`--git pre-commit`, from the hub's
# local-config hook): the one tree is the cwd's, the index git is about to commit; a deny
# prints to stderr and exits 1. close-check.sh resolves via $CLOSE_CHECK (tests), then ~/.rig/tools. A
# missing close-check DENIES loudly — this guard fails closed by design.
#
# Trees checked: the payload's .cwd tree, CLAUDE_PROJECT_DIR's and the hook's own cwd's,
# each once. A worktree session sets CLAUDE_PROJECT_DIR to the MAIN clone, so reading it
# alone missed a close staged in the worktree; reading the cwd alone would drop the
# CLAUDE_PROJECT_DIR tree a nested-clone or non-repo cwd commits to with `git -C`. Each tree is checked from its
# toplevel: the staged paths are root-relative, and both the per-file diff and
# close-check's --as read them from the cwd. Paths are listed NUL-delimited, because git
# C-quotes a path holding a quote, a backslash or a control character even under
# core.quotepath=off, and the quoted name never matches. They are then read one per line,
# never split on whitespace; a task path holding a newline (or a \001 byte, which stands in
# for one) cannot be, so it denies. A deny names the tree whose index it read.

set -u
# Byte semantics for every stage: in a UTF-8 locale BSD tr stops at an invalid byte and BSD
# grep's [^/] does not match one, so a non-UTF-8 path would hide the paths it touches.
export LC_ALL=C
# An inherited global pathspec mode empties a glob listing or makes --literal-pathspecs fatal.
unset GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS

GIT_MODE=0
HAVE_JQ=0
command -v jq >/dev/null 2>&1 && HAVE_JQ=1
if [ "${1:-}" = "--git" ]; then
  GIT_MODE=1
  PAYLOAD_CWD=""
else
  INPUT="$(cat)"
  if [ "$HAVE_JQ" = 1 ]; then
    TOOL_NAME="$(printf '%s' "$INPUT" | jq -r '.tool_name // empty')"
    CMD="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty')"
    PAYLOAD_CWD="$(printf '%s' "$INPUT" | jq -r '.cwd // empty')"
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
    TOOL_NAME="$(printf '%s' "$INPUT" | sed -n 's/.*"tool_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
    CMD="$(_jstr command)"
    PAYLOAD_CWD="$(_jstr cwd)"
  fi
  [ "$TOOL_NAME" = "Bash" ] || exit 0
  [ -n "$CMD" ] || exit 0
  case "$CMD" in
    *git*commit*) ;;
    *) exit 0 ;;
  esac
fi

deny() {
  if [ "$GIT_MODE" = 1 ]; then
    printf 'close guard: commit refused.\n%s\n' "$1" >&2
    exit 1
  elif [ "$HAVE_JQ" = 1 ]; then
    jq -n --arg r "$1" \
      '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  else
    # Control characters become spaces, then \ and " are escaped, in that order.
    _safe="$(printf '%s' "$1" | tr '\000-\037' ' ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$_safe"
  fi
  exit 0
}

NL='
'
TREES=""
# The git mode reads only its cwd: a session's CLAUDE_PROJECT_DIR leaks into the commit's env.
PROJ="${CLAUDE_PROJECT_DIR:-}"
[ "$GIT_MODE" = 0 ] || PROJ=""
for D in "$PAYLOAD_CWD" "$PROJ" .; do
  [ -n "$D" ] || continue
  T="$(cd "$D" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$T" ] || continue
  case "$NL$TREES" in *"$NL$T$NL"*) continue ;; esac
  TREES="$TREES$T$NL"
done
[ -n "$TREES" ] || exit 0

CC="${CLOSE_CHECK:-$HOME/.rig/tools/close-check.sh}"
if [ -n "${CLOSE_CHECK:-}" ]; then CC_FIX="CLOSE_CHECK names no executable; correct or unset it."
else CC_FIX="~/.rig is missing or does not point at an installed rig: start a Claude Code session with rig installed, or set CLOSE_CHECK."; fi
case "$CC" in /*) ;; *) CC="$(pwd)/$CC" ;; esac   # check_tree cds into each tree
SOH="$(printf '\001')"

# A while loop fed by a here-document runs in this shell, so deny's exit ends the hook.
check_tree() {
  TREE="$1"
  cd "$TREE" 2>/dev/null || return 0
  # A newline inside a path becomes \001, so each path stays one line.
  # No pathspec: the grep below is the only filter.
  CANDS="$(git diff --cached -z --name-only --diff-filter=M 2>/dev/null \
             | tr '\n\000' '\001\n' | grep -E '(^|/)tasks/[^/]+/summary\.md$')"
  [ -n "$CANDS" ] || return 0
  while IFS= read -r P; do
    case "$P" in *"$SOH"*)
      deny "close guard: a staged task summary in $TREE has a newline or a \\001 byte in its path ($(printf '%s' "$P" | tr '\001' ' ')), so the guard cannot check it. Rename the task directory." ;;
    esac
    git --literal-pathspecs diff --cached --no-color --no-ext-diff --no-textconv --text -U0 -- "$P" | grep -qE '^\+Status:[[:space:]]+(done|abandoned)[[:space:]]*$' || continue
    [ -x "$CC" ] || deny "close guard: $P (staged in $TREE) flips Status to done/abandoned but close-check.sh is not found at $CC. Failing closed (core/loop.md §Close). $CC_FIX"
    TMP="$(mktemp)" || deny "close guard: mktemp failed; cannot verify the staged close for $P in $TREE"
    git show ":0:$P" > "$TMP" 2>/dev/null
    # --as: close-check reads the policy off the real path. Passed only when the deployed
    # close-check knows it — a guard reinstalled from a newer corpus than this machine's
    # would otherwise fail every close on "unknown arg".
    if grep -q -- '--as)' "$CC" 2>/dev/null; then OUT="$("$CC" "$TMP" --as "$P" 2>&1)"; RC=$?
    else OUT="$("$CC" "$TMP" 2>&1)"; RC=$?; fi
    rm -f "$TMP"
    if [ "$RC" != 0 ]; then
      deny "close guard: $P (staged in $TREE) flips Status to done/abandoned but close-check fails on the staged content (core/loop.md §Close step 6): $OUT"
    fi
  done <<EOF
$CANDS
EOF
}

while IFS= read -r T; do
  [ -n "$T" ] && check_tree "$T"
done <<EOF
$TREES
EOF
exit 0
