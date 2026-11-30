#!/usr/bin/env bash
# docs-audit.sh — the mechanical half of /rig:docs-audit (core-design §14.7): the checks a
# session would otherwise hand-roll with varying fidelity. Judgment stays in the verb.
# Usage: docs-audit.sh <hub-root>
# Checks: registry line shape (budget-check --registry, every registry.md under specs/);
# hub tier word budgets (budget-check --hub); backlog derivation (backlog.sh --check);
# sink integrity — entry filename grammar (mechanics/hub.md §Entry sinks), duplicate
# entry filenames across hub/repo tiers; registry derivation — the hub roll-up's
# active-task counts against the per-repo registries, and each per-repo task entry's
# Status/Phase/Scope/Summary/Landed against its summary.md home, and each hub feature entry
# against its feature.md home (mechanics/registry.md); hub
# structure — the root AGENTS.md stamp against tools/structure-versions, and the layout
# drift a migration repairs (mechanics/hub-migration.md); settings-home completeness — each
# mani.yaml projection has its line in the repo tier's ## AI Workflow Settings
# (mechanics/config.md); content — text encoding, supersession lines, and pointer
# resolution (docs-scan.py, which states its own scope and limits).
# Exit 0 clean; 1 findings (listed); 2 cannot run.
set -u
HUB="${1:-}"
[ -n "$HUB" ] && [ -d "$HUB/specs" ] || { echo "docs-audit: not a hub root: ${HUB:-<missing>}" >&2; exit 2; }
D="$(cd "$(dirname "$0")" && pwd -P)"
FAIL=0
v() { echo "docs-audit: FAIL — $*"; FAIL=1; }

# 1. Registry line shape — every registry under specs/ (hub + per-repo).
while IFS= read -r reg; do
  "$D/budget-check.sh" --registry "$reg" >/dev/null 2>&1 \
    || v "registry shape: ${reg#"$HUB"/} (budget-check --registry)"
done < <(find "$HUB/specs" -name registry.md -not -path '*/tasks/*' 2>/dev/null)

# 2. Hub tier word budgets — the tier AGENTS.md files load on every session, so the cap is
# enforced here rather than left to whoever remembers the command. Output is surfaced, not
# swallowed: the breaching file and its count are the whole finding.
BUDG=$("$D/budget-check.sh" --hub "$HUB" 2>&1) \
  || v "hub tier budgets (budget-check --hub):
$BUDG"

# 3. Backlog derivation — the committed index matches the task dirs, and every deferred
# item is one the index can carry. The tool's own message is surfaced rather than swallowed:
# a status-vocabulary or self-containment FAIL is not staleness and rerunning does not fix it.
BKLG=$("$D/backlog.sh" "$HUB" --check 2>&1) \
  || v "backlog (backlog.sh --check):
$BKLG"

# 4. Sink integrity. Grammar is the canonical regex of mechanics/hub.md §Entry sinks.
GRAMMAR='^[0-9]{4}-[0-9]{2}-[0-9]{2}-([A-Z]{2,6}-([0-9]{4}|[0-9a-f]{12})|grill|brainstorm|debug|repair|bootstrap|manual)-[a-z0-9-]+\.md$'
SINKS=$(find "$HUB/specs/system" "$HUB/specs/repo-docs" \
          -type d \( -name decisions -o -name gotchas \) 2>/dev/null)
for s in $SINKS; do
  for f in "$s"/*.md; do
    [ -e "$f" ] || continue
    base=$(basename "$f")
    printf '%s\n' "$base" | grep -qE "$GRAMMAR" \
      || v "sink filename breaks grammar: ${f#"$HUB"/}"
  done
done
# Supersession lines are read in docs-scan.py (check 11), the one parser of their grammar:
# a name on one is doc text and never reaches a shell.

# 5. Duplicate entry filenames across tiers (never duplicate an entry across tiers).
DUP=$(for s in $SINKS; do for f in "$s"/[0-9]*.md; do [ -e "$f" ] && basename "$f"; done; done | sort | uniq -d)
[ -z "$DUP" ] || v "duplicate entry filename across tiers: $(echo "$DUP" | tr '\n' ' ')"

# 6. Roll-up counts. A registry field denormalizes from a home, so every one of them has a
# comparison that decides it. The ## Repos active-task count moves with every task entry
# added or removed (mechanics/registry.md §Shape and refresh); the registry guard asks at
# commit time when a staged registry's entries moved without it, and this check catches
# whatever drift reached the tree anyway.
HUBREG="$HUB/specs/registry.md"
if [ -f "$HUBREG" ]; then
  while IFS='|' read -r key n; do
    [ -n "$key" ] || continue
    src="$HUB/specs/repo-docs/$key/registry.md"
    [ -f "$src" ] || { v "roll-up names a repo with no registry: $key (specs/repo-docs/$key/registry.md)"; continue; }
    case "$n" in ''|*[!0-9]*) v "roll-up 'Active tasks' is not a count: $key ('$n')"; continue;; esac
    # The count is the ## Active tasks entries, `draft` included (mechanics/registry.md).
    cnt=$(awk '/^## /{a=($0=="## Active tasks")} a&&/^### /{c++} END{print c+0}' "$src")
    [ "$n" -eq "$cnt" ] \
      || v "roll-up count drift: $key says 'Active tasks: $n', specs/repo-docs/$key/registry.md has $cnt"
  done < <(awk '
    /^## /  { repos = ($0 == "## Repos"); next }
    !repos  { next }
    /^### / { key = $2; next }
    key != "" && /^- Active tasks:/ {
      n = $0; sub(/^- Active tasks:[[:space:]]*/, "", n); sub(/[^0-9].*$/, "", n)
      print key "|" n; key = "" }
  ' "$HUBREG")
fi

# 7. Per-repo task entries against their home — registry-drift.sh owns the comparison. Its
# stderr is kept: a registry it cannot read is a finding, not a pass.
DRIFT=$(while IFS= read -r reg; do
  "$D/registry-drift.sh" "$HUB" "${reg#"$HUB"/}" 2>&1
done < <(find "$HUB/specs" -name registry.md -not -path '*/tasks/*' 2>/dev/null))
if [ -n "$DRIFT" ]; then
  v "registry field drift (registry entry vs its summary.md home):"
  echo "$DRIFT"
fi

# 8. Hub structure. The stamp is read here because nothing else reads it: a hub behind
# tools/structure-versions otherwise never learns it has a migration to run. The layout checks
# are what the migration steps repair — .gitignore and mani.yaml the 11.0 -> 12.0 step,
# .restatement-ignore the 12.0 -> 13.0 one; each holds for every later version too.
MIG="run mechanics/hub-migration.md"
CUR=$(sed -n 's/^HUB_STRUCTURE_VERSION=//p' "$D/structure-versions")
# Markup optional on either side of the colon (bold, code): mechanics/hub.md locates a hub
# by the bare phrase. A sentence-final period is not part of the version.
STAMP=$(sed -n 's/.*Hub structure version[*`]*:[*`]*[[:space:]]*\([0-9][0-9]*\(\.[0-9][0-9]*\)*\).*/\1/p' "$HUB/AGENTS.md" 2>/dev/null | head -1)
# A bare major (`12`) means `12.0`; unnormalized it sorts below 12.0 and could never clear.
case "$STAMP" in ''|*.*) ;; *) STAMP="$STAMP.0" ;; esac
LOW=$(printf '%s\n%s\n' "$STAMP" "$CUR" | sort -V | head -1)
if [ -z "$STAMP" ]; then v "hub structure: AGENTS.md carries no Hub structure version stamp"
elif [ "$STAMP" = "$CUR" ]; then :
elif [ "$LOW" = "$STAMP" ]; then v "hub structure: stamp $STAMP, current $CUR — $MIG"
# Ahead: this machine's corpus checkout is older than the hub. Migrating would lower the stamp.
else v "hub structure: stamp $STAMP is ahead of this corpus ($CUR) — pull the corpus checkout at $(cd "$D/../../.." && pwd -P), never re-stamp"; fi
[ -f "$HUB/.gitignore" ] && grep -qx '# mani #' "$HUB/.gitignore" \
  && v "hub structure: .gitignore carries a mani-written '# mani #' block — $MIG"
[ -f "$HUB/mani.yaml" ] && ! grep -qE '^sync_gitignore:[[:space:]]*false[[:space:]]*(#.*)?$' "$HUB/mani.yaml" \
  && v "hub structure: mani.yaml lacks top-level 'sync_gitignore: false' — $MIG"
[ -f "$HUB/.restatement-ignore" ] \
  || v "hub structure: no top-level .restatement-ignore — mechanics/hub-migration.md §12.0 → 13.0 step 1"

# 9. Hub registry feature entries against their home. Slug, Name, Status, Scope and Summary
# denormalize from feature.md frontmatter and the Roadmap count from its step bullets
# (mechanics/features.md); Repos, Tracker, PRs, Owner and Updated carry presentation markup
# and are not compared. Both directions: an entry with no home, a feature with no entry.
FEATS=(); EMPTYF=""
for f in "$HUB"/specs/features/*/feature.md; do
  [ -f "$f" ] || continue
  # awk never opens a rule on an empty file, so an empty home is named here, once.
  if [ -s "$f" ]; then FEATS+=("$f")
  else v "feature home is empty: ${f#"$HUB"/}"; EMPTYF="$EMPTYF $(basename "$(dirname "$f")")"; fi
done
if [ -f "$HUBREG" ]; then
  FDRIFT=$(awk -v reg="$HUBREG" -v hub="$HUB/" -v empty="$EMPTYF" '
    BEGIN { n = split(empty, e, " "); for (i = 1; i <= n; i++) if (match(e[i], /^FEAT-[0-9a-f]+/)) emptyid[substr(e[i], 1, RLENGTH)] = 1 }
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    # A home value may be YAML-quoted; the registry carries the scalar it denotes.
    function unq(s,   q) {
      q = substr(s, 1, 1)
      if (length(s) >= 2 && (q == "\"" || q == "\047") && substr(s, length(s)) == q) {
        s = substr(s, 2, length(s) - 2)
        if (q == "\047") gsub(/\047\047/, "\047", s)
        else {
          gsub(/\\\\/, "\001", s); gsub(/\\"/, "\"", s)
          # Spliced, not gsub: awks disagree on a backslash in a replacement string.
          while ((q = index(s, "\001")) > 0) s = substr(s, 1, q - 1) "\\" substr(s, q + 1)
        }
      }
      return s
    }
    function rel(p) { return substr(p, length(hub) + 1) }
    function cmpf(field, key, got,   f) {
      f = fileof[id]
      if (!((f, key) in h)) { print "specs/registry.md: " id " — home has no " key ": field"; return }
      if (trim(got) != h[f, key])
        print "specs/registry.md: " id " " field " differs from its home — registry \"" trim(got) "\" vs feature.md \"" h[f, key] "\""
    }
    function flush(   f, want) {
      if (id == "") return
      if (!(id in fileof)) {
        if (!(id in emptyid)) print "specs/registry.md: " id " — no home at specs/features/" id "-*/feature.md"
        id = ""; return }
      f = fileof[id]; seen[id] = 1
      cmpf("slug", "Slug", slug); cmpf("Name", "Name", name); cmpf("Status", "Status", st)
      cmpf("Scope", "Scope", scope); cmpf("Summary", "Summary", summ)
      want = (done[f] + 0) "/" (tot[f] + 0)
      if (road == "") print "specs/registry.md: " id " — entry carries no Roadmap <done>/<total> count"
      else if (road != want)
        print "specs/registry.md: " id " Roadmap count differs from its home — registry " road " vs feature.md " want
      id = ""
    }
    { sub(/\r$/, "") }
    FILENAME != reg {
      if (FNR == 1) { files[++nf] = FILENAME; fm = 0; inroad = 0; step = 0 }
      if ($0 == "---" && fm < 2) { fm++; next }
      if (fm == 1) {
        if (match($0, /^[A-Za-z]+:/)) {
          key = substr($0, 1, RLENGTH - 1); val = unq(trim(substr($0, RLENGTH + 1)))
          h[FILENAME, key] = val
          if (key == "ID") { idof[FILENAME] = val; fileof[val] = FILENAME }
        }
        next
      }
      if (/^## /) { inroad = ($0 == "## Roadmap"); step = 0; next }
      if (inroad && /^### /) { tot[FILENAME]++; step = 1; next }
      if (inroad && step && /^- / && match($0, /Status: `[a-z-]+`/)) {
        if (substr($0, RSTART, RLENGTH) == "Status: `done`") done[FILENAME]++
        step = 0
      }
      next
    }
    /^## /  { flush(); feat = ($0 == "## Features"); next }
    !feat   { next }
    /^### / {
      flush(); slug = ""; name = ""; st = ""; scope = ""; summ = ""; road = ""
      if (!match($0, /\(FEAT-[0-9a-f]+\)/)) { print "specs/registry.md:" FNR " — feature entry heading carries no (FEAT-ID)"; next }
      id = substr($0, RSTART + 1, RLENGTH - 2)
      name = substr($0, RSTART + RLENGTH)
      slug = substr($0, 5, RSTART - 5); slug = trim(slug)
      if (match(name, /`[a-z]+`[ \t]*$/)) { st = substr(name, RSTART + 1); sub(/`[ \t]*$/, "", st) }
      sub(/[ \t]*·[ \t]*`[a-z]+`[ \t]*$/, "", name)
      if (index(name, " — ") == 1) name = substr(name, length(" — ") + 1)
      next
    }
    id == "" { next }
    /^- Scope: / {
      scope = $0; sub(/^- Scope: /, "", scope)
      p = index(scope, " · Summary: ")
      if (p) { summ = substr(scope, p + length(" · Summary: ")); scope = substr(scope, 1, p - 1) }
    }
    /^- Summary: / { summ = $0; sub(/^- Summary: /, "", summ) }
    match($0, /Roadmap [0-9]+\/[0-9]+ done/) { road = substr($0, RSTART + 8, RLENGTH - 13) }
    END {
      flush()
      for (i = 1; i <= nf; i++) {
        f = files[i]
        if (!(f in idof)) print rel(f) " — no ID: field in fenced frontmatter"
        else if (!(idof[f] in seen)) print rel(f) " — " idof[f] " has no ## Features entry in specs/registry.md"
      }
    }
  ' ${FEATS[@]+"${FEATS[@]}"} "$HUBREG")
  if [ -n "$FDRIFT" ]; then
    v "feature entry drift (hub registry entry vs its feature.md home):"
    echo "$FDRIFT"
  fi
fi

# 10. Settings-home completeness. `## AI Workflow Settings` in a repo tier's AGENTS.md is the
# home; mani.yaml carries projections of it (mechanics/config.md). A projection whose home has
# no line was written where tooling reads and never where the setting lives. Presence only:
# the values are not compared. Line forms are the ones close-check.sh reads.
if [ -f "$HUB/mani.yaml" ]; then
  while IFS='|' read -r key fields; do
    [ -n "$key" ] || continue
    if [ "$key" = '!' ]; then
      v "settings home: mani.yaml — $fields (this check reads two-space block keys only)"; continue
    fi
    home="$HUB/specs/repo-docs/$key/AGENTS.md"
    if ! grep -q '^## AI Workflow Settings[[:space:]]*$' "$home" 2>/dev/null; then
      v "settings home: $key — specs/repo-docs/$key/AGENTS.md has no ## AI Workflow Settings block"
      continue
    fi
    for field in $fields; do
      case "$field" in
        branch)        label='Default branch' ;;
        ISSUE_TRACKER) label='Issue tracker' ;;
        BUILD_CMD)     label='Build command' ;;
        TEST_CMD)      label='Test command' ;;
        LINT_CMD)      label='Lint command' ;;
      esac
      awk -v want="$label" '
        { sub(/\r$/, "") }
        /^## /  { blk = ($0 ~ /^## AI Workflow Settings[ \t]*$/); next }
        !blk    { next }
        /^[ \t]*-[ \t]*(\*\*)?[A-Za-z][A-Za-z \/]*[A-Za-z](\*\*)?:/ {
          l = $0; sub(/^[ \t]*-[ \t]*(\*\*)?/, "", l); sub(/(\*\*)?:.*$/, "", l)
          if (l == want) found = 1
          # One line may carry the three gate commands together.
          if (l ~ /^Build \/ Test \/ Lint( commands?)?$/ && want ~ /^(Build|Test|Lint) command$/) found = 1
        }
        END { exit !found }
      ' "$home" \
        || v "settings home: $key — mani.yaml carries $field, but ## AI Workflow Settings in specs/repo-docs/$key/AGENTS.md has no '$label' line"
    done
  # LC_ALL=C: in a UTF-8 locale macOS awk does not match the BOM's octal bytes in a regex literal.
  done < <(LC_ALL=C awk '
    { sub(/\r$/, "") }
    NR == 1 { sub(/^\357\273\277/, "") }
    function flush() { if (key != "") print key "|" out; key = "" }
    # What follows a key on its line, less a comment: "" for a block, else the inline value.
    function val(line, keyre,   v) {
      v = line; sub(keyre, "", v); sub(/^[ \t]+/, "", v)
      if (v ~ /^#/) return ""
      sub(/[ \t]+#.*$/, "", v); sub(/[ \t]+$/, "", v); return v }
    # A layout this reader cannot follow is named, never skipped: zero projects is a clean run.
    function bad(why) { print "!|" why }
    /^[ \t]*(#.*)?$/ { next }
    /^[^ \t]/ {
      proj = ($0 ~ /^["\047]?projects["\047]?:/)
      if (proj) { pv = val($0, "^[\"\047]?projects[\"\047]?:"); if (pv != "" && pv !~ /^\{[ \t]*\}$/) bad("projects: is an inline map") }
      next }
    !proj      { next }
    /^  ["\047]?[A-Za-z0-9_.-]+["\047]?:[ \t]*(#.*)?$/ {
      flush(); inl = 0
      key = $0; gsub(/^  ["\047]?|["\047]?:.*$/, "", key); out = ""; env = 0; next }
    /^  [^ \t]/ { flush(); inl = 1; l = $0; sub(/^  /, "", l); bad("project line is not a plain key: " l); next }
    key == ""  { if (!inl && !warned++) bad("projects are not indented by two spaces"); next }
    /^    ["\047]?[A-Za-z_]+["\047]?:/ {
      f = $0; gsub(/^    ["\047]?|["\047]?:.*$/, "", f); env = 0
      if (f == "branch") out = out " branch"
      if (f == "env") {
        ev = val($0, "^    [\"\047]?env[\"\047]?:")
        if (ev == "") env = 1
        else if (ev !~ /^\{[ \t]*\}$/) bad(key ": env is an inline map")
      }
      next }
    env && /^     +["\047]?(ISSUE_TRACKER|BUILD_CMD|TEST_CMD|LINT_CMD)["\047]?:/ {
      f = $0; gsub(/^ +["\047]?|["\047]?:.*$/, "", f); out = out " " f }
    END { flush() }
  ' "$HUB/mani.yaml")
fi

# 11. Content. The passes that read what the docs say live in docs-scan.py, which states
# their scope and limits. A scan that cannot run is a finding, never a skip.
SCAN=$(python3 "$D/docs-scan.py" "$HUB" "$GRAMMAR" 2>&1); SRC=$?
if [ $SRC -eq 1 ]; then
  v "content (docs-scan.py):"
  echo "$SCAN"
elif [ $SRC -ne 0 ]; then
  v "content scan could not run (docs-scan.py, exit $SRC): $SCAN"
fi

if [ $FAIL -eq 0 ]; then echo "docs-audit: OK (mechanical checks)"; else exit 1; fi
