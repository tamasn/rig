#!/usr/bin/env bash
# spawn-git-guard.sh — PreToolUse(Bash) deny hook: sub-agents never run git state changes
# (the spawn contract: a sub-agent edits files, the driver commits; the prose boundary was
# breached six times).
# Reads the hook payload on stdin. CALIBRATED fail-closed (revised on live
# evidence 2026-08-26, RE-CALIBRATED 2026-08-31 on harness claude-code_2-1-251 after the
# 2026-08-26 rule denied a background-job MAIN driver its own promotion commit).
# Measured payloads, both captured from a live hook invocation on 2026-08-31:
#   main driver (background job) -> agent_type='claude',           agent_id ABSENT
#   sub-agent (general-purpose)  -> agent_type='general-purpose',  agent_id PRESENT
# Two consequences, and they are why the rule moved:
#   - .agent_type is now stamped on the MAIN DRIVER too, so its mere presence proves
#     nothing. The 2026-08-26 rule read it (and a bare id) as a sub-agent witness and so
#     denied every background job. Never re-add a presence test on .agent_type.
#   - .transcript_path is IDENTICAL for a sub-agent and its parent (both name the parent
#     session's .jsonl), so it is not a discriminator either. Do not reach for it.
# The discriminator is .agent_id: the harness mints one for a delegated agent and none for
# a session's own driver, interactive or background.
#   - payload .agent_id (or .subagent_type) present         -> sub-agent: deny state changes
#   - CLAUDE_SUBAGENT=1 env                                 -> sub-agent (secondary witness)
#   - no identity field, env AI_AGENT matches claude-code_* -> the calibrated harness's
#     main-driver signature: allow
#   - no identity field, NO recognized harness signature    -> FAIL CLOSED: deny loudly.
#     A harness swap breaks visibly instead of silently un-guarding the boundary.
# Residual risk, accepted: a claude-code update that stops stamping sub-agent .agent_id
# is indistinguishable from main here; the backstop is the driver's post-delegation
# git-state verification. Re-measure both payloads after a harness upgrade — this rule has
# now been invalidated twice by one, and the failure is silent in the un-guarding direction.
# DETECTION. What passes is a command whose first non-flag token after 'git' is a verb absent
# from the list below -- 'status', 'log', 'diff', 'show', 'rev-parse', 'for-each-ref',
# 'ls-files', 'blame'. The token, not the intent: see the -c/-C limit below. A verb that IS on
# the list denies in every form, read-only subcommands included: 'git stash list', 'git tag',
# 'git branch' and 'git add -n' are denied too, so this is not a general read-only pass.
# Deliberately OUT, and each one measured as ALLOW: 'apply' and 'checkout-index' write only
# worktree files, which sub-agents are supposed to write; 'config', 'remote', 'gc', 'prune',
# 'repack', 'maintenance', 'init', 'clone', 'hash-object', 'write-tree', 'rerere',
# 'sparse-checkout' and 'submodule' touch config, the object store or a nested checkout
# rather than this repo's refs, and are a different boundary than the spawn contract draws.
# 'worktree' is the single discriminated verb, per occurrence, so 'worktree list' passes --
# a mechanical sweep that enumerates worktrees must be delegable. 'branch' was
# discriminated on -d/-D/-m/-M until 2026-09-02; that left '--delete', '--move', '-C' and a
# plain 'git branch <newname>' -- all ref writes -- passing, so it is denied whole and a
# sub-agent reads its branch with 'rev-parse --abbrev-ref HEAD' or 'for-each-ref' instead.
# A 2026-09-10 report that this guard also denies 'git rev-parse', 'git status' and plain
# reads was checked against the guard and is wrong for those two: neither verb is on the list
# and both measured as allowed. What it got right is 'git branch --contains' (denied on
# purpose, above) and 'git merge-base' (a boundary defect, fixed at END below).
# Limits, measured: grep is line-based, so a backslash-newline after 'git' defeats the match
# entirely, and so does quoting the verb ('git "commit" -m x'). A worktree token is read as
# 'list' only when what follows leaves the [[:alnum:]-] class, so 'git worktree list_add'
# passes while 'listing' and 'list-add' deny; git has no such subcommand either way. A
# continuation after 'worktree' does fail closed. A pre-verb '-c <key>=<value>' or
# '-C <path>' whose argument BEGINS with a deny-listed verb puts that token in verb position,
# so the read-only 'git -c branch.autoSetupMerge=false log' and 'git -C branch status' are
# denied (measured; only a LEADING match counts, so 'git -c color.branch=always log' passes).
# This is pre-existing for every OTHER listed verb (measured on the pre-change guard: 17 of
# the 18 denied, e.g. 'git -c push.default=simple log'); denying 'branch' whole added the
# 'branch.*' instance, which was the one that used to pass.
# It fails closed, and the fix is consuming -c/-C's argument before the verb match, not
# another clause.
# The leading anchor rejects a preceding alphanumeric, '_', '.' or '-' rather than allow-listing
# delimiters: the allow-list omitted '(' and the backtick, so $(git commit) and `git push`
# went undetected. Accepted cost: a quoted mention such as grep "git commit" is denied too;
# rephrase the search.
# JSON is built with jq exclusively: a hook that emits malformed JSON fails open silently.
set -u
command -v jq >/dev/null 2>&1 || exit 0   # no jq -> emit nothing valid rather than garbage
PAYLOAD=$(cat)
CMD=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -n "$CMD" ] || exit 0
# .agent_id only -- NOT .agent_type, which the main driver also carries (see header).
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
[ "$IDENT" = "main" ] && exit 0
GIT='(^|[^[:alnum:]_.-])git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+(-[^[:space:]]+[[:space:]]+)*'
# The line is: a verb that moves a REF, HEAD, HISTORY or the INDEX. The second row was
# absent until 2026-09-15 and every one of it measured as ALLOW -- 'git pull' merges into the
# current branch, which is strictly worse than the 'merge' beside it that was denied all
# along, and 'git update-ref' moves any ref outright. Hyphenated verbs are spelled in full
# because END (below) excludes '-', which is also what keeps the read-only 'git fetch-pack'
# out of the match. 'git request-pull' is kept out by the LEADING anchor instead -- the '-'
# before 'pull' is in the rejected class -- so the two near-misses pin different halves.
VERBS='(commit|push|rebase|merge|reset|checkout|switch|add|rm|mv|clean|restore|stash|tag|cherry-pick|am|revert|branch'
VERBS="${VERBS}|pull|fetch|update-ref|symbolic-ref|bisect|replace|filter-branch|notes|reflog|update-index|read-tree)"
# END, not \b: \b treats '-' as a boundary, so 'merge' matched 'git merge-base' and a
# sub-agent's ancestry read was denied as a state change (observed 2026-09-10; it had to
# route around the guard). Every hyphenated git command whose first segment is on the list
# above is plumbing that writes no ref -- merge-base, merge-tree, merge-file, merge-index,
# commit-tree, commit-graph, checkout-index -- so admitting them costs the boundary nothing.
# Same defect class, same fix: a hyphenated plumbing command is not its first segment's verb.
END='([^[:alnum:]_.=-]|$)'
HIT=""
printf '%s' "$CMD" | grep -qE "${GIT}${VERBS}${END}" && HIT=1
# worktree, per occurrence: every one must be `list`. A subcommand-alternation instead of
# this let `git worktree "add"` and a line-continued `git worktree \<newline> add` through.
[ -n "$(printf '%s' "$CMD" | grep -oE "${GIT}worktree\b([[:space:]]+[[:alnum:]-]+)?" | grep -vE 'worktree[[:space:]]+list$')" ] && HIT=1
if [ -n "$HIT" ]; then
  if [ "$IDENT" = "sub" ]; then
    R="sub-agents edit files; the driver commits. Return your changes; do not run git state changes."
  else
    R="spawn-git-guard: cannot determine agent identity — no agent_id/subagent_type in the payload and no recognized harness signature (AI_AGENT). Failing closed. If this is the main driver on a new harness, recalibrate the signature in spawn-git-guard.sh, or disable this hook until it is fixed."
  fi
  jq -n --arg r "$R" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
fi
exit 0
