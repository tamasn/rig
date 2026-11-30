#!/usr/bin/env bash
# registry-drift.sh — per-repo registry task entries against their summary.md home
# (mechanics/registry.md). The one home of the comparison: docs-audit.sh check 7 runs it over
# the working tree, the registry guard over a snapshot of the staged index.
# Usage: registry-drift.sh [--heading] <root> <registry-relpath>...
# --heading: only the heading's findings — no (TASK-ID), no home, no `<status>` · <phase> tail,
# Status or Phase differing from the home. Scope, Summary and Landed are skipped.
# Each registry is read at <root>/<rel>; an entry's home is <root>/<dirname rel>/tasks/<ID>/summary.md.
# Findings are printed one per line, prefixed with <rel>.
# Exit 0 clean; 1 findings; 2 cannot run.
set -u
HEADONLY=0
[ "${1:-}" = "--heading" ] && { HEADONLY=1; shift; }
ROOT="${1:-}"
[ -n "$ROOT" ] && [ -d "$ROOT" ] || { echo "registry-drift: not a directory: ${ROOT:-<missing>}" >&2; exit 2; }
shift
[ $# -gt 0 ] || { echo "registry-drift: no registry named" >&2; exit 2; }
OUT=""
for rel in "$@"; do
  reg="$ROOT/$rel"
  [ -f "$reg" ] || { echo "registry-drift: no registry at $reg" >&2; exit 2; }
  # Status/Phase/Scope/Summary are copied verbatim from summary.md; `Landed: pending` only
  # mirrors a home whose own Landed is set.
  # Paths reach awk through ENVIRON: a -v assignment processes escapes, so d\x would read as dx.
  F=$(RD_DIR="$(dirname "$reg")" RD_REL="$rel" RD_HEADONLY="$HEADONLY" awk '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    # Re-opened per key: a break leaves the read mid-file, and close() rewinds it.
    function home(path, key,   line, n, val) {
      val = MISSING; n = 0
      while ((getline line < path) > 0) {
        sub(/\r$/, "", line)
        if (n == 0) sub("^\357\273\277", "", line)   # a leading UTF-8 BOM
        if (line == "---") { n++; if (n == 2) break; else continue }
        if (n == 1 && line ~ "^" key ":") { val = line; sub("^" key ":[ \t]*", "", val); break }
      }
      close(path)
      return val
    }
    function cmpf(field, got, want) {
      if (want == MISSING) { print rel ": " id " — home has no " field ": field"; return }
      if (trim(got) != trim(want))
        print rel ": " id " " field " differs from its home — registry \"" trim(got) "\" vs summary.md \"" trim(want) "\""
    }
    BEGIN { MISSING = "\001no-such-field"
            dir = ENVIRON["RD_DIR"]; rel = ENVIRON["RD_REL"]; headonly = ENVIRON["RD_HEADONLY"] + 0 }
    # A CRLF registry otherwise never matches a heading, and every entry passes unread.
    { sub(/\r$/, "") }
    /^## /  { act = ($0 == "## Active tasks"); next }
    !act    { next }
    /^### / {
      id = ""; sum = ""
      # The ID is the parenthesised token after the slug, resolved by its directory — never by
      # the ID generator format, which legacy and digit-prefix IDs do not match.
      if (match($0, /^### [^ ]+ \([^() \t]+\)/)) {
        id = substr($0, RSTART, RLENGTH); sub(/^### [^ ]+ \(/, "", id); sub(/\)$/, "", id) }
      if (id == "") { print rel ":" NR " — task entry heading carries no (TASK-ID)"; next }
      sum = dir "/tasks/" id "/summary.md"
      if ((getline probe < sum) < 0) {
        close(sum); print rel ": " id " — no home at tasks/" id "/summary.md"; sum = ""; next }
      close(sum)
      # Status and phase are the anchored tail: a backticked word in the brief is not the status.
      if (match($0, /`[a-z]+` · [a-z]+[ \t]*$/)) {
        t = substr($0, RSTART, RLENGTH)
        st = t; sub(/^`/, "", st); sub(/`.*$/, "", st)
        ph = t; sub(/^`[a-z]+` · /, "", ph)
        cmpf("Status", st, home(sum, "Status"))
        cmpf("Phase",  ph, home(sum, "Phase"))
      } else print rel ":" NR " — " id " heading carries no `<status>` · <phase> tail"
      next
    }
    headonly { next }
    sum != "" && /^- Scope: / {
      line = $0; sub(/^- Scope: /, "", line)
      p = index(line, " · Summary: ")
      if (p == 0) { print rel ":" NR " — Scope bullet has no Summary field"; next }
      cmpf("Scope",   substr(line, 1, p - 1),                              home(sum, "Scope"))
      cmpf("Summary", substr(line, p + length(" · Summary: ")),     home(sum, "Summary"))
      next
    }
    sum != "" && /^- Tracker: / {
      p = index($0, "· Landed: ")
      if (p == 0) { print rel ":" NR " — Tracker bullet has no Landed field"; next }
      if (trim(substr($0, p + length("· Landed: "))) == "pending") {
        hl = home(sum, "Landed")
        if (hl == MISSING || trim(hl) == "")
          print rel ": " id " Landed: pending but tasks/" id "/summary.md leaves Landed: empty"
      }
      next
    }
  ' "$reg") || { echo "registry-drift: awk failed on $reg" >&2; exit 2; }
  [ -z "$F" ] || OUT="${OUT:+$OUT
}$F"
done
[ -z "$OUT" ] && exit 0
echo "$OUT"
exit 1
