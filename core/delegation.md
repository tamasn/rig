# Delegation

Mandatory preload with `loop.md`.

## When to delegate

The trigger counts are `always-on.md` §Delegation's, which is always loaded. A
read-only sub-agent returns the conclusion plus a `file:line` index.

Independent units fan out **in one message**. The test: would the units need to talk to each
other? If yes, it is one coupled problem — keep it in one agent; never split one problem's
reasoning across collaborators. Depth and default tier are settings `env` (`always-on.md`
§Delegation); `tools/spawn-depth-guard.sh` backs the depth setting up.

## Spawn contract

Every spawn prompt states:

1. **Goal** — what to return, and that the final message is data for the driver, not prose
   for the user.
2. **Verbatim inputs** — every path, ref, range, and command resolved by the driver and
   pasted literally. A sub-agent that self-resolves a range can end up diffing nothing.
3. **Scope bound** — which files/areas are in scope, and how many sources or fetches;
   out-of-scope observations are reported, not acted on.
4. **Git boundary** — sub-agents edit files; they never run git state changes. Which verbs
   those are is the hook's list (`tools/spawn-git-guard.sh`), never restated here. Enforced
   by that hook, not trusted to prose — it was breached six times when it was prose.
5. **Return contract** — the exact shape and length of the answer (findings with
   `file:line`, a yes/no with evidence, a diff summary).

A spawn prompt is production text: verify any factual claim it makes before writing it, and
instruct the receiving agent to verify premises, not reconcile to them.

## Waiting

A backgrounded sub-agent is waited for, never polled: each re-read costs a turn whether or not
the agent has finished (measured: 13 such reads in one run, 6 of them returning nothing, plus
a `sleep` the harness refused). Block on the harness's own wait primitive and read the
result once it returns. If the harness offers none, say so and let the user decide — never
substitute sleeps or repeated reads.

## Trust boundary

Sub-agent output is a claim, not a fact:

- Re-run any **figure** a sub-agent reports before it enters a durable document or a
  decision.
- Check a **verdict** against the evidence it cites — a conclusion can contradict its own
  quoted `file:line`.
- Treat a suggested **fix** as a hypothesis; verify the premise against the cited source
  before applying.
- After any delegation that touched the working tree, verify git state — `git status`,
  `git diff --cached`, and the reflog — regardless of what the agent reported.
- Account for every spawned agent by name; a non-returning agent is an open item, not a
  pass.
