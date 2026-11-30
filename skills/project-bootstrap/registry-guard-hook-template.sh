#!/usr/bin/env sh
#
# registry-guard-hook.sh — commit-time registry-drift guard: a PreToolUse(Bash) hook and a
# git pre-commit hook (`--git pre-commit`), as the two-modes section below says.
#
# Installed by /rig:project-bootstrap and /rig:docs-bootstrap as a second PreToolUse
# hook (matcher: Bash), alongside verify-gate-hook.sh. It is the machine
# backstop for the registry refresh contract (~/.rig/mechanics/registry.md):
# a mutation refreshes its registry entry in the SAME commit. Four checks, per tree:
#
# 1. Heading drift — DENY. A per-repo `## Active tasks` heading whose `<status>` ·
#    <phase> tail disagrees with the summary.md it copies them from, whose home lacks
#    Status: or Phase:, or that has no (TASK-ID), no home summary.md or no such tail.
#    Scope, Summary and Landed drift stays with /rig:docs-audit (check 7). Every Active-tasks
#    heading of each staged (A/M) registry.md, and of the registry beside each staged
#    (A/M/D) tasks/<ID>/summary.md, is compared by tools/registry-drift.sh --heading —
#    the comparison docs-audit check 7 runs — over a snapshot of the INDEX. A phase bump
#    by a pattern that did not name its task flipped a sibling heading twice with every
#    gate green, and an ask never fires for a non-interactive commit, so this denies —
#    for the commit's own tree only: the first tree resolved below. Another resolved tree
#    (a worktree session's CLAUDE_PROJECT_DIR is the main clone other sessions drive) gets
#    an ask, since its staged drift may be another session's work. The own tree is read
#    from the payload, never the command text: in the PreToolUse mode a commit aimed
#    elsewhere with `git -C <dir>` or `cd <dir> &&` gets only the ask for its target, and
#    the git mode denies it there. Threat model: a cooperative agent's accidental edit, not a
#    deliberate bypass. registry-drift.sh resolves via $REGISTRY_DRIFT (tests), then
#    ~/.rig/tools; in the own tree a missing tool, or one that cannot run, DENIES —
#    fail closed, as the close guard does.
# 2. Structural — ASK. A task summary.md or feature.md ADDED or DELETED in the
#    staged tree with no registry.md staged. A rename or copy counts as a delete plus
#    an add, whatever diff.renames says (--no-renames), so a task-directory move is
#    structural. A confirmation, never a hard block: the human waves it through when
#    the commit genuinely has no registry impact.
# 3. Roll-up count — ASK. In a hub, when a staged specs/repo-docs/<key>/registry.md gains or
#    loses entries against HEAD, each `- Active tasks:` count under `### <key>` in the staged
#    specs/registry.md must move by the same amount from its HEAD value, and a block new in
#    the commit must equal the entry count (mechanics/registry.md §Shape and refresh).
#    Comparing the changes, not the totals, keeps drift a commit inherits out of its verdict;
#    that drift is /rig:docs-audit's. `--amend` compares against the commit being amended, so an
#    amend that repeats that commit's omission stays silent here and surfaces in /rig:docs-audit.
#    Like check 2 it reads the index and asks rather than denies, though an ask never fires
#    for a non-interactive commit: a missed count bump is a stale number, not a corrupted
#    record, and docs-audit check 6 reports it on the next audit. A heading deny (check 1)
#    exits before this check is reported; the count drift surfaces on the retry.
# 4. Install — ASK, PreToolUse mode, own tree only, and only while that tree is dirty (the
#    `*git*commit*` match also catches read-only commands that mention a commit; a one-call
#    stage-and-commit starts with changes unstaged, so a staged-only gate would miss it). Its
#    status call takes no index lock, which would fail a concurrent session's commit. A
#    tree that ships .claude/hooks/registry-guard-hook.sh but where `git hook list pre-commit`
#    — what git will run, from any config level — lacks either guard: local config never
#    travels with a clone, so a hub cloned on another machine runs only this PreToolUse half
#    until `install-registry-guard.sh --git-hooks` runs there. A git without config-based hooks lists
#    neither, so the ask stays: there the pre-commit half cannot run.
# Checks 1-3 list paths NUL-delimited, because git C-quotes a path holding non-ASCII,
# a quote, a backslash or a control character, and a quoted name never matches.
#
# Two modes, one set of checks:
#   - PreToolUse (no argument; mirrors verify-gate-hook-template.sh): stdin JSON with
#     .tool_name, .tool_input.command (Bash) and .cwd. To DENY or ASK: print
#     hookSpecificOutput.permissionDecision, exit 0. Otherwise: exit 0 silent. It runs before
#     the command, so it reads the index as it stands then: a command that stages and commits
#     in one call (`git add … && git commit`, `commit -a`, `commit <paths>`) passes it unread.
#   - git (`--git pre-commit`): run by git through the hub's local-config hook
#     (install-registry-guard.sh) at the committing tree's toplevel, after git has built the
#     index it is about to commit — compound, `-a`, `<paths>`, `--include` and `--amend`
#     commits, from whichever worktree, even when a `git -C <dir>` or `cd <dir> &&` names the
#     target. git runs no pre-commit for a clean merge, cherry-pick or revert, nor for
#     `rebase --continue`, so neither mode sees those. Its one tree, the own tree, is
#     that toplevel. A deny prints the reason to stderr and exits 1, failing the commit. An ask
#     (checks 2 and 3) prints it to stderr as a warning and exits 0: git cannot ask, and a
#     block could be waved through only by --no-verify, which skips the denies too.

set -u
# Byte semantics for every stage: in a UTF-8 locale BSD tr stops at an invalid byte and BSD
# grep's [^/] does not match one, so a non-UTF-8 path would hide the paths it touches.
export LC_ALL=C
# Defensive, as in the close guard: an inherited global pathspec mode would change any
# pathspec added here.
unset GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS

GIT_MODE=0
if [ "${1:-}" = "--git" ]; then
  GIT_MODE=1
  PAYLOAD_CWD=""
else
  INPUT="$(cat)"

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

  [ "$TOOL_NAME" = "Bash" ] || exit 0
  [ -n "$CMD" ] || exit 0

  # Only git commits are interesting.
  case "$CMD" in
    *git*commit*) ;;
    *) exit 0 ;;
  esac
fi

# Trees checked: the payload's .cwd tree, CLAUDE_PROJECT_DIR's and the hook's own cwd's,
# each once. A worktree session sets CLAUDE_PROJECT_DIR to the MAIN clone, so reading it
# alone missed a task added in the worktree; reading the cwd alone would drop the
# CLAUDE_PROJECT_DIR tree a nested-clone or non-repo cwd commits to with `git -C`. For check 2,
# a registry.md staged in the same tree satisfies that tree; the ask names each tree that drifted.
# The git mode reads only its cwd: a session's CLAUDE_PROJECT_DIR leaks into the commit's env.
NL='
'
TREES=""
PROJ="${CLAUDE_PROJECT_DIR:-}"
[ "$GIT_MODE" = 0 ] || PROJ=""
for D in "$PAYLOAD_CWD" "$PROJ" .; do
  [ -n "$D" ] || continue
  T="$(cd "$D" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$T" ] || continue
  case "$NL$TREES" in *"$NL$T$NL"*) continue ;; esac
  TREES="$TREES$T$NL"
done

# The decision JSON. Without jq the reason's control characters become spaces, then \ and "
# are escaped, in that order, or a path with a backslash emits JSON that fails open.
emit() {
  if [ "$GIT_MODE" = 1 ]; then
    if [ "$1" = deny ]; then printf 'registry guard: commit refused.\n%s\n' "$2" >&2; exit 1; fi
    printf 'registry guard: warning — the commit proceeds.\n%s\n' "$2" >&2
  elif command -v jq >/dev/null 2>&1; then
    jq -n --arg d "$1" --arg r "$2" '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        permissionDecision: $d,
        permissionDecisionReason: $r
      }
    }'
  else
    _safe="$(printf '%s' "$2" | tr '\000-\037' ' ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":"%s"}}\n' "$1" "$_safe"
  fi
  exit 0
}

# 1. Heading drift. A here-document loop runs in this shell, so emit's exit ends the hook.
RD="${REGISTRY_DRIFT:-$HOME/.rig/tools/registry-drift.sh}"
if [ -n "${REGISTRY_DRIFT:-}" ]; then RD_FIX="REGISTRY_DRIFT names no executable; correct or unset it."
else RD_FIX="~/.rig is missing or does not point at an installed rig: start a Claude Code session with rig installed, or set REGISTRY_DRIFT."; fi
OWN="${TREES%%"$NL"*}"
HEAD_DRIFT=""
OTHER_DRIFT=""
OTHER_ERR=""
SEEN=""
# Heading findings: the own tree's collect for the deny, another tree's for the closing ask.
drift() {  # tree, text
  if [ "$1" = "$OWN" ]; then HEAD_DRIFT="${HEAD_DRIFT:+$HEAD_DRIFT$NL}$2"
  else OTHER_DRIFT="${OTHER_DRIFT:+$OTHER_DRIFT$NL}$2"; fi
}
# The comparison cannot run: the own tree denies at once (fail closed); another tree's
# failure is reported in the closing ask, in its own words.
fail() {  # tree, own-tree deny text, other-tree text
  if [ "$1" = "$OWN" ]; then emit deny "$2"; fi
  OTHER_ERR="${OTHER_ERR:+$OTHER_ERR$NL}$3"
}
while IFS= read -r T; do
  [ -n "$T" ] || continue
  # Each staged registry.md, and the registry beside each staged task summary.md. -z: a path
  # git would C-quote arrives raw; a newline inside one becomes `?`, as in check 2, so a
  # registry whose own path holds a newline is skipped (fails open). --no-renames: a moved or
  # copied summary reads as an add, not an R or C the filter would drop; a deleted one still
  # reaches its registry, whose heading then has no home.
  REGS=""
  while IFS= read -r P; do
    case "$P" in
      registry.md|*/registry.md) R="$P" ;;
      */summary.md)
        X="${P%/summary.md}"
        case "$X" in */*) X="${X%/*}" ;; *) continue ;; esac
        case "$X" in tasks) R="registry.md" ;; */tasks) R="${X%/tasks}/registry.md" ;; *) continue ;; esac ;;
      *) continue ;;
    esac
    case "/$R" in */tasks/*) continue ;; esac
    REGS="$REGS$R$NL"
  done <<EOP
$(git -C "$T" diff --cached --no-renames --name-only --diff-filter=AMD -z 2>/dev/null | tr '\n\000' '?\n')
EOP
  [ -n "$REGS" ] || continue
  while IFS= read -r R; do
    [ -n "$R" ] || continue
    # A summary and its registry staged together name the registry twice: compare it once.
    case "$NL$SEEN" in *"$NL$T/$R$NL"*) continue ;; esac
    SEEN="$SEEN$T/$R$NL"
    git -C "$T" cat-file -e ":$R" 2>/dev/null || continue
    [ -x "$RD" ] || { fail "$T" "registry guard: $R is staged in $T but registry-drift.sh is not found at $RD, so its headings cannot be compared with their summary.md. Failing closed. $RD_FIX" "$R in $T: registry-drift.sh is not found at $RD. $RD_FIX"; continue; }
    case "$R" in */*) DD="${R%/*}" ;; *) DD="." ;; esac
    SNAP="$(mktemp -d)" || { fail "$T" "registry guard: mktemp failed; cannot compare the staged $R in $T" "$R in $T: mktemp failed."; continue; }
    # Literal pathspecs: glob characters in a docs-dir name are not a pattern.
    git -C "$T" ls-files -z -- ":(literal)$R" ":(literal)$DD/tasks" \
      | git -C "$T" checkout-index -z --stdin --prefix="$SNAP/"
    OUT="$("$RD" --heading "$SNAP" "$R" 2>&1)"; RC=$?
    rm -rf "$SNAP"
    case "$RC" in
      0) ;;
      1) drift "$T" "staged in $T:$NL$OUT" ;;
      *) fail "$T" "registry guard: registry-drift.sh cannot compare the staged $R in $T (exit $RC). Failing closed: $OUT" "$R in $T: registry-drift.sh exited $RC: $OUT" ;;
    esac
  done <<EOR
$REGS
EOR
done <<EOF
$TREES
EOF
HD_WHAT="a staged registry heading's status or phase differs from its staged summary.md (mechanics/registry.md copies both verbatim), its home lacks Status: or Phase:, or the heading has no (TASK-ID), no home or no status and phase tail"
[ -z "$HEAD_DRIFT" ] || emit deny "Registry heading drift: $HD_WHAT. Refresh each heading named below in this commit, anchored on its task ID — a pattern that does not name the task also rewrites siblings in the same status and phase:
$HEAD_DRIFT"

# 2. Structural, and 3. roll-up count (same loop, same staged list).
DRIFT=""; COUNT=""
while IFS= read -r T; do
  [ -n "$T" ] || continue
  # Paths only feed a match, so a newline inside one becomes `?` and the path stays one line.
  STAGED="$(git -C "$T" diff --cached -z --no-renames --name-only 2>/dev/null | tr '\n\000' '?\n')"
  [ -n "$STAGED" ] || continue
  # Roll-up count: staged blobs on both sides, parsed as tools/docs-audit.sh check 6 does.
  CNT='/^## /{a=($0=="## Active tasks")} a&&/^### /{c++} END{print c+0}'
  # The key goes in through ENVIRON (awk -v would read a backslash as an escape) and is
  # compared as a string ("" forces it), so key 1 never matches a block for 01. A count is
  # printed as n + 0, so a leading zero never reaches $(( )) as octal.
  ROLL='/^## /  { repos = ($0 == "## Repos"); next }
    !repos  { next }
    /^### / { key = $2; next }
    key "" == ENVIRON["K"] "" && /^- Active tasks:/ {
      n = $0; sub(/^- Active tasks:[[:space:]]*/, "", n); sub(/[^0-9].*$/, "", n); print (n == "" ? "x" : n + 0); key = "" }'
  if git -C "$T" cat-file -e :0:specs/registry.md 2>/dev/null; then
    REGS="$(printf '%s\n' "$STAGED" | grep -E '^specs/repo-docs/[^/?]+/registry\.md$' || true)"
    while IFS= read -r R; do
      [ -n "$R" ] || continue
      # A deleted registry is docs-audit's finding ("roll-up names a repo with no registry").
      git -C "$T" cat-file -e ":0:$R" 2>/dev/null || continue
      K="${R#specs/repo-docs/}"; K="${K%/registry.md}"
      C="$(git -C "$T" show ":0:$R" | awk "$CNT")"
      H="$(git -C "$T" show "HEAD:$R" 2>/dev/null | awk "$CNT")"
      # Only a commit that adds or removes an entry owes the count edit.
      [ "$C" -ne "$H" ] || continue
      # Every ### <key> block, staged and at HEAD, paired in order. A block new in this commit
      # has no HEAD value and must equal the entry count; a non-count is docs-audit's finding.
      # Pairing by order mispairs when a duplicate block, or a block's count line, is inserted
      # or removed ahead of another (a docs-audit finding); under inherited drift that costs a
      # spurious or a missed ask, and without drift every pairing gives the same answer.
      S="$(git -C "$T" show :0:specs/registry.md 2>/dev/null | K="$K" awk "$ROLL")"
      P="$(git -C "$T" show HEAD:specs/registry.md 2>/dev/null | K="$K" awk "$ROLL")"
      I=0
      for N in $S; do
        I=$((I+1))
        case "$N" in *[!0-9]*) continue ;; esac
        B="$(printf '%s\n' $P | sed -n "${I}p")"
        case "$B" in
          '') E="$C"; B=none ;;
          *[!0-9]*) E="$C"; B="not a count" ;;
          *) E=$((B + C - H)) ;;
        esac
        [ "$N" -eq "$E" ] || COUNT="${COUNT:+$COUNT; }$K in $T says 'Active tasks: $N', expected $E ($B at HEAD; its registry went from $H to $C entries)"
      done
    done <<RGEOF
$REGS
RGEOF
  fi
  # Structural trigger: a task summary.md or feature.md added (A) or deleted (D).
  # Path is matched regardless of the <DOCS_DIR> prefix (.ai/, specs/, docs/, ...).
  TRIGGER="$(git -C "$T" diff --cached -z --no-renames --name-only --diff-filter=AD 2>/dev/null \
    | tr '\n\000' '?\n' \
    | grep -E '(^|/)(tasks/[^/]+/summary\.md|features/[^/]+/feature\.md)$' || true)"
  [ -n "$TRIGGER" ] || continue
  # Guard satisfied if any registry.md is staged (repo or hub registry).
  printf '%s\n' "$STAGED" | grep -Eq '(^|/)registry\.md$' && continue
  DRIFT="${DRIFT:+$DRIFT, }$T"
done <<EOF
$TREES
EOF
REASON=""
[ -z "$DRIFT" ] || REASON="Registry drift (staged in $DRIFT): this commit adds or removes a task/feature but stages no registry.md. The registry refresh contract (registry.md) requires the touched entry updated in the same commit. Update registry.md, or confirm this commit intentionally leaves it unchanged."
[ -z "$COUNT" ] || REASON="${REASON:+$REASON$NL$NL}Roll-up count drift: $COUNT. Adding or removing a task entry moves the specs/registry.md ## Repos count in the same commit (mechanics/registry.md). Update the count, or confirm."
[ -z "$OTHER_DRIFT" ] || REASON="${REASON:+$REASON$NL$NL}Registry heading drift staged in another tree than this commit's — possibly another session's work in progress, so this asks rather than denies: $HD_WHAT. If the tree is this commit's, refresh each heading named below, anchored on its task ID:$NL$OTHER_DRIFT"
[ -z "$OTHER_ERR" ] || REASON="${REASON:+$REASON$NL$NL}The registry heading check could not run for another tree than this commit's:$NL$OTHER_ERR"
# 4. Install — ASK (header).
MISSING=""
if [ "$GIT_MODE" = 0 ] && [ -n "$OWN" ] && [ -f "$OWN/.claude/hooks/registry-guard-hook.sh" ] \
   && [ -n "$(git --no-optional-locks -C "$OWN" status --porcelain --untracked-files=normal 2>/dev/null)" ]; then
  HOOKS="$(git -C "$OWN" hook list pre-commit 2>/dev/null)"
  for G in registry-guard close-guard; do
    printf '%s\n' "$HOOKS" | grep -qx "$G" || MISSING="${MISSING:+$MISSING, }$G"
  done
fi
[ -z "$MISSING" ] || REASON="${REASON:+$REASON$NL$NL}Guards not installed as git pre-commit hooks in $OWN ($MISSING): a command that stages and commits in one call passes them unchecked. Run sh ~/.rig/skills/project-bootstrap/install-registry-guard.sh --git-hooks from that hub root (it touches no tracked file), or confirm."
[ -n "$REASON" ] || exit 0
emit ask "$REASON"
