#!/usr/bin/env bash
# Planted-violation test harness: every enforcement tool must (a) pass a clean fixture and
# (b) FIRE on a planted violation. An untested guard is how the old system died.
# A planted fault that does NOT fire may mean dead code, not a weak sensor — check the
# guarded path can execute before blaming the assertion (core-design §7).
set -u
cd "$(dirname "$0")"
# The leak gate defines git hooks through GIT_CONFIG_* in Claude Code's env. A suite run inside a
# session inherits them, so every fixture git call below would be gated: start from none.
for gcv in $(env | sed -n 's/^\(GIT_CONFIG[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$gcv"; done
unset RIG_GIT_CONFIG_BASE   # rig's SessionStart hook sets it; the session-start cases below set their own
unset CLAUDE_CONFIG_DIR     # Claude Code's config dir; the cases that need one set it
# These tools run in nearly every section, so a missing one would read as hundreds of unrelated
# failures: say which one instead.
for tool in git jq python3 perl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "run.sh: cannot run — $tool is not on PATH" >&2; exit 2; }
done
PASS=0; FAIL=0
# Fixture IDs are assembled at run time: the leak gate reads every line a commit adds to this repo,
# this file included, and its tree mode reads the whole file.
IDF=FEAT; IDS=STEP; IDT=TMPL
t() { local name="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "PASS $name"; PASS=$((PASS+1)); else echo "FAIL $name"; FAIL=$((FAIL+1)); fi }
tf() { local name="$1"; shift   # expect the tool to fire (nonzero exit)
  if "$@" >/dev/null 2>&1; then echo "FAIL $name (violation not caught)"; FAIL=$((FAIL+1)); else echo "PASS $name"; PASS=$((PASS+1)); fi }

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
export HOME="$W/home" XDG_CONFIG_HOME="$W/xdg" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$XDG_CONFIG_HOME"

# --- range-check ---
R="$W/repo"; git init -q "$R"; git -C "$R" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
BASE=$(git -C "$R" rev-parse HEAD)
echo x > "$R/f"; git -C "$R" add f; git -C "$R" -c user.email=t@t -c user.name=t commit -qm change
t  "range-check: real two-dot range passes"        ../range-check.sh -C "$R" "$BASE..HEAD"
tf "range-check: empty range fires"                ../range-check.sh -C "$R" "HEAD..HEAD"
tf "range-check: unresolvable range is error"      ../range-check.sh -C "$R" "nope..HEAD"
# --claims: each marker class listed at its own line number, under its own file even after an
# added line whose text starts with "++ "; plain prose and a code line are not listed.
printf 'Intro.\n' > "$R/doc.md"; git -C "$R" add doc.md; git -C "$R" -c user.email=t@t -c user.name=t commit -qm doc
CB=$(git -C "$R" rev-parse HEAD)
printf 'Intro.\nEvery request is logged.\nPlain sentence here.\nIt fails because the cache is cold.\nThree cases (a, b) apply.\nA missing id, a bad uri or a duplicate.\n++ a plain line\nThis is due to load.\n' > "$R/doc.md"
printf 'x = only_one\n# only the first\ny = 1\n' > "$R/code.py"; printf 'Each one.\n' > "$R/ü d.md"
git -C "$R" add -A; git -C "$R" -c user.email=t@t -c user.name=t commit -qm claims
CO=$(../range-check.sh -C "$R" --claims "$CB..HEAD" 2>&1); CRC=$?
rcl() { local name="$1" want="$2" line="$3"
  if [ "$CRC" = 0 ] && { printf '%s\n' "$CO" | grep -qxF -- "$line"; [ $? = "$want" ]; }; then
    echo "PASS range-check --claims: $name"; PASS=$((PASS+1))
  else echo "FAIL range-check --claims: $name"; FAIL=$((FAIL+1)); fi }
rcl "completeness word listed"            0 "doc.md:2: Every request is logged."
rcl "because listed"                      0 "doc.md:4: It fails because the cache is cold."
rcl "parenthetical list listed"           0 "doc.md:5: Three cases (a, b) apply."
rcl "a, b or c series listed"             0 "doc.md:6: A missing id, a bad uri or a duplicate."
rcl "phrase marker listed under its file after a ++ line" 0 "doc.md:8: This is due to load."
rcl "comment line in code listed"         0 "code.py:2: # only the first"
rcl "non-ASCII path printed raw"          0 "ü d.md:1: Each one."
rcl "plain prose not listed"              1 "doc.md:3: Plain sentence here."
rcl "code line not listed"                1 "code.py:1: x = only_one"
rcl "count line"                          0 "range-check: claims — 7 added prose line(s) carry a claim marker"
NC=$(../range-check.sh -C "$R" "$CB..HEAD" 2>&1)
printf '%s' "$NC" | grep -q 'claims' && { echo "FAIL range-check: no listing without --claims"; FAIL=$((FAIL+1)); } \
  || { echo "PASS range-check: no listing without --claims"; PASS=$((PASS+1)); }
RC=$(perl -e 'alarm 5; exec @ARGV' ../range-check.sh -C >/dev/null 2>&1; echo $?)
[ "$RC" = 2 ] && { echo "PASS range-check: -C without a directory exits 2"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check: -C without a directory exits 2 (got $RC)"; FAIL=$((FAIL+1)); }
RC=$(cd "$R" && "$OLDPWD/../range-check.sh" -C "" "$CB..HEAD" >/dev/null 2>&1; echo $?)
[ "$RC" = 2 ] && { echo "PASS range-check: an empty -C exits 2"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check: an empty -C exits 2 (got $RC)"; FAIL=$((FAIL+1)); }
tf "range-check: unknown option is error"         ../range-check.sh -C "$R" --claim "$CB..HEAD"
tf "range-check: a second range is error"          ../range-check.sh -C "$R" "$CB..HEAD" "$CB..HEAD"
RB="$W/rblob"; git clone -q "$R" "$RB"; BLOB=$(git -C "$RB" rev-parse HEAD:doc.md)
rm -f "$RB/.git/objects/${BLOB:0:2}/${BLOB:2}"
t  "range-check: missing blob passes without --claims" ../range-check.sh -C "$RB" "$CB..HEAD"
RC=$(../range-check.sh -C "$RB" --claims "$CB..HEAD" >/dev/null 2>&1; echo $?)
[ "$RC" = 2 ] && { echo "PASS range-check: failing --claims diff exits 2"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check: failing --claims diff exits 2 (got $RC)"; FAIL=$((FAIL+1)); }
# A git diff that fails is an error (2), never zero changed files: rev-list walks commits
# only, so a missing tree object breaks diff alone.
RT="$W/rtree"; git clone -q "$R" "$RT"; TREE=$(git -C "$RT" rev-parse HEAD^{tree})
rm -f "$RT/.git/objects/${TREE:0:2}/${TREE:2}"
../range-check.sh -C "$RT" "$CB..HEAD" >/dev/null 2>&1; RC=$?
[ "$RC" = 2 ] && { echo "PASS range-check: failing git diff exits 2"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check: failing git diff exits 2 (got $RC)"; FAIL=$((FAIL+1)); }
# A user's diff.interHunkContext joins two hunks across unchanged lines; the line after the
# gap keeps its own number.
HB=$(git -C "$R" rev-parse HEAD)
printf 'Intro.\nEvery change.\nPlain sentence here.\nIt fails because the cache is cold.\nThree cases (a, b) apply.\nA missing id, a bad uri or a duplicate.\n++ a plain line\nAll of it.\n' > "$R/doc.md"
git -C "$R" -c user.email=t@t -c user.name=t commit -qam gap
HO=$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.interHunkContext GIT_CONFIG_VALUE_0=20 \
  ../range-check.sh -C "$R" --claims "$HB..HEAD" 2>&1)
printf '%s\n' "$HO" | grep -qxF "doc.md:8: All of it." \
  && { echo "PASS range-check --claims: line number survives diff.interHunkContext"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check --claims: line number survives diff.interHunkContext"; FAIL=$((FAIL+1)); }

# --at: a fix's hunk at a cited line is compared side against side; a marker or list form it
# adds there is a new claim (exit 3).
RA="$W/rat"; git init -q "$RA"
printf 'Readers: the skills and a lint.\n' > "$RA/only.md"
printf 'A bad file breaks nothing visible until read.\n' > "$RA/beyond.md"
printf 'A layer with no entry is where attach writes one.\n' > "$RA/paren.md"
printf 'A bad file therefore breaks nothing beyond a duplicate key or a bad block.\n' > "$RA/keep.md"
printf 'A one.\nB one.\nC one.\nD one.\n' > "$RA/off.md"; printf 'Intro.\n' > "$RA/ins.md"
printf 'Use the one check that reads it.\n' > "$RA/same.md"
printf 'Intro.\n\nIt reads the key.\n\nOutro.\n' > "$RA/para.md"
printf 'Plain.\n' > "$RA/pure.md"; printf 'Plain.\n' > "$RA/mode.md"
printf 'Plain.\n' > "$RA/q\"p.md"; printf 'Plain.\n' > "$RA/q\"m.md"; : > "$RA/empty.md"
printf 'A missing id or a bad uri.\n' > "$RA/series.md"
printf 'x = only_one\n# plain note\n' > "$RA/code.py"
printf 'Readers: the skills.\nSecond line.\nThird line.\nFourth line.\n' > "$RA/old.md"
for f in nar nar1 nargen nartypo narswap; do printf '%s\n' 'The gate covers apps, jobs, platform and flux.' > "$RA/$f.md"; done
printf 'The gate covers apps, jobs, platfrom and flux.\n' > "$RA/nartypo.md"
printf 'The gate covers apps, jobs,\nplatform and flux.\n' > "$RA/narwrap.md"
printf 'A layer (apps, jobs, flux) is read.\n' > "$RA/narpar.md"
printf 'Tasks: build, test, preflight and lint.\n' > "$RA/narcol.md"
printf 'Intro.\n%s\n' 'The gate covers apps, jobs, platform and flux.' > "$RA/nardel.md"
printf 'The gate covers apps, jobs, apps and flux.\n' > "$RA/nardup.md"
git -C "$RA" add -A; git -C "$RA" -c user.email=t@t -c user.name=t commit -qm base
AB=$(git -C "$RA" rev-parse HEAD)
printf 'The only readers are the skills.\n' > "$RA/only.md"
printf 'A bad file breaks nothing visible beyond a duplicate key, a missing file, or a bad block until read.\n' > "$RA/beyond.md"
printf 'A layer with no entry (made before, by hand) is where attach writes one.\n' > "$RA/paren.md"
printf 'A bad file can therefore pass CI.\n' > "$RA/keep.md"
printf 'Every A.\nB one.\nC one.\nD two.\n' > "$RA/off.md"; printf 'Intro.\nOnly this applies.\n' > "$RA/ins.md"
printf 'Use the one check that reads its keys.\n' > "$RA/same.md"
printf 'Intro.\n\nIt reads the key.\n\nEvery reader is listed.\n\nOutro.\n' > "$RA/para.md"
git -C "$RA" mv pure.md pured.md; chmod +x "$RA/mode.md"
git -C "$RA" mv 'q"p.md' 'q"pd.md'; chmod +x "$RA/q\"m.md"; rm "$RA/empty.md"
printf 'It reaches beyond it.\nNothing is read.\nUse the one check.\n' > "$RA/words.md"
printf 'A missing id, a bad uri or a duplicate.\n' > "$RA/series.md"
printf '# only the first\n' > "$RA/code.py"
printf 'The gate covers apps and jobs.\n' > "$RA/nar.md"; printf 'The gate covers apps.\n' > "$RA/nar1.md"
printf 'The gate covers apps and jobs.\n' > "$RA/narwrap.md"; printf 'A layer (apps, jobs) is read.\n' > "$RA/narpar.md"
printf 'Tasks: build and test.\n' > "$RA/narcol.md"; printf 'Intro.\n' > "$RA/nardel.md"
printf 'The gate covers the deployable directories.\n' > "$RA/nargen.md"
printf '%s\n' 'The gate covers apps, jobs, platform and flux.' > "$RA/nartypo.md"
printf 'The gate covers apps, jobs, platform and cron.\n' > "$RA/narswap.md"
printf 'The gate covers apps, jobs and flux.\n' > "$RA/nardup.md"
git -C "$RA" config diff.renames false; git -C "$RA" mv old.md new.md; printf 'The only readers.\nSecond line.\nThird line.\nFourth line.\n' > "$RA/new.md"
git -C "$RA" add -A; git -C "$RA" -c user.email=t@t -c user.name=t commit -qm fix
# rat <name> <want exit> <line wanted after the new-claims count line, or ""> <--at value>...
rat() { local name="$1" want="$2" line="$3" out rc; shift 3
  out=$(../range-check.sh -C "$RA" --claims $(printf -- '--at %s ' "$@") "$AB..HEAD" 2>/dev/null); rc=$?
  if [ "$rc" = "$want" ] && { [ -z "$line" ] || printf '%s\n' "$out" | sed -n '/new claims at cited lines/,$p' | grep -qxF -- "$line"; }; then
    echo "PASS range-check --at: $name"; PASS=$((PASS+1))
  else echo "FAIL range-check --at: $name (exit $rc)"; FAIL=$((FAIL+1)); fi }
rat "an added only at the cited line"        3 "only.md:1: The only readers are the skills." only.md:1
rat "a narrower beyond-list"                 3 "beyond.md:1: A bad file breaks nothing visible beyond a duplicate key, a missing file, or a bad block until read." beyond.md:1
rat "an added parenthetical list"            3 "paren.md:1: A layer with no entry (made before, by hand) is where attach writes one." paren.md:1
rat "a line inserted right after the cited line" 3 "ins.md:2: Only this applies." ins.md:1
rat "a deletion that keeps its therefore"    0 "" keep.md:1
rat "a new claim in a hunk off the cited line" 0 "" off.md:4
rat "a claim reworded with its own marker"   0 "" same.md:1
rat "two cited lines, one new claim"         3 "only.md:1: The only readers are the skills." keep.md:1 only.md:1
rat "an added a, b or c series"             3 "series.md:1: A missing id, a bad uri or a duplicate." series.md:1
rat "a removed code line does not offset a comment" 3 "code.py:1: # only the first" code.py:1
rat "a renamed file, cited by its old path" 3 "new.md:1: The only readers." old.md:1
rat "a paragraph added after the blank line that follows the cited one" 3 "para.md:5: Every reader is listed." para.md:3
rat "a cited path not in the diff"           2 "" nofile.md:1
rat "a cited path not in the diff does not hide a new claim" 3 "only.md:1: The only readers are the skills." only.md:1 nofile.md:1
rat "a pure rename, cited by its old path"  0 "" pure.md:1
rat "a mode-only change, cited"              0 "" mode.md:1
rat "a quoted pure rename, cited by its old path" 0 "" 'q\"p.md:1'
rat "a quoted mode-only change, cited"       0 "" 'q\"m.md:1'
rat "a deleted empty file, cited"            0 "" empty.md:1
rat "a list narrowed with no marker"        3 "nar.md:1: The gate covers apps and jobs." nar.md:1
rat "a list narrowed to one item"            3 "nar1.md:1: The gate covers apps." nar1.md:1
rat "a wrapped list narrowed"                3 "narwrap.md:1: The gate covers apps and jobs." narwrap.md:1
rat "a parenthetical list narrowed"          3 "narpar.md:1: A layer (apps, jobs) is read." narpar.md:1
rat "a list after a colon narrowed"          3 "narcol.md:1: Tasks: build and test." narcol.md:1
rat "a list line deleted"                    0 "" nardel.md:2
rat "a list replaced by a general term"      0 "" nargen.md:1
rat "a misspelt list item corrected"         0 "" nartypo.md:1
rat "a list item swapped for another"        0 "" narswap.md:1
rat "a duplicate list item removed"          0 "" nardup.md:1
ERR=$(../range-check.sh -C "$RA" --claims --at off.md:3 "$AB..HEAD" 2>&1 >/dev/null); RC=$?
[ "$RC" = 0 ] && [ "$ERR" = "range-check: cited line not touched by the range: off.md:3" ] \
  && { echo "PASS range-check --at: an untouched cited line is named on stderr"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check --at: an untouched cited line is named on stderr"; FAIL=$((FAIL+1)); }
ERR=$(../range-check.sh -C "$RA" --claims --at nofile.md:1 "$AB..HEAD" 2>&1 >/dev/null); RC=$?
[ "$RC" = 2 ] && [ "$ERR" = "range-check: cited path not in the diff of the range: nofile.md" ] \
  && { echo "PASS range-check --at: a cited path not in the diff is named on stderr"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check --at: a cited path not in the diff is named on stderr"; FAIL=$((FAIL+1)); }
LO=$(../range-check.sh -C "$RA" --claims "$AB..HEAD" 2>&1)
for l in "words.md:1: It reaches beyond it." "words.md:2: Nothing is read." "words.md:3: Use the one check."; do
  printf '%s\n' "$LO" | grep -qxF -- "$l" && { echo "PASS range-check --claims: listed — $l"; PASS=$((PASS+1)); } \
    || { echo "FAIL range-check --claims: listed — $l"; FAIL=$((FAIL+1)); }
done
for bad in "--at off.md:1" "--claims --at off.md" "--claims --at off.md:0" "--claims --at :4" "--claims --at off.md:2x" "--claims --at"; do
  RC=$(../range-check.sh -C "$RA" $bad "$AB..HEAD" >/dev/null 2>&1; echo $?)
  [ "$RC" = 2 ] && { echo "PASS range-check: '$bad' exits 2"; PASS=$((PASS+1)); } \
    || { echo "FAIL range-check: '$bad' exits 2 (got $RC)"; FAIL=$((FAIL+1)); }
done
# --at reports a cited line whose hunk drops one of its words, with its old text.
# rrm <name> <0 listed | 1 not listed> <line at or after the removed count line> <--at value>...
rrm() { local name="$1" want="$2" line="$3" out rc hit; shift 3
  out=$(../range-check.sh -C "$RA" --claims $(printf -- '--at %s ' "$@") "$AB..HEAD" 2>/dev/null); rc=$?
  printf '%s\n' "$out" | sed -n '/removed at cited lines/,$p' | grep -qxF -- "$line"; hit=$?
  if [ "$rc" = 0 ] && printf '%s\n' "$out" | grep -q '^range-check: removed at cited lines — ' && [ "$hit" = "$want" ]; then
    echo "PASS range-check --at removed: $name"; PASS=$((PASS+1))
  else echo "FAIL range-check --at removed: $name (exit $rc)"; FAIL=$((FAIL+1)); fi }
rrm "a deleted cited line is listed with its old text" 0 "nardel.md:2: The gate covers apps, jobs, platform and flux." nardel.md:2
rrm "one deleted cited line counts as one removed" 0 "range-check: removed at cited lines — 1" nardel.md:2
rrm "a rewrite dropping words of the cited line is listed" 0 "keep.md:1: A bad file therefore breaks nothing beyond a duplicate key or a bad block." keep.md:1
rrm "a repeated --at is listed once"       0 "range-check: removed at cited lines — 1" nardel.md:2 nardel.md:2
RR="$W/rrm"; git init -q "$RR"; printf 'A.\nB claim.\nC claim.\nD.\n' > "$RR/del.md"
printf 'The tool reads the index. It covers every\nservice in the fleet because CI calls it. The\nreport goes to the log.\n' > "$RR/wrap.md"
printf 'One two three\nfour five.\n' > "$RR/rewrap.md"; printf 'A.\n\nB.\n' > "$RR/blank.md"
printf 'I1.\nI2.\n' > "$RR/ins.md"
git -C "$RR" add -A; git -C "$RR" -c user.email=t@t -c user.name=t commit -qm base; RRB=$(git -C "$RR" rev-parse HEAD)
printf 'A.\nD.\n' > "$RR/del.md"; printf 'The tool reads the index. The report goes to\nthe log.\n' > "$RR/wrap.md"
printf 'One two\nthree four five.\n' > "$RR/rewrap.md"; printf 'A.\nX.\nB.\n' > "$RR/blank.md"
printf 'I1.\nI2.\nI3.\n' > "$RR/ins.md"
git -C "$RR" -c user.email=t@t -c user.name=t commit -qam del
RO=$(../range-check.sh -C "$RR" --claims --at del.md:2 --at wrap.md:2 --at rewrap.md:1 --at blank.md:2 --at ins.md:2 "$RRB..HEAD" 2>/dev/null)
rro() { local name="$1" want="$2" line="$3"
  printf '%s\n' "$RO" | grep -qxF -- "$line"; hit=$?
  if printf '%s\n' "$RO" | grep -q '^range-check: removed at cited lines — ' && [ "$hit" = "$want" ]; then
    echo "PASS range-check --at removed: $name"; PASS=$((PASS+1))
  else echo "FAIL range-check --at removed: $name"; FAIL=$((FAIL+1)); fi }
rro "the cited line of a longer deletion is listed" 0 "del.md:2: B claim."
rro "an uncited line of a longer deletion is not listed" 1 "del.md:3: C claim."
rro "a sentence deleted from a rewrapped paragraph is listed" 0 "wrap.md:2: service in the fleet because CI calls it. The"
rro "a rewrap that drops no word is not listed" 1 "rewrap.md:1: One two three"
rro "a replaced blank line is not listed" 1 "blank.md:2: "
rro "a line inserted after a cited line lists no removed line" 1 "ins.md:2: B claim."
# --draft: the working tree, staged and unstaged, against HEAD; --at lines numbered in HEAD.
RD="$W/draft"; git init -q "$RD"; printf 'Intro.\nThe timeout bounds the wait.\nEnd.\n' > "$RD/doc.md"
printf 'Plain.\n' > "$RD/other.md"
git -C "$RD" add -A; git -C "$RD" -c user.email=t@t -c user.name=t commit -qm base
printf 'New.\n' > "$RD/untracked.md"
ERR=$(../range-check.sh -C "$RD" --draft 2>&1 >/dev/null); RC=$?
[ "$RC" = 1 ] && [ "$ERR" = "range-check: EMPTY DRAFT: no tracked change against HEAD — nothing to check" ] \
  && { echo "PASS range-check --draft: an untracked file alone exits 1"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check --draft: an untracked file alone exits 1 (got $RC)"; FAIL=$((FAIL+1)); }
ERR=$(../range-check.sh -C "$RD" --draft HEAD 2>&1 >/dev/null); RC=$?
[ "$RC" = 2 ] && [ "$ERR" = "range-check: --draft takes no range: HEAD" ] \
  && { echo "PASS range-check --draft: a range beside --draft exits 2"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check --draft: a range beside --draft exits 2 (got $RC)"; FAIL=$((FAIL+1)); }
RU="$W/unborn"; git init -q "$RU"; printf 'x\n' > "$RU/f.md"; git -C "$RU" add f.md
ERR=$(../range-check.sh -C "$RU" --draft 2>&1 >/dev/null); RC=$?
[ "$RC" = 2 ] && [ "$ERR" = "range-check: --draft needs a HEAD commit" ] \
  && { echo "PASS range-check --draft: a repo with no HEAD exits 2"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check --draft: a repo with no HEAD exits 2 (got $RC)"; FAIL=$((FAIL+1)); }
printf 'Intro.\nNew line.\nThe timeout bounds every wait.\nEnd.\n' > "$RD/doc.md"
printf 'Changed.\n' > "$RD/other.md"; git -C "$RD" add other.md
DO=$(../range-check.sh -C "$RD" --claims --draft --at doc.md:2 2>/dev/null); RC=$?
rdr() { local name="$1" line="$2"
  if [ "$RC" = 3 ] && printf '%s\n' "$DO" | grep -qxF -- "$line"; then
    echo "PASS range-check --draft: $name"; PASS=$((PASS+1))
  else echo "FAIL range-check --draft: $name (exit $RC)"; FAIL=$((FAIL+1)); fi }
rdr "counts the staged and the unstaged file" "range-check: OK — 2 files changed in the working tree against HEAD"
rdr "lists a draft line at its working-tree number" "doc.md:3: The timeout bounds every wait."
rdr "a draft repair adding a marker is a new claim (exit 3)" "range-check: new claims at cited lines — 1"
rdr "a draft repair whose added lines hold the cited line's words removes nothing" "range-check: removed at cited lines — 0"
printf 'Intro.\nEnd.\n' > "$RD/doc.md"
DO=$(../range-check.sh -C "$RD" --claims --draft --at doc.md:2 2>/dev/null); RC=$?
[ "$RC" = 0 ] && printf '%s\n' "$DO" | grep -qxF "doc.md:2: The timeout bounds the wait." \
  && { echo "PASS range-check --draft: a draft deletion exits 0 and lists the removed line"; PASS=$((PASS+1)); } \
  || { echo "FAIL range-check --draft: a draft deletion exits 0 and lists the removed line (exit $RC)"; FAIL=$((FAIL+1)); }
# --- close-check ---
# Unquoted heredoc so $HEADSHA expands — `sed -i` is not portable (BSD sed reads the
# script as -i's backup suffix; broke on macOS).
HEADSHA=$(git -C "$R" rev-parse HEAD)
GOOD="$W/good.md"; cat > "$GOOD" << MD
---
ID: $IDT-aaaaaaaaaaaa
Slug: test-task
Status: done
EndSha: $HEADSHA
---
## Learnings
One real learning.
## Deferred
- [open] a deferred thing
MD
BAD="$W/bad.md"; sed 's/^EndSha:.*/EndSha:/; s/^One real learning\.$//' "$GOOD" > "$BAD"
BADDEF="$W/baddef.md"; sed 's/^- \[open\] /- /' "$GOOD" > "$BADDEF"
t  "close-check: complete close passes"            ../close-check.sh "$GOOD" --repo "$R" --base HEAD
tf "close-check: empty EndSha + empty Learnings fires" ../close-check.sh "$BAD"
tf "close-check: unstatused deferred item fires"   ../close-check.sh "$BADDEF"
../close-check.sh "$BADDEF" 2>&1 | grep -q 'line 10: (no status tag)' \
  && echo "PASS close-check: unstatused item named by line" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: unstatused item named by line"; FAIL=$((FAIL+1)); }
# A mistyped status must be locatable from the failure text alone — the count-only message
# it replaced cost a grep to find the offending line.
MISTYPED="$W/mistyped.md"; sed 's/^- \[open\] /- [done] /' "$GOOD" > "$MISTYPED"
tf "close-check: mistyped deferred status fires"   ../close-check.sh "$MISTYPED"
../close-check.sh "$MISTYPED" 2>&1 | grep -q 'line 10: \[done\]' \
  && echo "PASS close-check: mistyped status named by line and tag" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: mistyped status named by line and tag"; FAIL=$((FAIL+1)); }
UNREACH="$W/unreach.md"; sed "s/^EndSha:.*/EndSha: $(git -C "$R" rev-parse HEAD)/" "$GOOD" > "$UNREACH"
tf "close-check: EndSha unreachable from base fires" ../close-check.sh "$UNREACH" --repo "$R" --base "$BASE"
WRAPCUT="$W/wrapcut.md"; sed 's/^- \[open\] a deferred thing$/- [open] a deferred thing that breaks\n  mid-sentence on a continuation line/' "$GOOD" > "$WRAPCUT"
tf "close-check: wrapped item without self-contained first line fires" ../close-check.sh "$WRAPCUT"
WRAPOK="$W/wrapok.md"; sed 's/^- \[open\] a deferred thing$/- [open] A self-contained summary line.\n  Detail on a continuation line./' "$GOOD" > "$WRAPOK"
t  "close-check: wrapped item with self-contained first line passes" ../close-check.sh "$WRAPOK"

# Branch:/PR: under branching policies (core/loop.md §Branch naming). The policy is read off
# the summary's path, so every case sits in a docs layout. Each firing case asserts its
# finding text, never the exit code alone (a failure elsewhere in the file also exits 1).
PH="$W/polhub"; mkdir -p "$PH"
printf '# H\n\n## Hub Settings\n\n- **Hub structure version:** 12.0\n' > "$PH/AGENTS.md"
# mkpol <key> <repo-policy|''> <extra frontmatter line|''> [status] -> prints the summary path
mkpol() { local d="$PH/specs/repo-docs/$1" sp
  mkdir -p "$d/tasks/T-cccccccccccc"
  if [ -n "$2" ]; then printf '# R\n\n## AI Workflow Settings\n\n- **Propagation**: `%s`\n' "$2" > "$d/AGENTS.md"
  else rm -f "$d/AGENTS.md"; fi
  sp="$d/tasks/T-cccccccccccc/summary.md"
  printf -- '---\nID: T-cccccccccccc\nSlug: pol\nStatus: %s\nEndSha: %s\n%s\n---\n## Learnings\nOne real learning.\n## Deferred\n- [open] a deferred thing\n' \
    "${4:-done}" "$HEADSHA" "$3" > "$sp"
  printf '%s' "$sp"; }
cfire() { local name="$1" pat="$2" out rc; shift 2   # expect nonzero AND the finding text
  out=$("$@" 2>&1); rc=$?
  if [ "$rc" != 0 ] && printf '%s' "$out" | grep -qF -- "$pat"; then echo "PASS $name"; PASS=$((PASS+1))
  else echo "FAIL $name (rc=$rc, wanted: $pat)"; FAIL=$((FAIL+1)); fi; }
SP=$(mkpol pr pr '')
cfire "close-check: pr policy, no Branch: fires"  "Branch: is empty on a done task under policy pr" ../close-check.sh "$SP"
cfire "close-check: pr policy, no PR: fires"      "PR: is empty on a done task under policy pr" ../close-check.sh "$SP"
SP=$(mkpol pr pr "$(printf 'Branch: pol\nPR: https://example.invalid/pull/1')")
t  "close-check: pr policy with Branch: and PR: passes"     ../close-check.sh "$SP"
SP=$(mkpol br branch 'Branch: pol')
t  "close-check: branch policy needs no PR:"                ../close-check.sh "$SP"
SP=$(mkpol br branch '')
cfire "close-check: branch policy, no Branch: fires" "Branch: is empty on a done task under policy branch" ../close-check.sh "$SP"
SP=$(mkpol di direct '')
t  "close-check: direct policy needs neither"               ../close-check.sh "$SP"
SP=$(mkpol ov pr 'Propagation: direct')
t  "close-check: the task's override beats the repo setting" ../close-check.sh "$SP"
SP=$(mkpol ab pr '' abandoned)
t  "close-check: an abandoned task needs neither"           ../close-check.sh "$SP"
SP=$(mkpol odd sometimes '')
OUT=$(../close-check.sh "$SP" 2>&1); RC=$?
[ "$RC" = 0 ] && printf '%s' "$OUT" | grep -qF "Propagation 'sometimes'" \
  && echo "PASS close-check: a value outside the vocabulary is noted, not failed" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: a value outside the vocabulary is noted, not failed"; FAIL=$((FAIL+1)); }
cfire "close-check: the failure names the per-task override" "without it — or, if the task landed only in a direct tree, set Propagation: direct in its frontmatter" ../close-check.sh "$(mkpol pr pr '')"
SP=$(mkpol plain pr ''); printf '# R\n\n## AI Workflow Settings\n\n- Propagation: pr (branch, PR, merge)\n' > "$PH/specs/repo-docs/plain/AGENTS.md"
printf '# H\n\n## Hub Settings\n\n- **Hub structure version:** 12.0\n- **Propagation:** direct\n' > "$PH/AGENTS.md"
cfire "close-check: a plain-form repo setting is read" "under policy pr (from $PH/specs/repo-docs/plain/AGENTS.md)" ../close-check.sh "$SP"
printf '# R\n\n## AI Workflow Settings\n\n- **Propagation:** `pr` (branch, PR, merge)\n' > "$PH/specs/repo-docs/plain/AGENTS.md"
cfire "close-check: a colon-inside bold repo setting with a trailing note is read" "under policy pr (from $PH/specs/repo-docs/plain/AGENTS.md)" ../close-check.sh "$SP"
printf '# H\n\n## Hub Settings\n\n- **Hub structure version:** 12.0\n' > "$PH/AGENTS.md"
SP=$(mkpol btick direct 'Propagation: `pr`, landed through a PR')
cfire "close-check: the override is read like a setting (backticks, trailing text)" "under policy pr (from the task's Propagation: override)" ../close-check.sh "$SP"
SP=$(mkpol quoted pr 'Propagation: "direct"')
OUT=$(../close-check.sh "$SP" 2>&1); RC=$?
[ "$RC" = 0 ] && ! printf '%s' "$OUT" | grep -qF "note" \
  && echo "PASS close-check: a quoted override reads as its word" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: a quoted override reads as its word ($OUT)"; FAIL=$((FAIL+1)); }
SP=$(mkpol upper PR '')
cfire "close-check: an uppercase setting reads lowercased" "under policy pr (from $PH/specs/repo-docs/upper/AGENTS.md)" ../close-check.sh "$SP"
SP=$(mkpol nolet pr 'Propagation: --')
OUT=$(../close-check.sh "$SP" 2>&1); RC=$?
[ "$RC" = 0 ] && printf '%s' "$OUT" | grep -qF "Propagation '--'" \
  && echo "PASS close-check: a value with no letters is noted, not read as unset" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: a value with no letters is noted, not read as unset"; FAIL=$((FAIL+1)); }
SP=$(mkpol rel pr '')
OUT=$(cd "$PH/specs/repo-docs/rel" && "$OLDPWD/../close-check.sh" tasks/T-cccccccccccc/summary.md 2>&1); RC=$?
[ "$RC" != 0 ] && printf '%s' "$OUT" | grep -qF "Branch: is empty" \
  && echo "PASS close-check: a path relative to the docs dir resolves the policy" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: a path relative to the docs dir resolves the policy"; FAIL=$((FAIL+1)); }
SP=$(mkpol none '' '')
cfire "close-check: no repo or hub setting defaults to pr" "(from the default)" ../close-check.sh "$SP"
printf '# H\n\n## Hub Settings\n\n- **Hub structure version:** 12.0\n- **Propagation:** direct\n' > "$PH/AGENTS.md"
t  "close-check: the hub setting applies when the repo has none" ../close-check.sh "$SP"
printf '# H\n\n## Hub Settings\n\n- **Hub structure version:** 12.0\n\n## AI Workflow Settings\n\n- **Propagation:** direct\n' > "$PH/AGENTS.md"
t  "close-check: a hub value under AI Workflow Settings applies" ../close-check.sh "$SP"
printf '# H\n\n## Hub Settings\n\n- **Hub structure version:** 12.0\n' > "$PH/AGENTS.md"
SP=$(mkpol pr pr ''); CP="$W/copy-summary.md"; cp "$SP" "$CP"
cfire "close-check: --as reads the policy off the real path" "Branch: is empty" ../close-check.sh "$CP" --as "$SP"
OUT=$(../close-check.sh "$CP" 2>&1); RC=$?
[ "$RC" = 0 ] && printf '%s' "$OUT" | grep -qF "policy unresolved" \
  && echo "PASS close-check: a copy outside any layout passes and says the policy is unresolved" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: a copy outside any layout passes and says the policy is unresolved"; FAIL=$((FAIL+1)); }
NH="$W/nohub/docs/tasks/T-cccccccccccc"; mkdir -p "$NH"; cp "$SP" "$NH/summary.md"
OUT=$(../close-check.sh "$NH/summary.md" 2>&1); RC=$?
[ "$RC" = 0 ] && printf '%s' "$OUT" | grep -qF "no AGENTS.md at $W/nohub/docs and no hub above it" \
  && echo "PASS close-check: a layout with no settings says so, not 'no docs layout'" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: a layout with no settings says so, not 'no docs layout'"; FAIL=$((FAIL+1)); }
OUT=$(cd / && "$OLDPWD/../close-check.sh" "$CP" --as no/such/docs/tasks/T-cccccccccccc/summary.md 2>&1); RC=$?
[ "$RC" = 0 ] && printf '%s' "$OUT" | grep -qF "docs dir no/such/docs not found from /" \
  && echo "PASS close-check: an --as path that does not resolve says so" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: an --as path that does not resolve says so ($OUT)"; FAIL=$((FAIL+1)); }
# Hub set to direct, so a lost repo setting would show as a pass rather than as the pr default.
SP=$(mkpol cdp pr ''); cp "$SP" "$CP"
printf '# H\n\n## Hub Settings\n\n- **Hub structure version:** 12.0\n- **Propagation:** direct\n' > "$PH/AGENTS.md"
OUT=$(cd "$PH/specs/repo-docs" && CDPATH=/tmp:. "$OLDPWD/../close-check.sh" "$CP" --as cdp/tasks/T-cccccccccccc/summary.md 2>&1); RC=$?
printf '# H\n\n## Hub Settings\n\n- **Hub structure version:** 12.0\n' > "$PH/AGENTS.md"
[ "$RC" != 0 ] && printf '%s' "$OUT" | grep -qF "Branch: is empty" \
  && echo "PASS close-check: an exported CDPATH does not hide the docs dir" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: an exported CDPATH does not hide the docs dir ($OUT)"; FAIL=$((FAIL+1)); }
OUT=$(DOCS_LOST=1 ../close-check.sh "$CP" 2>&1); RC=$?
[ "$RC" = 0 ] && printf '%s' "$OUT" | grep -qF "no docs layout above" \
  && echo "PASS close-check: an inherited DOCS_LOST does not change the note" && PASS=$((PASS+1)) \
  || { echo "FAIL close-check: an inherited DOCS_LOST does not change the note ($OUT)"; FAIL=$((FAIL+1)); }

# --- spawn-git-guard ---
# CALIBRATED fail-closed (revised on live payloads 2026-08-26, RE-CALIBRATED
# 2026-08-31 on harness claude-code_2-1-251). Measured payloads, both captured live:
#   main driver (background job) -> agent_type='claude',          agent_id ABSENT
#   sub-agent (general-purpose)  -> agent_type='general-purpose', agent_id PRESENT
# So .agent_type is stamped on the MAIN DRIVER too and proves nothing; the witness is
# .agent_id. The 2026-08-26 rule tested agent_type presence and therefore denied every
# background-job driver its own promotion commit -- ALLOW_TYPED_NOID below pins that
# regression. Main is recognized by the absence of an identity ID plus the calibrated
# harness signature (AI_AGENT=claude-code_*). No identity AND no recognized signature
# denies loudly. Tests pin the env explicitly: the suite itself runs under a live harness
# whose AI_AGENT must not leak in.
pay() { jq -n --arg c "$1" '{tool_input:{command:$c}}'; }
paya() { jq -n --arg c "$1" --arg a "$2" '{tool_input:{command:$c},agent_type:$a}'; }
payi() { jq -n --arg c "$1" --arg a "$2" --arg i "$3" '{tool_input:{command:$c},agent_type:$a,agent_id:$i}'; }
DENY=$(pay "git commit -m x" | env -u AI_AGENT CLAUDE_SUBAGENT=1 ../spawn-git-guard.sh)
ALLOW_MAIN=$(pay "git commit -m x" | env -u CLAUDE_SUBAGENT AI_AGENT=claude-code_2-1-241_harness ../spawn-git-guard.sh); RC_MAIN=$?
DENY_TYPED=$(payi "git commit -m x" general-purpose a78dccb188880142b | env -u CLAUDE_SUBAGENT AI_AGENT=claude-code_2-1-241_harness ../spawn-git-guard.sh)
# The real background-driver payload shape -- a type, no ID. Must be ALLOWED (2026-08-31).
ALLOW_TYPED_NOID=$(paya "git commit -m x" claude | env -u CLAUDE_SUBAGENT AI_AGENT=claude-code_2-1-251_agent ../spawn-git-guard.sh); RC_TYPED_NOID=$?
DENY_NOID=$(pay "git commit -m x" | env -u AI_AGENT -u CLAUDE_SUBAGENT ../spawn-git-guard.sh)
ALLOW_NOID_READ=$(pay "git status" | env -u AI_AGENT -u CLAUDE_SUBAGENT ../spawn-git-guard.sh); RC_NOID=$?
ALLOW_READ=$(pay "git status" | env -u AI_AGENT CLAUDE_SUBAGENT=1 ../spawn-git-guard.sh); RC_READ=$?
# Sub-agent decision assertions, driven end to end (a malformed payload fails open silently,
# so every one of these parses the emitted JSON rather than trusting a non-empty string).
gdeny() { local name="$1" out
  out=$(pay "$2" | env -u AI_AGENT CLAUDE_SUBAGENT=1 ../spawn-git-guard.sh)
  if [ -n "$out" ] && printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1
  then echo "PASS spawn-git-guard: $name"; PASS=$((PASS+1))
  else echo "FAIL spawn-git-guard: $name"; FAIL=$((FAIL+1)); fi }
gallow() { local name="$1" out rc
  out=$(pay "$2" | env -u AI_AGENT CLAUDE_SUBAGENT=1 ../spawn-git-guard.sh); rc=$?
  if [ -z "$out" ] && [ "$rc" -eq 0 ]
  then echo "PASS spawn-git-guard: $name"; PASS=$((PASS+1))
  else echo "FAIL spawn-git-guard: $name"; FAIL=$((FAIL+1)); fi }
t "spawn-git-guard: jq present (without it every allow assertion is vacuous)" command -v jq
[ -n "$DENY" ] && printf '%s' "$DENY" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null \
  && echo "PASS spawn-git-guard: subagent git commit denied (valid JSON)" && PASS=$((PASS+1)) \
  || { echo "FAIL spawn-git-guard: subagent git commit denied"; FAIL=$((FAIL+1)); }
[ -z "$ALLOW_MAIN" ] && [ "$RC_MAIN" -eq 0 ] && echo "PASS spawn-git-guard: calibrated main (no field + signature) allowed" && PASS=$((PASS+1)) || { echo "FAIL spawn-git-guard: calibrated main (no field + signature) allowed"; FAIL=$((FAIL+1)); }
[ -n "$DENY_TYPED" ] && printf '%s' "$DENY_TYPED" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null \
  && echo "PASS spawn-git-guard: agent_id present denies even with signature" && PASS=$((PASS+1)) \
  || { echo "FAIL spawn-git-guard: agent_id present denies even with signature"; FAIL=$((FAIL+1)); }
[ -z "$ALLOW_TYPED_NOID" ] && [ "$RC_TYPED_NOID" -eq 0 ] && echo "PASS spawn-git-guard: background driver (agent_type, no agent_id) allowed" && PASS=$((PASS+1)) || { echo "FAIL spawn-git-guard: background driver (agent_type, no agent_id) allowed"; FAIL=$((FAIL+1)); }
[ -n "$DENY_NOID" ] && printf '%s' "$DENY_NOID" | grep -q 'cannot determine agent identity' \
  && echo "PASS spawn-git-guard: unrecognized harness fails closed" && PASS=$((PASS+1)) \
  || { echo "FAIL spawn-git-guard: unrecognized harness fails closed"; FAIL=$((FAIL+1)); }
[ -z "$ALLOW_NOID_READ" ] && [ "$RC_NOID" -eq 0 ] && echo "PASS spawn-git-guard: unrecognized harness + read-only git allowed" && PASS=$((PASS+1)) || { echo "FAIL spawn-git-guard: unrecognized harness + read-only git allowed"; FAIL=$((FAIL+1)); }
[ -z "$ALLOW_READ" ] && [ "$RC_READ" -eq 0 ] && echo "PASS spawn-git-guard: subagent read-only git allowed" && PASS=$((PASS+1)) || { echo "FAIL spawn-git-guard: subagent read-only git allowed"; FAIL=$((FAIL+1)); }
# The anchor is a rejected-character-class guard: one fixture per class it rejects, and the
# construct varied in position, not one fixture per construct.
# A delimiter allow-list omitting '(' and the backtick is exactly how $(git commit) evaded
# this hook.
gdeny  "command substitution denied"              '$(git commit -m x)'
gdeny  "backtick substitution denied"             '`git push`'
gdeny  "brace group denied"                       '{git reset;}'
gdeny  "substitution mid-command denied"          'echo $(git checkout main)'
gdeny  "absolute-path git denied"                 '/usr/bin/git commit -m x'
gallow "alnum before git is not git"              'legit commit here'
gallow "hyphen before git is not git"             'run-git commit here'
gallow "underscore before git is not git"         'my_git commit here'
gallow "dot before git is not git"                'ls repo.git commit'
# worktree is discriminated PER OCCURRENCE, not by a subcommand alternation. An alternation
# denies only the adjacent unquoted form, so `git worktree "add"` and a line-continued
# `git worktree \<newline> add` passed it while the undiscriminated verb had caught both.
# Neither has a fixture here, and neither should: each yields the same matched occurrence as
# `bare worktree denied` below, so both flip under that one assertion's mutation and a second
# spelling would pin nothing more. The differential, not a fixture, is what sees that class.
gallow "read-only worktree list allowed"          'git worktree list'
gallow "worktree list in a substitution allowed"  'x=$(git worktree list)'
gdeny  "worktree add denied"                      'git worktree add ../w b'
gdeny  "bare worktree denied"                     'git worktree'
gdeny  "subcommand merely prefixed list denied"   'git worktree listing'
gdeny  "worktree list beside a mutation denied"   'git worktree list && git worktree add x'
gdeny  "hyphenated worktree token denied"         'git worktree list-add'
gdeny  "flag-position trick denied"               'cd /tmp && git -C /x rebase main'
gdeny  "flag before the verb denied"              'git --no-pager commit -m x'
# `worktree` needs a word boundary: without it a -C argument whose first characters are
# literally `worktree` is read as the subcommand and a read-only command is denied. Only a
# leading match triggers it -- `.claude/worktrees/x` never did -- so one fixture pins it; a
# second spelling would flip under the same single mutation and pin nothing more.
gallow "path beginning worktree is not the verb"  'git -C worktrees/hub status'
# clean/restore/tag are denied whole, like stash: `git clean -fd` destroys work, and the
# read-only `git tag` listing and `git clean -n` are denied with them by that same rule.
gdeny  "clean denied"                             'git clean -fd'
gdeny  "restore denied"                           'git restore f'
gdeny  "tag delete denied"                        'git tag -d v1'
gdeny  "tag create denied"                        'git tag v1'
gdeny  "tag listing denied"                       'git tag'
# Trailing boundary: `\b` treats '-' as a boundary, so every deny-listed verb also matched
# its hyphenated plumbing namesake and a sub-agent's ancestry read was denied as a state
# change (observed 2026-09-10). None of these writes a ref. One fixture per verb that HAS a
# hyphenated namesake -- a spelling that shares a verb pins nothing more.
gallow "merge-base is not merge"                  'git merge-base --is-ancestor a b'
gallow "merge-tree is not merge"                  'git merge-tree a b'
gallow "commit-tree is not commit"                'git commit-tree x'
gallow "checkout-index is not checkout"           'git checkout-index -a'
# ...and the boundary must not swallow the verb itself: the verb followed by a character the
# class DOES admit still denies (the narrowing-drops-denials direction).
gdeny  "verb before a separator still denies"     'git merge;'
gdeny  "verb at end of string still denies"       'git merge'
# One fixture per deny-listed verb. A mutation dropping a verb's alternative must fail an
# assertion named after THAT verb: push/rebase/reset/checkout were killed only by the anchor
# and flag-group fixtures above that happen to use them, and merge/switch/add/rm/mv/stash/
# cherry-pick/am/revert/branch were pinned by nothing at all (measured at 0e7cd31 by dropping
# each alternative in turn against a green suite). commit is pinned by $DENY above.
gdeny  "push denied"                              'git push origin main'
gdeny  "rebase denied"                            'git rebase origin/main'
gdeny  "reset denied"                             'git reset --hard HEAD~1'
gdeny  "checkout denied"                          'git checkout -b new'
gdeny  "merge denied"                             'git merge origin/main'
gdeny  "switch denied"                            'git switch main'
gdeny  "add denied"                               'git add -A'
gdeny  "rm denied"                                'git rm f'
gdeny  "mv denied"                                'git mv a b'
gdeny  "stash denied"                             'git stash push -m x'
gdeny  "cherry-pick denied"                       'git cherry-pick abc123'
gdeny  "am denied"                                'git am /tmp/p.mbox'
gdeny  "revert denied"                            'git revert HEAD'
# The 2026-09-15 row. Every one of these measured ALLOW before it was added, and `pull` is
# the one that matters most: it merges into the current branch, strictly worse than the
# `merge` beside it that was denied all along. One fixture per alternative, same rule as the
# row above -- a mutation dropping an alternative must fail the assertion named after it.
gdeny  "pull denied"                              'git pull --rebase origin main'
gdeny  "fetch denied"                             'git fetch origin main:main'
gdeny  "update-ref denied"                        'git update-ref refs/heads/main abc123'
gdeny  "symbolic-ref denied"                      'git symbolic-ref HEAD refs/heads/x'
gdeny  "bisect denied"                            'git bisect start'
gdeny  "replace denied"                           'git replace a b'
gdeny  "filter-branch denied"                     'git filter-branch --tree-filter x HEAD'
gdeny  "notes denied"                             'git notes add -m x'
gdeny  "reflog denied"                            'git reflog expire --expire=now --all'
gdeny  "update-index denied"                      'git update-index --assume-unchanged f'
gdeny  "read-tree denied"                         'git read-tree HEAD'
# ...and the hyphenated read-only near-misses the new alternatives sit next to. The two are
# held by DIFFERENT halves of the pattern, measured: `fetch-pack` passes only because END
# excludes '-' (restoring \b denies it), while `request-pull` is held by the LEADING anchor,
# which rejects the '-' before `pull` and so survives an END mutation untouched.
gallow "request-pull is not pull"                 'git request-pull v1.0 origin'
gallow "fetch-pack is not fetch"                  'git fetch-pack origin'
# Deliberately out of scope, and asserted so the line is a decision rather than an oversight:
# worktree-file writes are what sub-agents are FOR, and config / object-store / nested-
# checkout verbs are a different boundary than the spawn contract draws.
gallow "apply writes worktree files only"         'git apply p.patch'
gallow "config is not a ref write"                'git config --get user.name'
gallow "gc is not a ref write"                    'git gc --prune=now'
gallow "submodule is a nested checkout"           'git submodule status'
# The header's whole-verb rule, where the verb has a genuinely read-only form: these deny
# today under the same alternative as their mutating siblings, and they are what would flip
# first if a verb were ever discriminated the way worktree is.
gdeny  "dry-run add denied"                       'git add -n .'
gdeny  "stash listing denied"                     'git stash list'
# branch is denied WHOLE as of 2026-09-02. Of these five, `-d old` is the regression witness:
# the old `branch[[:space:]]+-[dDmM]` clause caught the four short flags (-d/-D/-m/-M) and a
# widening must not lose them. The other four fixtures passed that clause (measured):
# `--delete` is `-d`'s long spelling, `-C` is the copy flag, `newname` is the shape no
# flag-based clause can reach at all, and the bare listing is the accepted collateral of
# denying a verb whole. Those four are one mutation class -- kept as the named forms that
# clause let through, not because each pins a clause of its own.
gdeny  "branch delete short flag denied"          'git branch -d old'
gdeny  "branch delete long flag denied"           'git branch --delete old'
gdeny  "branch copy denied"                       'git branch -C a b'
gdeny  "branch create without a flag denied"      'git branch newname'
gdeny  "branch listing denied"                    'git branch'
# The `\b` closing the verb group, pinned the way the worktree literal's is: a deny-listed
# verb that is only the prefix of a longer token is not that verb. Without this the blind
# mutation sweep reports dropping the `\b` as an equivalent mutant -- no fixture could tell.
gallow "verb as a prefix of a longer word allowed" 'git addendum'

# --- budget-check ---
REG="$W/registry.md"; printf '### ok line\n' > "$REG"
t  "budget-check: short registry passes"           ../budget-check.sh --registry "$REG"
python3 -c "print('x'*600)" >> "$REG"
tf "budget-check: 600-char registry line fires"    ../budget-check.sh --registry "$REG"
t  "budget-check: live corpus within caps"         ../budget-check.sh --corpus ../..
tf "budget-check: a dir with no corpus is error"   ../budget-check.sh --corpus "$W"
# The grammar is per logical bullet: a narrative bullet wrapped across short physical lines
# is exactly the shape the 147KB registry used, and it passed the physical-line check.
WRAP="$W/wrapped.md"; { echo "### entry"; echo -n "- Scope: "; } > "$WRAP"
python3 -c "print(('lorem ipsum dolor sit amet '*5).strip())" >> "$WRAP"
for _ in 1 2 3 4 5 6 7 8; do python3 -c "print(('lorem ipsum dolor sit amet '*5).strip())" >> "$WRAP"; done
awk 'length > 500 {bad=1} END {exit bad?1:0}' "$WRAP" \
  && echo "PASS budget-check: wrapped fixture has no long physical line" && PASS=$((PASS+1)) \
  || { echo "FAIL budget-check: wrapped fixture has no long physical line"; FAIL=$((FAIL+1)); }
tf "budget-check: wrapped 1000-char bullet fires"  ../budget-check.sh --registry "$WRAP"
SHORTWRAP="$W/shortwrap.md"; printf '### entry\n- Scope: area — kw\n  continued here\n\n- Owner: t\n' > "$SHORTWRAP"
t  "budget-check: short wrapped bullet passes"     ../budget-check.sh --registry "$SHORTWRAP"

# --corpus planted violations, on a synthetic template root: every capped file exists and is
# empty, so 0 words clears every cap and only the planted file can fail. Planting against the
# live repo would mean editing the deployed corpus.
TPL="$W/tpl"; TRU="$TPL/plugins/rig"
mkdir -p "$TRU/core" "$TRU/mechanics"; touch "$TRU/always-on.md"
for f in loop review git delegation knowledge; do touch "$TRU/core/$f.md"; done
for f in ids features hub hub-migration external-docs registry config; do touch "$TRU/mechanics/$f.md"; done
for verb in work task task-draft task-done task-abandon from-feature-step \
            feature-kickoff feature-status hub-bootstrap hub-attach-repo hub-sync \
            docs-audit docs-repair docs-bootstrap project-bootstrap externalize internalize; do
  mkdir -p "$TRU/skills/$verb"; touch "$TRU/skills/$verb/SKILL.md"
done
t  "budget-check: synthetic corpus fixture passes"  ../budget-check.sh --corpus "$TPL"
python3 -c "print('word '*451)" > "$TRU/always-on.md"
tf "budget-check: over-cap always-on.md fires"      ../budget-check.sh --corpus "$TPL"
rm "$TRU/always-on.md"
tf "budget-check: missing always-on.md fires"       ../budget-check.sh --corpus "$TPL"
touch "$TRU/always-on.md"
# --memory planted violations, on a synthetic memory directory: CLAUDE.md and one scoped rule.
MEM="$W/mem"; mkdir -p "$MEM/rules"; printf -- '- a short preference\n' > "$MEM/CLAUDE.md"
printf -- '---\npaths:\n  - "**/*.ts"\n---\n\n- a short rule\n' > "$MEM/rules/code.md"
t  "budget-check: synthetic memory fixture passes"  ../budget-check.sh --memory "$MEM"
python3 -c "print('word '*301)" >> "$MEM/CLAUDE.md"
tf "budget-check: over-cap memory CLAUDE.md fires"  ../budget-check.sh --memory "$MEM"
rm "$MEM/CLAUDE.md"
tf "budget-check: missing memory CLAUDE.md fires"   ../budget-check.sh --memory "$MEM"
printf -- '- a short preference\n' > "$MEM/CLAUDE.md"
python3 -c "print('word '*301)" >> "$MEM/rules/code.md"
tf "budget-check: over-cap rule file fires"         ../budget-check.sh --memory "$MEM"
# The glob must cap every rule, not just the one that happens to be called code.md.
printf -- '---\npaths:\n  - "**/*.ts"\n---\n\n- a short rule\n' > "$MEM/rules/code.md"
python3 -c "print('word '*301)" > "$MEM/rules/second.md"
tf "budget-check: a second over-cap rule fires"     ../budget-check.sh --memory "$MEM"
rm "$MEM/rules/second.md"
t  "budget-check: fixture passes once the rule is trimmed" ../budget-check.sh --memory "$MEM"
# Scoping is invisible to the word cap: an unscoped rule is always-loaded context in every
# session in every project, which is the weight rules/ exists to remove. Each planted
# case is under the cap, so only the paths: check can fail it.
SCOPED='---\npaths:\n  - "**/*.ts"\n---\n\n- a short rule\n'
printf -- "$SCOPED" > "$MEM/rules/code.md"
t  "budget-check: scoped rule passes"               ../budget-check.sh --memory "$MEM"
printf -- '# a rule with no frontmatter at all\n' > "$MEM/rules/unscoped.md"
tf "budget-check: rule with no frontmatter fires"   ../budget-check.sh --memory "$MEM"
printf -- '---\ndescription: something\n---\n\n- a short rule\n' > "$MEM/rules/unscoped.md"
tf "budget-check: frontmatter without paths: fires" ../budget-check.sh --memory "$MEM"
# `paths:` below the closing --- is body text, not frontmatter, and does not scope the rule.
printf -- '---\ndescription: something\n---\n\npaths: not frontmatter here\n' > "$MEM/rules/unscoped.md"
tf "budget-check: paths: in the body fires"         ../budget-check.sh --memory "$MEM"
printf -- "$SCOPED" > "$MEM/rules/unscoped.md"
t  "budget-check: fixture passes once the rule is scoped" ../budget-check.sh --memory "$MEM"
rm "$MEM/rules/unscoped.md"
# A deleted rules/ must fail loudly: the directory is named explicitly, so absence means the
# deployment that reads it now points at nothing.
rm -rf "$MEM/rules"
tf "budget-check: missing rules/ fires"             ../budget-check.sh --memory "$MEM"

# --hub planted violations, on a synthetic hub root: the tier files are empty, so 0 words
# clears both caps and only the planted file can fail. The live hubs are not the fixture —
# they are different repos, and their files move with every repo guide edit.
HUB="$W/hubtier"; mkdir -p "$HUB/specs/repo-docs/r1/tasks" "$HUB/specs/features" "$HUB/repos/aclone"
touch "$HUB/AGENTS.md" "$HUB/specs/AGENTS.md" "$HUB/specs/features/AGENTS.md" \
      "$HUB/specs/repo-docs/r1/AGENTS.md" "$HUB/specs/repo-docs/r1/tasks/AGENTS.md"
t  "budget-check: synthetic hub fixture passes"     ../budget-check.sh --hub "$HUB"
# The root file enters the walk by its own printf, not the find over specs/, so its cap is
# reached by a separate path and needs its own planted violation.
python3 -c "print('word '*900)" > "$HUB/AGENTS.md"
t  "budget-check: hub root AGENTS.md at its cap passes" ../budget-check.sh --hub "$HUB"
python3 -c "print('word '*901)" > "$HUB/AGENTS.md"
tf "budget-check: over-cap hub root AGENTS.md fires" ../budget-check.sh --hub "$HUB"
../budget-check.sh --hub "$HUB" 2>&1 | grep -qxF "budget-check: FAIL — AGENTS.md is 901 words (hub tier cap 900)" \
  && echo "PASS budget-check: hub root finding names its cap" && PASS=$((PASS+1)) \
  || { echo "FAIL budget-check: hub root finding names its cap"; FAIL=$((FAIL+1)); }
: > "$HUB/AGENTS.md"
python3 -c "print('word '*901)" > "$HUB/specs/AGENTS.md"
tf "budget-check: over-cap hub tier file fires"     ../budget-check.sh --hub "$HUB"
../budget-check.sh --hub "$HUB" 2>&1 | grep -qF "specs/AGENTS.md is 901 words (hub tier cap 900)" \
  && echo "PASS budget-check: hub tier finding names its cap" && PASS=$((PASS+1)) \
  || { echo "FAIL budget-check: hub tier finding names its cap"; FAIL=$((FAIL+1)); }
# The glob must cap every tier file at any depth, not just the one the fixture seeds.
: > "$HUB/specs/AGENTS.md"
python3 -c "print('word '*901)" > "$HUB/specs/features/AGENTS.md"
tf "budget-check: a second, deeper hub tier file fires" ../budget-check.sh --hub "$HUB"
: > "$HUB/specs/features/AGENTS.md"
# specs/repo-docs/ carries the looser repo guide cap, at the repo's own guide and at any
# subfolder guide below it: 1800 is the last passing count, 1801 the first failing one.
python3 -c "print('word '*901)" > "$HUB/specs/repo-docs/r1/AGENTS.md"
t  "budget-check: repo guide over the hub cap passes" ../budget-check.sh --hub "$HUB"
python3 -c "print('word '*1800)" > "$HUB/specs/repo-docs/r1/AGENTS.md"
t  "budget-check: repo guide at its cap passes"     ../budget-check.sh --hub "$HUB"
python3 -c "print('word '*1801)" > "$HUB/specs/repo-docs/r1/AGENTS.md"
tf "budget-check: over-cap repo guide fires"        ../budget-check.sh --hub "$HUB"
../budget-check.sh --hub "$HUB" 2>&1 | grep -qF "specs/repo-docs/r1/AGENTS.md is 1801 words (repo guide cap 1800)" \
  && echo "PASS budget-check: repo guide finding names its cap" && PASS=$((PASS+1)) \
  || { echo "FAIL budget-check: repo guide finding names its cap"; FAIL=$((FAIL+1)); }
: > "$HUB/specs/repo-docs/r1/AGENTS.md"
python3 -c "print('word '*901)" > "$HUB/specs/repo-docs/r1/tasks/AGENTS.md"
t  "budget-check: repo subfolder guide over the hub cap passes" ../budget-check.sh --hub "$HUB"
python3 -c "print('word '*1801)" > "$HUB/specs/repo-docs/r1/tasks/AGENTS.md"
tf "budget-check: over-cap repo subfolder guide fires" ../budget-check.sh --hub "$HUB"
: > "$HUB/specs/repo-docs/r1/tasks/AGENTS.md"
# specs/repo-docs/AGENTS.md is the area guide, not a repo's guide: it keeps the hub cap.
python3 -c "print('word '*901)" > "$HUB/specs/repo-docs/AGENTS.md"
tf "budget-check: over-cap repo-docs area guide fires" ../budget-check.sh --hub "$HUB"
rm "$HUB/specs/repo-docs/AGENTS.md"
t  "budget-check: hub fixture passes once trimmed"  ../budget-check.sh --hub "$HUB"
# repos/ holds separate repos under their own policy (--corpus). A fat AGENTS.md in a clone
# must not fail the hub, or every hub check would depend on unrelated repos' contents.
python3 -c "print('word '*901)" > "$HUB/repos/aclone/AGENTS.md"
t  "budget-check: over-cap file in repos/ is pruned" ../budget-check.sh --hub "$HUB"
# A sibling hub worktree under .claude/worktrees/<name>/ is an entire hub tree belonging to
# another session. A blanket find reports its files as violations of the tree being checked,
# which is why the walk is an allow-list (root file + specs/) rather than tree-minus-repos.
mkdir -p "$HUB/.claude/worktrees/wt1/specs"
python3 -c "print('word '*901)" > "$HUB/.claude/worktrees/wt1/specs/AGENTS.md"
python3 -c "print('word '*901)" > "$HUB/.claude/worktrees/wt1/AGENTS.md"
t  "budget-check: another session's worktree is out of scope" ../budget-check.sh --hub "$HUB"
# specs/epics/<FEAT-ID>/ is gitignored ephemera and out of scope, but specs/epics/AGENTS.md is
# itself a committed tier guide and must stay capped — the prune must not swallow it.
mkdir -p "$HUB/specs/epics/$IDF-aaaaaaaaaaaa"
python3 -c "print('word '*901)" > "$HUB/specs/epics/$IDF-aaaaaaaaaaaa/AGENTS.md"
t  "budget-check: epics/<FEAT-ID>/ ephemera is pruned"  ../budget-check.sh --hub "$HUB"
python3 -c "print('word '*901)" > "$HUB/specs/epics/AGENTS.md"
tf "budget-check: over-cap epics tier guide still fires" ../budget-check.sh --hub "$HUB"
rm -rf "$HUB/specs/epics" "$HUB/.claude"
# -path takes a glob, so a hub root holding [ ] ? or * must not be read as a pattern: a
# character class matches nothing and the prune silently stops pruning. Bracket, not star —
# a literal * or ? in the path would also glob against real siblings when unquoted.
MHUB="$W/m[e]ta hub"; mkdir -p "$MHUB/specs/epics/$IDF-aaaaaaaaaaaa"
touch "$MHUB/AGENTS.md" "$MHUB/specs/AGENTS.md"
python3 -c "print('word '*901)" > "$MHUB/specs/epics/$IDF-aaaaaaaaaaaa/AGENTS.md"
t  "budget-check: epics prune survives a metachar hub path" ../budget-check.sh --hub "$MHUB"
python3 -c "print('word '*901)" > "$MHUB/specs/AGENTS.md"
tf "budget-check: metachar hub path still caps its tier"    ../budget-check.sh --hub "$MHUB"
# A missing hub root AGENTS.md fails loudly: it is the file that loads on every session.
rm "$HUB/AGENTS.md"
tf "budget-check: missing hub root AGENTS.md fires" ../budget-check.sh --hub "$HUB"
# Not a hub at all must be "cannot run" (2), never a silent pass. Asserted on the exact code:
# tf only proves nonzero, which a cap violation (1) would satisfy too.
# No live-hub case here on purpose: a corpus checkout need not sit inside a hub, so a
# test against a real hub tree would fail in a checkout that sits outside a hub.
NOTHUB="$W/nothub"; mkdir -p "$NOTHUB"
../budget-check.sh --hub "$NOTHUB" >/dev/null 2>&1; RC=$?
[ "$RC" -eq 2 ] \
  && echo "PASS budget-check: non-hub root exits 2 (cannot run)" && PASS=$((PASS+1)) \
  || { echo "FAIL budget-check: non-hub root exits 2 (cannot run) — got $RC"; FAIL=$((FAIL+1)); }

# --- backlog ---
H="$W/hub"; mkdir -p "$H/specs/repo-docs/r1/tasks/T-aaaaaaaaaaaa"
cat > "$H/specs/repo-docs/r1/tasks/T-aaaaaaaaaaaa/summary.md" << 'MD'
---
ID: T-aaaaaaaaaaaa
Slug: fixture-task
Scope: area — kw
Status: done
---
## Deferred
- [open] still to do
- [closed] already handled
MD
../backlog.sh "$H" >/dev/null
grep -q 'still to do' "$H/specs/backlog.md" && ! grep -q 'already handled' "$H/specs/backlog.md" \
  && echo "PASS backlog: open items indexed, closed excluded" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: open items indexed, closed excluded"; FAIL=$((FAIL+1)); }
t  "backlog: --check current passes"               ../backlog.sh "$H" --check
# Item text is data, not a format string: a literal \n inside an item must survive the
# index byte-for-byte (echo under xpg_echo shells expanded it — found live).
printf '%s\n' '- [open] A lone backslash-n like \n stays literal in the index.' >> "$H/specs/repo-docs/r1/tasks/T-aaaaaaaaaaaa/summary.md"
../backlog.sh "$H" >/dev/null
grep -qF 'like \n stays literal' "$H/specs/backlog.md" \
  && echo "PASS backlog: backslash sequences in items survive verbatim" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: backslash sequences in items survive verbatim"; FAIL=$((FAIL+1)); }
# A wrapped open item is truncated mid-sentence by the index; core/loop.md requires the
# first line to stand alone, and the tool must say so rather than mangle it silently.
WRAPDIR="$H/specs/repo-docs/r1/tasks/T-bbbbbbbbbbbb"; mkdir -p "$WRAPDIR"
cat > "$WRAPDIR/summary.md" << 'MD'
---
ID: T-bbbbbbbbbbbb
Slug: wrapped-task
Scope: area — kw
Status: done
---
## Deferred
- [open] The Makefile test target still runs python3 -m pytest, which disagrees with
  the recorded TEST_CMD and fails on machines without a system pytest.
MD
../backlog.sh "$H" 2>"$W/backlog.err" >/dev/null
grep -q 'not self-contained' "$W/backlog.err" \
  && echo "PASS backlog: truncated first line reported" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: truncated first line reported"; FAIL=$((FAIL+1)); }
# The DOCUMENTED shape — self-contained first line + detail on continuation lines —
# must NOT warn: a warning firing on the correct shape gets ignored (B2–B5 §15).
cat > "$WRAPDIR/summary.md" << 'MD'
---
ID: T-bbbbbbbbbbbb
Slug: wrapped-task
Scope: area — kw
Status: done
---
## Deferred
- [open] **Return OAuth errors to the originating service.**
  Needs a validated redirect target on the error path.
MD
../backlog.sh "$H" 2>"$W/backlog.err" >/dev/null
[ ! -s "$W/backlog.err" ] \
  && echo "PASS backlog: documented continuation shape does not warn" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: documented continuation shape does not warn"; FAIL=$((FAIL+1)); }
rm -rf "$WRAPDIR"; ../backlog.sh "$H" >/dev/null 2>&1
echo "- [open] A new self-contained item." >> "$H/specs/repo-docs/r1/tasks/T-aaaaaaaaaaaa/summary.md"
tf "backlog: --check stale fires"                  ../backlog.sh "$H" --check
# A self-containment violation FAILS --check (rebuild still only warns) —
# a warning inside a tool that exits 0 is how 15 of them accumulated.
mkdir -p "$WRAPDIR"
cat > "$WRAPDIR/summary.md" << 'MD'
---
ID: T-bbbbbbbbbbbb
Slug: wrapped-task
Scope: area — kw
Status: done
---
## Deferred
- [open] This first line breaks mid-sentence and the rest of it sits on
  a continuation line the index never carries.
MD
t  "backlog: rebuild with violation still succeeds" ../backlog.sh "$H"
tf "backlog: --check fires on self-containment violation" ../backlog.sh "$H" --check
../backlog.sh "$H" --check 2>&1 | grep -q 'without a self-contained first line' \
  && echo "PASS backlog: --check names the violation class" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: --check names the violation class"; FAIL=$((FAIL+1)); }
rm -rf "$WRAPDIR"; ../backlog.sh "$H" >/dev/null 2>&1
# A status outside [open]/[closed] is silent loss, not a cosmetic nag: the index matches
# `^- [open]` literally, so a genuinely open item tagged `[done]` (the word the frontmatter
# `Status:` field uses) never reaches specs/backlog.md and close-check.sh at Close is its
# only reader. It must surface at every rebuild — one task carried 11 of them
# across 8 sessions with every phase green.
TAGDIR="$H/specs/repo-docs/r1/tasks/T-cccccccccccc"; mkdir -p "$TAGDIR"
cat > "$TAGDIR/summary.md" << 'MD'
---
ID: T-cccccccccccc
Slug: mistyped-status-task
Scope: area — kw
Status: done
---
## Deferred
- [done] The retry budget is still hard-coded in the client.
- untagged bullet that carries no status at all.
MD
../backlog.sh "$H" 2>"$W/backlog.err" >/dev/null
grep -q 'deferred status \[done\] is outside the vocabulary' "$W/backlog.err" \
  && echo "PASS backlog: mistyped status warns at rebuild, naming the tag" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: mistyped status warns at rebuild, naming the tag"; FAIL=$((FAIL+1)); }
grep -q 'deferred status (no status tag)' "$W/backlog.err" \
  && echo "PASS backlog: untagged deferred bullet warns too" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: untagged deferred bullet warns too"; FAIL=$((FAIL+1)); }
grep -q 'summary.md:8: deferred status \[done\]' "$W/backlog.err" \
  && echo "PASS backlog: vocabulary warning names the line" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: vocabulary warning names the line"; FAIL=$((FAIL+1)); }
t  "backlog: rebuild with a mistyped status still succeeds" ../backlog.sh "$H"
tf "backlog: --check fires on a status outside the vocabulary" ../backlog.sh "$H" --check
../backlog.sh "$H" --check 2>&1 | grep -q 'with a status outside \[open\]/\[closed\]' \
  && echo "PASS backlog: --check names the vocabulary violation class" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: --check names the vocabulary violation class"; FAIL=$((FAIL+1)); }
rm -rf "$TAGDIR"; ../backlog.sh "$H" >/dev/null 2>&1
# The current vocabulary must stay silent — a warning that fires on the correct shape gets
# ignored, taking the genuine case with it (core-design principle 10).
mkdir -p "$TAGDIR-ok"
cat > "$TAGDIR-ok/summary.md" << 'MD'
---
ID: T-dddddddddddd
Slug: current-vocabulary-task
Scope: area — kw
Status: done
---
## Deferred
- [open] A self-contained open item.
- [closed] A self-contained closed item.
  Detail on a continuation line, and a nested bullet:
  - a nested bullet with no status tag
MD
../backlog.sh "$H" 2>"$W/backlog.err" >/dev/null
[ ! -s "$W/backlog.err" ] \
  && echo "PASS backlog: current vocabulary stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: current vocabulary stays silent"; FAIL=$((FAIL+1)); }
t  "backlog: --check passes on the current vocabulary"  ../backlog.sh "$H" --check
rm -rf "$TAGDIR-ok"; ../backlog.sh "$H" >/dev/null 2>&1
# Summaries are read from the committed tree, not the working tree: the hub's main
# checkout is shared across sessions, and a rebuild there once carried another session's
# uncommitted deferred item into a pushed index its committed sources do not produce
# (found live). The non-git fixture hub above exercises the working-tree fallback, which
# must announce itself — on stdout: stderr stays violations-only.
../backlog.sh "$H" 2>/dev/null | grep -q 'NOTE — no committed tree' \
  && echo "PASS backlog: non-git hub falls back to working tree with a NOTE" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: non-git hub falls back to working tree with a NOTE"; FAIL=$((FAIL+1)); }
GH="$W/hub-git"; GTASK="$GH/specs/repo-docs/r1/tasks/T-eeeeeeeeeeee"; mkdir -p "$GTASK"
cat > "$GTASK/summary.md" << 'MD'
---
ID: T-eeeeeeeeeeee
Slug: committed-task
Scope: area — kw
Status: done
---
## Deferred
- [open] Committed item still to do.
MD
git -C "$GH" init -q
git -C "$GH" add -A
git -C "$GH" -c user.name=t -c user.email=t@t commit -qm fixture
echo '- [open] Dirty item from another session.' >> "$GTASK/summary.md"
GNEW="$GH/specs/repo-docs/r1/tasks/T-ffffffffffff"; mkdir -p "$GNEW"
cat > "$GNEW/summary.md" << 'MD'
---
ID: T-ffffffffffff
Slug: untracked-task
Scope: area — kw
Status: done
---
## Deferred
- [open] Untracked item from an uncommitted task dir.
MD
../backlog.sh "$GH" 2>"$W/backlog.err" >"$W/backlog.out"
grep -q 'Committed item' "$GH/specs/backlog.md" \
  && ! grep -q 'Dirty item' "$GH/specs/backlog.md" \
  && ! grep -q 'Untracked item' "$GH/specs/backlog.md" \
  && echo "PASS backlog: uncommitted summary edits are not indexed" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: uncommitted summary edits are not indexed"; FAIL=$((FAIL+1)); }
[ ! -s "$W/backlog.err" ] && ! grep -q 'NOTE' "$W/backlog.out" \
  && echo "PASS backlog: git hub rebuild warns nothing, emits no fallback NOTE" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: git hub rebuild warns nothing, emits no fallback NOTE"; FAIL=$((FAIL+1)); }
# A dirty working tree must not make the just-rebuilt index look stale either: --check
# derives from HEAD, so it stays OK until the summary edit is actually committed.
t  "backlog: --check passes over dirty summaries"   ../backlog.sh "$GH" --check
git -C "$GH" add -A
git -C "$GH" -c user.name=t -c user.email=t@t commit -qm dirty-now-committed
tf "backlog: --check stale once the edit is committed" ../backlog.sh "$GH" --check
../backlog.sh "$GH" >/dev/null
grep -q 'Dirty item' "$GH/specs/backlog.md" && grep -q 'Untracked item' "$GH/specs/backlog.md" \
  && echo "PASS backlog: committed edits reach the index on rebuild" && PASS=$((PASS+1)) \
  || { echo "FAIL backlog: committed edits reach the index on rebuild"; FAIL=$((FAIL+1)); }

# --- verify-gate hook template ---
VG="$(cd ../../skills/project-bootstrap && pwd)/verify-gate-hook-template.sh"
CLONE="$W/clone"; mkdir -p "$CLONE/.claude"
printf '{"env":{"BUILD_CMD":"","TEST_CMD":"true","LINT_CMD":""}}\n' > "$CLONE/.claude/settings.local.json"
vg() { jq -n --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}'; }
# The payload as Claude Code sends it: one line, the description after the command, a field after
# that. jq -n's one key per line once hid a greedy capture.
vgl() { jq -nc --arg c "$1" --arg d "${2:-d}" --arg w "${3:-}" \
          '{session_id:"s",cwd:$w,tool_name:"Bash",tool_input:{command:$c,description:$d},tool_use_id:"toolu_t"}'; }
OUT=$(vg "git push origin main" | CLAUDE_PROJECT_DIR="$CLONE" TEST_CMD=true sh "$VG")
[ -z "$OUT" ] && echo "PASS verify-gate: green TEST_CMD push stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL verify-gate: green TEST_CMD push stays silent"; FAIL=$((FAIL+1)); }
OUT=$(vg "git push origin main" | CLAUDE_PROJECT_DIR="$CLONE" TEST_CMD=false sh "$VG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && echo "PASS verify-gate: red TEST_CMD push denied" && PASS=$((PASS+1)) \
  || { echo "FAIL verify-gate: red TEST_CMD push denied"; FAIL=$((FAIL+1)); }
# Declared-but-absent (B1 §9): settings declare TEST_CMD, hook env does not carry it.
# BUILD_CMD/TEST_CMD are pinned empty rather than left to the ambient environment: this
# suite can itself be a repo's TEST_CMD, so when the gate runs it the hook exports a
# non-empty TEST_CMD into this process and the assertion would be vacuous.
OUT=$(vg "git push origin main" | CLAUDE_PROJECT_DIR="$CLONE" BUILD_CMD="" TEST_CMD="" sh "$VG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | grep -q 'misconfigured' \
  && echo "PASS verify-gate: declared-but-absent env denies loudly" && PASS=$((PASS+1)) \
  || { echo "FAIL verify-gate: declared-but-absent env denies loudly"; FAIL=$((FAIL+1)); }
OUT=$(vg "ls -la" | CLAUDE_PROJECT_DIR="$CLONE" sh "$VG")
[ -z "$OUT" ] && echo "PASS verify-gate: non-propagating command untouched" && PASS=$((PASS+1)) \
  || { echo "FAIL verify-gate: non-propagating command untouched"; FAIL=$((FAIL+1)); }

# Every exit path, because install-verify-gate.sh wires the hook with onFailure "block": an exit
# other than 0 or 2, or stdout that parses as neither nothing nor JSON, blocks every Bash call in
# the clone. vgx records stdout, stderr and the exit status of one run.
vgx() { printf '%s' "$1" | env CLAUDE_PROJECT_DIR="$CLONE" BUILD_CMD="" TEST_CMD="$2" PATH="${3:-$PATH}" \
          /bin/sh "$VG" >"$W/vgx.out" 2>"$W/vgx.err"; echo $? >"$W/vgx.rc"; }
vgx_silent() { [ "$(cat "$W/vgx.rc")" = 0 ] && [ ! -s "$W/vgx.out" ]; }
vgx_deny() { [ "$(cat "$W/vgx.rc")" = 0 ] \
             && jq -e '.hookSpecificOutput.permissionDecision=="deny"' "$W/vgx.out" >/dev/null 2>&1; }
vgx "$(vg "git push origin main")" false;  t "verify-gate(exit): a deny exits 0 with parseable JSON" vgx_deny
vgx "$(vg "git push origin main")" true;   t "verify-gate(exit): a green push exits 0 with no stdout" vgx_silent
vgx '{"tool_name":"Read","tool_input":{"file_path":"x"}}' false
t "verify-gate(exit): a non-Bash tool exits 0 with no stdout" vgx_silent
vgx '' false;                              t "verify-gate(exit): empty stdin exits 0 with no stdout" vgx_silent
vgx 'not json; git push origin main' false
t "verify-gate(exit): non-JSON stdin exits 0 with no stdout" vgx_silent
# Without jq the deny used to be printf-built JSON that escaped only `"`, so a red build printing a
# backslash, a tab or an ESC made it unparseable: a non-blocking error that let the push through.
VNJ="$W/vg-nojq-bin"; mkdir -p "$VNJ"
for b in cat sed head awk grep git tr dirname sh; do ln -sf "$(command -v "$b")" "$VNJ/$b"; done
cat > "$W/vg-red.sh" <<'VGRED'
printf 'back\\slash\ttab\033[31mesc\n'
exit 1
VGRED
vgx "$(vg "git push origin main")" "sh $W/vg-red.sh" "$VNJ"
t "verify-gate(exit): without jq a red build exits 2 with nothing on stdout" \
  sh -c '[ "$(cat "$1/vgx.rc")" = 2 ] && [ ! -s "$1/vgx.out" ]' _ "$W"
t "verify-gate(exit): without jq the reason and the build output reach stderr" \
  sh -c 'grep -q "Test failed" "$1/vgx.err" && grep -q "slash" "$1/vgx.err"' _ "$W"
vgx "$(vg "git push origin main")" true "$VNJ"
t "verify-gate(exit): without jq a green push exits 0 with no stdout" vgx_silent
# On the one-line payload, with the push last. Each but the first went silent while the fallback's
# capture ran on into the description and kept the JSON escapes.
vgnjdeny() { vgx "$(vgl "$2" "${3:-d}")" false "$VNJ"
  t "verify-gate(exit): without jq $1 exits 2" \
    sh -c '[ "$(cat "$1/vgx.rc")" = 2 ] && [ ! -s "$1/vgx.out" ] && grep -q "Test failed" "$1/vgx.err"' _ "$W"; }
vgnjdeny "a push ending the command"                "git add -A && git push"
vgnjdeny "a push after an apostrophe, another in the description" 'git commit -m "don'"'"'t" && git push' "Push the user's fix"
vgnjdeny "a push on the command's second line"      "$(printf 'git add -A\ngit push')"
vgx "$(vgl "git status" "Check before git push")" false "$VNJ"
t "verify-gate(exit): without jq a push named only in the description exits 0 with no stdout" vgx_silent

# The propagation matcher tests the command's CODE, not its text. Bare substrings
# (*"git push"*) fired on any command merely CONTAINING the words, and each false
# positive paid a full Build+Test run first (measured 2026-09-09: two ordinary calls
# denied in one session, ~15s each). TEST_CMD=false on every silence case below is what
# makes it falsifiable: with a red suite, any match at all produces a deny. Env is pinned
# on every invocation — this suite is the repo's own TEST_CMD and runs inside the gate.
while IFS= read -r m; do
  [ -n "$m" ] || continue
  OUT=$(vg "$m" | CLAUDE_PROJECT_DIR="$CLONE" BUILD_CMD="" TEST_CMD=false sh "$VG")
  [ -z "$OUT" ] && echo "PASS verify-gate: quoted mention stays silent [$m]" && PASS=$((PASS+1)) \
    || { echo "FAIL verify-gate: quoted mention denied [$m]"; FAIL=$((FAIL+1)); }
done <<'MENTIONS'
echo "remember to git push once this lands"
git commit -m "note: gh pr create comes next"
grep -rn 'gh pr merge' skills/
MENTIONS
# A heredoc BODY is data too, and it is the case the line-oriented loop above cannot carry:
# the mention has to sit inside a real multi-line command.
HEREDOC_MENTION=$(printf 'cat > f <<%sMD%s\nthe gate fires on git push and gh pr create\nMD\n' "'" "'")
OUT=$(vg "$HEREDOC_MENTION" | CLAUDE_PROJECT_DIR="$CLONE" BUILD_CMD="" TEST_CMD=false sh "$VG")
[ -z "$OUT" ] && echo "PASS verify-gate: heredoc body mention stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL verify-gate: heredoc body mention denied"; FAIL=$((FAIL+1)); }
# ...but a real push AFTER the heredoc terminator is code again and must still deny.
HEREDOC_THEN_PUSH="$HEREDOC_MENTION
git push origin main"
OUT=$(vg "$HEREDOC_THEN_PUSH" | CLAUDE_PROJECT_DIR="$CLONE" BUILD_CMD="" TEST_CMD=false sh "$VG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && echo "PASS verify-gate: push after a heredoc terminator still denies" && PASS=$((PASS+1)) \
  || { echo "FAIL verify-gate: push after a heredoc terminator still denies"; FAIL=$((FAIL+1)); }
# Word boundary: the trigger as a strict PREFIX of a longer word (verb position and leading
# anchor both).
while IFS= read -r m; do
  [ -n "$m" ] || continue
  OUT=$(vg "$m" | CLAUDE_PROJECT_DIR="$CLONE" BUILD_CMD="" TEST_CMD=false sh "$VG")
  [ -z "$OUT" ] && echo "PASS verify-gate: word-boundary non-trigger stays silent [$m]" && PASS=$((PASS+1)) \
    || { echo "FAIL verify-gate: word-boundary non-trigger denied [$m]"; FAIL=$((FAIL+1)); }
done <<'BOUNDARY'
git merge-base main HEAD
git mergetool
legit pushups
BOUNDARY
# The other direction, and the one that matters more: narrowing must not drop a denial. The
# last four are forms the old substring matcher MISSED — none of them contains
# "git push"/"gh pr create".
while IFS= read -r p; do
  [ -n "$p" ] || continue
  OUT=$(vg "$p" | CLAUDE_PROJECT_DIR="$CLONE" BUILD_CMD="" TEST_CMD=false sh "$VG")
  printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
    && echo "PASS verify-gate: propagation denied [$p]" && PASS=$((PASS+1)) \
    || { echo "FAIL verify-gate: propagation NOT denied [$p]"; FAIL=$((FAIL+1)); }
done <<'PROPS'
git push origin main
git merge feature
gh pr create --fill
gh pr merge 12 --squash
cd sub && git push
git commit -m "wip" && git push
git -C /tmp/r push origin main
git --no-pager push
gh --repo o/n pr create --fill
sh -c 'git push'
du -h && git push
git push --help && git push
PROPS

# `--help` documents the verb, it does not run it. The flag must be the verb's OWN next
# token: the two PROPS cases just above are the disarm direction a bare `--help` test
# anywhere in the string would open.
while IFS= read -r m; do
  [ -n "$m" ] || continue
  OUT=$(vg "$m" | CLAUDE_PROJECT_DIR="$CLONE" BUILD_CMD="" TEST_CMD=false sh "$VG")
  [ -z "$OUT" ] && echo "PASS verify-gate: help form stays silent [$m]" && PASS=$((PASS+1))     || { echo "FAIL verify-gate: help form denied [$m]"; FAIL=$((FAIL+1)); }
done <<'HELPFORMS'
git push --help
gh pr create --help
git merge -h
HELPFORMS

# --- verify-gate: the Node the clone's .nvmrc pins ---
# The hook inherits the session's PATH, whose Node need not be the clone's pin (measured: an app
# PATH led by Node 20 failed a clone pinned to 22). A stub nvm resolves version 22 only; the stub
# node on the inherited PATH and the one nvm resolves each record which ran, in NODE_RAN.
NVMF="$(cd "$W" && pwd -P)/nvm"; mkdir -p "$NVMF/versions/node/v22/bin" "$W/nodeinh" "$W/nonvm"
cat > "$NVMF/nvm.sh" << 'NVM'
nvm() {
  [ "$1" = which ] || return 1
  v="$(head -n1 .nvmrc)"; echo "Found '$PWD/.nvmrc' with version <$v>"
  if [ -x "$NVM_DIR/versions/node/v$v/bin/node" ]; then echo "$NVM_DIR/versions/node/v$v/bin/node"
  else echo "N/A: version \"v$v\" is not yet installed."; return 1; fi
}
NVM
printf '#!/bin/sh\necho "node 22 $(pwd -P)" >> "$NODE_RAN"\n' > "$NVMF/versions/node/v22/bin/node"
printf '#!/bin/sh\necho "node inherited $(pwd -P)" >> "$NODE_RAN"\n' > "$W/nodeinh/node"
chmod +x "$NVMF/versions/node/v22/bin/node" "$W/nodeinh/node"
NCL="$(cd "$W" && pwd -P)/nclone"; mkdir -p "$NCL"; echo 22 > "$NCL/.nvmrc"
vgn() {  # NVM_DIR: run the gate on a push in $NCL with TEST_CMD=node; output in $W/vgn.out
  rm -f "$W/vgran"
  vg "git push" | env CLAUDE_PROJECT_DIR="$NCL" NVM_DIR="$1" NODE_RAN="$W/vgran" PATH="$W/nodeinh:$PATH" \
    BUILD_CMD="" TEST_CMD="node t" sh "$VG" > "$W/vgn.out"; }
vgran() { grep -qxF -- "$1" "$W/vgran" 2>/dev/null; }
vgn "$NVMF"
t  "verify-gate(nvm): the pinned Node runs the checks"            vgran "node 22 $NCL"
t  "verify-gate(nvm): the pinned, installed Node stays silent"    test ! -s "$W/vgn.out"
vgn "$W/nonvm"
t  "verify-gate(nvm): without nvm the inherited PATH runs"        vgran "node inherited $NCL"
echo 19 > "$NCL/.nvmrc"; vgn "$NVMF"
t  "verify-gate(nvm): a pin nvm lacks denies with how to install" jq -e '.hookSpecificOutput.permissionDecision=="deny"
     and (.hookSpecificOutput.permissionDecisionReason | contains("pins Node 19") and contains("nvm install"))' "$W/vgn.out"
tf "verify-gate(nvm): a pin nvm lacks runs no check"              test -e "$W/vgran"
echo 22 > "$NCL/.nvmrc"

# --- verify-gate: the gate guards ONE repo ---
# The gate runs THIS clone's BUILD_CMD/TEST_CMD, so a propagating command aimed at another
# repository must pass untouched. Observed 2026-09-10 from a session whose
# CLAUDE_PROJECT_DIR was an `apps` worktree: the apps gate denied a hub docs-only push
# ("Environment variable not found (CODEARTIFACT_AUTH_TOKEN)") and a tech-brain branch push
# ("Cannot find the root of your workspace") -- the apps typecheck cannot run against either.
# Two REAL git repos here: the check resolves toplevels and skips itself outright when
# CLAUDE_PROJECT_DIR is not inside one, which is why $CLONE (not a repo) leaves every case
# above this point unaffected.
OWNR="$W/own"; FOREIGN="$W/foreign"
git init -q "$OWNR";    git -C "$OWNR" remote add origin git@github.com:o/own.git
git init -q "$FOREIGN"; git -C "$FOREIGN" remote add origin git@github.com:o/foreign.git
mkdir -p "$OWNR/.claude"
printf '{"env":{"BUILD_CMD":"","TEST_CMD":"false","LINT_CMD":""}}\n' > "$OWNR/.claude/settings.local.json"
# The payload carries the session cwd (measured on the live hook 2026-09-11); a case that
# omits it is a command issued from the gate's own clone.
vgc() { jq -n --arg c "$1" --arg d "$2" '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}'; }
vgrepo() {  # want(silent|deny) name cmd [cwd]
  vgr_o=$(vgc "$3" "${4:-$OWNR}" | CLAUDE_PROJECT_DIR="$OWNR" BUILD_CMD="" TEST_CMD=false sh "$VG")
  if [ "$1" = silent ]; then
    [ -z "$vgr_o" ] && { echo "PASS verify-gate(repo): $2"; PASS=$((PASS+1)); }       || { echo "FAIL verify-gate(repo): $2"; FAIL=$((FAIL+1)); }
  else
    printf '%s' "$vgr_o" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1       && { echo "PASS verify-gate(repo): $2"; PASS=$((PASS+1)); }       || { echo "FAIL verify-gate(repo): $2"; FAIL=$((FAIL+1)); }
  fi }
# TEST_CMD is red on every case, so any match at all produces a deny: silence is falsifiable.
vgrepo silent "-C names another repo"          "git -C $FOREIGN push"
vgrepo silent "--git-dir names another repo"   "git --git-dir=$FOREIGN/.git push"
vgrepo silent "leading cd enters another repo" "cd $FOREIGN && git push -u origin br"
vgrepo silent "session cwd is another repo"    "git push -u origin br" "$FOREIGN"
vgrepo silent "gh -R names another repo"       "gh pr create -R o/foreign --fill"
vgrepo silent "gh --repo names another repo"   "gh pr merge 3 --repo o/foreign --squash"
vgrepo silent "merge in another repo"          "git -C $FOREIGN merge main"
# The enforcement direction. Narrowing a guard silently drops denials, so each way of naming
# the target is pinned pointing HOME as well as away.
vgrepo deny   "bare push in its own repo"      "git push"
vgrepo deny   "-C names its own repo"          "git -C $OWNR push"
vgrepo deny   "--git-dir names its own repo"   "git --git-dir=$OWNR/.git push"
vgrepo deny   "leading cd stays in its repo"   "cd $OWNR && git push"
vgrepo deny   "gh -R names its own repo"       "gh pr create -R o/own --fill"
vgrepo deny   "gh -R differs only in case"     "gh pr create -R O/OWN --fill"
vgrepo deny   "gh without -R uses the cwd"     "gh pr create --fill"
vgrepo deny   "merge in its own repo"          "git merge feature"
# Unresolvable or ambiguous falls through to the gate, never to silence: guessing wrong
# toward gating costs one build run, guessing wrong toward silence disarms the gate.
vgrepo deny   "two verbs, one elsewhere"       "git push; git -C $FOREIGN push"
vgrepo deny   "cumulative -C is not replayed"  "git -C $FOREIGN -C $OWNR push"
vgrepo deny   "unresolvable -C path"           "git -C /no/such/path/xyz push"
# A WORKTREE of the gate's own repo is the same repository, and this is the case that
# makes the identity --git-common-dir rather than --show-toplevel. A harness worktree
# session runs with CLAUDE_PROJECT_DIR on the CLONE and cwd in the worktree (measured on
# the session that reported the bug: the worktree carries no .claude/ of its own). On
# toplevels that reads as foreign and disarms the gate for every worktree session.
git -C "$OWNR" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
git -C "$OWNR" worktree add -q "$W/own-wt" -b wt >/dev/null 2>&1
vgrepo deny   "cwd is a worktree of its own repo"   "git push -u origin wt" "$W/own-wt"
vgrepo deny   "-C names a worktree of its own repo" "git -C $W/own-wt push"
# ...and a worktree of a DIFFERENT repo is still foreign.
git -C "$FOREIGN" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
git -C "$FOREIGN" worktree add -q "$W/foreign-wt" -b wt >/dev/null 2>&1
vgrepo silent "cwd is a worktree of another repo"   "git push -u origin wt" "$W/foreign-wt"
# Without jq, a -C in the description is not the command's: the push still targets its own repo.
vgx_o=$(vgl "git push" "Push here, not with git -C $FOREIGN" "$OWNR" \
        | env CLAUDE_PROJECT_DIR="$OWNR" BUILD_CMD="" TEST_CMD=false PATH="$VNJ" /bin/sh "$VG" 2>/dev/null)
t "verify-gate(repo): without jq a -C in the description does not retarget the push" \
  sh -c '[ "$1" = 2 ] && [ -z "$2" ]' _ "$?" "$vgx_o"

# --- verify-gate installer: the hook entry carries a timeout and onFailure "block" ---
# Without both, a Build + Test that outlives the hook timeout lets the push through unverified.
# Both merge paths are driven: python3, and jq with python3 off PATH. A re-run over an entry an
# older installer wrote must upgrade it in place, keep one entry, keep a sibling hook, and keep
# the stored commands when run with no arguments.
IVI="$(cd ../../skills/project-bootstrap && pwd)/install-verify-gate.sh"
IVHC='${CLAUDE_PROJECT_DIR}/.claude/hooks/verify-gate-hook.sh'
IVNP="$W/ivg-nopy-bin"; IVNB="$W/ivg-nopyjq-bin"; mkdir -p "$IVNP" "$IVNB"
for b in sh dirname mkdir cp chmod git grep mv cat rm; do
  ln -sf "$(command -v "$b")" "$IVNP/$b"; ln -sf "$(command -v "$b")" "$IVNB/$b"; done
ln -sf "$(command -v jq)" "$IVNP/jq"
ivg_wired() {  # $1 settings file: exactly one gate entry, with both fields
  jq -e --arg c "$IVHC" '[.hooks.PreToolUse[] | .hooks[]? | select(.command == $c)]
    | length == 1 and .[0].timeout == 1800 and .[0].onFailure == "block"' "$1" >/dev/null 2>&1; }
ivg_kept() {   # $1 settings file: the sibling hook and the stored commands survive
  jq -e '([.hooks.PreToolUse[] | .hooks[]? | select(.command == "sh sibling.sh")] | length == 1)
    and .env.BUILD_CMD == "make" and .env.TEST_CMD == "make test"' "$1" >/dev/null 2>&1; }
ivg_old() {    # $1 clone dir: settings an older installer wrote, plus a sibling hook
  mkdir -p "$1/.claude"; git init -q "$1"
  jq -n --arg c "$IVHC" '{env: {BUILD_CMD: "make", TEST_CMD: "make test", LINT_CMD: "", DEFAULT_BRANCH: "main"},
    hooks: {PreToolUse: [{matcher: "Bash", hooks: [{type: "command", command: "sh sibling.sh"},
                                                   {type: "command", command: $c}]}]}}' \
    > "$1/.claude/settings.local.json"; }
t "verify-gate(installer): python3 is on PATH for the python3 path" command -v python3
for ivp in python3 jq; do
  case "$ivp" in python3) IVPATH="$PATH" ;; jq) IVPATH="$IVNP" ;; esac
  IVD="$W/ivg-fresh-$ivp"; mkdir -p "$IVD"; git init -q "$IVD"
  (cd "$IVD" && PATH="$IVPATH" sh "$IVI" "" "make test" "" main) >/dev/null 2>&1
  t "verify-gate(installer, $ivp): a fresh install wires timeout and onFailure block" \
    ivg_wired "$IVD/.claude/settings.local.json"
  t "verify-gate(installer, $ivp): a fresh install ships the hook executable" test -x "$IVD/.claude/hooks/verify-gate-hook.sh"
  IVD="$W/ivg-old-$ivp"; ivg_old "$IVD"
  (cd "$IVD" && PATH="$IVPATH" sh "$IVI") >/dev/null 2>&1
  t "verify-gate(installer, $ivp): a no-argument re-run upgrades the old entry in place" \
    ivg_wired "$IVD/.claude/settings.local.json"
  t "verify-gate(installer, $ivp): a no-argument re-run keeps the sibling hook and the commands" \
    ivg_kept "$IVD/.claude/settings.local.json"
  IVD="$W/ivg-raised-$ivp"; ivg_old "$IVD"
  jq '.hooks.PreToolUse[0].hooks[1].timeout = 3600' "$IVD/.claude/settings.local.json" > "$W/ivg-raised.json" \
    && mv "$W/ivg-raised.json" "$IVD/.claude/settings.local.json"
  (cd "$IVD" && PATH="$IVPATH" sh "$IVI") >/dev/null 2>&1
  t "verify-gate(installer, $ivp): a re-run keeps a stored timeout larger than its own" \
    jq -e --arg c "$IVHC" '[.hooks.PreToolUse[] | .hooks[]? | select(.command == $c)]
      | length == 1 and .[0].timeout == 3600 and .[0].onFailure == "block"' "$IVD/.claude/settings.local.json"
  for ivt in 600 '"abc"'; do
    case "$ivt" in 600) ivn=number ;; *) ivn=string ;; esac
    IVD="$W/ivg-low-$ivp-$ivn"; ivg_old "$IVD"
    jq --argjson v "$ivt" '.hooks.PreToolUse[0].hooks[1].timeout = $v' "$IVD/.claude/settings.local.json" > "$W/ivg-low.json" \
      && mv "$W/ivg-low.json" "$IVD/.claude/settings.local.json"
    (cd "$IVD" && PATH="$IVPATH" sh "$IVI") >/dev/null 2>&1
    t "verify-gate(installer, $ivp): a re-run sets a stored timeout of $ivt to its own" ivg_wired "$IVD/.claude/settings.local.json"
  done
done

# --- verify-gate installer: what it refuses, where the gate fires, and how it starts ---
# A file the merge cannot keep is refused (exit 1, FAIL on stderr, file unchanged), never
# overwritten: the mani task reports "installed" on any exit 0. An entry counts as installed
# only under a matcher that covers Bash. The entry is exec form ("args": []), so a clone path
# with a space still starts the hook, which under onFailure block would otherwise block every
# Bash call. The excludes must land where git reads them in a linked worktree.
ivg_run() {      # $1 clone dir, $2 PATH, then installer args: rc in IVRC, stderr in $1.err
  local d="$1" p="$2"; shift 2
  (cd "$d" && PATH="$p" sh "$IVI" "$@") >/dev/null 2>"$d.err"; IVRC=$?; }
ivg_refused() {  # $1 clone dir, $2 saved copy, $3 text the FAIL line names
  [ "$IVRC" = 1 ] && cmp -s "$1/.claude/settings.local.json" "$2" && ! grep -q Traceback "$1.err" \
    && grep '^FAIL: ' "$1.err" | grep -qF -- "$3"; }
ivg_count() {    # $1 settings file, $2 gate entries in all, $3 of them under matcher "Bash"
  jq -e --arg c "$IVHC" --argjson n "$2" --argjson b "$3" '
    ([.hooks.PreToolUse[] | .hooks[]? | select(.command == $c)] | length == $n)
    and ([.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[]? | select(.command == $c)] | length == $b)
    and all(.hooks.PreToolUse[] | .hooks[]? | select(.command == $c); .onFailure == "block")' "$1" >/dev/null 2>&1; }
ivg_ignored() {  # $1 work tree: both installed paths git-ignored, the user's global excludes off
  git -C "$1" -c core.excludesFile=/dev/null check-ignore -q .claude/settings.local.json \
    && git -C "$1" -c core.excludesFile=/dev/null check-ignore -q .claude/hooks/verify-gate-hook.sh; }
ivg_starts() {   # $1 clone dir: the stored command, substituted as exec form does, starts the hook
  local c; c="$(jq -r --arg c "$IVHC" '[.hooks.PreToolUse[] | .hooks[]? | select(.command == $c)][0]
    | select(.args == []) | .command' "$1/.claude/settings.local.json")" || return 1
  [ -n "$c" ] || return 1
  printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}' \
    | CLAUDE_PROJECT_DIR="$1" "${c/'${CLAUDE_PROJECT_DIR}'/$1}" >/dev/null 2>&1; }
ivg_set() {      # $1 clone dir, $2 jq filter applied to its settings, saved to $1.orig after
  jq "$2" "$1/.claude/settings.local.json" > "$1.tmpjson" && mv "$1.tmpjson" "$1/.claude/settings.local.json"
  cp "$1/.claude/settings.local.json" "$1.orig"; }
for ivp in python3 jq; do
  case "$ivp" in python3) IVPATH="$PATH" ;; jq) IVPATH="$IVNP" ;; esac
  for ivb in '{bad' '[]' '' '{"a": 1} {"b": 2}'; do
    IVD="$W/ivg-unparsed-$ivp-${#ivb}"; mkdir -p "$IVD/.claude"; git init -q "$IVD"
    case "$ivb" in
      '') ivl="an empty settings file"; : > "$IVD/.claude/settings.local.json" ;;
      *) ivl="a settings file holding $ivb"; printf '%s\n' "$ivb" > "$IVD/.claude/settings.local.json" ;;
    esac
    cp "$IVD/.claude/settings.local.json" "$IVD.orig"; ivg_run "$IVD" "$IVPATH"
    t "verify-gate(installer, $ivp): $ivl fails and is left unchanged" \
      ivg_refused "$IVD" "$IVD.orig" "$IVD/.claude/settings.local.json"
    [ "$ivp" = jq ] && t "verify-gate(installer, jq): $ivl leaves no temp file behind" \
      eval '! ls -a "$IVD/.claude" | grep -q "settings.local.json.tmp"'
  done
  IVD="$W/ivg-nullenv-$ivp"; ivg_old "$IVD"; ivg_set "$IVD" '.env = null'; ivg_run "$IVD" "$IVPATH"
  t "verify-gate(installer, $ivp): a null env reads as absent" \
    eval '[ "$IVRC" = 0 ] && ivg_wired "$IVD/.claude/settings.local.json" && jq -e ".env | keys == [\"BUILD_CMD\",\"DEFAULT_BRANCH\",\"LINT_CMD\",\"TEST_CMD\"]" "$IVD/.claude/settings.local.json"'
  IVD="$W/ivg-nullhooks-$ivp"; ivg_old "$IVD"; ivg_set "$IVD" '.hooks = null'; ivg_run "$IVD" "$IVPATH"
  t "verify-gate(installer, $ivp): a null hooks reads as absent and keeps the commands" \
    eval '[ "$IVRC" = 0 ] && ivg_wired "$IVD/.claude/settings.local.json" && jq -e ".env.TEST_CMD == \"make test\"" "$IVD/.claude/settings.local.json"'
  IVD="$W/ivg-hobj-$ivp"; ivg_old "$IVD"
  ivg_set "$IVD" '.hooks.PreToolUse[0].hooks = {type: "command", command: "sh sibling.sh"}'; ivg_run "$IVD" "$IVPATH"
  t "verify-gate(installer, $ivp): a group whose hooks is an object fails, naming the field" \
    ivg_refused "$IVD" "$IVD.orig" "PreToolUse[0].hooks"
  [ "$ivp" = jq ] && t "verify-gate(installer, jq): a refused shape leaves no temp file behind" \
    eval '! ls -a "$IVD/.claude" | grep -q "settings.local.json.tmp"'
  IVD="$W/ivg-bom-$ivp"; mkdir -p "$IVD/.claude"; git init -q "$IVD"
  printf '\357\273\277{"env": {"TEST_CMD": "make test"}}\n' > "$IVD/.claude/settings.local.json"; ivg_run "$IVD" "$IVPATH"
  t "verify-gate(installer, $ivp): a settings file behind a byte order mark merges and is written without it" \
    eval '[ "$IVRC" = 0 ] && ivg_wired "$IVD/.claude/settings.local.json" && jq -e ".env.TEST_CMD == \"make test\"" "$IVD/.claude/settings.local.json" && [ "$(head -c 1 "$IVD/.claude/settings.local.json")" = "{" ]'
  ivk=0
  for ivm in Write 'Edit|Write' BashOutput 'mcp__.*' '^Ba'; do
    ivk=$((ivk+1)); IVD="$W/ivg-nonbash-$ivp-$ivk"; ivg_old "$IVD"; ivg_set "$IVD" ".hooks.PreToolUse[0].matcher = \"$ivm\""
    ivg_run "$IVD" "$IVPATH"
    t "verify-gate(installer, $ivp): a gate entry under matcher [$ivm] gains one under Bash" \
      ivg_count "$IVD/.claude/settings.local.json" 2 1
  done
  ivk=0
  for ivm in '*' '' omitted 'Edit|Bash' 'Bash, Edit'; do
    ivk=$((ivk+1)); IVD="$W/ivg-covers-$ivp-$ivk"; ivg_old "$IVD"
    case "$ivm" in omitted) ivg_set "$IVD" 'del(.hooks.PreToolUse[0].matcher)' ;;
      *) ivg_set "$IVD" ".hooks.PreToolUse[0].matcher = \"$ivm\"" ;; esac
    ivg_run "$IVD" "$IVPATH"
    t "verify-gate(installer, $ivp): a gate entry under matcher [$ivm] counts as installed" \
      ivg_count "$IVD/.claude/settings.local.json" 1 0
  done
  IVD="$W/ivg-wt-$ivp"; mkdir -p "$IVD"; git init -q "$IVD"
  git -C "$IVD" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
  git -C "$IVD" worktree add -q --detach "$IVD-wt"; ivg_run "$IVD-wt" "$IVPATH"
  t "verify-gate(installer, $ivp): in a linked worktree both installed files are git-ignored" ivg_ignored "$IVD-wt"
  IVD="$W/ivg sp-$ivp/clone"; mkdir -p "$IVD"; git init -q "$IVD"; ivg_run "$IVD" "$IVPATH" "" "make test" "" main
  t "verify-gate(installer, $ivp): a fresh install in a path with a space starts the hook in exec form" ivg_starts "$IVD"
  IVD="$W/ivg sp-$ivp/old"; ivg_old "$IVD"; ivg_run "$IVD" "$IVPATH"
  t "verify-gate(installer, $ivp): a re-run puts an old entry in exec form" ivg_starts "$IVD"
  IVD="$W/ivg-args-$ivp"; ivg_old "$IVD"; ivg_set "$IVD" '.hooks.PreToolUse[0].hooks[1].args = ["-x"]'
  ivg_run "$IVD" "$IVPATH"
  t "verify-gate(installer, $ivp): a re-run keeps a stored args" \
    jq -e --arg c "$IVHC" '[.hooks.PreToolUse[] | .hooks[]? | select(.command == $c)][0].args == ["-x"]' "$IVD/.claude/settings.local.json"
done
IVD="$W/ivg-fresh-none"; mkdir -p "$IVD"; git init -q "$IVD"; ivg_run "$IVD" "$IVNB" "" "make test" "" main
t "verify-gate(installer, neither): without python3 and jq a fresh install fails and writes no settings" \
  eval '[ "$IVRC" = 1 ] && [ ! -e "$IVD/.claude/settings.local.json" ] && grep -q "^FAIL: " "$IVD.err"'
IVD="$W/ivg-old-none"; ivg_old "$IVD"; cp "$IVD/.claude/settings.local.json" "$IVD.orig"; ivg_run "$IVD" "$IVNB"
t "verify-gate(installer, neither): without python3 and jq an existing file fails and is left unchanged" \
  ivg_refused "$IVD" "$IVD.orig" "$IVD/.claude/settings.local.json"

# --- install-registry-guard ---
RGI="$(cd ../../skills/project-bootstrap && pwd)/install-registry-guard.sh"
# A fixture run of the installer in tree $1: stdout is dropped, and so is the WARNING about what git
# lists, which is not these cases' subject; any other stderr line, a FAIL reason above all, still shows.
rgi() { local d="$1"; shift
  ( cd "$d" && sh "$RGI" "$@" 2>&1 >/dev/null | grep -v '^WARNING: git does not list' >&2; exit "${PIPESTATUS[0]}" ); }
HUBG="$W/ghub"; git init -q "$HUBG"
rgi "$HUBG" \
  && jq -e '[.hooks.PreToolUse[].hooks[].command] | any(contains("registry-guard-hook.sh")) and any(contains("close-guard-hook.sh"))' "$HUBG/.claude/settings.json" >/dev/null \
  && [ -x "$HUBG/.claude/hooks/registry-guard-hook.sh" ] && [ -x "$HUBG/.claude/hooks/close-guard-hook.sh" ] \
  && echo "PASS install-registry-guard: both hub hooks installed into committed settings" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: both hub hooks installed into committed settings"; FAIL=$((FAIL+1)); }
rgi "$HUBG"
N=$(jq '[.hooks.PreToolUse[].hooks[].command] | length' "$HUBG/.claude/settings.json")
[ "$N" = "2" ] && echo "PASS install-registry-guard: idempotent re-run" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: idempotent re-run"; FAIL=$((FAIL+1)); }
# Variant-spelling entries (hand-written "$CLAUDE_PROJECT_DIR/..." vs the installer's
# ${...}) must not duplicate: idempotence matches the hook filename (found live).
HUBV="$W/vhub"; git init -q "$HUBV"; mkdir -p "$HUBV/.claude"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/registry-guard-hook.sh"}]}]}}\n' > "$HUBV/.claude/settings.json"
rgi "$HUBV"
NR=$(jq '[.hooks.PreToolUse[].hooks[].command | select(contains("registry-guard-hook.sh"))] | length' "$HUBV/.claude/settings.json")
NC=$(jq '[.hooks.PreToolUse[].hooks[].command | select(contains("close-guard-hook.sh"))] | length' "$HUBV/.claude/settings.json")
[ "$NR" = "1" ] && [ "$NC" = "1" ] \
  && echo "PASS install-registry-guard: variant spelling not duplicated" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: variant spelling not duplicated"; FAIL=$((FAIL+1)); }
# Exec form, as the verify gate's (ivg_starts): each guard's entry holds the installer's command
# with "args": [], and that command, substituted as exec form does and run with no shell, starts
# the hook from a project path with a space. Each hook is swapped for a stub that leaves a marker.
rgi_starts() { local d="$1" G c
  for G in registry-guard close-guard; do
    c="$(jq -r --arg c "\${CLAUDE_PROJECT_DIR}/.claude/hooks/$G-hook.sh" '[.hooks.PreToolUse[] | .hooks[]?
      | select(.command == $c)] | select(length == 1)[0] | select(.args == []) | .command' "$d/.claude/settings.json")" || return 1
    [ -n "$c" ] || return 1
    printf '#!/bin/sh\ntouch "$CLAUDE_PROJECT_DIR/ran-%s"\n' "$G" > "$d/.claude/hooks/$G-hook.sh"
    rm -f "$d/ran-$G"; CLAUDE_PROJECT_DIR="$d" "${c/'${CLAUDE_PROJECT_DIR}'/$d}" </dev/null >/dev/null 2>&1
    [ -e "$d/ran-$G" ] || return 1
  done; }
for rgp in python3 jq; do
  case "$rgp" in python3) RGPATH="$PATH" ;; jq) RGPATH="$IVNP" ;; esac
  HUBS="$W/rg sp-$rgp/hub"; mkdir -p "$HUBS"; git init -q "$HUBS"; PATH="$RGPATH" rgi "$HUBS"
  t "install-registry-guard($rgp): a fresh install in a path with a space starts both hooks in exec form" rgi_starts "$HUBS"
  # An entry an older installer wrote (no args) is put in exec form, not duplicated; a hand-written
  # spelling is left as it is.
  HUBS="$W/rg sp-$rgp/old"; mkdir -p "$HUBS/.claude"; git init -q "$HUBS"
  printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"${CLAUDE_PROJECT_DIR}/.claude/hooks/registry-guard-hook.sh"},{"type":"command","command":"${CLAUDE_PROJECT_DIR}/.claude/hooks/close-guard-hook.sh"},{"type":"command","command":"\\"$CLAUDE_PROJECT_DIR\\"/.claude/hooks/registry-guard-hook.sh"}]}]}}\n' > "$HUBS/.claude/settings.json"
  PATH="$RGPATH" rgi "$HUBS"
  t "install-registry-guard($rgp): a re-run puts an old entry in exec form" rgi_starts "$HUBS"
  t "install-registry-guard($rgp): a re-run leaves a hand-written spelling as it is" \
    jq -e '[.hooks.PreToolUse[].hooks[]] | length == 3 and (map(select(.command | startswith("\""))) == [{"type":"command","command":"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/registry-guard-hook.sh"}])' "$HUBS/.claude/settings.json"
done

# --- registry-guard hook fires / stays silent ---
# A UTF-8 locale for the non-UTF-8-path cases; in the C locale they would pass vacuously.
U8L="$({ locale -a | grep -ixE 'en_US\.utf-?8'; locale -a | grep -iE '\.utf-?8$'; } 2>/dev/null | head -n1)"
u8() { [ -n "$U8L" ] || { echo "SKIP $1: no UTF-8 locale"; return 1; }; }
# The heading check runs registry-drift.sh: point it at this checkout's copy, never the
# deployed corpus the suite's own env may or may not carry.
export REGISTRY_DRIFT="$(cd .. && pwd)/registry-drift.sh"
GH="$W/guardhub"; git init -q "$GH"
mkdir -p "$GH/specs/repo-docs/r1/tasks/T-cccccccccccc"
echo x > "$GH/specs/repo-docs/r1/tasks/T-cccccccccccc/summary.md"
git -C "$GH" add specs/repo-docs/r1/tasks/T-cccccccccccc/summary.md
RG="$(cd ../../skills/project-bootstrap && pwd)/registry-guard-hook-template.sh"
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$GH" sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
  && echo "PASS registry-guard: task add without registry asks" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: task add without registry asks"; FAIL=$((FAIL+1)); }
echo r > "$GH/specs/repo-docs/r1/registry.md"; git -C "$GH" add specs/repo-docs/r1/registry.md
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$GH" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: registry staged alongside stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: registry staged alongside stays silent"; FAIL=$((FAIL+1)); }
# A worktree session runs with CLAUDE_PROJECT_DIR on the MAIN clone and the payload's cwd in
# the worktree (measured live, 2026-10-06): the guard must read the worktree's index.
git -C "$GH" -c user.email=t@t -c user.name=t commit -qm base
git -C "$GH" worktree add -q "$W/guardhub-wt" -b wt >/dev/null 2>&1
mkdir -p "$W/guardhub-wt/specs/repo-docs/r1/tasks/T-bbbbbbbbbbbb"
echo x > "$W/guardhub-wt/specs/repo-docs/r1/tasks/T-bbbbbbbbbbbb/summary.md"
git -C "$W/guardhub-wt" add specs/repo-docs/r1/tasks/T-bbbbbbbbbbbb/summary.md
OUT=$(vgc "git commit -m x" "$W/guardhub-wt" | CLAUDE_PROJECT_DIR="$GH" sh "$RG")
RGR=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null)
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
  && printf '%s' "$RGR" | grep -qF "(staged in $(cd "$W/guardhub-wt" && pwd -P))" \
  && echo "PASS registry-guard: task add staged in a worktree asks, naming the worktree" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: task add staged in a worktree asks, naming the worktree"; FAIL=$((FAIL+1)); }
# Each tree is judged on its own: a registry.md staged only in the main clone does not
# satisfy a task added in the worktree, whose commit would still lack the update.
echo r2 > "$GH/specs/repo-docs/r1/registry.md"; git -C "$GH" add specs/repo-docs/r1/registry.md
OUT=$(vgc "git commit -m x" "$W/guardhub-wt" | CLAUDE_PROJECT_DIR="$GH" sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
  && echo "PASS registry-guard: another tree's staged registry.md does not satisfy" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: another tree's staged registry.md does not satisfy"; FAIL=$((FAIL+1)); }
git -C "$GH" reset -q
OUT=$(vgc "git commit -m x" "$GH" | CLAUDE_PROJECT_DIR="$GH" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: main clone's clean index stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: main clone's clean index stays silent"; FAIL=$((FAIL+1)); }
# ...and the CLAUDE_PROJECT_DIR tree stays checked when the cwd is elsewhere: a nested clone
# (repos/<key>) or no repo at all, committing to it with `git -C`.
git init -q "$GH/repos/foo"
mkdir -p "$GH/specs/repo-docs/r1/tasks/T-aaaaaaaaaaaa"
echo x > "$GH/specs/repo-docs/r1/tasks/T-aaaaaaaaaaaa/summary.md"
git -C "$GH" add specs/repo-docs/r1/tasks/T-aaaaaaaaaaaa/summary.md
for rgc in "nested-clone:$GH/repos/foo" "non-repo:$W"; do
  OUT=$(vgc "git -C $GH commit -m x" "${rgc#*:}" | CLAUDE_PROJECT_DIR="$GH" sh "$RG")
  printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
    && echo "PASS registry-guard: ${rgc%%:*} cwd still checks CLAUDE_PROJECT_DIR's tree" && PASS=$((PASS+1)) \
    || { echo "FAIL registry-guard: ${rgc%%:*} cwd still checks CLAUDE_PROJECT_DIR's tree"; FAIL=$((FAIL+1)); }
done
# No payload cwd and an unresolvable CLAUDE_PROJECT_DIR: the hook's own cwd is still checked.
OUT=$(cd "$GH" && vg "git commit -m x" | CLAUDE_PROJECT_DIR=/no/such/dir sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "(staged in $(cd "$GH" && pwd -P))" \
  && echo "PASS registry-guard: no cwd, dead CLAUDE_PROJECT_DIR falls back to the hook's cwd, named" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: no cwd, dead CLAUDE_PROJECT_DIR falls back to the hook's cwd, named"; FAIL=$((FAIL+1)); }
# Without jq the ask is printf-built; a tree path with a backslash and a quote must still
# yield valid JSON, or the ask is dropped and the guard fails open.
NJB="$W/nojq-bin"; mkdir -p "$NJB"
for njt in cat git sed grep tr head; do ln -s "$(command -v "$njt")" "$NJB/$njt"; done
NJR="$W/rg-q\"b\\s"; git init -q "$NJR"; mkdir -p "$NJR/specs/repo-docs/r1/tasks/T-1"
echo x > "$NJR/specs/repo-docs/r1/tasks/T-1/summary.md"; git -C "$NJR" add -A
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$NJR" PATH="$NJB" /bin/sh "$RG")
printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null \
  | grep -qF "(staged in $(cd "$NJR" && pwd -P))" \
  && echo "PASS registry-guard: no-jq ask stays valid JSON with a backslash and a quote in the path" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: no-jq ask stays valid JSON with a backslash and a quote in the path ($OUT)"; FAIL=$((FAIL+1)); }
OUT=$(vgl "git add -A && git commit" | CLAUDE_PROJECT_DIR="$NJR" PATH="$NJB" /bin/sh "$RG")
printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null \
  | grep -qF "(staged in $(cd "$NJR" && pwd -P))" \
  && echo "PASS registry-guard: without jq a one-line payload ending in commit asks" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: without jq a one-line payload ending in commit asks ($OUT)"; FAIL=$((FAIL+1)); }
# The same tree named only by the payload's cwd, whose quote and backslash arrive JSON-escaped.
OUT=$(cd "$W" && vgl "git commit" "Commit" "$NJR" | CLAUDE_PROJECT_DIR=/no/such/dir PATH="$NJB" /bin/sh "$RG")
printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null \
  | grep -qF "(staged in $(cd "$NJR" && pwd -P))" \
  && echo "PASS registry-guard: without jq a cwd with a quote and a backslash is checked" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: without jq a cwd with a quote and a backslash is checked ($OUT)"; FAIL=$((FAIL+1)); }
OUT=$(vgl "git status" "Check before git commit" | CLAUDE_PROJECT_DIR="$NJR" PATH="$NJB" /bin/sh "$RG"); rc=$?
[ "$rc" = 0 ] && [ -z "$OUT" ] \
  && echo "PASS registry-guard: without jq a commit named only in the description stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: without jq a commit named only in the description stays silent ($OUT)"; FAIL=$((FAIL+1)); }
# Renames are detected by default, so a staged task-dir move is one R100 line, not D + A.
RGM="$W/rg-mv"; git init -q "$RGM"; mkdir -p "$RGM/specs/repo-docs/r1/tasks/T-5"
printf 'a\nb\nc\n' > "$RGM/specs/repo-docs/r1/tasks/T-5/summary.md"
git -C "$RGM" add -A; git -C "$RGM" -c user.email=t@t -c user.name=t commit -qm base
git -C "$RGM" mv specs/repo-docs/r1/tasks/T-5 specs/repo-docs/r1/tasks/T-6
OUT=$(vg "git commit -m mv" | CLAUDE_PROJECT_DIR="$RGM" sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
  && echo "PASS registry-guard: a staged task-dir rename asks" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a staged task-dir rename asks"; FAIL=$((FAIL+1)); }
# git C-quotes a path with non-ASCII (core.quotepath unset), a quote or a backslash in it.
rgn=0
for rgq in 'non-ASCII:T-é' 'a quote and a backslash:T"q\b'; do
  rgn=$((rgn+1)); RGQ="$W/rg-quoted-$rgn"; git init -q "$RGQ"
  mkdir -p "$RGQ/specs/repo-docs/r1/tasks/${rgq#*:}"
  echo x > "$RGQ/specs/repo-docs/r1/tasks/${rgq#*:}/summary.md"; git -C "$RGQ" add -A
  OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGQ" sh "$RG")
  printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
    && echo "PASS registry-guard: a task path with ${rgq%%:*} in it asks" && PASS=$((PASS+1)) \
    || { echo "FAIL registry-guard: a task path with ${rgq%%:*} in it asks"; FAIL=$((FAIL+1)); }
done
# A staged path that is not valid UTF-8 and sorts first must not hide the task add (see the
# close-guard case of the same name).
RGL="$W/rg-loc"; git init -q "$RGL"; mkdir -p "$RGL/specs/repo-docs/r1/tasks/T-1"
echo x > "$RGL/specs/repo-docs/r1/tasks/T-1/summary.md"; git -C "$RGL" add specs
git -C "$RGL" update-index --add --cacheinfo 100644,"$(echo x | git -C "$RGL" hash-object -w --stdin)","$(printf 'specs/a\351.txt')"
if u8 "registry-guard: a non-UTF-8 path listed first does not hide the task add"; then
  OUT=$(vg "git commit -m x" | LC_ALL="$U8L" CLAUDE_PROJECT_DIR="$RGL" sh "$RG" 2>/dev/null)
  printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
    && echo "PASS registry-guard: a non-UTF-8 path listed first does not hide the task add" && PASS=$((PASS+1)) \
    || { echo "FAIL registry-guard: a non-UTF-8 path listed first does not hide the task add"; FAIL=$((FAIL+1)); }
fi
RGE="$W/rg-enc"; git init -q "$RGE"
git -C "$RGE" update-index --add --cacheinfo 100644,"$(echo x | git -C "$RGE" hash-object -w --stdin)","$(printf 'specs/repo-docs/r1/tasks/T-\351/summary.md')"
if u8 "registry-guard: a non-UTF-8 byte in the task path does not hide the task add"; then
  OUT=$(vg "git commit -m x" | LC_ALL="$U8L" CLAUDE_PROJECT_DIR="$RGE" sh "$RG" 2>/dev/null)
  printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
    && echo "PASS registry-guard: a non-UTF-8 byte in the task path does not hide the task add" && PASS=$((PASS+1)) \
    || { echo "FAIL registry-guard: a non-UTF-8 byte in the task path does not hide the task add"; FAIL=$((FAIL+1)); }
fi

# Roll-up count (mechanics/registry.md §Shape and refresh): a staged per-repo registry whose
# entry count moved must agree with the staged hub roll-up count. Each entry's summary.md is
# staged with its registry, so check 2 is satisfied and check 1 finds headings that agree:
# only the count check speaks, except where a case says otherwise.
RGC="$W/rg-count"; git init -q "$RGC"; mkdir -p "$RGC/specs/repo-docs/r1" "$RGC/specs/repo-docs/r2"
rgroll() { printf '# Hub\n\n## Repos\n\n### r1 — one\n- Active tasks: %s · In-flight features: —\n\n### r2 — two\n- Active tasks: %s · In-flight features: —\n' "$1" "$2" > "$RGC/specs/registry.md"; }
# rgreg <key> <entries> [phase] — each entry gets a home summary.md that agrees with its
# heading, so the heading check (check 1) stays silent and only the count check speaks.
rgreg() { { printf '# r\n\n## Active tasks\n'; i=0; while [ "$i" -lt "$2" ]; do i=$((i+1))
    mkdir -p "$RGC/specs/repo-docs/$1/tasks/T-$i"
    printf -- '---\nID: T-%s\nStatus: draft\nPhase: %s\n---\n' "$i" "${3:-gather}" > "$RGC/specs/repo-docs/$1/tasks/T-$i/summary.md"
    printf '\n### t%s (T-%s) — b  ·  `draft` · %s\n- Docs: x\n' "$i" "$i" "${3:-gather}"; done; } > "$RGC/specs/repo-docs/$1/registry.md"; }
rgci() { git -C "$RGC" add -A; git -C "$RGC" -c user.email=t@t -c user.name=t commit -qm "$1"; }
rgask() { printf '%s' "$1" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1; }
rgwhy() { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null; }
RGCP="$(cd "$RGC" && pwd -P)"
rgroll 0 0; rgreg r1 0; rgreg r2 0; rgci base
rgreg r1 1; git -C "$RGC" add specs/repo-docs/r1
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
rgask "$OUT" && rgwhy "$OUT" | grep -qF "r1 in $RGCP says 'Active tasks: 0', expected 1" \
  && echo "PASS registry-guard: a task entry staged without the roll-up count asks, naming key and counts" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a task entry staged without the roll-up count asks, naming key and counts ($OUT)"; FAIL=$((FAIL+1)); }
rgroll 1 0; git -C "$RGC" add specs/registry.md
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: entry and roll-up count staged together stay silent (a draft entry counts)" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: entry and roll-up count staged together stay silent (a draft entry counts) ($OUT)"; FAIL=$((FAIL+1)); }
# r2's roll-up count drifts but its registry is not staged: that is docs-audit's, not the guard's.
rgroll 1 3; git -C "$RGC" add specs/registry.md
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: drift for an unstaged registry stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: drift for an unstaged registry stays silent ($OUT)"; FAIL=$((FAIL+1)); }
# A removal (close) without the decrement asks too.
rgroll 1 0; rgci one
rgreg r1 0; git -C "$RGC" add specs/repo-docs/r1
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
rgask "$OUT" && rgwhy "$OUT" | grep -qF "r1 in $RGCP says 'Active tasks: 1', expected 0" \
  && echo "PASS registry-guard: a task entry removed without the roll-up decrement asks" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a task entry removed without the roll-up decrement asks ($OUT)"; FAIL=$((FAIL+1)); }
# Drift inherited from HEAD under a phase-only edit: no entry moved, so no ask.
git -C "$RGC" reset -q; rgreg r1 2; rgroll 1 0; rgci drifted
rgreg r1 2 review; git -C "$RGC" add specs/repo-docs/r1
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: a phase-only edit over inherited drift stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a phase-only edit over inherited drift stays silent ($OUT)"; FAIL=$((FAIL+1)); }
# The change is compared, not the total: inherited drift neither blames a commit that moved
# the count with its entry nor hides one that did not.
git -C "$RGC" reset -q; rgreg r1 3; rgroll 2 0; git -C "$RGC" add -A
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: over inherited drift, an entry added with its count bump stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: over inherited drift, an entry added with its count bump stays silent ($OUT)"; FAIL=$((FAIL+1)); }
git -C "$RGC" reset -q; rgreg r1 2; rgroll 3 0; rgci over
rgreg r1 3; git -C "$RGC" add specs/repo-docs/r1
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
rgask "$OUT" && rgwhy "$OUT" | grep -qF "r1 in $RGCP says 'Active tasks: 3', expected 4 (3 at HEAD; its registry went from 2 to 3 entries)" \
  && echo "PASS registry-guard: over inherited drift, an entry added without its count bump asks" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: over inherited drift, an entry added without its count bump asks ($OUT)"; FAIL=$((FAIL+1)); }
# A numeric key is matched as a string: key 1 never reads the block for 01.
RGN="$W/rg-num"; git init -q "$RGN"; mkdir -p "$RGN/specs/repo-docs/1"
rgnum() { printf '# Hub\n\n## Repos\n\n### 01 — z\n- Active tasks: 0 · In-flight features: —\n\n### 1 — o\n- Active tasks: %s · In-flight features: —\n' "$1" > "$RGN/specs/registry.md"; }
rgnum 0; printf '# r\n\n## Active tasks\n' > "$RGN/specs/repo-docs/1/registry.md"
git -C "$RGN" add -A; git -C "$RGN" -c user.email=t@t -c user.name=t commit -qm base
rgnum 1; printf '\n### t1 (T-1) — b  ·  `active` · gather\n' >> "$RGN/specs/repo-docs/1/registry.md"
mkdir -p "$RGN/specs/repo-docs/1/tasks/T-1"; printf -- '---\nID: T-1\nStatus: active\nPhase: gather\n---\n' > "$RGN/specs/repo-docs/1/tasks/T-1/summary.md"; git -C "$RGN" add -A
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGN" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: a numeric key does not read another key's block" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a numeric key does not read another key's block ($OUT)"; FAIL=$((FAIL+1)); }
# A count written with a leading zero is decimal, as docs-audit reads it, never octal.
git -C "$RGC" reset -q; rgreg r1 10; rgroll 010 0; rgci octal
rgreg r1 11; rgroll 11 0; git -C "$RGC" add -A
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: a leading-zero roll-up count is read as decimal" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a leading-zero roll-up count is read as decimal ($OUT)"; FAIL=$((FAIL+1)); }
# A HEAD block whose value is not a count falls back to the entry count, and says so.
git -C "$RGC" reset -q; rgreg r1 0; rgroll n/a 0; rgci noncount
rgreg r1 1; rgroll 2 0; git -C "$RGC" add -A
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
rgask "$OUT" && rgwhy "$OUT" | grep -qF "r1 in $RGCP says 'Active tasks: 2', expected 1 (not a count at HEAD;" \
  && echo "PASS registry-guard: a non-count HEAD value is named as such, not as a missing block" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a non-count HEAD value is named as such, not as a missing block ($OUT)"; FAIL=$((FAIL+1)); }
# Every ### <key> block is compared, as docs-audit does: a second, wrong block still asks.
git -C "$RGC" reset -q; rgreg r1 2; rgroll 2 0; rgci even
rgreg r1 3; printf '\n### r1 — again\n- Active tasks: 9 · In-flight features: —\n' >> "$RGC/specs/registry.md"
sed 's/Active tasks: 2 ·/Active tasks: 3 ·/' "$RGC/specs/registry.md" > "$RGC/rr" && mv "$RGC/rr" "$RGC/specs/registry.md"
git -C "$RGC" add -A
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
rgask "$OUT" && rgwhy "$OUT" | grep -qF "says 'Active tasks: 9', expected 3" \
  && echo "PASS registry-guard: a duplicate ### <key> block with a wrong count asks" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a duplicate ### <key> block with a wrong count asks ($OUT)"; FAIL=$((FAIL+1)); }
# A deleted registry is docs-audit's "no registry" finding, not a count of 0.
git -C "$RGC" reset -q --hard; git -C "$RGC" rm -q specs/repo-docs/r1/registry.md
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
[ -z "$OUT" ] && echo "PASS registry-guard: a deleted registry is left to docs-audit" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a deleted registry is left to docs-audit ($OUT)"; FAIL=$((FAIL+1)); }
# A backslash in the repo key reaches awk intact (ENVIRON, not -v).
RGK="$W/rg-key"; git init -q "$RGK"; mkdir -p "$RGK/specs/repo-docs/a\\tb"
printf '# Hub\n\n## Repos\n\n### a\\tb — k\n- Active tasks: 0 · In-flight features: —\n' > "$RGK/specs/registry.md"
printf '# r\n\n## Active tasks\n' > "$RGK/specs/repo-docs/a\\tb/registry.md"
git -C "$RGK" add -A; git -C "$RGK" -c user.email=t@t -c user.name=t commit -qm base
printf '\n### t1 (T-1) — b  ·  `active` · gather\n' >> "$RGK/specs/repo-docs/a\\tb/registry.md"
mkdir -p "$RGK/specs/repo-docs/a\\tb/tasks/T-1"; printf -- '---\nID: T-1\nStatus: active\nPhase: gather\n---\n' > "$RGK/specs/repo-docs/a\\tb/tasks/T-1/summary.md"; git -C "$RGK" add -A
OUT=$(vg "git commit -m x" | CLAUDE_PROJECT_DIR="$RGK" sh "$RG")
rgask "$OUT" && rgwhy "$OUT" | grep -qF "a\\tb in" \
  && echo "PASS registry-guard: a backslash in the repo key still matches its roll-up block" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a backslash in the repo key still matches its roll-up block ($OUT)"; FAIL=$((FAIL+1)); }
# The structural and count checks firing (structural drift in one tree, count drift in
# another) join in one reason.
git -C "$RGC" reset -q --hard; rgreg r1 3; git -C "$RGC" add -A
mkdir -p "$RGK/specs/repo-docs/r9/tasks/T-9"; echo x > "$RGK/specs/repo-docs/r9/tasks/T-9/summary.md"
git -C "$RGK" reset -q; git -C "$RGK" add specs/repo-docs/r9/tasks/T-9/summary.md
OUT=$(vgc "git commit -m x" "$RGC" | CLAUDE_PROJECT_DIR="$RGK" sh "$RG")
rgask "$OUT" && rgwhy "$OUT" | grep -qF "Registry drift (staged in $(cd "$RGK" && pwd -P))" \
  && rgwhy "$OUT" | grep -qF "Roll-up count drift: r1 in $RGCP" \
  && echo "PASS registry-guard: structural and count checks firing join in one valid reason" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: structural and count checks firing join in one valid reason ($OUT)"; FAIL=$((FAIL+1)); }

# Precedence: in the commit's own tree a heading deny (check 1) ends the hook before the count
# ask (check 3) is assembled; the count drift surfaces on the retry.
git -C "$RGC" reset -q --hard; rgreg r1 4
sed 's/^### t1 (T-1) — b  ·  `draft` · gather$/### t1 (T-1) — b  ·  `draft` · review/' "$RGC/specs/repo-docs/r1/registry.md" > "$RGC/rr" && mv "$RGC/rr" "$RGC/specs/repo-docs/r1/registry.md"
git -C "$RGC" add specs/repo-docs/r1
OUT=$(vgc "git commit -m x" "$RGC" | CLAUDE_PROJECT_DIR="$RGC" sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && rgwhy "$OUT" | grep -qF "Registry heading drift" && ! rgwhy "$OUT" | grep -qF "Roll-up count drift" \
  && echo "PASS registry-guard: an own-tree heading deny takes precedence over the count ask" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: an own-tree heading deny takes precedence over the count ask ($OUT)"; FAIL=$((FAIL+1)); }

# --- close-guard hook (close-check wired to the close commit) ---
CGH="$W/closehub"; git init -q "$CGH"
CG="$(cd ../../skills/project-bootstrap && pwd)/close-guard-hook-template.sh"
CCH="$(cd .. && pwd)/close-check.sh"
mkdir -p "$CGH/specs/repo-docs/r1/tasks/T-dddddddddddd"
CSUM="$CGH/specs/repo-docs/r1/tasks/T-dddddddddddd/summary.md"
cat > "$CSUM" << 'MD'
---
ID: T-dddddddddddd
Slug: close-fixture
Status: active
EndSha:
---
## Learnings
## Deferred
- [open] a deferred thing
MD
git -C "$CGH" add -A; git -C "$CGH" -c user.email=t@t -c user.name=t commit -qm open
sed 's/^Status: active$/Status: done/' "$CSUM" > "$CSUM.n" && mv "$CSUM.n" "$CSUM"
git -C "$CGH" add -A
OUT=$(vg "git commit -m close" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK="$CCH" sh "$CG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && echo "PASS close-guard: red close-check denies the Status flip" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: red close-check denies the Status flip"; FAIL=$((FAIL+1)); }
CGSHA=$(git -C "$CGH" rev-parse HEAD)
cat > "$CSUM" << MD
---
ID: T-dddddddddddd
Slug: close-fixture
Status: done
EndSha: $CGSHA
---
## Learnings
One real learning.
## Deferred
- [open] a deferred thing
MD
git -C "$CGH" add -A
OUT=$(vg "git commit -m close" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK="$CCH" sh "$CG")
[ -z "$OUT" ] && echo "PASS close-guard: green close-check stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: green close-check stays silent"; FAIL=$((FAIL+1)); }
# ADDED already-closed dirs (debt carryover / import) are out of scope by design.
mkdir -p "$CGH/specs/repo-docs/r1/tasks/T-eeeeeeeeeeee"
sed 's/T-dddddddddddd/T-eeeeeeeeeeee/; s/^EndSha:.*/EndSha:/' "$CSUM" > "$CGH/specs/repo-docs/r1/tasks/T-eeeeeeeeeeee/summary.md"
git -C "$CGH" add specs/repo-docs/r1/tasks/T-eeeeeeeeeeee/summary.md
git -C "$CGH" reset -q -- specs/repo-docs/r1/tasks/T-dddddddddddd 2>/dev/null || true
OUT=$(vg "git commit -m carryover" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK="$CCH" sh "$CG")
[ -z "$OUT" ] && echo "PASS close-guard: ADDED closed dir (carryover) stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: ADDED closed dir (carryover) stays silent"; FAIL=$((FAIL+1)); }
OUT=$(vg "ls -la" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK="$CCH" sh "$CG")
[ -z "$OUT" ] && echo "PASS close-guard: non-commit command untouched" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: non-commit command untouched"; FAIL=$((FAIL+1)); }
# The guard checks a temp copy, so it passes --as: a pr-policy close with no Branch: denies.
git -C "$CGH" reset -q
mkdir -p "$CGH/specs/repo-docs/r2/tasks/T-ffffffffffff"
printf '# R\n\n## AI Workflow Settings\n\n- **Propagation**: `pr`\n' > "$CGH/specs/repo-docs/r2/AGENTS.md"
CSUM2="$CGH/specs/repo-docs/r2/tasks/T-ffffffffffff/summary.md"
sed 's/T-dddddddddddd/T-ffffffffffff/; s/^Status: done$/Status: active/' "$CSUM" > "$CSUM2"
git -C "$CGH" add specs/repo-docs/r2; git -C "$CGH" -c user.email=t@t -c user.name=t commit -qm open2
sed 's/^Status: active$/Status: done/' "$CSUM2" > "$CSUM2.n" && mv "$CSUM2.n" "$CSUM2"
git -C "$CGH" add specs/repo-docs/r2
OUT=$(vg "git commit -m close2" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK="$CCH" sh "$CG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | grep -qF "Branch: is empty on a done task under policy pr" \
  && echo "PASS close-guard: pr-policy close with no Branch: denies, through --as" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: pr-policy close with no Branch: denies, through --as"; FAIL=$((FAIL+1)); }
# A close-check that predates --as: the guard must not pass it (unknown arg would deny every close).
OLDCC="$W/old-close-check.sh"; sed 's/ --as) AS="\$2"; shift 2;;//' "$CCH" > "$OLDCC"; chmod +x "$OLDCC"
grep -q -- '--as)' "$OLDCC" && echo "FAIL close-guard: old close-check stub still knows --as" && FAIL=$((FAIL+1))
OUT=$(vg "git commit -m close2" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK="$OLDCC" sh "$CG")
[ -z "$OUT" ] && echo "PASS close-guard: a close-check without --as is called without it" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: a close-check without --as is called without it ($OUT)"; FAIL=$((FAIL+1)); }
# A missing close-check denies; the remedy names the override when one is set, else the ~/.rig shim.
OUT=$(vg "git commit -m close2" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK=/no/such/close-check.sh sh "$CG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | grep -qF "CLOSE_CHECK names no executable; correct or unset it." \
  && echo "PASS close-guard: a missing close-check under an override denies, naming the override" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: a missing close-check under an override denies, naming the override ($OUT)"; FAIL=$((FAIL+1)); }
OUT=$(vg "git commit -m close2" | env -u CLOSE_CHECK CLAUDE_PROJECT_DIR="$CGH" HOME="$W/no-rig-home" sh "$CG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | grep -qF "~/.rig is missing or does not point at an installed rig: start a Claude Code session with rig installed, or set CLOSE_CHECK." \
  && echo "PASS close-guard: with no ~/.rig and no override, a close denies naming the shim" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: with no ~/.rig and no override, a close denies naming the shim ($OUT)"; FAIL=$((FAIL+1)); }
# A worktree session: CLAUDE_PROJECT_DIR is the MAIN clone, the payload's cwd the worktree
# (measured live, 2026-10-06: reading CLAUDE_PROJECT_DIR alone allowed this close).
# From a subdirectory the staged paths are still root-relative, so the guard must run from the
# toplevel or neither its per-file diff nor close-check's --as resolves them.
git -C "$CGH" reset -q
git -C "$CGH" worktree add -q "$W/closehub-wt" -b wt >/dev/null 2>&1
CWT="$W/closehub-wt"; CS2=specs/repo-docs/r2/tasks/T-ffffffffffff/summary.md
sed 's/^Status: active$/Status: done/' "$CWT/$CS2" > "$CWT/$CS2.n" && mv "$CWT/$CS2.n" "$CWT/$CS2"
git -C "$CWT" add "$CS2"
cgwt() {  # want(silent|deny) name cwd [CLAUDE_PROJECT_DIR]
  cgw_o=$(vgc "git commit -m close3" "$3" | CLAUDE_PROJECT_DIR="${4:-$CGH}" CLOSE_CHECK="$CCH" sh "$CG")
  if [ "$1" = silent ]; then
    [ -z "$cgw_o" ] && { echo "PASS close-guard: $2"; PASS=$((PASS+1)); } \
      || { echo "FAIL close-guard: $2 ($cgw_o)"; FAIL=$((FAIL+1)); }
  else
    printf '%s' "$cgw_o" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
      && printf '%s' "$cgw_o" | grep -qF "Branch: is empty on a done task under policy pr" \
      && { echo "PASS close-guard: $2"; PASS=$((PASS+1)); } \
      || { echo "FAIL close-guard: $2 ($cgw_o)"; FAIL=$((FAIL+1)); }
  fi }
cgwt deny   "close staged in a worktree denies"                     "$CWT"
cgwt deny   "close staged in a worktree denies from a subdirectory" "$CWT/specs/repo-docs"
cgwt silent "main clone's clean index stays silent"                 "$CGH"
# ...and the CLAUDE_PROJECT_DIR tree stays checked when the cwd is elsewhere: a nested clone
# (repos/<key>) or no repo at all; the guard reads no `-C`, so the command's form is immaterial.
git init -q "$CGH/repos/foo"
sed 's/^Status: active$/Status: done/' "$CGH/$CS2" > "$CGH/$CS2.n" && mv "$CGH/$CS2.n" "$CGH/$CS2"
git -C "$CGH" add "$CS2"
cgwt deny   "nested-clone cwd still checks CLAUDE_PROJECT_DIR's tree" "$CGH/repos/foo"
cgwt deny   "non-repo cwd still checks CLAUDE_PROJECT_DIR's tree"     "$W"
# Both trees bad (worktree and main clone): exactly one deny document, not one per tree.
OUT=$(vgc "git commit -m close3" "$CWT" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK="$CCH" sh "$CG")
[ "$(printf '%s' "$OUT" | jq -s 'length' 2>/dev/null)" = 1 ] \
  && printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && echo "PASS close-guard: two bad trees emit one deny" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: two bad trees emit one deny ($OUT)"; FAIL=$((FAIL+1)); }
# A task path with a space is read whole, not split into two non-paths that match nothing.
CSP="$W/closehub-sp"; git init -q "$CSP"; mkdir -p "$CSP/specs/repo-docs/r2/tasks/T 1"
cp "$CGH/specs/repo-docs/r2/AGENTS.md" "$CSP/specs/repo-docs/r2/AGENTS.md"
git -C "$CGH" show "HEAD:$CS2" > "$CSP/specs/repo-docs/r2/tasks/T 1/summary.md"
git -C "$CSP" add -A; git -C "$CSP" -c user.email=t@t -c user.name=t commit -qm open
sed 's/^Status: active$/Status: done/' "$CSP/specs/repo-docs/r2/tasks/T 1/summary.md" > "$CSP/n" \
  && mv "$CSP/n" "$CSP/specs/repo-docs/r2/tasks/T 1/summary.md"
git -C "$CSP" add -A
cgwt deny   "a task path with a space is checked whole"               "$CSP" "$CSP"
# With two trees in play, the deny names the one whose index it read.
OUT=$(vgc "git commit -m close3" "$CWT" | CLAUDE_PROJECT_DIR="$CGH" CLOSE_CHECK="$CCH" sh "$CG")
printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null \
  | grep -qF "(staged in $(cd "$CWT" && pwd -P))" \
  && echo "PASS close-guard: the deny names the tree it read" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: the deny names the tree it read ($OUT)"; FAIL=$((FAIL+1)); }
# No payload cwd and an unresolvable CLAUDE_PROJECT_DIR: the hook's own cwd is still checked.
OUT=$(cd "$CSP" && vg "git commit -m close3" | CLAUDE_PROJECT_DIR=/no/such/dir CLOSE_CHECK="$CCH" sh "$CG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && echo "PASS close-guard: no cwd, dead CLAUDE_PROJECT_DIR falls back to the hook's cwd" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: no cwd, dead CLAUDE_PROJECT_DIR falls back to the hook's cwd"; FAIL=$((FAIL+1)); }
cgfix() {  # repo taskdir: a pr-policy repo whose task flips to done, staged
  git init -q "$1"; mkdir -p "$1/specs/repo-docs/r2/tasks/$2"
  cp "$CGH/specs/repo-docs/r2/AGENTS.md" "$1/specs/repo-docs/r2/AGENTS.md"
  git -C "$CGH" show "HEAD:$CS2" > "$1/specs/repo-docs/r2/tasks/$2/summary.md"
  git -C "$1" add specs/repo-docs; git -C "$1" -c user.email=t@t -c user.name=t commit -qm open
  sed 's/^Status: active$/Status: done/' "$1/specs/repo-docs/r2/tasks/$2/summary.md" > "$1/n" \
    && mv "$1/n" "$1/specs/repo-docs/r2/tasks/$2/summary.md"
  git -C "$1" add specs/repo-docs; }
# git C-quotes a path with a quote, a backslash or a control character even under
# core.quotepath=off; the quoted name never matched the summary pattern.
CSQ="$W/closehub-q"; cgfix "$CSQ" "$(printf 'T"1\\\tx')"
cgwt deny   "a task path git C-quotes (quote, backslash, tab) is checked" "$CSQ" "$CSQ"
# A newline in the path cannot be read one path per line: the guard fails closed, naming why.
CSN="$W/closehub-nl"; cgfix "$CSN" "$(printf 'T\nx')"
OUT=$(vgc "git commit -m close" "$CSN" | CLAUDE_PROJECT_DIR="$CSN" CLOSE_CHECK="$CCH" sh "$CG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -q newline \
  && echo "PASS close-guard: a task path with a newline denies, naming it" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: a task path with a newline denies, naming it ($OUT)"; FAIL=$((FAIL+1)); }
# A relative CLOSE_CHECK survives the per-tree cd: a clean first tree, the close in the second.
CCL="$W/clean"; git init -q "$CCL"
OUT=$(vgc "git commit -m close" "$CCL" | CLAUDE_PROJECT_DIR="$CSP" CLOSE_CHECK=../close-check.sh sh "$CG")
printf '%s' "$OUT" | grep -qF "Branch: is empty on a done task under policy pr" \
  && echo "PASS close-guard: a relative CLOSE_CHECK still runs in the second tree" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: a relative CLOSE_CHECK still runs in the second tree ($OUT)"; FAIL=$((FAIL+1)); }
# Without jq the guard still checks: the payload is parsed by sed, the deny built by printf.
NJC="$W/nojq-cg-bin"; mkdir -p "$NJC"
for njt in cat git sed grep tr head mktemp rm awk cut dirname find bash env; do ln -s "$(command -v "$njt")" "$NJC/$njt"; done
OUT=$(vgc "git commit -m close" "$CSQ" | CLAUDE_PROJECT_DIR=/no/such/dir CLOSE_CHECK="$CCH" PATH="$NJC" /bin/sh "$CG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | grep -qF "Branch: is empty on a done task under policy pr" \
  && echo "PASS close-guard: without jq a red close still denies, as valid JSON" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: without jq a red close still denies, as valid JSON ($OUT)"; FAIL=$((FAIL+1)); }
cgnj() {  # name cwd: a red close without jq, its tree named only by the payload's cwd
  OUT=$(cd "$W" && vgl "git add -A && git commit" "Close the task" "$2" \
        | CLAUDE_PROJECT_DIR=/no/such/dir CLOSE_CHECK="$CCH" PATH="$NJC" /bin/sh "$CG")
  printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
    && printf '%s' "$OUT" | grep -qF "Branch: is empty on a done task under policy pr" \
    && { echo "PASS close-guard: $1"; PASS=$((PASS+1)); } \
    || { echo "FAIL close-guard: $1 ($OUT)"; FAIL=$((FAIL+1)); }; }
cgnj "without jq a one-line payload ending in commit denies" "$CSQ"
CQC="$W/closehub-q\"b\\n"; cgfix "$CQC" T-1
cgnj "without jq a cwd with a quote and a backslash is checked" "$CQC"
OUT=$(vgl "git status" "Check before git commit" "$CSQ" | CLAUDE_PROJECT_DIR="$CSQ" CLOSE_CHECK="$CCH" PATH="$NJC" /bin/sh "$CG"); rc=$?
[ "$rc" = 0 ] && [ -z "$OUT" ] \
  && echo "PASS close-guard: without jq a commit named only in the description stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: without jq a commit named only in the description stays silent ($OUT)"; FAIL=$((FAIL+1)); }
OUT=$(vgc "ls -la" "$CSQ" | CLAUDE_PROJECT_DIR="$CSQ" CLOSE_CHECK="$CCH" PATH="$NJC" /bin/sh "$CG")
[ -z "$OUT" ] && echo "PASS close-guard: without jq a non-commit command stays silent" && PASS=$((PASS+1)) \
  || { echo "FAIL close-guard: without jq a non-commit command stays silent ($OUT)"; FAIL=$((FAIL+1)); }
# A staged path that is not valid UTF-8 and sorts first: BSD tr in a UTF-8 locale stops at it
# ("Illegal byte sequence") and drops the task path after it. APFS refuses the name, so the
# entry goes in by --cacheinfo.
CSL="$W/closehub-loc"; git init -q "$CSL"; CWP="$(printf 'specs/a\351/summary.md')"
git -C "$CSL" update-index --add --cacheinfo 100644,"$(echo old | git -C "$CSL" hash-object -w --stdin)","$CWP"
cgfix "$CSL" T-1
git -C "$CSL" update-index --cacheinfo 100644,"$(echo new | git -C "$CSL" hash-object -w --stdin)","$CWP"
if u8 "close-guard: a non-UTF-8 path listed first does not hide the close"; then
  OUT=$(vgc "git commit -m close" "$CSL" | LC_ALL="$U8L" CLAUDE_PROJECT_DIR="$CSL" CLOSE_CHECK="$CCH" sh "$CG" 2>/dev/null)
  printf '%s' "$OUT" | grep -qF "Branch: is empty on a done task under policy pr" \
    && echo "PASS close-guard: a non-UTF-8 path listed first does not hide the close" && PASS=$((PASS+1)) \
    || { echo "FAIL close-guard: a non-UTF-8 path listed first does not hide the close ($OUT)"; FAIL=$((FAIL+1)); }
fi
# ...and a non-UTF-8 byte in the task path itself, which BSD grep's [^/] does not match there.
CSE="$W/closehub-enc"; git init -q "$CSE"; mkdir -p "$CSE/specs/repo-docs/r2"
cp "$CGH/specs/repo-docs/r2/AGENTS.md" "$CSE/specs/repo-docs/r2/AGENTS.md"; git -C "$CSE" add specs
CEP="$(printf 'specs/repo-docs/r2/tasks/T-\351/summary.md')"
git -C "$CSE" update-index --add --cacheinfo 100644,"$(git -C "$CGH" show "HEAD:$CS2" | git -C "$CSE" hash-object -w --stdin)","$CEP"
git -C "$CSE" -c user.email=t@t -c user.name=t commit -qm open
git -C "$CSE" update-index --cacheinfo 100644,"$(git -C "$CGH" show "HEAD:$CS2" | sed 's/^Status: active$/Status: done/' | git -C "$CSE" hash-object -w --stdin)","$CEP"
if u8 "close-guard: a non-UTF-8 byte in the task path does not hide the close"; then
  OUT=$(vgc "git commit -m close" "$CSE" | LC_ALL="$U8L" CLAUDE_PROJECT_DIR="$CSE" CLOSE_CHECK="$CCH" sh "$CG" 2>/dev/null)
  printf '%s' "$OUT" | grep -qF "Branch: is empty on a done task under policy pr" \
    && echo "PASS close-guard: a non-UTF-8 byte in the task path does not hide the close" && PASS=$((PASS+1)) \
    || { echo "FAIL close-guard: a non-UTF-8 byte in the task path does not hide the close ($OUT)"; FAIL=$((FAIL+1)); }
fi
# color.ui=always, an external diff driver or a textconv would hide the +Status: line.
CSC="$W/closehub-color"; cgfix "$CSC" T-1
git -C "$CSC" config color.ui always; git -C "$CSC" config diff.external /usr/bin/true
git -C "$CSC" config diff.hide.textconv 'sed s/done/DONE/'; echo '*.md diff=hide' > "$CSC/.gitattributes"
cgwt deny   "color.ui=always, diff.external and a textconv do not hide the flip" "$CSC" "$CSC"
# A binary or -diff attribute prints "Binary files differ" in place of the +Status: line.
CSB="$W/closehub-bin"; cgfix "$CSB" T-1; echo '*.md -diff' > "$CSB/.gitattributes"
cgwt deny   "a -diff attribute does not hide the flip"                 "$CSB" "$CSB"
# An inherited global pathspec mode must not empty the listing or fail the literal per-file diff.
for gpv in LITERAL GLOB NOGLOB ICASE; do
  OUT=$(vgc "git commit -m close" "$CSP" | env "GIT_${gpv}_PATHSPECS=1" CLAUDE_PROJECT_DIR="$CSP" CLOSE_CHECK="$CCH" sh "$CG" 2>/dev/null)
  printf '%s' "$OUT" | grep -qF "Branch: is empty on a done task under policy pr" \
    && echo "PASS close-guard: GIT_${gpv}_PATHSPECS does not hide the close" && PASS=$((PASS+1)) \
    || { echo "FAIL close-guard: GIT_${gpv}_PATHSPECS does not hide the close ($OUT)"; FAIL=$((FAIL+1)); }
done
# A root path beginning "1:" read as ":1:..." would be stage 1 of another path, not the staged blob.
CS0="$W/closehub-stage"; git init -q "$CS0"; mkdir -p "$CS0/1:d/specs/repo-docs/r2/tasks/T-1"
cp "$CGH/specs/repo-docs/r2/AGENTS.md" "$CS0/1:d/specs/repo-docs/r2/AGENTS.md"
git -C "$CGH" show "HEAD:$CS2" > "$CS0/1:d/specs/repo-docs/r2/tasks/T-1/summary.md"
git -C "$CS0" add -A; git -C "$CS0" -c user.email=t@t -c user.name=t commit -qm open
sed 's/^Status: active$/Status: done/' "$CS0/1:d/specs/repo-docs/r2/tasks/T-1/summary.md" > "$CS0/n" \
  && mv "$CS0/n" "$CS0/1:d/specs/repo-docs/r2/tasks/T-1/summary.md"
git -C "$CS0" add -A
cgwt deny   "a task path beginning \"1:\" is read from stage 0"          "$CS0" "$CS0"
# A task dir named T* is a glob for T2 too: read as one, T*'s plain edit borrows T2's flip, and
# close-check runs on T*'s still-active summary. Both must be judged on their own diffs.
CLT="$W/closehub-glob"; git init -q "$CLT"
for t in 'T*' T2; do mkdir -p "$CLT/specs/repo-docs/r1/tasks/$t"
  sed "s/T-dddddddddddd/$t/; s/^Status: done$/Status: active/; s/^EndSha:.*/EndSha:/" "$CSUM" > "$CLT/specs/repo-docs/r1/tasks/$t/summary.md"; done
git -C "$CLT" add -A; git -C "$CLT" -c user.email=t@t -c user.name=t commit -qm open
sed "s/T-dddddddddddd/T2/; s/^EndSha:.*/EndSha: $(git -C "$CLT" rev-parse HEAD)/" "$CSUM" > "$CLT/specs/repo-docs/r1/tasks/T2/summary.md"
echo "a plain edit" >> "$CLT/specs/repo-docs/r1/tasks/T*/summary.md"
git -C "$CLT" add -A
cgwt silent "a T* task dir is not a glob over T2"                       "$CLT" "$CLT"

# --- docs-audit ---
AH="$W/audithub"; mkdir -p "$AH/specs/system/decisions" "$AH/specs/repo-docs/r1/tasks" "$AH/specs/repo-docs/r1/architecture/gotchas"
# A hub root always has its AGENTS.md; docs-audit now checks the tier budgets, and a hub
# missing the file that loads on every session is a real finding, not a fixture detail.
# It also carries the structure stamp, read from the version file rather than restated, and
# the .restatement-ignore a current hub is seeded with.
HSV=$(sed -n 's/^HUB_STRUCTURE_VERSION=//p' ../structure-versions)
stamp() { printf -- '- **Hub structure version:** %s\n' "$1" > "$2/AGENTS.md"; cp ../../skills/hub-bootstrap/restatement-ignore "$2/.restatement-ignore"; }
stamp "$HSV" "$AH"
printf 'repos/*\n!repos/.gitkeep\nspecs/epics/*/\n' > "$AH/.gitignore"
printf 'sync_gitignore: false\n\nprojects: {}\n' > "$AH/mani.yaml"
printf '### entry\n- Scope: a — b\n' > "$AH/specs/registry.md"
echo "2026-01-01-manual-good-entry.md" > /dev/null
printf 'A decision.\n' > "$AH/specs/system/decisions/2026-01-01-manual-good-entry.md"
../backlog.sh "$AH" >/dev/null 2>&1
t  "docs-audit: clean hub passes"                  ../docs-audit.sh "$AH"
printf 'Bad name.\n' > "$AH/specs/system/decisions/Bad Name.md"
tf "docs-audit: sink filename violation fires"     ../docs-audit.sh "$AH"
rm "$AH/specs/system/decisions/Bad Name.md"
printf '**Supersedes:** 2020-01-01-manual-gone.md\nNew ruling.\n' > "$AH/specs/system/decisions/2026-01-02-manual-super.md"
tf "docs-audit: supersession to missing file fires" ../docs-audit.sh "$AH"
rm "$AH/specs/system/decisions/2026-01-02-manual-super.md"
printf 'Dup.\n' > "$AH/specs/repo-docs/r1/architecture/gotchas/2026-01-01-manual-good-entry.md"
tf "docs-audit: cross-tier duplicate entry fires"  ../docs-audit.sh "$AH"
rm "$AH/specs/repo-docs/r1/architecture/gotchas/2026-01-01-manual-good-entry.md"
# The hub tier cap is only a control because docs-audit invokes it — a mode nothing calls is
# the guideline it was added to replace. This test is what makes the invocation load-bearing.
python3 -c "print('word '*901)" > "$AH/specs/AGENTS.md"
tf "docs-audit: hub tier budget breach fires"      ../docs-audit.sh "$AH"
../docs-audit.sh "$AH" 2>&1 | grep -q "specs/AGENTS.md is 901 words" \
  && echo "PASS docs-audit: names the breaching tier file and its count" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: names the breaching tier file and its count"; FAIL=$((FAIL+1)); }
rm "$AH/specs/AGENTS.md"
# Hub structure (check 8): the stamp is the only signal a hub on another machine gets that a
# migration is due, so each drift is planted and the message is asserted to name the fix.
stamp "0.0" "$AH"
tf "docs-audit: hub stamp behind structure-versions fires" ../docs-audit.sh "$AH"
../docs-audit.sh "$AH" 2>&1 | grep -q "stamp 0.0, current $HSV — run mechanics/hub-migration.md" \
  && echo "PASS docs-audit: behind stamp names the migration" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: behind stamp names the migration"; FAIL=$((FAIL+1)); }
stamp "99.0" "$AH"
tf "docs-audit: hub stamp ahead of structure-versions fires" ../docs-audit.sh "$AH"
OUT=$(../docs-audit.sh "$AH" 2>&1)
printf '%s' "$OUT" | grep -qF "stamp 99.0 is ahead of this corpus ($HSV) — pull the corpus checkout at $(cd ../../../.. && pwd -P)," \
  && ! printf '%s' "$OUT" | grep -q "hub-migration" \
  && echo "PASS docs-audit: ahead stamp says pull, never migrate" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: ahead stamp says pull, never migrate"; FAIL=$((FAIL+1)); }
# A bare major is normalized to .0: unnormalized, `1` stays behind forever.
stamp "1" "$AH"
../docs-audit.sh "$AH" 2>&1 | grep -q "stamp 1.0, current $HSV — run" \
  && echo "PASS docs-audit: bare-major stamp normalizes to .0" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: bare-major stamp normalizes to .0"; FAIL=$((FAIL+1)); }
case "$HSV" in
  *.0) stamp "${HSV%.0}" "$AH"
       t "docs-audit: bare-major stamp equal to the current major passes" ../docs-audit.sh "$AH" ;;
  *)   echo "SKIP docs-audit: bare-major equality (current $HSV has a nonzero minor)" ;;
esac
# Numeric, not lexical: 9.0 sorts after 12.0 as text and would read as ahead.
stamp "9.0" "$AH"
../docs-audit.sh "$AH" 2>&1 | grep -q "stamp 9.0, current $HSV — run mechanics/hub-migration.md" \
  && echo "PASS docs-audit: single-digit stamp compares numerically" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: single-digit stamp compares numerically"; FAIL=$((FAIL+1)); }
for form in '- Hub structure version: %s\n' '- **Hub structure version**: %s\n' \
            '- `Hub structure version`: %s\n' '- **Hub structure version:** %s.\n'; do
  printf -- "$form" "$HSV" > "$AH/AGENTS.md"
  t  "docs-audit: stamp form $(printf -- "$form" X | tr -d '\n') passes" ../docs-audit.sh "$AH"
done
: > "$AH/AGENTS.md"
tf "docs-audit: hub AGENTS.md with no stamp fires"  ../docs-audit.sh "$AH"
stamp "$HSV" "$AH"
cp "$AH/.gitignore" "$AH/.gitignore.ok"
printf '# mani #\nrepos/r1\n# mani #\n' >> "$AH/.gitignore"
tf "docs-audit: mani-written .gitignore block fires" ../docs-audit.sh "$AH"
mv "$AH/.gitignore.ok" "$AH/.gitignore"
printf 'sync_gitignore: true\nprojects: {}\n' > "$AH/mani.yaml"
tf "docs-audit: mani.yaml with gitignore sync on fires" ../docs-audit.sh "$AH"
printf 'projects: {}\n' > "$AH/mani.yaml"
tf "docs-audit: mani.yaml without sync_gitignore fires" ../docs-audit.sh "$AH"
printf 'sync_gitignore: false  # comment\nprojects: {}\n' > "$AH/mani.yaml"
t  "docs-audit: sync_gitignore false with a comment passes" ../docs-audit.sh "$AH"
rm "$AH/mani.yaml"
t  "docs-audit: hub with no mani.yaml skips the key check" ../docs-audit.sh "$AH"
rm "$AH/.restatement-ignore"
tf "docs-audit: hub with no .restatement-ignore fires" ../docs-audit.sh "$AH"
../docs-audit.sh "$AH" 2>&1 | grep -qF "no top-level .restatement-ignore — mechanics/hub-migration.md §12.0 → 13.0 step 1" \
  && echo "PASS docs-audit: no .restatement-ignore names the migration step" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: no .restatement-ignore names the migration step"; FAIL=$((FAIL+1)); }
stamp "$HSV" "$AH"

# --- docs-audit: registry derivation (roll-up count, field vs home) ---
# One hub, rewritten between assertions: the fixture pair IS the check under test (a
# registry field and the home it denormalizes from), so a shared builder per side keeps
# every planted fault a single-field edit against an otherwise-clean pair.
RH="$W/rollhub"; TFX="$IDT-0123456789ab"
mkdir -p "$RH/specs/repo-docs/r1/tasks/$TFX"
stamp "$HSV" "$RH"   # see $AH above: docs-audit checks hub tier budgets and the stamp
# $1 overrides the home's Landed: (empty by default, as an open task's home is).
mkhome() { cat > "$RH/specs/repo-docs/r1/tasks/$TFX/summary.md" << MD
---
ID: $TFX
Slug: fixture-task
Scope: workflow/docs — registry drift, roll-up
Summary: A one-line summary.
Phase: gather
Status: draft
Landed: ${1:-}
---
## Learnings
None.
MD
}
# Per-repo registry entry: $1 status, $2 Scope, $3 Summary, $4 Landed, $5 phase — each defaulting to
# the value its home carries, so a fault is planted by naming exactly one of them.
mkreg() { cat > "$RH/specs/repo-docs/r1/registry.md" << MD
# r1 — Task Registry

## Active tasks

### fixture-task ($TFX) — a brief  ·  \`${1:-draft}\` · ${5:-gather}
- Docs: [summary.md](tasks/$TFX/summary.md) · Feature: —
- Scope: ${2:-workflow/docs — registry drift, roll-up} · Summary: ${3:-A one-line summary.}
- Tracker: — · PR: — · Landed: ${4:-—}
- Owner: T · Updated: 2026-09-02
MD
}
# Hub roll-up: $1 is the claimed active-task count, $2 the repo key it claims it for.
mkhub() { cat > "$RH/specs/registry.md" << MD
# Hub Registry

## Repos

### ${2:-r1} — a repo
- Docs: [registry.md](repo-docs/${2:-r1}/registry.md) · Clone: \`repos/${2:-r1}\`
- Active tasks: ${1:-1} · In-flight features: —
MD
}
mkhome; mkreg; mkhub
../backlog.sh "$RH" >/dev/null 2>&1
t  "docs-audit: registry agreeing with its home passes"     ../docs-audit.sh "$RH"
mkhub 0
tf "docs-audit: roll-up undercounting the source fires"     ../docs-audit.sh "$RH"
mkhub 2
tf "docs-audit: roll-up overcounting the source fires"      ../docs-audit.sh "$RH"
# `draft` counts (mechanics/registry.md); a roll-up excluding it is the drift that shipped.
mkhub "" nosuchrepo
tf "docs-audit: roll-up naming a repo with no registry fires" ../docs-audit.sh "$RH"
mkhub
# Field vs home — one planted divergence per field, each verbatim-copied in the clean pair.
mkreg active
tf "docs-audit: registry Status diverging from home fires"  ../docs-audit.sh "$RH"
mkreg "" "workflow/docs — reworded scope"
tf "docs-audit: registry Scope diverging from home fires"   ../docs-audit.sh "$RH"
mkreg "" "" "A reworded summary."
tf "docs-audit: registry Summary diverging from home fires" ../docs-audit.sh "$RH"
mkreg "" "" "" pending
tf "docs-audit: Landed pending over an empty home Landed fires" ../docs-audit.sh "$RH"
mkhome pending
t  "docs-audit: Landed pending over a set home Landed passes"   ../docs-audit.sh "$RH"
mkhome; mkreg
rm -rf "$RH/specs/repo-docs/r1/tasks/$TFX"
tf "docs-audit: registry entry with no home task dir fires"  ../docs-audit.sh "$RH"

# Status and phase are read from the heading's anchored tail and both compared.
mkdir -p "$RH/specs/repo-docs/r1/tasks/$TFX"; mkhome; mkreg "" "" "" "" review
tf "docs-audit: registry phase diverging from home fires"   ../docs-audit.sh "$RH"
../docs-audit.sh "$RH" 2>&1 | grep -qF "$TFX Phase differs from its home — registry \"review\" vs summary.md \"gather\"" \
  && echo "PASS docs-audit: phase drift names the task ID and both values" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: phase drift names the task ID and both values"; FAIL=$((FAIL+1)); }
mkreg; RGF="$RH/specs/repo-docs/r1/registry.md"
python3 - "$RGF" << 'PY2'
import sys; p = sys.argv[1]; s = open(p).read()
old = "— a brief  ·"; assert s.count(old) == 1
open(p, "w").write(s.replace(old, "— a brief about `sed` and `grep`  ·"))
PY2
t  "docs-audit: a backticked word in the brief is not read as the status" ../docs-audit.sh "$RH"
mkreg; python3 - "$RGF" << 'PY2'
import sys; p = sys.argv[1]; s = open(p).read()
old = "  ·  `draft` · gather\n"; assert s.count(old) == 1
open(p, "w").write(s.replace(old, "\n"))
PY2
tf "docs-audit: heading with no status and phase tail fires" ../docs-audit.sh "$RH"
# The ID is resolved by its directory, not by the generator format (digit-prefix legacy key).
mkreg; LID="CL4S-0001"; mkdir -p "$RH/specs/repo-docs/r1/tasks/$LID"
sed "s/$TFX/$LID/" "$RH/specs/repo-docs/r1/tasks/$TFX/summary.md" > "$RH/specs/repo-docs/r1/tasks/$LID/summary.md"
sed "s/$TFX/$LID/g" "$RGF" > "$RGF.tmp" && mv "$RGF.tmp" "$RGF"
mkhub
t  "docs-audit: a digit-prefix legacy task ID resolves to its home" ../docs-audit.sh "$RH"
rm -rf "$RH/specs/repo-docs/r1/tasks/$LID"; mkreg

# --- registry-drift: two open tasks in the same phase, one summary changes ---
# The trap: a phase bump by a pattern that does not name the task (sed 's/`active` · gather$/…/')
# also flips a sibling in the same status and phase. Each case names the drifted task and only it.
TH="$W/twotask"; TA="T-a0a0a0a0a0a0"; TB="T-b0b0b0b0b0b0"
mkdir -p "$TH/r/tasks/$TA" "$TH/r/tasks/$TB"
# $1/$2: Phase in A's/B's summary.md.
twohome() { for x in "$TA:$1" "$TB:$2"; do cat > "$TH/${RK:-r}/tasks/${x%%:*}/summary.md" << MD
---
ID: ${x%%:*}
Phase: ${x#*:}
Status: active
---
MD
done; }
# $1/$2: phase on A's/B's registry heading.
tworeg() { cat > "$TH/${RK:-r}/registry.md" << MD
# r — Task Registry

## Active tasks

### task-a ($TA) — first brief  ·  \`active\` · $1
- Docs: [summary.md](tasks/$TA/summary.md) · Feature: —

### task-b ($TB) — second brief  ·  \`active\` · $2
- Docs: [summary.md](tasks/$TB/summary.md) · Feature: —
MD
}
# $1 name, $2 expected exit, $3 ID that must be named with Phase, $4 ID that must not appear.
twocase() { local out rc; out=$(../registry-drift.sh --heading "$TH" "${RK:-r}/registry.md" 2>&1); rc=$?
  if [ "$rc" = "$2" ] && { [ -z "$3" ] || printf '%s\n' "$out" | grep -qF "$3 Phase differs from its home"; } \
     && { [ -z "$4" ] || ! printf '%s\n' "$out" | grep -qF "$4"; }; then
    echo "PASS $1"; PASS=$((PASS+1)); else echo "FAIL $1 (rc=$rc: $out)"; FAIL=$((FAIL+1)); fi; }
twohome gather gather; tworeg gather gather
twocase "registry-drift: two tasks in the same phase, both agreeing, is clean" 0 "" ""
twohome review gather
twocase "registry-drift: only A's summary moved — A is named, B is not" 1 "$TA" "$TB"
tworeg review review
twocase "registry-drift: global sed flipped both headings — B is named, A is not" 1 "$TB" "$TA"
tworeg review gather
twocase "registry-drift: A refreshed alone is clean" 0 "" ""
# --heading leaves Scope, Summary and Landed to docs-audit: a Scope drift alone is not a heading finding.
mkhome; mkreg "" "workflow/docs — reworded scope"
../registry-drift.sh "$RH" specs/repo-docs/r1/registry.md >/dev/null 2>&1; RC=$?
[ "$RC" = 1 ] && echo "PASS registry-drift: Scope drift is a finding without --heading" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-drift: Scope drift is a finding without --heading (rc=$RC)"; FAIL=$((FAIL+1)); }
t  "registry-drift: Scope drift is not a finding with --heading" ../registry-drift.sh --heading "$RH" specs/repo-docs/r1/registry.md
mkreg
# A CRLF registry is still read: its headings are compared, not skipped as unmatched lines.
twohome review gather; tworeg gather gather
awk '{ printf "%s\r\n", $0 }' "$TH/r/registry.md" > "$TH/r/registry.crlf" && mv "$TH/r/registry.crlf" "$TH/r/registry.md"
twocase "registry-drift: a CRLF registry is read — A is named, B is not" 1 "$TA" "$TB"
# A summary.md led by a UTF-8 BOM still opens its frontmatter.
twohome gather gather; tworeg gather gather
{ printf '\357\273\277'; cat "$TH/r/tasks/$TA/summary.md"; } > "$TH/r/bom.md" && mv "$TH/r/bom.md" "$TH/r/tasks/$TA/summary.md"
LC_ALL=C.UTF-8 twocase "registry-drift: a BOM-led summary.md agreeing with its heading is clean" 0 "" ""
twohome gather gather
# Exit 2 is "cannot run", distinct from a finding: a caller reading the code must not mistake one for the other.
../registry-drift.sh --heading "$TH" r/no-such-registry.md >/dev/null 2>&1; RC=$?
[ "$RC" = 2 ] && echo "PASS registry-drift: a missing registry exits 2, not 1" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-drift: a missing registry exits 2, not 1 (rc=$RC)"; FAIL=$((FAIL+1)); }

# --- registry-guard: heading drift (RG, vgc and REGISTRY_DRIFT are set above) ---
# Heading drift: the staged registry heading vs the staged summary.md, denied. The fixture is
# the two-task one above, committed, so each case stages exactly the edit it names.
PHH="$W/phasehub"; git init -q "$PHH"; TH="$PHH/specs/repo-docs"; mkdir -p "$TH/r/tasks/$TA" "$TH/r/tasks/$TB"
twohome gather gather; tworeg gather gather
git -C "$PHH" add -A && git -C "$PHH" -c user.email=t@t -c user.name=t commit -qm base
phreset() { git -C "$PHH" reset -q; git -C "$PHH" checkout -q -- .; rm -f "$PHH/notes.md"; }
# $1 name, $2 silent|deny, $3 text the reason must carry, $4 text it must not.
rgcase() { local out rsn
  out=$(vgc "git commit -m x" "${RGT:-$PHH}" | CLAUDE_PROJECT_DIR="${RGT:-$PHH}" sh "$RG")
  rsn=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)
  if { [ "$2" = silent ] && [ -z "$out" ]; } || { [ "$2" = deny ] \
       && printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
       && printf '%s' "$rsn" | grep -qF "$3" && { [ -z "$4" ] || ! printf '%s' "$rsn" | grep -qF "$4"; }; }; then
    echo "PASS $1"; PASS=$((PASS+1)); else echo "FAIL $1 ($out)"; FAIL=$((FAIL+1)); fi; }
twohome review gather; tworeg review gather; git -C "$PHH" add -A
rgcase "registry-guard: summary and its heading refreshed together stays silent" silent
phreset; twohome review gather; tworeg review review; git -C "$PHH" add -A
rgcase "registry-guard: a global sed that flipped a sibling heading denies, naming only the sibling" deny "$TB Phase differs from its home" "$TA"
rgcase "registry-guard: the heading deny names the tree whose index it read" deny "staged in $(cd "$PHH" && pwd -P):" ""
phreset; twohome review gather; git -C "$PHH" add "specs/repo-docs/r/tasks/$TA/summary.md"
rgcase "registry-guard: a summary phase staged without its heading denies, naming that task" deny "$TA Phase differs from its home" "$TB"
phreset; twohome review gather; tworeg review review; echo n > "$PHH/notes.md"; git -C "$PHH" add notes.md
rgcase "registry-guard: drift left unstaged, an unrelated file staged, stays silent" silent
# The index is what the commit records: a correct staged pair passes even when the working
# tree holds a drifted heading that is not staged.
phreset; twohome review gather; tworeg review gather; git -C "$PHH" add -A; tworeg review review
rgcase "registry-guard: reads the staged index, not the working tree" silent
# A summary and its registry staged together reach the registry twice; it is compared once.
phreset; twohome review gather; tworeg review review; git -C "$PHH" add -A
N=$(vgc "git commit -m x" "$PHH" | CLAUDE_PROJECT_DIR="$PHH" sh "$RG" \
  | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null | grep -cF "$TB Phase differs from its home")
[ "$N" = 1 ] && echo "PASS registry-guard: a registry reached twice is reported once" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a registry reached twice is reported once ($N)"; FAIL=$((FAIL+1)); }
# The guard judges the heading only: a Scope bullet its home does not carry is docs-audit's.
phreset; twohome review gather; tworeg review gather
printf -- '- Scope: x · Summary: y\n' >> "$TH/r/registry.md"; git -C "$PHH" add -A
rgcase "registry-guard: Scope and Summary drift is left to docs-audit" silent
# A moved summary is an add under --no-renames: the registry beside it is still compared.
phreset; TC="T-c0c0c0c0c0c0"
git -C "$PHH" mv "specs/repo-docs/r/tasks/$TA" "specs/repo-docs/r/tasks/$TC"
git -C "$PHH" diff --cached --name-status | grep -q '^R' \
  && rgcase "registry-guard: a staged rename of a task summary is still compared" deny "$TA — no home at tasks/$TA/summary.md" "" \
  || { echo "FAIL registry-guard: a staged rename of a task summary is still compared (fixture staged no rename)"; FAIL=$((FAIL+1)); }
phreset; rm -rf "$TH/r/tasks/$TC"
# A docs dir named with [ ] (a pathspec glob) and " (which git C-quotes) is checked like any other.
PHQ="$W/quotehub"; git init -q "$PHQ"; RK='r[1]"q'
TH="$PHQ/specs/repo-docs"; mkdir -p "$TH/$RK/tasks/$TA" "$TH/$RK/tasks/$TB"
twohome gather gather; tworeg gather gather
git -C "$PHQ" add -A && git -C "$PHQ" -c user.email=t@t -c user.name=t commit -qm base
twohome review gather; tworeg review gather; git -C "$PHQ" add -A
RGT="$PHQ" rgcase "registry-guard: a glob-character docs dir with a correct pair stays silent" silent
tworeg review review; git -C "$PHQ" add -A
RGT="$PHQ" rgcase "registry-guard: a quote-character docs dir with drift denies" deny "$TB Phase differs from its home" "$TA"
RK=r; TH="$PHH/specs/repo-docs"; phreset
twohome review gather; tworeg review review; git -C "$PHH" add -A
# A backslash in a docs-dir name is a path, not an escape: tool and guard both read it as is.
PHB="$W/bshub"; git init -q "$PHB"; RK='d\x'; TH="$PHB/specs"; mkdir -p "$TH/$RK/tasks/$TA" "$TH/$RK/tasks/$TB"
twohome gather gather; tworeg gather gather
twocase "registry-drift: a backslash docs dir with an agreeing pair is clean" 0 "" ""
git -C "$PHB" add -A && git -C "$PHB" -c user.email=t@t -c user.name=t commit -qm base
twohome review gather; tworeg review gather; git -C "$PHB" add -A
RGT="$PHB" rgcase "registry-guard: a backslash docs dir with a correct pair stays silent" silent
tworeg review review; git -C "$PHB" add -A
RGT="$PHB" rgcase "registry-guard: a backslash docs dir with drift denies" deny "$TB Phase differs from its home" "$TA"
# A summary maps to a registry only as tasks/<ID>/summary.md. The root registry here is committed
# drifted: staging a stray tasks/summary.md must not reach it, staging a task's summary must.
PHR="$W/roothub"; git init -q "$PHR"; RK=.; TH="$PHR"; mkdir -p "$PHR/tasks/$TA" "$PHR/tasks/$TB"
twohome gather gather; tworeg review gather
git -C "$PHR" add -A && git -C "$PHR" -c user.email=t@t -c user.name=t commit -qm base
echo n > "$PHR/tasks/summary.md"; git -C "$PHR" add tasks/summary.md
RGT="$PHR" rgcase "registry-guard: a stray tasks/summary.md with no task segment does not trigger" silent
git -C "$PHR" reset -q; echo n >> "$PHR/tasks/$TA/summary.md"; git -C "$PHR" add "tasks/$TA/summary.md"
RGT="$PHR" rgcase "registry-guard: a root-level tasks/<ID>/summary.md reaches the root registry" deny "$TA Phase differs from its home" "$TB"
# A newline inside a staged path is one path, never split into a line that names a registry.
git -C "$PHR" reset -q; git -C "$PHR" checkout -q -- .; NLF="$(printf 'n\nregistry.md')"
echo n > "$PHR/$NLF"; git -C "$PHR" add -- "$NLF"
RGT="$PHR" rgcase "registry-guard: a newline in a staged path does not split it into a registry" silent
RK=r; TH="$PHH/specs/repo-docs"
# A deleted task summary still reaches its registry, whose heading is then left with no home.
git -C "$PHH" reset -q; git -C "$PHH" checkout -q -- .; git -C "$PHH" rm -q -r "specs/repo-docs/r/tasks/$TA"
rgcase "registry-guard: a staged task-summary deletion leaves its heading with no home, denied" deny "$TA — no home at tasks/$TA/summary.md" ""
git -C "$PHH" reset -q; git -C "$PHH" checkout -q -- .
# Only the commit's own tree denies. Drift staged in CLAUDE_PROJECT_DIR's tree while the payload
# cwd is another repo may be another session's work: it asks, naming that tree.
PHO="$W/ownhub"; git init -q "$PHO"; echo n > "$PHO/notes.md"; git -C "$PHO" add notes.md
twohome review gather; tworeg review review; git -C "$PHH" add -A
OUT=$(vgc "git commit -m x" "$PHO" | CLAUDE_PROJECT_DIR="$PHH" sh "$RG")
RSN=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null)
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
  && printf '%s' "$RSN" | grep -qF "another tree than this commit's" \
  && printf '%s' "$RSN" | grep -qF "staged in $(cd "$PHH" && pwd -P):" \
  && printf '%s' "$RSN" | grep -qF "$TB Phase differs from its home" \
  && echo "PASS registry-guard: heading drift in another resolved tree asks, naming it" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: heading drift in another resolved tree asks, naming it ($OUT)"; FAIL=$((FAIL+1)); }
# ...while the same drift in the payload cwd's own tree denies, whatever CLAUDE_PROJECT_DIR is.
OUT=$(vgc "git commit -m x" "$PHH" | CLAUDE_PROJECT_DIR="$PHO" sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "$TB Phase differs from its home" \
  && echo "PASS registry-guard: heading drift in the payload cwd's tree denies" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: heading drift in the payload cwd's tree denies ($OUT)"; FAIL=$((FAIL+1)); }
# Another tree's tool failure is reported in the ask in its own words: nothing fails closed there.
OUT=$(vgc "git commit -m x" "$PHO" | CLAUDE_PROJECT_DIR="$PHH" REGISTRY_DRIFT=/no/such/registry-drift.sh sh "$RG")
RSN=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' 2>/dev/null)
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
  && printf '%s' "$RSN" | grep -qF "could not run for another tree than this commit's" \
  && printf '%s' "$RSN" | grep -qF "registry-drift.sh is not found at /no/such/registry-drift.sh" \
  && ! printf '%s' "$RSN" | grep -qF "Failing closed" \
  && ! printf '%s' "$RSN" | grep -qF "registry-drift.sh exited" \
  && echo "PASS registry-guard: another tree's missing tool asks, without failing closed" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: another tree's missing tool asks, without failing closed ($OUT)"; FAIL=$((FAIL+1)); }
# The own tree's structural ask and another tree's heading drift arrive in one ask, structural first.
mkdir -p "$PHO/specs/x/tasks/T-d0d0d0d0d0d0"; echo n > "$PHO/specs/x/tasks/T-d0d0d0d0d0d0/summary.md"
git -C "$PHO" add specs/x/tasks/T-d0d0d0d0d0d0/summary.md
RSN=$(vgc "git commit -m x" "$PHO" | CLAUDE_PROJECT_DIR="$PHH" sh "$RG" | jq -r '.hookSpecificOutput | .permissionDecision + "|" + .permissionDecisionReason' 2>/dev/null)
case "$RSN" in
  "ask|Registry drift (staged in "*"another tree than this commit's"*"$TB Phase differs from its home"*)
    echo "PASS registry-guard: own structural ask and other-tree drift arrive as one ask, structural first"; PASS=$((PASS+1)) ;;
  *) echo "FAIL registry-guard: own structural ask and other-tree drift arrive as one ask, structural first ($RSN)"; FAIL=$((FAIL+1)) ;;
esac
RK=r; TH="$PHH/specs/repo-docs"
# A tool that cannot run (exit 2) denies rather than reading as clean.
RDX="$W/rd-cannot-run.sh"; printf '#!/bin/sh\necho "stub cannot run" >&2; exit 2\n' > "$RDX"; chmod +x "$RDX"
OUT=$(vgc "git commit -m x" "$PHH" | CLAUDE_PROJECT_DIR="$PHH" REGISTRY_DRIFT="$RDX" sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "(exit 2). Failing closed: stub cannot run" \
  && echo "PASS registry-guard: a registry-drift.sh that cannot run denies" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a registry-drift.sh that cannot run denies ($OUT)"; FAIL=$((FAIL+1)); }
phreset; twohome review gather; tworeg review review; git -C "$PHH" add -A
OUT=$(vgc "git commit -m x" "$PHH" | CLAUDE_PROJECT_DIR="$PHH" REGISTRY_DRIFT=/no/such/registry-drift.sh sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "REGISTRY_DRIFT names no executable; correct or unset it." \
  && echo "PASS registry-guard: a missing registry-drift.sh denies, naming the remedy" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: a missing registry-drift.sh denies, naming the remedy ($OUT)"; FAIL=$((FAIL+1)); }
# With no override the tool resolves through ~/.rig; a home without one names the shim.
OUT=$(vgc "git commit -m x" "$PHH" | env -u REGISTRY_DRIFT CLAUDE_PROJECT_DIR="$PHH" HOME="$W/no-rig-home" sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "~/.rig is missing or does not point at an installed rig: start a Claude Code session with rig installed, or set REGISTRY_DRIFT." \
  && echo "PASS registry-guard: with no ~/.rig and no override, the deny names the shim" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: with no ~/.rig and no override, the deny names the shim ($OUT)"; FAIL=$((FAIL+1)); }
# Without jq the deny is printf-built and the reason spans lines: it must still parse.
NJB2="$W/nojq-bin2"; mkdir -p "$NJB2"
for njt in cat git sed grep tr head mktemp rm awk dirname bash; do ln -s "$(command -v "$njt")" "$NJB2/$njt"; done
OUT=$(vgc "git commit -m x" "$PHH" | CLAUDE_PROJECT_DIR="$PHH" PATH="$NJB2" /bin/sh "$RG")
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 \
  && printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "$TB Phase differs from its home" \
  && echo "PASS registry-guard: no-jq heading deny stays valid JSON" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: no-jq heading deny stays valid JSON ($OUT)"; FAIL=$((FAIL+1)); }
phreset

# --- hub guards as git pre-commit hooks (install-registry-guard.sh's local-config hooks) ---
# A PreToolUse hook runs before its command, so edits staged and committed in one call pass it
# unread. The pre-commit run reads the index git is about to commit, whatever the command shape.
GPH="$W/precommithub"; git init -q "$GPH"; TH="$GPH/specs/repo-docs"; mkdir -p "$TH/r/tasks/$TA" "$TH/r/tasks/$TB"
twohome gather gather; tworeg gather gather
GPS="other/tasks/T-dddddddddddd/summary.md"; mkdir -p "$GPH/${GPS%/*}"; printf -- '---\nStatus: active\n---\n' > "$GPH/$GPS"
rgi "$GPH"
gcm() { git -c user.email=t@t -c user.name=t "$@"; }
# Config-based hooks and `git hook list` arrive together in git 2.54. On an older git no hook
# runs, so a refusal case fails and a clean-commit case passes unexamined: there the cases that
# need git to run or list a hook are not run, and one failure names the git instead. The
# probe is the behaviour itself — a failing config-based pre-commit hook must refuse a commit.
GPV="$W/hookprobe"; git init -q "$GPV"
git -C "$GPV" config hook.probe.event pre-commit; git -C "$GPV" config hook.probe.command false
if (cd "$GPV" && gcm commit -q --allow-empty -m probe) >/dev/null 2>&1; then
  GPX=""; echo "FAIL pre-commit guards: this git ($(git --version)) does not run config-based hooks — need git 2.54 or later; the cases that need them were not run"; FAIL=$((FAIL+1))
else GPX=1; fi
git -C "$GPH" add -A && (cd "$GPH" && gcm commit -qm base) && GPB=$(git -C "$GPH" rev-parse HEAD) \
  && { [ -z "$GPX" ] || { echo "PASS pre-commit guards: an installed hub's clean base commit passes"; PASS=$((PASS+1)); }; } \
  || { echo "FAIL pre-commit guards: an installed hub's clean base commit passes"; FAIL=$((FAIL+1)); }
[ "$(git -C "$GPH" config --get hook.registry-guard.event)" = pre-commit ] \
  && [ "$(git -C "$GPH" config --get hook.close-guard.event)" = pre-commit ] \
  && git -C "$GPH" config --get hook.close-guard.command | grep -qF 'close-guard-hook.sh --git pre-commit' \
  && echo "PASS install-registry-guard: both guards set as pre-commit hooks in local config" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: both guards set as pre-commit hooks in local config"; FAIL=$((FAIL+1)); }
# --git-hooks: the per-clone step sets the pre-commit config and touches no tracked file.
GPK="$W/precommithub-clone"; git clone -q "$GPH" "$GPK"
printf '{ "hooks": {} }\n' > "$GPK/.claude/settings.json"; echo stale > "$GPK/.claude/hooks/registry-guard-hook.sh"
git -C "$GPK" add -A && (cd "$GPK" && gcm commit -qm local)
rgi "$GPK" --git-hooks && [ -z "$(git -C "$GPK" status --porcelain)" ] \
  && [ "$(git -C "$GPK" config --get hook.close-guard.event)" = pre-commit ] \
  && git -C "$GPK" config --get hook.registry-guard.command | grep -qF 'registry-guard-hook.sh --git pre-commit' \
  && echo "PASS install-registry-guard: --git-hooks sets the pre-commit config and leaves tracked files alone" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: --git-hooks sets the pre-commit config and leaves tracked files alone ($(git -C "$GPK" status --porcelain))"; FAIL=$((FAIL+1)); }
rgi "$GPH"
[ "$(git -C "$GPH" config --get-all hook.registry-guard.command | wc -l | tr -d ' ')" = 1 ] \
  && [ "$(git -C "$GPH" config --get-all hook.close-guard.event | wc -l | tr -d ' ')" = 1 ] \
  && echo "PASS install-registry-guard: a re-run leaves one value per pre-commit key" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: a re-run leaves one value per pre-commit key"; FAIL=$((FAIL+1)); }
GPN="$W/not-a-repo"; mkdir -p "$GPN"
( cd "$GPN" && sh "$RGI" >/dev/null 2>&1 ) \
  && { echo "FAIL install-registry-guard: outside a git work tree fails loudly"; FAIL=$((FAIL+1)); } \
  || { echo "PASS install-registry-guard: outside a git work tree fails loudly"; PASS=$((PASS+1)); }
[ ! -e "$GPN/.claude" ] && echo "PASS install-registry-guard: outside a git work tree writes nothing" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: outside a git work tree writes nothing"; FAIL=$((FAIL+1)); }
# The fixture helper itself: a failing install keeps its status and its reason.
ERR=$(rgi "$GPN" 2>&1); RC=$?
[ "$RC" != 0 ] && printf '%s' "$ERR" | grep -q '^FAIL: ' \
  && echo "PASS install-registry-guard: the suite's fixture run of a failing install returns its status and shows its FAIL reason" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: the suite's fixture run of a failing install returns its status and shows its FAIL reason (rc $RC: $ERR)"; FAIL=$((FAIL+1)); }
# The installer asks git whether it lists the guards it set. Five git shims answer for either
# git, so every outcome is tested whatever git runs the suite: no `hook list`, no `hook` command
# at all, both guards listed, one guard listed as disabled, and a `hook list` that fails for
# another reason on a git that has the command.
GPO="$W/git-nolist"; GPU="$W/git-nohook"; GPL="$W/git-lists"; GPD="$W/git-disabled"; GPF="$W/git-listfails"
mkdir -p "$GPO" "$GPU" "$GPL" "$GPD" "$GPF"
printf '#!/bin/sh\ncase " $* " in *" hook list "*) echo "error: unknown subcommand: list" >&2; exit 129 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$GPO/git"
printf '#!/bin/sh\ncase " $* " in *" hook list "*) printf "registry-guard\\nclose-guard\\n"; exit 0 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$GPL/git"
printf '#!/bin/sh\ncase " $* " in *" hook list "*) printf "registry-guard\\ndisabled\\tclose-guard\\n"; exit 0 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$GPD/git"
printf '#!/bin/sh\ncase " $* " in *" hook list "*) echo "fatal: planted hook list failure" >&2; exit 128 ;; *" hook -h "*) exit 129 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$GPF/git"
printf '#!/bin/sh\ncase " $* " in *" hook "*) echo "git: hook is not a git command." >&2; exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$GPU/git"
chmod +x "$GPO/git" "$GPU/git" "$GPL/git" "$GPD/git" "$GPF/git"
# The filter half of the fixture helper: the warning about what git lists does not reach the suite's output.
ERR=$(PATH="$GPO:$PATH" rgi "$GPK" --git-hooks 2>&1); RC=$?
[ "$RC" = 0 ] && [ -z "$ERR" ] \
  && echo "PASS install-registry-guard: the suite's fixture run drops the warning about what git lists" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: the suite's fixture run drops the warning about what git lists (rc $RC: $ERR)"; FAIL=$((FAIL+1)); }
# $1 name, $2 shim dir, $3 listed|unlisted|disabled|failed, $4 tree, $5 text stdout carries only when listed; the rest is the
# installer's arguments. A warned --git-hooks run prints nothing on stdout; a warned full run names the inactive guards.
rgicase() { local n="$1" shim="$2" want="$3" tree="$4" txt="$5" out err rc off; shift 5
  out=$( cd "$tree" && PATH="$shim:$PATH" sh "$RGI" "$@" 2>"$W/rgi.err" ); rc=$?; err=$(cat "$W/rgi.err")
  rge() { printf '%s' "$err" | grep -qF -- "$1"; }; rgo() { printf '%s' "$out" | grep -qF -- "$1"; }
  case "$want" in unlisted|failed) off="registry-guard, close-guard" ;; disabled) off="close-guard" ;; esac
  if [ "$rc" = 0 ] && case "$want" in
       listed)   [ -z "$err" ] && rgo "$txt" ;;
       unlisted) rge "does not list $off as" && rge "need git 2.54 or later" ;;
       disabled) rge "does not list $off as" && rge "--get-regexp '^hook\.<guard>\.'" && ! rge "2.54 or later" ;;
       failed)   rge "does not list $off as" && rge "fatal: planted hook list failure" && ! rge "2.54 or later" ;;
       *) false ;; esac \
     && { [ "$want" = listed ] || { ! rgo "$txt" && if [ "${1:-}" = --git-hooks ]; then [ -z "$out" ]; else rgo "pre-commit not active for $off —"; fi; }; }; then
    echo "PASS $n"; PASS=$((PASS+1)); else echo "FAIL $n (rc $rc: $out / $err)"; FAIL=$((FAIL+1)); fi; }
rgicase "install-registry-guard: --git-hooks on a git with no hook list warns, naming the git it needs, and claims no hook set" \
  "$GPO" unlisted "$GPK" "pre-commit hooks set" --git-hooks
rgicase "install-registry-guard: --git-hooks on a git with no hook command at all warns, naming the git it needs" \
  "$GPU" unlisted "$GPK" "pre-commit hooks set" --git-hooks
rgicase "install-registry-guard: --git-hooks on a git that lists both guards reports them set, with no warning" \
  "$GPL" listed "$GPK" "pre-commit hooks set" --git-hooks
rgicase "install-registry-guard: a full run on a git with no hook list warns and claims no pre-commit hook" \
  "$GPO" unlisted "$GPH" "pre-commit in this clone's git config"
rgicase "install-registry-guard: --git-hooks on a git that lists one guard as disabled warns, naming that guard and its setting, not the git" \
  "$GPD" disabled "$GPK" "pre-commit hooks set" --git-hooks
rgicase "install-registry-guard: a full run on a git that lists one guard as disabled names that guard alone as inactive" \
  "$GPD" disabled "$GPH" "pre-commit in this clone's git config"
rgicase "install-registry-guard: --git-hooks on a git whose hook list fails for another reason warns with git's own reason, not the git it needs" \
  "$GPF" failed "$GPK" "pre-commit hooks set" --git-hooks
rgicase "install-registry-guard: a full run on a git that lists both guards reports the pre-commit half, with no warning" \
  "$GPL" listed "$GPH" "pre-commit in this clone's git config"
# $1 name, $2 pass|refuse, $3 text stderr must carry; the rest runs in one shell from $GPH,
# as an agent's single Bash call would. Each case starts from the base commit.
gpcase() { local n="$1" want="$2" txt="$3" err rc; shift 3
  [ -n "$GPX" ] || return 0
  git -C "$GPH" reset -q --hard "$GPB"; git -C "$GPH" clean -qfd
  err=$( (cd "$GPH" && eval "$*") 2>&1 >/dev/null ); rc=$?
  if { { [ "$want" = pass ] && [ "$rc" = 0 ]; } || { [ "$want" = refuse ] && [ "$rc" != 0 ]; }; } \
     && { { [ -z "$txt" ] && { [ "$want" = refuse ] || [ -z "$err" ]; }; } || { [ -n "$txt" ] && printf '%s' "$err" | grep -qF -- "$txt"; }; }; then
    echo "PASS $n"; PASS=$((PASS+1)); else echo "FAIL $n (rc $rc: $err)"; FAIL=$((FAIL+1)); fi; }
gpcase "pre-commit guards: edit, stage and commit in one call with a flipped sibling heading refuses" refuse "$TB Phase differs from its home" \
  'twohome review gather; tworeg review review; git add -A && gcm commit -qm x'
gpcase "pre-commit guards: commit -a with heading drift refuses" refuse "$TB Phase differs from its home" \
  'twohome review gather; tworeg review review; gcm commit -qam x'
gpcase "pre-commit guards: commit <paths> with heading drift refuses" refuse "$TB Phase differs from its home" \
  'twohome review gather; tworeg review review; gcm commit -qm x -- specs/repo-docs/r'
gpcase "pre-commit guards: a commit aimed in with git -C from elsewhere refuses" refuse "$TB Phase differs from its home" \
  'twohome review gather; tworeg review review; cd "$W" && gcm -C "$GPH" commit -qam x'
gpcase "pre-commit guards: a refreshed summary and heading commit" pass "" \
  'twohome review gather; tworeg review gather; gcm commit -qam x'
gpcase "pre-commit guards: a structural ask warns and the commit proceeds" pass "registry guard: warning" \
  'mkdir -p specs/repo-docs/r/tasks/T-c1c1c1c1c1c1 && echo x > specs/repo-docs/r/tasks/T-c1c1c1c1c1c1/summary.md && git add -A && gcm commit -qm x'
GPW="$W/precommithub-wt"; git -C "$GPH" worktree add -q --detach "$GPW" "$GPB"
gpcase "pre-commit guards: heading drift committed from a linked worktree refuses" refuse "$TB Phase differs from its home" \
  'TH="$GPW/specs/repo-docs"; twohome review gather; tworeg review review; cd "$GPW" && gcm commit -qam x'
# A session's CLAUDE_PROJECT_DIR reaches the commit's env; the git mode must not read that tree.
# A plain repo and an add-then-commit: only a relative GIT_INDEX_FILE lets a read of it see its drift.
GPP="$W/precommithub-env"; git init -q "$GPP"; TH="$GPP/specs/repo-docs"; mkdir -p "$TH/r/tasks/$TA" "$TH/r/tasks/$TB"
twohome gather gather; tworeg gather gather; git -C "$GPP" add -A && (cd "$GPP" && gcm commit -qm base)
twohome review gather; tworeg review review; git -C "$GPP" add -A
TH="$GPH/specs/repo-docs"
gpcase "pre-commit guards: a CLAUDE_PROJECT_DIR tree with staged drift is not read" pass "" \
  'export CLAUDE_PROJECT_DIR="$GPP"; twohome review gather; tworeg review gather; git add -A && gcm commit -qm x'
# ...and the close guard's: a red close-check on a Status flip staged in that tree is not run.
GPC="$W/precommithub-close"; git init -q "$GPC"; mkdir -p "$GPC/${GPS%/*}"; printf -- '---\nStatus: active\n---\n' > "$GPC/$GPS"
git -C "$GPC" add -A && (cd "$GPC" && gcm commit -qm base)
sed 's/^Status: active$/Status: done/' "$GPC/$GPS" > "$GPC/s.n" && mv "$GPC/s.n" "$GPC/$GPS"; git -C "$GPC" add -A
gpcase "pre-commit guards: a CLAUDE_PROJECT_DIR tree with a staged red close is not checked" pass "" \
  'export CLAUDE_PROJECT_DIR="$GPC" CLOSE_CHECK="$W/cc-red.sh"; printf "#!/bin/sh\necho red; exit 1\n" > "$W/cc-red.sh"; chmod +x "$W/cc-red.sh"; echo n > n2.md; git add -A && gcm commit -qm x'
GPR="$W/cc-red.sh"; printf '#!/bin/sh\necho "stub close-check red"; exit 1\n' > "$GPR"; chmod +x "$GPR"
GPG="$W/cc-green.sh"; printf '#!/bin/sh\nexit 0\n' > "$GPG"; chmod +x "$GPG"
gpcase "pre-commit guards: a Status flip to done with a red close-check refuses" refuse "stub close-check red" \
  'sed "s/^Status: active$/Status: done/" "$GPS" > s.n && mv s.n "$GPS" && export CLOSE_CHECK="$GPR" && gcm commit -qam close'
gpcase "pre-commit guards: a Status flip to done with a green close-check commits" pass "" \
  'sed "s/^Status: active$/Status: done/" "$GPS" > s.n && mv s.n "$GPS" && export CLOSE_CHECK="$GPG" && gcm commit -qam close'
git -C "$GPH" worktree remove --force "$GPW"
# Check 4: a dirty hub tree shipping the hook, whose `git hook list pre-commit` lacks a guard,
# asks — in the PreToolUse mode and for the own tree only.
# $1 name, $2 silent|ask, $3 command, $4 payload cwd.
c4case() { local out; out=$(vgc "$3" "$4" | CLAUDE_PROJECT_DIR="$GPH" sh "$RG")
  if { [ "$2" = silent ] && [ -z "$out" ]; } || { [ "$2" = ask ] \
       && printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision=="ask"' >/dev/null 2>&1 \
       && printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "(close-guard): a command that stages and commits" \
       && printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "install-registry-guard.sh --git-hooks"; }; then
    echo "PASS $1"; PASS=$((PASS+1)); else echo "FAIL $1 ($out)"; FAIL=$((FAIL+1)); fi; }
# The cases whose outcome depends on what `git hook list` answers; the two that stay silent for
# another reason run on every git.
c4list() { [ -n "$GPX" ] || return 0; c4case "$@"; }
git -C "$GPH" reset -q --hard "$GPB"; echo n >> "$GPH/$GPS"
c4list "registry-guard: an installed, dirty hub stays silent" silent "git commit -qam x" "$GPH"
git -C "$GPH" config --unset hook.close-guard.event
c4list "registry-guard: an uninstalled hub with an unstaged edit asks, naming the guard and the installer" ask "git add -A && git commit -qm x" "$GPH"
c4case "registry-guard: an uninstalled hub that is not the own tree stays silent" silent "git commit -qam x" "$PHH"
git -C "$GPH" config --local hook.close-guard-old.event pre-commit; git -C "$GPH" config --local hook.close-guard-old.command true
c4list "registry-guard: a hook whose name only contains a guard's does not count as that guard" ask "git commit -qam x" "$GPH"
git -C "$GPH" config --local --remove-section hook.close-guard-old
git -C "$GPH" checkout -q -- "$GPS"; echo n > "$GPH/new.md"; git -C "$GPH" config --local status.showUntrackedFiles no
c4list "registry-guard: a tree whose only change is a new file is dirty, whatever status.showUntrackedFiles says" ask "git add -A && git commit -qm x" "$GPH"
git -C "$GPH" config --local --unset status.showUntrackedFiles; rm -f "$GPH/new.md"; echo n >> "$GPH/$GPS"
# The dirty check must take no index lock, or it can fail a concurrent session's commit in the
# same tree; a git shim records the hook's status call.
GSH="$W/gitshim"; mkdir -p "$GSH"; printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/git-args.log"\nexec %s "$@"\n' "$W" "$(command -v git)" > "$GSH/git"; chmod +x "$GSH/git"
: > "$W/git-args.log"; vgc "git commit -qam x" "$GPH" | CLAUDE_PROJECT_DIR="$GPH" PATH="$GSH:$PATH" sh "$RG" >/dev/null
grep -F 'status --porcelain' "$W/git-args.log" | grep -qF -- '--no-optional-locks' \
  && echo "PASS registry-guard: the install check's status call takes no index lock" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: the install check's status call takes no index lock ($(cat "$W/git-args.log"))"; FAIL=$((FAIL+1)); }
printf '[hook "close-guard"]\n\tevent = pre-commit\n' > "$W/gph-inc.cfg"; git -C "$GPH" config --local include.path "$W/gph-inc.cfg"
c4list "registry-guard: a guard git runs from an included config counts as installed" silent "git commit -qam x" "$GPH"
git -C "$GPH" config --local --unset include.path
git -C "$GPH" reset -q --hard "$GPB"
c4case "registry-guard: an uninstalled hub with a clean tree stays silent" silent "git log --grep commit" "$GPH"
if [ -n "$GPX" ]; then
echo n > "$GPH/notes.md"; git -C "$GPH" add notes.md
ERR=$( (cd "$GPH" && gcm commit -qm x) 2>&1 >/dev/null ); RC=$?
[ "$RC" = 0 ] && [ -z "$ERR" ] && echo "PASS registry-guard: the git mode never runs the install check" && PASS=$((PASS+1)) \
  || { echo "FAIL registry-guard: the git mode never runs the install check (rc $RC: $ERR)"; FAIL=$((FAIL+1)); }
# The real git's own listing, where the shims above stand in for it.
ERR=$( (cd "$GPH" && sh "$RGI" --git-hooks) 2>&1 >/dev/null )
[ -z "$ERR" ] && echo "PASS install-registry-guard: --git-hooks prints no warning on a git that runs its hooks" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: --git-hooks prints no warning on a git that runs its hooks ($ERR)"; FAIL=$((FAIL+1)); }
# And a guard really disabled there: the format the disabled shim stands in for.
git -C "$GPH" config --local hook.close-guard.enabled false
ERR=$( (cd "$GPH" && sh "$RGI" --git-hooks) 2>&1 >/dev/null ); git -C "$GPH" config --local --unset hook.close-guard.enabled
printf '%s' "$ERR" | grep -qF "does not list close-guard as an enabled" && ! printf '%s' "$ERR" | grep -qF "2.54 or later" \
  && echo "PASS install-registry-guard: --git-hooks names a guard this git lists as disabled" && PASS=$((PASS+1)) \
  || { echo "FAIL install-registry-guard: --git-hooks names a guard this git lists as disabled ($ERR)"; FAIL=$((FAIL+1)); }
fi
rgi "$GPH"

# --- docs-audit: feature entries (hub registry vs feature.md) ---
# The root carries a space and brackets: a walk that globs or word-splits the caller's path
# stops seeing files, and a check that sees nothing passes.
FH="$W/feat hub [x]"; FFX="$IDF-0123456789ab"; FD="$FH/specs/features/$FFX-fixture-feature"
mkdir -p "$FD" "$FH/specs/repo-docs"; stamp "$HSV" "$FH"
# Fires AND names the finding: a failure elsewhere in the script also exits 1.
daf() { local name="$1" hub="$2" text="$3" out rc
  out=$(../docs-audit.sh "$hub" 2>&1); rc=$?
  if [ $rc -ne 0 ] && printf '%s' "$out" | grep -qF -- "$text"; then echo "PASS $name"; PASS=$((PASS+1))
  else echo "FAIL $name"; FAIL=$((FAIL+1)); fi; }
# Home: $1 Status, $2 Scope, $3 Summary (written as given, so a caller can YAML-quote it).
# Three steps — one done, one in the pre-slug bullet form, one dropped — so the count is 1/3.
mkfeat() { cat > "$FD/feature.md" << MD
---
ID: $FFX
Slug: fixture-feature
Name: A Fixture — Feature
Status: ${1:-active}
Repos:    r1
Scope: ${2:-area — one, two}
Summary: ${3:-A one-line summary.}
---
# fixture-feature

## Roadmap

### First {#$IDS-0123456789ab}
- Slug: first · Status: \`done\` · Task: —

### Second {#$IDS-1123456789ab}
- Status: \`planned\` · Task: (no task yet)

### Third {#$IDS-2123456789ab}
- Slug: third · Status: \`dropped\` · Task: —

## Specification

### Not a step
- Status: \`done\`
MD
}
# Entry: $1 slug, $2 Name, $3 status, $4 Scope, $5 Summary, $6 Roadmap count; $7=split writes
# Scope and Summary as separate bullets — both layouts are live in real hubs.
mkfreg() { local sc="${4:-area — one, two}" su="${5:-A one-line summary.}"
  { printf '# Hub Registry\n\n## Features\n\n'
    printf '### %s (%s) — %s  ·  `%s`\n' "${1:-fixture-feature}" "$FFX" "${2:-A Fixture — Feature}" "${3:-active}"
    printf -- '- Docs: [feature.md](features/%s-fixture-feature/feature.md)\n- Repos: `r1`\n' "$FFX"
    if [ "${7:-}" = split ]; then printf -- '- Scope: %s\n- Summary: %s\n' "$sc" "$su"
    else printf -- '- Scope: %s · Summary: %s\n' "$sc" "$su"; fi
    printf -- '- Tracker: — · PRs: —\n- Owner: T · Updated: 2026-09-02 · Roadmap %s done\n' "${6:-1/3}"
  } > "$FH/specs/registry.md"; }
mkfeat; mkfreg
../backlog.sh "$FH" >/dev/null 2>&1
t   "docs-audit: feature entry agreeing with its home passes"   ../docs-audit.sh "$FH"
mkfreg "" "" "" "" "" "" split
t   "docs-audit: feature entry with split Scope/Summary bullets passes" ../docs-audit.sh "$FH"
mkfeat "" "" "'A summary: it''s quoted.'"; mkfreg "" "" "" "" "A summary: it's quoted."
t   "docs-audit: a YAML-quoted home value matches its scalar"  ../docs-audit.sh "$FH"
mkfeat "" "" '"One \"line\" with a \\ backslash."'; mkfreg "" "" "" "" 'One "line" with a \ backslash.'
t   "docs-audit: a double-quoted home value with escapes matches its scalar" ../docs-audit.sh "$FH"
# CRLF on either side is line-ending noise, not drift.
crlf() { awk '{ printf "%s\r\n", $0 }' "$1" > "$1.crlf" && mv "$1.crlf" "$1"; }
mkfeat; mkfreg; crlf "$FD/feature.md"; crlf "$FH/specs/registry.md"
t   "docs-audit: a CRLF registry and CRLF home agree"          ../docs-audit.sh "$FH"
mkfeat; mkfreg other-slug
daf "docs-audit: feature slug diverging from home fires"    "$FH" "$FFX slug differs from its home"
mkfreg "" "A Renamed Feature"
daf "docs-audit: feature Name diverging from home fires"    "$FH" "$FFX Name differs from its home — registry \"A Renamed Feature\" vs feature.md \"A Fixture — Feature\""
mkfreg "" "" paused
daf "docs-audit: feature Status diverging from home fires"  "$FH" "$FFX Status differs from its home"
mkfreg "" "" "" "area — reworded"
daf "docs-audit: feature Scope diverging from home fires"   "$FH" "$FFX Scope differs from its home"
mkfreg "" "" "" "" "A reworded summary." "" split
daf "docs-audit: feature Summary diverging from home fires (split bullets)" "$FH" "$FFX Summary differs from its home"
# Dropped steps stay in the total; a step-shaped bullet outside ## Roadmap is not a step.
mkfreg "" "" "" "" "" 2/3
daf "docs-audit: Roadmap done count diverging fires"         "$FH" "$FFX Roadmap count differs from its home — registry 2/3 vs feature.md 1/3"
mkfreg "" "" "" "" "" 1/2
daf "docs-audit: Roadmap total excluding a dropped step fires" "$FH" "registry 1/2 vs feature.md 1/3"
mkfreg
sed -i.bak 's/ · Roadmap 1\/3 done//' "$FH/specs/registry.md"; rm "$FH/specs/registry.md.bak"
daf "docs-audit: feature entry with no Roadmap count fires"  "$FH" "$FFX — entry carries no Roadmap <done>/<total> count"
printf '# Hub Registry\n\n## Features\n' > "$FH/specs/registry.md"
daf "docs-audit: feature with no registry entry fires"       "$FH" "$FFX has no ## Features entry"
mkfreg; sed -i.bak '/^---$/d' "$FD/feature.md"; rm "$FD/feature.md.bak"
daf "docs-audit: unfenced feature frontmatter fires"         "$FH" "feature.md — no ID: field in fenced frontmatter"
mkfeat; sed -i.bak '/^Scope:/d' "$FD/feature.md"; rm "$FD/feature.md.bak"
daf "docs-audit: a home missing a compared field fires"      "$FH" "$FFX — home has no Scope: field"
mkfeat; sed -i.bak "s/ ($FFX)//" "$FH/specs/registry.md"; rm "$FH/specs/registry.md.bak"
daf "docs-audit: a feature entry heading with no ID fires"   "$FH" "feature entry heading carries no (FEAT-ID)"
mkfreg; : > "$FD/feature.md"
daf "docs-audit: an empty feature home fires"                "$FH" "feature home is empty: specs/features/$FFX-fixture-feature/feature.md"
../docs-audit.sh "$FH" 2>&1 | grep -qF "no home at" \
  && { echo "FAIL docs-audit: an empty feature home is not also called missing"; FAIL=$((FAIL+1)); } \
  || { echo "PASS docs-audit: an empty feature home is not also called missing"; PASS=$((PASS+1)); }
rm "$FD/feature.md"
daf "docs-audit: feature entry with no home fires"           "$FH" "$FFX — no home at specs/features/$FFX-*/feature.md"
mkfeat

# --- docs-audit: settings-home completeness (## AI Workflow Settings vs the mani.yaml projection) ---
# Two projects, the second followed by a top-level key: the last project is the one a parser
# that flushes only on the next project silently drops.
SH="$W/settings hub [x]"; mkdir -p "$SH/specs/repo-docs/r1" "$SH/specs/repo-docs/r2"; stamp "$HSV" "$SH"
cat > "$SH/mani.yaml" << 'MD'
sync_gitignore: false

projects:
  r1:
    path: repos/r1
    branch: main
    desc: "a repo whose description wraps\
      \ onto a second line"
    env:
      ISSUE_TRACKER: github
      TASK_PREFIX: RONE
      BUILD_CMD: make
      TEST_CMD: make test
      LINT_CMD: ''
  r2:
    path: repos/r2
    env:
      ISSUE_TRACKER: none

tasks:
  build:
    env:
      LINT_CMD: not-a-project
MD
# $1 = tier, then the block's bullet lines. The three label forms real hubs carry (bold with
# the colon outside, bold with it inside, plain) are all in the clean fixture.
mkset() { local tier="$1"; shift
  { printf '# %s\n\n## AI Workflow Settings\n\n' "$tier"; printf '%s\n' "$@"; printf '\n## Other\n\n- **Lint command**: `elsewhere`\n'
  } > "$SH/specs/repo-docs/$tier/AGENTS.md"; }
R1SET=('- **Propagation**: `pr`' '- **Default branch**: `main`' '- **Issue tracker:** `github`' \
       '- Build command: `make`' '- **Test command**: `make test`' '- **Lint command**: empty (skip)')
mkset r1 "${R1SET[@]}"; mkset r2 '- **Issue tracker**: `none`'
../backlog.sh "$SH" >/dev/null 2>&1
t   "docs-audit: settings home carrying every projected setting passes" ../docs-audit.sh "$SH"
for pair in 'branch|Default branch' 'ISSUE_TRACKER|Issue tracker' 'BUILD_CMD|Build command' \
            'TEST_CMD|Test command' 'LINT_CMD|Lint command'; do
  fld=${pair%%|*}; lbl=${pair#*|}; KEEP=()
  for l in "${R1SET[@]}"; do case "$l" in *"$lbl"*) ;; *) KEEP+=("$l") ;; esac; done
  mkset r1 "${KEEP[@]}"
  daf "docs-audit: projected $fld with no '$lbl' line in its home fires" "$SH" \
    "settings home: r1 — mani.yaml carries $fld, but ## AI Workflow Settings in specs/repo-docs/r1/AGENTS.md has no '$lbl' line"
done
# CRLF: a parser that stops matching sees no projects, and no projects is a clean run.
cp "$SH/mani.yaml" "$SH/mani.keep"; crlf "$SH/mani.yaml"; crlf "$SH/specs/repo-docs/r1/AGENTS.md"
daf "docs-audit: a CRLF manifest and home still fire on a missing line" "$SH" "mani.yaml carries LINT_CMD"
mkset r1 "${R1SET[@]}"; crlf "$SH/specs/repo-docs/r1/AGENTS.md"
t   "docs-audit: a CRLF manifest and a complete CRLF home pass" ../docs-audit.sh "$SH"
mv "$SH/mani.keep" "$SH/mani.yaml"
# A layout the reader cannot follow is named: read as zero projects it would be a clean run.
cp "$SH/mani.yaml" "$SH/mani.keep"
sed 's/^  /    /' "$SH/mani.keep" > "$SH/mani.yaml"
daf "docs-audit: a manifest indented by four spaces fires"    "$SH" "settings home: mani.yaml — projects are not indented by two spaces"
printf 'sync_gitignore: false\nprojects:\n  r1: {path: repos/r1, env: {LINT_CMD: x}}\n' > "$SH/mani.yaml"
daf "docs-audit: a project written as an inline map fires"    "$SH" "settings home: mani.yaml — project line is not a plain key: r1: {path"
printf 'sync_gitignore: false\nprojects: {r1: {path: repos/r1}}\n' > "$SH/mani.yaml"
daf "docs-audit: projects written as an inline map fires"     "$SH" "settings home: mani.yaml — projects: is an inline map"
printf 'sync_gitignore: false\nprojects: {r1: {path: repos/r1}}  # todo:\n' > "$SH/mani.yaml"
daf "docs-audit: an inline projects map before a comment ending in a colon fires" "$SH" "settings home: mani.yaml — projects: is an inline map"
printf 'sync_gitignore: false\nprojects:\n  r1:\n    path: repos/r1\n    env: {LINT_CMD: x}  # see below:\n' > "$SH/mani.yaml"
daf "docs-audit: an inline env map before a comment ending in a colon fires" "$SH" "settings home: mani.yaml — r1: env is an inline map"
printf '\357\273\277projects:  # the list:\n  r1:\n    env:   # gate:\n      LINT_CMD: x\nsync_gitignore: false\n' > "$SH/mani.yaml"
mkset r1 '- **Default branch**: `main`'
# Under a UTF-8 locale too: Python started with no locale set exports LC_CTYPE=C.UTF-8 to what it
# runs.
LC_ALL=C.UTF-8 daf "docs-audit: a manifest behind a byte order mark and comments is still read" "$SH" "mani.yaml carries LINT_CMD"
mkset r1 "${R1SET[@]}"
printf 'sync_gitignore: false\nprojects:\n  r1:\n    path: repos/r1\n    env: {LINT_CMD: x}\n' > "$SH/mani.yaml"
daf "docs-audit: an inline env map fires"                     "$SH" "settings home: mani.yaml — r1: env is an inline map"
printf 'sync_gitignore: false\n"projects":\n  "r1":\n    "branch": main\n    "env":\n      "LINT_CMD": x\n' > "$SH/mani.yaml"
t   "docs-audit: quoted manifest keys are read"                ../docs-audit.sh "$SH"
mkset r1 '- **Default branch**: `main`'
daf "docs-audit: a quoted projection key still needs its home line" "$SH" "mani.yaml carries LINT_CMD"
mkset r1 "${R1SET[@]}"; mv "$SH/mani.keep" "$SH/mani.yaml"
mkset r1 '- **Default branch**: `main`' '- **Issue tracker**: `github`' '- **Build / Test / Lint**: none'
t   "docs-audit: one Build / Test / Lint line stands for the three commands" ../docs-audit.sh "$SH"
mkset r1 "${R1SET[@]}"; mkset r2 '- **Propagation**: `pr`'
daf "docs-audit: the last project before a top-level key is checked" "$SH" \
  "settings home: r2 — mani.yaml carries ISSUE_TRACKER"
mkset r2 '- **Issue tracker**: `none`'
printf '# r1\n\n## Other\n\n- **Issue tracker**: `github`\n' > "$SH/specs/repo-docs/r1/AGENTS.md"
daf "docs-audit: a repo tier with no settings block fires"   "$SH" \
  "settings home: r1 — specs/repo-docs/r1/AGENTS.md has no ## AI Workflow Settings block"
rm "$SH/specs/repo-docs/r1/AGENTS.md"
daf "docs-audit: a project with no repo tier guide fires"    "$SH" \
  "settings home: r1 — specs/repo-docs/r1/AGENTS.md has no ## AI Workflow Settings block"
mkset r1 "${R1SET[@]}"

# --- docs-audit: content scan (docs-scan.py) ---
# Every case runs through docs-audit.sh, never the helper alone: the scan is a control only
# because the audit calls it, and these go red if that call is removed.
CH="$W/scan hub [x]"; CT="$CH/specs/repo-docs/r1/tasks/RONE-0123456789ab"
mkdir -p "$CH/specs/system/decisions" "$CH/specs/system/gotchas" "$CT" "$CH/specs/repo-docs/r1/architecture/decisions"
stamp "$HSV" "$CH"
# Text that is NOT damage: an em dash, a middle dot, an arrow, accented and Hungarian letters,
# a lone capital A-circumflex. Bytes are written as octal so this file stays ASCII here.
printf 'A clean line \342\200\224 with \302\267 and \342\206\222, caf\303\251, Erd\305\221s, \303\202 alone.\n' > "$CH/specs/system/clean.md"
# The capitals the signature keys on, each before a letter, and an emoji: \303\205ngstr\303\266m ...
printf '\303\205ngstr\303\266m, \303\221and\303\272, \303\220akota, \303\204rger, t\305\261z, \320\264\320\260, \360\237\230\200.\n' >> "$CH/specs/system/clean.md"
# The same capitals standing alone or ending an all-caps word, before a symbol: a quoted
# letter, a squared unit, a word before an ellipsis and before a dash.
printf 'The letter \342\200\230\303\204\342\200\231 sorts last; 120 \303\205\302\262 per residue; P\303\205\342\200\246 T\303\204T\303\204\342\200\224\n' >> "$CH/specs/system/clean.md"
printf '\377\376 not text\n' > "$CH/specs/system/image.png"
../backlog.sh "$CH" >/dev/null 2>&1
t   "docs-audit: non-ASCII text that is not damage passes"   ../docs-audit.sh "$CH"
# One fixture per signature class, the damage at the start, middle and end of a line.
scanf() { local name="$1" file="$2" bytes="$3" text="$4"
  printf "$bytes" > "$CH/$file"
  daf "docs-audit: $name" "$CH" "$text"; rm "$CH/$file"; }
DBL="double-encoded text (UTF-8 re-encoded from Latin-1 or Windows-1252)"
scanf "invalid UTF-8 fires"                         specs/system/x.md 'ok\nbad \377 byte\n' \
  "specs/system/x.md:2 — invalid UTF-8"
scanf "a C1 control (em dash through Latin-1) fires" specs/system/x.md 'ok\n\nScope: a \303\242\302\200\302\224 b\n' \
  "specs/system/x.md:3 — $DBL, 1 line(s)"
scanf "A-circumflex before a Latin-1 symbol fires"  specs/system/x.md '\303\202\302\267 leading\n' "specs/system/x.md:1 — $DBL"
scanf "A-tilde before a Latin-1 symbol fires"       specs/system/x.md 'caf\303\203\302\251\n' "specs/system/x.md:1 — $DBL"
scanf "A-tilde before a Windows-1252 character fires" specs/system/x.md 'an \303\203\342\200\260 here\n' "specs/system/x.md:1 — $DBL"
scanf "an em dash through Windows-1252 fires"       specs/system/x.md 'a \303\242\342\202\254\342\200\235 b\nand \303\242\342\202\254\342\200\235\n' \
  "specs/system/x.md:1 — $DBL, 2 line(s)"
scanf "a Latin Extended letter through Latin-1 fires" specs/system/x.md 't\303\205\302\261z\n' "specs/system/x.md:1 — $DBL"
scanf "Cyrillic through Latin-1 fires"              specs/system/x.md 'x \303\220\302\264\303\220\302\260\n' "specs/system/x.md:1 — $DBL"
scanf "a Latin Extended letter through Windows-1252 fires" specs/system/x.md 'Erd\303\205\342\200\230s\n' "specs/system/x.md:1 — $DBL"
scanf "a damaged letter ending a lowercase word fires" specs/system/x.md 'a n\303\205\342\200\230 b\n' "specs/system/x.md:1 — $DBL"
scanf "an emoji through Windows-1252 fires"         specs/system/x.md 'ok \303\260\305\270\313\234\342\202\254\n' "specs/system/x.md:1 — $DBL"
scanf "damage inside a task dir fires"              specs/repo-docs/r1/tasks/RONE-0123456789ab/notes.md 'a \303\202\302\267 b\n' \
  "tasks/RONE-0123456789ab/notes.md:1 — $DBL"
scanf "damage in mani.yaml fires"                   mani.yaml 'sync_gitignore: false\nprojects: {}\n# \303\202\302\247\n' "mani.yaml:3 — $DBL"
# A tier's CLAUDE.md is a symlink to its AGENTS.md: one damaged file is one finding.
printf 'a \303\202\302\267 b\n' > "$CH/specs/system/AGENTS.md"; ln -s AGENTS.md "$CH/specs/system/CLAUDE.md"
[ "$(../docs-audit.sh "$CH" 2>&1 | grep -cF "$DBL")" = 1 ] \
  && echo "PASS docs-audit: a symlinked tier file is reported once" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: a symlinked tier file is reported once"; FAIL=$((FAIL+1)); }
rm "$CH/specs/system/AGENTS.md" "$CH/specs/system/CLAUDE.md"

# Pointers. The clean file carries every form the scan resolves, plus the things it must NOT
# judge: a link into a clone, a URL, a link written in inline code, a fenced block.
SFX="$IDS-0123456789ab"; CF="$CH/specs/features/$FFX-fx"; mkdir -p "$CF"
printf -- '---\nID: %s\n---\n## Roadmap\n\n### A step {#%s}\n- Slug: a · Status: `planned` · Task: (no task yet)\n\n## Open questions\n' "$FFX" "$SFX" > "$CF/feature.md"
# Permanent records keep their historical aliases: the old corpus path and a bare rig verb resolve.
printf 'A ruling, per \x60~/.claude/skills/mechanics/hub.md\x60 \xc2\xa7Entry sinks and /work.\n' > "$CH/specs/system/decisions/2026-01-01-manual-first-ruling.md"
printf 'A trap.\n'   > "$CH/specs/system/gotchas/2026-01-02-manual-a-trap.md"
mkdir -p "$CH/specs/repo-docs/r1/architecture/gotchas"
printf 'A trap: run \x60/docs-audit\x60 (~/.claude/skills/work/SKILL.md).\n' > "$CH/specs/repo-docs/r1/architecture/gotchas/2026-01-02-manual-a-repo-trap.md"
cat > "$CH/specs/system/notes.md" << MD
# Notes

See [the ruling](decisions/2026-01-01-manual-first-ruling.md), the trap
\`2026-01-02-manual-a-trap.md\` (also gotchas/2026-01-02-manual-a-trap.md), [a step
that wraps](../features/$FFX-fx/feature.md#$SFX), [a heading](../features/$FFX-fx/feature.md#open-questions),
[here](#notes), [a repeated heading](#notes-1), [an id](#custom), [a spaced name](with%20space.md),
[a home path](~/.rig/mechanics/hub.md), [in angles](<with space.md>), [titled](notes.md 'a title'),
\`specs/repo-docs/r1/design-documents/2026-01-05-manual-a-source-document.md\`, $SFX, \`~/.rig/mechanics/hub.md\` §Entry sinks owns the grammar,
\`~/.rig/core/\`, and \`/rig:work\`. Not judged: \`/clear\`, \`/docs-audit.sh\`, https://example.com/work,
\`~/.claude/plugins/cache/<marketplace>/rig/<version>/\`, ~/.claude/plugins/cache/m/other/1.0/x.md,
\`<tmp>/handoff\`, \`\${X}/work\`, \`/work/dir\`, [a clone file](../../repos/r1/README.md),
[a URL](https://example.com/gone.md), \`[inline code](gone.md)\`.

<a id="custom"></a>
<h3 id="tagged">A tagged heading</h3>

Setext Title
============

<h4 id = spaced>Unquoted</h4>

[a setext heading](#setext-title), [an id attribute](#tagged), [an unquoted one](#spaced),
\`~/.claude/skills/memex-*\`, \`~/.claude/skills/tools/no-such-<name>.sh\`,
https://example.com/org/other/blob/main/docs/decisions/2026-01-05-manual-another-site.md,
http://localhost:8080/a%20b/x_(y)/v1+2/docs?p=/decisions/2026-01-05-manual-another-site.md.

## Café notes

[an encoded anchor](#caf%C3%A9-notes), \`repos/r1/docs/decisions/2026-01-05-manual-a-clone-record.md\`,
\`~/elsewhere/specs/system/decisions/2026-01-05-manual-another-tree.md\`, (/srv/docs/gotchas/2026-01-05-manual-another-tree.md).

\`\`\`
[fenced](gone.md) 2026-01-09-manual-fenced-example.md $IDS-ffffffffffff
\`\`\`

\`\`\`\`
\`\`\`
[fenced inside a longer fence](gone.md)
\`\`\`
\`\`\`\`
MD
printf 'A file whose name has a space.\n' > "$CH/specs/system/with space.md"
# Records and scratch are not judged: each of these carries a dead link.
mkdir -p "$CH/specs/repo-docs/r1/design-documents" "$CH/specs/repo-docs/r1/loop-telemetry" "$CH/specs/epics/e1"
# A guide file inside a task record is still the record's; loop-telemetry/ has no guide carve-out.
for rec in repo-docs/r1/design-documents/src.md repo-docs/r1/loop-telemetry/report.md epics/e1/notes.md \
    repo-docs/r1/tasks/RONE-0123456789ab/AGENTS.md repo-docs/r1/loop-telemetry/AGENTS.md; do
  printf '[dead](gone.md)\n' > "$CH/specs/$rec"; done
printf -- '---\nID: RONE-0123456789ab\n---\nA record: [dead when written](gone.md), 2026-01-09-manual-gone.md.\n\n## Deferred\n\n- [open] A deferred item whose line reaches the backlog with [a dead link](gone.md).\n\n## Learnings\nNone.\n' > "$CT/summary.md"
../backlog.sh "$CH" >/dev/null 2>&1
t   "docs-audit: resolving pointers, unjudged forms and records pass" ../docs-audit.sh "$CH"
# The tier guide beside the task records or the design documents is a live doc, not a record.
tguide() { printf '%b\n' "$3" > "$CH/specs/repo-docs/r1/$2"
  daf "docs-audit: $1" "$CH" "repo-docs/r1/$2:$4"; rm "$CH/specs/repo-docs/r1/$2"; }
tguide "a dead link in the tasks/ guide fires" tasks/AGENTS.md '[x](gone.md)' "1 — dead link: gone.md"
tguide "an old-form citation in the tasks/ guide fires" tasks/AGENTS.md 'Per \x60~/.claude/skills/core/loop.md\x60.' \
  "1 — historical citation in a live doc: ~/.claude/skills/core/loop.md (write ~/.rig/core/loop.md)"
tguide "a dead link in a tasks/ CLAUDE.md that is no symlink fires" tasks/CLAUDE.md '[x](gone.md)' "1 — dead link: gone.md"
tguide "a dead link in the design-documents/ guide fires" design-documents/AGENTS.md '[x](gone.md)' "1 — dead link: gone.md"
# $2 is the planted pointer, written to a doc of its own; $3 the finding, less its path.
ptr() { printf '%b\n' "$2" > "$CH/specs/system/p.md"
  daf "docs-audit: $1" "$CH" "specs/system/p.md:$3"; rm "$CH/specs/system/p.md"; }
ptr "a dead relative link fires"                '[x](gone.md)'                 "1 — dead link: gone.md"
ptr "a dead link under wrapped link text fires" 'text\n[wrapped\ntext](sub/gone.md) tail' "3 — dead link: sub/gone.md"
ptr "a dead link in angle brackets fires"       '[x](<gone 2.md>)'             "1 — dead link: gone 2.md"
ptr "a dead link with a quoted title fires"     "[x](gone3.md 't')"            "1 — dead link: gone3.md"
ptr "a dead anchor in a live file fires"        '[x](notes.md#no-such-heading)' "1 — dead anchor: notes.md#no-such-heading"
ptr "a dead same-file anchor fires"             '# Top\n\n[x](#elsewhere)'    "3 — dead anchor: #elsewhere"
ptr "a citation of a missing sink entry fires"  'See \x602026-01-03-manual-not-there.md\x60.' \
  "1 — cites a sink entry that does not exist: 2026-01-03-manual-not-there.md"
# The class a path-only check missed: the name resolves, in the other sink.
ptr "a decisions/ citation of a gotcha fires"   'See decisions/2026-01-02-manual-a-trap.md.' \
  "1 — cites decisions/2026-01-02-manual-a-trap.md, but that entry is in gotchas/"
ptr "an unknown roadmap step ID fires"          "Step $IDS-aaaaaaaaaaaa moved." "1 — $IDS-aaaaaaaaaaaa is no roadmap step anchor"
ptr "a corpus citation of a missing file fires" 'Per \x60~/.claude/skills/mechanics/no-such-file.md\x60.' \
  "1 — corpus citation does not resolve: ~/.claude/skills/mechanics/no-such-file.md"
# Outside a code span * is emphasis, not a glob: the path is judged.
ptr "a dead corpus citation in bold fires"      'Per **~/.claude/skills/mechanics/no-such-file.md**.' \
  "1 — corpus citation does not resolve: ~/.claude/skills/mechanics/no-such-file.md"
ptr "a corpus citation of a missing section fires" 'Per \x60~/.claude/skills/mechanics/hub.md\x60 §No such heading, see.' \
  "1 — ~/.claude/skills/mechanics/hub.md has no heading matching §No such heading"
# The corpus is plugins/rig: core/, mechanics/ and tools/ sit at its root, a verb's own files under
# skills/<verb>/. An old-form citation resolves either way, in a record; the skills/ fallback must
# not make a miss resolve. In a live doc a resolving old form names its live form.
printf 'Per \x60~/.claude/skills/work/SKILL.md\x60 and ~/.claude/skills/core/.\n' > "$CH/specs/system/gotchas/2026-01-06-manual-old-form.md"
t   "docs-audit: an old-form citation of a verb file in a record resolves" ../docs-audit.sh "$CH"
printf 'Per \x60~/.claude/skills/work/no-such-file.md\x60.\n' > "$CH/specs/system/gotchas/2026-01-06-manual-old-form.md"
daf "docs-audit: a dead old-form citation in a record fires" "$CH" \
  "gotchas/2026-01-06-manual-old-form.md:1 — corpus citation does not resolve: ~/.claude/skills/work/no-such-file.md"
rm "$CH/specs/system/gotchas/2026-01-06-manual-old-form.md"
ptr "an old-form citation of a verb file in a live doc fires" 'Per \x60~/.claude/skills/work/SKILL.md\x60.' \
  "1 — historical citation in a live doc: ~/.claude/skills/work/SKILL.md (write ~/.rig/skills/work/SKILL.md)"
ptr "an old-form citation of a directory in a live doc fires" 'Per ~/.claude/skills/core/ here.' \
  "1 — historical citation in a live doc: ~/.claude/skills/core/ (write ~/.rig/core/)"
ptr "a bare rig verb in a live doc fires"            'Run \x60/work\x60, then /task-done.' \
  "1 — historical citation in a live doc: /work (write /rig:work)"
ptr "a skill citation of a missing rig verb fires"   'Run /rig:no-such-verb.' \
  "1 — skill citation does not resolve: /rig:no-such-verb"
ptr "a plugin install path in a live doc fires"      'See ~/.claude/plugins/cache/m/rig/0.1.0/core/loop.md.' \
  "1 — cites a plugin install path, which moves on every update: .claude/plugins/cache/m/rig/0.1.0/core/loop.md (cite"
ptr "a corpus citation of a missing verb file fires" 'Per \x60~/.claude/skills/work/no-such-file.md\x60.' \
  "1 — corpus citation does not resolve: ~/.claude/skills/work/no-such-file.md"
ptr "a corpus citation of a verb file's missing section fires" 'Per \x60~/.claude/skills/work/SKILL.md\x60 §No such heading, see.' \
  "1 — ~/.claude/skills/work/SKILL.md has no heading matching §No such heading"
# A ~/.rig/<path> citation is a real path under the installed rig: no skills/ fallback.
printf 'Per \x60~/.rig/core/loop.md\x60 and \x60~/.rig/skills/work/SKILL.md\x60.\n' > "$CH/specs/system/p.md"
t   "docs-audit: a ~/.rig citation of a corpus file resolves" ../docs-audit.sh "$CH"
rm "$CH/specs/system/p.md"
ptr "a ~/.rig citation of a verb file outside skills/ fires" 'Per \x60~/.rig/work/SKILL.md\x60.' \
  "1 — corpus citation does not resolve: ~/.rig/work/SKILL.md"
ptr "a missing sink entry behind ./ fires"       'See ./2026-01-03-manual-not-there.md.' \
  "1 — cites a sink entry that does not exist: 2026-01-03-manual-not-there.md"
# A path that opens with a placeholder is this tree's; only a path that starts its token with
# / or ~ is another's.
ptr "a missing sink entry behind a placeholder path fires" 'See \x60<hub>/specs/system/decisions/2026-01-03-manual-not-there.md\x60.' \
  "1 — cites a sink entry that does not exist: decisions/2026-01-03-manual-not-there.md"
# A sink is where the audit looks for one: a decisions/ directory elsewhere indexes nothing.
mkdir -p "$CF/decisions"; printf 'Not a sink entry.\n' > "$CF/decisions/2026-01-08-manual-not-in-a-sink.md"
ptr "an entry-shaped file outside a sink satisfies no citation" 'See \x602026-01-08-manual-not-in-a-sink.md\x60.' \
  "1 — cites a sink entry that does not exist: 2026-01-08-manual-not-in-a-sink.md"
rm -r "$CF/decisions"
ptr "a Supersedes line outside a sink is a citation like any other" '# T\n**Supersedes:** 2020-01-01-manual-gone.md' \
  "2 — cites a sink entry that does not exist: 2020-01-01-manual-gone.md"
# A step ID inside a link the link pass gives no verdict on is still the step pass's.
ptr "a dead step ID in an unjudged link fires"   "[s](https://example.com/x#$IDS-aaaaaaaaaaaa)" "1 — $IDS-aaaaaaaaaaaa is no roadmap step anchor"
# A line that opens with an inline code span in triple backticks is not a fence.
ptr "a dead link after an inline triple-backtick span fires" '\x60\x60\x60code\x60\x60\x60 is inline\n\n[x](gone.md)' "3 — dead link: gone.md"
# One dead pointer is one finding, though two passes could each claim it.
printf '[x](notes.md#%s-aaaaaaaaaaaa)\n' "$IDS" > "$CH/specs/system/p.md"
[ "$(../docs-audit.sh "$CH" 2>&1 | grep -c "specs/system/p.md")" = 1 ] \
  && echo "PASS docs-audit: a dead step anchor in a link is reported once" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: a dead step anchor in a link is reported once"; FAIL=$((FAIL+1)); }
rm "$CH/specs/system/p.md"
# What the scan cannot read is a finding, once, and costs no other finding: the doc itself, a
# link's target, a sink entry read while indexing, a directory.
if [ "$(id -u)" != 0 ]; then
  printf '[x](locked.md#a) [y](gone.md)\n' > "$CH/specs/system/p.md"; printf '# a\n' > "$CH/specs/system/locked.md"
  printf 'A trap.\n' > "$CH/specs/system/gotchas/2026-01-07-manual-locked-entry.md"
  mkdir -p "$CH/specs/system/lockdir"; printf '[x](gone.md)\n' > "$CH/specs/system/lockdir/in.md"
  chmod 000 "$CH/specs/system/locked.md" "$CH/specs/system/gotchas/2026-01-07-manual-locked-entry.md" "$CH/specs/system/lockdir"
  OUT=$(../docs-audit.sh "$CH" 2>&1)
  lk() { if [ "$(printf '%s\n' "$OUT" | grep -cF -- "$2")" = "$3" ]; then echo "PASS docs-audit: $1"; PASS=$((PASS+1))
         else echo "FAIL docs-audit: $1"; FAIL=$((FAIL+1)); fi; }
  lk "an unreadable doc is one finding"                  "specs/system/locked.md — cannot read" 1
  lk "a link to an unreadable doc is not blamed on the citing doc" "specs/system/p.md — cannot read" 0
  lk "findings beside an unreadable link target still print" "specs/system/p.md:1 — dead link: gone.md" 1
  lk "an unreadable link target is not called a dead anchor" "dead anchor: locked.md#a" 0
  lk "an unreadable sink entry is a finding"             "gotchas/2026-01-07-manual-locked-entry.md — cannot read" 1
  lk "an unreadable directory is a finding"              "specs/system/lockdir — cannot read" 1
  lk "an unreadable file does not stop the scan"         "content scan could not run" 0
  # The same hub named by a relative path: one unreadable file is still one finding.
  DA="$(cd .. && pwd -P)/docs-audit.sh"; OUT=$(cd "$CH" && "$DA" . 2>&1)
  lk "an unreadable doc is one finding under a relative hub path" "specs/system/locked.md — cannot read" 1
  chmod 000 "$CH/specs/features"; OUT=$(../docs-audit.sh "$CH" 2>&1); chmod 755 "$CH/specs/features"
  lk "an unreadable features directory is a finding"     "specs/features — cannot read" 1
  lk "an unreadable features directory does not stop the scan" "content scan could not run" 0
  chmod 755 "$CH/specs/system/lockdir"; chmod 644 "$CH/specs/system/locked.md" "$CH/specs/system/gotchas/2026-01-07-manual-locked-entry.md"
  rm -r "$CH/specs/system/lockdir" "$CH/specs/system/locked.md" "$CH/specs/system/gotchas/2026-01-07-manual-locked-entry.md" "$CH/specs/system/p.md"
fi
# An error that is not an unreadable file ends the scan with exit 2, not a clean 0.
python3 ../docs-scan.py "$CH" '(' >/dev/null 2>&1; RC=$?
[ $RC -eq 2 ] && echo "PASS docs-scan: an internal error exits 2" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-scan: an internal error exits 2 (got $RC)"; FAIL=$((FAIL+1)); }
# A scan that cannot run is a finding, never a skip.
mkdir -p "$W/failpy"; printf '#!/bin/sh\nexit 3\n' > "$W/failpy/python3"; chmod +x "$W/failpy/python3"
OUT=$(PATH="$W/failpy:$PATH" ../docs-audit.sh "$CH" 2>&1); RC=$?
[ $RC -eq 1 ] && printf '%s' "$OUT" | grep -qF "content scan could not run (docs-scan.py, exit 3)" \
  && echo "PASS docs-audit: a scan that cannot run fires" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: a scan that cannot run fires"; FAIL=$((FAIL+1)); }
# A superseded entry is history: its dead pointer reports until a later entry names it.
printf 'A ruling, see [the old home](../gone.md).\n' > "$CH/specs/system/decisions/2026-01-01-manual-first-ruling.md"
daf "docs-audit: a dead link in a live decision fires" "$CH" "decisions/2026-01-01-manual-first-ruling.md:1 — dead link: ../gone.md"
printf '# Second\n**Supersedes:** 2026-01-01-manual-first-ruling.md\nThe ruling, restated.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
t   "docs-audit: a dead link in a superseded decision passes" ../docs-audit.sh "$CH"
# The line is read where the sink check reads it. Past that it supersedes nothing, and a
# missing entry it names is a citation like any other.
printf '# Second\n\nOne.\nTwo.\nThree.\n**Supersedes:** 2026-01-01-manual-first-ruling.md, 2020-01-01-manual-gone.md\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: a late Supersedes line supersedes nothing"  "$CH" "decisions/2026-01-01-manual-first-ruling.md:1 — dead link: ../gone.md"
daf "docs-audit: a late Supersedes line naming a missing entry fires" "$CH" \
  "manual-second-ruling.md:6 — cites a sink entry that does not exist: 2020-01-01-manual-gone.md"
rm "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
# A parenthetical after a name scopes the supersession: the entry it names stays live. Backticks
# and a closing period are not part of the name, and a bare backticked name retires the entry.
printf '**Supersedes:** \x602026-01-01-manual-first-ruling.md\x60 (only its scope).\nPart.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: a scoped supersession leaves its entry live" "$CH" "decisions/2026-01-01-manual-first-ruling.md:1 — dead link: ../gone.md"
printf '**Supersedes:** \x602026-01-05-manual-other.md\x60 and \x602026-01-01-manual-first-ruling.md\x60.\nAll.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
printf 'Other.\n' > "$CH/specs/system/decisions/2026-01-05-manual-other.md"
t   "docs-audit: a backticked name joined by and retires its entry" ../docs-audit.sh "$CH"
# A name inside the parenthetical is a citation, not a target; one joined by and is a target.
printf '**Supersedes:** \x602026-01-05-manual-other.md\x60 (and see \x602020-01-01-manual-gone.md\x60)\nPart.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: a missing name in a scope parenthetical is a dead citation" "$CH" \
  "manual-second-ruling.md:1 — cites a sink entry that does not exist: 2020-01-01-manual-gone.md"
printf '**Supersedes:** \x602026-01-05-manual-other.md\x60 (x) and 2020-01-01-manual-gone.md\nPart.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: a missing target after and fires, under a root with a space" "$CH" \
  "manual-second-ruling.md:1 — supersession names a missing file: 2020-01-01-manual-gone.md"
# A scope inside the backticks is still a scope; a second Supersedes line is a citation.
printf '**Supersedes:** \x602026-01-01-manual-first-ruling.md (its scope)\x60\nPart.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: a scope inside the backticks leaves its entry live" "$CH" "decisions/2026-01-01-manual-first-ruling.md:1 — dead link: ../gone.md"
OUT=$(../docs-audit.sh "$CH" 2>&1)
printf '%s' "$OUT" | grep -qF "supersession names a missing file" \
  && { echo "FAIL docs-audit: a scope inside the backticks is not part of the name"; FAIL=$((FAIL+1)); } \
  || { echo "PASS docs-audit: a scope inside the backticks is not part of the name"; PASS=$((PASS+1)); }
printf '**Supersedes:** 2026-01-05-manual-other.md\n**Supersedes:** 2020-01-01-manual-gone.md\nPart.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: a second Supersedes line is a citation like any other" "$CH" \
  "manual-second-ruling.md:2 — cites a sink entry that does not exist: 2020-01-01-manual-gone.md"
printf '**Supersedes:** 2026-01-05-manual-other.md (unclosed\nPart.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: an unbalanced parenthesis fires" "$CH" "supersession line has an unbalanced parenthesis"
printf '**Supersedes:**\nPart.\n' > "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: a Supersedes line naming nothing fires" "$CH" "supersession line has no entry named"
rm "$CH/specs/system/decisions/2026-01-04-manual-second-ruling.md" "$CH/specs/system/decisions/2026-01-05-manual-other.md"
# A name on the line is doc text: a command in it is reported, never run.
printf '**Supersedes:** \x60touch %s/ran1\x60, $(touch %s/ran2)\nX.\n' "$W" "$W" > "$AH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
OUT=$(../docs-audit.sh "$AH" 2>&1)
printf '%s' "$OUT" | grep -qF "supersession names a missing file: touch $W/ran1" \
  && [ ! -e "$W/ran1" ] && [ ! -e "$W/ran2" ] && ! printf '%s' "$OUT" | grep -qF "command not found" \
  && echo "PASS docs-audit: a command on a Supersedes line is never run" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: a command on a Supersedes line is never run"; FAIL=$((FAIL+1)); }
# A Supersedes line naming a missing entry is the supersession check's finding, reported once.
printf '**Supersedes:** 2020-01-01-manual-gone.md\nRestated.\n' > "$AH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
OUT=$(../docs-audit.sh "$AH" 2>&1)
printf '%s' "$OUT" | grep -qF "supersession names a missing file" \
  && ! printf '%s' "$OUT" | grep -qF "cites a sink entry that does not exist: 2020-01-01-manual-gone.md" \
  && echo "PASS docs-audit: a missing supersession target is reported once" && PASS=$((PASS+1)) \
  || { echo "FAIL docs-audit: a missing supersession target is reported once"; FAIL=$((FAIL+1)); }
printf '**Supersedes:** 2020-01-01-manual-gone.md\nRestated.\n\n**Pointer note (2026-10-06):** \x602020-01-01-manual-gone.md\x60 -> gone; never existed\n' > "$AH/specs/system/decisions/2026-01-04-manual-second-ruling.md"
daf "docs-audit: a pointer note does not answer a Supersedes line" "$AH" "supersession names a missing file"
rm "$AH/specs/system/decisions/2026-01-04-manual-second-ruling.md"

# Pointer notes: a decision's body is never edited, so its dead pointer is answered by an
# appended note. $1 is the note text; the entry keeps its dead link to ../gone.md throughout.
DE="$CH/specs/system/decisions/2026-01-01-manual-first-ruling.md"
note() { printf 'A ruling, see [the old home](../gone.md).\n\n%b\n' "$1" > "${2:-$DE}"; }
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60../notes.md\x60'
t   "docs-audit: a dead link its pointer note names passes"  ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 \xe2\x86\x92\n\x602026-01-02-manual-a-trap.md\x60'
t   "docs-audit: a wrapped note with an arrow and a sink-entry successor passes" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60~/.claude/skills/mechanics/hub.md\x60'
t   "docs-audit: a note with a corpus successor passes"      ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60~/.claude/skills/work/SKILL.md\x60'
t   "docs-audit: a note with a verb-file corpus successor passes" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60~/.claude/skills/work/no-such-file.md\x60'
daf "docs-audit: a note whose verb-file corpus successor is missing fires" "$CH" "manual-first-ruling.md:3 — pointer note's successor does not resolve: ~/.claude/skills/work/no-such-file.md"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60~/.rig/core/loop.md\x60'
t   "docs-audit: a note with a ~/.rig successor passes" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60~/.rig/work/SKILL.md\x60'
daf "docs-audit: a note whose ~/.rig successor misses its path fires" "$CH" "manual-first-ruling.md:3 — pointer note's successor does not resolve: ~/.rig/work/SKILL.md"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60gotchas/2026-01-02-manual-a-trap.md\x60'
t   "docs-audit: a note with a sink-prefixed successor passes" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60../../../repos/r1/README.md\x60'
t   "docs-audit: a note whose successor is in a clone is not judged" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60decisions/2026-01-02-manual-a-trap.md\x60'
daf "docs-audit: a note whose successor names the wrong sink fires" "$CH" "pointer note's successor does not resolve: decisions/2026-01-02-manual-a-trap.md"
printf 'A ruling, see decisions/2026-01-09-manual-retired.md.\n\n**Pointer note (2026-10-06):** \x602026-01-09-manual-retired.md\x60 -> \x60https://example.com/where-it-went\x60\n' > "$DE"
t   "docs-audit: a note naming the entry answers its prefixed citation; a URL successor is not judged" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60specs/system/notes.md\x60'
t   "docs-audit: a note whose successor is a path from the hub root passes" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60../../../../outside-the-tree.md\x60'
t   "docs-audit: a note whose successor is outside the tree is not judged" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60~/notes/where-it-went.md\x60'
t   "docs-audit: a note whose successor is a home path is not judged" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> gone'
daf "docs-audit: a note saying gone without saying where fires" "$CH" "manual-first-ruling.md:3 — malformed pointer note"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60nowhere.md:12\x60'
daf "docs-audit: a successor with a colon is a path, not a URL" "$CH" "pointer note's successor does not resolve: nowhere.md:12"
note '**Pointer note (2026-10-06):** \x60gone.md\x60 -> gone; nowhere'
daf "docs-audit: a note naming the tail of a path fires"      "$CH" "pointer note names \`gone.md\`, which the entry does not contain"
note '**Pointer note (2026-10-06):** \x60md\x60 -> gone; nowhere'
daf "docs-audit: a note naming a fragment of a pointer fires" "$CH" "pointer note names \`md\`, which the entry does not contain"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> gone; the content is in the task that removed it'
t   "docs-audit: a note recording a target that is gone passes" ../docs-audit.sh "$CH"
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60../also-gone.md\x60'
daf "docs-audit: a note whose successor is dead fires"       "$CH" "manual-first-ruling.md:3 — pointer note's successor does not resolve: ../also-gone.md"
note '**Pointer note (2026-10-06):** \x60../other.md\x60 -> \x60../notes.md\x60'
daf "docs-audit: a note naming a pointer the entry lacks fires" "$CH" "manual-first-ruling.md:3 — pointer note names \`../other.md\`, which the entry does not contain"
daf "docs-audit: a note for another pointer leaves the dead one reported" "$CH" "manual-first-ruling.md:1 — dead link: ../gone.md"
note '**Pointer note:** \x60../gone.md\x60 -> \x60../notes.md\x60'
daf "docs-audit: an undated pointer note fires as malformed" "$CH" "manual-first-ruling.md:3 — malformed pointer note"
# Gotchas are corrected in place: a note there excuses nothing.
note '**Pointer note (2026-10-06):** \x60../gone.md\x60 -> \x60../notes.md\x60' "$CH/specs/system/gotchas/2026-01-02-manual-a-trap.md"
printf 'A ruling.\n' > "$DE"
daf "docs-audit: a pointer note in a gotcha excuses nothing" "$CH" "gotchas/2026-01-02-manual-a-trap.md:1 — dead link: ../gone.md"
printf 'A trap.\n' > "$CH/specs/system/gotchas/2026-01-02-manual-a-trap.md"

# --- task-session-resolver / loop-telemetry ---
# Fixture transcript store. The generator is python3 because the fixtures are JSONL and a
# heredoc of hand-written JSON is where these tests would rot first.
TS="$W/telemetry"; TID="TST-aaaaaaaaaaaa"
python3 - "$TS" "$TID" << 'FIXTURE'
import json, os, sys
root, tid = sys.argv[1], sys.argv[2]
SECRET = "SUPERSECRETTOKEN123"          # must never reach the extractor's output
SECRET_CD = "CDCHAINSECRET456"          # same, but planted BEHIND a `cd` separator
def w(path, records):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as fh:
        for r in records:
            fh.write(json.dumps(r) + "\n")
def usage(out, think, cache_read, cache_creation=0):
    return {"input_tokens": 5, "cache_read_input_tokens": cache_read,
            "cache_creation_input_tokens": cache_creation, "output_tokens": out,
            "output_tokens_details": {"thinking_tokens": think}}
def asst(ts, mid, content, use_, model="claude-opus-5", stop=None):
    """ONE JSONL record. Real transcripts emit one record PER CONTENT BLOCK, all repeating
    the message's id and usage — so a multi-block turn is written as several asst() calls
    sharing mid and use_, and the extractor must count that message once. `stop` is the
    record's stop_reason: only a sub-agent record carrying one holds the message's final usage."""
    return {"type": "assistant", "timestamp": ts, "cwd": "/tmp/x", "gitBranch": "main",
            "message": {"id": mid, "model": model, "content": content, "usage": use_,
                        "stop_reason": stop}}
def use(tid_, name, params):
    return {"type": "tool_use", "id": tid_, "name": name, "input": params}
def result(ts, tid_, err=False):
    return {"type": "user", "timestamp": ts, "message": {"content": [
        {"type": "tool_result", "tool_use_id": tid_, "is_error": err, "content": "out"}]}}

# --- session A: authored. Exercises per-block record splitting, the typed/injected split,
#     a secret in a quoted env assignment, and all three agent-return shapes.
U1 = usage(100, 40, 1000)      # msg-1, split across THREE records below
A = f"{root}/projects/-proj-a/sess-authored.jsonl"
w(A, [
    {"type": "custom-title", "customTitle": "authored session"},
    # A turn the user actually typed.
    {"type": "user", "timestamp": "2026-01-01T10:00:00Z", "cwd": "/tmp/x", "gitBranch": "main",
     "message": {"content": [{"type": "text", "text": f"please run {tid}"}]}},
    # A prompt the harness injected — a skill body, flagged isMeta. Must NOT count as typed.
    {"type": "user", "timestamp": "2026-01-01T10:00:30Z", "isMeta": True,
     "message": {"content": [{"type": "text", "text": "Base directory for this skill: /x"}]}},
    # Injected but NOT isMeta: the text-marker branch is the only thing that catches this, and
    # it is the largest injected class in real data (347 of 993 injected turns).
    {"type": "user", "timestamp": "2026-01-01T10:00:40Z",
     "message": {"content": [{"type": "text",
      "text": "<task-notification>\n<task-id>abc</task-id>\n</task-notification>"}]}},
    # msg-1 as three records sharing one id and one usage.
    asst("2026-01-01T10:01:00Z", "msg-1", [{"type": "thinking", "thinking": "planning"}], U1),
    asst("2026-01-01T10:01:01Z", "msg-1", [{"type": "text", "text": "writing the doc"}], U1),
    asst("2026-01-01T10:01:02Z", "msg-1", [use(
        "tu-write", "Write",
        {"file_path": f"/hub/specs/repo-docs/r/tasks/{tid}/summary.md"})], U1),
    result("2026-01-01T10:02:00Z", "tu-write"),
    # The secret sits inside a QUOTED ASSIGNMENT: splitting on whitespace put the second half
    # of the value into argv0 and emitted it.
    asst("2026-01-01T10:02:30Z", "msg-pre", [use("tu-pre", "Read", {"file_path": "/x/core/loop.md"})],
         usage(10, 0, 600)),
    result("2026-01-01T10:02:40Z", "tu-pre"),
    asst("2026-01-01T10:03:00Z", "msg-2", [use("tu-bash", "Bash",
         {"command": f'TOKEN="sk-live {SECRET}" curl https://example.invalid'})],
         usage(50, 10, 2000)),
    result("2026-01-01T10:04:00Z", "tu-bash", err=True),
    # A hub mandates `cd <clone>` before repo work, so the first token is `cd` on nearly every
    # command and the diagnostic collapsed to it. The house idiom separates with a NEWLINE, not
    # `&&` — measured: 0 of 11 failing commands in the analysed run used `&&`. Both separators
    # are pinned so a fix for one cannot silently drop the other, and each guard the unwrapped
    # segment must re-run is pinned ALONE — a secret the whitelist would have caught anyway
    # tests nothing about the assignment guard.
    asst("2026-01-01T10:04:10Z", "msg-cd", [
        # Newline separator: the measured house idiom. Reports the real executable.
        use("tu-cdnl", "Bash", {"command": "cd /repo\ncurl -sS https://example.invalid/gone"}),
        # Unwrapped segment leads with an assignment whose value is a PATH, so basename()
        # reduces it to a whitelist-clean token. Only the leading-assignment guard, re-run on
        # the segment, yields "?" — it pins that layer alone.
        use("tu-cdassign", "Bash",
            {"command": f"cd /repo && TOKEN=/usr/bin/{SECRET_CD} curl https://example.invalid"}),
        # ONE separator inside a quoted value: the whole command is balanced, the segment is
        # not, so shlex refuses the segment.
        use("tu-cdquote", "Bash",
            {"command": f'cd /repo && echo "a && {SECRET_CD} b"'}),
        # TWO separators inside ONE quoted value is the shape that leaks: the piece between
        # them is quote-balanced, assignment-free and whitelist-clean, so every downstream
        # guard passes it and the cd ARGUMENT is emitted as the executable name. What stops it
        # is the `shlex` parse inside `_is_plain_segment` — the cut leaves segment 0 holding an
        # unbalanced quote. This is the suite's only fixture reaching that branch. Reported by
        # review; it was live and green before this fixture existed.
        use("tu-cdleak", "Bash",
            {"command": f'cd "/repo;{SECRET_CD};x" && curl https://example.invalid'}),
        # `shlex` is not a shell parser: `$(`, a backtick, `$((` and `#` are ordinary
        # characters to it, so a separator inside a substitution or a same-line comment cuts
        # the command WITHOUT unbalancing a quote. Both shapes shipped as live leaks and were
        # caught in review while this suite was green. They are pinned with the planted
        # secret, so the grep below — not just the name list — fails if either reopens.
        use("tu-cdsubst", "Bash",
            {"command": f"cd $(echo;{SECRET_CD};x) && curl https://example.invalid"}),
        use("tu-cdcomment", "Bash",
            {"command": f"cd /repo  # note;{SECRET_CD};x\ngit push"}),
        # The guard has to hold on EVERY level of the walk, not just the first: a chain can
        # be plain up to level 2 and hide the substitution there.
        use("tu-cdlevel2", "Bash",
            {"command": f"cd /a && cd $(echo;{SECRET_CD};y) && curl https://example.invalid"}),
        # One fixture per CHARACTER CLASS the guard rejects, not per construct: review found
        # that relaxing the backtick, or `<`/`>`, or the regex's trailing anchor, each
        # reopened a live leak while all 126 tests stayed green.
        use("tu-cdtick", "Bash",
            {"command": f"cd `echo;{SECRET_CD};x` && curl https://example.invalid"}),
        # A heredoc body is pure data and bash never runs the line at all. This is also the
        # clause most likely to be relaxed on purpose, since `cd /a 2>/dev/null && ...` is the
        # single largest source of hints this guard gives up.
        use("tu-cdheredoc", "Bash",
            {"command": f"cd /a <<EOF\n;{SECRET_CD};\nEOF\ncurl https://example.invalid"}),
        # Every other metacharacter fixture puts the construct at the START of a token, so a
        # prefix match cannot be told from a full match. This one puts it mid-token.
        use("tu-cdmidtoken", "Bash",
            {"command": f"cd /a$(echo;{SECRET_CD};x) && curl https://example.invalid"}),
        # ...and this one puts it BEFORE the `cd`, which basename() still resolves to `cd`,
        # so a guard that skipped token 0 would consume it.
        use("tu-cdprefix", "Bash",
            {"command": f"$(echo;{SECRET_CD};x)/cd /a && curl https://example.invalid"}),
        # `cd <hub> && cd repos/<key> && ...` is the same idiom nested, so the walk repeats
        # while the segment it consumed is itself a whole `cd`.
        use("tu-cdchain", "Bash",
            {"command": "cd /hub && cd repos/k && git rev-parse --nope"}),
        # `&&` and a newline BOTH separate here, so the walk steps over an empty segment. The
        # skip is the only thing between this and a "?" — nothing else in the suite has one.
        use("tu-cdempty", "Bash",
            {"command": "cd /repo &&\ncurl -sS https://example.invalid/empty"}),
        # The walk runs out of segments: every one of them is a `cd`. Nothing else in the
        # suite reaches that return, so mutating it used to pass.
        use("tu-cdonly", "Bash", {"command": "cd /a && cd /b"}),
        # `;` and `||` separate too, and dropping either from the set left every other
        # fixture green.
        use("tu-cdsemi", "Bash", {"command": "cd /repo; sed -n 1p missing"}),
        use("tu-cdor", "Bash", {"command": "cd /repo || ls /nope"})],
         usage(20, 0, 500)),
    result("2026-01-01T10:04:10Z", "tu-cdnl", err=True),
    result("2026-01-01T10:04:11Z", "tu-cdassign", err=True),
    result("2026-01-01T10:04:12Z", "tu-cdquote", err=True),
    result("2026-01-01T10:04:13Z", "tu-cdleak", err=True),
    result("2026-01-01T10:04:13Z", "tu-cdsubst", err=True),
    result("2026-01-01T10:04:13Z", "tu-cdcomment", err=True),
    result("2026-01-01T10:04:13Z", "tu-cdlevel2", err=True),
    result("2026-01-01T10:04:13Z", "tu-cdtick", err=True),
    result("2026-01-01T10:04:13Z", "tu-cdheredoc", err=True),
    result("2026-01-01T10:04:13Z", "tu-cdmidtoken", err=True),
    result("2026-01-01T10:04:13Z", "tu-cdprefix", err=True),
    result("2026-01-01T10:04:14Z", "tu-cdchain", err=True),
    result("2026-01-01T10:04:15Z", "tu-cdempty", err=True),
    result("2026-01-01T10:04:16Z", "tu-cdonly", err=True),
    result("2026-01-01T10:04:17Z", "tu-cdsemi", err=True),
    result("2026-01-01T10:04:18Z", "tu-cdor", err=True),
    # A plain failing command: argv0 must be reported. The command above must NOT be, because
    # its first token is an assignment whose value could be anything.
    asst("2026-01-01T10:04:30Z", "msg-5", [use("tu-curl", "Bash",
         {"command": "curl -sS https://example.invalid/missing"})], usage(20, 0, 500)),
    result("2026-01-01T10:04:40Z", "tu-curl", err=True),
    # Parses cleanly and is not an assignment, but the name carries characters a command name
    # does not have — the whitelist backstop, which was previously untested.
    asst("2026-01-01T10:04:50Z", "msg-6", [use("tu-weird", "Bash",
         {"command": "'./we!rd$cmd' --x"})], usage(20, 0, 500)),
    result("2026-01-01T10:04:55Z", "tu-weird", err=True),
    # Unbalanced quote: shlex raises, and the old fallback to a whitespace split reinstated the
    # leak. This token ("echo") would pass the whitelist, so only refusing on ValueError
    # yields "?" — it pins that layer alone. 4.0% of real commands fail to shlex-parse.
    asst("2026-01-01T10:04:56Z", "msg-8", [use("tu-unterm", "Bash",
         {"command": 'echo "unterminated'})], usage(20, 0, 500)),
    result("2026-01-01T10:04:57Z", "tu-unterm", err=True),
    # An assignment whose value is a PATH: basename() reduces it to a whitelist-clean token, so
    # only the leading-assignment guard yields "?" — it pins that layer alone.
    asst("2026-01-01T10:04:58Z", "msg-9", [use("tu-envpath", "Bash",
         {"command": "TOKEN=/usr/bin/secretpath curl x"})], usage(20, 0, 500)),
    result("2026-01-01T10:04:59Z", "tu-envpath", err=True),
    asst("2026-01-01T10:05:00Z", "msg-3", [use("tu-agent1", "Agent", {"prompt": "a"}),
                                           use("tu-agent2", "Agent", {"prompt": "b"}),
                                           use("tu-agent3", "Agent", {"prompt": "c"})],
         usage(60, 0, 3000)),
    result("2026-01-01T10:20:00Z", "tu-agent1"),   # returned, HAS a meta sidecar
    result("2026-01-01T10:20:30Z", "tu-agent3"),   # returned, has NO meta sidecar
    # tu-agent2: no tool_result at all -> the only genuinely non-returning agent.
    {"type": "user", "timestamp": "2026-01-01T10:21:00Z", "isCompactSummary": True,
     "message": {"content": [{"type": "text", "text": "summary"}]}},
    asst("2026-01-01T10:22:00Z", "msg-4",
         [use("tu-read", "Read", {"file_path": "/x/core/loop.md"}),
          use("tu-grep", "Bash", {"command": "grep -n x /x/skills/demo/SKILL.md"})],
         usage(250, 100, 90000, 5000)),
    result("2026-01-01T10:23:00Z", "tu-read"),
    result("2026-01-01T10:23:30Z", "tu-grep"),
    asst("2026-01-01T10:23:31Z", "msg-r1", [use("tu-r1", "Read", {"file_path": "/x/app/main.py"})], usage(10, 0, 600)),
    result("2026-01-01T10:23:32Z", "tu-r1"),
    asst("2026-01-01T10:23:33Z", "msg-r2", [use("tu-r2", "Read", {"file_path": "/x/app/main.py"})], usage(10, 0, 600)),
    result("2026-01-01T10:23:34Z", "tu-r2"),
    asst("2026-01-01T10:23:35Z", "msg-r3", [use("tu-r3", "Read", {"file_path": "/x/app/main.py"})], usage(10, 0, 600)),
    result("2026-01-01T10:23:36Z", "tu-r3"),
    asst("2026-01-01T10:23:37Z", "msg-sk", [use("tu-sk", "Skill", {"skill": "work"})], usage(10, 0, 600)),
    result("2026-01-01T10:23:38Z", "tu-sk"),
    asst("2026-01-01T10:23:39Z", "msg-e1", [use("tu-e1", "Edit", {"file_path": "/x/app/edit.py"})], usage(10, 0, 600)),
    result("2026-01-01T10:23:40Z", "tu-e1"),
    asst("2026-01-01T10:23:41Z", "msg-e2", [use("tu-e2", "Edit", {"file_path": "/x/app/edit.py"})], usage(10, 0, 600)),
    result("2026-01-01T10:23:42Z", "tu-e2"),
    asst("2026-01-01T10:23:43Z", "msg-e3", [use("tu-e3", "Edit", {"file_path": "/x/app/edit.py"})], usage(10, 0, 600)),
    result("2026-01-01T10:23:44Z", "tu-e3"),
    # A spawn with no result and NOTHING after it: the session is still open, so this agent is
    # in flight, not non-returning. tu-agent2 above is the opposite case — work continued past
    # it — and the two together pin the discriminator.
    asst("2026-01-01T10:24:00Z", "msg-7", [use("tu-live", "Agent", {"prompt": "still going"})],
         usage(20, 0, 500)),
])
# Only tu-agent1 gets a sidecar. Metas are written at spawn and carry no completion field, so
# sidecar presence must not decide whether an agent returned.
# The two records share one message id and carry RISING usage — the real sub-agent shape.
# Taking the first record's usage reports 300; the truth is 700, on the stop record.
w(f"{root}/projects/-proj-a/sess-authored/subagents/agent-one.jsonl",
  [asst("2026-01-01T10:06:00Z", "sub-1", [{"type": "thinking", "thinking": "x"}],
        usage(300, 90, 10), model="claude-sonnet-5"),
   asst("2026-01-01T10:06:01Z", "sub-1", [use("s1", "Bash", {"command": "ls"})],
        usage(700, 200, 10), model="claude-sonnet-5", stop="tool_use")])
with open(f"{root}/projects/-proj-a/sess-authored/subagents/agent-one.meta.json", "w") as fh:
    json.dump({"agentType": "general-purpose", "model": "sonnet", "spawnDepth": 1,
               "toolUseId": "tu-agent1"}, fh)

# --- session B: a SECOND authored session in a different project dir (multi-session run).
w(f"{root}/projects/-proj-b/sess-second.jsonl", [
    {"type": "custom-title", "customTitle": "second session"},
    asst("2026-01-02T09:00:00Z", "msg-b1", [use("tu-c", "Bash",
         {"command": f"git commit -m 'docs({tid}): more work'"})], usage(10, 0, 100)),
    result("2026-01-02T09:01:00Z", "tu-c"),
])

# --- session C: a LATER, DIFFERENT task that merely discusses this one, at high density and
#     inside the commit window. The false positive that must never join the run.
w(f"{root}/projects/-proj-a/sess-mention.jsonl", [
    {"type": "custom-title", "customTitle": f"narrow the {tid} gotcha"},
    asst("2026-01-01T11:00:00Z", "msg-c1", [{"type": "text", "text": (tid + " ") * 40}],
         usage(10, 0, 100)),
])

w(f"{root}/projects/-proj-a/sess-outside.jsonl", [
    {"type": "custom-title", "customTitle": f"much later chat about {tid}"},
    asst("2026-09-01T10:00:00Z", "msg-o1", [{"type": "text", "text": (tid + " ") * 40}],
         usage(10, 0, 100)),
])

# --- session D: writes /tmp, but its heredoc BODY quotes the task-doc path. Authorship must
#     key on the redirect's actual target, not on the path appearing somewhere in the command.
w(f"{root}/projects/-proj-a/sess-heredoc.jsonl", [
    {"type": "custom-title", "customTitle": "unrelated task touching the docs"},
    asst("2026-01-01T11:05:00Z", "msg-d1", [use("tu-h", "Bash", {"command":
        "cat > /tmp/update_registry.py << 'PYTHON'\n"
        f"# see [summary](specs/repo-docs/r/tasks/{tid}/summary.md)\n" + f"{tid} " * 30 +
        "\nPYTHON"})], usage(10, 0, 100)),
    result("2026-01-01T11:06:00Z", "tu-h"),
])

# --- one store per Bash authorship mechanism. Each session's ONLY authorship evidence is the
#     mechanism named, and no session commits under scope, so each test isolates one branch.
for name, cmd in [
    ("sedi", f"sed -i '' 's/^Phase:.*/Phase: review/' /hub/specs/r/tasks/{tid}/summary.md"),
    ("gitadd", f"git add /hub/specs/r/tasks/{tid}/summary.md"),
    ("redirect", f"cat > /hub/specs/r/tasks/{tid}/summary.md << 'MD'\nbody\nMD"),
    ("tee", f"printf x | tee /hub/specs/r/tasks/{tid}/summary.md"),
]:
    w(f"{root}/authorship/-proj-{name}/sess-{name}.jsonl", [
        {"type": "custom-title", "customTitle": name},
        asst("2026-01-01T10:00:00Z", f"msg-{name}", [use(f"tu-{name}", "Bash", {"command": cmd})],
             usage(10, 0, 100)),
        result("2026-01-01T10:00:10Z", f"tu-{name}"),
    ])

# --- store with nothing but a mention, for the refusal path.
w(f"{root}/mentiononly/-proj-z/sess-x.jsonl", [
    asst("2026-01-01T10:00:00Z", "msg-z1", [{"type": "text", "text": f"saw {tid} in the log"}],
         usage(10, 0, 100))])

# --- session M: measurement shapes, in a store of its own so session A's counts stay put.
#     Who typed each user record, the rulings, and a sub-agent whose output is partly unrecorded.
def typed(ts, text, origin=None, turn=None):
    rec = {"type": "user", "timestamp": ts, "message": {"content": text}}
    if origin:
        rec["origin"] = {"kind": origin}
    if turn:
        rec["turnOrigin"] = turn
    return rec
def answered(ts, tid_, answers):
    rec = result(ts, tid_)
    rec["toolUseResult"] = {"questions": [], "answers": answers}
    return rec
M = f"{root}/measure/-proj-m/sess-measure.jsonl"
w(M, [
    # TYPED, by the origin-less fallback: a slash command the user typed with arguments. Its
    # text opens with <command-message>, which the prefix list once classed as injected.
    typed("2026-01-01T10:00:00Z", "<command-message>task-done</command-message>\n"
          "<command-name>/task-done</command-name>\n<command-args>and /wrap-up</command-args>"),
    {"type": "user", "timestamp": "2026-01-01T10:00:01Z", "isMeta": True,
     "message": {"content": [{"type": "text", "text": "Base directory for this skill: /x"}]}},
    # TYPED, by origin: a bare slash command (no args), and a worktree session's opening prompt,
    # which the harness prefixes with a <system-reminder> — prefix alone says injected.
    typed("2026-01-01T10:00:02Z", "<command-message>wrap-up</command-message>\n"
          "<command-name>/wrap-up</command-name>", origin="human"),
    typed("2026-01-01T10:00:03Z", "<system-reminder>\nworktree\n</system-reminder>\nfix it",
          origin="human", turn="human"),
    # INJECTED: a local command, with no origin (fallback prefix), and two plain-text records
    # whose origin says the harness wrote them — the fallback alone would call them typed.
    typed("2026-01-01T10:00:04Z", "<command-name>/context</command-name>\n"
          "<command-message>context</command-message>"),
    typed("2026-01-01T10:00:05Z", "a hand-back with no marker", origin="peer"),
    typed("2026-01-01T10:00:06Z", "Reply with the single word OK.", turn="sdk"),
    # TYPED by turnOrigin alone: its prefix says injected, so a check that read only
    # origin.kind would fall back to the prefix and call it injected.
    typed("2026-01-01T10:00:07Z", "<system-reminder>\nx\n</system-reminder>\ngo ahead",
          turn="human"),
    # Rulings: two questions answered in one call, one in another, one call rejected.
    # tu-q1 carries a `Plan gate` question beside an `Approach` one: the only gate counted.
    # tu-q2 is only `Approach`; tu-q3 has malformed `questions`; tu-q5 is a `Plan gate` the user
    # rejected; tu-q6 is an answered question headed plain `Plan` — so plan_gates must come out 1.
    asst("2026-01-01T10:01:00Z", "msg-q1", [use("tu-q1", "AskUserQuestion", {"questions": [
                                               {"header": "Approach", "question": "a?"},
                                               {"header": "Plan gate", "question": "b?"}]}),
                                           use("tu-q2", "AskUserQuestion", {"questions": [
                                               {"header": "Approach", "question": "c?"}]}),
                                           use("tu-q4", "AskUserQuestion", {"questions": []}),
                                           use("tu-q5", "AskUserQuestion", {"questions": [
                                               {"header": "Plan gate", "question": "d?"}]}),
                                           use("tu-q6", "AskUserQuestion", {"questions": [
                                               {"header": "Plan", "question": "e?"}]})],
         usage(10, 0, 100), stop="tool_use"),
    answered("2026-01-01T10:01:30Z", "tu-q1", {"Plan?": "Approve", "Backlog?": "Leave out"}),
    answered("2026-01-01T10:01:31Z", "tu-q2", {"Scope?": "my own words"}),
    # An answers dict with nothing in it answered nothing: no ruling, and no ruling line.
    answered("2026-01-01T10:01:32Z", "tu-q4", {}),
    # A gate the user rejected (string toolUseResult) is no answered gate; a `Plan` header is no gate.
    dict(result("2026-01-01T10:01:33Z", "tu-q5", err=True),
         toolUseResult="User rejected tool use"),
    answered("2026-01-01T10:01:34Z", "tu-q6", {"Plan?": "Approve"}),
    asst("2026-01-01T10:02:00Z", "msg-q3", [use("tu-q3", "AskUserQuestion", {"questions": "Plan"})],
         usage(10, 0, 100), stop="tool_use"),
    # A rejected call's toolUseResult is a STRING in real transcripts, not a dict.
    dict(result("2026-01-01T10:02:30Z", "tu-q3", err=True),
         toolUseResult="User rejected tool use"),
    asst("2026-01-01T10:03:00Z", "msg-m4", [use("tu-agm", "Agent", {"prompt": "x"})],
         usage(10, 0, 100), stop="tool_use"),
    result("2026-01-01T10:04:00Z", "tu-agm"),
])
# One final message (500) and one with only the streaming-start snapshot (8): the snapshot
# must not be summed as output, and the run must not print a sub-agent figure at all.
w(f"{root}/measure/-proj-m/sess-measure/subagents/agent-m.jsonl",
  [asst("2026-01-01T10:03:10Z", "sub-m1", [{"type": "text", "text": "x"}], usage(500, 0, 10),
        stop="end_turn"),
   asst("2026-01-01T10:03:20Z", "sub-m2", [{"type": "text", "text": "y" * 2000}], usage(8, 0, 10))])
with open(f"{root}/measure/-proj-m/sess-measure/subagents/agent-m.meta.json", "w") as fh:
    json.dump({"agentType": "general-purpose", "model": "opus", "spawnDepth": 1,
               "toolUseId": "tu-agm"}, fh)

# --- malformed + empty inputs
os.makedirs(f"{root}/bad", exist_ok=True)
with open(f"{root}/bad/malformed.jsonl", "w") as fh:
    fh.write(json.dumps(asst("2026-01-01T10:00:00Z", "m1",
                             [{"type": "text", "text": "hi"}], usage(10, 0, 100))) + "\n")
    fh.write("{not json at all\n")
    fh.write("[1,2,3]\n")
open(f"{root}/bad/empty.jsonl", "w").close()
FIXTURE

# A hub whose commit subjects carry the task scope, so the git bracket resolves and the
# mention-only session lands inside it — the conditions that would tempt a false positive.
# Two commits, because a real task's bracket is its open and close commits. (A single commit
# would not break overlap detection — overlaps() is an interval intersection, so a zero-width
# bracket IS overlapped by any window containing it.)
TH="$W/telhub"; git init -q "$TH"
# Without --fixed-strings the parens are a capture group under this setting, so a subject
# carrying the bare ID widens the bracket. The config is what makes the flag observable.
git -C "$TH" config grep.patternType extended
for D in 10:30 11:30; do
  GIT_AUTHOR_DATE="2026-01-01T$D:00+00:00" GIT_COMMITTER_DATE="2026-01-01T$D:00+00:00" \
    git -C "$TH" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "docs($TID): fixture $D"
done

R=../task-session-resolver.py
t  "resolver: authored session resolves"        sh -c "$R $TID --projects '$TS/projects' --hub '$TH' > '$W/r1.txt'"
t  "resolver: run includes both authored sessions" sh -c "[ \$(grep -c . '$W/r1.txt') -eq 2 ]"
t  "resolver: run names the authored session"    grep -q sess-authored "$W/r1.txt"
t  "resolver: run names the second session"      grep -q sess-second "$W/r1.txt"
# The measured false positive: a later task discussing this one outranks the real run on
# density alone, so density may never add a session to the run by itself.
t  "resolver: high-density mention excluded"     sh -c "! grep -q sess-mention '$W/r1.txt'"
# A heredoc body that quotes the task-doc path is not authorship: the write target was /tmp.
t  "resolver: heredoc-body path is not authorship" sh -c "! grep -q sess-heredoc '$W/r1.txt'"
t  "resolver: probable session is reported, not silently dropped" \
   sh -c "$R $TID --projects '$TS/projects' --hub '$TH' 2>&1 >/dev/null | grep -q PROBABLE"
# sess-outside is as dense as the probable ones but its window sits months past the bracket,
# so only a real interval test keeps it a mention. With overlaps() stubbed true it is promoted.
t  "resolver: a dense session outside the commit window stays a mention" \
   sh -c "$R $TID --projects '$TS/projects' --hub '$TH' --list | grep -q '\[mention *\] sess-outside'"
# Each of these sessions' ONLY evidence is one Bash write mechanism. bash_authors_doc() could
# be stubbed to `return False` with the whole suite still green before these existed.
for M in sedi gitadd redirect tee; do
  t  "resolver: authorship via $M is detected" \
     sh -c "$R $TID --projects '$TS/authorship' | grep -q sess-$M"
done
t  "resolver: --include adds a non-authored session" \
   sh -c "$R $TID --projects '$TS/projects' --hub '$TH' --include sess-mention | grep -q sess-mention"
tf "resolver: unknown --include fires"           sh -c "$R $TID --projects '$TS/projects' --include nosuch"
tf "resolver: mention-only store refuses"        sh -c "$R $TID --projects '$TS/mentiononly' --hub '$TH'"
tf "resolver: malformed TASK-ID fires"           sh -c "$R TST-nothex --projects '$TS/projects'"
tf "resolver: missing projects dir fires"        sh -c "$R $TID --projects '$TS/nowhere'"
# --grep is a regex; the parenthesised scope must be matched literally.
# A commit that merely names the bare ID, long after the task's own commits.
GIT_AUTHOR_DATE="2026-06-01T10:00:00+00:00" GIT_COMMITTER_DATE="2026-06-01T10:00:00+00:00" \
  git -C "$TH" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "chore: mention $TID elsewhere"
t  "resolver: commit scope grep is literal, not a capture group" \
   sh -c "$R $TID --projects '$TS/projects' --hub '$TH' --list | grep -q 'git bracket: 2026-01-01.*2026-01-01'"

# NOTE: never write `sys.exit(0 if ok else print(...))` in an assertion here — print() returns
# None and sys.exit(None) exits 0, so the assertion can never fail. Three of these shipped and
# were caught only by mutation testing.
L=../loop-telemetry.py
$L "$TS/projects/-proj-a/sess-authored.jsonl" --task-id "$TID" > "$W/tel.json" 2>/dev/null
# THE LEAK TEST. The secret sits inside a quoted env assignment, which is where a
# whitespace-splitting argv0 emitted half of it as the "executable name".
t  "telemetry: planted secret never reaches output" \
   sh -c "! grep -q SUPERSECRETTOKEN123 '$W/tel.json'"
# Exact ORDERED list, not a grep and not a multiset: "?" is emitted for three different
# reasons (assignment-led, shlex-refused, whitelist-rejected) and "cd" for a fourth, so only
# position tells you which branch fired for which fixture. The fixtures are, in order:
# quoted-assignment leak, cd+newline, cd+assignment, cd+quoted-separator, cd+leak-shape,
# cd+command-substitution, cd+same-line-comment, cd+substitution at walk level 2,
# cd+backticks, cd+heredoc, cd+mid-token substitution, cd+substitution before the `cd`,
# cd+cd chain, cd+empty segment, cd-only chain, cd+`;`, cd+`||`, plain curl, weird name,
# unterminated quote, assignment-with-path.
t  "telemetry: argv0 reports names and refuses guesses" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); got=[e['argv0'] for s in d['sessions'] for e in s['tool_errors']]; (print('got',got), sys.exit(1)) if got!=['?','curl','?','?','cd','cd','cd','cd','cd','cd','cd','cd','git','curl','cd','sed','ls','curl','?','?','?'] else sys.exit(0)" "$W/tel.json"
# THE SECOND LEAK TEST. `cd`-unwrapping is the only path that reports a token the caller did not
# write first, so every guard has to hold on the UNWRAPPED segment too, not just the first one.
# A grep for the first secret cannot fail on this branch — it is not planted there. Planted
# twice: behind an assignment (the assignment guard) and inside a doubly-cut quoted value (the
# whole-`cd` guard), which is the shape that actually leaked.
t  "telemetry: planted secret behind a cd separator never reaches output" \
   sh -c "! grep -q CDCHAINSECRET456 '$W/tel.json'"
# The house idiom separates with a NEWLINE, so an `&&`-only fix reads as passing while
# resolving nothing; and the idiom nests, so a one-level walk still reports `cd`. Named
# separately from the list above so either regression says what broke. Counted, not indexed:
# an index moves whenever a fixture is inserted, and the list assertion above already covers
# order. `git` comes only from the chain fixture; the three `curl`s are the newline, the
# empty-segment and the plain fixtures, and a regression in any of them drops the count.
t  "telemetry: cd is unwrapped through a newline and through a chain" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); g=[e['argv0'] for s in d['sessions'] for e in s['tool_errors']]; (print('got',g), sys.exit(1)) if (g.count('curl'),g.count('git'))!=(3,1) else sys.exit(0)" "$W/tel.json"
# One message written as three records must be counted ONCE. Keying anything but
# `message.id` multiplies the reading — mutate fold_usage's key to see all three fail.
# The expected values are NOT restated in prose: they move whenever a fixture is added,
# and a stale one reads as the broken value it was written to warn about.
t  "telemetry: per-block records counted once (output)" grep -q '"main": 660' "$W/tel.json"
t  "telemetry: per-block records counted once (turns)"  grep -q '"assistant_turns": 18' "$W/tel.json"
t  "telemetry: thinking tokens deduped too"      grep -q '"thinking_main": 150' "$W/tel.json"
t  "telemetry: compaction counted"               grep -q '"compactions": 1' "$W/tel.json"
# 5 input + 90000 cache_read + 5000 cache_creation on the largest request.
t  "telemetry: context peak is input+cache sum"  grep -q '"context_peak_tokens": 95005' "$W/tel.json"
t  "telemetry: sub-agent inventory read from meta" grep -q '"agent_type": "general-purpose"' "$W/tel.json"
# Sub-agent records stream partials, so the LAST record of a message holds the real count.
# First-occurrence accounting reports 300 here and undercounted the real store by 2.95x.
t  "telemetry: sub-agent usage takes the per-message maximum" grep -q '"subagents": 700' "$W/tel.json"
t  "telemetry: a complete sub-agent run reports no unrecorded messages" \
   grep -q '"subagent_messages_unrecorded": 0' "$W/tel.json"
# Session M: who typed what, rulings, and unrecorded sub-agent output. Each assertion reads the
# field, and each fixture shape has its own line so a regression names the rule it broke.
$L "$TS/measure/-proj-m/sess-measure.jsonl" > "$W/telm.json" 2>/dev/null
t  "telemetry: typed slash commands and an origin-tagged opening prompt are typed" \
   python3 -c "import json,sys; s=json.load(open(sys.argv[1]))['sessions'][0]; (print(s['human_turn_lines']), sys.exit(1)) if s['human_turn_lines']!=[1,3,4,8] else sys.exit(0)" "$W/telm.json"
t  "telemetry: skill body, local command and harness-origin records are injected" \
   python3 -c "import json,sys; r=json.load(open(sys.argv[1]))['run']; (print(r['injected_turns']), sys.exit(1)) if r['injected_turns']!=4 else sys.exit(0)" "$W/telm.json"
t  "telemetry: slash commands counted with and without args" \
   python3 -c "import json,sys; r=json.load(open(sys.argv[1]))['run']; (print(r['slash_command_turns']), sys.exit(1)) if r['slash_command_turns']!=2 else sys.exit(0)" "$W/telm.json"
# One per answered QUESTION, not per call; the rejected call answered nothing.
t  "telemetry: rulings count answered questions, not calls or rejections" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); r=d['run']; s=d['sessions'][0]; (print(r['rulings'], s['ruling_lines']), sys.exit(1)) if (r['rulings'], len(s['ruling_lines']))!=(4,3) else sys.exit(0)" "$W/telm.json"
# Only answered calls with a `Plan gate`-headed question count: the `Approach`-only call, the
# malformed-input call, the rejected gate and the answered plain `Plan` question do not.
t  "telemetry: plan_gates counts answered Plan gate questions only" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); (print(d['run']['plan_gates'], d['sessions'][0]['plan_gates']), sys.exit(1)) if (d['run']['plan_gates'], d['sessions'][0]['plan_gates'])!=(1,1) else sys.exit(0)" "$W/telm.json"
t  "telemetry: plan_gates is zero where no question is Plan gate-headed" \
   python3 -c "import json,sys; r=json.load(open(sys.argv[1]))['run']; (print(r['plan_gates']), sys.exit(1)) if r['plan_gates']!=0 else sys.exit(0)" "$W/tel.json"
# A snapshot-only message makes the sub-agent figure unknown: null, never the recorded sum.
t  "telemetry: unrecorded sub-agent output is null, not the snapshot sum" \
   python3 -c "import json,sys; o=json.load(open(sys.argv[1]))['run']['output_tokens']; (print(o), sys.exit(1)) if (o['subagents'], o['total'], o['subagents_recorded'], o['subagent_messages_unrecorded'])!=(None, None, 500, 1) else sys.exit(0)" "$W/telm.json"
t  "telemetry: the agent entry is null too, its recorded sum labelled" \
   python3 -c "import json,sys; a=json.load(open(sys.argv[1]))['sessions'][0]['subagents'][0]; (print(a), sys.exit(1)) if (a['output_tokens'], a['thinking_tokens'], a['output_tokens_recorded'], a['output_unrecorded_messages'])!=(None, None, 500, 1) else sys.exit(0)" "$W/telm.json"
t  "telemetry: a complete agent entry keeps its figure" \
   python3 -c "import json,sys; a=json.load(open(sys.argv[1]))['sessions'][0]['subagents'][0]; (print(a), sys.exit(1)) if (a['output_tokens'], a['output_tokens_recorded'])!=(700, 700) else sys.exit(0)" "$W/tel.json"
t  "telemetry: digest prints n/a for unrecorded sub-agent output" \
   sh -c "$L '$TS/measure/-proj-m/sess-measure.jsonl' --text | grep -q 'n/a sub-agent'"
# Non-returning means no tool_result — NOT a missing meta sidecar. tu-agent2 has no result;
# tu-agent3 returned but has no sidecar and must not be reported.
t  "telemetry: non-returning agent is the one with no tool_result" \
   grep -q '"tool_use_id": "tu-agent2"' "$W/tel.json"
t  "telemetry: returned agent without a meta sidecar is not non-returning" \
   sh -c "! grep -q '\"tool_use_id\": \"tu-agent3\"' '$W/tel.json'"
# Read the field, don't grep the file: `tool_use_id` also appears in the sub-agent inventory,
# so a raw grep counted the returning agent's meta entry too and would pass either way.
t  "telemetry: trailing unresolved spawn is in flight, not non-returning" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); s=d['sessions'][0]; (print('in_flight', s['in_flight_agents']), sys.exit(1)) if [a['tool_use_id'] for a in s['in_flight_agents']]!=['tu-live'] else sys.exit(0)" "$W/tel.json"
t  "telemetry: exactly one non-returning agent" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); ids=[a['tool_use_id'] for s in d['sessions'] for a in s['non_returning_agents']]; sys.exit(0 if ids==['tu-agent2'] else 1)" "$W/tel.json"
# Both sides of the split are asserted: a fixture with no injected record let an
# unconditional 'everything is typed' implementation pass.
t  "telemetry: typed user turn counted"          grep -q '"human_turns": 1' "$W/tel.json"
t  "telemetry: injected turns counted, both shapes" grep -q '"injected_turns": 2' "$W/tel.json"
t  "telemetry: corpus read attributed to its file" grep -q '"core/loop.md": 2' "$W/tel.json"
# A Skill tool call is the verb running; a SKILL.md path in another tool's input is a file
# mention. Conflating them once reported `work` as invoked 25 times in a run that invoked it 2.
t  "telemetry: skill invocation is not a SKILL.md mention" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); r=d['run']; (print(r['skill_invocations'], r['skill_file_mentions']), sys.exit(1)) if (r['skill_invocations']!={'work':1} or r['skill_file_mentions']!={'demo':1}) else sys.exit(0)" "$W/tel.json"
# `grep` is not a whole-file read, so the SKILL.md path is a mention and not a read.
t  "telemetry: a grep is a mention, not a read" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); (print(d['run']['skill_file_reads']), sys.exit(1)) if d['run']['skill_file_reads']!={} else sys.exit(0)" "$W/tel.json"
# The friction block carries the lines the SKILL tells its reader to open, not just a count.
# All FOUR friction classes carry the lines the SKILL tells its reader to open — a class with
# a count but no lines makes "open the transcript at the line numbers, and only there"
# impossible to follow. bash_failure_streaks carries `first_line` rather than a list.
t  "telemetry: bash failure streak reports its first line" \
   python3 -c "import json,sys; f=json.load(open(sys.argv[1]))['sessions'][0]['friction']['bash_failure_streaks']; (print(f), sys.exit(1)) if not (len(f)==1 and f[0]['failures']==3 and isinstance(f[0]['first_line'], int) and f[0]['first_line']>0) else sys.exit(0)" "$W/tel.json"
t  "telemetry: repeat edits reported with their line numbers" \
   python3 -c "import json,sys; f=json.load(open(sys.argv[1]))['sessions'][0]['friction']['repeat_edits']; (print(f), sys.exit(1)) if not (len(f)==1 and f[0]['count']==3 and len(f[0]['lines'])==3 and f[0]['path'].endswith('app/edit.py')) else sys.exit(0)" "$W/tel.json"
t  "telemetry: re-read after compaction split before/after" \
   python3 -c "import json,sys; f=json.load(open(sys.argv[1]))['sessions'][0]['friction']['reread_after_compaction']; (print(f), sys.exit(1)) if not (len(f)==1 and f[0]['path'].endswith('core/loop.md') and len(f[0]['before'])==1 and len(f[0]['after'])==1) else sys.exit(0)" "$W/tel.json"
# #8: the verb opens the transcript at these lines, so which record a message's context point
# is attributed to is behavior, not an implementation detail. First record of the message.
t  "telemetry: context point attributed to the message's first line" \
   python3 -c "import json,sys; cs=json.load(open(sys.argv[1]))['sessions'][0]['context_series']; (print(cs[:3]), sys.exit(1)) if cs[0][0]!=5 else sys.exit(0)" "$W/tel.json"
t  "telemetry: repeat reads reported with their line numbers" \
   python3 -c "import json,sys; f=json.load(open(sys.argv[1]))['sessions'][0]['friction']['repeat_reads']; (print(f), sys.exit(1)) if not (len(f)==1 and f[0]['count']==3 and len(f[0]['lines'])==3 and f[0]['path'].endswith('app/main.py')) else sys.exit(0)" "$W/tel.json"
t  "telemetry: skill file mentions roll up to the run" \
   python3 -c "import json,sys; d=json.load(open(sys.argv[1])); (print(d['run'].get('skill_file_mentions')), sys.exit(1)) if d['run']['skill_file_mentions']!={'demo':1} else sys.exit(0)" "$W/tel.json"
# A malformed line must be COUNTED, not silently skipped: a transcript that fails to parse
# would otherwise report zeros that read as a cheap, clean run.
t  "telemetry: malformed lines counted, not zeroed" \
   sh -c "$L '$TS/bad/malformed.jsonl' | grep -q '\"malformed_lines\": 2'"
tf "telemetry: empty transcript fires"           sh -c "$L '$TS/bad/empty.jsonl'"
tf "telemetry: missing transcript fires"         sh -c "$L '$TS/bad/nosuch.jsonl'"
t  "telemetry: multi-session run aggregates sessions" \
   sh -c "$R $TID --projects '$TS/projects' --hub '$TH' 2>/dev/null | $L - --task-id $TID | grep -q '\"sessions\": 2'"

# --- loop-telemetry-rollup ---
RH="$W/rollhub"; RD="$RH/specs/repo-docs/r1/loop-telemetry"; mkdir -p "$RD"
mk() { # mk <file> <date> <task-id> <slug> <peak> [corpus-sha]
  cat > "$RD/$1" << JSON
{"task_id": "$3", "slug": "$4", "date": "$2", "corpus_commit": "${6:-deadbeefcafe1234}",
 "run": {"sessions": 1, "active_seconds": 1800, "context_peak_tokens": $5,
         "output_tokens": {"total": 300, "main": 200, "subagents": 100,
                           "subagent_messages_unrecorded": 0},
         "subagents": {"count": 2, "non_returning": 0}, "compactions": 0,
         "human_turns": 3, "rulings": 7, "tool_errors": 1}}
JSON
}
mk 2026-01-01-TST-aaaaaaaaaaaa.json 2026-01-01 TST-aaaaaaaaaaaa first 1000
mk 2026-02-01-TST-bbbbbbbbbbbb.json 2026-02-01 TST-bbbbbbbbbbbb second 2000 abc1234def5678
RU=../loop-telemetry-rollup.py
tf "rollup: --check on a missing index fires"    sh -c "$RU '$RH' --check"
t  "rollup: rebuild writes the index"            sh -c "$RU '$RH' && [ -f '$RD/index.md' ]"
t  "rollup: --check passes after rebuild"        sh -c "$RU '$RH' --check"
t  "rollup: newest run is the first row"         sh -c "grep -n 'second (TST-bbbbbbbbbbbb)' '$RD/index.md' | cut -d: -f1 | head -1 | xargs -I{} test {} -lt \$(grep -n 'first (TST-aaaaaaaaaaaa)' '$RD/index.md' | cut -d: -f1 | head -1)"
t  "rollup: row carries the main+sub token split" grep -q '| 300 (200+100) |' "$RD/index.md"
t  "rollup: row carries typed and rulings"       grep -q '| 3 | 7 |' "$RD/index.md"
# `plan_gates` is optional: a row carrying it renders it, one without renders `—`.
printf '{"task_id": "TST-77777777777g", "slug": "gated", "date": "2026-07-07", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":3,"main":2,"subagents":1,"subagent_messages_unrecorded":0}, "subagents": {"count":1,"non_returning":0}, "compactions": 0, "human_turns": 2, "rulings": 4, "plan_gates": 5, "tool_errors": 0}}\n' \
  > "$RD/2026-07-07-TST-77777777777g.json"
$RU "$RH" >/dev/null
t  "rollup: a row with plan_gates renders its value" \
   grep -q 'gated (TST-77777777777g).*| 2 | 4 | 5 | 0 |' "$RD/index.md"
t  "rollup: a row without plan_gates renders a dash" \
   grep -q 'first (TST-aaaaaaaaaaaa).*| 3 | 7 | — | 1 |' "$RD/index.md"
t  "rollup: the gates column is in the header" grep -q '| rulings | gates | errors |' "$RD/index.md"
for bad in -1 '"abc"' 1.5 true; do
  printf '{"task_id": "TST-77777777777g", "slug": "gated", "date": "2026-07-07", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":3,"main":2,"subagents":1,"subagent_messages_unrecorded":0}, "subagents": {"count":1,"non_returning":0}, "compactions": 0, "human_turns": 2, "rulings": 4, "plan_gates": %s, "tool_errors": 0}}\n' "$bad" \
    > "$RD/2026-07-07-TST-77777777777g.json"
  t  "rollup: plan_gates $bad is rejected by name" \
     sh -c "$RU '$RH' --check 2>&1 | grep -q 'non-numeric metric(s) run.plan_gates'"
done
rm "$RD/2026-07-07-TST-77777777777g.json"; $RU "$RH" >/dev/null
# Unrecorded sub-agent output renders n/a; a report from the earlier extractor (no finality or
# rulings keys) still renders, its suspect figures marked `?` and the missing metric `—`.
printf '{"task_id": "TST-77777777777b", "slug": "unrecorded", "date": "2026-07-02", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":null,"main":200,"subagents":null,"subagents_recorded":40,"subagent_messages_unrecorded":3}, "subagents": {"count":1,"non_returning":0}, "compactions": 0, "human_turns": 2, "rulings": 0, "tool_errors": 0}}\n' \
  > "$RD/2026-07-02-TST-77777777777b.json"
printf '{"task_id": "TST-77777777777c", "slug": "legacy", "date": "2026-07-03", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":300,"main":200,"subagents":100}, "subagents": {"count":1,"non_returning":0}, "compactions": 0, "human_turns": 2, "tool_errors": 0}}\n' \
  > "$RD/2026-07-03-TST-77777777777c.json"
$RU "$RH" >/dev/null
t  "rollup: unrecorded sub-agent output renders n/a" grep -q '| n/a (200+n/a) |' "$RD/index.md"
t  "rollup: an earlier extractor's row is marked, not dropped" \
   grep -q 'legacy (TST-77777777777c).*| 300? (200+100?) |.*| 2? | — |' "$RD/index.md"
# With no sub-agents an earlier extractor's 0 is exact, so that row carries no `?` on output.
printf '{"task_id": "TST-77777777777e", "slug": "legacynoagents", "date": "2026-07-05", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":200,"main":200,"subagents":0}, "subagents": {"count":0,"non_returning":0}, "compactions": 0, "human_turns": 2, "tool_errors": 0}}\n' \
  > "$RD/2026-07-05-TST-77777777777e.json"
$RU "$RH" >/dev/null
t  "rollup: an earlier extractor's row without sub-agents has an exact output" \
   grep -q 'legacynoagents (TST-77777777777e).*| 200 (200+0) |' "$RD/index.md"
rm "$RD/2026-07-02-TST-77777777777b.json" "$RD/2026-07-03-TST-77777777777c.json" "$RD/2026-07-05-TST-77777777777e.json"
# A null sub-agent figure is legitimate only beside a positive unrecorded count; anywhere else
# it is the null the validator exists to name.
printf '{"task_id": "TST-77777777777d", "slug": "nullsub", "date": "2026-07-04", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":null,"main":200,"subagents":null,"subagent_messages_unrecorded":0}, "subagents": {"count":1,"non_returning":0}, "compactions": 0, "human_turns": 2, "rulings": 0, "tool_errors": 0}}\n' \
  > "$RD/2026-07-04-TST-77777777777d.json"
t  "rollup: a null sub-agent figure without an unrecorded count is rejected" \
   sh -c "$RU '$RH' --check 2>&1 | grep -q 'non-numeric metric(s) run.output_tokens.total, run.output_tokens.subagents'"
rm "$RD/2026-07-04-TST-77777777777d.json"
# The unrecorded count licenses a null sub-agent figure and total — never a null `main`, which
# the renderer cannot format.
printf '{"task_id": "TST-77777777777f", "slug": "nullmain", "date": "2026-07-06", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":null,"main":null,"subagents":null,"subagent_messages_unrecorded":3}, "subagents": {"count":1,"non_returning":0}, "compactions": 0, "human_turns": 2, "rulings": 0, "tool_errors": 0}}\n' \
  > "$RD/2026-07-06-TST-77777777777f.json"
t  "rollup: a null main is rejected even beside an unrecorded count" \
   sh -c "$RU '$RH' --check 2>&1 | grep -q 'non-numeric metric(s) run.output_tokens.main\$'"
rm "$RD/2026-07-06-TST-77777777777f.json"
# The optional keys are validated when present: a string renders as garbage, not as a crash.
printf '{"task_id": "TST-77777777777f", "slug": "badopt", "date": "2026-07-06", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":3,"main":2,"subagents":1,"subagent_messages_unrecorded":"0"}, "subagents": {"count":1,"non_returning":0}, "compactions": 0, "human_turns": 2, "rulings": "abc", "tool_errors": 0}}\n' \
  > "$RD/2026-07-06-TST-77777777777f.json"
t  "rollup: non-numeric unrecorded count and rulings are rejected by name" \
   sh -c "$RU '$RH' --check 2>&1 | grep -q 'non-numeric metric(s) run.output_tokens.subagent_messages_unrecorded, run.rulings'"
rm "$RD/2026-07-06-TST-77777777777f.json"; $RU "$RH" >/dev/null
# Two different shas, so a renderer that hard-codes one cannot pass.
t  "rollup: row carries its own short corpus commit" \
   sh -c "grep -q '\`deadbee\`' '$RD/index.md' && grep -q '\`abc1234\`' '$RD/index.md'"
# The in-flight annotation is rendered next to non-returning; both are documented in HEADER.
printf '{"task_id": "TST-77777777777a", "slug": "inflight", "date": "2026-07-01", "corpus_commit": "beefcafe1234", "run": {"sessions": 1, "active_seconds": 60, "context_peak_tokens": 1, "output_tokens": {"total":1,"main":1,"subagents":0}, "subagents": {"count":3,"non_returning":1,"in_flight":2}, "compactions": 0, "human_turns": 0, "tool_errors": 0}}\n' \
  > "$RD/2026-07-01-TST-77777777777a.json"
$RU "$RH" >/dev/null
t  "rollup: row annotates non-returning and in-flight agents" \
   grep -q '3 (1 non-returning) (2 in flight)' "$RD/index.md"
rm "$RD/2026-07-01-TST-77777777777a.json"; $RU "$RH" >/dev/null
# The corpus commit is what makes two rows comparable, so a report without it is rejected
# rather than rendered as an incomparable row.
python3 -c "import json,sys,pathlib
p=pathlib.Path(sys.argv[1]); d=json.loads(p.read_text()); del d['corpus_commit']
pathlib.Path(sys.argv[2]).write_text(json.dumps(d))" \
  "$RD/2026-01-01-TST-aaaaaaaaaaaa.json" "$RD/2026-04-01-TST-99999999999a.json"
t  "rollup: report without a corpus commit is REJECTED by name" \
   sh -c "$RU '$RH' --check 2>&1 | grep -q 'missing required key(s) corpus_commit'"
rm "$RD/2026-04-01-TST-99999999999a.json"; $RU "$RH" >/dev/null
# Rebuilds must be byte-identical or --check is noise: no clock reads, total ordering.
$RU "$RH" >/dev/null; cp "$RD/index.md" "$W/roll1.md"; $RU "$RH" >/dev/null
t  "rollup: rebuild is deterministic"            cmp -s "$W/roll1.md" "$RD/index.md"
# A report missing a required key must FAIL, not silently produce a row of guessed zeros.
printf '{"task_id": "TST-cccccccccccc", "slug": "nodate"}\n' > "$RD/2026-03-01-TST-cccccccccccc.json"
tf "rollup: report missing a required key fires" sh -c "$RU '$RH' --check"
rm "$RD/2026-03-01-TST-cccccccccccc.json"
printf 'not json\n' > "$RD/2026-03-02-TST-dddddddddddd.json"
tf "rollup: unparseable report fires"            sh -c "$RU '$RH' --check"
rm "$RD/2026-03-02-TST-dddddddddddd.json"
# A present-but-empty `run` block rendered an all-zero row, indistinguishable in the trend
# table from a genuinely cheap run.
printf '{"task_id": "TST-eeeeeeeeeeee", "slug": "emptyrun", "date": "2026-03-03", "corpus_commit": "deadbeefcafe1234", "run": {}}\n' \
  > "$RD/2026-03-03-TST-eeeeeeeeeeee.json"
t  "rollup: report with an empty run block is REJECTED by name" \
   sh -c "$RU '$RH' --check 2>&1 | grep -q 'missing required key(s) run.sessions'"
# A null metric passed presence-only validation and then raised an unhandled TypeError inside
# render(), aborting the whole directory instead of naming the one bad report.
printf '{"task_id": "TST-eeeeeeeeeeee", "slug": "nullmetric", "date": "2026-03-03", "corpus_commit": "deadbeefcafe1234", "run": {"sessions": 1, "active_seconds": null, "context_peak_tokens": 1, "output_tokens": {"total":1,"main":1,"subagents":0}, "subagents": {"count":0,"non_returning":0}, "compactions": 0, "human_turns": 0, "tool_errors": 0}}\n' \
  > "$RD/2026-03-04-TST-eeeeeeeeeeef.json"
t  "rollup: null metric is rejected by name, not a traceback" \
   sh -c "$RU '$RH' --check 2>&1 | grep -q 'non-numeric metric(s) run.active_seconds'"
rm "$RD/2026-03-04-TST-eeeeeeeeeeef.json"
# A null/empty corpus commit rendered a row reading `None`.
printf '{"task_id": "TST-eeeeeeeeeeee", "slug": "nullsha", "date": "2026-03-05", "corpus_commit": null, "run": {"sessions": 1, "active_seconds": 1, "context_peak_tokens": 1, "output_tokens": {"total":1,"main":1,"subagents":0}, "subagents": {"count":0,"non_returning":0}, "compactions": 0, "human_turns": 0, "tool_errors": 0}}\n' \
  > "$RD/2026-03-05-TST-eeeeeeeeeeeg.json"
t  "rollup: null corpus commit is rejected by name" \
   sh -c "$RU '$RH' --check 2>&1 | grep -q 'corpus_commit is not a commit sha'"
rm "$RD/2026-03-05-TST-eeeeeeeeeeeg.json"
rm "$RD/2026-03-03-TST-eeeeeeeeeeee.json"
# Determinism must survive a tie on the sort key, which is where an unstable comparator shows.
# Same date as `second`, so the tiebreak is the only thing deciding the order.
mk 2026-02-01-TST-ffffffffffff.json 2026-02-01 TST-ffffffffffff samedate 3000
$RU "$RH" >/dev/null
t  "rollup: same-date rows break the tie on task_id, descending" \
   sh -c "[ \$(grep -n 'samedate (TST-ffffffffffff)' '$RD/index.md' | cut -d: -f1) -lt \$(grep -n 'second (TST-bbbbbbbbbbbb)' '$RD/index.md' | cut -d: -f1) ]"
rm "$RD/2026-02-01-TST-ffffffffffff.json"; $RU "$RH" >/dev/null
t  "rollup: hub with no reports is not an error" sh -c "mkdir -p '$W/emptyhub/specs/repo-docs' && $RU '$W/emptyhub'"
# Silence on a hub with nothing to index is indistinguishable from a crash-free no-op.
t  "rollup: a hub with no telemetry dir says so"  sh -c "$RU '$W/emptyhub' | grep -q 'nothing to index'"
tf "rollup: non-hub path fires"                  sh -c "$RU '$W/nothub'"
# An unwritable index must fail by name, not as a traceback. The fixture directory must NOT be
# named after the string under test: when it was called "unwritable", an uncaught traceback
# still matched the grep via its own file path, so the assertion passed against a crash.
UD="$W/roblocked/specs/repo-docs/r1/loop-telemetry"; mkdir -p "$UD"
RD_SAVE="$RD"; RD="$UD"; mk 2026-08-01-TST-aaaaaaaaaaaa.json 2026-08-01 TST-aaaaaaaaaaaa nowrite 1000; RD="$RD_SAVE"
# Remove the index BEFORE dropping write permission: chmod'ing the directory first leaves an
# already-writable index.md in place, so the write succeeds and the test proves nothing.
$RU "$W/roblocked" >/dev/null
rm -f "$UD/index.md"; chmod 500 "$UD"
t  "rollup: unwritable index fails by name" \
   sh -c "$RU '$W/roblocked' 2>&1 | grep -q 'FAIL .*unwritable (' "
t  "rollup: unwritable index does not traceback" \
   sh -c "! $RU '$W/roblocked' 2>&1 | grep -q Traceback"
tf "rollup: unwritable index exits nonzero"      sh -c "$RU '$W/roblocked'"
chmod 700 "$UD"
# A REJECTED report must never cause a write. Rendering the surviving set while exiting 1
# blanked the table whenever one report was transiently unreadable — worse than staleness.
KD="$W/keep/specs/repo-docs/r1/loop-telemetry"; mkdir -p "$KD"
RD_SAVE="$RD"; RD="$KD"; mk 2026-06-01-TST-aaaaaaaaaaaa.json 2026-06-01 TST-aaaaaaaaaaaa keeprow 1000; RD="$RD_SAVE"
$RU "$W/keep" >/dev/null
printf 'not json\n' > "$KD/2026-06-01-TST-aaaaaaaaaaaa.json"
tf "rollup: a rejected report still exits nonzero" sh -c "$RU '$W/keep'"
t  "rollup: a rejected report leaves the index untouched" grep -q 'keeprow (TST-aaaaaaaaaaaa)' "$KD/index.md"
t  "rollup: it says the index was left unchanged"  sh -c "$RU '$W/keep' 2>&1 | grep -q 'left unchanged'"
# A directory that never held a report or an index is not stale.
mkdir -p "$W/bare/specs/repo-docs/r1/loop-telemetry"
t  "rollup: a bare loop-telemetry dir is not STALE" sh -c "$RU '$W/bare' --check"
$RU "$W/bare" >/dev/null
t  "rollup: a bare loop-telemetry dir gets no index on rebuild" \
   sh -c "! [ -f '$W/bare/specs/repo-docs/r1/loop-telemetry/index.md' ]"
# An emptied report set must leave a rebuildable EMPTY index, not a stale one. Skipping the
# render when no reports remain left --check reporting "nothing to index" and exiting 0 while
# index.md still displayed rows for reports that no longer existed.
ED="$W/emptied/specs/repo-docs/r1/loop-telemetry"; mkdir -p "$ED"
RD_SAVE="$RD"; RD="$ED"; mk 2026-05-01-TST-aaaaaaaaaaaa.json 2026-05-01 TST-aaaaaaaaaaaa gone 1000; RD="$RD_SAVE"
$RU "$W/emptied" >/dev/null
t  "rollup: index carries the row while its report exists" grep -q 'gone (TST-aaaaaaaaaaaa)' "$ED/index.md"
mv "$ED/2026-05-01-TST-aaaaaaaaaaaa.json" "$W/emptied/"
tf "rollup: emptied report set makes the index STALE" sh -c "$RU '$W/emptied' --check"
$RU "$W/emptied" >/dev/null
t  "rollup: rebuild drops the row for a removed report" sh -c "! grep -q 'gone (TST-aaaaaaaaaaaa)' '$ED/index.md'"
# render([]) must still carry the header, not be an empty file.
t  "rollup: an emptied index keeps its header"     grep -q 'Loop telemetry — cross-run index' "$ED/index.md"

# --- git-safety ---
# PreToolUse(Bash). Asks, never denies, on a force-push, hard reset, clean-force or branch delete
# with its flag in any position. An ask parses the emitted JSON and checks the reason's class, so a
# malformed payload or a swapped branch fails; silence is exit 0 with no output.
gsp() { jq -n --arg c "$1" --arg t "${2:-Bash}" '{tool_name:$t,tool_input:{command:$c}}'; }
GS_PUSH="Force-push detected."; GS_RESET='`git reset --hard` discards'
GS_CLEAN='`git clean -f` permanently deletes'; GS_BRANCH="Branch deletion detected."
gsok() { if [ "$1" = 1 ]; then echo "PASS git-safety: $2"; PASS=$((PASS+1)); else echo "FAIL git-safety: $2"; FAIL=$((FAIL+1)); fi; }
gsasks() {  # out rc reason-prefix
  [ "$2" = 0 ] && printf '%s' "$1" | jq -e --arg w "$3" '.hookSpecificOutput
    | .hookEventName=="PreToolUse" and .permissionDecision=="ask" and (.permissionDecisionReason|startswith($w))' >/dev/null 2>&1; }
gsask() { local name="$1" want="$2" out rc; out=$(gsp "$3" "${4:-}" | ../git-safety.sh); rc=$?
  if gsasks "$out" "$rc" "$want"; then gsok 1 "$name"; else gsok 0 "$name ($out)"; fi; }
gssilent() { local name="$1" out rc; out=$(gsp "$2" "${3:-}" | ../git-safety.sh); rc=$?
  if [ "$rc" = 0 ] && [ -z "$out" ]; then gsok 1 "$name"; else gsok 0 "$name ($out)"; fi; }
t "git-safety: jq present" command -v jq
gsask "force-push --force asks"                      "$GS_PUSH"   "git push --force origin feat"
gsask "force-push -f asks"                           "$GS_PUSH"   "git push -f origin feat"
gsask "force-push --force-with-lease asks"           "$GS_PUSH"   "git push --force-with-lease origin feat"
gsask "force-push with the flag after the refspec asks" "$GS_PUSH" "git push origin feat --force"
gsask "force-push with -c before push asks"          "$GS_PUSH"   "git -c x=y push --force"
gsask "force-push with -C before push asks"          "$GS_PUSH"   "git -C /tmp/r push -f origin feat"
gsask "hard reset asks"                              "$GS_RESET"  "git reset --hard HEAD~1"
gsask "hard reset with the flag after the target asks" "$GS_RESET" "git reset HEAD~1 --hard"
gsask "hard reset with -c before reset asks"         "$GS_RESET"  "git -c x=y reset --hard"
gsask "clean -f asks"                                "$GS_CLEAN"  "git clean -f"
gsask "clean -fd asks"                               "$GS_CLEAN"  "git clean -fd"
gsask "clean -xdf asks"                              "$GS_CLEAN"  "git clean -xdf"
gsask "clean -d -f asks"                             "$GS_CLEAN"  "git clean -d -f"
gsask "clean with -C before clean asks"              "$GS_CLEAN"  "git -C /tmp/r clean -f"
gsask "clean with the flag after the path asks"      "$GS_CLEAN"  "git clean . -f"
gsask "branch -d asks"                               "$GS_BRANCH" "git branch -d old"
gsask "branch -D asks"                               "$GS_BRANCH" "git branch -D old"
gsask "branch --delete asks"                         "$GS_BRANCH" "git branch --delete old"
gsask "branch delete with the flag after the name asks" "$GS_BRANCH" "git branch old -D"
gsask "branch delete with -c before branch asks"     "$GS_BRANCH" "git -c x=y branch -D old"
gssilent "plain push stays silent"                   "git push origin feat"
gssilent "soft reset stays silent"                   "git reset --soft HEAD~1"
gssilent "mixed reset stays silent"                  "git reset HEAD f"
gssilent "clean -n stays silent"                     "git clean -n"
gssilent "clean -nd stays silent"                    "git clean -nd"
gssilent "branch -a stays silent"                    "git branch -a"
gssilent "branch create stays silent"                "git branch feat"
gssilent "branch -m stays silent"                    "git branch -m old new"
gssilent "git status stays silent"                   "git status"
gssilent "a non-git command naming push --force stays silent" "echo push --force"
gssilent "a non-Bash tool stays silent"              "git push --force" Edit
# Without jq the guard reads the payload with sed and builds the ask with printf. Claude Code
# sends the payload on one line with fields after the command, so these cases do too.
GSNJ="$W/gs-nojq-bin"; mkdir -p "$GSNJ"
for njt in cat sed grep head tr; do ln -s "$(command -v "$njt")" "$GSNJ/$njt"; done
t "git-safety: the no-jq PATH holds no jq" env PATH="$GSNJ" /bin/sh -c '! command -v jq'
gspl() { jq -nc --arg c "$1" --arg t "${2:-Bash}" --arg d "${3:-d}" '{tool_name:$t,tool_input:{command:$c,description:$d}}'; }
gsnjask() { local name="$1" want="$2" out rc; out=$(gspl "$3" | PATH="$GSNJ" /bin/sh ../git-safety.sh); rc=$?
  if gsasks "$out" "$rc" "$want"; then gsok 1 "$name"; else gsok 0 "$name ($out)"; fi; }
gsnjsilent() { local name="$1" out rc; out=$(gspl "$2" "${3:-}" "${4:-}" | PATH="$GSNJ" /bin/sh ../git-safety.sh); rc=$?
  if [ "$rc" = 0 ] && [ -z "$out" ]; then gsok 1 "$name"; else gsok 0 "$name ($out)"; fi; }
gsnjask "without jq a force-push asks"               "$GS_PUSH"   "git -c x=y push --force"
gsnjask "without jq a hard reset asks"               "$GS_RESET"  "git -c x=y reset --hard"
gsnjask "without jq a clean-force asks"              "$GS_CLEAN"  "git -c x=y clean -fd"
gsnjask "without jq a branch delete asks"            "$GS_BRANCH" "git -c x=y branch old -D"
gsnjask "without jq a force-push after a quoted argument asks" "$GS_PUSH" 'git commit -m "wip" && git push --force'
gsnjask "without jq a flag before a newline asks"    "$GS_RESET"  "$(printf 'git reset --hard\necho ok')"
gsnjask "without jq a flag after a tab asks"         "$GS_PUSH"   "$(printf 'git push\t--force')"
gsnjsilent "without jq a force-push named only in the description stays silent" "git status" "" "before any git push --force"
gsnjsilent "without jq a plain push stays silent"    "git push origin feat"
gsnjsilent "without jq a non-Bash tool stays silent" "git push --force" Edit
# --- spawn-depth-guard ---
# PreToolUse(Agent). Same calibrated identity discriminator as spawn-git-guard: .agent_id is
# the witness, .agent_type is stamped on the main driver too and proves nothing. Depth is not
# in the payload, so the guard caps depth at 1 (main spawns; a sub-agent does not) and a
# genuinely recursive orchestration opts in with CC_ALLOW_RECURSION=1 and a raised
# CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH.
# MEASURED 2026-09-10: drivers dispatched 3/5/7 agents while 33/24/27 ran, and whole trees
# inherited opus because no spawn passed a model. Both rules are planted below; the tier rule
# stands down when CLAUDE_CODE_SUBAGENT_MODEL names a default, so the helpers unset it.
dpay() { # $1=tool $2=model $3=subagent_type $4=agent_id  ('' omits the key)
  jq -n --arg t "$1" --arg m "$2" --arg s "$3" --arg a "$4" \
    '{tool_name:$t, tool_input:({description:"d",prompt:"p"}
      + (if $m=="" then {} else {model:$m} end)
      + (if $s=="" then {} else {subagent_type:$s} end))}
     + (if $a=="" then {} else {agent_id:$a} end)'; }
MAINENV="AI_AGENT=claude-code_2-1-265_harness"
ddeny() { local name="$1" out; shift
  out=$(dpay "$@" | env -u CLAUDE_SUBAGENT -u CLAUDE_CODE_SUBAGENT_MODEL $MAINENV ../spawn-depth-guard.sh)
  if [ -n "$out" ] && printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1
  then echo "PASS spawn-depth-guard: $name"; PASS=$((PASS+1))
  else echo "FAIL spawn-depth-guard: $name"; FAIL=$((FAIL+1)); fi }
dallow() { local name="$1" out rc; shift
  out=$(dpay "$@" | env -u CLAUDE_SUBAGENT -u CLAUDE_CODE_SUBAGENT_MODEL $MAINENV ../spawn-depth-guard.sh); rc=$?
  if [ -z "$out" ] && [ "$rc" -eq 0 ]
  then echo "PASS spawn-depth-guard: $name"; PASS=$((PASS+1))
  else echo "FAIL spawn-depth-guard: $name"; FAIL=$((FAIL+1)); fi }
dallow "main spawn naming its tier passes"            Agent sonnet general-purpose ""
ddeny  "main spawn with no model fires (tier rule)"   Agent ""     general-purpose ""
dallow "typed agent with no model passes"             Agent ""     Explore         ""
ddeny  "spawn with no subagent_type and no model fires" Agent ""   ""              ""
ddeny  "claude spawn with no model fires"             Agent ""     claude          ""
# A default tier in settings env is the tier an untyped spawn runs on.
DDEF=$(dpay Agent "" general-purpose "" | env -u CLAUDE_SUBAGENT $MAINENV CLAUDE_CODE_SUBAGENT_MODEL=sonnet ../spawn-depth-guard.sh); RC_DDEF=$?
[ -z "$DDEF" ] && [ "$RC_DDEF" -eq 0 ] \
  && echo "PASS spawn-depth-guard: main spawn with no model passes when a default tier is set" && PASS=$((PASS+1)) \
  || { echo "FAIL spawn-depth-guard: main spawn with no model passes when a default tier is set"; FAIL=$((FAIL+1)); }
# The measured runaway: a sub-agent spawning its own sub-agents.
ddeny  "sub-agent spawning a sub-agent fires"         Agent sonnet general-purpose a78dccb188880142b
# agent_type on the main driver must not read as a sub-agent (the regression spawn-git-guard hit).
dallow "background driver (agent_type, no agent_id) passes" Agent haiku general-purpose ""
# Escape hatch for a genuinely recursive orchestration.
DRECUR=$(dpay Agent sonnet general-purpose a78dccb188880142b | env $MAINENV CC_ALLOW_RECURSION=1 ../spawn-depth-guard.sh); RC_DRECUR=$?
[ -z "$DRECUR" ] && [ "$RC_DRECUR" -eq 0 ] \
  && echo "PASS spawn-depth-guard: CC_ALLOW_RECURSION=1 permits a second level" && PASS=$((PASS+1)) \
  || { echo "FAIL spawn-depth-guard: CC_ALLOW_RECURSION=1 permits a second level"; FAIL=$((FAIL+1)); }
# No identity field AND no recognized harness signature must fail closed, loudly.
DNOID=$(dpay Agent sonnet general-purpose "" | env -u AI_AGENT -u CLAUDE_SUBAGENT ../spawn-depth-guard.sh)
[ -n "$DNOID" ] && printf '%s' "$DNOID" | grep -q 'cannot determine agent identity' \
  && echo "PASS spawn-depth-guard: unrecognized harness fails closed" && PASS=$((PASS+1)) \
  || { echo "FAIL spawn-depth-guard: unrecognized harness fails closed"; FAIL=$((FAIL+1)); }
# Every other tool passes through untouched, from any identity.
DOTHER=$(dpay Bash "" "" a78dccb188880142b | env -u CLAUDE_SUBAGENT $MAINENV ../spawn-depth-guard.sh); RC_DOTHER=$?
[ -z "$DOTHER" ] && [ "$RC_DOTHER" -eq 0 ] \
  && echo "PASS spawn-depth-guard: non-Agent tool passes through" && PASS=$((PASS+1)) \
  || { echo "FAIL spawn-depth-guard: non-Agent tool passes through"; FAIL=$((FAIL+1)); }

# --- clone-worktree-guard ---
# PreToolUse(Bash) deny: `git worktree add` on a clone whose build loads sbt-git, which cannot load
# from a linked worktree (measured 2026-10-12 on three sbt repos). The scope ruling is the
# plugin, not sbt: an sbt clone without it must pass. Every deny asserts the reason, not only the
# decision, so the hook's own failure cannot pass a deny case.
CW="$W/cwg"; mkdir -p "$CW"
cwrepo() { git init -q -b main "$1"; mkdir -p "$1/project"
  git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base; }
cwrepo "$CW/sg";  echo 'addSbtPlugin("com.github.sbt" % "sbt-git" % "2.0.1")' > "$CW/sg/project/plugins.sbt"
cwrepo "$CW/sg2"; echo 'addSbtPlugin("org.scalameta" % "sbt-scalafmt" % "2.5.2")' > "$CW/sg2/project/plugins.sbt"
echo '  addSbtPlugin("com.typesafe.sbt" % "sbt-git" % "1.0.0")' > "$CW/sg2/project/git.sbt"
cwrepo "$CW/pl";  echo 'addSbtPlugin("org.scalameta" % "sbt-scalafmt" % "2.5.2")' > "$CW/pl/project/plugins.sbt"
cwrepo "$CW/cm";  echo '// addSbtPlugin("com.github.sbt" % "sbt-git" % "2.0.1")' > "$CW/cm/project/plugins.sbt"
cwrepo "$CW/ns";  rmdir "$CW/ns/project"
# A directory literally named $X: the guard must refuse to expand a `$`, not find no directory.
cwrepo "$CW/\$X"; cp "$CW/sg/project/plugins.sbt" "$CW/\$X/project/"
git -C "$CW/sg" add -f project/plugins.sbt
git -C "$CW/sg" -c user.email=t@t -c user.name=t commit -q -m plugin
git -C "$CW/sg" worktree add -q "$CW/sg@wt" -b wt >/dev/null 2>&1
git -C "$CW/sg" remote add origin git@example.invalid:o/sg.git
mkdir -p "$CW/sg2/.claude/hooks"; echo x > "$CW/sg2/.claude/hooks/verify-gate-hook.sh"
echo '.claude/hooks/verify-gate-hook.sh' >> "$CW/sg2/.git/info/exclude"
mkdir -p "$CW/sg/.claude"; echo '{}' > "$CW/sg/.claude/settings.json"; git -C "$CW/sg" add -f .claude
git -C "$CW/sg" -c user.email=t@t -c user.name=t commit -q -m gate
cwrepo "$CW/sg3"; cp "$CW/sg/project/plugins.sbt" "$CW/sg3/project/"
# sg4: install-verify-gate.sh's shape for a repo that commits .claude/settings.json, plus a Claude
# Code worktree under .claude/worktrees/ that must never be copied.
cwrepo "$CW/sg4"; cp "$CW/sg/project/plugins.sbt" "$CW/sg4/project/"
mkdir -p "$CW/sg4/.claude/hooks" "$CW/sg4/.claude/worktrees/w"; echo '{}' > "$CW/sg4/.claude/settings.json"
git -C "$CW/sg4" add -f .claude/settings.json
git -C "$CW/sg4" -c user.email=t@t -c user.name=t commit -q -m gate
echo x > "$CW/sg4/.claude/hooks/verify-gate-hook.sh"; echo 'gitdir: /elsewhere' > "$CW/sg4/.claude/worktrees/w/.git"; echo f > "$CW/sg4/.claude/worktrees/w/f"
echo '{}' > "$CW/sg4/.claude/settings.local.json"
printf '%s\n' .claude/hooks/verify-gate-hook.sh .claude/settings.local.json .claude/worktrees/ >> "$CW/sg4/.git/info/exclude"
# The "tracked" shapes hold only if the adds above landed; a tester's global ignore must not undo them.
t "clone-worktree-guard: fixture .claude/settings.json is tracked in sg and sg4" \
  sh -c 'git -C "$1/sg" ls-files --error-unmatch .claude/settings.json && git -C "$1/sg4" ls-files --error-unmatch .claude/settings.json' _ "$CW"
cwp() { jq -n --arg c "$1" --arg d "$2" '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}'; }
cw() {  # want(deny|pass) name cmd cwd
  local o rc; o=$(cwp "$3" "$4" | env -u XDG_CONFIG_HOME HOME="$CW" ../clone-worktree-guard.sh 2>"$CW/err"); rc=$?
  if [ "$1" = pass ]; then   # silent, exit 0 and no stderr: a crashed hook also prints nothing
    [ -z "$o" ] && [ "$rc" -eq 0 ] && [ ! -s "$CW/err" ] && { echo "PASS clone-worktree-guard: $2"; PASS=$((PASS+1)); } \
      || { echo "FAIL clone-worktree-guard: $2"; FAIL=$((FAIL+1)); }
  else
    printf '%s' "$o" | jq -e '.hookSpecificOutput.permissionDecision=="deny"
      and (.hookSpecificOutput.permissionDecisionReason | test("loads sbt-git") and test("git clone "))' >/dev/null 2>&1 \
      && { echo "PASS clone-worktree-guard: $2"; PASS=$((PASS+1)); } \
      || { echo "FAIL clone-worktree-guard: $2"; FAIL=$((FAIL+1)); }
  fi; }
cw deny "-C absolute"                        "git -C $CW/sg worktree add ../sg@b b"                   "$CW"
cw deny "-C relative to .cwd"                "git -C sg worktree add ../sg@b b"                       "$CW"
cw deny "leading cd"                         "cd $CW/sg && git worktree add ../sg@b b"                "$CW"
cw deny "leading cd, quoted path"            "cd \"$CW/sg\" && git worktree add ../sg@b b"            "$CW"
cw deny "session .cwd alone"                 "git worktree add ../sg@b b"                             "$CW/sg"
cw deny "cumulative -C, applied in turn"     "git -C $CW -C sg worktree add x b"                      /
cw deny "-c and --no-pager before the verb"  "git -c core.quotePath=false -C $CW/sg --no-pager worktree add x b" "$CW"
cw deny "--detach form"                      "git -C $CW/sg worktree add --detach x origin/main"      "$CW"
cw deny "-b form"                            "git -C $CW/sg worktree add -b nb x origin/main"         "$CW"
cw deny "plugin in another project/*.sbt"    "git -C $CW/sg2 worktree add x b"                        "$CW"
cw deny "a linked worktree as target"        "git -C $CW/sg@wt worktree add x b"                      "$CW"
cw deny "a subdirectory of the clone"        "git -C $CW/sg/project worktree add x b"                 "$CW"
cw deny "later command of a chain"           "git -C $CW/pl status && git -C $CW/sg worktree add x b" "$CW"
cw deny "~ expands to HOME"                  "git -C ~/sg worktree add x b"                           /
cw deny "a quoted mention counts (accepted)" "echo \"git -C $CW/sg worktree add x\""                  "$CW"
cw pass "sbt without sbt-git (scope ruling)" "git -C $CW/pl worktree add x b"                         "$CW"
cw pass "no sbt build"                       "git -C $CW/ns worktree add x b"                         "$CW"
cw pass "commented-out plugin line"          "git -C $CW/cm worktree add x b"                         "$CW"
cw pass "worktree list"                      "git -C $CW/sg worktree list"                            "$CW"
cw pass "worktree remove"                    "git -C $CW/sg worktree remove x"                        "$CW"
cw pass "worktree prune"                     "git -C $CW/sg worktree prune"                           "$CW"
cw pass "another verb on the clone"          "git -C $CW/sg status"                                   "$CW"
cw pass "absolute -C overrides an sbt-git .cwd" "git -C $CW/pl worktree add x b"                      "$CW/sg"
cw pass "unexpandable \$VAR target"          'git -C $X worktree add x b'                             "$CW"
cw pass "worktrees is not the verb"          "git -C $CW/sg worktrees add x b"                        "$CW"
cw pass "adder is not add"                   "git -C $CW/sg worktree adder x b"                       "$CW"
cw pass "not a git tree"                     "git -C $CW worktree add x b"                            /
# A cd replaces .cwd as the base for every add after it, and only for those.
cw pass "a cd away from an sbt-git .cwd"     "cd $CW/pl && git worktree add x b"                      "$CW/sg"
cw pass "a relative cd away from it"         "cd ../pl && git worktree add x b"                       "$CW/sg"
cw deny "a cd after the add leaves its base" "git worktree add ../sg@b b && cd $CW/pl"                "$CW/sg"
cw deny "the last preceding cd wins"         "cd $CW/pl && cd $CW/sg && git worktree add x b"         "$CW"
# An unexpandable cd leaves no base, so only an absolute -C still resolves.
cw pass "an unexpandable cd leaves no base"  'cd $X && git worktree add x b'                         "$CW/sg"
cw deny "an absolute -C after an unexpandable cd" "cd \$X && git -C $CW/sg worktree add x b"          /
# The recipe names the main clone (not the linked worktree, and by physical path) and its origin URL.
CWR=$(cwp "git -C $CW/sg@wt worktree add x b" "$CW" | env -u XDG_CONFIG_HOME HOME="$CW" ../clone-worktree-guard.sh \
  | jq -r '.hookSpecificOutput.permissionDecisionReason')
t "clone-worktree-guard: recipe names the main clone and origin" \
  sh -c 'printf "%s" "$1" | grep -qF "git clone $2 <location>" && printf "%s" "$1" | grep -qF "by default $2@<slug>" && printf "%s" "$1" | grep -qF "set-url origin git@example.invalid:o/sg.git"' _ "$CWR" "$(cd "$CW/sg" && pwd -P)"
# The gate copy names exactly the .claude/ files git ignores, with the info/exclude lines that keep
# them ignored (git clone carries neither); tracked files arrive with the clone, none needs none.
cwr() { cwp "git -C $1 worktree add x b" "$CW" | env -u XDG_CONFIG_HOME HOME="$CW" ../clone-worktree-guard.sh | jq -r '.hookSpecificOutput.permissionDecisionReason'; }
CWS2=$(cd "$CW/sg2" && pwd -P)
t "clone-worktree-guard: untracked .claude/ gets the gate copy and its excludes" \
  sh -c 'printf "%s" "$1" | grep -qF "(cd $2 && tar cf - .claude/hooks/verify-gate-hook.sh) | tar xf - -C <location> && mkdir -p <location>/.git/info && cat $2/.git/info/exclude >> <location>/.git/info/exclude"' _ "$(cwr "$CW/sg2")" "$CWS2"
CWR4=$(cwr "$CW/sg4")
t  "clone-worktree-guard: partly tracked .claude/ copies its ignored files" sh -c 'printf "%s" "$1" | grep -qF "tar cf - .claude/hooks/verify-gate-hook.sh .claude/settings.local.json)"' _ "$CWR4"
tf "clone-worktree-guard: .claude/worktrees/ is never copied" sh -c 'printf "%s" "$1" | grep -qF ".claude/worktrees"' _ "$CWR4"
tf "clone-worktree-guard: tracked .claude/ gets no gate copy" sh -c 'printf "%s" "$1" | grep -qF "tar cf"' _ "$(cwr "$CW/sg")"
tf "clone-worktree-guard: no .claude/ gets no gate copy"      sh -c 'printf "%s" "$1" | grep -qF "tar cf"' _ "$(cwr "$CW/sg3")"
t "clone-worktree-guard: a no-copy reason still denies" sh -c 'printf "%s" "$1" | grep -qF "git clone "' _ "$(cwr "$CW/sg3")"
# Wired: rig's hooks.json lists the script under PreToolUse(Bash) and it ships executable.
cw_ok=1
jq -e --arg c 'bash "${CLAUDE_PLUGIN_ROOT}/tools/clone-worktree-guard.sh"' \
  '[.hooks.PreToolUse[] | select(.matcher=="Bash") | .hooks[].command] | map(select(. == $c)) | length == 1' ../../hooks/hooks.json >/dev/null 2>&1 || cw_ok=0
[ "$(git -C .. ls-files -s -- clone-worktree-guard.sh | cut -d' ' -f1)" = 100755 ] || cw_ok=0
t "clone-worktree-guard: wired in rig hooks.json and tracked 100755" test "$cw_ok" = 1

# --- render-secret-guard: a kustomize rendering of apps/ or infrastructure/ never reaches a file or the session with its Secrets ---
# The trap: a before/after render of a gitops apps/ tree kept in scratch files leaves every
# base64 Secret on disk (recurred 2026-10-25 despite a written gotcha); printed to the session,
# Claude Code keeps it on disk too, in the transcript or a tool-results file. Each case runs the entry
# exactly as the hook does; rsg_fb runs it with python3 off PATH, so the raw-text fallback decides.
rsg() { jq -n --arg c "$1" --arg w "${2:-/tmp}" '{tool_input:{command:$c},cwd:$w}' | sh ../render-secret-guard.sh; }
rsgd() { local name="$1" out; out=$(rsg "$2" "${3:-}")
  if printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1
  then echo "PASS render-secret-guard: denies $name"; PASS=$((PASS+1))
  else echo "FAIL render-secret-guard: denies $name"; FAIL=$((FAIL+1)); fi }
rsga() { local name="$1" out rc; out=$(rsg "$2" "${3:-}"); rc=$?
  if [ -z "$out" ] && [ "$rc" -eq 0 ]
  then echo "PASS render-secret-guard: allows $name"; PASS=$((PASS+1))
  else echo "FAIL render-secret-guard: allows $name"; FAIL=$((FAIL+1)); fi }
t "render-secret-guard: jq and python3 present (without them every case is vacuous)" sh -c 'command -v jq && command -v python3'
RSF='drop_secrets() { awk '"'"'BEGIN { RS = "\n---\n"; ORS = "\n---\n" } !/(^|\n)kind: Secret(\n|$)/'"'"'; }'
rsgd "a render redirected to a file"            'kubectl kustomize apps/ > before.yaml'
rsgd "a render of one app appended to a file"   'kubectl kustomize apps/poi-import >> x'
rsgd "a render of <clone>/apps, the recurrence" 'kubectl kustomize /scratch/base/apps > /scratch/before.yaml && kubectl kustomize repos/gitops/apps > /scratch/after.yaml'
rsgd "&>, >| and 1> redirections"               'kubectl kustomize apps &> f; kubectl kustomize apps >| g; kubectl kustomize apps 1> h'
rsgd "kustomize build"                          'kustomize build apps > f'
rsgd "kubectl flags before kustomize"           'kubectl --context x kustomize apps > f'
rsgd "a tee file"                               'kubectl kustomize repos/gitops/apps | tee out.yaml | head'
rsgd "-o / --output"                            'kubectl kustomize apps -o out.yaml'
rsgd "--output="                                'kubectl kustomize apps --output=out.yaml'
rsgd "a pass-through stage before the file"     'kubectl kustomize apps 2>/dev/null | sort > x'
rsgd "a program that is not the filter"         'kubectl kustomize apps | python3 -c "import sys; print(1)" > n.txt'
rsgd "a diff of two process substitutions to a file" 'diff <(kubectl kustomize a/apps) <(kubectl kustomize b/apps) > d.txt'
rsgd "a group redirected"                       '{ kubectl kustomize a/apps; kubectl kustomize b/apps; } > both'
rsgd "a loop redirected"                        'for d in a b; do kubectl kustomize $d/apps; done > all.yaml'
rsgd "a command substitution written out"       'echo "$(kubectl kustomize apps)" > f'
rsgd "sh -c"                                    "sh -c 'kubectl kustomize apps > f'"
rsgd "a shell heredoc body"                     $'bash <<EOF\nkubectl kustomize apps > f\nEOF'
rsgd "a render of . after cd into apps"         'cd repos/gitops/apps && kubectl kustomize . > f'
rsgd "a render with no path, cwd in apps"       'kubectl kustomize > f' /x/gitops/apps
rsgd "a drop_secrets defined as something else" 'drop_secrets() { cat; }; kubectl kustomize apps | drop_secrets > f'
rsgd "the filter only after the file"           "$RSF"'; kubectl kustomize apps > raw.yaml; drop_secrets < raw.yaml > f'
rsgd "a case, on the raw-text fallback"         'case x in a) kubectl kustomize apps > f;; esac'
rsgd "a render of infrastructure/"              'kubectl kustomize infrastructure/ > infra.yaml'
rsgd "a render of one infrastructure component" 'kubectl kustomize repos/gitops/infrastructure/tailscale-operator | tee t.yaml'
rsgd "a render of . after cd into infrastructure" 'cd repos/gitops/infrastructure && kubectl kustomize . > f'
rsga "the documented route"                     "$RSF"'; kubectl kustomize b/apps | drop_secrets > before.yaml; kubectl kustomize c/apps | drop_secrets > after.yaml; diff before.yaml after.yaml; rm before.yaml after.yaml'
rsga "the documented awk inline"                "kubectl kustomize apps | awk 'BEGIN { RS = \"\\n---\\n\"; ORS = \"\\n---\\n\" } !/(^|\\n)kind: Secret(\\n|\$)/' > f"
rsga "the filter, then more stages, then a file" "$RSF"'; kubectl kustomize apps | drop_secrets | sort > f'
rsga "an undefined drop_secrets (command not found writes nothing)" 'kubectl kustomize apps | drop_secrets > f'
rsgd "a bare render, to the session"           'kubectl kustomize apps/'
rsgd "a render of infrastructure/ to the session" 'kubectl kustomize infrastructure/'
rsgd "the old gate command, to the session"     'cd repos/gitops && kubectl kustomize infrastructure/ && kubectl kustomize apps/'
rsgd "an unfiltered diff of process substitutions" 'diff <(kubectl kustomize a/apps) <(kubectl kustomize b/apps)'
rsgd "a render piped into python"               'kubectl kustomize apps | python3 -c "import sys,yaml"'
rsgd "a render piped into head"                 'kubectl kustomize apps | head'
rsgd "a grep that prints lines"                 'kubectl kustomize apps | grep -v image'
rsgd "grep --color is not a counter"            'kubectl kustomize apps | grep --color image'
rsgd "a command substitution echoed"            'echo "$(kubectl kustomize apps)"'
rsgd "a render in the background"               'kubectl kustomize apps &'
rsgd "stdout to the session stderr"             'kubectl kustomize apps >&2'
rsgd "tee to /dev/stderr"                       'kubectl kustomize apps | tee /dev/stderr | wc -l'
rsgd "a >( ) that prints the render"            'kubectl kustomize apps > >(cat)'
rsgd "a function that prints a render"          'r() { kubectl kustomize "$1"/apps; }; r a'
rsga "a render to /dev/null"                    'kubectl kustomize apps > /dev/null'
rsga "the build check, both trees discarded"    'kubectl kustomize infrastructure/ >/dev/null && kubectl kustomize apps/ >/dev/null'
rsga "stderr to a file, stdout counted"         'kubectl kustomize apps 2> err.log | wc -l'
rsga "a Secret count with grep -c"              "kubectl kustomize apps | grep -c '^kind: Secret\$'"
rsga "a quiet grep"                             'kubectl kustomize apps | grep -qE "^kind: Ingress"'
rsga "grep -c reading a process substitution"   'grep -cE "^kind: " <(kubectl kustomize apps)'
rsga "a checksum"                               'kubectl kustomize apps | sha256sum'
rsga "a filtered diff to the session"           "$RSF"'; diff <(kubectl kustomize a/apps | drop_secrets) <(kubectl kustomize b/apps | drop_secrets)'
rsga "a filtered render, then grep, to the session" "$RSF"'; kubectl kustomize apps | drop_secrets | grep image:'
rsga "a render held in a variable"              'X=$(kubectl kustomize apps); echo ok'
rsga "a render of a path without an apps segment" 'kubectl kustomize clusters/prod > f'
rsga "infrastructure/ through the filter"       "$RSF"'; kubectl kustomize infrastructure/ | drop_secrets > infra.yaml'
rsga "a path that only contains infrastructure" 'kubectl kustomize old-infrastructure > f'
rsga "a path that only contains apps"           'kubectl kustomize myapps > f'
rsga "kustomize mentioned in quoted prose"      'git commit -m "never run kubectl kustomize apps > f"'
rsga "kustomize mentioned in a heredoc body"    $'cat > notes.md <<\'EOF\'\ndon\'t run kubectl kustomize apps > f\nEOF'
rsga "a command without kustomize"              'grep -r apps . > hits.txt'
# The raw-text fallback, python3 off PATH: same decision on the plain forms.
mkdir -p "$W/rsg-nopy"; for b in sh cat dirname grep; do ln -sf "$(command -v $b)" "$W/rsg-nopy/"; done
rsg_fb() { jq -n --arg c "$1" '{tool_input:{command:$c}}' > "$W/rsg.json"
  PATH="$W/rsg-nopy" sh ../render-secret-guard.sh < "$W/rsg.json"; }
RSJQ=$(command -v jq)
rsfb() { local name="$1" want="$2" out; out=$(rsg_fb "$3")
  if { [ "$want" = deny ] && printf '%s' "$out" | "$RSJQ" -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; } \
     || { [ "$want" = allow ] && [ -z "$out" ]; }
  then echo "PASS render-secret-guard fallback: $name"; PASS=$((PASS+1))
  else echo "FAIL render-secret-guard fallback: $name"; FAIL=$((FAIL+1)); fi }
rsfb "no python3: a render to a file denies"     deny  'kubectl kustomize apps > f'
rsfb "no python3: tee denies"                    deny  'kubectl kustomize apps | tee f'
rsfb "no python3: infrastructure/ to a file denies" deny 'kubectl kustomize infrastructure/ > f'
rsfb "no python3: the documented route passes"   allow "$RSF"'; kubectl kustomize apps | drop_secrets > f'
rsfb "no python3: a bare render denies"         deny  'kubectl kustomize apps'
rsfb "no python3: an unfiltered diff denies"     deny  'diff <(kubectl kustomize a/apps) <(kubectl kustomize b/apps)'
rsfb "no python3: stderr to /dev/null is no discard" deny 'kubectl kustomize apps 2>/dev/null | head'
rsfb "no python3: the build check passes"        allow 'kubectl kustomize infrastructure/ >/dev/null && kubectl kustomize apps/ >/dev/null'
rsfb "no python3: a line count passes"           allow 'kubectl kustomize apps | wc -l'
rsfb "no python3: a counting grep passes"        allow 'kubectl kustomize apps | grep -cE "^kind: Ingress"'
# Wired: rig's hooks.json lists the entry under PreToolUse(Bash) and both files ship executable.
rsg_ok=1
jq -e --arg c 'sh "${CLAUDE_PLUGIN_ROOT}/tools/render-secret-guard.sh"' \
  '[.hooks.PreToolUse[] | select(.matcher=="Bash") | .hooks[].command] | map(select(. == $c)) | length == 1' ../../hooks/hooks.json >/dev/null 2>&1 || rsg_ok=0
for f in render-secret-guard.sh render-secret-guard.py; do
  [ "$(git -C .. ls-files -s -- "$f" | cut -d' ' -f1)" = 100755 ] || rsg_ok=0
done
t "render-secret-guard: wired in rig hooks.json, entry and parser tracked 100755" test "$rsg_ok" = 1

# --- clone-push-gate ---
# User-global PreToolUse(Bash) gate: a push into a hub clone from a session not rooted in that clone
# runs the clone's mani.yaml BUILD_CMD / TEST_CMD. The fixture's commands record where they ran and
# exit with the code in build.rc / test.rc, so each case proves the command ran — or did not.
CP="$(cd .. && pwd -P)/clone-push-gate.sh"
CPH="$(cd "$W" && pwd -P)/cphub"
mkdir -p "$CPH/repos"
printf '# h\n\n## Hub Settings\n\n- **Hub name:** cphub\n- **Hub structure version:** 13.0\n' > "$CPH/AGENTS.md"
cat > "$CPH/mani.yaml" << 'YML'
projects:
  c:
    path: repos/c
    url: git@github.com:o/c.git
    env:
      BUILD_CMD: "sh ../../build.sh"   # comment
      TEST_CMD: 'sh ../../test.sh'
  e:
    path: repos/e
    env:
      BUILD_CMD: ''
      TEST_CMD: ""
  b:
    path: repos/b
    env:
      TEST_CMD: |
        run tests
  n:
    path: repos/n
    env:
      BUILD_CMD: node build
      TEST_CMD: ''
  d:
    path: repos/d
# a column-0 comment inside a project
    env:
      TEST_CMD: 'sh ../../test.sh'
# a column-0 comment between projects
  a:
    path: repos/a
    env:
      TEST_CMD: 'sh ../../test.sh'
YML
git init -q "$CPH"
for r in c e u b d n a; do
  git init -q -b main "$CPH/repos/$r"; git -C "$CPH/repos/$r" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
done
git -C "$CPH/repos/c" worktree add -q "$CPH/repos/c@w" -b w >/dev/null 2>&1
git init -q "$W/cpout"
printf 'echo "build $PWD" >> "%s/ran"; exit "$(cat "%s/build.rc")"\n' "$CPH" "$CPH" > "$CPH/build.sh"
printf 'echo "test $PWD $TEST_CMD" >> "%s/ran"; echo "${LC_CTYPE-unset} ${PYTHONCOERCECLOCALE-unset}" > "%s/lc"; echo test-output-line; exit "$(cat "%s/test.rc")"\n' \
  "$CPH" "$CPH" "$CPH" > "$CPH/test.sh"
mkdir -p "$W/cpbin"; for b in sh cat sed grep dirname; do ln -sf "$(command -v $b)" "$W/cpbin/$b"; done
# cpg CMD CWD PROJECT_DIR [BUILD_RC [TEST_RC [PATH]]]
cpg() { echo "${4:-0}" > "$CPH/build.rc"; echo "${5:-0}" > "$CPH/test.rc"; rm -f "$CPH/ran" "$CPH/lc"
  jq -n --arg c "$1" --arg d "$2" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}' \
    | env CLAUDE_PROJECT_DIR="$3" PATH="${6:-$PATH}" sh "$CP" > "$CPH/out" 2>"$CPH/err"; echo $? > "$CPH/rc"; }
cpdeny() { [ "$(cat "$CPH/rc")" = 0 ] && [ ! -s "$CPH/err" ] \
  && jq -e --arg t "$1" '.hookSpecificOutput.permissionDecision == "deny"
       and (.hookSpecificOutput.permissionDecisionReason | contains($t))' "$CPH/out" >/dev/null; }
cpsilent() { [ "$(cat "$CPH/rc")" = 0 ] && [ ! -s "$CPH/out" ] && [ ! -s "$CPH/err" ]; }
cpran() { grep -qxF -- "$1" "$CPH/ran" 2>/dev/null; }
C="$CPH/repos/c"
cpg "git -C repos/c push origin main" "$CPH" "$CPH" 0 1
t  "clone-push-gate: red TEST_CMD from a hub-rooted session denies"   cpdeny "Test failed in $C (\`sh ../../test.sh\`, exit 1)"
t  "clone-push-gate: the deny carries the command's output"           cpdeny "test-output-line"
t  "clone-push-gate: TEST_CMD ran in the clone with the gate's env"   cpran "test $C sh ../../test.sh"
cpg "git -C repos/c push origin main" "$CPH" "$CPH"
t  "clone-push-gate: green BUILD and TEST pass silently"              cpsilent
t  "clone-push-gate: green run ran BUILD"                             cpran "build $C"
cpg "git -C repos/c push" "$CPH" "$CPH" 1 0
t  "clone-push-gate: red BUILD_CMD denies"                            cpdeny "Build failed in $C"
tf "clone-push-gate: red BUILD_CMD stops before TEST"                 cpran "test $C sh ../../test.sh"
cpg "git -C repos/c push" "$CPH" "$C" 0 1
t  "clone-push-gate: the session's own clone is skipped"              cpsilent
tf "clone-push-gate: the session's own clone runs nothing"            test -e "$CPH/ran"
cpg "cd repos/c@w && git push" "$CPH" "$C" 0 1
t  "clone-push-gate: a worktree of the session's own clone is skipped" cpsilent
cpg "cd repos/c@w && git push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd into a hub worktree is gated there"         cpdeny "Test failed in $C@w"
cpg "sh -c 'git -C repos/c push'" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a push handed to sh -c is gated"                 cpdeny "Test failed in $C"
cpg "bash -lc \"cd repos/c && git push\"" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd inside a -c argument is followed"           cpdeny "Test failed in $C"
# Raw-text detection, no shell lexer: a mention of a push into a clone is gated (accepted).
for cpm in 'echo "git -C repos/c push"' "$(printf 'cat <<EOF\ngit -C repos/c push\nEOF')"; do
  cpg "$cpm" "$CPH" "$CPH" 0 1
  t  "clone-push-gate: a mention is gated (accepted): $(printf '%s' "$cpm" | head -n1)" cpdeny "Test failed in $C"
done
for cpm in "git -C repos/c commit -m 'then git push'" "git -C repos/c status"; do
  cpg "$cpm" "$CPH" "$CPH" 0 1
  t  "clone-push-gate: no push into a clone is silent: $cpm" cpsilent
done
cpg "git -C $W/cpout push" "$W" "$W" 0 1
t  "clone-push-gate: a repo outside any hub is silent"                cpsilent
cpg "git -C repos/e push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: empty BUILD_CMD and TEST_CMD pass"               cpsilent
cpg "git -C repos/u push" "$CPH" "$CPH"
t  "clone-push-gate: a clone with no mani.yaml project denies"        cpdeny "no mani.yaml project names it"
cpg "git -C repos/b push" "$CPH" "$CPH"
t  "clone-push-gate: an unreadable mani.yaml value denies"            cpdeny "is a block scalar"
cpg 'git -C "$X" push' "$CPH" "$CPH"
t  "clone-push-gate: an unresolvable target near a hub denies"        cpdeny "cannot resolve the push target"
cpg "git -C repos/c push; git -C repos/c@w push" "$CPH" "$CPH"
t  "clone-push-gate: two targets in one command each run (clone)"     cpran "test $C sh ../../test.sh"
t  "clone-push-gate: two targets in one command each run (worktree)"  cpran "test $C@w sh ../../test.sh"
cpg "git -C repos/c push" "$CPH" "$CPH" 0 1 "$W/cpbin"
t  "clone-push-gate: python3 absent near a hub denies"                cpdeny "python3 is not on PATH"
cpg "git push" "$W/cpout" "$W/cpout" 0 1 "$W/cpbin"
t  "clone-push-gate: python3 absent away from a hub is silent"        cpsilent
cpg "cd $C@w && git rev-parse --show-toplevel && git push -u origin w" "$C" "$CPH" 0 1
t  "clone-push-gate: a settled cd into a hub worktree is gated there"   cpdeny "Test failed in $C@w"
tf "clone-push-gate: a settled cd leaves the stale cwd's main worktree ungated" cpran "test $C sh ../../test.sh"
cpg "cd $CPH && git push" "$C" "$CPH" 0 1
t  "clone-push-gate: a settled cd out of a clone cwd is not gated there" cpsilent
cpg "cd $C@w || exit 1; git push" "$C" "$CPH" 0 1
t  "clone-push-gate: a cd guarded by || exit is gated at its target"   cpdeny "Test failed in $C@w"
tf "clone-push-gate: a cd guarded by || exit leaves the cwd ungated"    cpran "test $C sh ../../test.sh"
cpg "$(printf 'cd %s\nif git diff --quiet; then echo clean; fi\ngit push' "$C@w")" "$C" "$CPH" 0 1
t  "clone-push-gate: a shell keyword after the last cd is gated at the target" cpdeny "Test failed in $C@w"
tf "clone-push-gate: a shell keyword after the last cd leaves the cwd ungated" cpran "test $C sh ../../test.sh"
cpg "cd $CPH && cd repos/c@w && git push" "$C" "$CPH" 0 1
t  "clone-push-gate: two cds joined by && are gated at the last"       cpdeny "Test failed in $C@w"
tf "clone-push-gate: two cds joined by && leave the cwd ungated"       cpran "test $C sh ../../test.sh"
cpg "cd $C@w && git commit -q -m \"a quoted; message && here\" && git push" "$C" "$CPH" 0 1
t  "clone-push-gate: a quoted argument after the cd is gated at the target" cpdeny "Test failed in $C@w"
tf "clone-push-gate: a quoted argument after the cd leaves the cwd ungated" cpran "test $C sh ../../test.sh"
cpg "cd $CPH && git add -A && git commit -q -m \"msg with spaces\" && git push -q" "$C" "$CPH" 0 1
t  "clone-push-gate: a settled cd out of a clone with a quoted argument is not gated there" cpsilent
cpg "$(printf 'cd %s && git commit -m "a\nmultiline message" && git push' "$C@w")" "$C" "$CPH" 0 1
t  "clone-push-gate: a quoted newline after the cd is gated at the target" cpdeny "Test failed in $C@w"
tf "clone-push-gate: a quoted newline after the cd leaves the cwd ungated" cpran "test $C sh ../../test.sh"
cpg "cd $C@w && git commit --format=\"%h\" -m 'x'\"y\" && git push" "$C" "$CPH" 0 1
t  "clone-push-gate: mixed quoted-plain words after the cd are gated at the target" cpdeny "Test failed in $C@w"
mkdir -p "$W/cpsym/inner" "$W/cpsym/sub" "$W/cpnox" "$C@w/-" "$C@w/+1" "$C@w/=x" "$C@w/~-"; chmod 600 "$W/cpnox"; ln -s "$W/cpsym/inner" "$CPH/lnk"
# A chain that is not settled keeps the cwd beside the cd target (accepted over-detection).
for cpm in "(cd $C@w && git status); git push" "cd $C@w & git push" "cd $C@w | cat; git push" \
    "cd $C@w; cd -; git push" "cd $C@w; popd; git push" "cd $C@w || git push" \
    "cd $C@w; X=1 cd $C; git push" "cd $C@w; . ./x.sh; git push" "cd $C@w >/nonexistent/x; git push" \
    "cd $C@w extra; git push" "echo a\\; cd $C@w; git push" "$(printf 'echo hi \\\ncd %s; git push' "$C@w")" \
    "$(printf 'cd %s\r\ngit push' "$C@w")" "$(printf 'cd\302\240%s; git push' "$C@w")" \
    "cd $C@w; { git status; }; git push" "cd $C@w; echo \`date\`; git push" "cd $C@w; echo \$HOME; git push" \
    "git commit -m 'x; cd $C@w now' && git push" \
    "$(printf 'git status # ; cd %s\ngit push' "$C@w")" \
    "ls /nonexistent && cd $C@w; git push" "git diff --quiet || cd $C@w; git push" \
    "$(printf 'ls /nonexistent &&\ncd %s\ngit push' "$C@w")" \
    "$(printf 'ls /nonexistent && \\\n\ncd %s; git push' "$C@w")" "git fetch || cd $C@w && git push" \
    "ls /nonexistent && cd $C@w || true && git push" "$(printf 'cat <<EOF\ncd %s\nEOF\ngit push' "$C@w")" \
    "git commit -m \"x; cd $C@w now\" && git push" "cd $CPH/nope; cd ../repos/c@w; git push" \
    "$(printf 'if test -f nofile; then\n  cd %s\nfi\ngit push' "$C@w")" "cd $CPH/nope/../repos/c@w; git push" \
    "cd $CPH/lnk/../sub; git push" "cd $C@w; c'd' $C; git push" "cd $C@w; c\\d $C; git push" \
    "cd $C@w; chdir $C; git push" "cd $C@w; pushd $C; git push" "cd $C@w; source ./x.sh; git push" \
    "cd $C@w; X=1 . ./x.sh; git push" "cd $C@w; cd +1; git push" "cd $C@w; cd =x; git push" \
    "cd $C@w; cd ~-; git push" "cd $C@w; eval 'true'; git push" "cd $C@w; 'cd' $C; git push" \
    "cd $C@w; git commit -m \"unclosed quote; git push" "cd $C@w; \"cd\" $C; git push"; do
  cpg "$cpm" "$C" "$CPH" 0 1
  t  "clone-push-gate: an unsettled chain keeps the cwd: $(printf '%s' "$cpm" | head -n1)" cpdeny "Test failed in $C (\`"
done
if [ "$(id -u)" != 0 ]; then
  cpg "cd $W/cpnox; git push" "$C" "$CPH" 0 1
  t  "clone-push-gate: a cd into an unsearchable directory keeps the cwd" cpdeny "Test failed in $C (\`"
fi
cpg "cd $CPH/missing; git -C repos/c push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd to a missing directory falls back to the cwd" cpdeny "Test failed in $C"
cpg "$(printf 'git -C repos/c commit -m "doc the <<EOF form"\ngit -C repos/c push')" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a push after a quoted << is gated"                    cpdeny "Test failed in $C"
cpg "git -C repos/c push --help" "$CPH" "$CPH" 0 1
t  "clone-push-gate: push --help is not a push"                       cpsilent
cpg "git -C $W/cpout/repos/x push" "$W/cpout" "$W/cpout"
t  "clone-push-gate: a repos/ path away from a hub is not near one"   cpsilent
cpg "git push" "$CPH" "$CPH" 0 1 "$W/cpbin"
t  "clone-push-gate: python3 absent with a hub above the cwd denies"  cpdeny "python3 is not on PATH"
ln -s "$C" "$W/cplink"; ln -s "$W/cpout" "$CPH/repos/outlink"
cpg "git push" "$W/cplink" "$W/cpout" 0 1 "$W/cpbin"
t  "clone-push-gate: python3 absent in a symlink to a hub clone denies" cpdeny "python3 is not on PATH"
cpg "git push" "$CPH/repos/outlink" "$W/cpout" 0 1 "$W/cpbin"
t  "clone-push-gate: python3 absent in a hub symlink leading out denies" cpdeny "python3 is not on PATH"
# python3 coerces a C locale to C.UTF-8 and exports it; the clone's commands must not inherit that.
( unset LC_ALL LC_CTYPE LANG PYTHONCOERCECLOCALE; cpg "git -C repos/c push" "$CPH" "$CPH" 0 0 )
t  "clone-push-gate: TEST_CMD under a C locale gets no LC_CTYPE"     test "$(cat "$CPH/lc" 2>/dev/null)" = "unset unset"
( unset LC_ALL LC_CTYPE LANG; export PYTHONCOERCECLOCALE=warn; cpg "git -C repos/c push" "$CPH" "$CPH" 0 0 )
t  "clone-push-gate: TEST_CMD gets the caller's PYTHONCOERCECLOCALE"  test "$(cat "$CPH/lc" 2>/dev/null)" = "unset warn"
( unset LC_ALL LC_CTYPE LANG; export PYTHONCOERCECLOCALE=; cpg "git -C repos/c push" "$CPH" "$CPH" 0 0 )
t  "clone-push-gate: TEST_CMD gets a caller's empty PYTHONCOERCECLOCALE" test "$(cat "$CPH/lc" 2>/dev/null)" = "unset "

# Quoted prose before a cd.
cpg "echo 'if cd /tmp'; if true; then cd repos/c; git push; fi" "$CPH" "$CPH" 0 1
t  "clone-push-gate: an if in quoted prose hides no cd after then"   cpdeny "Test failed in $C"
cpg 'echo "done! cd later"; { cd repos/c; git push; }' "$CPH" "$CPH" 0 1
t  "clone-push-gate: a ! in quoted prose hides no cd after {"         cpdeny "Test failed in $C"
mkdir -p "$CPH/sub/repos/new"
cpg "git commit -m 'if cd sub fails' && git -C repos/new push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a dir named in quoted prose lifts no fail-closed deny" cpdeny "cannot resolve the push target"
CPB="$W/cpbroken"; mkdir -p "$CPB"; cp ../clone-push-gate.sh ../clone-push-gate.py "$CPB/"
printf 'import no_such_module_for_this_test\n' > "$CPB/leak-gate.py"
cpgb() { CPS="$CP"; CP="$CPB/clone-push-gate.sh"; cpg "$@"; CP="$CPS"; }
cpgb "git push" "$CPH" "$CPH"
t  "clone-push-gate: python3 exiting non-zero near a hub denies"      cpdeny "python3 exited non-zero"
cpgb "git push" "$W/cpout" "$W/cpout"
t  "clone-push-gate: python3 exiting non-zero away from a hub is silent" cpsilent
cpg 'git commit -m "see (cd ..)" && git push' "$C" "$CPH" 0 1
t  "clone-push-gate: a push after a cd in quoted text is gated in the cwd"  cpdeny "Test failed in $C"
cpg "$(printf 'git commit -F - <<EOF\ncd ..\nEOF\ngit push')" "$C" "$CPH" 0 1
t  "clone-push-gate: a push after a cd in a heredoc body is gated in the cwd" cpdeny "Test failed in $C"
cpg "(cd /tmp && ls) && git push" "$C" "$CPH" 0 1
t  "clone-push-gate: a push after a closed subshell's cd is gated in the cwd" cpdeny "Test failed in $C"
cpg "(cd repos/c && ls) && git -C repos/c push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: -C after a closed subshell's cd resolves from the cwd" cpdeny "Test failed in $C"
cpg "(cd repos/c && git push)" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd in the push's own subshell moves it"        cpdeny "Test failed in $C"
cpg "bash -o pipefail -c 'git -C repos/c push'" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a push inside bash -o pipefail -c is gated" cpdeny "Test failed in $C"
cpg "bash -ce 'git -C repos/c push'" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a push inside bash -ce is gated" cpdeny "Test failed in $C"
cpg "$(printf "cat >/dev/null <<'EOF'\nit's\nEOF\ncat >/dev/null <<'EOF'\ndon't\nEOF\ngit -C repos/c push\necho 'done'")" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a push after quoted heredoc bodies is gated" cpdeny "Test failed in $C"
cpg "git -C repos/c push -h" "$CPH" "$CPH" 0 1
t  "clone-push-gate: push -h is not a push"                           cpsilent
cpg "git -C repos/x push" "$W/cpout" "$W/cpout" 0 1 "$W/cpbin"
t  "clone-push-gate: python3 absent, repos/ in the command, no hub: silent" cpsilent
cpg "$(printf 'git -C repos/c commit -m "Usage:\n  cat <<EOF\nend" && git -C repos/c push')" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a push after a << in a multi-line double-quoted message is gated" cpdeny "Test failed in $C"
cpg "$(printf "git -C repos/c commit -m 'a\ncat <<X\nb' && git -C repos/c push")" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a push after a << in a multi-line single-quoted message is gated" cpdeny "Test failed in $C"
cpg "sh -c 'cd repos/c' ; git push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a finished child shell's cd counts (accepted)"   cpdeny "Test failed in $C"
cpg "eval 'cd repos/c'; git push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd inside eval moves the push"                 cpdeny "Test failed in $C"
cpg "$(printf "# don't skip hooks\ngit -C repos/c commit -F - <<EOF && git -C repos/c push\nit's done\nEOF")" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a comment apostrophe before a heredoc hides no push" cpdeny "Test failed in $C"
# The Node the clone's .nvmrc pins, with verify-gate(nvm)'s stub nvm and stub nodes.
N="$CPH/repos/n"; echo 22 > "$N/.nvmrc"
NVM_DIR="$NVMF" NODE_RAN="$CPH/ran" cpg "git -C repos/n push" "$CPH" "$CPH" 0 0 "$W/nodeinh:$PATH"
t  "clone-push-gate: the pinned Node runs the clone's commands"      cpran "node 22 $N"
t  "clone-push-gate: the pinned, installed Node passes silently"     cpsilent
NVM_DIR="$W/nonvm" NODE_RAN="$CPH/ran" cpg "git -C repos/n push" "$CPH" "$CPH" 0 0 "$W/nodeinh:$PATH"
t  "clone-push-gate: without nvm the inherited PATH runs"            cpran "node inherited $N"
echo 19 > "$N/.nvmrc"
NVM_DIR="$NVMF" NODE_RAN="$CPH/ran" cpg "git -C repos/n push" "$CPH" "$CPH" 0 0 "$W/nodeinh:$PATH"
t  "clone-push-gate: a pin nvm lacks denies with how to install"     cpdeny "pins Node 19, which nvm cannot resolve"
t  "clone-push-gate: the deny names the install command"             cpdeny "cd $N && nvm install"
tf "clone-push-gate: a pin nvm lacks runs no command"                test -e "$CPH/ran"
rm -f "$N/.nvmrc"
NVM_DIR="$NVMF" NODE_RAN="$CPH/ran" cpg "git -C repos/n push" "$CPH" "$CPH" 0 0 "$W/nodeinh:$PATH"
t  "clone-push-gate: without a .nvmrc the inherited PATH runs"       cpran "node inherited $N"
cpg "bash -c 'cd repos/c && git commit -m '\\''m'\\'' && git push'" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a push after an escaped quote in -c is gated"    cpdeny "Test failed in $C"
cpg 'out=$(cd repos/c && git push)' "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd in the push's own \$( ) moves it"           cpdeny "Test failed in $C"
cpg "git -C \"\$X\" push; git -C $C push" "$W/cpout" "$W/cpout" 0 1
t  "clone-push-gate: an unresolvable push away from a hub still checks the next" cpdeny "Test failed in $C"
cpg "git -C $CPH/repos/b push && git -C $C push" "$W/cpout" "$W/cpout" 0 1
t  "clone-push-gate: an unreadable clone away from a hub still checks the next" cpdeny "Test failed in $C"
cpg "sh -c 'cd \"repos/c\" && git push'" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a quoted cd target inside -c counts"             cpdeny "Test failed in $C"
cpg "{ cd repos/c && git push; }" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd after { counts"                             cpdeny "Test failed in $C"
cpg "if true; then cd repos/c && git push; fi" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd after then counts"                          cpdeny "Test failed in $C"
cpg 'cd "$CLAUDE_PROJECT_DIR/repos/c" && git push' "$CPH" "$CPH" 0 1
t  "clone-push-gate: a cd target built by expansion near a hub denies" cpdeny "is built by expansion"
cpg 'cd "$HOME/x" && git push' "$W/cpout" "$W/cpout" 0 1
t  "clone-push-gate: a cd target built by expansion away from a hub is silent" cpsilent
cpg "git -C repos/d push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a column-0 comment inside a project hides no command" cpdeny "Test failed in $CPH/repos/d"
cpg "git -C repos/a push" "$CPH" "$CPH" 0 1
t  "clone-push-gate: a project after a column-0 comment is gated"   cpdeny "Test failed in $CPH/repos/a"
cpg "cd $CPH/repos/b && sh -c 'cd ../c && git push'" "$W/cpout" "$W/cpout" 0 1
t  "clone-push-gate: an unreadable candidate still lets the next candidate run" cpdeny "Test failed in $C"
cpg "git -C $CPH/repos/u push" "$W/cpout" "$W/cpout"
t  "clone-push-gate: a clone with no mani.yaml project, away from a hub, is silent" cpsilent
# Wired with a timeout and onFailure "block" (a stalled check must not pass the push),
# and both scripts ship executable.
cp_ok=1
jq -e --arg c 'sh "${CLAUDE_PLUGIN_ROOT}/tools/clone-push-gate.sh"' '[.hooks.PreToolUse[] | select(.matcher=="Bash") | .hooks[]
        | select(.command == $c)]
       | length == 1 and .[0].onFailure == "block" and .[0].timeout >= 600' ../../hooks/hooks.json >/dev/null 2>&1 || cp_ok=0
for f in clone-push-gate.sh clone-push-gate.py; do
  [ "$(git -C .. ls-files -s -- "$f" | cut -d' ' -f1)" = 100755 ] || cp_ok=0
done
t "clone-push-gate: wired in rig hooks.json with timeout and onFailure block, tracked 100755" test "$cp_ok" = 1

# --- leak-gate ---
# Rig's leak gate (wired by the plugin: hooks.json for PreToolUse, session-start.sh for the git hooks
# in the session env): git's config-based hooks scan what a commit or a
# push into a clone under a hub's repos/ carries; the PreToolUse(Bash) hook reads gh pr text and
# denies git invocations that bypass or lack those hooks. Every planted ID, prefix and home path
# below is assembled at run time, so this file never carries one -- the gate runs on commits to
# this repo too. The top of this file drops a live install's hook env, so fixture setup runs ungated.
LG="$(cd .. && pwd -P)/leak-gate.sh"
LH="$(cd "$W" && pwd -P)/lhub"
X=0a1b2c3d4e5f; Y=1b2c3d4e5f6a; Z=2c3d4e5f6a7b
FE=FEAT; SP=STEP; U=Users; HM=home
mkdir -p "$LH/specs/repo-docs/svc/tasks/SVC-$X" "$LH/specs/repo-docs/svc/tasks/SVC-0063" \
  "$LH/specs/repo-docs/svc/tasks/SVC-4242" "$LH/specs/repo-docs/svc/tasks/SVC-9f8e7d6c" "$LH/specs/features/$FE-$Y-thing" \
  "$LH/specs/features/$FE-0013-old" "$LH/specs/system/decisions" "$LH/repos"
printf -- '---\nSource: ticket:SVC-4242\n---\n' > "$LH/specs/repo-docs/svc/tasks/SVC-4242/summary.md"
printf -- '---\nSource: ticket:SVC-9f8e7d6c\n---\n' > "$LH/specs/repo-docs/svc/tasks/SVC-9f8e7d6c/summary.md"
printf -- '---\nSource: chat\n---\n' > "$LH/specs/repo-docs/svc/tasks/SVC-0063/summary.md"
printf '### A step {#%s-%s}\n' "$SP" "$Z" > "$LH/specs/features/$FE-$Y-thing/feature.md"
: > "$LH/specs/system/decisions/2026-01-01-manual-a-ruling.md"
mkdir -p "$LH/specs/epics"; : > "$LH/specs/epics/AGENTS.md"; : > "$LH/specs/features/CLAUDE.md"
printf '# acme-hub\n\n## Hub Settings\n\n- **Hub name:** acme-hub\n- **Hub structure version:** 12.0\n- **Task prefix:** ORG\n' > "$LH/AGENTS.md"
cat > "$LH/mani.yaml" << 'YML'
projects:
  svc:
    path: repos/svc
    url: git@github.com:o/svc.git
    env:
      TASK_PREFIX: SVC          # comment
  widget-hub:
    path: repos/widget-hub
    url: git@github.com:o/widget-hub.git
    env:
      TASK_PREFIX: WID
  corpus:
    path: repos/corpus
    url: git@github.com:o/corpus.git
    env:
      LEAK_GATE_HUB_WORD: allow   # "hub" is this repo's own documented vocabulary
  slcorpus:
    path: repos/slcorpus
    url: git@github.com:o/slcorpus.git
    env:
      LEAK_GATE_HUB_WORD: allow
  dotcorpus:
    path: repos/lnk/../slreal
    url: git@github.com:o/dotcorpus.git
    env:
      LEAK_GATE_HUB_WORD: allow
# a column-0 comment between projects
  late:
    path: repos/late
    url: git@github.com:o/late.git
YML
git init -q "$LH"
LC="$LH/repos/svc"; git init -q --bare -b main "$W/svc.git"; git init -q -b main "$LC"
git -C "$LC" remote add origin "$W/svc.git"
lgc() { git -C "$LC" -c user.email=t@t -c user.name=t commit -q "$@"; }
echo base > "$LC/f.txt"; git -C "$LC" add f.txt
lgc -m "legacy subject SVC-$X, already on the remote"
git -C "$LC" push -q origin main 2>/dev/null
git -C "$LC" worktree add -q "$LH/repos/svc@wt" -b wt >/dev/null 2>&1
git -C "$LC" worktree add -q "$W/outwt" -b outwt >/dev/null 2>&1
LCW="$LH/repos/corpus"; git init -q --bare -b main "$W/corpus.git"; git init -q -b main "$LCW"
git -C "$LCW" remote add origin "$W/corpus.git"
git -C "$LCW" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
git -C "$LCW" push -q origin main 2>/dev/null
git -C "$LCW" worktree add -q --detach "$LH/repos/corpus@wt" >/dev/null 2>&1
# Full clones at the default location of the clone-worktree-guard recipe (mechanics/hub.md §Worktrees),
# origin re-pointed at the source's remote as the recipe does; corpusx@full has a key prefix only.
for fc in "$LCW:corpus@full" "$LCW:corpusx@full" "$LC:svc@full"; do
  git clone -q "${fc%%:*}" "$LH/repos/${fc#*:}" 2>/dev/null
  git -C "$LH/repos/${fc#*:}" remote set-url origin "$(git -C "${fc%%:*}" remote get-url origin)"
done
# slcorpus's mani.yaml path is a symlink out of repos/; this full clone sits at that logical path
# followed by @<slug>.
git clone -q "$LCW" "$W/slcorpus-real" 2>/dev/null; ln -s "$W/slcorpus-real" "$LH/repos/slcorpus"
git clone -q "$W/slcorpus-real" "$LH/repos/slcorpus@full" 2>/dev/null
# dotcorpus's mani.yaml path has a .. after a symlink: realpath reaches repos/deep/slreal, a lexical
# normpath reaches repos/slreal, which does not exist.
mkdir -p "$LH/repos/deep/x"; ln -s "$LH/repos/deep/x" "$LH/repos/lnk"
git clone -q "$LCW" "$LH/repos/deep/slreal" 2>/dev/null
# Where the clone-worktree-guard recipe puts a full clone of it: beside the physical path.
git clone -q "$LCW" "$LH/repos/deep/slreal@full" 2>/dev/null
# A lexical reading of the .. names repos/slreal, which is no checkout of it.
git clone -q "$LCW" "$LH/repos/slreal@full" 2>/dev/null
git init -q "$W/plain"; git init -q "$LH/repos-extra"
git init -q "$W/elsewhere"; ln -s "$W/elsewhere" "$LH/repos/linked"
lgreset() { git -C "$LC" checkout -q -f main; git -C "$LC" reset -q --hard origin/main; git -C "$LC" clean -qfd; }
# Rig's session-start hook, run as Claude Code runs it, on a fixture home. Its env block is what a
# session's Bash calls source; its values carry this checkout's plugin root. ssdump prints the
# GIT_CONFIG_* variables that sourcing a block yields; sshas finds a key/value pair among them by
# index, so a missing pair or an empty dump is a miss, never a pass.
SSR=$(cd ../.. && pwd -P)
ssrun() {  # env-file home [extra env...]: stdin is the SessionStart payload, its source SSSRC
  # (startup); stdout is the hook's
  local f="$1" h="$2"; shift 2
  env -i PATH="$PATH" HOME="$h" XDG_STATE_HOME="$h/state" CLAUDE_ENV_FILE="$f" CLAUDE_PLUGIN_ROOT="$SSR" "$@" \
    bash "${SSHOOK:-$SSR/hooks/session-start.sh}" <<< "{\"session_id\":\"t\",\"source\":\"${SSSRC:-startup}\"}"
}
ssdump() { env -i PATH="$PATH" bash -c '. "$1"; env' _ "$1" | LC_ALL=C grep '^GIT_CONFIG_'; }
sshas() {  # vars-file key value
  local f="$1" c n=0; c=$(sed -n 's/^GIT_CONFIG_COUNT=//p' "$f")
  while [ "$n" -lt "${c:-0}" ]; do
    [ "$(sed -n "s/^GIT_CONFIG_KEY_$n=//p" "$f")" = "$2" ] && [ "$(sed -n "s/^GIT_CONFIG_VALUE_$n=//p" "$f")" = "$3" ] && return 0
    n=$((n+1))
  done; return 1; }
SSF="$W/ss-wired.env"; : > "$SSF"; mkdir -p "$W/ss-wired-home"
ssrun "$SSF" "$W/ss-wired-home" > /dev/null 2>&1
ssdump "$SSF" > "$W/ss-wired.vars"
# The git hooks as the session-start hook defines them, pointed at this checkout — but for the base
# commit guard, which has its own section below and would refuse every commit these cases make on
# the fixture clone's base, and the restatement check, which has its own: here their hooks are
# no-ops. A dump that carries no leak-gate hook would leave the cases below ungated, so it fails first.
LGE=()
while IFS= read -r lgl; do LGE+=("$lgl"); done < <(sed -e "s|=sh '.*/base-commit-guard\.sh'\$|=true|" \
  -e "s|=sh '.*/restatement-check\.sh'\$|=true|" "$W/ss-wired.vars")
# The PreToolUse hook gets none of it: Claude Code sources the session-env files into each Bash call
# only, so the gate reads them itself. LGB is the same block with the same two hooks made no-ops,
# kept where Claude Code keeps it -- $HOME/.claude/session-env/<session id>/sessionstart-hook-1.sh --
# under LGSH, the home the PreToolUse cases run with; session lgon has it, session lgoff has no
# directory at all.
LGB="$W/lg-session.env"
sed -e "s|=.*/base-commit-guard\.sh'.*\$|=true|" -e "s|=.*/restatement-check\.sh'.*\$|=true|" "$SSF" > "$LGB"
LGSH="$W/lgsh"; LGSE="$LGSH/.claude/session-env"
mkdir -p "$LGSE/lgon"; cp "$LGB" "$LGSE/lgon/sessionstart-hook-1.sh"
lgfx=1; sshas "$W/ss-wired.vars" hook.leak-gate-pre-commit.command "sh '$SSR/tools/leak-gate.sh' --git pre-commit" || lgfx=0
[ "${#LGE[@]}" -eq 21 ] || lgfx=0   # ten key/value pairs and the count
[ "$(ssdump "$LGB" | LC_ALL=C sort)" = "$(printf '%s\n' "${LGE[@]}" | LC_ALL=C sort)" ] || lgfx=0
t  "leak-gate: the fixture env is the session-start block, pointed at this checkout" test "$lgfx" = 1
# The home-path class keys on the running user, so every run pins one: HOME/USER/LOGNAME. A git
# operation (lgrun) is a Bash call, so it carries the fixture env; the PreToolUse hook (lgpre) does
# not, and runs with HOME at LGSH so it finds the session-env files; USER keeps the home-path class.
LGU=lgtest
LGH=(HOME="/$U/$LGU" USER=$LGU LOGNAME=$LGU)
lgrun() { ( export "${LGE[@]}"; export "${LGH[@]}"; "$@" ); }
lgpre() { ( [ -z "${LGPREE:-}" ] || export "${LGE[@]}"; export "${LGH[@]}" HOME="$LGSH"; "$@" ); }  # LGPREE=1: the hook's own env carries the hooks
lgok() { if [ "$lg_ok" = 1 ]; then echo "PASS leak-gate: $1"; PASS=$((PASS+1)); else echo "FAIL leak-gate: $1"; FAIL=$((FAIL+1)); fi; }
lgx() {  # want(block|pass|warn) name text-stderr-carries cmd...: a real git operation, hooks on
  local want="$1" name="$2" text="$3" rc; shift 3
  [ -n "$GPX" ] || return 0   # a real git operation runs its hooks only on git 2.54 or later
  lg_e=$(lgrun "$@" 2>&1 >/dev/null); rc=$?; lg_ok=1
  case "$want" in
    block) [ "$rc" -ne 0 ] && printf '%s' "$lg_e" | grep -q '^Leak gate' \
             && printf '%s' "$lg_e" | grep -qF -- "$text" || lg_ok=0 ;;
    pass) [ "$rc" -eq 0 ] && ! printf '%s' "$lg_e" | grep -q 'Leak gate' || lg_ok=0 ;;
    warn) [ "$rc" -eq 0 ] && printf '%s' "$lg_e" | grep -q '^Leak gate warning' \
            && ! printf '%s' "$lg_e" | grep -q '^Leak gate:' && printf '%s' "$lg_e" | grep -qF -- "$text" || lg_ok=0 ;;
  esac
  lgok "$name"; }
lgcm() { git -C "${LGD:-$LC}" -c user.email=t@t -c user.name=t commit -q "$@"; }
lgm() { lgx "$1" "$2" "${4:-}" lgcm --allow-empty -m "$3"; }  # want name message [text]
lgcd() { cd "$1" && shift && git -c user.email=t@t -c user.name=t commit -q "$@"; }
lgpush() { git -C "${LGD:-$LC}" push -q "$@"; }
lgsha() { git -C "${LGD:-$LC}" rev-parse --short "${1:-HEAD}"; }
# commit-msg: every block class, the value at the start, middle and before a delimiter.
lgm block "task ID in a commit scope"                "feat(SVC-$X): x" "commit message: \`SVC-$X\` (hub ID)"
lgm block "second project's prefix"                  "WID-$X opens it" "\`WID-$X\`"
lgm block "hub tier's own prefix"                    "per ORG-$X" "\`ORG-$X\`"
lgm block "feature ID"                               "part of $FE-$Y." "\`$FE-$Y\`"
lgm block "step ID after a #"                        "x#$SP-$Z" "\`$SP-$Z\`"
lgm block "12-hex ID that resolves to nothing"       "SVC-ffffffffffff" "\`SVC-ffffffffffff\`"
lgm block "lowercase prefix"                         "svc-$X" "\`svc-$X\`"
lgm block "counter-era ID of a hub task"             "as in SVC-0063" "\`SVC-0063\`"
lgm block "counter-era feature ID"                   "$FE-0013" "\`$FE-0013\`"
lgm block "truncated ID resolves by prefix"          "x SVC-${X:0:6} y" "\`SVC-${X:0:6}\`"
lgm block "hub specs/ path naming a hub repo's docs" "see specs/repo-docs/svc/tasks." "\`specs/repo-docs/svc/tasks"
lgm block "hub specs/ path naming a sink entry"      "specs/system/decisions/2026-01-01-manual-a-ruling.md" "(hub specs/ path)"
lgm block "hub name"                                 "moved from acme-hub" "\`acme-hub\` (hub name)"
lgm block "the user's home path, macOS"              "at /$U/$LGU/x" "\`/$U/$LGU\` (home-directory path)"
lgm block "the user's home path, Linux"              "at /$HM/$LGU" "\`/$HM/$LGU\` (home-directory path)"
lgm block "a repo-key-qualified tracker key"         "per svc:SVC-1234" "\`svc:SVC-1234\` (hub task ref)"
lgm block "a repo-key-qualified ticket-keyed task"   "svc:SVC-4242" "\`svc:SVC-4242\` (hub task ref)"
lgm block "a project after a column-0 comment is a key" "per late:SVC-1234" "\`late:SVC-1234\` (hub task ref)"
lgm block "a \\n escape reads as a space"            "subject\\nSVC-$X" "\`SVC-$X\`"
# What a teammate can resolve, and the generic layout the corpus documents, pass.
lgm pass  "tracker key with no hub task"             "fixes SVC-1234"
lgm pass  "an image tag naming a repo key"           "image o/svc:PR-42"
lgm pass  "a lowercase prefix after a repo key"      "see svc:feat-login"
lgm pass  "ticket-keyed hub task passes on its key"  "fixes SVC-4242"
lgm pass  "truncated hex resolving to nothing"       "SVC-abcdef"
lgm pass  "hex prefix of a ticket-keyed task"        "SVC-9f8e7d"
lgm pass  "12 characters, not all hex"               "SVC-abcdefxyzxyz"
lgm pass  "prefix as part of a longer word"          "XSVC-$X"
lgm pass  "generic hub layout paths"                 "specs/repo-docs/<key>/ specs/system/decisions/ specs/backlog.md"
lgm pass  "specs/ path naming no hub entry"          "specs/repo-docs/nokey/x"
lgm pass  "hub name as a strict prefix"              "acme-hubcap"
lgm pass  "a container user's home"                  "WORKDIR /$HM/node/app"
lgm pass  "another user's home"                      "at /$U/bob/x"
lgm pass  "the user's name as a strict prefix"       "/$U/${LGU}2/x"
lgm pass  "generic layout tier guides"               "specs/epics/AGENTS.md specs/features/CLAUDE.md"
LGDOT=.  # joined at run time: a leak gate older than the final-dot fix blocks this text in the file
lgm pass  "a layout path ending in /. or an ellipsis" "see specs/system/$LGDOT or specs/features/$LGDOT or specs/repo-docs/$LGDOT$LGDOT$LGDOT"
lgm block "a hub repo's docs path ending in /."    "see specs/repo-docs/svc/." "\`specs/repo-docs/svc/."
lgm pass  "GitHub, HubSpot and a repo key"           "GitHub HubSpot widget-hub"
lgm warn  "the word hub warns without stopping"      "queued in the hub" "\`hub\` (the word hub)"
lgm block "a block carries the warning too"          "SVC-$X from the hub" "\`hub\` (the word hub)"
# The word-hub warn is scoped per repo: mani env LEAK_GATE_HUB_WORD: allow turns it off where
# "hub" is the repo's own documented vocabulary; every block class still fires there.
LGD="$LCW" lgm pass "LEAK_GATE_HUB_WORD allow: the word hub does not warn" "queued in the hub"
LGD="$LH/repos/corpus@wt" lgm pass "the allow covers the repo's linked worktree" "queued in the hub"
# pins-existing: shows the gate runs here, so the pass case beside it cannot pass ungated.
LGD="$LH/repos/corpus@full" lgm block "the allowed repo's full clone is gated" "SVC-$X in it" "\`SVC-$X\` (hub ID)"
LGD="$LH/repos/corpus@full" lgm pass "the allow covers the repo's full-clone fallback" "queued in the hub"
# pins-existing: a control; the allow must not reach a repo without it.
LGD="$LH/repos/svc@full" lgm warn "a full clone of a repo without the allow still warns" "queued in the hub" "\`hub\` (the word hub)"
# pins-existing: a control; the @<slug> match must not take a key that is only a prefix.
LGD="$LH/repos/corpusx@full" lgm warn "a clone at the key as a prefix only still warns" "queued in the hub" "\`hub\` (the word hub)"
# pins-existing: shows the gate runs here, so the pass case beside it cannot pass ungated.
LGD="$LH/repos/slcorpus@full" lgm block "a full clone at a symlinked repo path's logical sibling is gated" "SVC-$X in it" "\`SVC-$X\` (hub ID)"
LGD="$LH/repos/slcorpus@full" lgm pass "the allow covers a full clone beside a symlinked repo path" "queued in the hub"
# pins-existing: shows the gate runs in a symlinked clone, so the pass case below cannot pass ungated.
lgx block "a symlinked allowed clone, from its top level" "commit message: \`SVC-$X\`" lgcd "$LH/repos/slcorpus" --allow-empty -m "SVC-$X"
# pins-existing: fails if word_ok's location test drops the real-path match of the mani.yaml path.
lgx pass  "the allow covers a symlinked repo path, from its top level" "" lgcd "$LH/repos/slcorpus" --allow-empty -m "queued in the hub"
# pins-existing: shows the gate runs here, so the pass case beside it cannot pass ungated.
LGD="$LH/repos/deep/slreal" lgm block "an allowed clone whose mani.yaml path has a .. after a symlink" "SVC-$X in it" "\`SVC-$X\` (hub ID)"
# pins-existing: guards the plain-path match against resolving a .. before the symlink.
LGD="$LH/repos/deep/slreal" lgm pass "the allow resolves a mani.yaml path's symlink before its .." "queued in the hub"
# pins-existing: shows the gate runs here, so the pass case beside it cannot pass ungated.
LGD="$LH/repos/deep/slreal@full" lgm block "a full clone beside a repo's physical path is gated" "SVC-$X in it" "\`SVC-$X\` (hub ID)"
LGD="$LH/repos/deep/slreal@full" lgm pass "the allow covers a full clone beside the repo's physical path" "queued in the hub"
# pins-existing: guards the @<slug> sibling against a lexical reading of a .. after a symlink.
LGD="$LH/repos/slreal@full" lgm warn "a clone beside a lexical reading of the .. still warns" "queued in the hub" "\`hub\` (the word hub)"
LGD="$LCW" lgm block "the allow lifts no block"      "SVC-$X in the hub" "\`SVC-$X\` (hub ID)"
[ -z "$GPX" ] || t "leak-gate: the allowed repo's block carries no word-hub warning" \
  test "${lg_e#*"(the word hub)"}" = "$lg_e"
LGD="$LCW" lgx pass "a pushed message under the allow" "" lgpush origin main
lgreset
# commit-msg carriers.
printf 'subject SVC-%s\n' "$X" > "$W/lgmsg"
lgx block "-F message file"                          "commit message: \`SVC-$X\`" lgcm --allow-empty -F "$W/lgmsg"
lghd() { lgcm --allow-empty -F - << EOF
ok

body SVC-$X
EOF
}
lgx block "heredoc message"                          "commit message: \`SVC-$X\`" lghd
git -C "$LC" checkout -q -b side; lgc --allow-empty -m side; git -C "$LC" checkout -q main
lgx block "a merge commit message"                   "commit message: \`SVC-$X\`" \
  git -C "$LC" -c user.email=t@t -c user.name=t merge -q --no-ff -m "merge SVC-$X" side
lgreset
printf 'ok\n# SVC-%s\n' "$X" > "$W/lgmsg"
lgx pass  "a # line passes commit-msg"               "" lgcm --allow-empty -F "$W/lgmsg"
lgx block "a # line git keeps is caught at push"     "pushed message $(lgsha): \`SVC-$X\`" lgpush origin main
lgreset
# pre-commit: the index's added lines and added or renamed paths.
printf 'line SVC-%s\n' "$X" >> "$LC/f.txt"; git -C "$LC" add f.txt
lgx block "staged added line, with file:line"        "added line f.txt:2: \`SVC-$X\`" lgcm -m ok
git -C "$LC" reset -q; git -C "$LC" checkout -q -- f.txt
printf '++ SVC-%s\n' "$X" >> "$LC/f.txt"; git -C "$LC" add f.txt
lgx block "an added line that starts with ++"        "added line f.txt:2: \`SVC-$X\`" lgcm -m ok
git -C "$LC" reset -q
lgx pass  "an unstaged edit is not scanned"          "" lgcm --allow-empty -m ok
lgx block "an unstaged tracked edit with -a"         "added line f.txt:2: \`SVC-$X\`" lgcm -am ok
lgreset
printf -- '-- x\n' >> "$LC/f.txt"; git -C "$LC" add f.txt; lgc -m dashes
printf 'base\n++ SVC-%s\n' "$X" > "$LC/f.txt"; git -C "$LC" add f.txt
lgx block "a ++ line after a removed -- line is no header" "added line f.txt:2: \`SVC-$X\`" lgcm -m ok
lgreset
printf 'a\rdiff --git x\n++ SVC-%s\n' "$X" > "$LC/cr.txt"; git -C "$LC" add cr.txt
lgx block "a bare CR cannot forge a diff line"       "added line cr.txt:2: \`SVC-$X\`" lgcm -m ok
lgreset
printf 'a\fSVC-%s\n' "$X" > "$LC/ff.txt"; git -C "$LC" add ff.txt
lgx block "a form feed does not split a line"        "added line ff.txt:1: \`SVC-$X\`" lgcm -m ok
lgreset
printf 'x' > "$LC/nl.txt"; git -C "$LC" add nl.txt; lgc -m nl
printf 'SVC-%s\nsecond' "$X" > "$LC/nl.txt"; git -C "$LC" add nl.txt
lgx block "a no-newline marker is not a line"        "added line nl.txt:1: \`SVC-$X\`" lgcm -m ok
lgreset
: > "$LC/notes-SVC-$X.md"; git -C "$LC" add "notes-SVC-$X.md"
lgx block "an added file path"                       "added path: \`SVC-$X\`" lgcm -m ok
lgreset
git -C "$LC" mv f.txt "SVC-$X.txt"
lgx block "a renamed path"                           "added path: \`SVC-$X\`" lgcm -m ok
lgreset
printf 'b\000SVC-%s\n' "$X" > "$LC/bin.dat"; git -C "$LC" add bin.dat
lgx block "a staged binary file's content"           "added line bin.dat:1: \`SVC-$X\`" lgcm -m ok
lgcm -n -m bin
lgx block "a NUL in a pushed line hides nothing"     "pushed $(lgsha) added line bin.dat:1: \`SVC-$X\`" lgpush origin main
lgreset
printf '*.md -diff\n' > "$LC/.gitattributes"; printf 'x SVC-%s\n' "$X" > "$LC/n.md"; git -C "$LC" add .gitattributes n.md
lgx block "a -diff file's content at pre-commit"     "added line n.md:1: \`SVC-$X\`" lgcm -m ok
lgcm --no-verify -m clean
lgx block "a -diff file's content at push"           "pushed $(lgsha) added line n.md:1: \`SVC-$X\`" lgpush origin main
lgreset
printf 'old SVC-%s\n' "$X" >> "$LC/f.txt"; git -C "$LC" add f.txt; lgc -m "plant"
printf 'base\n' > "$LC/f.txt"; git -C "$LC" add f.txt
lgx pass  "a removed line is not an added line"      "" lgcm -m ok
lgreset
# pre-push: branch names, and every pushed commit's message, added lines and added paths.
lgc --allow-empty -m clean
lgx pass  "a clean push over a legacy remote subject" "" lgpush origin main
git -C "$LC" fetch -q origin
git -C "$LC" branch -q "topic-$FE-${Y:0:6}-SVC-${X:0:6}"
lgx block "branch name carrying truncated IDs"       "branch name: \`SVC-${X:0:6}\`" lgpush origin "topic-$FE-${Y:0:6}-SVC-${X:0:6}"
lgx block "refspec destination carrying an ID"       "branch name: \`SVC-$X\`" lgpush origin "HEAD:refs/heads/x-SVC-$X"
git -C "$LC" push -q origin "main:refs/heads/x-SVC-$X"
lgx pass  "deleting a leaky remote branch"           "" lgpush origin --delete "x-SVC-$X"
lgc --allow-empty -m "tagged SVC-$X"; git -C "$LC" tag lgt; git -C "$LC" reset -q --hard HEAD~1
lgx pass  "a tag push is not scanned"                "" lgpush origin lgt
lgx block "a tag pushed to a branch is scanned"      "pushed message $(lgsha lgt): \`SVC-$X\`" lgpush origin lgt:refs/heads/fromtag
lgx pass  "a --no-verify commit lands"               "" lgcm --no-verify --allow-empty -m "fix SVC-$X"
lgx block "its message is caught at push"            "pushed message $(lgsha): \`SVC-$X\`" lgpush origin main
lgx block "a push by URL is scanned too"             "pushed message $(lgsha): \`SVC-$X\`" lgpush "$W/svc.git" main
lgreset
lgcm --no-verify --allow-empty -m clean -m "body names SVC-$X"
lgx block "a pushed body"                            "pushed message $(lgsha): \`SVC-$X\`" lgpush origin main
lgreset
git -C "$LC" checkout -q -b pick; printf 'x SVC-%s\n' "$X" >> "$LC/f.txt"; git -C "$LC" add f.txt; lgc -m pick
git -C "$LC" checkout -q main
lgrun git -C "$LC" -c user.email=t@t -c user.name=t cherry-pick pick >/dev/null 2>&1
lgx block "a cherry-picked commit's content at push" "pushed $(lgsha) added line f.txt:2: \`SVC-$X\`" lgpush origin main
lgreset
lgc --allow-empty -m clean
lgx pass  "a push to a URL over a legacy subject"    "" lgpush "$W/svc.git" main
git -C "$LC" fetch -q origin
git -C "$LC" checkout -q -b legacy; printf 'x SVC-%s\n' "$X" > "$LC/f.txt"; git -C "$LC" add f.txt
lgc -m "legacy content"; git -C "$LC" push -q origin legacy; git -C "$LC" checkout -q main
printf 'main\n' > "$LC/f.txt"; git -C "$LC" add f.txt; lgc -m "clean main"
lgmerge() {  # merge legacy, resolve the conflict to $1, conclude past pre-commit: push is the guarantee
  git -C "$LC" -c user.email=t@t -c user.name=t merge -q legacy >/dev/null 2>&1
  printf '%b' "$1" > "$LC/f.txt"; git -C "$LC" add f.txt; lgcm --no-verify --no-edit; }
lgrun lgmerge "evil SVC-$X\nmain\n"
lgx block "a merge's own new line at push"           "pushed $(lgsha) added line f.txt:1: \`SVC-$X\`" lgpush origin main
git -C "$LC" reset -q --hard HEAD~1
lgrun lgmerge "x SVC-$X\nmain\n"
lgx pass  "a merge's line from a pushed parent passes" "" lgpush origin main
git -C "$LC" fetch -q origin; lgreset
lgblob=$(printf 'r SVC-%s\n' "$X" | git -C "$LC" hash-object -w --stdin)
lgtree=$(printf '100644 blob %s\troot.txt\n' "$lgblob" | git -C "$LC" mktree)
git -C "$LC" branch orph "$(git -C "$LC" -c user.email=t@t -c user.name=t commit-tree -m clean "$lgtree")"
git -C "$LC" config log.showRoot false
lgx block "an orphan root commit under log.showRoot=false" "pushed $(lgsha orph) added line root.txt:1: \`SVC-$X\`" lgpush origin orph
git -C "$LC" config --unset log.showRoot
# The range excludes only the pushed remote's refs (every remote's for a URL) and its old shas.
git init -q --bare "$W/fork.git"; git -C "$LC" remote add fork "$W/fork.git"
lgroot=$(lgsha "$(git -C "$LC" rev-list --max-parents=0 main)")
lgx block "a remote lacking the history rescans it"  "pushed message $lgroot: \`SVC-$X\`" lgpush fork main
git -C "$LC" push -q fork main; lgcm --allow-empty -m clean
lgx pass  "what the pushed remote has is not rescanned" "" lgpush fork main
lgcm --allow-empty -m "fix SVC-$X"; git -C "$LC" push -q fork main
lgx block "a commit only another remote has is scanned" "pushed message $(lgsha): \`SVC-$X\`" lgpush origin main
git init -q --bare "$W/mirror.git"; lgcm --allow-empty -m "fix2 SVC-$X"; git -C "$LC" push -q "$W/mirror.git" main
lgcm --allow-empty -m clean
lgx pass  "what a URL target has is not rescanned"   "" lgpush "$W/mirror.git" main
lgreset
# Scope: only a clone under a hub's repos/ is gated.
LGD="$LH" lgm pass         "the hub itself keeps its IDs"        "docs(SVC-$X): x"
LGD="$W/plain" lgm pass    "a repo outside any hub"              "SVC-$X"
LGD="$LH/repos-extra" lgm pass "a sibling of repos/ is not a clone" "SVC-$X"
LGD="$LH/repos/svc@wt" lgm block "a worktree of a clone"          "SVC-$X" "commit message: \`SVC-$X\`"
LGD="$W/outwt" lgm block   "a commit message in a worktree outside the hub" "SVC-$X" "commit message: \`SVC-$X\`"
lgx block "a symlinked clone, from its top level"    "commit message: \`SVC-$X\`" lgcd "$LH/repos/linked" --allow-empty -m "SVC-$X"
lghubgd() { (cd "$LH" && GIT_DIR=repos/svc/.git git -c user.email=t@t -c user.name=t commit -q --allow-empty -m "$1"); }
lgx block "GIT_DIR into a clone, from the hub root"  "commit message: \`SVC-$X\`" lghubgd "fix SVC-$X"
lgcm --allow-empty -m "fix SVC-$X"
lghubpush() { (cd "$LH" && git --git-dir=repos/svc/.git push -q origin main); }
lgx block "--git-dir push of a clone, from the hub root" "pushed message $(lgsha): \`SVC-$X\`" lghubpush
lgreset
# Fail closed in a hub clone when the check cannot run; silent elsewhere.
mkdir -p "$W/stub2"; printf '#!/bin/sh\nexit 2\n' > "$W/stub2/python3"; chmod +x "$W/stub2/python3"
lgstub() { local PATH="$W/stub2:$PATH"; "$@"; }
lgx block "a crashing python3 stops a hub-clone commit" "python3 exited 2" lgstub lgcm --allow-empty -m ok
LGD="$W/plain" lgx pass "a crashing python3 passes outside a hub" "" lgstub lgcm --allow-empty -m ok
LGD="$W/outwt" lgx block "a crashing python3 stops a clone's worktree outside the hub" "python3 exited 2" \
  lgstub lgcm --allow-empty -m ok
mkdir -p "$W/nopyg"; for b in git sh cat dirname sed grep; do ln -sf "$(command -v $b)" "$W/nopyg/"; done
lgnopyg() { local PATH="$W/nopyg"; "$@"; }
LGD="$W/outwt" lgx block "no python3 stops a clone's worktree outside the hub" "python3 is not on PATH" \
  lgnopyg lgcm --allow-empty -m ok
lgdirect() { (cd "$1" && shift && /bin/sh "$LG" --git "$@"); }
lgx block "an internal error in a hub clone fails closed" "could not be evaluated" lgdirect "$LC" commit-msg "$W/nosuch"
lgx pass  "an internal error outside a hub is silent" "" lgdirect "$W/plain" commit-msg "$W/nosuch"
mkdir -p "$W/nopy"; for b in cat dirname sed grep; do ln -sf "$(command -v $b)" "$W/nopy/"; done
lgnopy() { local PATH="$W/nopy"; "$@"; }
lgx block "git mode without python3 stops a hub clone" "python3 is not on PATH" lgnopy lgdirect "$LC" pre-commit
lgx pass  "git mode without python3 passes elsewhere" "" lgnopy lgdirect "$W/plain" pre-commit
lgreset

# PreToolUse mode.
lgp() {  # cmd cwd: the payload, for session LGSID (lgon), or lgoff (no session-env directory) under LGOFF
  local sid="${LGSID:-lgon}"; [ -z "${LGOFF:-}" ] || sid=lgoff
  jq -n --arg c "$1" --arg d "$2" --arg s "$sid" '{tool_name:"Bash",session_id:$s,cwd:$d,tool_input:{command:$c}}'; }
lg() {  # want(deny|silent|warn) name cmd [cwd] [text the deny reason must carry]
  # A git command in a hub clone is judged by what `git hook list` answers, which needs git 2.54.
  [ -n "$GPX" ] || ! printf '%s' "$3" | grep -qE '(^|[^[:alnum:]_-])git( |$)' || return 0
  lg_o=$(lgp "$3" "${4:-$LC}" | lgpre sh "$LG"); lg_ok=1
  case "$1" in
    silent) [ -z "$lg_o" ] || lg_ok=0 ;;
    deny) printf '%s' "$lg_o" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 || lg_ok=0
          printf '%s' "$lg_o" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF -- "$5" || lg_ok=0 ;;
    warn) printf '%s' "$lg_o" | jq -e '(.hookSpecificOutput.permissionDecision == null)
            and (.hookSpecificOutput.additionalContext | test("hub"))' >/dev/null 2>&1 || lg_ok=0 ;;
  esac
  lgok "$2"; }
# gh pr text: the whole raw command, a body file read where gh runs.
lg deny   "gh pr create body"                        "gh pr create --title t --body 'per SVC-$X'" "" "gh pr text: \`SVC-$X\` (hub ID)"
lg deny   "gh pr review body"                        "gh pr review 3 --comment --body 'SVC-$X'" "" "gh pr text: \`SVC-$X\`"
lg deny   "gh pr merge --subject"                    "gh pr merge 3 --subject 'SVC-$X'" "" "gh pr text: \`SVC-$X\`"
lg deny   "gh pr close --comment"                    "gh pr close 3 --comment 'SVC-$X'" "" "gh pr text: \`SVC-$X\`"
lg deny   "gh pr with a tab before the subcommand"   "$(printf "gh pr\tcreate --title 'SVC-%s'" "$X")" "" "gh pr text: \`SVC-$X\`"
lg deny   "a gh body on a continuation line"         "$(printf 'gh pr create \\\n --title x \\\n --body "SVC-%s"' "$X")" "" "gh pr text: \`SVC-$X\`"
lg deny   "text before gh in the command is read"    "echo 'SVC-$X' && gh pr create --title t" "" "gh pr text: \`SVC-$X\`"
lg warn   "the word hub in PR text warns"            "gh pr create --title 'from the hub'"
lg silent "the word hub toward an allowed repo"      "gh pr create --title 'from the hub'" "$LCW"
lg deny   "the allow lifts no block in PR text"      "gh pr create --title 'per SVC-$X'" "$LCW" "gh pr text: \`SVC-$X\` (hub ID)"
lg silent "gh -R naming the allowed repo"            "gh pr create -R o/corpus --title 'from the hub'" "$LH"
lg silent "a quoted -F mention in a PR body"         "gh pr create --title t --body 'run git commit -F msg.txt first'"
lg silent "-R values are dropped from the text"      "gh pr create --repo /$U/$LGU/x --title t"
lg deny   "-R inside a title is not the repo"        "gh pr create --title 'x -R foo' --body 'SVC-$X'" "" "gh pr text: \`SVC-$X\`"
lg silent "gh pr view"                               "gh pr view 3"
lg silent "a gh pr write outside any hub"            "gh pr create --title 'SVC-$X'" "$W/plain"
printf 'SVC-%s\n' "$X" > "$W/lgbody"
lg deny   "gh pr comment --body-file is read"        "gh pr comment 3 --body-file $W/lgbody" "" "gh body file $W/lgbody: \`SVC-$X\`"
lg deny   "an attached -F body file is read"         "gh pr comment 3 -F$W/lgbody" "" "gh body file $W/lgbody: \`SVC-$X\`"
lg deny   "an unreadable body file in a hub clone"   "gh pr create --title t --body-file nosuch.md" "" "the body file nosuch.md cannot be read"
lg silent "an unreadable body file outside a hub"    "gh pr create --title t --body-file nosuch.md" "$W/plain"
lg deny   "a body file named by expansion, hub clone" 'gh pr create --title t --body-file "$B"' "" "\`\$B\` (PR text the gate cannot read)"
lg silent "a body file named by expansion, non-hub"  'gh pr create --title t --body-file "$B"' "$W/plain"
# gh targets: -R, GH_REPO=, a PR URL, each mapped through the hub's urls.
lg deny   "gh -R naming a hub repo"                  "gh pr create -R o/svc --title 'SVC-$X'" "$LH" "gh pr text: \`SVC-$X\`"
lg deny   "gh -R in HOST/OWNER/REPO form"            "gh pr create -R github.com/o/svc --title 'SVC-$X'" "$LH" "gh pr text: \`SVC-$X\`"
lg deny   "gh -R as a URL"                           "gh pr create -R https://github.com/o/svc --title 'SVC-$X'" "$LH" "gh pr text: \`SVC-$X\`"
lg silent "gh -R naming a repo the hub lacks"        "gh pr create -R o/other --title 'SVC-$X'" "$LH"
lg deny   "GH_REPO= before gh"                       "GH_REPO=o/svc gh pr create --title 'SVC-$X'" "$LH" "gh pr text: \`SVC-$X\`"
lg deny   "an exported GH_REPO"                      "export GH_REPO=o/svc; gh pr create --title 'SVC-$X'" "$LH" "gh pr text: \`SVC-$X\`"
lg silent "GH_REPO naming a repo the hub lacks"      "GH_REPO=o/other gh pr create --title 'SVC-$X'" "$LH"
lg silent "an unexported GH_REPO does not reach gh"  "GH_REPO=o/svc true; gh pr create --title 'SVC-$X'" "$LH"
lg deny   "a PR URL argument"                        "gh pr merge https://github.com/o/svc/pull/3 --subject 'SVC-$X'" "$LH" "gh pr text: \`SVC-$X\`"
lg silent "a PR URL of a repo the hub lacks"         "gh pr close https://github.com/o/other/pull/3 --comment 'SVC-$X'" "$LH"
ln -s "$LH" "$W/acme-hub"
lg silent "a cd target is not PR text"               "cd '$W/acme-hub/repos/svc' && gh pr create --title t --body clean" "$LH"
lg silent "a git -C path is not PR text"             "git -C \"$W/acme-hub/repos/svc\" log -1 && gh pr create --title t --body clean"
lg deny   "the rest of a cd'ing command is read"     "cd '$W/acme-hub/repos/svc' && gh pr create --title 'acme-hub'" "$LH" "gh pr text: \`acme-hub\` (hub name)"
lg silent "a cd to a home path is not PR text"       "cd /$U/$LGU/x && gh pr comment 1 -b ok"
lg deny   "a -C inside gh's own text is read"        "gh pr comment 1 -b 'run git -C SVC-$X log'" "" "gh pr text: \`SVC-$X\` (hub ID)"
lg silent "a lowercase repo-key prefix in PR text"   "gh pr comment 1 -b 'see svc:feat-login'"
# gh text the gate cannot read literally denies; the finding names the unreadable form.
LGU2="(PR text the gate cannot read)"
lg deny   "a \$VAR title is unreadable"              'gh pr create --title "$T" --body x' "" "\`\$T\` $LGU2"
lg deny   "a \${VAR} body is unreadable"             'gh pr create --title t --body "${B}"' "" "\`\${B\` $LGU2"
lg deny   "a \$(cat file) body is unreadable"        "gh pr create --title t --body \"\$(cat $W/lgbody)\"" "" "\`\$(cat\` $LGU2"
lg deny   "a backtick body is unreadable"            'gh pr edit 3 --body `cat f`' "" "\`cat f\`\` $LGU2"
lg deny   "a < redirection is unreadable"            "gh pr create --title t --body x < $W/lgbody" "" "\`< $W/lgbody\` $LGU2"
lg deny   "-F - is unreadable"                       "gh pr create --title t -F -" "" "gh pr create: \`-F -\` $LGU2"
lg deny   "--body-file /dev/stdin is unreadable"     "gh pr comment 3 --body-file /dev/stdin" "" "\`/dev/stdin\` $LGU2"
lg deny   "a piped gh is unreadable"                 "printf x | gh pr create --title t --body ok" "" "gh pr create: \`|\` $LGU2"
lg deny   "the unreadable deny says what to do"      "gh pr create --title t -F -" "" "write the text to a file and pass it with --body-file"
lg deny   "an unquoted heredoc is unreadable"        $'gh pr create --title t --body "$(cat <<EOF\nclean\nEOF\n)"' "" "\`\$(cat\` $LGU2"
lg silent "a quoted-heredoc body"                    $'gh pr create --title t --body "$(cat <<\'EOF\'\nclean (body) it\'s $5\nEOF\n)"'
lg silent "a double-quoted-delimiter heredoc body"   $'gh pr create --title t --body "$(cat <<"EOF"\nclean\nEOF\n)"'
lg deny   "a quoted-heredoc body is scanned"         $'gh pr create --title t --body "$(cat <<\'EOF\'\nper SVC-'"$X"$'\nEOF\n)"' "" "gh pr text: \`SVC-$X\` (hub ID)"
lg deny   "an expansion after a multi-line body"     $'gh pr create --title t --body "one\ntwo $(cat f)"' "" "\`\$(cat\` $LGU2"
lg silent "gh inside \$( ) is read, not unreadable"   'url=$(gh pr create --title t --body x) && echo "$url"'
lg silent "gh inside \$( ) with a quoted heredoc"    $'url=$(gh pr create --title t --body "$(cat <<\'EOF\'\nclean\nEOF\n)")'
lg deny   "gh inside \$( ) is still scanned"         "url=\$(gh pr create --title t --body 'SVC-$X')" "" "gh pr text: \`SVC-$X\` (hub ID)"
lg deny   "an expansion inside \$(gh ) still denies" 'url=$(gh pr create --title t --body "$B")' "" "\`\$B\` $LGU2"
lg silent "backticks in a single-quoted body"        "gh pr comment 3 --body 'Fixed in \`foo.py\`, costs \$5'"
lg deny   "an expansion after a single-quoted span"  "gh pr comment 3 --body 'it'\"\$B\"" "" "\`\$B\` $LGU2"
lg deny   "a single quote inside double quotes"      "gh pr comment 3 --body \"it's \$B\" 'x'" "" "\`\$B\` $LGU2"
lg silent "the caller's text after \$(gh ) is not gh's" 'url=$(gh pr create --title t --body x) y=$B'
lg silent "a double-quoted \"\$(gh )\""                 'url="$(gh pr create --title t --body x)" && echo "$url"'
lg silent "\$(gh ) mid-string"                         'echo "Created: $(gh pr create --title t --body x) for $USER"'
lg silent "a ( ) inside a double-quoted gh argument"  'url=$(gh pr create --title "fix (x)" --body x) && echo "$url"'
lg silent "a ) inside a single-quoted gh argument"   "url=\$(gh pr create --title 'a)b' --body x) && echo \"\$url\""
lg deny   "a double-quoted \$(gh ) is still gated"     "url=\"\$(gh pr create --title t --body 'SVC-$X')\" && gh pr merge -R other/repo \"\$url\"" "" "gh pr text: \`SVC-$X\` (hub ID)"
lg silent "an expanded title outside a hub"          'gh pr create --title "$T"' "$W/plain"
printf 'SVC-%s\n' "$X" > "$LH/lgm.txt"
lg deny   "gh --body-file read where gh runs, -R or not" "gh pr create -R o/svc --title t --body-file lgm.txt" "$LH" "gh body file lgm.txt: \`SVC-$X\`"
# git: silent unless it bypasses or lacks the hooks.
lg silent "a git commit is left to the hooks"        "git commit -m 'SVC-$X'"
lg silent "a git push is left to the hooks"          "git push"
lg deny   "--no-verify on commit"                    "git commit --no-verify -m ok" "" "git commit: \`--no-verify\` (bypasses"
lg deny   "an abbreviated --no-verify"               "git commit --no-verif -m ok" "" "\`--no-verif\` (bypasses"
lg deny   "-n on commit"                             "git commit -n -m ok" "" "git commit: \`-n\` (bypasses"
lg deny   "-n in a short cluster"                    "git commit -anm ok" "" "\`-anm\` (bypasses"
lg silent "-m's value is no cluster"                 "git commit -mnote"
lg silent "a pathspec after -- is no flag"           "git commit -m ok -- -n"
lg deny   "--no-verify on merge"                     "git merge --no-verify side" "" "git merge: \`--no-verify\`"
lg silent "-n on merge is --no-stat"                 "git merge -n side"
lg silent "-n on cherry-pick is --no-commit"         "git cherry-pick -n side"
lg deny   "-n on am is --no-verify"                  "git am -n p.patch" "" "git am: \`-n\`"
lg silent "revert has no --no-verify to detect"      "git revert --no-verify HEAD"
lg deny   "--no-verify on push"                      "git push --no-verify" "" "git push: \`--no-verify\`"
lg deny   "-c core.hooksPath= before the verb"       "git -c core.hooksPath=/dev/null commit -m ok" "" "\`-c core.hooksPath=/dev/null\`"
lg deny   "-c hook.* before the verb"                "git -c hook.leak-gate-pre-commit.enabled=false rebase main" "" "\`-c hook.leak-gate-pre-commit.enabled=false\`"
lg deny   "GIT_CONFIG_COUNT= in the command"         "GIT_CONFIG_COUNT=0 git commit -m ok" "" "\`GIT_CONFIG_COUNT=\`"
lg deny   "unset GIT_CONFIG_COUNT"                   "unset GIT_CONFIG_COUNT; git push" "" "\`unset GIT_CONFIG_COUNT\`"
lg deny   "env -u GIT_CONFIG before the verb"        "env -u GIT_CONFIG_COUNT git push" "" "\`-u GIT_CONFIG_COUNT\` (bypasses"
lg deny   "--config-env of a hook key"               "git --config-env=hook.leak-gate-pre-push.enabled=V push" "" "\`--config-env=hook.leak-gate-pre-push.enabled=V\` (bypasses"
# Accepted limits (cooperative-agent threat model): these forms are not detected.
lg silent "limit: env -i before the verb"            'env -i PATH="$PATH" git push'
lg silent "limit: sudo before the verb"              "sudo git push"
lg silent "limit: a spaced --config-env"             "git --config-env hook.leak-gate-pre-push.enabled=V push"
lg silent "limit: a git config hook write"           "git config hook.leak-gate-pre-push.enabled false && git push"
lg silent "a cd to the top level, expanded"          'cd "$(git rev-parse --show-toplevel)" && git commit -m ok'
lg silent "a quoted --no-verify mention"             "git commit -m 'never use --no-verify'"
lg silent "a GIT_CONFIG mention after the verb"      "git commit -m 'set GIT_CONFIG_COUNT=6'"
lg deny   "--no-verify inside sh -c"                 "sh -c 'git commit --no-verify -m ok'" "" "\`--no-verify\`"
# Over-detection, accepted: a git command named in quoted text reads as an invocation, and a cd
# into the hub is also checked from a clone's session cwd.
lg deny   "over-detection: a message naming --no-verify" 'git commit -m "docs: explain git push --no-verify"' "" "git push: \`--no-verify\` (bypasses"
lg deny   "over-detection: a hub command from a clone cwd" "cd '$LH' && git commit --no-verify -m x" "" "git commit: \`--no-verify\` (bypasses"
lg deny   "-C into a clone from the hub"             "git -C repos/svc commit --no-verify -m ok" "$LH" "\`--no-verify\`"
lg deny   "a cd into a clone"                        "cd repos/svc && git push --no-verify" "$LH" "\`--no-verify\`"
lg deny   "GIT_DIR= into a clone"                    "GIT_DIR=repos/svc/.git git commit --no-verify -m ok" "$LH" "\`--no-verify\`"
lg deny   "a symlinked clone"                        "git -C repos/linked commit --no-verify -m ok" "$LH" "\`--no-verify\`"
lg deny   "a bypass flag in a worktree outside the hub" "git commit --no-verify -m ok" "$W/outwt" "\`--no-verify\`"
lg silent "--no-verify in the hub itself"            "git commit --no-verify -m ok" "$LH"
lg silent "--no-verify outside any hub"              "git commit --no-verify -m ok" "$W/plain"
lg silent "a non-gated git verb"                     "git log --no-verify"
lg deny   "unresolvable -C target inside a hub"      "git -C repos/nosuch commit -m x" "$LH" "could not be evaluated"
lg silent "a cd into a dir that does not exist yet"  "mkdir -p newdir && cd newdir && git commit -m ok"
# A cd is followed after {, then, do and else as after a separator, and inside a -c argument.
lg deny   "a cd after { into a clone"                "{ cd repos/svc && git push --no-verify; }" "$LH" "git push: \`--no-verify\` (bypasses"
lg deny   "a cd after then into a clone"             "if true; then cd repos/svc; git commit --no-verify -m x; fi" "$LH" "git commit: \`--no-verify\` (bypasses"
lg deny   "a cd after do into a clone"               "for i in 1; do cd repos/svc; git push --no-verify; done" "$LH" "git push: \`--no-verify\` (bypasses"
lg deny   "a cd after else into a clone"             "if false; then :; else cd repos/svc; git push --no-verify; fi" "$LH" "git push: \`--no-verify\` (bypasses"
lg deny   "a cd inside a -c argument into a clone"   "sh -c 'cd repos/svc && git commit --no-verify -m x'" "$LH" "git commit: \`--no-verify\` (bypasses"
lg deny   "a cd after if into a clone"               "if cd repos/svc; then git push --no-verify; fi" "$LH" "git push: \`--no-verify\` (bypasses"
lg deny   "a cd after elif into a clone"             "if false; then :; elif cd repos/svc; then git push --no-verify; fi" "$LH" "git push: \`--no-verify\` (bypasses"
lg deny   "a cd after while into a clone"            "while cd repos/svc; do git push --no-verify; break; done" "$LH" "git push: \`--no-verify\` (bypasses"
lg deny   "a cd after until into a clone"            "until cd repos/svc; do :; done; git push --no-verify" "$LH" "git push: \`--no-verify\` (bypasses"
lg deny   "a cd after ! into a clone"                "! cd repos/svc || git push --no-verify" "$LH" "git push: \`--no-verify\` (bypasses"
lg silent "a do inside a word is no separator"       "echo undo cd repos/svc && git push --no-verify" "$LH"
lg silent "an if inside a word is no separator"      "echo motif cd repos/svc && git push --no-verify" "$LH"
# Each reading of the cd chain is a candidate of its own: a then in quoted prose, which the wider
# readings take for a cd, does not take away the clone the separator reading finds.
lg deny   "a then in quoted prose hides no later cd" "git commit -m 'build, then cd out' && cd repos/svc && git commit --no-verify -m x" "$LH" "git commit: \`--no-verify\` (bypasses"
lg deny   "an if in quoted prose hides no cd after do" "git commit -m 'note: if cd fails' && for r in x; do cd repos/svc; git push --no-verify; done" "$LH" "git push: \`--no-verify\` (bypasses"
lg deny   "a do in quoted prose hides no later gh"   "echo 'do cd tmp'; cd repos/svc && gh pr create --title t --body 'per SVC-$X'" "$LH" "gh pr text: \`SVC-$X\`"
ln -s repos/svc "$LH/sp ace"
lg deny   "a quoted cd target with a space after {"  "{ cd 'sp ace' && git push --no-verify; }" "$LH" "git push: \`--no-verify\` (bypasses"
mkdir -p "$LH/sub/repos/new"
lg deny   "a dir named in quoted prose lifts no fail-closed deny" "git commit -m 'if cd sub fails' && git -C repos/new commit -m x" "$LH" "cannot resolve the target directory $LH/repos/new"
lg deny   "over-detection: a cd target after { is read as PR text" "{ cd /$U/$LGU/x && gh pr comment 1 -b ok; }" "" "(home-directory path)"
lg deny   "a -R slug after a column-0 mani comment"  "gh pr create -R o/late --title t --body ok" "" "no checkout of o/late"
# A hub worktree holds no plain repos/<key>: a -R slug resolves to a repos/<key>@* checkout beside
# that path, else the main hub's clone. Both used to fail closed naming no fix. Each case leaves one
# route: widget-hub has no main-hub clone, hw2 has no repos/, and svc@a-junk (no repo) sorts first.
git -C "$LH" add AGENTS.md mani.yaml; git -C "$LH" -c user.email=t@t -c user.name=t commit -qm hub
LHW="$LH/.claude/worktrees/hw"; git -C "$LH" worktree add -q --detach "$LHW" >/dev/null 2>&1
LHW2="$LH/.claude/worktrees/hw2"; git -C "$LH" worktree add -q --detach "$LHW2" >/dev/null 2>&1
mkdir -p "$LHW/repos/svc@a-junk"; git -C "$LC" worktree add -q "$LHW/repos/svc@br" -b br >/dev/null 2>&1
git init -q "$LHW/repos/widget-hub@full"
printf 'body SVC-%s\n' "$X" > "$W/lgwt.md"
lg deny   "hub worktree: -R maps to a gated repos/<key>@* checkout" "gh pr create --repo o/svc --title 'SVC-$X'" "$LHW" "gh pr text: \`SVC-$X\`"
lg deny   "hub worktree: cd into the checkout, -R still read" "cd '$LHW/repos/svc@br' && gh pr create -R o/svc --title t --body-file '$W/lgwt.md'" "$LHW" "gh body file $W/lgwt.md: \`SVC-$X\`"
lg silent "hub worktree: a clean PR to the checkout passes" "gh pr create --repo o/svc --title t --body clean" "$LHW"
lg deny   "hub worktree: a full clone at repos/<key>@*" "gh pr create -R o/widget-hub --title 'SVC-$X'" "$LHW" "gh pr text: \`SVC-$X\`"
lg deny   "hub worktree with no repos/: the main hub's clone" "gh pr create --repo o/svc --title 'SVC-$X'" "$LHW2" "gh pr text: \`SVC-$X\`"
lg deny   "a -R clone checked out nowhere still fails closed" "gh pr create -R o/widget-hub --title t" "$LHW2" "run gh from a checkout of o/widget-hub without -R/--repo"
# Activation: the hooks come from the session-env files Claude Code sources into each Bash call (the
# hook's own env never carries them); without them a hub-clone git op is denied.
lg silent "hooks only in the session-env file count as active" "git commit -m ok"
LGSID=../x; mkdir -p "$LGSH/.claude/x"; cp "$LGB" "$LGSH/.claude/x/sessionstart-hook-1.sh"
lg deny   "a session id that is not a plain name is ignored" "git commit -m ok" "" "\`leak-gate-pre-commit\` (not listed by git hook list)"
unset LGSID
mkdir -p "$LGSE/lgtwo"; printf 'echo noise\nfalse\nexport LGNOISE=1\n' > "$LGSE/lgtwo/sessionstart-hook-1.sh"
cp "$LGB" "$LGSE/lgtwo/sessionstart-hook-2.sh"
LGSID=lgtwo lg silent "the hooks from a later session-env file count as active" "git commit -m ok"
LGPREE=1 LGOFF=1 lg silent "no session-env directory: the hook's own env decides" "git commit -m ok"
# A session env directory whose files cannot be sourced: the queries run in the hook's own
# environment without its GIT_CONFIG_COUNT, KEY and VALUE entries.
mkdir -p "$LGSE/lgbad"; printf 'exit 3\n' > "$LGSE/lgbad/sessionstart-hook-1.sh"
LGPREE=1 LGSID=lgbad lg deny "a session-env file that cannot be sourced counts the hooks as inactive" "git commit -m ok" "" "\`leak-gate-pre-commit\` (not listed by git hook list)"
# Claude Code keeps session-env under $CLAUDE_CONFIG_DIR when it is set, and then not under ~/.claude.
LGCD="$W/lgcfg"; mkdir -p "$LGCD/session-env/lgcd"; cp "$LGB" "$LGCD/session-env/lgcd/sessionstart-hook-1.sh"
CLAUDE_CONFIG_DIR="$LGCD" LGSID=lgcd lg silent "hooks in the session-env file under CLAUDE_CONFIG_DIR count as active" "git commit -m ok"
CLAUDE_CONFIG_DIR="$LGCD" lg deny "with CLAUDE_CONFIG_DIR set, a session-env file under ~/.claude is not read" "git commit -m ok" "" "\`leak-gate-pre-commit\` (not listed by git hook list)"
LGOFF=1 lg deny   "a commit without the hooks active"   "git commit -m ok" "" "\`leak-gate-pre-commit\` (not listed by git hook list)"
LGOFF=1 lg deny   "a push without the hooks active"     "git push" "" "\`leak-gate-pre-push\` (not listed by git hook list)"
LGOFF=1 lg deny   "the inactive deny says how to fix it" "git commit -m ok" "" "check that the rig plugin is enabled and start a new session"
LGOFF=1 lg deny   "the inactive deny names the git it needs" "git commit -m ok" "" "need git 2.54 or later"
LGOFF=1 lg silent "no hooks outside a hub is no deny"   "git commit -m ok" "$W/plain"
git -C "$LC" config hook.leak-gate-pre-commit.enabled false
lg deny   "a hook the clone's config disables"     "git commit -m ok" "" "\`hook.leak-gate-pre-commit.enabled\` (disabled in git config)"
lg deny   "the disabled deny says where to look"   "git commit -m ok" "" "git config --show-origin --get-all hook.<name>.enabled"
git -C "$LC" config --unset hook.leak-gate-pre-commit.enabled
# Without jq the command sed reads decides whether python3 runs at all; the payload arrives on one line.
LGNJ="$W/lg-nojq-bin"; mkdir -p "$LGNJ"; for b in cat dirname sed grep git; do ln -sf "$(command -v $b)" "$LGNJ/"; done
# python3 is linked by its interpreter, not by what PATH resolves: a version-manager shim is a bash script, and this PATH has no bash.
ln -sf "$(python3 -c 'import sys; print(sys.executable)')" "$LGNJ/python3"
lgnj() {  # name cmd: denied with the finding for SVC-$X
  lg_o=$(vgl "$2" "Open the PR" "$LC" | lgpre env PATH="$LGNJ" /bin/sh "$LG"); lg_ok=1
  printf '%s' "$lg_o" | jq -e '.hookSpecificOutput.permissionDecision=="deny"' >/dev/null 2>&1 || lg_ok=0
  printf '%s' "$lg_o" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF -- "gh pr text: \`SVC-$X\`" || lg_ok=0
  lgok "$1"; }
t "leak-gate: the no-jq PATH holds no jq" env PATH="$LGNJ" /bin/sh -c '! command -v jq'
lgnj "without jq a gh pr body ending the command denies" "gh pr create --title t --body SVC-$X"
lgnj "without jq a tab after gh pr still reaches the check" "$(printf 'gh pr\tcreate --title t --body SVC-%s' "$X")"
# No python3 (and no jq: the sed extraction path): deny only a relevant command near a hub.
LGNP=$(lgp "git commit -m x" "$LC" | PATH="$W/nopy" /bin/sh "$LG")
printf '%s' "$LGNP" | jq -e '.hookSpecificOutput.permissionDecisionReason | test("python3 is not on PATH")' >/dev/null 2>&1 \
  && { echo "PASS leak-gate: no python3 denies a commit in a hub clone"; PASS=$((PASS+1)); } \
  || { echo "FAIL leak-gate: no python3 denies a commit in a hub clone"; FAIL=$((FAIL+1)); }
for lgnp in "ls|$LC" "git commit -m x|$W/plain" "echo right; npm run prettier|$LC"; do
  LGNP=$(lgp "${lgnp%%|*}" "${lgnp#*|}" | PATH="$W/nopy" /bin/sh "$LG")
  [ -z "$LGNP" ] && { echo "PASS leak-gate: no python3 stays silent: ${lgnp%%|*}"; PASS=$((PASS+1)); } \
    || { echo "FAIL leak-gate: no python3 stays silent: ${lgnp%%|*}"; FAIL=$((FAIL+1)); }
done
# The hub is looked for above the cwd as given and as its physical path, so a symlink either way denies.
ln -s "$LC" "$W/svclink"
for lgnp in "$W/svclink" "$LH/repos/linked"; do
  LGNP=$(lgp "git commit -m x" "$lgnp" | PATH="$W/nopy" /bin/sh "$LG")
  printf '%s' "$LGNP" | jq -e '.hookSpecificOutput.permissionDecisionReason | test("python3 is not on PATH")' >/dev/null 2>&1 \
    && { echo "PASS leak-gate: no python3 denies from a symlinked cwd: ${lgnp#"$W"/}"; PASS=$((PASS+1)); } \
    || { echo "FAIL leak-gate: no python3 denies from a symlinked cwd: ${lgnp#"$W"/}"; FAIL=$((FAIL+1)); }
done
mkdir -p "$W/stubpy"; printf '#!/bin/sh\nexit 1\n' > "$W/stubpy/python3"; chmod +x "$W/stubpy/python3"
LGCR=$(lgp "git commit -m x" "$W/plain" | PATH="$W/stubpy:$PATH" sh "$LG")
[ -z "$LGCR" ] && { echo "PASS leak-gate: a crashing python3 outside a hub stays silent"; PASS=$((PASS+1)); } \
  || { echo "FAIL leak-gate: a crashing python3 outside a hub stays silent"; FAIL=$((FAIL+1)); }
# A python3 that crashes must not read as a clean check.
LGCR=$(lgp "git commit -m x" "$LC" | PATH="$W/stubpy:$PATH" sh "$LG")
printf '%s' "$LGCR" | jq -e '.hookSpecificOutput.permissionDecisionReason | test("python3 exited non-zero")' >/dev/null 2>&1 \
  && { echo "PASS leak-gate: a crashing python3 denies"; PASS=$((PASS+1)); } \
  || { echo "FAIL leak-gate: a crashing python3 denies"; FAIL=$((FAIL+1)); }
LGNB=$(jq -n --arg c "git commit --no-verify -m 'SVC-$X'" --arg d "$LC" '{tool_name:"Read",cwd:$d,tool_input:{command:$c}}' | sh "$LG")
[ -z "$LGNB" ] && { echo "PASS leak-gate: non-Bash tool passes"; PASS=$((PASS+1)); } \
  || { echo "FAIL leak-gate: non-Bash tool passes"; FAIL=$((FAIL+1)); }
# The call sites: the PreToolUse hook (rig's hooks.json) and the three git hooks (the session-start
# env block), all to the shipped script's path.
lg_ok=1
jq -e --arg c 'sh "${CLAUDE_PLUGIN_ROOT}/tools/leak-gate.sh"' \
  '[.hooks.PreToolUse[] | select(.matcher=="Bash") | .hooks[].command] | map(select(. == $c)) | length == 1' ../../hooks/hooks.json >/dev/null 2>&1 || lg_ok=0
for lgev in pre-commit commit-msg pre-push; do
  sshas "$W/ss-wired.vars" "hook.leak-gate-$lgev.command" "sh '$SSR/tools/leak-gate.sh' --git $lgev" || lg_ok=0
  sshas "$W/ss-wired.vars" "hook.leak-gate-$lgev.event" "$lgev" || lg_ok=0
done
[ -f ../leak-gate.sh ] || lg_ok=0
lgok "wired by the plugin: PreToolUse in hooks.json and session-start env git hooks to tools/leak-gate.sh"

# --- leak-gate --tree ---
# Tree mode: a whole product tree, sitting in no hub, checked against the fixture hub LH's rules and
# a denylist of invented terms. Each case plants on a clean base, runs the gate on the whole tree
# and lgtreset drops what it planted; a case that plants an ignored file removes it itself. Hub-shaped
# values are assembled as above. lgt mirrors lgx: block is exit 1 with the finding on stderr, pass
# is exit 0 with no report, err is exit 2 with its cause; LGTW wraps the call (no python3, a stub).
LT="$W/lt"; LTO="$W/lt-out"; LTD="$W/lt-deny"; LTE="$W/lt-deny-empty"
mkdir -p "$LTO" "$W/lt-nogit" "$W/stub3"; printf 'Brightmoor kept outside\n' > "$LTO/f.txt"
printf '# invented terms\n\n  Quillon Varga  \n   # an indented comment\nBrightmoor\nintra.brightmoor.test\nq.varga@brightmoor.test\n@corp-fixture.test\n' > "$LTD"
printf '# only comments\n\n   \n  # and blanks\n' > "$LTE"
printf '#!/bin/sh\nexit 3\n' > "$W/stub3/python3"; chmod +x "$W/stub3/python3"
git init -q "$LT"; printf 'ignored.txt\n*.log\ncache/\n' > "$LT/.gitignore"; printf 'A product tree.\n' > "$LT/README.md"
git -C "$LT" add -A; git -C "$LT" -c user.email=t@t -c user.name=t commit -qm base; LTB=$(git -C "$LT" rev-parse HEAD)
LTA=(--tree "$LT" --hub "$LH" --deny "$LTD")
lgt() {  # want(block|pass|err) name text-stderr-carries args...
  local want="$1" name="$2" text="$3" rc; shift 3
  lg_e=$( ( export "${LGH[@]}"; ${LGTW:-} /bin/sh "$LG" "$@" ) 2>&1 >/dev/null </dev/null); rc=$?; lg_ok=1
  case "$want" in
    block) [ "$rc" -eq 1 ] && printf '%s' "$lg_e" | grep -q '^Leak gate' \
             && printf '%s' "$lg_e" | grep -qF -- "$text" || lg_ok=0 ;;
    pass) [ "$rc" -eq 0 ] && ! printf '%s' "$lg_e" | grep -q 'Leak gate' || lg_ok=0 ;;
    err) [ "$rc" -eq 2 ] && printf '%s' "$lg_e" | grep -qF -- "$text" || lg_ok=0 ;;
  esac
  lgok "tree: $name"; }
lgtp() { mkdir -p "$(dirname "$LT/$1")"; printf '%b' "$2" > "$LT/$1"; git -C "$LT" add -- "$1"; }  # path content: tracked
lgtreset() { git -C "$LT" reset -q --hard "$LTB"; git -C "$LT" clean -qfd; }
lgstub3() { local PATH="$W/stub3:$PATH"; "$@"; }
lgt pass  "a clean tree passes"                       "" "${LTA[@]}"
lgtp hub.md "one\nper SVC-$X here\nsee svc:SVC-1234\nin specs/repo-docs/svc/tasks\nmoved from acme-hub\nat /$U/$LGU/x\n"
lgt block "a 12-hex hub ID, with file:line"          "hub.md:2: \`SVC-$X\` (hub ID)" "${LTA[@]}"
lgt block "a repo-key-qualified task ref"            "hub.md:3: \`svc:SVC-1234\` (hub task ref)" "${LTA[@]}"
lgt block "a concrete hub specs/ path"               "hub.md:4: \`specs/repo-docs/svc/tasks\` (hub specs/ path)" "${LTA[@]}"
lgt block "the hub name"                             "hub.md:5: \`acme-hub\` (hub name)" "${LTA[@]}"
lgt block "the user's home path"                     "hub.md:6: \`/$U/$LGU\` (home-directory path)" "${LTA[@]}"
lgt block "hub rules run without --deny"             "hub.md:2: \`SVC-$X\` (hub ID)" --tree "$LT" --hub "$LH"
lgtreset
lgtp "notes-SVC-$X.md" ""
lgt block "a hub ID in a file path"                  "path notes-SVC-$X.md: \`SVC-$X\` (hub ID)" "${LTA[@]}"
lgtreset
lgtp people.md "Quillon Varga wrote the draft\nit went to Brightmoor last week\nserved from intra.brightmoor.test\nmail q.varga@brightmoor.test, then wait\nBRIGHTMOOR in capitals\nthanks, quillon varga\n"
lgt block "a denylisted name at the start of a line" "people.md:1: \`Quillon Varga\` (denylisted term)" "${LTA[@]}"
lgt block "a denylisted employer mid-line"           "people.md:2: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
lgt block "a denylisted host at the end of a line"   "people.md:3: \`intra.brightmoor.test\` (denylisted term)" "${LTA[@]}"
lgt block "a denylisted email mid-line"              "people.md:4: \`q.varga@brightmoor.test\` (denylisted term)" "${LTA[@]}"
lgt block "a denylisted term in another case"        "people.md:5: \`BRIGHTMOOR\` (denylisted term)" "${LTA[@]}"
lgt block "a lowercase name at the end of a line"    "people.md:6: \`quillon varga\` (denylisted term)" "${LTA[@]}"
lgt pass  "hub rules alone do not read the denylist terms" "" --tree "$LT" --hub "$LH"
lgtreset
lgtp esc.md 'x\\nBrightmoor\n'
lgt block "a \\n escape before a term reads as a space" "esc.md:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
lgtp escr.sh 'x\\rBrightmoor\n'
lgt block "a \\r escape before a term reads as a space" "escr.sh:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
lgtreset
lgtp drafts/Brightmoor-plan.md "plan\n"
lgt block "a denylisted term in a file path"         "path drafts/Brightmoor-plan.md: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
lgtreset
lgtp "q.varga@brightmoor.test.txt" ""
lgt block "a denylisted email as a file name"        "path q.varga@brightmoor.test.txt: \`q.varga@brightmoor.test\` (denylisted term)" "${LTA[@]}"
lgtreset
printf 'draft for Brightmoor\n' > "$LT/draft.txt"
lgt block "an untracked, unignored file is read"     "draft.txt:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
printf 'draft for Brightmoor\n' > "$LT/draft.txt"
LGTW="env GIT_WORK_TREE=$W/lt-nogit" lgt block "GIT_WORK_TREE in the environment is not followed" "draft.txt:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
lgtreset
printf 'Brightmoor\n' > "$LT/kept.log"; git -C "$LT" add -f kept.log
lgt block "a tracked file .gitignore matches is read" "kept.log:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
LGTW="env GIT_INDEX_FILE=$W/lt-noindex" lgt block "GIT_INDEX_FILE in the environment is not followed" "kept.log:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
LGTW="env GIT_DIR=$W/plain/.git" lgt block "GIT_DIR in the environment is not followed" "kept.log:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
lgtreset
printf 'Brightmoor\n' > "$LT/ignored.txt"
lgt block "an ignored file is read"                 "ignored.txt:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
lgt pass  "--exclude-standard leaves an ignored file unread" "" "${LTA[@]}" --exclude-standard
lgt err   "--exclude-standard given twice"          "usage:" "${LTA[@]}" --exclude-standard --exclude-standard
rm "$LT/ignored.txt"; mkdir -p "$LT/cache"; printf 'Brightmoor\n' > "$LT/cache/f.txt"
lgt block "a file in an ignored directory is read"  "cache/f.txt:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
rm -r "$LT/cache"
printf 'Quillon Varga\n' >> "$LT/README.md"
lgt block "content is read from the working tree"    "README.md:2: \`Quillon Varga\` (denylisted term)" "${LTA[@]}"
lgtreset
lgtp bin.dat 'b\0000\0377Brightmoor\n'
lgt block "a binary file is read as text"            "bin.dat:1: \`Brightmoor\` (denylisted term)" "${LTA[@]}"
lgtreset
ln -s "$LTO/f.txt" "$LT/link.txt"; git -C "$LT" add link.txt
lgt block "a symlink that resolves outside the tree" "link.txt: \`$LTO/f.txt\` (symlink target outside the tree)" "${LTA[@]}"
lgtreset
ln -s "/$U/$LGU/notes" "$LT/homelink"
lgt block "a symlink's target text is read"          "symlink homelink: \`/$U/$LGU\` (home-directory path)" "${LTA[@]}"
lgtreset
lgtp esc/f.txt "clean\n"; rm -rf "$LT/esc"; ln -s "$LTO" "$LT/esc"
lgt block "a path through a symlinked directory escapes" "esc/f.txt: \`$(cd "$LTO" && pwd -P)/f.txt\` (path escapes the tree)" "${LTA[@]}"
lgtreset
lgtp layout.md "Generic layout: specs/repo-docs/<key>/ and specs/system/decisions/ and specs/backlog.md\n"
lgt pass  "generic layout paths pass"                "" "${LTA[@]}"
lgtreset
lgtp prose.md "The hub keeps its own records.\n"
lgt pass  "the word hub does not warn"               "" "${LTA[@]}"
lgtreset
lgtp words.md "xbrightmoor and Brightmoors and Quillon Vargas\n"
lgt pass  "a term inside a longer word passes"       "" "${LTA[@]}"
lgtreset
lgtp wrap.md "drafted by Quillon\nVarga last week\n"
lgt block "a two-word term wrapped across lines"     "wrap.md:1: \`Quillon Varga\` (denylisted term)" "${LTA[@]}"
lgtreset
lgtp wrap.sh "# drafted by Quillon\n# Varga last week\n"
lgt block "a two-word term wrapped across # comment lines" "wrap.sh:1: \`Quillon # Varga\` (denylisted term)" "${LTA[@]}"
lgtreset
lgtp wrap2.sh "# drafted by Quillon\n#\n# Varga last week\n"
lgt block "a two-word term split by an empty # line"  "wrap2.sh:1: \`Quillon # # Varga\` (denylisted term)" "${LTA[@]}"
lgtreset
lgtp mail.md "write to bob@corp-fixture.test today\n"
lgt block "a term with a non-letter edge inside a longer token" "mail.md:1: \`@corp-fixture.test\` (denylisted term)" "${LTA[@]}"
lgtreset
git init -q "$LT/nested"; printf 'Brightmoor\n' > "$LT/nested/f.txt"
lgt block "an untracked nested repository is a finding" "nested/: \`nested/\` (a listed directory, not read)" "${LTA[@]}"
rm -rf "$LT/nested"; lgtreset
lgtp gone-Brightmoor.md "clean\n"; git -C "$LT" -c user.email=t@t -c user.name=t commit -qm gone; rm "$LT/gone-Brightmoor.md"
lgt pass  "a tracked file absent from the working tree is skipped" "" "${LTA[@]}"
lgtreset
ln -s README.md "$LT/inlink"
lgt pass  "a symlink inside the tree passes"         "" "${LTA[@]}"
lgtreset
lgt err   "--hub that is no hub root"                "is not a hub root" --tree "$LT" --hub "$LH/specs/epics" --deny "$LTD"
lgt err   "a missing --deny file"                    "cannot be read" --tree "$LT" --hub "$LH" --deny "$W/lt-nosuch"
lgt err   "a --deny file of comments and blanks"     "holds no terms" --tree "$LT" --hub "$LH" --deny "$LTE"
printf 'Quillon Varga\nBrightmoor   # employer\n' > "$W/lt-deny-inline"
lgt err   "a --deny term with a comment after it"     "line 2 holds whitespace then #" --tree "$LT" --hub "$LH" --deny "$W/lt-deny-inline"
lgt err   "no --hub"                                 "usage:" --tree "$LT"
lgtcwd="$PWD"; cd "$LT"
lgt err   "an empty --tree, which git -C reads as the cwd" "usage:" --tree "" --hub "$LH" --deny "$LTD"
cd "$lgtcwd"
lgt err   "a directory that is no git work tree"     "git ls-files" --tree "$W/lt-nogit" --hub "$LH"
git init -q "$W/lt-empty"
lgt err   "a tree git lists no file in"              "lists no files" --tree "$W/lt-empty" --hub "$LH" --deny "$LTD"
LGTW=lgnopy lgt err "no python3"                     "python3 is not on PATH" "${LTA[@]}"
LGTW=lgstub3 lgt err "a python3 exiting 3"           "python3 exited 3" "${LTA[@]}"
lgtp locked.txt "clean\n"; chmod 000 "$LT/locked.txt"
lgt err   "a file that cannot be read is an error, not a finding" "PermissionError" "${LTA[@]}"
chmod 644 "$LT/locked.txt"; lgtreset

# --- base-commit-guard: change commits never sit on a shared base ---
# A fixture hub and a clone under its repos/, each with an origin and the guard as a config-based
# pre-commit hook; every case is a real commit. Needs the hook-running git probed above ($GPX).
BG="$(cd .. && pwd)/base-commit-guard.sh"
bghook() { git -C "$1" config hook.base-commit-guard.event pre-commit; git -C "$1" config hook.base-commit-guard.command "sh '$BG'"; }
bghub() { git init -q -b main "$1"; printf '## Hub Settings\n- **Hub structure version:** 1.0\n' > "$1/AGENTS.md"
  printf 'repos/*\n' > "$1/.gitignore"; mkdir -p "$1/specs/repo-docs/svc/tasks/T-aaaaaaaaaaaa" "$1/repos"
  echo x > "$1/specs/repo-docs/svc/tasks/T-aaaaaaaaaaaa/summary.md"; echo m > "$1/mani.yaml"
  git -C "$1" add -A && (cd "$1" && gcm commit -qm base); }
BGH="$W/bg-hub"; BGO="$W/bg-hub-origin.git"; git init -q --bare -b main "$BGO"; bghub "$BGH"
git -C "$BGH" remote add origin "$BGO"; git -C "$BGH" push -q -u origin main; git -C "$BGH" remote set-head origin main
BGCO="$W/bg-svc-origin.git"; git init -q --bare -b main "$BGCO"; BGS="$W/bg-seed"; git init -q -b main "$BGS"
echo f > "$BGS/f"; git -C "$BGS" add -A && (cd "$BGS" && gcm commit -qm base) && git -C "$BGS" push -q "$BGCO" main
BGC="$BGH/repos/svc"; git clone -q "$BGCO" "$BGC"; BGP="$W/bg-plain"; git clone -q "$BGCO" "$BGP"
BGN="$W/bg-hub-no-origin"; bghub "$BGN"
for bgt in "$BGH" "$BGC" "$BGP" "$BGN"; do bghook "$bgt"; done
# $1 name, $2 pass|refuse, $3 text a refusal's stderr must carry, $4 the tree; the rest runs in it.
bgcase() { local n="$1" want="$2" txt="$3" d="$4" err rc; shift 4
  [ -n "$GPX" ] || return 0
  err=$( (cd "$d" && eval "$*") 2>&1 >/dev/null ); rc=$?
  if { [ "$want" = pass ] && [ "$rc" = 0 ]; } \
     || { [ "$want" = refuse ] && [ "$rc" != 0 ] && printf '%s' "$err" | grep -qF -- "$txt"; }; then
    echo "PASS $n"; PASS=$((PASS+1)); else echo "FAIL $n (rc $rc: $err)"; FAIL=$((FAIL+1)); fi
  git -C "$d" reset -q --hard; git -C "$d" clean -qfd; }
bgcase "base-commit-guard: a non-bookkeeping path on the hub base refuses" refuse "1 staged path(s) that are not bookkeeping" "$BGH" \
  'echo y >> AGENTS.md; git add -A && gcm commit -qm x'
bgcase "base-commit-guard: a mixed commit on the hub base refuses, counting only the other path" refuse "1 staged path(s) that are not bookkeeping:" "$BGH" \
  'echo y >> mani.yaml; echo y >> specs/repo-docs/svc/tasks/T-aaaaaaaaaaaa/summary.md; gcm commit -qam x'
bgcase "base-commit-guard: every bookkeeping path class commits on the hub base" pass "" "$BGH" \
  'mkdir -p specs/system/gotchas specs/system/decisions specs/features/F specs/repo-docs/svc/architecture/decisions specs/repo-docs/svc/architecture/gotchas specs/repo-docs/svc/loop-telemetry
   for p in specs/backlog.md specs/registry.md specs/system/gotchas/g.md specs/system/decisions/d.md specs/features/F/feature.md specs/repo-docs/svc/registry.md specs/repo-docs/svc/tasks/T-aaaaaaaaaaaa/summary.md specs/repo-docs/svc/architecture/decisions/d.md specs/repo-docs/svc/architecture/gotchas/g.md specs/repo-docs/svc/loop-telemetry/index.md; do echo y >> $p; done
   git add -A && gcm commit -qm x'
bgcase "base-commit-guard: near-miss hub paths are not bookkeeping" refuse "4 staged path(s) that are not bookkeeping" "$BGH" \
  'mkdir -p specs/system specs/repo-docs/svc/architecture specs/workflows
   for p in specs/system/glossary.md specs/repo-docs/svc/registry.txt specs/repo-docs/svc/architecture/overview.md specs/workflows/tasks; do echo y >> $p; done
   git add -A && gcm commit -qm x'
bgcase "base-commit-guard: a tier guide or a file loose in tasks/ or features/ is not bookkeeping" refuse "6 staged path(s) that are not bookkeeping" "$BGH" \
  'mkdir -p specs/features/F specs/system/gotchas
   for p in specs/repo-docs/svc/AGENTS.md specs/repo-docs/svc/tasks/AGENTS.md specs/repo-docs/svc/tasks/stray.md specs/features/F/CLAUDE.md specs/features/loose.md specs/system/gotchas/AGENTS.md; do echo y >> $p; done
   git add -A && gcm commit -qm x'
bgcase "base-commit-guard: an empty commit on the hub base passes" pass "" "$BGH" 'gcm commit -q --allow-empty -m x'
BGHW="$BGH/.claude/worktrees/t"; git -C "$BGH" worktree add -q --detach "$BGHW" origin/main
bgcase "base-commit-guard: a change commit in a detached hub worktree passes" pass "" "$BGHW" \
  'echo y >> AGENTS.md; gcm commit -qam x'
git -C "$BGH" worktree remove --force "$BGHW"
bgcase "base-commit-guard: any path on a clone base refuses" refuse "1 staged path(s):" "$BGC" 'echo y >> f; gcm commit -qam x'
bgcase "base-commit-guard: a clone has no bookkeeping paths" refuse "1 staged path(s):" "$BGC" \
  'mkdir -p specs; echo y > specs/backlog.md; git add -A && gcm commit -qm x'
bgcase "base-commit-guard: a task branch in a clone passes" pass "" "$BGC" \
  'git checkout -q -b task && echo y >> f && gcm commit -qam x && git checkout -q main'
BGCW="$BGH/repos/svc@t"; git -C "$BGC" worktree add -q --detach "$BGCW" origin/main
bgcase "base-commit-guard: a change commit in a detached clone worktree passes" pass "" "$BGCW" \
  'echo y >> f; gcm commit -qam x'
bgcase "base-commit-guard: fast-forwarding the clone base to the worktree's commit runs no hook" pass "" "$BGC" \
  'git merge -q --ff-only "$(git -C "$BGCW" rev-parse HEAD)" && [ "$(git rev-parse HEAD)" = "$(git -C "$BGCW" rev-parse HEAD)" ] \
   && [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]'
git -C "$BGC" worktree remove --force "$BGCW"
# A merge concluded by hand stages the incoming side's paths; merges are outside the guard.
bgcase "base-commit-guard: a conflicted merge concluded on the clone base passes" pass "" "$BGC" \
  '{ git checkout -q -b m1 && echo one > f && gcm commit -qam m1 && git checkout -q -b m2 origin/main && echo two > f && gcm commit -qam m2 \
   && git checkout -q main && git merge -q --ff-only m1 && ! gcm merge -q m2 >/dev/null 2>&1 && echo both > f && git add f && gcm commit -q --no-edit \
   && [ "$(git rev-list --count --merges origin/main..HEAD)" = 1 ]; }; rc=$?; git merge --abort 2>/dev/null; git checkout -q -f main; exit $rc'
bgcase "base-commit-guard: a branch named MERGE_HEAD is not a merge in progress" refuse "1 staged path(s):" "$BGC" \
  'git branch -q MERGE_HEAD || exit 0; echo y >> f; gcm commit -qam x; rc=$?; git branch -q -D MERGE_HEAD; exit $rc'
bgcase "base-commit-guard: an unset origin/HEAD refuses with the fix" refuse "remote set-head origin -a" "$BGC" \
  'git remote set-head origin -d; echo y >> f; gcm commit -qam x; rc=$?; git remote set-head origin main; exit $rc'
# With origin/HEAD unset only the linked-worktree rule can pass a commit on a named branch.
BGCB="$BGH/repos/svc@b"; git -C "$BGC" worktree add -q -b wtb "$BGCB" origin/main
bgcase "base-commit-guard: a linked worktree passes before the base is ever named" pass "" "$BGCB" \
  'git remote set-head origin -d; echo y >> f; gcm commit -qam x; rc=$?; git remote set-head origin main; exit $rc'
git -C "$BGC" worktree remove --force "$BGCB"
# A git whose `diff --cached` fails: an unreadable index must refuse, never read as nothing staged.
# The script is run directly: git puts its own exec path first for a hook, past any stub.
BGB="$W/bg-bin"; mkdir -p "$BGB"; BGRG="$(command -v git)"
printf '#!/bin/sh\ncase " $* " in *" diff --cached "*) exit 128 ;; esac\nexec "%s" "$@"\n' "$BGRG" > "$BGB/git"; chmod +x "$BGB/git"
bgcase "base-commit-guard: staged paths that cannot be read refuse" refuse "git diff --cached exited 128" "$BGC" \
  'echo y >> f; git add f; PATH="$BGB:$PATH" sh "$BG"'
BGB2="$W/bg-bin2"; mkdir -p "$BGB2"
printf '#!/bin/sh\ncase " $* " in *" --name-only "*) exit 128 ;; esac\nexec "%s" "$@"\n' "$BGRG" > "$BGB2/git"; chmod +x "$BGB2/git"
bgcase "base-commit-guard: a path list that fails after the index was seen to differ refuses" refuse "git diff --cached --name-only failed" "$BGC" \
  'echo y >> f; git add f; PATH="$BGB2:$PATH" sh "$BG"'
BGB3="$W/bg-bin3"; mkdir -p "$BGB3"
printf '#!/bin/sh\ncase " $* " in *" --name-only "*) exit 0 ;; esac\nexec "%s" "$@"\n' "$BGRG" > "$BGB3/git"; chmod +x "$BGB3/git"
bgcase "base-commit-guard: an empty path list for an index that differs refuses" refuse "path list came back empty" "$BGC" \
  'echo y >> f; git add f; PATH="$BGB3:$PATH" sh "$BG"'
# Rename detection would list only the bookkeeping destination of a file moved out of mani.yaml.
bgcase "base-commit-guard: a rename onto a bookkeeping path still counts its source" refuse "1 staged path(s) that are not bookkeeping" "$BGH" \
  'mkdir -p specs/system/gotchas && git mv mani.yaml specs/system/gotchas/moved.md && gcm commit -qm x'
# core.quotePath off: a non-ASCII bookkeeping path reads as itself; a path git must still quote does not.
bgcase "base-commit-guard: a non-ASCII bookkeeping path commits on the hub base" pass "" "$BGH" \
  'mkdir -p specs/features/F; echo y > "specs/features/F/$(printf "\303\274").md"; git add -A && gcm commit -qm x'
bgcase "base-commit-guard: a path git must quote is not bookkeeping" refuse "1 staged path(s) that are not bookkeeping" "$BGH" \
  'mkdir -p specs/features/F; echo y > "specs/features/F/a\"b.md"; git add -A && gcm commit -qm x'
bgcase "base-commit-guard: a hub refusal names the hub worktree location" refuse "/.claude/worktrees/<task-slug>\" origin/main" "$BGH" \
  'echo y >> AGENTS.md; gcm commit -qam x'
bgcase "base-commit-guard: a clone refusal names the worktree beside the clone" refuse "/repos/svc@<task-slug>\" origin/main" "$BGC" \
  'echo y >> f; gcm commit -qam x'
t  "base-commit-guard: its worktree locations are the ones mechanics/hub.md names" \
   sh -c "grep -qF '<repo-key>@<slug>' ../../mechanics/hub.md && grep -qF '.claude/worktrees/<slug>' ../../mechanics/hub.md"
bgcase "base-commit-guard: a tag named like the base does not hide the base branch" refuse "1 staged path(s):" "$BGC" \
  'git tag main || exit 0; echo y >> f; gcm commit -qam x; rc=$?; git tag -d main >/dev/null; exit $rc'
bgcase "base-commit-guard: a local branch named origin/main does not hide the base branch" refuse "1 staged path(s):" "$BGC" \
  'git branch -q origin/main || exit 0; echo y >> f; gcm commit -qam x; rc=$?; git branch -q -D origin/main; exit $rc'
bgcase "base-commit-guard: an origin/HEAD pointing outside origin refuses with the fix" refuse "remote set-head origin -a" "$BGC" \
  'git symbolic-ref refs/remotes/origin/HEAD refs/remotes/upstream/main || exit 0; echo y >> f; gcm commit -qam x; rc=$?; git remote set-head origin main; exit $rc'
# With origin/HEAD unset only the detached-HEAD rule can pass a commit in a main worktree.
bgcase "base-commit-guard: a detached HEAD in a main worktree passes" pass "" "$BGC" \
  'git checkout -q --detach && git remote set-head origin -d; echo y >> f; gcm commit -qam x; rc=$?; git remote set-head origin main; git checkout -q -f main; exit $rc'
bgcase "base-commit-guard: a refusal lists five paths and counts the rest" refuse "… and 2 more" "$BGC" \
  'for p in 1 2 3 4 5 6 7; do echo y > n$p; done; git add -A; e=$(gcm commit -qm x 2>&1); rc=$?; printf "%s\n" "$e" >&2
   printf "%s\n" "$e" | grep -q "^  n5$" && ! printf "%s\n" "$e" | grep -q "^  n6$" || exit 0; exit $rc'
bgcase "base-commit-guard: a repo outside any hub passes on its base" pass "" "$BGP" 'echo y >> f; gcm commit -qam x'
# Under a hub but outside its repos/: not a clone the hub manages.
BGX="$BGH/tools-x"; git clone -q "$BGCO" "$BGX"; bghook "$BGX"
bgcase "base-commit-guard: a repo under a hub but outside repos/ passes on its base" pass "" "$BGX" 'echo y >> f; gcm commit -qam x'
bgcase "base-commit-guard: a hub with no origin passes" pass "" "$BGN" 'echo y >> AGENTS.md; gcm commit -qam x'
# The call site: the pre-commit hook in the session-start env block, to the shipped script's path.
bg_ok=1
sshas "$W/ss-wired.vars" hook.base-commit-guard.command "sh '$SSR/tools/base-commit-guard.sh'" || bg_ok=0
sshas "$W/ss-wired.vars" hook.base-commit-guard.event pre-commit || bg_ok=0
[ "$(git -C .. ls-files -s -- base-commit-guard.sh | cut -d' ' -f1)" = 100755 ] || bg_ok=0
t  "base-commit-guard: wired by session-start.sh as a pre-commit hook, script tracked 100755" test "$bg_ok" -eq 1

# --- restatement-check: a reworded phrase is refused while a copy of it still stands ---
# One fixture repo with the check as a config-based pre-commit hook; a case is a real commit
# unless it runs a script directly. Each family of files has its own vocabulary, so a case's
# phrases meet no other family's text. Needs the hook-running git probed above ($GPX).
RS="$(cd .. && pwd)/restatement-check.sh"; RSP="$(cd .. && pwd)/restatement-check.py"
rshook() { git -C "$1" config hook.restatement-check.event pre-commit; git -C "$1" config hook.restatement-check.command "sh '$RS'"; }
rssub() { sed "s|$2|$3|" "$1" > "$1.rs" && mv "$1.rs" "$1"; }
RSR="$W/rs-repo"; git init -q -b main "$RSR"; mkdir -p "$RSR/src" "$RSR/docs" "$RSR/assets"
# gate: one phrase in two doc comments and a line comment, so a fix of the two leaves the third.
printf 'object Codecs {\n  /** Decodes one stored row.\n    * Its remarks are\n    * on a config the gate accepts. Reading is lenient and writing is strict.\n    */\n  val x = 1\n}\n' > "$RSR/src/Codecs.scala"
printf '  /** Remarks on a config the write gate accepts: one that is legal and odd. */\n  val y = 2\n' > "$RSR/src/Model.scala"
printf 'object SetTool {\n  def run(): Unit = {\n    // left are the remarks on a config the gate accepts.\n  }\n}\n' > "$RSR/src/SetTool.scala"
# curve: copies split across a line break and across a comment leader.
printf '  // The factor is neutral below the evidence threshold.\n' > "$RSR/src/Curve.scala"
printf '# Guide\n\nScores are scaled by a frequency factor. Operators should know that the factor is neutral\nbelow the evidence threshold, so a new source is not penalised.\n' > "$RSR/docs/guide.md"
printf '  /** The factor is neutral\n    * below the evidence threshold.\n    */\n' > "$RSR/src/CurveDoc.scala"
# twice: the copy is in the edited file.
printf '// Retries stop after the third failed attempt.\nval a = 1\nval b = 2\nval c = 3\nval d = 4\nval e = 5\nval f = 6\nval g = 7\n// Callers rely on this: retries stop after the third failed attempt.\n' > "$RSR/src/Twice.scala"
# upload: a string literal, its copy in a doc in another case.
printf '    desc = "Uploads are unbounded when the queue is full.",\n' > "$RSR/src/GetTool.scala"
printf '## Uploads Are Unbounded When The Queue Is Full\n' > "$RSR/docs/api.md"
# flow, calc: code is not prose, beside a string or alone.
for rsf in Flow Flow2; do printf '  check("queue full") then drain buffer flush\n' > "$RSR/src/$rsf.scala"; done
for rsf in Calc Calc2; do printf '  val total = count + offset * scale\n' > "$RSR/src/$rsf.scala"; done
# cache: a longer word that starts with the removed one. frame: a copy inside a binary file.
printf '// The cache evicts idle entries after one hour.\n' > "$RSR/src/Cache.scala"
printf 'The cache evicts idleness entries after one hour.\n' > "$RSR/docs/long.md"
printf '// Payload frames are zstd compressed before upload.\n' > "$RSR/src/Frame.scala"
printf 'Payload frames are zstd compressed before upload.\0\0\001\002\n' > "$RSR/assets/blob.bin"
# note: a short line deleted outright. rate: a word dropped from a line that stays.
printf '// The limit is advisory.\n// Callers ignore it.\nval n = 1\n' > "$RSR/src/Note.scala"
printf 'The limit is advisory. Callers ignore it.\n' > "$RSR/docs/note.md"
printf '// The limiter always rejects bursts above the quota.\n' > "$RSR/src/Rate.scala"
printf 'The limiter always rejects bursts above the quota.\n' > "$RSR/docs/rate.md"
# span: the longest run that yields a phrase. tiny, cold, two: the phrase size rules.
printf '// Sessions expire after ten idle minutes of silence.\n' > "$RSR/src/Span.scala"
printf 'Sessions expire after ten idle minutes of silence.\n' > "$RSR/docs/span.md"
printf '// It is on all day.\n' > "$RSR/src/Tiny.scala"; printf 'It is on all day.\n' > "$RSR/docs/tiny.md"
printf '// It is warm at ten.\n' > "$RSR/src/One.scala"; printf 'It is warm at ten.\n' > "$RSR/docs/one.md"
printf '// It is cold at noon.\n' > "$RSR/src/Cold.scala"; printf 'It is cold at noon.\n' > "$RSR/docs/cold.md"
printf 'val q = 1\n// Always retries.\nval r = 2\n' > "$RSR/src/Two.scala"; printf 'Always retries.\n' > "$RSR/docs/two.md"
printf 'val s = 1\n// Never caches tokens.\nval u = 2\n' > "$RSR/src/Three.scala"; printf 'Never caches tokens.\n' > "$RSR/docs/three.md"
# hyph, under, pg, num: what a word is.
printf '// Uses a well-known retry budget here.\n' > "$RSR/src/Hyph.scala"; printf 'Uses a well known retry budget here.\n' > "$RSR/docs/hyph.md"
printf '// The max_retries cap applies per host.\n' > "$RSR/src/Under.scala"; printf 'The max retries cap applies per host.\n' > "$RSR/docs/under.md"
printf '// Runs on pg17 workers by default.\n' > "$RSR/src/Pg.scala"; printf 'Runs on pg17 workers by default.\n' > "$RSR/docs/pg.md"
printf '// Keeps 30 daily rollups per shard.\n' > "$RSR/src/Num.scala"; printf 'Keeps 30 daily rollups per shard.\n' > "$RSR/docs/num.md"
# tags, link, quote: which strings are prose, and where a comment starts beside them.
printf '  tag("alpha"), tag("bravo"), tag("charlie"), tag("delta")\n' > "$RSR/src/Tags.scala"; printf 'alpha bravo charlie delta\n' > "$RSR/docs/tags.md"
printf '  val hint = "see the manual // then rerun the importer again"\n' > "$RSR/src/Link.scala"
printf 'See the manual, then rerun the importer again.\n' > "$RSR/docs/link.md"
printf '  val p = 1 // rollouts use "the canary pool" by default\n' > "$RSR/src/Quote.scala"
printf 'Rollouts use the canary pool by default.\nOnly the canary pool rollouts.\n' > "$RSR/docs/quote.md"
# attr, def, inc, deref: a # or * that starts code, not a comment.
for rsf in Attr Attr2; do printf '#[derive(Debug, Clone)]\nstruct Probe;\n' > "$RSR/src/$rsf.rs"; done
for rsf in Def Def2; do printf '#define BUFFER_SIZE_LIMIT 4096\n' > "$RSR/src/$rsf.c"; done
for rsf in Inc Inc2; do printf '#include <net/socket_pool.h>\n' > "$RSR/src/$rsf.c"; done
for rsf in Deref Deref2; do printf '  *retry_budget = remaining_tokens;\n' > "$RSR/src/$rsf.c"; done
# janitor: a copy on a line longer than a refusal shows. strasse: a word lower() keeps non-ASCII.
printf '// The janitor sweeps stale locks hourly.\n' > "$RSR/src/Janitor.scala"
{ printf 'The janitor sweeps stale locks hourly.'; rsi=0; while [ "$rsi" -lt 40 ]; do printf ' filler'; rsi=$((rsi+1)); done; printf ' TAILWORD\n'; } > "$RSR/docs/janitor.md"
printf '// Die Straße endet hier oben.\n' > "$RSR/src/Strasse.scala"; printf 'Die Straße endet hier oben.\n' > "$RSR/docs/strasse.md"
# aerger: the copy differs in the case of a non-ASCII letter of the phrase's longest word.
printf '// Die Ärgernisse enden hier oben.\n' > "$RSR/src/Aerger.scala"; printf 'DIE ÄRGERNISSE ENDEN HIER OBEN.\n' > "$RSR/docs/aerger.md"
# push: added lines that repeat their context, which the word diff can read as a drop.
printf 'Push the tag.\nPush the tag.\nUpdate the docs.\n' > "$RSR/docs/push.md"; cp "$RSR/docs/push.md" "$RSR/docs/push2.md"
printf 'Push the tag.\nPush the tag.\nUpdate the docs.\n\n' > "$RSR/docs/push3.md"
# swap: the same words in another order, which says something else.
for rsf in swap swap2; do printf 'Retries back off slowly, then quickly.\n' > "$RSR/docs/$rsf.md"; done
# solo: the removed word is the phrase's longest and stands nowhere else.
printf '// The hub decommissions old nodes at dusk.\n' > "$RSR/src/Solo.scala"
# rec: records listed in .restatement-ignore — a directory, a glob that crosses / and carries
# trailing blanks, a path with a bracket written as the header says — beside a live doc and the
# code that holds the sentence.
mkdir -p "$RSR/rec/notes" "$RSR/rec/deep"
for rsf in src/Sweep.scala docs/sweep.md rec/notes/log.md rec/frozen.txt rec/deep/old.txt 'rec/br[1].md'; do
  case "$rsf" in *.scala) rsl='// ' ;; *) rsl='' ;; esac; printf '%sThe sweeper purges orphaned blobs weekly.\n' "$rsl" > "$RSR/$rsf"
done
printf 'rec/notes/\nrec/*.txt  \nrec/br[[]1].md\n' > "$RSR/.restatement-ignore"
# nonl: no newline at the end of the file, the reworded word last.
printf 'Backups rotate after eleven full cycles' > "$RSR/docs/nonl.md"; printf 'Backups rotate after eleven full cycles.\n' > "$RSR/docs/nonl2.md"
# lead: one sentence under each comment form that is prose (1-8, 14, 15) and each that is not
# (9-13).
rsn=0
for rsl in '// @' '# @' '/* @ */' ' * @' '<!-- @ -->' '-- @' 'val k = 1 // @' 'k=1 # @' '  --@ \' 'x=y# @' 'x=y #@' 'x=y// @' 'x=y //@' '/// @' '## @'; do
  rsn=$((rsn+1)); printf '%s\n' "${rsl/@/The archive keeps nine nightly snapshots forever.}" > "$RSR/src/lead-$rsn.x"
done
printf 'The archive keeps nine nightly snapshots forever.\n' > "$RSR/docs/lead.md"
# plain: a bare sentence is prose in a doc file, by suffix, and nowhere else.
for rsf in plain-md.md plain-txt.txt plain-rst.rst plain-adoc.adoc SHOUT.MD plain-cfg.cfg; do printf 'Exports finish within seven business days.\n' > "$RSR/docs/$rsf"; done
# refund: paths git writes specially — a space, brackets, a non-ASCII letter, and three it
# C-quotes: a double quote, a tab, a control character.
RSU="$(printf '\303\274')"
RST="$(printf 'docs/t\tab.md')"; RSC="$(printf 'docs/c\001c.md')"
for rsf in "docs/two words.md" "docs/$RSU.md" "docs/a [b] $RSU.md" 'docs/q"x.md' "$RST" "$RSC" docs/refund.txt; do printf 'Refunds post within four working days.\n' > "$RSR/$rsf"; done
# ctx: the replaced word alone on its line, so the phrase needs the context lines.
printf 'The scheduler defers\nheavy\ncompaction jobs until dawn.\n' > "$RSR/docs/ctx.md"
printf 'The scheduler defers heavy compaction jobs until dawn.\n' > "$RSR/docs/ctx2.md"
# accent: a phrase with no ASCII word. big: a hunk at and over the word limit.
printf '// épée naïve façade crème brûlée\n' > "$RSR/src/Accent.scala"; printf 'épée naïve façade crème brûlée\n' > "$RSR/docs/accent.md"
rsbig() { local i=0 l=""; while [ "$i" -lt "$1" ]; do l="${l}pad "; i=$((i+1)); done; printf '%sthe ledger closes every fiscal quarter\n' "$l"; }
rsbig 1994 > "$RSR/docs/big-at.md"; rsbig 1995 > "$RSR/docs/big-over.md"
printf 'The ledger closes every fiscal quarter.\n' > "$RSR/docs/big-copy.md"
git -C "$RSR" add -A && (cd "$RSR" && gcm commit -qm base); RSBASE=$(git -C "$RSR" rev-parse HEAD); rshook "$RSR"
# $1 name, $2 pass|note|refuse, $3 one line of text stderr must carry (note, refuse), $4 the
# tree; the rest runs in it with RESTATEMENT_ACK unset, and the tree returns to where it began.
# pass also wants a silent check: a notice would mean it did not run. note is a zero exit that
# carries the text.
rscase() { local n="$1" want="$2" txt="$3" d="$4" err rc h ok=0; shift 4
  [ -n "$GPX" ] || return 0
  h=$(git -C "$d" rev-parse -q --verify HEAD)
  err=$( (cd "$d" && unset RESTATEMENT_ACK && eval "$*") 2>&1 >/dev/null ); rc=$?
  case "$want" in
    pass)   [ "$rc" = 0 ] && ! printf '%s' "$err" | grep -qF 'restatement check' && ok=1 ;;
    note)   [ "$rc" = 0 ] && printf '%s' "$err" | grep -qF -- "$txt" && ok=1 ;;
    refuse) [ "$rc" != 0 ] && printf '%s' "$err" | grep -qF -- "$txt" && ok=1 ;;
  esac
  if [ "$ok" = 1 ]; then echo "PASS $n"; PASS=$((PASS+1)); else echo "FAIL $n (rc $rc: $err)"; FAIL=$((FAIL+1)); fi
  git -C "$d" reset -q --hard ${h:+"$h"}; git -C "$d" clean -qfd; }
RSGATE2='rssub src/Codecs.scala "a config the" "a setting the"; rssub src/Model.scala "a config the" "a setting the"'
RSCURVE='rssub src/Curve.scala neutral damped'
rscase "restatement-check: a phrase corrected at two sites refuses while a third copy stands" refuse \
  "    src/SetTool.scala:3: // left are the remarks on a config the gate accepts." "$RSR" "$RSGATE2; gcm commit -qam x"
rscase "restatement-check: a refusal names the phrase and the file it was reworded in" refuse \
  '  "on a config the gate", reworded in src/Codecs.scala, still stands at:' "$RSR" "$RSGATE2; gcm commit -qam x"
rscase "restatement-check: a refusal lists no phrase that has no copy" refuse "src/SetTool.scala:3" "$RSR" \
  "$RSGATE2"'; e=$(gcm commit -qam x 2>&1); rc=$?; printf "%s\n" "$e" >&2; case "$e" in *"reworded in src/Model.scala"*) exit 0 ;; esac; exit $rc'
rscase "restatement-check: a refusal counts its copies and phrases" refuse "in the tree (1 copy of 1 phrase)." "$RSR" "$RSGATE2; gcm commit -qam x"
rscase "restatement-check: a refusal counts several phrases and their copies" refuse "in the tree (3 copies of 2 phrases)." "$RSR" \
  "$RSCURVE; rssub src/Rate.scala 'always ' ''; gcm commit -qam x"
rscase "restatement-check: a phrase reworded in two files names the first" refuse '"finish within seven business days", reworded in docs/plain-adoc.adoc,' "$RSR" \
  'rssub docs/plain-adoc.adoc seven three; rssub docs/plain-md.md seven three; gcm commit -qam x'
rscase "restatement-check: a refusal with no acknowledgement offered does not speak of one" refuse "docs/guide.md:3" "$RSR" \
  "$RSCURVE"'; e=$(gcm commit -qam x 2>&1); rc=$?; printf "%s\n" "$e" >&2; case "$e" in *"does not match"*) exit 0 ;; esac; exit $rc'
rscase "restatement-check: every copy corrected in the commit passes" pass "" "$RSR" \
  "$RSGATE2; rssub src/SetTool.scala 'a config the' 'a setting the'; gcm commit -qam x"
# The acknowledgement: the digest a refusal prints, for that list and no other.
RSDIG='rssub src/Codecs.scala "a config the" "a setting the"; e=$(gcm commit -qam x 2>&1)
  d=$(printf "%s" "$e" | sed -n "s/.*RESTATEMENT_ACK=\([0-9a-f]\{12\}\) in its environment.*/\1/p"); [ -n "$d" ] || { echo "no digest in: $e" >&2; exit 1; }'
rscase "restatement-check: the digest a refusal prints acknowledges its list" note "1 copy of 1 phrase acknowledged as right where they stand" "$RSR" \
  "$RSDIG; RESTATEMENT_ACK=\$d gcm commit -qam x && [ \"\$(git log -1 --format=%s)\" = x ]"
rscase "restatement-check: another value acknowledges nothing" refuse "RESTATEMENT_ACK=000000000000 does not match the list below" "$RSR" \
  "$RSGATE2; RESTATEMENT_ACK=000000000000 gcm commit -qam x"
rscase "restatement-check: a digest does not carry over to a list that grew" refuse "(2 copies of 1 phrase)" "$RSR" \
  "$RSDIG; printf '// on a config the gate, here too\n' > src/Extra.scala; git add src/Extra.scala; RESTATEMENT_ACK=\$d gcm commit -qam x"
rscase "restatement-check: a digest does not carry over to a copy that moved" refuse "    src/SetTool2.scala:3: " "$RSR" \
  "$RSDIG; git mv src/SetTool.scala src/SetTool2.scala; RESTATEMENT_ACK=\$d gcm commit -qam x"
rscase "restatement-check: a digest covers a copy's line past what the refusal shows" refuse "does not match the list below" "$RSR" \
  'rssub src/Janitor.scala hourly nightly; e=$(gcm commit -qam x 2>&1)
   d=$(printf "%s" "$e" | sed -n "s/.*RESTATEMENT_ACK=\([0-9a-f]\{12\}\) in its environment.*/\1/p"); [ -n "$d" ] || { echo "no digest in: $e" >&2; exit 1; }
   rssub docs/janitor.md TAILWORD ENDWORD; git add docs/janitor.md; RESTATEMENT_ACK=$d gcm commit -qam x'
rscase "restatement-check: a digest does not carry over to a copy whose line changed" refuse "does not match the list below" "$RSR" \
  "$RSDIG; rssub src/SetTool.scala 'gate accepts.' 'gate accepts, still.'; RESTATEMENT_ACK=\$d gcm commit -qam x"
rscase "restatement-check: a digest does not carry over to another phrase on the same copy" refuse "does not match the list below" "$RSR" \
  "$RSDIG; git checkout -q src/Codecs.scala; rssub src/Codecs.scala 'config the gate' 'config that gate'; RESTATEMENT_ACK=\$d gcm commit -qam x"
# Where a copy can stand.
rscase "restatement-check: a copy split across a line break is found" refuse \
  "    docs/guide.md:3: Scores are scaled by a frequency factor." "$RSR" "$RSCURVE; gcm commit -qam x"
rscase "restatement-check: a copy split by a comment leader is found" refuse "    src/CurveDoc.scala:1: /** The factor is neutral" "$RSR" "$RSCURVE; gcm commit -qam x"
rscase "restatement-check: a copy in the edited file itself is found" refuse "    src/Twice.scala:9: // Callers rely on this" "$RSR" \
  'sed "1s/third/fifth/" src/Twice.scala > t && mv t src/Twice.scala; gcm commit -qam x'
rscase "restatement-check: a reworded string literal refuses on its copy, whatever the case" refuse \
  "    docs/api.md:1: ## Uploads Are Unbounded When The Queue Is Full" "$RSR" 'rssub src/GetTool.scala unbounded capped; gcm commit -qam x'
rscase "restatement-check: a phrase with no ASCII word is searched for in every file" refuse "    docs/accent.md:1: " "$RSR" \
  'rssub src/Accent.scala façade piñata; gcm commit -qam x'
# The index git is about to commit, whatever built it.
rscase "restatement-check: a one-call stage-and-commit refuses" refuse "docs/guide.md:3" "$RSR" "$RSCURVE; git add -A && gcm commit -qm x"
rscase "restatement-check: a commit naming its path refuses" refuse "docs/guide.md:3" "$RSR" "$RSCURVE; gcm commit -qm x -- src/Curve.scala"
rscase "restatement-check: a commit made from a subdirectory refuses" refuse "docs/guide.md:3" "$RSR" 'cd src && rssub Curve.scala neutral damped; gcm commit -qam x'
rscase "restatement-check: a rewording left unstaged is not this commit's" pass "" "$RSR" "$RSCURVE; echo z > new.txt; git add new.txt; gcm commit -qm x"
rscase "restatement-check: a copy corrected only in the working tree still stands in the commit" refuse "docs/guide.md:3" "$RSR" \
  "$RSCURVE; git add src/Curve.scala; rssub docs/guide.md neutral damped; rssub src/CurveDoc.scala neutral damped; gcm commit -qm x"
git -C "$RSR" worktree add -q "$W/rs-wt" -b rs-wt >/dev/null 2>&1
rscase "restatement-check: a commit in a linked worktree refuses" refuse "docs/guide.md:3" "$W/rs-wt" "$RSCURVE; gcm commit -qam x"
git -C "$RSR" worktree remove --force "$W/rs-wt" 2>/dev/null; git -C "$RSR" branch -q -D rs-wt 2>/dev/null
# What is prose, form by form.
for rsn in 1 2 3 4 5 6 7 8 14 15; do
  rscase "restatement-check: comment form $rsn is prose" refuse "\"archive keeps nine nightly snapshots\", reworded in src/lead-$rsn.x," "$RSR" \
    "rssub src/lead-$rsn.x nine four; gcm commit -qam x"
done
rscase "restatement-check: an option line starting -- is not a comment" pass "" "$RSR" 'rssub src/lead-9.x nine four; gcm commit -qam x'
rscase "restatement-check: a # with no space before it starts no comment" pass "" "$RSR" 'rssub src/lead-10.x nine four; gcm commit -qam x'
rscase "restatement-check: a # with no space after it starts no comment" pass "" "$RSR" 'rssub src/lead-11.x nine four; gcm commit -qam x'
rscase "restatement-check: a // with no space before it starts no comment" pass "" "$RSR" 'rssub src/lead-12.x nine four; gcm commit -qam x'
rscase "restatement-check: a // with no space after it starts no comment" pass "" "$RSR" 'rssub src/lead-13.x nine four; gcm commit -qam x'
rscase "restatement-check: a refusal lists five copies of a phrase and counts the rest" refuse "    … and 10 more" "$RSR" \
  'rssub src/lead-1.x nine four; e=$(gcm commit -qam x 2>&1); rc=$?; printf "%s\n" "$e" >&2
   [ "$(printf "%s\n" "$e" | grep -c "^    [^ ].*:[0-9]*: ")" = 5 ] || exit 0; exit $rc'
for rsf in plain-md.md plain-txt.txt plain-rst.rst plain-adoc.adoc SHOUT.MD; do
  rscase "restatement-check: a bare sentence is prose in a .${rsf##*.} file" refuse "reworded in docs/$rsf," "$RSR" \
    "rssub docs/$rsf seven three; gcm commit -qam x"
done
rscase "restatement-check: a bare sentence is not prose in a file that is no doc" pass "" "$RSR" 'rssub docs/plain-cfg.cfg seven three; gcm commit -qam x'
rscase "restatement-check: code beside a string is not prose" pass "" "$RSR" 'rssub src/Flow.scala drain purge; gcm commit -qam x'
rscase "restatement-check: a code line is not prose" pass "" "$RSR" 'rssub src/Calc.scala offset delta; gcm commit -qam x'
rscase "restatement-check: a #[...] attribute is code" pass "" "$RSR" 'rssub src/Attr.rs "Debug, Clone" Debug; gcm commit -qam x'
rscase "restatement-check: a #define is code" pass "" "$RSR" 'rssub src/Def.c LIMIT CAP; gcm commit -qam x'
rscase "restatement-check: a #include is code" pass "" "$RSR" 'rssub src/Inc.c socket_pool socket_ring; gcm commit -qam x'
rscase "restatement-check: a * dereference is code" pass "" "$RSR" 'rssub src/Deref.c remaining_tokens spare_tokens; gcm commit -qam x'
rscase "restatement-check: strings of one word are not prose" pass "" "$RSR" 'rssub src/Tags.scala bravo beta; gcm commit -qam x'
rscase "restatement-check: a // inside a string starts no comment" refuse '"manual then rerun the importer", reworded in src/Link.scala' "$RSR" \
  'rssub src/Link.scala rerun repeat; gcm commit -qam x'
rscase "restatement-check: a string inside a comment is read once, as comment" refuse "in the tree (1 copy of 1 phrase)." "$RSR" \
  'rssub src/Quote.scala canary shadow; gcm commit -qam x'
# What is a word.
rscase "restatement-check: a hyphen separates words" refuse "    docs/hyph.md:1: " "$RSR" 'rssub src/Hyph.scala retry backoff; gcm commit -qam x'
rscase "restatement-check: an underscore separates words" refuse "    docs/under.md:1: " "$RSR" 'rssub src/Under.scala " cap " " limit "; gcm commit -qam x'
rscase "restatement-check: a digit continues a word" refuse '"runs on pg17 workers by"' "$RSR" 'rssub src/Pg.scala pg17 pg18; gcm commit -qam x'
rscase "restatement-check: words are lowered, not case-folded, so a copy holding ß is found" refuse "    docs/strasse.md:1: " "$RSR" \
  'rssub src/Strasse.scala endet beginnt; gcm commit -qam x'
# Under LC_ALL=C git grep -i folds ASCII only, so a non-ASCII search key would miss the copy.
rscase "restatement-check: a word with a non-ASCII letter is never the search key" refuse "    docs/aerger.md:1: " "$RSR" \
  'rssub src/Aerger.scala enden beginnen; LC_ALL=C gcm commit -qam x'
rscase "restatement-check: a number alone is no word" pass "" "$RSR" 'rssub src/Num.scala 30 45; gcm commit -qam x'
# What is a phrase.
rscase "restatement-check: a dropped word yields a phrase" refuse '"the limiter always rejects bursts", reworded in src/Rate.scala' "$RSR" \
  'rssub src/Rate.scala "always " ""; gcm commit -qam x'
rscase "restatement-check: a run of three words yields a phrase with two words either side" refuse \
  '"expire after ten idle minutes of silence", reworded in src/Span.scala' "$RSR" 'rssub src/Span.scala "ten idle minutes" "a short while"; gcm commit -qam x'
rscase "restatement-check: a run of four words yields none" pass "" "$RSR" 'rssub src/Span.scala "after ten idle minutes" "once they go stale"; gcm commit -qam x'
rscase "restatement-check: a phrase with two words of four letters is kept" refuse '"it is cold at noon"' "$RSR" 'rssub src/Cold.scala cold mild; gcm commit -qam x'
rscase "restatement-check: a phrase with no word of four letters is dropped" pass "" "$RSR" 'rssub src/Tiny.scala " on " " off "; gcm commit -qam x'
rscase "restatement-check: a phrase with one word of four letters is dropped" pass "" "$RSR" 'rssub src/One.scala " at " " by "; gcm commit -qam x'
rscase "restatement-check: a phrase of two words is dropped" pass "" "$RSR" 'rssub src/Two.scala Always Never; gcm commit -qam x'
rscase "restatement-check: a phrase of three words is kept" refuse '"never caches tokens"' "$RSR" 'rssub src/Three.scala Never Always; gcm commit -qam x'
rscase "restatement-check: the word before a missing final newline ends its phrase" refuse '"eleven full cycles", reworded in docs/nonl.md' "$RSR" \
  'printf "Backups rotate after eleven full rounds" > docs/nonl.md; gcm commit -qam x'
rscase "restatement-check: a short line deleted outright is no rewording" pass "" "$RSR" 'grep -v Callers src/Note.scala > t && mv t src/Note.scala; gcm commit -qam x'
rscase "restatement-check: a phrase whose words stand nowhere passes" pass "" "$RSR" 'rssub src/Solo.scala decommissions retires; gcm commit -qam x'
rscase "restatement-check: a pure addition is no rewording" pass "" "$RSR" \
  'printf "Push the tag.\nUpdate the docs.\nPush the tag.\nUpdate the docs.\n" > docs/push.md; gcm commit -qam x'
rscase "restatement-check: words kept but reordered are a rewording" refuse "    docs/swap2.md:1: " "$RSR" \
  'printf "Retries back off quickly, then slowly.\n" > docs/swap.md; gcm commit -qam x'
rscase "restatement-check: a hunk whose old words all still stand in order is no rewording" pass "" "$RSR" \
  'printf "Push the tag.\nUpdate the docs.\nPush the tag.\nUpdate the docs.\n" > docs/push3.md; gcm commit -qam x'
rscase "restatement-check: an added copy of standing text passes" pass "" "$RSR" 'printf "// on a config the gate accepts, again\n" >> src/SetTool.scala; gcm commit -qam x'
rscase "restatement-check: a longer word that starts with the removed one is no copy" pass "" "$RSR" 'rssub src/Cache.scala idle stale; gcm commit -qam x'
rscase "restatement-check: a copy inside a binary file is not read" pass "" "$RSR" 'rssub src/Frame.scala zstd gzip; gcm commit -qam x'
rscase "restatement-check: a hunk at the word limit is compared" refuse "docs/big-copy.md:1" "$RSR" 'rssub docs/big-at.md fiscal calendar; gcm commit -qam x'
rscase "restatement-check: a refusal shows a copy's first 160 characters" refuse "    docs/big-over.md:1: pad pad" "$RSR" \
  'rssub docs/big-at.md fiscal calendar; e=$(gcm commit -qam x 2>&1); rc=$?; printf "%s\n" "$e" | cut -c1-400 >&2
   [ "$(printf "%s\n" "$e" | awk "index(\$0, \"    docs/big-over.md:1: \") == 1 && length == 184" | wc -l)" -eq 1 ] || exit 0; exit $rc'
rscase "restatement-check: a hunk over the word limit is not compared, and the commit says so" note \
  "a hunk of docs/big-over.md holds more than 2000 prose words on a side and was not compared" "$RSR" 'rssub docs/big-over.md fiscal calendar; gcm commit -qam x'
# What it skips: the paths .restatement-ignore lists, as staged.
RSSWEEP='rssub src/Sweep.scala weekly daily'
rscase "restatement-check: a listed path is not searched" refuse "in the tree (1 copy of 1 phrase)." "$RSR" "$RSSWEEP; gcm commit -qam x"
rscase "restatement-check: a listed path is not compared" pass "" "$RSR" 'rssub rec/notes/log.md weekly daily; gcm commit -qam x'
rscase "restatement-check: the staged exclusion file applies, not the working tree's" refuse "    docs/sweep.md:1: " "$RSR" \
  "printf 'docs/\n' >> .restatement-ignore; $RSSWEEP; git add src/Sweep.scala; gcm commit -qm x"
rscase "restatement-check: an exclusion staged in the commit applies to it" pass "" "$RSR" \
  "printf 'docs/sweep.md\n' >> .restatement-ignore; $RSSWEEP; git add -A; gcm commit -qm x"
rscase "restatement-check: with no exclusion file nothing is skipped" refuse "in the tree (5 copies of 1 phrase)." "$RSR" \
  "git rm -q .restatement-ignore; $RSSWEEP; gcm commit -qam x"
# The seed hub-bootstrap copies: one sentence stands in a record each line lists, in every
# tier guide the local hubs carry and in two living docs beside the records. Rewording it
# elsewhere must find exactly the guides and the living docs — fewer means a line skips a
# guide, more means a record is searched.
RSH="$W/rs-hub"; git init -q -b main "$RSH"; cp ../../skills/hub-bootstrap/restatement-ignore "$RSH/.restatement-ignore"
RSHD=specs/repo-docs/r1; RSHG=0
for rsf in specs/backlog.md specs/registry.md specs/system/decisions/d.md specs/system/gotchas/g.md \
           $RSHD/registry.md $RSHD/tasks/T1/summary.md $RSHD/architecture/decisions/d.md \
           $RSHD/architecture/gotchas/g.md $RSHD/loop-telemetry/l.md $RSHD/design-documents/001-x.md \
           $RSHD/design-documents/index.md \
           $RSHD/architecture/overview.md $RSHD/design-documents/notes.md specs/workflows/w.md; do
  mkdir -p "$RSH/$(dirname "$rsf")"; printf 'Stale leases expire after ninety idle minutes.\n' > "$RSH/$rsf"
done
for rsd in . specs specs/system specs/epics specs/features specs/workflows $RSHD $RSHD/architecture \
           $RSHD/design-documents $RSHD/tasks; do
  for rsf in AGENTS.md CLAUDE.md; do mkdir -p "$RSH/$rsd"; printf 'Stale leases expire after ninety idle minutes.\n' > "$RSH/$rsd/$rsf"; RSHG=$((RSHG+1)); done
done
git -C "$RSH" add -A && (cd "$RSH" && gcm commit -qm base); rshook "$RSH"
rscase "restatement-check: the hub-bootstrap seed skips the records and no tier guide" refuse \
  "in the tree ($((RSHG+2)) copies of 1 phrase)." "$RSH" 'rssub specs/workflows/w.md ninety sixty; gcm commit -qam x'

# Commits it does not look at.
RSF="$W/rs-first"; git init -q -b main "$RSF"; rshook "$RSF"
rscase "restatement-check: a first commit passes" pass "" "$RSF" 'printf "// a first line\n" > f.scala; git add f.scala; gcm commit -qm first'
# main says zeroed everywhere, side says damped in one file: concluding the merge with side's
# line leaves main's wording standing in two others, which is the merge's doing.
rscase "restatement-check: a merge concluded by hand passes" pass "" "$RSR" \
  'git checkout -q -b rs-side; rssub src/Curve.scala neutral damped; gcm commit -q --no-verify -am side
   git checkout -q main; for f in src/Curve.scala src/CurveDoc.scala docs/guide.md; do rssub $f neutral zeroed; done; gcm commit -q --no-verify -am main
   gcm merge -q rs-side >/dev/null 2>&1; git checkout -q --theirs src/Curve.scala; git add src/Curve.scala; gcm commit -qm merged; rc=$?
   [ "$(git rev-list --count --merges "$RSBASE"..HEAD)" = 1 ] || rc=9
   git checkout -q -f main; git reset -q --hard "$RSBASE"; git branch -q -D rs-side; exit $rc'
rscase "restatement-check: a branch named MERGE_HEAD is no merge" refuse "docs/guide.md:3" "$RSR" \
  "git branch -q MERGE_HEAD || exit 0; $RSCURVE; gcm commit -qam x; rc=\$?; git branch -q -D MERGE_HEAD; exit \$rc"
# Paths git writes specially, and repo config that reshapes what the check parses: one case
# per input it pins. Each case goes red with only its own pin removed.
rscase "restatement-check: an edited doc whose path holds a space is a doc" refuse "reworded in docs/two words.md," "$RSR" \
  'rssub "docs/two words.md" four nine; gcm commit -qam x'
rscase "restatement-check: an edited path with a non-ASCII letter is named as it is" refuse "reworded in docs/$RSU.md," "$RSR" \
  "rssub docs/$RSU.md four nine; gcm commit -qam x"
rscase "restatement-check: a copy's path with a space, brackets and a non-ASCII letter is named as it is" refuse "    docs/a [b] $RSU.md:1: Refunds post" "$RSR" \
  'rssub docs/refund.txt four nine; gcm commit -qam x'
rscase "restatement-check: a path git quotes for a double quote is named as it is" refuse 'reworded in docs/q"x.md,' "$RSR" \
  "rssub 'docs/q\"x.md' four nine; gcm commit -qam x"
rscase "restatement-check: a path git quotes for a tab is named as it is" refuse "reworded in $RST," "$RSR" \
  'rssub "$RST" four nine; gcm commit -qam x'
rscase "restatement-check: a path git quotes for a control character is named as it is" refuse "reworded in $RSC," "$RSR" \
  'rssub "$RSC" four nine; gcm commit -qam x'
rscase "restatement-check: a path git quotes is matched by .restatement-ignore as it is" pass "" "$RSR" \
  "printf 'docs/q\"x.md\\n' >> .restatement-ignore; rssub 'docs/q\"x.md' four nine; git add -A; gcm commit -qm x"
rscase "restatement-check: an added line that looks like a file header does not rename the file" refuse "reworded in docs/plain-md.md," "$RSR" \
  'printf "Exports finish within three business days.\n++ b/x.cfg\n" > docs/plain-md.md; gcm commit -qam x'
rscfg() { printf '%s' "git config $1 $2; $3; gcm commit -qam x; rc=\$?; git config --unset $1; exit \$rc"; }
rscase "restatement-check: color.diff=always does not hide the diff" refuse "docs/guide.md:3" "$RSR" "$(rscfg color.diff always "$RSCURVE")"
rscase "restatement-check: color.grep=always does not hide the copies" refuse "docs/guide.md:3" "$RSR" "$(rscfg color.grep always "$RSCURVE")"
rscase "restatement-check: an external diff driver is not run" refuse "docs/guide.md:3" "$RSR" "$(rscfg diff.external true "$RSCURVE")"
rscase "restatement-check: diff.noprefix does not shorten the paths" refuse "reworded in src/Curve.scala," "$RSR" "$(rscfg diff.noprefix true "$RSCURVE")"
rscase "restatement-check: diff.context=0 does not shorten the phrase" refuse '"scheduler defers heavy compaction jobs"' "$RSR" \
  "$(rscfg diff.context 0 'rssub docs/ctx.md heavy light')"
rscase "restatement-check: a renamed and reworded file is compared with diff.renames off" refuse "reworded in src/Twice2.scala," "$RSR" \
  "$(rscfg diff.renames false 'git mv src/Twice.scala src/Twice2.scala; sed "1s/third/fifth/" src/Twice2.scala > t && mv t src/Twice2.scala; git add src/Twice2.scala')"
rscase "restatement-check: a textconv filter is not applied" refuse "reworded in docs/plain-md.md," "$RSR" \
  "printf '*.md diff=rs\n' > .git/info/attributes; git config diff.rs.textconv 'echo same #'; rssub docs/plain-md.md seven three
   gcm commit -qam x; rc=\$?; git config --unset diff.rs.textconv; rm -f .git/info/attributes; exit \$rc"
# Submodules: their files are not searched, and their commit change is one line, whatever the
# repo's config says. A superproject of its own, so no other case meets a gitlink.
RSMS="$W/rs-sub"; git init -q -b main "$RSMS"; printf 'Exports finish within seven business days.\n' > "$RSMS/s.md"
git -C "$RSMS" add -A && (cd "$RSMS" && gcm commit -qm s)
RSM="$W/rs-super"; git init -q -b main "$RSM"
printf 'Exports finish within seven business days.\n' > "$RSM/a.md"; printf 'Rollouts pause when the error budget burns.\n' > "$RSM/b.md"
cp "$RSM/a.md" "$RSM/a2.md"; cp "$RSM/b.md" "$RSM/b2.md"
git -C "$RSM" add -A && (cd "$RSM" && gcm commit -qm base && gcm -c protocol.file.allow=always submodule add -q "$RSMS" zsub >/dev/null 2>&1 && gcm commit -qm sub)
rshook "$RSM"
rscase "restatement-check: a submodule's files are not searched with submodule.recurse on" refuse "in the tree (1 copy of 1 phrase)." "$RSM" \
  "$(rscfg submodule.recurse true 'rssub a.md seven three')"
rscase "restatement-check: a submodule's commit change adds no words with diff.submodule=log" refuse "    b2.md:1: " "$RSM" \
  "$(rscfg diff.submodule log '(cd zsub && echo more >> s.md && gcm commit -qam inner) && rssub b.md burns drains && git add -A' | sed 's/; exit \$rc$/; git -C zsub reset -q --hard HEAD~1; exit \$rc/')"
# A check that cannot run passes and says so; the tool refuses only with exit 3.
RSB="$W/rs-bin"; mkdir -p "$RSB"; printf '#!/bin/sh\nexit 4\n' > "$RSB/python3"; chmod +x "$RSB/python3"
rscase "restatement-check: a failing python3 passes the commit with a notice" note "restatement check: failed (python3 exited 4), so this commit was not checked" "$RSR" \
  "$RSCURVE; PATH=\"\$RSB:\$PATH\" gcm commit -qam x && [ \"\$(git log -1 --format=%s)\" = x ]"
RSN="$W/rs-nopy"; mkdir -p "$RSN"; ln -s "$(command -v dirname)" "$RSN/dirname"
rscase "restatement-check: no python3 passes with a notice" note "restatement check: cannot run — python3 is not on PATH" "$RSR" 'PATH="$RSN" /bin/sh "$RS"'
# The scripts are run directly: git puts its own exec path first for a hook, past any stub.
RSG="$W/rs-git"; mkdir -p "$RSG"; RSRG="$(command -v git)"
printf '#!/bin/sh\ncase " $* " in *" diff --cached "*) exit 128 ;; esac\nexec "%s" "$@"\n' "$RSRG" > "$RSG/git"; chmod +x "$RSG/git"
rscase "restatement-check: a git that fails exits the tool 2, never 1" note "restatement check: cannot run (CannotRun: git -c core.quotePath=false diff exited 128" "$RSR" \
  "$RSCURVE; git add -A; PATH=\"\$RSG:\$PATH\" python3 \"\$RSP\"; [ \$? = 2 ]"
rscase "restatement-check: the tool refuses with exit 3" note "still stands elsewhere in the tree" "$RSR" \
  "$RSCURVE; git add -A; python3 \"\$RSP\"; [ \$? = 3 ]"
rscase "restatement-check: an interpreter that fails to start passes the commit with a notice" note "restatement check: failed (python3 exited 1)" "$RSR" \
  "$RSCURVE; git add -A; PYTHONHOME=/nonexistent sh \"\$RS\""
rscase "restatement-check: the entry passes a tool that exited 2, with a notice" note "restatement check: failed (python3 exited 2), so this commit was not checked" "$RSR" \
  "$RSCURVE; git add -A; PATH=\"\$RSG:\$PATH\" sh \"\$RS\""
RSG2="$W/rs-git2"; mkdir -p "$RSG2"
printf '#!/bin/sh\ncase " $* " in *" ls-files "*) printf "unreadable"; exit 0 ;; esac\nexec "%s" "$@"\n' "$RSRG" > "$RSG2/git"; chmod +x "$RSG2/git"
rscase "restatement-check: an error of any kind exits the tool 2, never 1" note "restatement check: cannot run (IndexError" "$RSR" \
  "$RSCURVE; git add -A; PATH=\"\$RSG2:\$PATH\" python3 \"\$RSP\"; [ \$? = 2 ]"
# The call site: the pre-commit hook in the session-start env block, to the shipped script's path.
rs_ok=1
sshas "$W/ss-wired.vars" hook.restatement-check.command "sh '$SSR/tools/restatement-check.sh'" || rs_ok=0
sshas "$W/ss-wired.vars" hook.restatement-check.event pre-commit || rs_ok=0
[ "$(git -C .. ls-files -s -- restatement-check.sh | cut -d' ' -f1)" = 100755 ] || rs_ok=0
t  "restatement-check: wired by session-start.sh as a pre-commit hook, script tracked 100755" test "$rs_ok" -eq 1

# --- rig session-start hook ---
# hooks/session-start.sh as Claude Code runs it: hook JSON on stdin, CLAUDE_ENV_FILE and
# CLAUDE_PLUGIN_ROOT set, on a fixture home (helpers ssrun/ssdump/sshas are defined with the
# leak-gate fixture above). Each case reads an outcome that a broken hook changes.
ssget() {  # shell env-file var [env...]: var's value after the shell sources the file ("<unset>" if none)
  local sh="$1" f="$2" v="$3"; shift 3
  env -i PATH="$PATH" "$@" "$sh" -c '. "$1"; eval "printf %s \"\${$2-<unset>}\""' _ "$f" "$v"; }
ssck() { local want="$1"; shift; [ "$(ssget "$@")" = "$want" ]; }
ssusr=(GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.a GIT_CONFIG_VALUE_0=1 GIT_CONFIG_KEY_1=user.b GIT_CONFIG_VALUE_1=2)
SSA="$W/ss-a.env"; : > "$SSA"; mkdir -p "$W/ss-a-home"
ssrun "$SSA" "$W/ss-a-home" > /dev/null 2>&1; ssrun "$SSA" "$W/ss-a-home" > /dev/null 2>&1
t  "session-start: two runs append two env blocks to one file" test "$(grep -c '^export RIG_GIT_CONFIG_BASE=' "$SSA")" = 2
ssu() {  # the user's own entries stay, the hook's ten pairs sit above them, and a repeat shifts nothing
  local sh="$1" f="$SSA" ok=1
  ssck 12 "$sh" "$f" GIT_CONFIG_COUNT "${ssusr[@]}" || ok=0
  ssck user.a "$sh" "$f" GIT_CONFIG_KEY_0 "${ssusr[@]}" || ok=0
  ssck 1 "$sh" "$f" GIT_CONFIG_VALUE_0 "${ssusr[@]}" || ok=0
  ssck user.b "$sh" "$f" GIT_CONFIG_KEY_1 "${ssusr[@]}" || ok=0
  ssck 2 "$sh" "$f" GIT_CONFIG_VALUE_1 "${ssusr[@]}" || ok=0
  ssck hook.leak-gate-pre-commit.command "$sh" "$f" GIT_CONFIG_KEY_2 "${ssusr[@]}" || ok=0
  ssck hook.restatement-check.event "$sh" "$f" GIT_CONFIG_KEY_11 "${ssusr[@]}" || ok=0
  ssck pre-commit "$sh" "$f" GIT_CONFIG_VALUE_11 "${ssusr[@]}" || ok=0
  ssck '<unset>' "$sh" "$f" GIT_CONFIG_KEY_12 "${ssusr[@]}" || ok=0
  test "$ok" = 1; }
ssn() {  # with no inherited entries the pairs start at index 0
  local sh="$1" f="$SSA" ok=1
  ssck 10 "$sh" "$f" GIT_CONFIG_COUNT || ok=0
  ssck hook.leak-gate-pre-commit.command "$sh" "$f" GIT_CONFIG_KEY_0 || ok=0
  ssck hook.restatement-check.event "$sh" "$f" GIT_CONFIG_KEY_9 || ok=0
  ssck '<unset>' "$sh" "$f" GIT_CONFIG_KEY_10 || ok=0
  test "$ok" = 1; }
ssr() {  # a resumed session: the env file is appended to while the shell already carries the first block's result
  ssck 12 "$1" "$SSA" GIT_CONFIG_COUNT "${ssusr[@]}" GIT_CONFIG_COUNT=12 RIG_GIT_CONFIG_BASE=2; }
for ssh in bash sh; do
  t  "session-start: user GIT_CONFIG entries stay, the hook's pairs sit above them, a repeated block shifts nothing ($ssh)" ssu "$ssh"
  t  "session-start: with no GIT_CONFIG_COUNT the pairs start at index 0 ($ssh)" ssn "$ssh"
  t  "session-start: a block sourced again in a session that already carries it keeps the count ($ssh)" ssr "$ssh"
done
# End to end: a real hub clone, the env block sourced, real git. The leak gate refuses a commit whose
# staged content carries a hub ID and lets a clean one through.
if [ -n "$GPX" ]; then
  sse() {  # sourced-env commit in the hub clone: stdout+stderr of the commit
    env -i PATH="$PATH" HOME="$W/ss-wired-home" bash -c '. "$1"; git -C "$2" -c user.email=t@t -c user.name=t commit -q -m "$3" 2>&1' _ "$SSF" "$LC" "$1"; }
  lgreset; git -C "$LC" checkout -q -b sse2e
  printf 'line SVC-%s\n' "$X" >> "$LC/f.txt"; git -C "$LC" add f.txt
  sse_h=$(git -C "$LC" rev-parse HEAD); sse_o=$(sse "update"); sse_rc=$?
  t  "session-start: the env block's leak gate refuses a commit that stages a hub ID" \
    test "$sse_rc" != 0 -a "$(git -C "$LC" rev-parse HEAD)" = "$sse_h" -a -n "$(printf '%s' "$sse_o" | grep -E "^- added line f\.txt:[0-9]+: \`SVC-$X\` \(hub ID\)")"
  git -C "$LC" reset -q; git -C "$LC" checkout -q -- f.txt
  printf 'a clean line\n' >> "$LC/f.txt"; git -C "$LC" add f.txt
  sse_o=$(sse "update"); sse_rc=$?
  t  "session-start: the env block lets a clean commit through" \
    test "$sse_rc" = 0 -a "$(git -C "$LC" rev-parse HEAD)" != "$sse_h" -a -z "$(printf '%s' "$sse_o" | grep 'Leak gate')"
  lgreset; git -C "$LC" checkout -q main; git -C "$LC" branch -q -D sse2e
fi
# The shim: ~/.rig points at a plugin root that runs from the plugin cache, and only then. A cache
# root is a real directory: the hook compares physical paths, so a symlink out of the cache is outside it.
ssh_run() {  # home root: runs the hook; stdout lands in $home.out, stderr in $home.err
  ssrun "$W/ss-shim.env" "$1" CLAUDE_PLUGIN_ROOT="$2" > "$1.out" 2> "$1.err"; }
ssh_root() {  # dir: a minimal real rig root
  mkdir -p "$1" && cp "$SSR/always-on.md" "$1/"; }
SSH1="$W/ss-h1"; mkdir -p "$SSH1"; ssh_run "$SSH1" "$SSR"
t  "session-start: a root outside the plugin cache leaves no ~/.rig" test ! -e "$SSH1/.rig" -a ! -L "$SSH1/.rig"
SSH1B="$W/ss-h1b"; SSC1B="$SSH1B/.claude/plugins/cache/m/rig/0.1.0"; mkdir -p "${SSC1B%/*}"; ln -s "$SSR" "$SSC1B"; ssh_run "$SSH1B" "$SSC1B"
t  "session-start: a plugin-cache path that only symlinks out to a checkout leaves no ~/.rig" test ! -e "$SSH1B/.rig" -a ! -L "$SSH1B/.rig"
SSH1C="$W/ss-h1c"; ssh_root "$SSH1C/.claude/plugins/cache"; ssh_run "$SSH1C" "$SSH1C/.claude/plugins/cache"
t  "session-start: the plugin cache directory itself is no plugin root and gets no ~/.rig" test ! -e "$SSH1C/.rig" -a ! -L "$SSH1C/.rig"
SSH2="$W/ss-h2"; SSC2="$SSH2/.claude/plugins/cache/m/rig/0.1.0"; ssh_root "$SSC2"
mkdir -p "$SSH2/old-version"; ln -s "$SSH2/old-version" "$SSH2/.rig"; ssh_run "$SSH2" "$SSC2"
t  "session-start: a root in the plugin cache gets ~/.rig, replacing an older link" \
  test -L "$SSH2/.rig" -a "$(readlink "$SSH2/.rig")" = "$SSC2" -a -f "$SSH2/.rig/always-on.md"
t  "session-start: replacing an older link to a directory re-points it and plants nothing inside that directory" \
  test -z "$(ls -A "$SSH2/old-version")"
t  "session-start: a root in the plugin cache with no old ~/.rig prints no systemMessage" \
  jq -e 'has("systemMessage") | not' "$SSH2.out"
SSH3="$W/ss-h3"; SSC3="$SSH3/.claude/plugins/cache/m/rig/0.1.0"; ssh_root "$SSC3"; mkdir -p "$SSH3/.rig"
echo keep > "$SSH3/.rig/keep"; ssh_run "$SSH3" "$SSC3"
t  "session-start: a real ~/.rig directory is left a directory with its contents" \
  test -d "$SSH3/.rig" -a ! -L "$SSH3/.rig" -a "$(ls -A "$SSH3/.rig")" = keep -a "$(cat "$SSH3/.rig/keep")" = keep
t  "session-start: a real ~/.rig directory is named in the systemMessage on stdout, with the context kept" \
  jq -e --arg h "$SSH3/.rig" '.hookSpecificOutput.hookEventName == "SessionStart" and (.systemMessage | contains($h) and contains(".rig") and contains("not a symlink"))' "$SSH3.out"
# HOME with a trailing slash, and HOME reached through a symlink alias: the cache test is on physical paths.
SSH4="$W/ss-h4"; SSC4="$SSH4/.claude/plugins/cache/m/rig/0.1.0"; ssh_root "$SSC4"; ssh_run "$SSH4/" "$SSC4"
t  "session-start: a HOME given with a trailing slash still gets ~/.rig" \
  test -L "$SSH4/.rig" -a "$(readlink "$SSH4/.rig")" = "$SSC4"
SSH5="$W/ss-h5"; SSC5="$SSH5/.claude/plugins/cache/m/rig/0.1.0"; ssh_root "$SSC5"; ln -s "$SSH5" "$W/ss-h5-alias"; ssh_run "$W/ss-h5-alias" "$SSC5"
t  "session-start: a HOME that is a symlink alias of the real home still gets ~/.rig" \
  test -L "$SSH5/.rig" -a "$(readlink "$SSH5/.rig")" = "$SSC5"
# Claude Code keeps its plugin cache under $CLAUDE_CONFIG_DIR when it is set; the shim stays ~/.rig.
SSH7="$W/ss-h7"; SSC7="$SSH7/cfg/plugins/cache/m/rig/0.1.0"; ssh_root "$SSC7"
ssrun "$W/ss-shim.env" "$SSH7" CLAUDE_PLUGIN_ROOT="$SSC7" CLAUDE_CONFIG_DIR="$SSH7/cfg" > "$SSH7.out" 2> "$SSH7.err"
t  "session-start: a root in the plugin cache under CLAUDE_CONFIG_DIR gets ~/.rig" \
  test -L "$SSH7/.rig" -a "$(readlink "$SSH7/.rig")" = "$SSC7"
# Only a startup writes ~/.rig: a resume, clear or compact can run in a process that started before an
# update, so it keeps the root the session started with.
SSH6="$W/ss-h6"; SSC6="$SSH6/.claude/plugins/cache/m/rig/0.1.0"; ssh_root "$SSC6"
mkdir -p "$SSH6/old-version"; ln -s "$SSH6/old-version" "$SSH6/.rig"
for sssrc in compact clear resume; do
  SSSRC=$sssrc ssh_run "$SSH6" "$SSC6"
  t  "session-start: a $sssrc leaves an older ~/.rig link as is" test -L "$SSH6/.rig" -a "$(readlink "$SSH6/.rig")" = "$SSH6/old-version"
done
env -i PATH="$PATH" HOME="$SSH6" XDG_STATE_HOME="$SSH6/state" CLAUDE_ENV_FILE="$W/ss-shim.env" CLAUDE_PLUGIN_ROOT="$SSC6" \
  bash "${SSHOOK:-$SSR/hooks/session-start.sh}" <<< '{"session_id":"t"}' > /dev/null 2>&1
t  "session-start: a payload with no source leaves an older ~/.rig link as is" test -L "$SSH6/.rig" -a "$(readlink "$SSH6/.rig")" = "$SSH6/old-version"
# Without jq the source is read with sed. SSNJ holds every command the hook runs bar jq.
SSNJ="$W/ss-nojq-bin"; mkdir -p "$SSNJ"; for b in bash sh sed cat ln mkdir dirname; do ln -sf "$(command -v $b)" "$SSNJ/"; done
ssnj_run() {  # home source: the hook without jq on PATH, in a plugin-cache root; stdout in $home.out, stderr in $home.err
  ssrun "$W/ss-nojq.env" "$1" PATH="$SSNJ" CLAUDE_PLUGIN_ROOT="$SSCN" > "$1.out" 2> "$1.err"; }
SSHN1="$W/ss-nj1"; SSCN="$SSHN1/.claude/plugins/cache/m/rig/0.1.0"; ssh_root "$SSCN"
SSSRC=startup ssnj_run "$SSHN1"
t  "session-start: without jq a startup still writes ~/.rig" test -L "$SSHN1/.rig" -a "$(readlink "$SSHN1/.rig")" = "$SSCN"
t  "session-start: without jq the context is printed as plain text" \
  test "$(cmp -s "$SSHN1.out" "$SSR/always-on.md" && echo same)" = same -a "$(grep -c 'jq is not installed' "$SSHN1.err")" = 1
SSHN2="$W/ss-nj2"; SSCN="$SSHN2/.claude/plugins/cache/m/rig/0.1.0"; ssh_root "$SSCN"
mkdir -p "$SSHN2/old-version"; ln -s "$SSHN2/old-version" "$SSHN2/.rig"
SSSRC=compact ssnj_run "$SSHN2"
t  "session-start: without jq a compact leaves ~/.rig as is" test -L "$SSHN2/.rig" -a "$(readlink "$SSHN2/.rig")" = "$SSHN2/old-version" \
  -a "$(grep -c 'jq is not installed' "$SSHN2.err")" = 1
# A plugin root whose path holds $, ", a backtick, ' and a space: the env block must carry it literally.
SSHR="$W/ss-"'a$b"c`d'\''e f'
ssh_root "$SSHR"; mkdir -p "$SSHR/hooks" "$SSHR/tools"; cp "${SSHOOK:-$SSR/hooks/session-start.sh}" "$SSHR/hooks/session-start.sh"; cp "$SSR/tools/leak-gate.sh" "$SSHR/tools/"
SSHRQ=$(printf '%s' "$SSHR" | sed "s/'/'\\\\''/g")
SSHE="$W/ss-hostile.env"; : > "$SSHE"; mkdir -p "$W/ss-hostile-home"
SSHOOK="$SSHR/hooks/session-start.sh" ssrun "$SSHE" "$W/ss-hostile-home" CLAUDE_PLUGIN_ROOT="$SSHR" > /dev/null 2>&1
sshost() {  # shell: sources the hostile env file; stderr to $SSHE.<shell>.err, GIT_CONFIG_* vars to $SSHE.<shell>.vars
  env -i PATH="$PATH" "$1" -c '. "$1"; env' _ "$SSHE" 2> "$SSHE.$1.err" | LC_ALL=C grep '^GIT_CONFIG_' > "$SSHE.$1.vars"; }
sshostv() {  # shell: the leak-gate pre-commit command and the whole block sourced cleanly
  local sh="$1" ok=1
  sshost "$sh"
  sshas "$SSHE.$sh.vars" hook.leak-gate-pre-commit.command "sh '$SSHRQ/tools/leak-gate.sh' --git pre-commit" || ok=0
  sshas "$SSHE.$sh.vars" hook.base-commit-guard.command "sh '$SSHRQ/tools/base-commit-guard.sh'" || ok=0
  sshas "$SSHE.$sh.vars" hook.restatement-check.command "sh '$SSHRQ/tools/restatement-check.sh'" || ok=0
  sshas "$SSHE.$sh.vars" hook.restatement-check.event pre-commit || ok=0
  [ ! -s "$SSHE.$sh.err" ] || ok=0
  test "$ok" = 1; }
for ssh in bash sh; do
  t  "session-start: a plugin root holding \$, quotes, a backtick and a space reaches the hook values literally, sourced silently ($ssh)" sshostv "$ssh"
done
# Execution, not just text: the sourced command line, run by sh as git would run it, reaches the script.
printf '#!/bin/sh\n: > "$RIG_MARK"\n' > "$SSHR/tools/leak-gate.sh"
SSHV=$(sed -n 's/^GIT_CONFIG_KEY_\([0-9]*\)=hook.leak-gate-pre-commit.command$/\1/p' "$SSHE.bash.vars"); SSHV=$(sed -n "s/^GIT_CONFIG_VALUE_$SSHV=//p" "$SSHE.bash.vars")
rm -f "$W/ss-hostile.mark"; env -i PATH="$PATH" RIG_MARK="$W/ss-hostile.mark" sh -c "$SSHV" > /dev/null 2>&1
t  "session-start: the leak-gate command from a hostile plugin root runs that root's script" \
  test -n "$SSHV" -a -f "$W/ss-hostile.mark"
# The stamp and the context.
t  "session-start: the session stamp is an empty file named for the session id" \
  test -f "$W/ss-a-home/state/rig/sessions/t" -a ! -s "$W/ss-a-home/state/rig/sessions/t"
# A session id that is not a plain file name writes no stamp: a path in it must not leave the sessions dir.
sssid() {  # home json: runs the hook with that payload; sets ss_rc, stderr in $home.err
  env -i PATH="$PATH" HOME="$1" XDG_STATE_HOME="$1/state" CLAUDE_ENV_FILE="$1.env" CLAUDE_PLUGIN_ROOT="$SSR" \
    bash "${SSHOOK:-$SSR/hooks/session-start.sh}" <<< "$2" > /dev/null 2> "$1.err"; ss_rc=$?; }
SSI1="$W/ss-id1"; mkdir -p "$SSI1"; sssid "$SSI1" '{"session_id":"../../escaped"}'
t  "session-start: a session id climbing out of the sessions dir writes nothing outside it and exits 0" \
  test "$ss_rc" = 0 -a ! -e "$SSI1/state/escaped" -a ! -e "$SSI1/state/rig/sessions"
SSI2="$W/ss-id2"; mkdir -p "$SSI2"; sssid "$SSI2" '{"session_id":"a/b"}'
t  "session-start: a session id holding a slash writes no stamp and exits 0" \
  test "$ss_rc" = 0 -a ! -e "$SSI2/state/rig/sessions" -a ! -s "$SSI2.err"
ssi_ok=1
for ssi in '{"session_id":"."}' '{"session_id":".."}' '{"session_id":""}' '{}'; do
  SSI3="$W/ss-id3"; rm -rf "$SSI3"; mkdir -p "$SSI3"; sssid "$SSI3" "$ssi"
  [ "$ss_rc" = 0 ] && [ ! -e "$SSI3/state/rig/sessions" ] && [ ! -s "$SSI3.err" ] || ssi_ok=0
done
t  "session-start: a session id that is empty, absent, . or .. writes no stamp and exits 0" test "$ssi_ok" = 1
ssrun "$W/ss-out.env" "$W/ss-a-home" > "$W/ss-out.json" 2>/dev/null
t  "session-start: stdout is SessionStart additionalContext JSON" \
  jq -e '.hookSpecificOutput | .hookEventName == "SessionStart" and (.additionalContext | type == "string" and length > 0)' "$W/ss-out.json"
jq -j '.hookSpecificOutput.additionalContext' "$W/ss-out.json" > "$W/ss-out.ctx" 2>/dev/null
t  "session-start: additionalContext is always-on.md exactly" cmp -s "$W/ss-out.ctx" ../../always-on.md

# --- rig citations resolve ---
# Each ~/.rig/<path> a tracked rig file cites must exist in this tree. The suite's own planted
# citations are fixtures, not citations, and a path that runs into * < or { is a glob or a
# placeholder.
RIGC=$(cd ../.. && git ls-files -z ':!tools/tests' | xargs -0 grep -ohE '~/\.rig/[A-Za-z0-9_.@/-]*[A-Za-z0-9_/-][*<{]?' 2>/dev/null | grep -v '[*<{]$' | LC_ALL=C sort -u)
RIGN=$(printf '%s\n' "$RIGC" | grep -c .)
RIGDEAD=$(printf '%s\n' "$RIGC" | while read -r c; do [ -n "$c" ] && [ ! -e "../../${c#\~/.rig/}" ] && echo "$c"; done)
if [ "$RIGN" -gt 0 ] && [ -z "$RIGDEAD" ]; then echo "PASS plugins: every ~/.rig citation in the rig tree resolves"; PASS=$((PASS+1))
else echo "FAIL plugins: every ~/.rig citation in the rig tree resolves (cited: $RIGN; dead: $RIGDEAD)"; FAIL=$((FAIL+1)); fi

# verbcite reports a bare rig verb, or a /rig:<verb> naming no rig skill, using docs-scan.py's own
# VERB pattern. Paths on stdin, NUL-separated, relative to $1; $2 is rig's skills dir under $1.
verbcite() { (cd "$1" && SK="$2" DS="$DSPY" python3 -c '
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("docs_scan", os.environ["DS"])
ds = importlib.util.module_from_spec(spec); spec.loader.exec_module(ds)
sk = os.environ["SK"]
verbs = {v for v in os.listdir(sk) if os.path.isfile(f"{sk}/{v}/SKILL.md")}
tok = ds.VERB
n = 0
for rel in filter(None, sys.stdin.read().split("\0")):
    try:
        lines = open(rel, encoding="utf-8").read().split("\n")
    except (UnicodeDecodeError, OSError):
        continue
    for i, line in enumerate(lines, 1):
        for m in tok.finditer(line):
            n += bool(m.group(1))
            if m.group(1) and m.group(2) not in verbs:
                print(f"{rel}:{i}: unknown verb {m.group(0)}")
            elif not m.group(1) and m.group(2) in verbs:
                print(f"{rel}:{i}: bare {m.group(0)}")
print(f"cited {n}")'); }
DSPY="$(cd .. && pwd -P)/docs-scan.py"
VC=$(cd ../.. && git ls-files -z ':!tools/tests' | verbcite "$(pwd)" skills)
if [ "$(printf '%s\n' "$VC" | grep -c .)" = 1 ] && ! printf '%s' "$VC" | grep -q '^cited 0$'; then
  echo "PASS plugins: every rig verb a rig file names is /rig:<verb> and exists"; PASS=$((PASS+1))
else echo "FAIL plugins: every rig verb a rig file names is /rig:<verb> and exists ($VC)"; FAIL=$((FAIL+1)); fi
VW="$W/verbcite"; mkdir -p "$VW/plugins/rig/skills/work"; printf '# /rig:work\n' > "$VW/plugins/rig/skills/work/SKILL.md"
printf 'Run /work, then /rig:gone; not /work.sh, a/work, <tmp>/work, ${X}/work or /work/dir.\n' > "$VW/plugins/rig/doc.md"
VC=$(printf 'plugins/rig/doc.md\0plugins/rig/skills/work/SKILL.md\0' | verbcite "$VW" plugins/rig/skills)
[ "$VC" = "$(printf 'plugins/rig/doc.md:1: bare /work\nplugins/rig/doc.md:1: unknown verb /rig:gone\ncited 2')" ] \
  && echo "PASS plugins: the verb-citation check catches a bare and an unknown verb" && PASS=$((PASS+1)) \
  || { echo "FAIL plugins: the verb-citation check catches a bare and an unknown verb ($VC)"; FAIL=$((FAIL+1)); }

# --- base-pass-check ---
# A fixture repo whose suite prints PASS/FAIL lines. The head changes the code and adds cases;
# each class of the report is planted once and asserted by its own line.
BP="$W/bpc"; git init -q "$BP"; mkdir -p "$BP/t" "$W/bpctmp"
bpg() { git -C "$BP" -c user.email=t@t -c user.name=t "$@"; }
printf 'v() { echo old; }\n' > "$BP/lib.sh"; printf 'u=1\n' > "$BP/util.sh"
printf 'echo helper\n' > "$BP/t/old.sh"
printf '%s\n' "ok \"renamed file case\" 'true'" > "$BP/t/keep.sh"
cat > "$BP/t/run.sh" << 'SUITE'
. ./lib.sh
ok() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1 (exit 1)"; fi; }
okp() { ok "prefixed: $1" "$2"; }
ok "existing x case passes" 'true'
. ./t/keep.sh
SUITE
bpg add -A; bpg commit -qm base; BPB=$(bpg rev-parse HEAD)
printf 'v() { echo new; }\n' > "$BP/lib.sh"; printf 'echo extra\n' > "$BP/extra.sh"; bpg rm -q t/old.sh
bpg mv util.sh utils.sh; bpg mv t/keep.sh t/kept.sh; sed 's#t/keep.sh#t/kept.sh#' "$BP/t/run.sh" > "$W/bpcrun" && cp "$W/bpcrun" "$BP/t/run.sh"
# A heredoc line opening with "++ " must not read as a file header; a path git tab-ends or quotes is still read.
printf '%s\n' "cat << 'X' >/dev/null" '++ counter' X "ok \"case after a plus-plus line\" 'true'" > "$BP/t/more cases.sh"
printf '%s\n' "ok \"case in a quoted path\" 'true'" > "$BP/t/q\"x.sh"
printf '%s\n' "ok \"case in a carriage-return path\" 'true'" > "$BP/t/cr$(printf '\r')x.sh"
cat >> "$BP/t/run.sh" << 'SUITE'
. "./t/more cases.sh"
. './t/q"x.sh'
. "./t/cr$(printf '\r')x.sh"
okp "wrapped case name" 'true'
ok "new value is reported" '[ "$(v)" = new ]'
[ -n "$(v)" ] && echo "PASS value is non-empty always" || echo "FAIL value is non-empty always"
# pins-existing: the old contract must keep holding
# a plain comment line between the pin and its case
ok "old entry point still answers" '[ -n "$(v)" ]'
ok "trailing pin also exempts" 'true'  # pins-existing: kept on purpose
ok "an empty pin exempts nothing" 'true'  # pins-existing:
# pins-existing: a real pin above an empty trailing one
ok "an empty trailing pin defers to the one above" 'true'  # pins-existing:
ok 'single quoted case name' 'true'
ok "say \"hi\" loudly when asked" 'true'
ok "the stale helper is gone" '[ ! -e t/old.sh ]'
ok "first string names this case" true "existing x case passes"
echo "existin"
[ "$(v)" = new ] || exit 0
ok "reached only past the gate line" 'true'
SUITE
bpg add -A; bpg commit -qm head; BPH=$(bpg rev-parse HEAD)
bpc() { TMPDIR="$W/bpctmp" TEST_CMD="sh t/run.sh" TEST_PATHS="t" ../base-pass-check.sh -C "$BP" "$@"; }
BO=$(bpc "$BPB..$BPH" 2>&1); BRC=$?
bpl() { local name="$1" want="$2" line="$3"
  if [ "$BRC" = 3 ] && { printf '%s\n' "$BO" | grep -qxF -- "$line"; [ $? = "$want" ]; }; then
    echo "PASS base-pass-check: $name"; PASS=$((PASS+1))
  else echo "FAIL base-pass-check: $name"; FAIL=$((FAIL+1)); fi }
bpl "a case passing at the code base is flagged, PASS prefix stripped" 0 "flagged: value is non-empty always  [t/run.sh:11]"
bpl "a case failing at the code base is not flagged" 1 "flagged: new value is reported  [t/run.sh:10]"
bpl "a selector inside a longer name selects it" 0 "flagged: prefixed: wrapped case name  [t/run.sh:9]"
bpl "a pin in the comment block above exempts" 0 "exempt (PASS at the code base): old entry point still answers  [t/run.sh:14] — the old contract must keep holding"
# pins-existing: covers the non-empty why rule, which predates this case
bpl "an empty pin exempts nothing" 0 "flagged: an empty pin exempts nothing  [t/run.sh:16]"
# pins-existing: covers the walk past an empty trailing pin, which predates this case
bpl "an empty trailing pin defers to the pin above" 0 "exempt (PASS at the code base): an empty trailing pin defers to the one above  [t/run.sh:18] — a real pin above an empty trailing one"
bpl "a trailing pin exempts" 0 "exempt (PASS at the code base): trailing pin also exempts  [t/run.sh:15] — kept on purpose"
bpl "a single-quoted selector selects" 0 "flagged: single quoted case name  [t/run.sh:19]"
bpl "an escaped quote is unescaped" 0 'flagged: say "hi" loudly when asked  [t/run.sh:20]'
bpl "a test file only the base has is deleted" 0 "flagged: the stale helper is gone  [t/run.sh:21]"
bpl "a later string on the line selects nothing" 1 "flagged: existing x case passes  [t/run.sh:22]"
bpl "a selector under 8 characters selects nothing" 1 "flagged: existing x case passes  [t/run.sh:23]"
bpl "a case the base run never reaches has no verdict" 0 "no verdict: reached only past the gate line  [t/run.sh:25]"
bpl "a line after an added ++ line is read, in a tab-ended path" 0 "flagged: case after a plus-plus line  [t/more cases.sh:4]"
bpl "a path git quotes is read" 0 'flagged: case in a quoted path  [t/q"x.sh:1]'
bpl "a quoted path's escapes are undone" 0 "$(printf 'flagged: case in a carriage-return path  [t/cr\rx.sh:1]')"
bpl "a renamed test file adds no case" 1 "flagged: renamed file case  [t/kept.sh:1]"
bpl "a code file the range adds is noticed" 0 "notice: extra.sh is new in the range: its cases fail at the code base trivially"
bpl "a code file the range changes is not noticed" 1 "notice: lib.sh is new in the range: its cases fail at the code base trivially"
bpl "a code file the range renames is not noticed" 1 "notice: utils.sh is new in the range: its cases fail at the code base trivially"
bpl "the count line, a suffixed FAIL line counted as failing" 0 "base-pass-check: 10 flagged, 3 exempt, 1 no verdict, 1 fail at the code base"
[ "$BRC" = 3 ] && [ "$(git -C "$BP" worktree list | wc -l | tr -d ' ')" = 1 ] \
  && [ -z "$(git -C "$BP" status --porcelain)" ] && [ -z "$(ls -A "$W/bpctmp")" ] \
  && { echo "PASS base-pass-check: worktrees and temp dir removed, the clone untouched"; PASS=$((PASS+1)); } \
  || { echo "FAIL base-pass-check: worktrees and temp dir removed, the clone untouched"; FAIL=$((FAIL+1)); }
# -C a subdirectory: TEST_PATHS still resolve from the top of the repo.
BO=$(TMPDIR="$W/bpctmp" TEST_CMD="sh t/run.sh" TEST_PATHS="t" ../base-pass-check.sh -C "$BP/t" "$BPB..$BPH" 2>&1); BRC=$?
bpl "-C a subdirectory reads TEST_PATHS from the top" 0 "base-pass-check: 10 flagged, 3 exempt, 1 no verdict, 1 fail at the code base"
# A three-dot range takes the merge-base: from a side branch that already holds the new code, the
# code base is the fork point, where the new value is still absent.
bpg checkout -q -b side "$BPB"; printf 'v() { echo new; }\n' > "$BP/lib.sh"; bpg commit -qam side
BPS=$(bpg rev-parse HEAD); bpg checkout -q --detach "$BPH"
BO=$(bpc "$BPS...$BPH" 2>&1); BRC=$?
bpl "a three-dot range runs at the merge-base" 0 "base-pass-check: 10 flagged, 3 exempt, 1 no verdict, 1 fail at the code base"
# A test-only fix: refused without --base; with it, the rewritten case runs on the original code.
sed 's/\[ -n "\$(v)" \] \&\&/[ "$(v)" = new ] \&\&/' "$BP/t/run.sh" > "$W/bpcrun" && cp "$W/bpcrun" "$BP/t/run.sh"
bpg commit -qam rewrite; BPR=$(bpg rev-parse HEAD)
BO=$(bpc "$BPH..$BPR" 2>&1); BRC=$?
[ "$BRC" = 2 ] && printf '%s' "$BO" | grep -q 'changes only test files' \
  && { echo "PASS base-pass-check: a test-only range without --base exits 2"; PASS=$((PASS+1)); } \
  || { echo "FAIL base-pass-check: a test-only range without --base exits 2 (got $BRC)"; FAIL=$((FAIL+1)); }
BO=$(bpc --base "$BPB" "$BPH..$BPR" 2>&1); BRC=$?
[ "$BRC" = 0 ] && printf '%s\n' "$BO" | grep -qxF "base-pass-check: 0 flagged, 0 exempt, 0 no verdict, 1 fail at the code base" \
  && { echo "PASS base-pass-check: --base runs a rewritten case on the code it guards"; PASS=$((PASS+1)); } \
  || { echo "FAIL base-pass-check: --base runs a rewritten case on the code it guards (got $BRC)"; FAIL=$((FAIL+1)); }
# Unconfigured, each setting alone; a head run with no verdict lines; a bad call.
bpe() { local name="$1" want="$2"; shift 2; BO=$("$@" 2>&1); BRC=$?
  if [ "$BRC" = 2 ] && printf '%s' "$BO" | grep -q -- "$want" && ! printf '%s' "$BO" | grep -q Traceback; then
    echo "PASS base-pass-check: $name"; PASS=$((PASS+1))
  else echo "FAIL base-pass-check: $name (got $BRC)"; FAIL=$((FAIL+1)); fi }
bpe "an empty TEST_PATHS is unconfigured" unconfigured env TEST_CMD="sh t/run.sh" TEST_PATHS="" ../base-pass-check.sh -C "$BP" "$BPB..$BPH"
bpe "an empty TEST_CMD is unconfigured" unconfigured env TEST_CMD="" TEST_PATHS="t" ../base-pass-check.sh -C "$BP" "$BPB..$BPH"
bpe "a head run with no verdict lines exits 2" "no PASS/FAIL lines" env TEST_CMD="true" TEST_PATHS="t" ../base-pass-check.sh -C "$BP" "$BPB..$BPH"
bpe "a revision that is no range exits 2" "not a range" bpc "$BPH"
bpe "an empty range exits 2" "changes no file" bpc "$BPH..$BPH"
bpe "an unknown option exits 2" "unknown option" bpc --bsae "$BPB" "$BPB..$BPH"
# A signal mid-run: the suites are killed, not waited out, the worktrees removed, the exit is 2.
TMPDIR="$W/bpctmp" TEST_CMD="sleep 30 & echo \$! >> '$W/bpcgo'; wait; echo 'PASS never'" TEST_PATHS="t" \
  ../base-pass-check.sh -C "$BP" "$BPB..$BPH" > "$W/bpcsig" 2>&1 & BPP=$!
for _ in $(seq 100); do [ "$(cat "$W/bpcgo" 2>/dev/null | wc -l)" -ge 2 ] && break; sleep 0.1; done
BT=$(date +%s); kill -TERM "$BPP"; wait "$BPP"; BRC=$?; BT=$(( $(date +%s) - BT ))
# The sleeps are the suites' children: only a kill of each whole group reaches them.
for _ in $(seq 20); do BLIVE=""; for p in $(cat "$W/bpcgo"); do kill -0 "$p" 2>/dev/null && BLIVE=1; done
  [ -z "$BLIVE" ] && break; sleep 0.1; done
[ "$BRC" = 2 ] && grep -q 'stopped by signal' "$W/bpcsig" && [ "$(git -C "$BP" worktree list | wc -l | tr -d ' ')" = 1 ] \
  && [ -z "$(ls -A "$W/bpctmp")" ] && [ "$BT" -lt 10 ] && [ -z "$BLIVE" ] \
  && { echo "PASS base-pass-check: a signal stops the run and removes the worktrees"; PASS=$((PASS+1)); } \
  || { echo "FAIL base-pass-check: a signal stops the run and removes the worktrees (got $BRC)"; FAIL=$((FAIL+1)); }

# --- mani tasks: the base branch the template's preflight and verify-gate resolve ---
# mani exports no project field to a task's env, so both bodies read the project's `branch:`
# through `mani describe projects --cwd`, then origin/HEAD. The public CI has no mani: a stub on
# PATH prints what mani prints — `branch: <value>` at column 0 directly above `single_branch:`,
# after a description and before an env value, whose continuation lines mani prints unindented
# (here each holds a decoy) — leaves the line out for a project with no branch:, or exits 1, as
# mani does with no config above the cwd. The clone's origin/HEAD is main and its checkout is
# next, as in a clone whose work base differs from its remote's default branch.
MTY="$(cd ../../skills/project-bootstrap && pwd)/mani-tasks.yaml"
mtbody() {  # task -> its cmd block, de-indented
  awk -v t="  $1:" '$0==t {it=1; next}
    it && /^  [^ ]/ {exit}
    it && $0=="    cmd: |" {ic=1; next}
    ic && /^      / {print substr($0,7); next}
    ic {exit}' "$MTY"; }
MT="$W/mt"; mkdir -p "$MT/bin" "$MT/home/.rig/skills/project-bootstrap"
git init -q --bare "$MT/origin.git"
git init -q -b main "$MT/seed"
git -C "$MT/seed" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
git -C "$MT/origin.git" fetch -q "$MT/seed" main:main main:next
git -C "$MT/origin.git" symbolic-ref HEAD refs/heads/main
git clone -q "$MT/origin.git" "$MT/clone" && git -C "$MT/clone" checkout -q next
cat > "$MT/bin/mani" << 'SH'
#!/bin/sh
[ "$*" = "describe projects --cwd" ] || exit 9
case "${MT_MANI-}" in
  fail) echo "error: cannot find any configuration file" >&2; exit 1 ;;
  omit) printf 'name: clone\ndescription: two lines,\nbranch: fromdesc\npath: .\nsingle_branch: false\n' ;;
  *) printf 'name: clone\ndescription: two lines,\nbranch: fromdesc\npath: .\nbranch: %s\nsingle_branch: false\nenv:\n    MULTI: a\nbranch: fromenv\n' "$MT_MANI" ;;
esac
SH
cat > "$MT/home/.rig/skills/project-bootstrap/install-verify-gate.sh" << SH
printf '%s\n' "\$4" > "$MT/base"
SH
chmod +x "$MT/bin/mani"
mtrun() {  # task mani-mode: runs the task's body in the clone; output in $MT/out, exit in MTRC
  ( cd "$MT/clone" && PATH="$MT/bin:$PATH" HOME="$MT/home" MT_MANI="$2" bash -c "$(mtbody "$1")" ) > "$MT/out" 2>&1
  MTRC=$?; }
mtvg() { local name="$1" mode="$2" want="$3"; rm -f "$MT/base"; mtrun verify-gate "$mode"
  [ "$MTRC" = 0 ] && [ "$(cat "$MT/base" 2>/dev/null)" = "$want" ] && grep -qF "(base: $want)" "$MT/out" \
    && { echo "PASS mani-tasks(verify-gate): $name"; PASS=$((PASS+1)); } \
    || { echo "FAIL mani-tasks(verify-gate): $name (got $MTRC, base [$(cat "$MT/base" 2>/dev/null)])"; FAIL=$((FAIL+1)); }; }
mtpf() { local name="$1" mode="$2" want="$3" not="$4"; mtrun preflight "$mode"
  [ "$MTRC" = 0 ] && grep -qF "$want" "$MT/out" && { [ -z "$not" ] || ! grep -qF "$not" "$MT/out"; } \
    && { echo "PASS mani-tasks(preflight): $name"; PASS=$((PASS+1)); } \
    || { echo "FAIL mani-tasks(preflight): $name (got $MTRC: $(tr '\n' ' ' < "$MT/out"))"; FAIL=$((FAIL+1)); }; }
# pins-existing: a precondition of the cases below.
t "mani-tasks: both bodies are found in the template" sh -c '[ -n "$1" ] && [ -n "$2" ]' _ "$(mtbody preflight)" "$(mtbody verify-gate)"
mtvg "the project's branch: wins over origin/HEAD and over description and env lines" next next
# pins-existing: the origin/HEAD fallback predates the project's branch: and must survive it.
mtvg "a project with no branch: falls back to origin/HEAD" omit main
# pins-existing: the origin/HEAD fallback predates the project's branch: and must survive it.
mtvg "no mani config falls back to origin/HEAD" fail main
mtpf "the project's branch: is the base, not origin/HEAD" next "OK: next up to date" "ON-OTHER-BRANCH"
# pins-existing: the origin/HEAD fallback predates the project's branch: and must survive it.
mtpf "a project with no branch: still falls back to origin/HEAD" omit "ON-OTHER-BRANCH: next (main ref refreshed" ""
# pins-existing: the origin/HEAD fallback predates the project's branch: and must survive it.
mtpf "no mani config falls back to origin/HEAD" fail "ON-OTHER-BRANCH: next (main ref refreshed" ""
# A branch: origin lacks, with a local branch of that name, reaches the ahead/behind count.
git -C "$MT/clone" branch -q nosuch
mtpf "a branch: missing on origin prints SKIP, not a crash" nosuch "SKIP: origin/nosuch does not exist" ""
git -C "$MT/clone" branch -q -D nosuch
# Since git 2.48 a fetch recreates a missing origin/HEAD unless followRemoteHEAD says never.
git -C "$MT/clone" config remote.origin.followRemoteHEAD never
git -C "$MT/clone" remote set-head origin -d
# pins-existing: the current-branch fallback predates the project's branch: and must survive it.
mtvg "no config and no origin/HEAD falls back to the current branch" fail next
# pins-existing: the SKIP with no source predates the project's branch: and must survive it.
mtpf "no branch: and no origin/HEAD skips" fail "SKIP: cannot determine base branch" ""
git -C "$MT/clone" config --unset remote.origin.followRemoteHEAD
git -C "$MT/clone" remote set-head origin main
git -C "$MT/clone" -c user.email=t@t -c user.name=t commit -q --allow-empty -m local
mtpf "a base ahead of origin is not pushed from here" next \
  "AHEAD: next is ahead of origin/next by 1 commit(s) — do not push from here" "push needed"

echo; echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
