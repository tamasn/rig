#!/usr/bin/env bash
# range-check.sh — validate a review range before any reviewer is spawned.
# Usage: range-check.sh [-C <repo-dir>] [--claims [--at <path>:<line>]...] <range> | --draft
# Exit 0: OK, with the counts of what it checked.
# Exit 1: EMPTY RANGE — refuse to review (a silent empty range disables review); with --draft,
#   EMPTY DRAFT — no tracked change against HEAD.
# Exit 2: cannot run — distinct from a real empty result.
# Exit 3: --at found a new claim at a cited line.
#
# --claims (core/review.md §Step 2, the fix-scoped pass): after validating, list as
# `path:line: text` every line the range adds that is prose and carries a claim marker.
#   Prose: any added line of a *.md, *.markdown, *.txt, *.rst or *.adoc file; in any other
#     file, an added line whose first non-blank characters are #, //, /*, *, -- or ;.
#   Claim marker: a match for one of the patterns in the awk program below, MARKERS included.
# The listing is a heuristic for the reviewer: it neither proves a listed line wrong nor an
# unlisted one right. Limit: a path git C-quotes is printed with its escapes, and --at reads it
# in that form.
#
# --at <path>:<line> (core/review.md §Step 2, a fix to a finding against a claim; repeatable):
# the line a finding cited, numbered in the range's base. A hunk touches it when its old side
# covers the line, or, adding lines only, is placed right after it or one line later. In each
# touching hunk, two things are a new claim. One is a marker or list form that occurs more often
# on the added prose side than on the removed one. The other is a narrowed list: the removed
# prose, joined across its lines, holds a list form; an item of it is missing from the added
# prose; and an added clause that opens with the list's words before its first item holds fewer
# items, each made of the list's own item words, one item alone included. Either way the added
# lines carrying it are printed under a count line and the exit is 3. A cited line no hunk
# touches is named on stderr. A cited path not in the range's diff is named there too, and the
# exit is 2 unless a new claim makes it 3. It does not see a claim reworded with the marker it
# already had, a two-item list with no comma, a bulleted list, a narrowed list whose opening
# words change or that has none outside parentheses, an item swapped for another, nor a wrapped
# list the hunk only partly replaces.
# A cited line a touching hunk removes is printed with its old text under a second count line,
# removed at cited lines, when a word of it is missing from the hunk's added lines; a line with
# no ASCII letter or digit is not. The report does not change the exit. It does not see a removed
# word that the hunk's added lines still hold.
#
# --draft (core/review.md §Step 2, a fix checked before it is recommended): in place of <range>,
# check the working tree, staged and unstaged, against HEAD; --at lines are numbered in HEAD.
# Limit: an untracked file is not in the diff.
set -u
MARKERS="every each all only both none never always neither whole entire complete completely"
MARKERS="$MARKERS exhaustive solely nothing beyond because since therefore hence thus|due to|so that|no other|the one"
DIR="."; CLAIMS=0; RANGE=""; ANCHORS=""; DRAFT=0
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || { echo "range-check: -C needs a directory" >&2; exit 2; }
        DIR="$2"; shift 2 ;;
    --claims) CLAIMS=1; shift ;;
    --draft) DRAFT=1; shift ;;
    --at) A="${2:-}"; L="${A##*:}"
          case "$A" in *?:*) ;; *) L="" ;; esac
          case "$L" in ""|0*|*[!0-9]*) echo "range-check: --at needs <path>:<line>: $A" >&2; exit 2 ;; esac
          ANCHORS="$ANCHORS$A
"; shift 2 ;;
    -*) echo "range-check: unknown option: $1" >&2; exit 2 ;;
    *) [ -z "$RANGE" ] || { echo "range-check: more than one range given" >&2; exit 2; }
       RANGE="$1"; shift ;;
  esac
done
if [ "$DRAFT" -eq 1 ]; then
  [ -z "$RANGE" ] || { echo "range-check: --draft takes no range: $RANGE" >&2; exit 2; }
  RANGE="HEAD"
fi
[ -n "$RANGE" ] || { echo "range-check: no range given" >&2; exit 2; }
[ -z "$ANCHORS" ] || [ "$CLAIMS" -eq 1 ] || { echo "range-check: --at needs --claims" >&2; exit 2; }
git -C "$DIR" rev-parse --git-dir >/dev/null 2>&1 || { echo "range-check: not a git repo: $DIR" >&2; exit 2; }
if [ "$DRAFT" -eq 1 ]; then
  git -C "$DIR" rev-parse -q --verify HEAD >/dev/null 2>&1 || { echo "range-check: --draft needs a HEAD commit" >&2; exit 2; }
  if ! NAMES=$(git -C "$DIR" diff --name-only HEAD 2>/dev/null); then
    echo "range-check: git diff failed on the working tree" >&2; exit 2
  fi
  FILES=$(printf '%s\n' "$NAMES" | grep -c . || true)
  [ "$FILES" -gt 0 ] || { echo "range-check: EMPTY DRAFT: no tracked change against HEAD — nothing to check" >&2; exit 1; }
  echo "range-check: OK — $FILES files changed in the working tree against HEAD"
else
  if ! COMMITS=$(git -C "$DIR" rev-list --count $RANGE 2>/dev/null); then
    echo "range-check: range does not resolve: $RANGE" >&2; exit 2
  fi
  if ! NAMES=$(git -C "$DIR" diff --name-only $RANGE 2>/dev/null); then
    echo "range-check: git diff failed on $RANGE" >&2; exit 2
  fi
  FILES=$(printf '%s\n' "$NAMES" | grep -c . || true)
  if [ "$COMMITS" -eq 0 ] && [ "$FILES" -eq 0 ]; then
    case "$RANGE" in
      *...*) echo "range-check: EMPTY RANGE: $RANGE — three-dot against the base is empty once direct-policy work is on it; use two-dot from StartSha" >&2 ;;
      *)     echo "range-check: EMPTY RANGE: $RANGE — nothing to review; verify StartSha and the landing tree" >&2 ;;
    esac
    exit 1
  fi
  echo "range-check: OK — $COMMITS commits, $FILES files changed in $RANGE"
fi
[ "$CLAIMS" -eq 1 ] || exit 0

if ! PATCH=$(git -c core.quotePath=false -C "$DIR" diff -U0 -M --no-color --no-ext-diff \
    --no-textconv --no-relative --inter-hunk-context=0 --src-prefix=a/ --dst-prefix=b/ \
    $RANGE 2>/dev/null); then
  echo "range-check: git diff failed on $RANGE" >&2; exit 2
fi
printf '%s\n' "$PATCH" | ANCHORS="$ANCHORS" awk -v markers="$MARKERS" '
BEGIN {
  # Single words are space-separated; phrases follow the first "|", separated by "|".
  split(markers, parts, "|")
  nw = split(parts[1], words, " ")
  for (i = 1; i <= nw; i++) m[++nm] = " " words[i] " "
  for (i = 2; i in parts; i++) m[++nm] = " " parts[i] " "
  # --at anchors, one <path>:<line> per line.
  k = split(ENVIRON["ANCHORS"], al, "\n")
  for (i = 1; i <= k; i++) if (match(al[i], /:[0-9]+$/)) {
    ap[++na] = substr(al[i], 1, RSTART - 1); aln[na] = substr(al[i], RSTART + 1) + 0 }
}
function isprose(t,   lead) {
  if (prose) return 1
  lead = t; sub(/^[ \t]+/, "", lead); return lead ~ /^(#|\/\/|\/\*|\*|--|;)/
}
# f[1..nm] count marker occurrences in t, f[nm+1] and f[nm+2] its list forms.
function feats(t, f,   low, i, k, s) {
  low = " " tolower(t) " "; gsub(/[^a-z0-9]+/, " ", low)
  for (i = 1; i <= nm; i++) { s = low; while ((k = index(s, m[i])) > 0) { f[i]++; s = substr(s, k + 1) } }
  if (t ~ /\([^)]*,[^)]*\)/) f[nm + 1]++
  if (t ~ /[[:alnum:]`'"'"'")], [^,;:.]+,? (and|or) /) f[nm + 2]++
}
# Narrowed lists. A clause ends at ( or ), or at . ; ! ? before a space or the end; st carries
# the rest in st["s"], the clause in st["c"], and in st["q"] whether it is in parentheses.
function nextcl(st,   d) {
  if (match(st["s"], /[()]|[.;!?]( |$)/)) {
    st["c"] = substr(st["s"], 1, RSTART - 1); d = substr(st["s"], RSTART, 1); st["s"] = substr(st["s"], RSTART + RLENGTH) }
  else { st["c"] = st["s"]; d = ""; st["s"] = "" }
  st["q"] = st["p"] + 0; if (d == "(") st["p"] = 1; else if (d == ")") st["p"] = 0
}
# The items of clause c, split at "," and "and"/"or", each as lowercase words.
function chunks(c, ch,   n, i, x) {
  n = split(c, ch, /,? (and|or) |, /)
  for (i = 1; i <= n; i++) { x = tolower(ch[i]); gsub(/[^a-z0-9]+/, " ", x); sub(/^ +/, "", x); sub(/ +$/, "", x); ch[i] = x }
  return n
}
function wset(t, w,   n, a, i) {
  t = tolower(t); gsub(/[^a-z0-9]+/, " ", t); n = split(t, a, " ")
  for (i = 1; i <= n; i++) w[a[i]] = 1
}
function isart(x) { return x == "a" || x == "an" || x == "the" }
# The key of an item: for the first item its last word, for the last item its first word that
# is not an article, for a middle item its words that are not articles. The words before the
# key of the first item open the list.
function ikey(c, i, n,   ww, nw, j, key) {
  nw = split(c, ww, " "); key = ""
  if (i == 1) return ww[nw]
  if (i == n) { for (j = 1; j <= nw; j++) if (!isart(ww[j])) return ww[j]; return "" }
  for (j = 1; j <= nw; j++) if (!isart(ww[j])) key = key " " ww[j]
  sub(/^ /, "", key); return key
}
function leadin(c) { sub(/ *[a-z0-9]+$/, "", c); return c }
function within(key, w,   a, n, i) {
  n = split(key, a, " "); if (!n) return 0
  for (i = 1; i <= n; i++) if (!(a[i] in w)) return 0
  return 1
}
# 1 when added text t has a clause opening with li that holds fewer than n0 items, the key of
# every item made of the words in kw; an empty li counts only with both clauses in parentheses.
function shorter(t, kw, n0, li, lp,   st, ch, n, i, k, ok) {
  st["s"] = t; st["p"] = 0
  while (st["s"] != "") {
    nextcl(st); n = chunks(st["c"], ch)
    if (n < 1 || n >= n0 || leadin(ch[1]) != li || (li == "" && !(lp && st["q"]))) continue
    ok = 1; for (i = 1; i <= n && ok; i++) { k = ikey(ch[i], i, n); if (k == "" || !within(k, kw)) ok = 0 }
    if (ok) return 1
  }
  return 0
}
# 1 when a list in removed text rt is narrowed in added text adt; kw collects the words of the
# items of a narrowed list that are still in adt.
function narrowed(rt, adt, kw,   w, st, ch, n, i, j, a, k, K, lw, drop, hit) {
  split("", w); wset(adt, w); st["s"] = rt; st["p"] = 0; hit = 0
  while (st["s"] != "") {
    nextcl(st); n = chunks(st["c"], ch)
    if (!((st["q"] && n >= 2 && st["c"] ~ /,/) || (!st["q"] && n >= 3 && st["c"] ~ /[[:alnum:]`'"'"'")], [^,;:.]+,? (and|or) /))) continue
    drop = 0; split("", K); split("", lw)
    for (i = 1; i <= n; i++) {
      K[i] = ikey(ch[i], i, n); if (!within(K[i], w)) drop++
      k = split(K[i], a, " "); for (j = 1; j <= k; j++) lw[a[j]] = 1 }
    if (!drop || !shorter(adt, lw, n, leadin(ch[1]), st["q"])) continue
    hit = 1
    for (i = 1; i <= n; i++) if (within(K[i], w)) { k = split(K[i], a, " "); for (j = 1; j <= k; j++) kw[a[j]] = 1 }
  }
  return hit
}
# 1 when old line t has a word missing from w, the word set of the added lines of the hunk.
function gone(t, w,   x) {
  x = tolower(t); gsub(/[^a-z0-9]+/, " ", x)
  return x ~ /[a-z0-9]/ && !within(x, w)
}
function endhunk(   i, j, touch, rise, lf, adt, nar, kw, lw, pr, k, aw) {
  if (!inh || !na) { inh = 0; return }
  inh = 0; touch = 0; split("", aw); wset(at, aw)
  for (i = 1; i <= na; i++)
    if ((ap[i] == path || ap[i] == opath) &&
        ((oc > 0 && aln[i] >= os && aln[i] < os + oc) || (oc == 0 && os >= aln[i] && os <= aln[i] + 1))) {
      touch = 1; touched[i] = 1; k = ap[i] ":" aln[i]
      if (oc > 0 && !(k in rk) && gone(otx[aln[i]], aw)) { rk[k] = 1; rout[++nr] = k ": " otx[aln[i]] } }
  if (!touch) return
  for (j = 1; j <= nm + 2; j++) if (nf[j] > of[j]) rise[j] = 1
  adt = ""; for (i = 1; i <= hn; i++) adt = adt " " ht[i]
  split("", kw); nar = (rt != "" && adt != "") ? narrowed(rt, adt, kw) : 0
  for (i = 1; i <= hn; i++) {
    split("", lf); feats(ht[i], lf); pr = 0
    for (j = 1; j <= nm + 2; j++) if ((j in rise) && lf[j] > 0) { pr = 1; break }
    if (!pr && nar) { split("", lw); wset(ht[i], lw); for (k in kw) if (k in lw) { pr = 1; break } }
    if (pr) nout[++nc] = path ":" hl[i] ": " ht[i]
  }
}
# File headers are read only between a "diff --git" line and its first hunk, so an added
# line whose own text starts with "++ " is never taken for one.
# A pure rename, a mode change or an empty file has no ---/+++ lines: its paths come from the
# "rename" lines, or from a "diff --git" line whose two paths are the same.
/^diff --git / {
  endhunk(); hdr = 1; path = ""; opath = ""
  s = substr($0, 12); k = length(s)
  if (k % 2) {
    l = substr(s, 1, (k - 1) / 2); r = substr(s, (k + 1) / 2 + 1)
    if (l ~ /^"a\// && r ~ /^"b\//) { sub(/^"a\//, "", l); sub(/"$/, "", l); sub(/^"b\//, "", r); sub(/"$/, "", r) }
    else if (l ~ /^a\// && r ~ /^b\//) { sub(/^a\//, "", l); sub(/^b\//, "", r) }
    else l = ""
    if (l != "" && l == r) seen[l] = 1
  }
  next
}
hdr && /^rename (from|to) / {
  sub(/^rename (from|to) /, ""); if (/^"/) { sub(/^"/, ""); sub(/"$/, "") }; seen[$0] = 1; next
}
hdr && /^--- / {
  opath = substr($0, 5); sub(/\t$/, "", opath)
  if (opath == "/dev/null") opath = ""
  else if (opath ~ /^"/) { sub(/^"a\//, "", opath); sub(/"$/, "", opath) }
  else sub(/^a\//, "", opath)
  if (opath != "") seen[opath] = 1
  next
}
hdr && /^\+\+\+ / {
  path = substr($0, 5); sub(/\t$/, "", path)
  if (path == "/dev/null") path = ""
  else if (path ~ /^"/) { sub(/^"b\//, "", path); sub(/"$/, "", path) }
  else sub(/^b\//, "", path)
  if (path != "") seen[path] = 1
  prose = (tolower(path == "" ? opath : path) ~ /\.(md|markdown|txt|rst|adoc)$/)
  next
}
/^@@ / {
  endhunk(); hdr = 0; inh = 1; hn = 0; at = ""; rt = ""; split("", of); split("", nf); split("", ht); split("", hl)
  if (match($0, /-[0-9]+(,[0-9]+)?/)) {
    if (split(substr($0, RSTART + 1, RLENGTH - 1), op, ",") == 2) { os = op[1] + 0; oc = op[2] + 0 }
    else { os = op[1] + 0; oc = 1 } }
  ol = os
  if (match($0, /\+[0-9]+/)) ln = substr($0, RSTART + 1, RLENGTH - 1) + 0
  next
}
hdr { next }
/^-/ { text = substr($0, 2); if (na) otx[ol++] = text; if (isprose(text)) { feats(text, of); if (na) rt = rt " " text }; next }
/^\+/ {
  text = substr($0, 2); n = ln++; at = at " " text
  if (path == "" || !isprose(text)) next
  if (na) { ht[++hn] = text; hl[hn] = n; feats(text, nf) }
  low = " " tolower(text) " "; gsub(/[^a-z0-9]+/, " ", low)
  hit = (text ~ /\([^)]*,[^)]*\)/) || (text ~ /[[:alnum:]`'"'"'")], [^,;:.]+,? (and|or) /)
  for (i = 1; !hit && i <= nm; i++) if (index(low, m[i])) hit = 1
  if (hit) out[++c] = path ":" n ": " text
}
END {
  endhunk()
  printf "range-check: claims — %d added prose line(s) carry a claim marker\n", c
  for (i = 1; i <= c; i++) print out[i]
  if (!na) exit 0
  for (i = 1; i <= na; i++)
    if (!(ap[i] in seen)) { printf("range-check: cited path not in the diff of the range: %s\n", ap[i]) > "/dev/stderr"; bad = 1 }
    else if (!(i in touched)) printf("range-check: cited line not touched by the range: %s:%d\n", ap[i], aln[i]) > "/dev/stderr"
  printf "range-check: new claims at cited lines — %d\n", nc
  for (i = 1; i <= nc; i++) print nout[i]
  printf "range-check: removed at cited lines — %d\n", nr
  for (i = 1; i <= nr; i++) print rout[i]
  exit (nc > 0 ? 3 : bad ? 2 : 0)
}'
