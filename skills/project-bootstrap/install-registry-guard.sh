#!/usr/bin/env sh
#
# install-registry-guard.sh — install the hub's two guards, each as a committed
# PreToolUse(Bash) hook and as a git pre-commit hook in this clone's local config: the
# registry guard (mechanics/registry.md refresh contract) and the close guard
# (core/loop.md §Close — close-check wired to the close commit). Run from
# the hub root; operates on the current working directory. Invoked by /rig:hub-bootstrap.
# Name kept for the load-bearing path. `--git-hooks` sets only the local-config
# pre-commit hooks and touches no tracked file — the per-clone step.
#
# Unlike the verify gate (per-clone, git-excluded — install-verify-gate.sh),
# this hook is part of the hub itself: the template is copied to
# .claude/hooks/registry-guard-hook.sh and wired into the hub's COMMITTED
# .claude/settings.json, so every machine that clones the hub gets the PreToolUse half
# with no local install step; the pre-commit half below needs `--git-hooks` per clone, and
# until git lists both guards as pre-commit hooks (never, on a git without config-based
# hooks) the registry guard asks on a commit in a dirty hub tree (its check 4). The installer
# asks git the same question after setting the config: a guard git does not list as enabled
# gets a WARNING in place of the line that reports it set — naming the git it needs where
# git has no `hook list` (it exits 129) or no `hook` command at all, git's own error where the
# listing fails for another reason, and where to find the guard's overriding config where git
# lists hooks. The exit status stays 0 — the config the installer owns is right in each case. A full
# run copies this machine's templates over the committed hooks, so it is the bootstrap and
# upgrade path, not the per-clone one. Idempotent — a JSON merge that preserves an
# existing settings.json and skips a hook entry it already added.
#
# The wiring resolves ${CLAUDE_PROJECT_DIR}, which a worktree session sets to the
# MAIN clone, so every worktree session runs the main clone's copy of each hook: a
# change to a hook reaches worktree sessions only once the main clone has pulled
# it. The hooks themselves inspect the session's own work tree (the payload's cwd)
# as well as CLAUDE_PROJECT_DIR's and the hook's own cwd's.
#
# A PreToolUse hook runs before the command, so a command that stages and commits in one
# call passes it unread. Each guard is therefore also a git pre-commit hook, in the hub's
# LOCAL git config (hook.<guard>.command and .event — config-based hooks, which run beside
# the leak gate's and any hooks-dir file). Linked worktrees share that config; the command
# path is relative to the committing tree's toplevel, so each worktree runs its own
# checked-out copy, and a tree that lacks the file passes, as one without the
# settings.json wiring does. Local config is per clone: run `--git-hooks` in each one.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
TARGET_DIR="$(pwd -P)"
git -C "$TARGET_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || { echo "FAIL: $TARGET_DIR is not a git work tree — git init the hub first; its pre-commit guards live in its git config" >&2; exit 1; }

git_hooks() {
  for G in registry-guard close-guard; do
    H=".claude/hooks/$G-hook.sh"
    git -C "$TARGET_DIR" config --local "hook.$G.event" pre-commit \
      && git -C "$TARGET_DIR" config --local "hook.$G.command" "[ ! -f $H ] || sh $H --git pre-commit" \
      || { echo "FAIL: cannot set the $G pre-commit hook in $TARGET_DIR's git config — the hub's $G misses commands that stage and commit in one call" >&2; exit 1; }
  done
  LRC=0; LOUT="$(git -C "$TARGET_DIR" hook list pre-commit 2>&1)" || LRC=$?
  # 129: no `hook list`. A git with no `hook` command at all answers 1, as other failures can;
  # `git hook -h` exits 129 where the command exists and git can read its config, which the
  # work-tree check above has established.
  OLDGIT=""; [ "$LRC" != 129 ] || OLDGIT=1
  if [ "$LRC" != 0 ] && [ -z "$OLDGIT" ]; then
    HRC=0; git -C "$TARGET_DIR" hook -h >/dev/null 2>&1 || HRC=$?
    [ "$HRC" = 129 ] || OLDGIT=1
  fi
  UNLISTED=""
  for G in registry-guard close-guard; do
    [ "$LRC" = 0 ] && printf '%s\n' "$LOUT" | grep -qx "$G" || UNLISTED="${UNLISTED:+$UNLISTED, }$G"
  done
  [ -n "$UNLISTED" ] || return 0
  if [ -n "$OLDGIT" ]; then
    echo "WARNING: git does not list $UNLISTED as a pre-commit hook in $TARGET_DIR ($(git --version)). The config is set, but config-based hooks need git 2.54 or later: until git is upgraded, a command that stages and commits in one call passes unchecked. The config takes effect then, with no re-run." >&2
  elif [ "$LRC" != 0 ]; then
    LERR="$(printf '%s' "$LOUT" | tr '\n' ' ' | sed 's/ *$//')"
    printf '%s\n' "WARNING: git does not list $UNLISTED as a pre-commit hook in $TARGET_DIR ($(git --version)): \`git hook list pre-commit\` failed with exit status $LRC (${LERR:-no message}). The config is set, but until that command lists the guards, a command that stages and commits in one call passes unchecked." >&2
  else
    printf '%s\n' "WARNING: git does not list $UNLISTED as an enabled pre-commit hook in $TARGET_DIR ($(git --version)). The config is set and this git lists hooks, so the guard is disabled or overridden in git config — find the setting with \`git config --show-origin --get-regexp '^hook\.<guard>\.'\`. Until it is removed, a command that stages and commits in one call passes that guard unchecked." >&2
  fi
}
if [ "${1:-}" = "--git-hooks" ]; then
  git_hooks
  [ -n "$UNLISTED" ] || echo "registry-guard + close-guard pre-commit hooks set in $TARGET_DIR's git config"
  exit 0
fi

mkdir -p "$TARGET_DIR/.claude/hooks"
for G in registry-guard close-guard; do
  cp -f "$SCRIPT_DIR/$G-hook-template.sh" "$TARGET_DIR/.claude/hooks/$G-hook.sh"
  chmod +x "$TARGET_DIR/.claude/hooks/$G-hook.sh"
done

SETTINGS="$TARGET_DIR/.claude/settings.json"
for G in registry-guard close-guard; do
HOOK_CMD='${CLAUDE_PROJECT_DIR}/.claude/hooks/'"$G"'-hook.sh'
# Idempotence matches on the hook FILENAME, not the exact command string: hand-written
# or older-format entries ("$CLAUDE_PROJECT_DIR/..." vs ${...}) must not duplicate on
# re-run (found live, 2026-08-26). The entry is exec form ("args": [], Claude Code 2.1.139+),
# as the verify gate's is: no shell splits a project path with a space. A re-run puts an
# entry holding exactly HOOK_CMD in exec form; any other matching entry is left as it is.
HOOK_NAME="$G-hook.sh"
if command -v python3 >/dev/null 2>&1; then
  SETTINGS="$SETTINGS" HOOK_CMD="$HOOK_CMD" HOOK_NAME="$HOOK_NAME" python3 - <<'PY'
import json, os
p = os.environ["SETTINGS"]
try:
    with open(p) as f:
        data = json.load(f)
except (FileNotFoundError, ValueError):
    data = {}
hooks = data.setdefault("hooks", {})
pre = hooks.setdefault("PreToolUse", [])
cmd = os.environ["HOOK_CMD"]
name = os.environ["HOOK_NAME"]
for m in pre:
    for h in m.get("hooks", []):
        if h.get("command") == cmd and h.get("args") is None:
            h["args"] = []
if not any(name in h.get("command", "") for m in pre for h in m.get("hooks", [])):
    pre.append({"matcher": "Bash",
                "hooks": [{"type": "command", "command": cmd, "args": []}]})
with open(p, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
elif command -v jq >/dev/null 2>&1; then
  [ -f "$SETTINGS" ] || printf '{}\n' > "$SETTINGS"
  TMP="$SETTINGS.tmp.$$"
  jq --arg hc "$HOOK_CMD" --arg hn "$HOOK_NAME" '
    (if .hooks.PreToolUse then .hooks.PreToolUse |= map(if .hooks then .hooks |= map(
      if .command == $hc and .args == null then .args = [] else . end) else . end) else . end)
    | if any((.hooks.PreToolUse // [])[].hooks[]?; .command | contains($hn)) then .
    else .hooks.PreToolUse = ((.hooks.PreToolUse // [])
      + [{matcher: "Bash", hooks: [{type: "command", command: $hc, args: []}]}]) end
  ' "$SETTINGS" > "$TMP" && mv "$TMP" "$SETTINGS"
else
  echo "FAIL: neither python3 nor jq available to merge the $G hook into $SETTINGS — the hub has NO $G" >&2
  exit 1
fi
done

git_hooks
if [ -z "$UNLISTED" ]; then
  echo "registry-guard + close-guard installed in $TARGET_DIR (committed .claude/settings.json; pre-commit in this clone's git config)"
else
  echo "registry-guard + close-guard installed in $TARGET_DIR (committed .claude/settings.json; pre-commit not active for $UNLISTED — see the WARNING)"
fi
