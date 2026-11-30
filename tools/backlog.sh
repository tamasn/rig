#!/usr/bin/env bash
# backlog.sh — rebuild <hub>/specs/backlog.md: the derived index of open deferred items
# across all permanent task dirs (core/knowledge.md). Deterministic; no timestamps.
# Usage: backlog.sh <hub-root> [--check]
#   rebuild (default): regenerate the index; self-containment and status-vocabulary
#     violations WARN only — a pre-existing violation from an old task must not block an
#     unrelated rebuild.
#   --check: diff against the on-disk file AND exit 1 on any self-containment or
#     status-vocabulary violation (close-check treats the same rules as
#     FAIL; a warning in a tool that exits 0 is how 15 of them accumulated).
# Task summaries are read from the COMMITTED tree (HEAD), never the working tree: the
# hub's main checkout is shared across sessions, and another session's uncommitted
# summary edit must not leak into a rebuilt index the committed sources do not produce
# (found live). Consequence: your own summary edits are indexed only once committed —
# commit the summary, then rebuild. A hub with no commits yet falls back to the working
# tree with a NOTE; the shared-checkout hazard needs a git history to exist at all.
set -u
HUB="${1:-}"; MODE="${2:-}"
[ -d "$HUB/specs/repo-docs" ] || { echo "backlog: not a hub root: $HUB" >&2; exit 2; }
SRC="$HUB"
if git -C "$HUB" rev-parse --verify --quiet HEAD >/dev/null 2>&1; then
  TMPSRC=$(mktemp -d) || exit 2
  trap 'rm -rf "$TMPSRC"' EXIT
  # git archive over a temp worktree: read-only (no .git/worktrees metadata appears in a
  # checkout other sessions share) and extracts only the subtree the scans read. Written
  # to a file, not piped into tar, so an archive failure cannot pass as an empty index.
  if git -C "$HUB" cat-file -e HEAD:specs/repo-docs 2>/dev/null; then
    git -C "$HUB" archive -o "$TMPSRC/src.tar" HEAD -- specs/repo-docs \
      || { echo "backlog: cannot read specs/repo-docs from HEAD in $HUB" >&2; exit 2; }
    tar -xf "$TMPSRC/src.tar" -C "$TMPSRC" \
      || { echo "backlog: cannot extract committed specs/repo-docs" >&2; exit 2; }
  fi
  mkdir -p "$TMPSRC/specs/repo-docs"
  SRC="$TMPSRC"
else
  # stdout, not stderr: stderr carries only content violations (tests and close-check
  # treat a non-empty stderr as findings); this is a status line like "rebuilt".
  echo "backlog: NOTE — no committed tree at $HUB; reading working tree"
fi
WARN=""; TAGWARN=""
OUT=$(
  echo "# Backlog"
  echo
  echo "Derived index of open deferred items across task dirs — rebuilt by tools/backlog.sh; never hand-edited."
  for sum in "$SRC"/specs/repo-docs/*/tasks/*/summary.md; do
    [ -f "$sum" ] || continue
    ITEMS=$(awk '/^## Deferred/{f=1;next} /^## /{f=0} f&&/^- \[open\]/' "$sum")
    [ -n "$ITEMS" ] || continue
    REPO=$(basename "$(dirname "$(dirname "$(dirname "$sum")")")")
    ID=$(basename "$(dirname "$sum")")
    SLUG=$(awk 'NR>1&&/^---$/{exit} $1=="Slug:"{print $2;exit}' "$sum")
    SCOPE=$(awk 'NR>1&&/^---$/{exit} $1=="Scope:"{sub(/^[^:]*:[[:space:]]*/,"");print;exit}' "$sum")
    echo
    printf '%s\n' "## $REPO — ${SLUG:-?} ($ID)"
    [ -n "$SCOPE" ] && printf 'Scope: %s\n' "$SCOPE"
    printf '%s\n' "$ITEMS"
  done
)
# The index only ever matches `^- [open]`, so a `## Deferred` bullet tagged with anything
# else (`[done]` — the word the frontmatter `Status:` field uses — is the hand's reflex) is
# a genuinely open item that silently never reaches the index, and close-check.sh is its
# first and only reader. Flag the tag here, at every rebuild, so the loss surfaces while
# the task is still running rather than at Close.
for sum in "$SRC"/specs/repo-docs/*/tasks/*/summary.md; do
  [ -f "$sum" ] || continue
  T=$(awk -v F="$HUB/${sum#"$SRC"/}" '/^## Deferred/{f=1;next} /^## /{f=0}
       f&&/^- /&&!/^- \[(open|closed)\]/{
         if(match($0,/^- \[[^]]*\]/)) t="[" substr($0,4,RLENGTH-4) "]"; else t="(no status tag)";
         print F":"NR": deferred status "t" is outside the vocabulary [open]/[closed]; the backlog indexes [open] only, so an open item tagged this way is invisible until Close"}' \
    "$sum")
  [ -n "$T" ] && TAGWARN="${TAGWARN}${T}"$'\n'
done

# The index carries an item's first line only (core/loop.md: that line must stand alone).
# Continuation lines are the DOCUMENTED shape — flag only a first line that is not
# self-contained (breaks mid-sentence: no terminal punctuation), because that is the case
# the index would mangle. A warning that fires on the correct shape gets ignored, taking
# the genuine case with it (core-design principle 10).
for sum in "$SRC"/specs/repo-docs/*/tasks/*/summary.md; do
  [ -f "$sum" ] || continue
  V=$(awk -v F="$HUB/${sum#"$SRC"/}" '/^## Deferred/{f=1;next} /^## /{f=0}
       f&&/^- \[open\]/{cur=NR; sc=($0 ~ /[.!?][^a-zA-Z0-9]*$/); next}
       f&&/^- /{cur=0;next}
       f&&cur&&/^[[:space:]]*$/{cur=0;next}
       f&&cur{if(!sc)print F":"cur": open item first line not self-contained; the backlog indexes that line alone";cur=0}' \
    "$sum")
  [ -n "$V" ] && WARN="${WARN}${V}"$'\n'
done
[ -n "$TAGWARN" ] && printf '%s' "$TAGWARN" >&2
[ -n "$WARN" ] && printf '%s' "$WARN" >&2
if [ "$MODE" = "--check" ]; then
  RC=0
  if [ -f "$HUB/specs/backlog.md" ] && printf '%s\n' "$OUT" | diff -q - "$HUB/specs/backlog.md" >/dev/null 2>&1; then
    :
  else
    echo "backlog: STALE — specs/backlog.md does not match task dirs; rerun backlog.sh" >&2; RC=1
  fi
  if [ -n "$TAGWARN" ]; then
    N=$(printf '%s' "$TAGWARN" | grep -c .)
    echo "backlog: FAIL — $N deferred item(s) with a status outside [open]/[closed] (see above)" >&2; RC=1
  fi
  if [ -n "$WARN" ]; then
    N=$(printf '%s' "$WARN" | grep -c .)
    echo "backlog: FAIL — $N deferred item(s) without a self-contained first line (see above)" >&2; RC=1
  fi
  [ "$RC" = 0 ] && echo "backlog: OK — index current"
  exit "$RC"
else
  printf '%s\n' "$OUT" > "$HUB/specs/backlog.md"
  echo "backlog: rebuilt $HUB/specs/backlog.md"
fi
