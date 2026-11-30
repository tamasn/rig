#!/usr/bin/env bash
# clone-worktree-guard.sh — PreToolUse(Bash) deny hook: no linked worktree of a clone whose sbt
# build loads sbt-git; that clone takes a full local clone instead (mechanics/hub.md §Worktrees).
# MEASURED 2026-10-12, an sbt services hub: sbt-git reads .git as a directory, so sbt cannot load
# a build from a linked worktree. Two clones (sbt-git 1.0.0 and 2.0.1) failed with
# `java.util.NoSuchElementException: None.get` on git.gitHeadCommit; a third, whose
# build guards that value, failed in hasUncommittedChanges with `NoWorkTreeException: Bare
# Repository has neither a working tree, nor an index`. Two agent-memory entries did not stop a
# recurrence. 28 of that hub's 35 sbt clones load the plugin; the other 7 build from a worktree,
# so the signal is the plugin, not sbt.
# DETECTION: a git invocation whose verb is `worktree add` (spawn-git-guard.sh's prefix: -c/-C
# arguments and options before the verb). Its target directory is each -C value applied in turn,
# as git applies them, to a base: the last cd/pushd target before it in the text, a relative one
# taken against .cwd, else the payload .cwd (else CLAUDE_PROJECT_DIR). A target whose top level
# has a project/*.sbt line `addSbtPlugin(... "sbt-git" ...)` denies; the reason prints the
# full-clone recipe with that clone's path, origin URL and base filled in, plus a copy of the
# .claude/ files git ignores there (the per-clone gate) and of the info/exclude lines that keep
# them ignored: git clone carries neither. Claude Code's own .claude/worktrees/ is never copied.
# OUT: every other worktree verb (list, remove, prune, move); a commented-out plugin line; sbt
# builds without the plugin. A sub-agent's `worktree add` is already denied by spawn-git-guard.sh,
# so this guard adds the driver.
# LIMITS: raw text, so a quoted mention of the command is read as an invocation (accepted: the
# deny names the fix). Missed: a quoted or line-continued verb, a `-C` path holding a space,
# options between git and the first -C, --git-dir, a cd chain (each cd resolves against .cwd
# alone), a subshell's cd, `cd -` or a bare `cd` (the last cd with a target before the add is
# its base), and a target holding `$` or a backtick — an unresolvable target passes, because a
# miss costs a failed sbt load later, not a leak. It reads the source clone's working tree, not
# the ref the new worktree checks out.
# Threat model: a cooperative agent using the documented route. Not an agent evading the guard.
# JSON is built with jq only: a hook that emits malformed JSON fails open silently.
set -u
command -v jq >/dev/null 2>&1 || exit 0   # no jq -> emit nothing valid rather than garbage
export LC_ALL=C
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
PAYLOAD=$(cat)
CMD=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -n "$CMD" ] || exit 0
CWD=$(printf '%s' "$PAYLOAD" | jq -r '.cwd // empty' 2>/dev/null)
[ -n "$CWD" ] || CWD="${CLAUDE_PROJECT_DIR:-}"

GIT='(^|[^[:alnum:]_.-])git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+(-[^[:space:]]+[[:space:]]+)*'
OCC=$(printf '%s\n' "$CMD" | grep -obE "${GIT}worktree[[:space:]]+add([^[:alnum:]_-]|$)")
[ -n "$OCC" ] || exit 0

unq() { local v="$1"; v="${v#[\"\']}"; v="${v%[\"\']}"; printf '%s' "$v"; }
# resolve BASE PATH -> absolute path on stdout; fails on what text cannot expand.
resolve() { local b="$1" p; p=$(unq "$2")
  case "$p" in *'$'*|*'`'*|'') return 1 ;; esac
  case "$p" in "~") p="$HOME" ;; "~/"*) p="$HOME/${p#\~/}" ;; esac
  case "$p" in /*) printf '%s' "$p" ;; *) [ -n "$b" ] || return 1; printf '%s/%s' "$b" "$p" ;; esac; }

# cd/pushd targets as `offset:match`; -b offsets count from the start of the command, as OCC's do.
CDS=$(printf '%s\n' "$CMD" | grep -obE "(^|[;&|(])[[:space:]]*(cd|pushd)[[:space:]]+(\"[^\"]*\"|'[^']*'|[^[:space:];&|)]+)")

HIT_TOP=""; HIT_FILE=""
sbt_git() { local dir="$1" top f
  [ -d "$dir" ] || return 1
  top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || return 1
  for f in "$top"/project/*.sbt; do
    [ -f "$f" ] || continue
    if grep -qE '^[[:space:]]*addSbtPlugin[[:space:]]*\(.*"sbt-git"' "$f"; then
      HIT_TOP="$top"; HIT_FILE="$f"; return 0
    fi
  done
  return 1; }

while IFS= read -r occ; do
  [ -n "$occ" ] || continue
  off="${occ%%:*}"; occ="${occ#*:}"
  base="$CWD"   # an unresolvable cd leaves no base: only an absolute -C chain then resolves
  while IFS= read -r c; do
    [ -n "$c" ] && [ "${c%%:*}" -lt "$off" ] || continue
    base=$(resolve "$CWD" "$(printf '%s' "${c#*:}" | sed -E 's/^.*(cd|pushd)[[:space:]]+//')") || base=""
  done <<< "$CDS"
  CS=()
  while IFS= read -r cv; do
    [ -n "$cv" ] && CS+=("$(printf '%s' "$cv" | sed -E 's/^[[:space:]]*-C[[:space:]]+//')")
  done < <(printf '%s\n' "$occ" | grep -oE '[[:space:]]-C[[:space:]]+[^[:space:]]+')
  dir="$base"; ok=1
  for cv in ${CS[@]+"${CS[@]}"}; do dir=$(resolve "$dir" "$cv") || { ok=0; break; }; done
  [ "$ok" = 1 ] && sbt_git "$dir" && break
done <<< "$OCC"
[ -n "$HIT_TOP" ] || exit 0

# Name the main clone, not a linked worktree of it, as the clone source.
SRC="$HIT_TOP"
CD=$(git -C "$HIT_TOP" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
case "$CD" in */.git) SRC="${CD%/.git}" ;; esac
URL=$(git -C "$HIT_TOP" remote get-url origin 2>/dev/null) || URL="<origin url>"
BASE=$(git -C "$HIT_TOP" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null) || BASE="origin/<base>"
case "$BASE" in origin/*) ;; *) BASE="origin/<base>" ;; esac
GATE=""
GF=$(git -C "$SRC" ls-files -o -i --exclude-standard -- .claude ':!:.claude/worktrees' 2>/dev/null | tr '\n' ' ')
GF="${GF% }"
if [ -n "$GF" ]; then
  GATE="
  (cd $SRC && tar cf - $GF) | tar xf - -C <location> && mkdir -p <location>/.git/info && cat ${CD:-$SRC/.git}/info/exclude >> <location>/.git/info/exclude"
fi

R="clone-worktree-guard: $SRC loads sbt-git ($HIT_FILE), and sbt-git cannot load a build from a linked worktree. Make a full local clone instead, at an absolute <location> (by default $SRC@<slug>, mechanics/hub.md §Worktrees):
  git clone $SRC <location>
  git -C <location> remote set-url origin $URL
  git -C <location> fetch --prune origin && git -C <location> remote set-head origin --auto
  git -C <location> checkout --detach $BASE    # or: checkout -b <branch> $BASE$GATE
set-head re-points origin/HEAD, which the clone copied from the source's checked-out branch and base-commit-guard.sh reads as the base; --prune drops the source's local branches that arrived as origin/*.${GATE:+ The last line copies the .claude/ files git ignores (tracked ones arrive with the clone) and the info/exclude lines that keep them ignored: git clone carries neither.} It is not a worktree: once its work is pushed, remove it by deleting the directory."
jq -n --arg r "$R" \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
exit 0
