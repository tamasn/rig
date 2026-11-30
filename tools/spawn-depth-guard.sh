#!/usr/bin/env bash
# spawn-depth-guard.sh — PreToolUse(Agent) deny hook: a sub-agent does not spawn sub-agents,
# and an untyped spawn names its model unless a default tier is set.
# Where settings env sets CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH to 1, it turns nesting off natively,
# forks included: a fork keeps the Agent tool but its call errors (Claude Code sub-agents docs,
# checked 2026-10-29), and this hook backs that up. A memex spoke installs this hook without
# those settings, and there it is the depth and tier control.
# MEASURED 2026-09-10, three research sessions: the drivers dispatched 3, 5 and 7
# agents; 33, 24 and 27 ran. In the 3-spawn run the levels below depth 1 took 72% of the
# tokens, and the whole tree ran opus because no spawn passed a model — the child inherited
# the parent's tier in silence. 978M tokens across that day, 96% of it under agents the
# driver never saw. Prose did not hold: the recursion was what the delegation instructions'
# count triggers then told each sub-agent to do.
# IDENTITY. Same discriminator as spawn-git-guard.sh, calibrated by the same measurement:
# .agent_id is minted for a delegated agent, absent for a session's own driver. .agent_type
# is stamped on the MAIN DRIVER too, and .transcript_path is IDENTICAL for a sub-agent and
# its parent — neither is a discriminator. Never reach for either.
# DEPTH is not in the payload, so this caps depth at 1 (main spawns; a sub-agent does not)
# rather than at an arbitrary N. A genuinely recursive orchestration sets CC_ALLOW_RECURSION=1
# and raises CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH.
# TIER fires on an untyped spawn when CLAUDE_CODE_SUBAGENT_MODEL is unset: a set default is the
# tier an untyped spawn runs on. Settings `env` reaches hook processes.
set -u
command -v jq >/dev/null 2>&1 || exit 0   # no jq -> emit nothing valid rather than garbage
PAYLOAD=$(cat)
TOOL=$(printf '%s' "$PAYLOAD" | jq -r '.tool_name // empty' 2>/dev/null) || exit 0
[ "$TOOL" = "Agent" ] || exit 0

AGENT=$(printf '%s' "$PAYLOAD" | jq -r '.agent_id // .subagent_type // empty' 2>/dev/null)
IDENT="unknown"
if [ "${CLAUDE_SUBAGENT:-}" = "1" ] || { [ -n "$AGENT" ] && [ "$AGENT" != "main" ]; }; then
  IDENT="sub"
elif [ "$AGENT" = "main" ]; then
  IDENT="main"
else
  case "${AI_AGENT:-}" in
    claude-code_*) IDENT="main" ;;   # calibrated: this harness stamps identity only on subs
  esac
fi

deny() { jq -n --arg r "$1" \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0; }

# R1 — no recursion. Unknown identity fails closed: a harness that stops stamping agent_id
# must break visibly here rather than silently re-open unbounded fan-out.
if [ "$IDENT" != "main" ] && [ "${CC_ALLOW_RECURSION:-}" != "1" ]; then
  if [ "$IDENT" = "sub" ]; then
    deny "sub-agents do not spawn sub-agents. Return your findings to the driver and let it fan out; recursion is invisible to the session that started it. If this orchestration genuinely needs a second level, the driver sets CC_ALLOW_RECURSION=1."
  fi
  deny "spawn-depth-guard: cannot determine agent identity — no agent_id/subagent_type in the payload and no recognized harness signature (AI_AGENT). Failing closed. If this is the main driver on a new harness, recalibrate the signature in spawn-depth-guard.sh, or disable this hook until it is fixed."
fi

# R2 — explicit tier on an untyped spawn, unless settings name a default tier.
if [ -z "${CLAUDE_CODE_SUBAGENT_MODEL:-}" ]; then
  SUBTYPE=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.subagent_type // empty' 2>/dev/null)
  MODEL=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.model // empty' 2>/dev/null)
  case "$SUBTYPE" in
    ""|general-purpose|claude)
      [ -n "$MODEL" ] || deny "state the model on this spawn: no default tier is set (CLAUDE_CODE_SUBAGENT_MODEL), so an omitted tier inherits the parent's and search-and-summarize work silently runs at the strongest tier: haiku or sonnet for search, fetch, summarize and mechanical edits; opus for planning, review and hard reasoning."
      ;;
  esac
fi
exit 0
