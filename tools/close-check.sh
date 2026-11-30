#!/usr/bin/env bash
# close-check.sh — verify a task close before the close commit (core/loop.md §Close).
# Usage: close-check.sh <summary.md> [--repo <landing-tree>] [--base <ref>] [--as <path>]
# Checks: Status is done|abandoned; EndSha present (done) and, with --repo/--base,
# reachable from base; on a done task under a branching policy, Branch: set (and PR: under
# pr) — without them git cannot find the task (core/loop.md §Branch naming); ## Learnings non-empty or an explicit none-declaration;
# every ## Deferred bullet carries a [open]/[closed] status (each offender named by
# line and by the tag it actually carries — a bare count cost a grep to locate); a wrapped deferred
# item's first line is self-contained (ends as a sentence — the backlog indexes it alone).
# Policy cascade (core/git.md §Propagation policy): the summary's Propagation: override,
# then <DOCS_DIR>/AGENTS.md ## AI Workflow Settings, then the hub's AGENTS.md (## Hub
# Settings, else ## AI Workflow Settings), then pr. <DOCS_DIR> is read off the summary's path
# (<DOCS_DIR>/tasks/<ID>/summary.md); --as names that path when the file checked is a copy
# (the close guard checks a temp copy of the staged summary). A path in no docs layout, or a
# value outside direct|branch|pr, leaves the policy unresolved and the Branch:/PR: check
# unrun — said in the output, never a failure: close guards installed before --as still close.
# The cascade reads the task doc's tree, not the landing tree; a task that landed only in a
# direct tree says so with its own Propagation: override, which the failure text names.
# Exit 0 pass; 1 violations (listed); 2 cannot run.
set -u
F="${1:-}"; REPO=""; BASE=""; AS=""
shift || true
while [ $# -gt 0 ]; do case "$1" in
  --repo) REPO="$2"; shift 2;; --base) BASE="$2"; shift 2;; --as) AS="$2"; shift 2;;
  *) echo "close-check: unknown arg $1" >&2; exit 2;;
esac; done
[ -f "$F" ] || { echo "close-check: no such file: $F" >&2; exit 2; }
fm() { awk -v k="$1" 'NR>1 && /^---$/{exit} $1==k":"{sub(/^[^:]*:[[:space:]]*/,""); print; exit}' "$F"; }
FAIL=0
v() { echo "close-check: FAIL — $*"; FAIL=1; }
STATUS=$(fm Status); ENDSHA=$(fm EndSha)
case "$STATUS" in
  done|abandoned) ;;
  *) v "Status is '$STATUS', expected done or abandoned";;
esac
if [ "$STATUS" = "done" ] && [ -z "$ENDSHA" ]; then v "EndSha is empty on a done task"; fi
# A setting's value: the key bold or plain (`- **Propagation:** x`, `- **Propagation**: x`,
# `- Propagation: x`), first match inside the named ## section. The first word is read with
# backticks and leading non-letters dropped, cut at the next non-letter and lowercased
# (`pr` (branch → PR …), `branch`, and "Direct" read as the bare word); a word with no
# letters comes back raw, so it is noted rather than read as unset.
norm() { local raw w; raw=$(printf '%s' "$1" | tr -d '`' | awk '{print $1; exit}')
  w=$(printf '%s' "$raw" | sed 's/^[^A-Za-z]*//; s/[^A-Za-z].*//' | tr 'A-Z' 'a-z')
  if [ -n "$w" ]; then printf '%s' "$w"; else printf '%s' "$raw"; fi; }
setting() { [ -f "$1" ] || return 0; norm "$(awk -v h="$2" '
  /^## /{f=($0==h); next}
  f && /^[[:space:]]*-[[:space:]]*(\*\*)?Propagation(\*\*)?:/{
    v=$0; sub(/^[[:space:]]*-[[:space:]]*(\*\*)?Propagation(\*\*)?:(\*\*)?[[:space:]]*/,"",v)
    print v; exit}' "$1")"; }
POLICY=$(norm "$(fm Propagation)"); POLICY_FROM="the task's Propagation: override"
if [ -z "$POLICY" ]; then
  P="${AS:-$F}"; DOCS=""; HUB=""; DOCS_LOST=""
  case "$P" in */tasks/*/summary.md|tasks/*/summary.md)
    DOCS=$(dirname "$(dirname "$(dirname "$P")")")
    DOCS_ABS=$(CDPATH= cd -- "$DOCS" >/dev/null 2>&1 && pwd) && DOCS="$DOCS_ABS" || DOCS_LOST=1;; esac
  if [ -n "$DOCS" ]; then
    D="$DOCS"; while [ "$D" != "/" ] && [ "$D" != "." ]; do
      if grep -q 'Hub structure version' "$D/AGENTS.md" 2>/dev/null; then HUB="$D"; break; fi
      D=$(dirname "$D"); done
    POLICY=$(setting "$DOCS/AGENTS.md" "## AI Workflow Settings"); POLICY_FROM="$DOCS/AGENTS.md"
    if [ -z "$POLICY" ] && [ -n "$HUB" ]; then
      POLICY=$(setting "$HUB/AGENTS.md" "## Hub Settings")
      [ -n "$POLICY" ] || POLICY=$(setting "$HUB/AGENTS.md" "## AI Workflow Settings")
      POLICY_FROM="$HUB/AGENTS.md"; fi
    if [ -z "$POLICY" ] && { [ -n "$HUB" ] || [ -f "$DOCS/AGENTS.md" ]; }; then
      POLICY=pr; POLICY_FROM="the default"; fi
  fi
fi
OVR="— or, if the task landed only in a direct tree, set Propagation: direct in its frontmatter"
case "$POLICY" in
  direct) ;;
  branch|pr)
    if [ "$STATUS" = "done" ]; then
      [ -n "$(fm Branch)" ] || v "Branch: is empty on a done task under policy $POLICY (from $POLICY_FROM); git cannot find the task without it $OVR"
      [ "$POLICY" != "pr" ] || [ -n "$(fm PR)" ] || v "PR: is empty on a done task under policy pr (from $POLICY_FROM) $OVR"
    fi;;
  "") if [ -n "${DOCS_LOST:-}" ]; then WHY="docs dir $DOCS not found from $(pwd)"
      elif [ -n "${DOCS:-}" ]; then WHY="no AGENTS.md at $DOCS and no hub above it"
      else WHY="no docs layout above ${AS:-$F}; pass --as <path>"; fi
      echo "close-check: note — policy unresolved ($WHY); Branch:/PR: not checked";;
  *) echo "close-check: note — Propagation '$POLICY' (from $POLICY_FROM) is not direct, branch or pr; Branch:/PR: not checked";;
esac
if [ -n "$ENDSHA" ] && [ -n "$REPO" ]; then
  git -C "$REPO" cat-file -e "$ENDSHA^{commit}" 2>/dev/null || v "EndSha $ENDSHA does not exist in $REPO"
  if [ -n "$BASE" ]; then
    git -C "$REPO" merge-base --is-ancestor "$ENDSHA" "$BASE" 2>/dev/null || v "EndSha $ENDSHA not reachable from $BASE (direct policy requires landed)"
  fi
fi
LEARN=$(awk '/^## Learnings/{f=1;next} /^## /{f=0} f&&NF' "$F" | head -1)
[ -n "$LEARN" ] || v "## Learnings is empty — promote learnings or declare 'None — <why>'"
BAD_DEF=$(awk '/^## Deferred/{f=1;next} /^## /{f=0}
  f&&/^- /&&!/^- \[(open|closed)\]/{
    if(match($0,/^- \[[^]]*\]/)) t="[" substr($0,4,RLENGTH-4) "]"; else t="(no status tag)";
    print "  line " NR ": " t}' "$F")
[ -z "$BAD_DEF" ] || v "deferred item(s) with a status outside [open]/[closed] — backlog.sh indexes [open] only:
$BAD_DEF"
WRAPBAD=$(awk '/^## Deferred/{f=1;next} /^## /{f=0}
  f&&/^- /{ln=NR; sc=($0 ~ /[.!?][^a-zA-Z0-9]*$/); pend=1; next}
  f&&pend&&/^[[:space:]]*$/{pend=0;next}
  f&&pend{if(!sc)print ln; pend=0}' "$F")
[ -z "$WRAPBAD" ] || v "deferred item(s) at line(s) $(echo $WRAPBAD | tr '\n' ' ')wrap without a self-contained first line — end the first line as a sentence; the backlog indexes it alone"
[ $FAIL -eq 0 ] && echo "close-check: OK — $F" || exit 1
