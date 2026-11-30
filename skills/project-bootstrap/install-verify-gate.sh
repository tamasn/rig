#!/usr/bin/env sh
#
# install-verify-gate.sh — install the verification-gate PreToolUse(Bash) hook
# (core/review.md §The verification gate) into a repo CLONE. Under the hub-only model the hub is the
# single source of truth for docs, so this script no longer scaffolds any docs
# tree — /rig:hub-bootstrap lays down the hub (mani tasks from mani-tasks.yaml) and its
# registry-guard hook, and /rig:hub-attach-repo + /rig:docs-bootstrap scaffold the repo's
# docs at <hub>/specs/repo-docs/<key>/. This script installs ONLY the verify gate,
# into the clone, keeping the shared repo unpolluted (see below).
#
# The gate runs Build + Test (blocking) and Lint (warn-only) before any
# git push / gh pr create / gh pr merge / git merge in the clone.
#
# Run from inside the clone; it operates on the current working directory.
# Args: $1=BUILD_CMD $2=TEST_CMD $3=LINT_CMD $4=DEFAULT_BRANCH (all optional; empty = skip).

# $0, not ${BASH_SOURCE[0]} — the shebang is `sh`, and under a POSIX shell (dash)
# ${BASH_SOURCE[0]:-$0} is a "Bad substitution" parse error, leaving SCRIPT_DIR
# wrong and silently half-installing at exit 0. This script is always executed,
# never sourced (it acts on `pwd`), so $0 is the correct source of its own path.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
TARGET_DIR="$(pwd -P)"
BUILD_CMD="${1:-}"
TEST_CMD="${2:-}"
LINT_CMD="${3:-}"
DEFAULT_BRANCH="${4:-}"

# Unpolluted shared repo: the hook + its settings live in the clone's *local*
# (git-excluded) Claude settings, never the committed .claude/settings.json —
# same rule as the per-clone claude-link shim in /rig:hub-attach-repo. Teammates who
# clone the shared repo are unaffected; this checkout gets the gate.
mkdir -p "$TARGET_DIR/.claude/hooks"
cp -f "$SCRIPT_DIR/verify-gate-hook-template.sh" "$TARGET_DIR/.claude/hooks/verify-gate-hook.sh"
chmod +x "$TARGET_DIR/.claude/hooks/verify-gate-hook.sh"

# Exclude both artifacts from the shared repo (per-clone, never committed). --git-path names
# the file git reads: in a linked worktree that is the common dir's, not the worktree's own.
if git -C "$TARGET_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  EXCLUDE="$(git -C "$TARGET_DIR" rev-parse --git-path info/exclude)"
  case "$EXCLUDE" in /*) : ;; *) EXCLUDE="$TARGET_DIR/$EXCLUDE" ;; esac
  mkdir -p "$(dirname "$EXCLUDE")"
  for pat in '.claude/settings.local.json' '.claude/hooks/verify-gate-hook.sh'; do
    grep -qxF "$pat" "$EXCLUDE" 2>/dev/null || printf '%s\n' "$pat" >> "$EXCLUDE"
  done
fi

# Merge the env mirror + the verify-gate PreToolUse(Bash) hook into the clone's
# local settings with a real JSON merge (python3, then jq), so an existing
# settings.local.json is preserved. A file the merge cannot keep — not JSON, or env,
# hooks, PreToolUse, a group, its hooks or a hook of the wrong type — is left unchanged
# and the installer exits 1, as it does with neither tool: the mani task reports
# "installed" on any exit 0. A null env, hooks, PreToolUse or group hooks reads as absent.
# The entry carries a timeout and onFailure "block" (Claude Code 2.1.295+): a
# PreToolUse hook that times out otherwise lets the push through unverified, and the
# default timeout (600 s) is shorter than some clones' Build + Test. With "block", any
# exit but 0 or 2 also blocks every Bash call in the clone. A re-run adds both fields to an
# entry an older installer wrote, and an empty argument keeps the stored command.
# The entry is exec form ("args": [], Claude Code 2.1.139+): no shell splits a project
# path with a space, so the hook still starts. Its command is the string older installers
# wrote, so a re-run finds their entries. An entry counts as installed only under a
# matcher that covers Bash; otherwise a Bash entry is added.
SETTINGS="$TARGET_DIR/.claude/settings.local.json"
HOOK_CMD='${CLAUDE_PROJECT_DIR}/.claude/hooks/verify-gate-hook.sh'
HOOK_TIMEOUT=1800
REFUSED="left unchanged, so the verify gate in this clone is not wired — fix it and re-run"
if command -v python3 >/dev/null 2>&1; then
  BUILD_CMD="$BUILD_CMD" TEST_CMD="$TEST_CMD" LINT_CMD="$LINT_CMD" \
  DEFAULT_BRANCH="$DEFAULT_BRANCH" SETTINGS="$SETTINGS" HOOK_CMD="$HOOK_CMD" \
  HOOK_TIMEOUT="$HOOK_TIMEOUT" REFUSED="$REFUSED" python3 - <<'PY'
import json, os, re, sys
p = os.environ["SETTINGS"]
def refuse(why):
    sys.stderr.write("FAIL: %s cannot be merged (%s); %s\n" % (p, why, os.environ["REFUSED"]))
    sys.exit(1)
try:
    with open(p, encoding="utf-8-sig") as f:
        data = json.load(f)
except FileNotFoundError:
    data = {}
except ValueError as e:
    refuse("not valid JSON: %s" % e)
def field(parent, key, kind, where):
    v = parent.get(key)
    if v is None:
        v = parent[key] = kind()
    elif not isinstance(v, kind):
        refuse("%s is not %s" % (where, "an object" if kind is dict else "an array"))
    return v
if not isinstance(data, dict):
    refuse("the top level is not an object")
env = field(data, "env", dict, "env")
pre = field(field(data, "hooks", dict, "hooks"), "PreToolUse", list, "hooks.PreToolUse")
groups = []
for i, m in enumerate(pre):
    where = "hooks.PreToolUse[%d]" % i
    if not isinstance(m, dict):
        refuse(where + " is not an object")
    hs = m.get("hooks")
    if hs is None:
        continue
    if not isinstance(hs, list):
        refuse(where + ".hooks is not an array")
    for j, h in enumerate(hs):
        if not isinstance(h, dict):
            refuse("%s.hooks[%d] is not an object" % (where, j))
    groups.append((m, hs))
for k in ("BUILD_CMD", "TEST_CMD", "LINT_CMD", "DEFAULT_BRANCH"):
    v = os.environ.get(k, "")
    if v:
        env[k] = v
    else:
        env.setdefault(k, "")  # keep key present so the field is discoverable
def covers_bash(m):
    v = m.get("matcher")
    if v in (None, "", "*"):
        return True
    if not isinstance(v, str) or not re.fullmatch(r"[A-Za-z0-9_ ,|-]+", v):
        return False
    return "Bash" in [s.strip() for s in re.split(r"[|,]", v)]
cmd = os.environ["HOOK_CMD"]
wiring = {"timeout": int(os.environ["HOOK_TIMEOUT"]), "onFailure": "block"}
ours = [(m, h) for m, hs in groups for h in hs if h.get("command") == cmd]
for m, h in ours:
    t = h.get("timeout")
    num = isinstance(t, (int, float)) and not isinstance(t, bool)
    h["timeout"] = max(t, wiring["timeout"]) if num else wiring["timeout"]
    h["onFailure"] = "block"
    if h.get("args") is None:
        h["args"] = []
if not any(covers_bash(m) for m, h in ours):
    pre.append({"matcher": "Bash",
                "hooks": [dict({"type": "command", "command": cmd}, **wiring, args=[])]})
with open(p, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
elif command -v jq >/dev/null 2>&1; then
  [ -f "$SETTINGS" ] || printf '{}\n' > "$SETTINGS"
  TMP="$SETTINGS.tmp.$$"
  if ERR="$(jq -n --arg b "$BUILD_CMD" --arg t "$TEST_CMD" --arg l "$LINT_CMD" \
     --arg d "$DEFAULT_BRANCH" --arg hc "$HOOK_CMD" --argjson to "$HOOK_TIMEOUT" '
    def need($v; $t; $w): if $v == null or ($v | type) == $t then .
      else error("\($w) is not \(if $t == "object" then "an object" else "an array" end)") end;
    def check: (if type != "object" then error("the top level is not an object") else . end)
      | need(.env; "object"; "env") | need(.hooks; "object"; "hooks")
      | need(.hooks.PreToolUse; "array"; "hooks.PreToolUse")
      | reduce ((.hooks.PreToolUse // []) | to_entries[]) as $g (.;
          "hooks.PreToolUse[\($g.key)]" as $w
          | if ($g.value | type) != "object" then error("\($w) is not an object") else . end
          | need($g.value.hooks; "array"; "\($w).hooks")
          | reduce (($g.value.hooks // []) | to_entries[]) as $h (.;
              if ($h.value | type) != "object" then error("\($w).hooks[\($h.key)] is not an object") else . end));
    def covers: .matcher as $v
      | if $v == null or $v == "" or $v == "*" then true
        elif ($v | type) == "string" and ($v | test("^[A-Za-z0-9_ ,|-]+$"))
        then any($v | splits("[|,]") | gsub("^ +| +$"; ""); . == "Bash")
        else false end;
    def wire: {timeout: $to, onFailure: "block"};
    def upgrade: . + wire
      + {timeout: (if (.timeout | type) == "number" then ([.timeout, $to] | max) else $to end)}
      + (if .args == null then {args: []} else {} end);
    def keep($k; $v): if $v != "" then .[$k] = $v else .[$k] = (.[$k] // "") end;
    [inputs] | (if length != 1 then error("not one JSON value but \(length)") else .[0] end)
    | check
    | .env = ((.env // {}) | keep("BUILD_CMD"; $b) | keep("TEST_CMD"; $t)
                           | keep("LINT_CMD"; $l) | keep("DEFAULT_BRANCH"; $d))
    | .hooks = (.hooks // {})
    | .hooks.PreToolUse = ((.hooks.PreToolUse // [])
        | map(if .hooks then .hooks |= map(if .command == $hc then upgrade else . end) else . end))
    | if any(.hooks.PreToolUse[]; covers and any((.hooks // [])[]; .command == $hc)) then .
      else .hooks.PreToolUse += [{matcher: "Bash", hooks: [{type: "command", command: $hc} + wire + {args: []}]}] end
  ' "$SETTINGS" 2>&1 >"$TMP")"; then
    mv "$TMP" "$SETTINGS"
  else
    rm -f "$TMP"
    printf 'FAIL: %s cannot be merged (%s); %s\n' "$SETTINGS" "$ERR" "$REFUSED" >&2
    exit 1
  fi
else
  printf 'FAIL: neither python3 nor jq is available to merge %s; the verify gate in this clone is not wired\n' "$SETTINGS" >&2
  exit 1
fi
