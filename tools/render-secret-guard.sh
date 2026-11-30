#!/usr/bin/env sh
# render-secret-guard.sh — the entry for render-secret-guard.py: a kustomize rendering of apps/ or
# infrastructure/ never reaches a file or the session output with its Secrets in it. What it denies
# and its limits are stated in render-secret-guard.py's header, never here.
# The PreToolUse(Bash) hook, wired in the rig plugin's hooks/hooks.json, so it runs on every Bash
# call in every project: the glob below keeps python3 off every payload that does not mention
# kustomize.
# When the check cannot run — python3 absent, or exiting other than 0, or exiting 2 because the
# command did not parse — it decides on the raw text: a kubectl/oc kustomize or kustomize build and
# an `apps` or `infrastructure` path segment, with no `kind: Secret` filter in the text, deny unless
# the text sends a stdout to /dev/null or pipes into wc or a counting grep (-c, -q, -l, -L as the
# first flag), the only routes on which the check would have passed. Coarse by design: one such
# route anywhere in the text passes every render in it. Deny JSON here is a fixed literal, so no jq
# is needed.
set -u
INPUT="$(cat)"
case "$INPUT" in *kustomize*) ;; *) exit 0 ;; esac
HERE="$(cd "$(dirname "$0")" && pwd -P)"
if command -v python3 >/dev/null 2>&1; then
  OUT="$(printf '%s' "$INPUT" | python3 "$HERE/render-secret-guard.py" 2>/dev/null)"
  RC=$?
  [ "$RC" -eq 0 ] && { printf '%s' "$OUT"; exit 0; }
  [ "$RC" -eq 2 ] && WHY="its command did not parse" || WHY="it failed (python3 exited $RC)"
else
  WHY="python3 is not on PATH"
fi
printf '%s' "$INPUT" | grep -Eq '(kubectl|oc)[^|;&]*[[:space:]]kustomize|kustomize[[:space:]]+build' || exit 0
printf '%s' "$INPUT" | grep -Eq '(^|[/[:space:]"])(apps|infrastructure)(/|[^A-Za-z0-9_.-]|$)' || exit 0
printf '%s' "$INPUT" | grep -q 'kind: Secret' && exit 0
printf '%s' "$INPUT" | grep -Eq '(^|[^0-9])>[[:space:]]*/dev/null|\|[[:space:]]*(wc|e?grep[[:space:]]+-[A-Za-z]*[cqlL])' && exit 0
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"render-secret-guard: the check could not run (%s), and the command reads as a kustomize rendering of apps/ or infrastructure/ without the Secret filter, whose Secrets would reach a file or the session output, which Claude Code keeps on disk. Pipe every render through the documented drop_secrets awk filter first, count it (| wc -l, | grep -c), or discard it (> /dev/null); simplify the command if it did not parse. (tools/render-secret-guard.sh)"}}' "$WHY"
exit 0
