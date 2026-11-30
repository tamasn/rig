#!/usr/bin/env sh
#
# verify-gate-hook.sh — deterministic pre-propagation verification gate.
#
# Installed by /rig:project-bootstrap and /rig:docs-bootstrap as a Claude Code
# PreToolUse hook (matcher: Bash). It is the machine-enforced counterpart to
# the agent's "build is green" judgment: an autonomous run cannot rationalize
# past a non-zero exit. The single source of truth for the gate's behavior is
# core/review.md §The verification gate.
#
# Contract (Claude Code PreToolUse hook):
#   - stdin: JSON with .tool_name and .tool_input.command (for Bash).
#   - To DENY: print a JSON object on stdout with
#       hookSpecificOutput.permissionDecision = "deny" and exit 0.
#   - To stay silent (allow via the normal permission flow): exit 0, no stdout.
#   We use exit 0 + JSON rather than exit 2 wherever jq can build the JSON,
#   because it is unambiguous and carries the reason. Without jq a deny prints
#   the reason on stderr and exits 2, which blocks with no JSON at all: hand-rolled
#   JSON broke on any backslash or control character in a build's output, and
#   output that does not parse was a non-blocking error that let the push through.
#   install-verify-gate.sh wires this hook with a timeout and onFailure "block", so
#   a timeout, an exit other than 0 or 2, or malformed JSON blocks the Bash call.
#
# Commands come from an `env` block that Claude Code exports into this hook's
# environment: BUILD_CMD, TEST_CMD, LINT_CMD. That block lives in the clone's
# git-excluded .claude/settings.local.json (the default home, written by
# install-verify-gate.sh) or, for a repo that commits its own gate, in
# .claude/settings.json. Bootstrap mirrors them from the AGENTS.md
# `## AI Workflow Settings` fields (the human-facing source of truth) and keeps
# the two in sync. Authority: ~/.rig/mechanics/config.md — §The settings
# for the projection chain, §Hook homes for where this hook lives.
# Commands are run from CLAUDE_PROJECT_DIR when it is set, so a relative command
# (as mani.yaml declares them) resolves against the repo root rather than
# whatever directory the hook happened to inherit.
# The gate guards ONE repo: the command must target the clone at
# CLAUDE_PROJECT_DIR or it passes untouched — running this clone's build against
# another repo's push is a wrongful block, not enforcement (see §does this command
# target THIS repo?).
# Configured-and-empty means auto-detect-or-skip: that check is treated as
# passing. Declared-but-absent — either settings home names a non-empty command
# the environment does not carry — DENIES loudly: on that path no check would
# run, and a silent gate and a passing gate look identical from inside a
# session (core-design principle 10).

set -u

# --- read the proposed command from stdin -----------------------------------
INPUT="$(cat)"

# Prefer jq when available (robust); fall back to a minimal grep/sed extractor
# so the gate still works on a bare box. The fallback is best-effort: if it
# cannot read the command it errs toward allowing (exit 0, silent) rather than
# wedging every Bash call.
if command -v jq >/dev/null 2>&1; then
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

# Only Bash calls are interesting; anything else passes untouched.
[ "$TOOL_NAME" = "Bash" ] || exit 0
[ -n "$CMD" ] || exit 0

# --- does this command propagate the change outward? ------------------------
# Match the sharing actions described in core/review.md §The verification gate:
#   git push, gh pr create, gh pr merge, and a merge into the default branch.
# DEFAULT_BRANCH is exported from settings env when known; fall back to the
# common defaults so the merge-into-default match still works.
DEFAULT_BRANCH="${DEFAULT_BRANCH:-}"

# The test is on the command's CODE, not on its text. Bare substring cases
# (*"git push"*) fired on anything merely CONTAINING the words — an echo, a commit
# message, a heredoc body, a grep of this corpus — and every false positive pays a
# full Build+Test run before the command may even start (measured 2026-09-09: two
# ordinary calls denied in one session, ~15s each; this repo runs the gate on
# itself, and its corpus is full of the literals). Two steps, both borrowed from
# tools/spawn-git-guard.sh §DETECTION:
#   1. _code_of strips the DATA contexts — heredoc bodies, then quoted spans —
#      after unwrapping quoted CODE handed to `-c` / `eval`, so `sh -c 'git push'`
#      still matches while `echo "git push"` does not. A stripped span becomes a
#      SPACE, never nothing: deleting it could fuse two tokens into one longer word
#      and lose the match.
#   2. the patterns reject a leading word character and require a trailing word
#      boundary. The trailing boundary is what stops `git merge-base` and
#      `git mergetool`; the leading anchor is what stops `legit pushups`. Both ran
#      the whole suite.
# A missed propagation is far worse than a wasted suite run, so the patterns also
# WIDEN where the substring form was blind: `git -C <path> push`, `git --no-pager
# push`, `gh --repo o/n pr create` and any extra internal whitespace now match,
# none of which contain the old literals.
# Differential over a fixture corpus, since narrowing a guard silently drops denials:
# every deny->allow move is a mention or a non-propagating command, EXCEPT a shell fed
# by heredoc (`sh <<EOF` / `git push` / `EOF`), which is now allowed — a heredoc body
# cannot be told from data, and that form is not one an agent writes. Known limits
# inherited from the same anchor: a backslash-newline inside the command defeats the
# line-based match, and `git "push"` (verb quoted on its own) is read as data.
_code_of() {
  printf '%s\n' "$1" | awk '
    BEGIN { q = sprintf("%c", 39) }
    inb { if ($0 ~ "^[[:space:]]*" d "[[:space:]]*$") inb = 0; next }
    { if (match($0, "<<-?[[:space:]]*(" q "[^" q "]+" q "|\"[^\"]+\"|[A-Za-z_][A-Za-z0-9_]*)")) {
        d = substr($0, RSTART, RLENGTH); sub("^<<-?[[:space:]]*", "", d); gsub("[" q "\"]", "", d); inb = 1 }
      print }' \
  | sed -e 's/-c\([[:space:]]*\)['"'"'"]/-c\1 /g' \
        -e 's/eval\([[:space:]]*\)['"'"'"]/eval\1 /g' \
        -e 's/'"'"'[^'"'"']*'"'"'/ /g' \
        -e 's/"[^"]*"/ /g'
}

# `git [-C <path>]... [-flag]... (push|merge)` — any `git merge` is gated, not just
# one into the default branch: the current branch is not cheaply knowable here, and a
# superset errs safe (merges are rare and always benefit from a green build).
_GIT_PFX='(^|[^[:alnum:]_.-])git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+(-[^[:space:]]+[[:space:]]+)*'
_GH_PFX='(^|[^[:alnum:]_.-])gh([[:space:]]+(-R|--repo)[[:space:]]+[^[:space:]]+)*[[:space:]]+(-[^[:space:]]+[[:space:]]+)*pr[[:space:]]+(-[^[:space:]]+[[:space:]]+)*'
_END='([^[:alnum:]_.=-]|$)'
_GIT_RE="${_GIT_PFX}(push|merge)${_END}"
_GH_RE="${_GH_PFX}(create|merge)${_END}"
# `git push --help` documents the verb, it does not run it. The help flag must be the
# verb's OWN next token: a bare `--help` test anywhere in the string would let
# `du -h && git push` disarm the gate, which is the disarm direction, not the
# false-positive one.
_HELP='[[:space:]]+(--help|-h)([^[:alnum:]_.=-]|$)'
_GIT_HELP_RE="${_GIT_PFX}(push|merge)${_HELP}"
_GH_HELP_RE="${_GH_PFX}(create|merge)${_HELP}"

# Occurrences of a pattern in the reduced code, as a count.
_occurrences() { printf '%s\n' "$1" | grep -oE "$2" | grep -c . ; }

# Set by is_propagation: how many REAL propagating verbs the command carries (help
# forms subtracted). The repo-target check below refuses to guess when this is not 1.
PROP_N=0

is_propagation() {
  # No awk/sed on the box: fall back to the raw command rather than to an empty
  # string, which would read as "nothing propagates" and silently disarm the gate.
  _code="$(_code_of "$1")"
  [ -n "$_code" ] || _code="$1"
  CODE="$_code"
  _p=$(( $(_occurrences "$_code" "$_GIT_RE") + $(_occurrences "$_code" "$_GH_RE") ))
  _h=$(( $(_occurrences "$_code" "$_GIT_HELP_RE") + $(_occurrences "$_code" "$_GH_HELP_RE") ))
  PROP_N=$(( _p - _h ))
  [ "$PROP_N" -gt 0 ]
}

CODE=""
is_propagation "$CMD" || exit 0

# --- does this command target THIS repo? ------------------------------------
# The gate runs THIS clone's BUILD_CMD/TEST_CMD, so a propagating command aimed at a
# DIFFERENT repository must pass untouched. Observed 2026-09-10 from a session whose
# CLAUDE_PROJECT_DIR was an `apps` worktree: the apps gate denied a hub docs-only push
# ("Environment variable not found (CODEARTIFACT_AUTH_TOKEN)") and a tech-brain branch
# push ("Cannot find the root of your workspace") — the apps typecheck cannot even run
# against either tree. The target is not always the cwd: `git -C <path>`,
# `git --git-dir=<path>` and `gh ... -R owner/name` name it explicitly.
#
# ASYMMETRY, deliberate. We fall silent ONLY on a POSITIVELY resolved mismatch —
# both sides resolved to different REPOSITORIES. Everything unresolvable falls through
# to the gate exactly as before: no git on the box, CLAUDE_PROJECT_DIR not in a repo, a path
# that does not resolve, more than one `-C` (git applies them cumulatively and we do
# not replay that), or more than one propagating verb in one command string
# (`git push; git -C /elsewhere push` must not be read as targeting /elsewhere).
# Guessing wrong toward silence disarms the gate; guessing wrong toward gating costs
# one build run. Only the first is unrecoverable.
#
# Identity is the REPOSITORY (--git-common-dir), not the working tree
# (--show-toplevel). Every worktree of a repo shares one common dir, and that is the
# comparison this needs: a harness worktree session runs with CLAUDE_PROJECT_DIR on the
# CLONE and cwd in the worktree (measured on the very session that reported this bug —
# the worktree carries no .claude/ of its own, so the clone is where the gate is
# installed). Comparing toplevels there would read the session's own push as foreign and
# silently disarm the gate for every worktree session — the unrecoverable direction, and
# a far bigger hole than the one being fixed.
_repo_id() {
  _rid="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  # --path-format predates no git we ship to, but fall back rather than compare nothing.
  [ -n "$_rid" ] || _rid="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$_rid" ] || return 0
  # Physical path on both sides: /tmp vs /private/tmp must not read as two repos.
  (cd "$_rid" 2>/dev/null && pwd -P)
}
_slug_of() {  # owner/name, lowercased, from a remote URL or a bare -R argument
  printf '%s' "$1" | sed -e 's#\.git$##' -e 's#/*$##' \
                         -e 's#^.*[:/]\([^/:]*/[^/:]*\)$#\1#' | tr 'A-Z' 'a-z'
}

OWN_ID="$(_repo_id "${CLAUDE_PROJECT_DIR:-.}")"
if [ -n "$OWN_ID" ] && [ "$PROP_N" -eq 1 ]; then
  if printf '%s\n' "$CODE" | grep -qE "$_GH_RE"; then
    # `gh ... -R owner/name` names the GitHub repo outright. Only consulted on a gh
    # command: `git push --repo=<url>` exists and means something else.
    _R="$(printf '%s\n' "$CODE" \
          | grep -oE '(^|[[:space:]])(-R|--repo)[=[:space:]]+[^[:space:]]+' \
          | sed 's/.*[=[:space:]]//' | head -n1)"
    if [ -n "${_R:-}" ]; then
      _OWN_SLUG="$(_slug_of "$(git -C "${CLAUDE_PROJECT_DIR:-.}" remote get-url origin 2>/dev/null)")"
      if [ -n "$_OWN_SLUG" ] && [ "$(_slug_of "$_R")" != "$_OWN_SLUG" ]; then exit 0; fi
    fi
  fi

  # Otherwise the working directory decides: an explicit `-C <path>` or
  # `--git-dir=<path>`, a leading `cd <path> &&`, else the session's cwd.
  _BASE="${PAYLOAD_CWD:-}"
  [ -n "$_BASE" ] || _BASE="${CLAUDE_PROJECT_DIR:-.}"
  _CN="$(printf '%s\n' "$CODE" | grep -oE '(^|[[:space:]])-C[[:space:]]+[^[:space:]]+' | grep -c .)"
  _GD="$(printf '%s\n' "$CODE" | grep -oE '(^|[[:space:]])--git-dir[=[:space:]][^[:space:]]+' \
         | sed 's/.*--git-dir[=[:space:]]//' | head -n1)"
  _TARGET=""
  if [ "$_CN" -gt 1 ]; then
    _TARGET=""                                   # cumulative -C: refuse to guess
  elif [ "$_CN" -eq 1 ]; then
    _TARGET="$(printf '%s\n' "$CODE" | grep -oE '(^|[[:space:]])-C[[:space:]]+[^[:space:]]+' \
               | sed 's/.*-C[[:space:]]*//' | head -n1)"
  elif [ -n "$_GD" ]; then
    _TARGET="$(dirname "$_GD")"                  # standard layout: <toplevel>/.git
  else
    _TARGET="$(printf '%s\n' "$CODE" \
               | sed -n 's/^[[:space:]]*cd[[:space:]]\{1,\}\([^;&|]*\).*/\1/p' \
               | head -n1 | sed 's/[[:space:]]*$//')"
    [ -n "$_TARGET" ] || _TARGET="$_BASE"
  fi
  if [ -n "$_TARGET" ]; then
    case "$_TARGET" in
      /*) : ;;
      "~"|"~/"*) _TARGET="${HOME}${_TARGET#\~}" ;;
      *) _TARGET="$_BASE/$_TARGET" ;;
    esac
    _TGT_ID="$(_repo_id "$_TARGET")"
    if [ -n "$_TGT_ID" ] && [ "$_TGT_ID" != "$OWN_ID" ]; then exit 0; fi
  fi
fi

# --- run a command, capturing combined output -------------------------------
# Empty command => skip (treated as passing). Returns the command's exit code.
RUN_OUTPUT=""
run_check() {
  _cmd="$1"
  [ -n "$_cmd" ] || return 0
  RUN_OUTPUT="$(cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null && sh -c "$_cmd" 2>&1)"
  return $?
}

# Emit a deny decision (JSON on stdout and exit 0; without a working jq, stderr and exit 2).
deny() {
  _reason="$1"
  if command -v jq >/dev/null 2>&1 && jq -n --arg r "$_reason" '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        permissionDecision: "deny",
        permissionDecisionReason: $r
      }
    }'; then
    exit 0
  fi
  printf '%s\n' "$_reason" >&2
  exit 2
}

# --- declared-but-missing: deny, never skip ---------------------------------
# Both settings homes are consulted, local first: whichever declares the command
# is the one the session was supposed to export. Checking only one home would let
# the other's declaration pass as "configured-and-empty" — a silent gate.
_declared() {
  _key="$1"
  for _f in "${CLAUDE_PROJECT_DIR:-.}/.claude/settings.local.json" \
            "${CLAUDE_PROJECT_DIR:-.}/.claude/settings.json"; do
    [ -f "$_f" ] || continue
    if command -v jq >/dev/null 2>&1; then
      _v="$(jq -r --arg k "$_key" '.env[$k] // empty' "$_f" 2>/dev/null)"
    else
      _v="$(sed -n 's/.*"'"$_key"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_f" | head -n1)"
    fi
    if [ -n "${_v:-}" ]; then printf '%s' "$_v"; return 0; fi
  done
  return 0
}

for _k in BUILD_CMD TEST_CMD; do
  _decl="$(_declared "$_k")"
  _cur=""
  case "$_k" in BUILD_CMD) _cur="${BUILD_CMD:-}";; TEST_CMD) _cur="${TEST_CMD:-}";; esac
  if [ -n "$_decl" ] && [ -z "$_cur" ]; then
    deny "Verification gate misconfigured: $_k is declared in .claude/settings.local.json or .claude/settings.json but absent from the hook environment — no check would run. Restart the session (Claude Code exports env at session start) or re-run install-verify-gate.sh; a silently skipped gate is the failure this gate exists to prevent."
  fi
done

# --- the Node the clone pins ------------------------------------------------
# The hook inherits the session's PATH, whose Node need not be the one the clone's
# .nvmrc pins (measured: a desktop-app PATH led by nvm's Node 20 failed the build of a
# clone pinned to 22). With a .nvmrc at CLAUDE_PROJECT_DIR and nvm installed, the
# checks run with the bin directory `nvm which` resolves there first on PATH. A pin
# nvm cannot resolve DENIES with how to install it: running on another Node would
# fail for the wrong reason or pass for one. No .nvmrc, no nvm or no bash: the
# inherited PATH, as before. clone-push-gate.py applies the same rule.
_nvm_sh="${NVM_DIR:-$HOME/.nvm}/nvm.sh"
_root="${CLAUDE_PROJECT_DIR:-.}"
if [ -n "${BUILD_CMD:-}${TEST_CMD:-}${LINT_CMD:-}" ] && [ -f "$_root/.nvmrc" ] && [ -f "$_nvm_sh" ] \
   && command -v bash >/dev/null 2>&1; then
  _nvm_out="$(cd "$_root" 2>/dev/null && bash -c '. "$1" --no-use >/dev/null 2>&1 || { echo "sourcing $1 failed"; exit 2; }; nvm which' _ "$_nvm_sh" 2>&1)"
  _nvm_rc=$?
  _node="$(printf '%s\n' "$_nvm_out" | tail -n1)"
  if [ "$_nvm_rc" -eq 0 ] && [ -f "$_node" ]; then
    PATH="$(dirname "$_node"):$PATH"; export PATH
  else
    deny "Verification gate: $_root/.nvmrc pins Node $(head -n1 "$_root/.nvmrc"), which nvm cannot resolve, so the gate will not run this clone's checks on another Node and propagation is blocked. Install it with \`cd $_root && nvm install\`, then retry. nvm said:
${_nvm_out}"
  fi
fi

# --- blocking: Build, then Test ---------------------------------------------
if ! run_check "${BUILD_CMD:-}"; then
  deny "Verification gate: Build failed (\`${BUILD_CMD}\`). Propagation blocked until it is green. Output:
${RUN_OUTPUT}"
fi

if ! run_check "${TEST_CMD:-}"; then
  deny "Verification gate: Test failed (\`${TEST_CMD}\`). Propagation blocked until it is green. Output:
${RUN_OUTPUT}"
fi

# --- warn-only: Lint --------------------------------------------------------
# A Lint failure never blocks. Surface it on stderr (visible context) and exit 0
# WITHOUT a decision, so the push / PR / merge proceeds through the normal
# permission flow. We deliberately do not emit a `permissionDecision: "allow"`
# here: `allow` bypasses the permission prompt, so warning on a lint failure
# would perversely auto-approve a push that a clean run would still prompt for.
# Warn-only must not change the approval flow in either direction.
if ! run_check "${LINT_CMD:-}"; then
  printf 'Verification gate WARNING: Lint failed (%s) — not blocking; proceeding. Output:\n%s\n' \
    "${LINT_CMD}" "${RUN_OUTPUT}" >&2
  exit 0
fi

# Build + Test green (or skipped), Lint clean (or skipped): stay silent and let
# the normal permission flow handle the push / PR / merge.
exit 0
