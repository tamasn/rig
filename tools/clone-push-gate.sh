#!/usr/bin/env sh
# clone-push-gate.sh — the entry for clone-push-gate.py: a push to a hub clone from a session not
# rooted in it runs that clone's verification gate. What it gates, its fail mode and its limits are
# stated in clone-push-gate.py's header, never here.
# Wired in the rig plugin's hooks/hooks.json as a PreToolUse(Bash) hook with onFailure "block", so it
# runs on every Bash call in every project and any exit but 0, or output that is not JSON, blocks
# that call: every path below exits 0, and the glob keeps python3 off any payload without "push".
# When python3 is absent or exits non-zero it denies when a hub sits above the payload cwd, as
# given or as its physical path; elsewhere it passes. Deny JSON here is a fixed literal, so no jq
# is needed. PYTHONCOERCECLOCALE=0: python3 would otherwise export LC_CTYPE=C.UTF-8 under a C
# locale, and the clone's commands would run under a locale the per-clone gate never gives them;
# CLONE_PUSH_GATE_PCL carries the caller's own value (x<value>, or empty when unset) for
# clean_env() to hand back to the clone's commands and the nvm probe.
set -u
INPUT="$(cat)"
case "$INPUT" in *push*) ;; *) exit 0 ;; esac
HERE="$(cd "$(dirname "$0")" && pwd -P)"
if command -v python3 >/dev/null 2>&1; then
  OUT="$(printf '%s' "$INPUT" | CLONE_PUSH_GATE_PCL="${PYTHONCOERCECLOCALE+x$PYTHONCOERCECLOCALE}" PYTHONCOERCECLOCALE=0 \
    python3 "$HERE/clone-push-gate.py" 2>/dev/null)" && { printf '%s' "$OUT"; exit 0; }
  MSG="Clone push gate failed (python3 exited non-zero), so this push was not verified. Run tools/clone-push-gate.py by hand on the payload to see the error."
else
  MSG="Clone push gate cannot run: python3 is not on PATH, so this push to a hub clone cannot be verified. Install python3, then retry."
fi
near_hub() {
  R="$(printf '%s' "$INPUT" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
  for D in "$R" ${R:+"$(CDPATH= cd -- "$R" 2>/dev/null && pwd -P)"}; do
    while [ -n "$D" ] && [ "$D" != "/" ] && [ "$D" != "." ]; do
      grep -q 'Hub structure version' "$D/AGENTS.md" 2>/dev/null && return 0
      D="$(dirname "$D")"
    done
  done
  return 1
}
near_hub || exit 0
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}' "$MSG"
exit 0
