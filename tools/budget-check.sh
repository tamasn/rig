#!/usr/bin/env bash
# budget-check.sh — corpus word caps and registry line shape.
# Usage: budget-check.sh --corpus <rig-root | repo-root> | --memory <memory-dir>
#                        | --hub <hub-root> | --registry <registry.md>
# Exit 0 pass; 1 violations; 2 cannot run.
set -u
MODE="${1:-}"; TARGET="${2:-}"
[ -n "$MODE" ] && [ -n "$TARGET" ] || { echo "budget-check: usage: --corpus <root> | --memory <dir> | --hub <hub-root> | --registry <file>" >&2; exit 2; }
FAIL=0
v() { echo "budget-check: FAIL — $*"; FAIL=1; }
case "$MODE" in
--corpus)
  # The rig root itself, or a repo that holds it at plugins/rig.
  if [ -d "$TARGET/core" ]; then U="$TARGET"; else U="$TARGET/plugins/rig"; fi
  [ -d "$U/core" ] || { echo "budget-check: $TARGET is neither a rig root nor a repo holding one (no core/ or plugins/rig/core)" >&2; exit 2; }
  check() { local f="$1" cap="$2" w; [ -f "$f" ] || { v "missing corpus file: $f"; return; }
    w=$(wc -w < "$f" | tr -d " "); [ "$w" -le "$cap" ] || v "$f is $w words (cap $cap)"; }
  # review.md 900 -> 950 (2026-10-06): §Scope by artifact gained the check for hub pointers
  # the leak gate does not block, the backstop its header names. It is operative
  # content and review.md is where the reviewer meets it; the trim candidates (Step 1's
  # empty-range incident, Step 2's measured pass cost) are the evidence behind the rules
  # beside them.
  # review.md 950 -> 1040 (2026-10-14): §Step 1 and §Step 2 gained the rule that a wrong list
  # or `because` is deleted rather than repaired, and the fix-scoped pass gained the
  # range-check.sh --claims listing. The user chose a trim plus a smaller raise: Step 2's
  # measured pass-cost figure was cut, the rule it supported kept.
  # review.md 1040 -> 1078 (2026-10-15): §Step 2 gained the range-check.sh --claims --at run on
  # a fix to a finding against a list or a `because`, before the fix-scoped pass; the file was
  # at 1040.
  # review.md 1078 -> 1088 (2026-11-28): §Step 2's deletion rule now triggers on any structural
  # finding whose recommended fix range-check.sh --claims would flag, and the flagged fix is offered
  # only as the alternative; the file was at 1078.
  # review.md 1088 -> 1159 (2026-11-29): §Step 1 gained the base-pass-check.sh run on every range
  # and §Step 2 its flagged case as a mechanical finding; the file was at its cap. The user chose
  # the raise over a trim.
  # review.md 1159 -> 1207 (2026-12-02): §Step 2's deletion rule now runs range-check.sh
  # --claims --draft before the recommendation is written, and a deletion recommendation answers
  # the check's removed-lines report; the file was at its cap. The user chose the raise over a trim.
  # review.md 1207 -> 1210 (2026-12-03): review of that change added that the deletion or
  # replacement a check turns the recommendation into is drafted in turn.
  check "$U/core/loop.md" 1800;  check "$U/core/review.md" 1210
  check "$U/core/git.md" 1200;   check "$U/core/delegation.md" 600
  check "$U/core/knowledge.md" 700
  check "$U/mechanics/ids.md" 700;      check "$U/mechanics/features.md" 900
  check "$U/mechanics/hub.md" 930;      check "$U/mechanics/external-docs.md" 800
  check "$U/mechanics/hub-migration.md" 400
  # hub.md 900 -> 915 (2026-10-12): §Worktrees gained the full-clone exception for a clone
  # tools/clone-worktree-guard.sh refuses, and the file was already at 900. The user chose the
  # raise over trimming other sections.
  # hub.md 915 -> 930 (2026-10-14): §Hub layout gained the top-level .restatement-ignore, and
  # the file was at 911. The user chose the raise over trimming other sections.
  # registry.md 400 -> 440 (2026-09-02): the roll-up and field-vs-home checks landed in
  # docs-audit.sh, and the rules they enforce plus the pointer to them do not fit at 400.
  # The 27KB/147KB evidence in §Shape and refresh was the trim candidate and was kept:
  # it is the rationale for the rule it sits beside, and no decisions/ or gotchas/ entry
  # records the incident, so relocating it would have meant inventing one.
  # config.md 450 -> 490 (2026-09-09): §Hook homes described one home for the verify gate;
  # the gate now supports two (the per-clone settings.local.json, and a committed
  # settings.json for a repo that ships its own gate), and the choice plus its trade-off is
  # operative content with nowhere else to live — config.md is the authority for hook homes.
  # Trimmed in place rather than paid for elsewhere: the §How to read evidence about absent
  # blocks was the trim candidate and was kept, being the rationale for the rule beside it.
  # config.md 506 -> 534 (2026-11-30): §The settings gained the Leak-gate hub word row; the file
  # was at its cap, and config.md is the settings registry — the row has nowhere else to live.
  # config.md 490 -> 506 (2026-11-29): §The settings gained the Test paths row; the file was at
  # 488. The user chose the raise over a trim.
  check "$U/mechanics/registry.md" 440; check "$U/mechanics/config.md" 534
  # the former always-loaded file 600 -> 650 (2026-10-06): §Collaboration gained the boundary that style
  # rules govern form, never whether required content is shown, and the recap definition. It
  # is operative and has to live in the always-loaded tier, where every style rule is met.
  # always-on.md 450 (2026-10-19): the always-loaded tier splits. rig's SessionStart hook injects
  # always-on.md (git, delegation, scope, and the style-versus-content boundary above), and the
  # user's own preferences stay native memory, capped by --memory.
  # 2026-10-29: §Delegation's measured recursion figure left the file (spawn-depth-guard.sh's
  # header carries it), paying for §Collaboration's rule that the user has not read what the
  # agent read.
  check "$U/always-on.md" 450
  # Cap binds the thin loop verbs only — carried utility skills are standalone content.
  for verb in work task task-draft task-done task-abandon from-feature-step \
              feature-kickoff feature-status hub-bootstrap hub-attach-repo hub-sync \
              docs-audit docs-repair docs-bootstrap project-bootstrap externalize internalize; do
    f="$U/skills/$verb/SKILL.md"; [ -f "$f" ] || { v "missing verb: $verb"; continue; }
    w=$(wc -w < "$f" | tr -d " "); [ "$w" -le 400 ] || v "$f is $w words (verb cap 400)"
  done
  ;;
--memory)
  # Native memory kept beside rig: <dir>/CLAUDE.md loads in every session in every project, so it
  # is capped like the always-on tier it sits beside.
  [ -d "$TARGET" ] || { echo "budget-check: no such directory: $TARGET" >&2; exit 2; }
  M="$TARGET/CLAUDE.md"
  if [ -f "$M" ]; then
    w=$(wc -w < "$M" | tr -d " "); [ "$w" -le 300 ] || v "$M is $w words (memory cap 300)"
  else v "missing memory file: $M"; fi
  # rules/ deploys as ~/.claude/rules. A path-scoped rule loads in FULL the moment
  # Claude reads a file its `paths:` frontmatter matches, so the cap is tighter than a verb's:
  # the reason a rule leaves CLAUDE.md is to stop being weight, and an uncapped rule
  # file just moves the weight rather than removing it. Glob, not a list — rules are added
  # ad hoc and a new one must not arrive uncapped.
  RULES="$TARGET/rules"
  [ -d "$RULES" ] || v "missing rules/ in $TARGET (deployed as ~/.claude/rules)"
  # A rule file with no `paths:` key is loaded unconditionally and applies to all files, so an
  # unscoped rule is always-loaded context in every session in every project — the weight the
  # directory exists to remove. The cap measures size and cannot see scoping: a 300-word
  # unscoped rule passes on words alone.
  for f in "$RULES"/*.md; do
    [ -e "$f" ] || break
    w=$(wc -w < "$f" | tr -d " "); [ "$w" -le 300 ] || v "$f is $w words (rule cap 300)"
    awk 'NR==1 && $0 != "---" { exit }
         NR>1  && $0 == "---" { exit }
         /^paths:/            { ok = 1; exit }
         END                  { exit ok ? 0 : 1 }' "$f" \
      || v "$f has no paths: frontmatter (an unscoped rule loads in every session)"
  done
  ;;
--hub)
  # The hub root AGENTS.md loads on every session the way the corpus does, the guides below it
  # whenever work enters their directory, and the hub root says "Keep this file short" — a
  # guideline with no control until this mode existed. Glob,
  # not a list: tier guides arrive per directory (/rig:hub-bootstrap, /rig:hub-attach-repo) and a new
  # one must not arrive uncapped. Two caps, keyed on path. A hub-level guide (the root file,
  # specs/AGENTS.md, specs/<area>/AGENTS.md, including specs/repo-docs/AGENTS.md) caps at
  # 900, looser than a verb's 400, because a tier guide carries its directory's own facts
  # rather than a procedure.
  # Repo guides 900 -> 1800 (2026-10-01): specs/repo-docs/<key>/ — a repo's guide and its
  # subfolder guides — had shared the 900, set when the largest file in the hub measured was
  # a repo-docs subfolder guide at 889. A repo guide carries that repo's stack, build and
  # standards facts, what an agent needs as soon as work enters the repo. On another hub, 50
  # of its 282 repo-docs guides were over 900 (median 384); 23 were over 1800, up to 2970 —
  # those are the trim candidates. 1800 is also loop.md's cap: no repo guide outweighs the
  # loop preload itself.
  # The walk is the root file plus specs/ — an allow-list, not the whole tree minus repos/.
  # Anything else under a hub root is foreign content this cap has no business measuring:
  # repos/ holds separate repos (capped by --corpus), and .claude/worktrees/<name>/ holds
  # entire hub trees belonging to other sessions, which a blanket find reports as violations
  # of the tree being checked. specs/epics/<FEAT-ID>/ is pruned as gitignored ephemera, but
  # specs/epics/AGENTS.md is itself a committed tier guide and stays in scope.
  [ -d "$TARGET/specs" ] || { echo "budget-check: $TARGET is not a hub root (no specs/)" >&2; exit 2; }
  [ -f "$TARGET/AGENTS.md" ] || v "missing hub root AGENTS.md: $TARGET/AGENTS.md"
  HUB_FOUND=0
  # Walked from inside $TARGET so the prune pattern is a literal: -path takes a glob, and a
  # hub path containing [ ] ? or * would otherwise be read as a character class and match
  # nothing, silently measuring the ephemera. Paths stay hub-relative in findings, which is
  # also how docs-audit reports them.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    HUB_FOUND=$((HUB_FOUND+1))
    w=$(wc -w < "$TARGET/$f" | tr -d " ")
    case "$f" in
      specs/repo-docs/*/*) cap=1800; kind="repo guide cap" ;;
      *)                   cap=900;  kind="hub tier cap" ;;
    esac
    [ "$w" -le "$cap" ] || v "$f is $w words ($kind $cap)"
  done < <(
    [ -f "$TARGET/AGENTS.md" ] && printf '%s\n' "AGENTS.md"
    cd "$TARGET" && find specs -path 'specs/epics/*' -type d -prune \
      -o -name AGENTS.md -type f -print
  )
  [ "$HUB_FOUND" -gt 0 ] || v "no hub tier AGENTS.md found under $TARGET"
  ;;
--registry)
  [ -f "$TARGET" ] || { echo "budget-check: no such file: $TARGET" >&2; exit 2; }
  # The grammar is per *logical bullet* ("every bullet is one line"), so continuation lines
  # are folded into their bullet before measuring — a wrapped 1,159-char narrative bullet is
  # the shape this control exists to catch, and it is legal markdown across short lines.
  LONG=$(awk '
    function emit(   n) { n = length(buf)
      if (buf != "" && n > 500) printf "%s:%d (%d chars, logical bullet)\n", FILENAME, bufline, n
      buf = "" }
    function plain(   n) { n = length($0)
      if (n > 500) printf "%s:%d (%d chars)\n", FILENAME, NR, n }
    /^- /            { emit(); buf = $0; bufline = NR; next }
    /^#/             { emit(); plain(); next }
    /^<!--/          { emit(); plain(); next }
    /^[[:space:]]*$/ { emit(); next }
    { if (buf != "") buf = buf " " $0; else plain() }
    END { emit() }
  ' "$TARGET")
  [ -z "$LONG" ] || { v "registry bullets over 500 chars (narrative belongs in the home doc):"; echo "$LONG"; }
  ;;
*) echo "budget-check: unknown mode $MODE" >&2; exit 2;;
esac
[ $FAIL -eq 0 ] && echo "budget-check: OK ($MODE $TARGET)" || exit 1
