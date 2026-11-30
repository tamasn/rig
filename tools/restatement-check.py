#!/usr/bin/env python3
"""restatement-check.py — a commit that rewords a claim is refused while a copy of the old
wording still stands in the tree.

Why: a fix corrects the sentence a review finding cites, and the same sentence stands in a
second comment, a field description or a doc. The pass that reviews the fix reads the fix's
diff (core/review.md §Step 2), so the copy is outside what it is given. Grepping the repository
for the old wording before the fix commit is the remedy, and it is easy to skip. This is that
grep, run by git on every commit.

Called through restatement-check.sh by git's config-based hooks (hooks/session-start.sh's env block),
as a pre-commit hook, from the top level of the worktree being committed in. It reads the index
git is about to commit, whatever the command that built it. Stdlib only.

What it compares: the staged diff against HEAD, read with colour, external diff drivers and
textconv off, renames followed, three lines of context, the a/ b/ prefixes and a submodule as
its commit line, whatever the repo's config. In each hunk that adds a line, the prose words
of the old side are compared with those of the new side — unless every old word still stands,
in order, among the new ones, for then nothing was dropped.
  prose   in a doc file (.md .txt .rst .adoc) the whole line. Elsewhere: the text after a
          comment leader that starts the line — // /* <!-- `-- `, or a # or * followed by a
          blank, so `*ptr = 0`, `*/ code`, `#include`, `#define` and `#[derive]` are code —
          the text after a ` // ` or ` # ` later in it, and the contents of each
          double-quoted string of two words or more before that, never the code around them.
  word    a letter and the letters and digits that follow it; case is ignored (str.lower,
          so a word with a non-ASCII letter is never the search key; the Kelvin sign, which
          lowers to an ASCII k, is the exception). Anything else separates words, so
          `well-known` and `max_retries` each read as two, and a number standing alone is no
          word.
  phrase  each run of at most 3 old words that the new side replaces or drops, with the 2
          words either side of it. Kept when it has at least 3 words, 2 of them of 4 letters
          or more.
Every tracked file as staged, the edited ones included, is then searched for each phrase as a
sequence of whole words: a copy split across a line break or a comment leader is found, and a
longer word that starts with a phrase's word is not. Binary files and the files of submodules
are not searched.

What it skips: records that are not meant to change — task notes, decision entries, a frozen
design record — hold old wording by design. A repository lists them in `.restatement-ignore`
at its top level, one glob per line matched against the whole path, surrounding blanks
ignored; `*` crosses `/`, `[...]` is a character class (a literal `[` is written `[[]`), and
a pattern ending in `/` covers everything under it. There is no comment syntax: a line
matches only the paths its glob does. A listed path is neither compared nor searched. The
staged version of the file applies, so a commit can change it and rely on the change.

It refuses (stderr, exit 3) when a phrase still stands: each phrase, the file it was reworded
in, and each copy as `path:line: text` (the first 5 per phrase, the rest counted; the text
cut at 160 characters), then a 12-hex digest of the whole list. Two ways on: correct each
copy in the same commit, or, when each is right as it stands, repeat the commit with
RESTATEMENT_ACK=<digest> in its environment. The digest covers every phrase, path and whole
line text, so it holds for that list only; any other value refuses and says so. An
acknowledged commit prints one line and passes.

It passes without looking when there is no HEAD (a first commit has nothing to reword) and
when a merge is being concluded (MERGE_HEAD in the git dir: the incoming side's rewordings are
not this commit's). A concluded `merge --squash` leaves no MERGE_HEAD and is checked like any
commit.

Exit 0 pass, 3 refuse, 2 cannot run. Every error is caught and exits 2. The entry turns 3 into
git's refusal and anything else into a pass with a notice — an exit 1 included, which is what
python3 gives for an uncaught exception or a failure before this file runs.

Threat model: a cooperative agent that forgot the grep. Not an agent evading the hook.
Limits:
  - A copy in other words is not found, and a correction whose old words all still stand, in
    order, in its hunk has no phrase to look for. Nor has one that changes only a number.
  - Prose it does not recognise on the removing side: a multi-line string or block comment
    whose lines carry no leader (a Python docstring), a # comment with no blank after the #
    (`#TODO`, `#:`, `#'`), a doc-comment line with no blank after its * (` *@param`), a
    single-quoted string, an unquoted YAML value. The search side reads every word of every
    file.
  - Code it reads as prose: a preprocessor directive written with a blank after the #
    (`#  define`, `# include`), and a line continued with a leading `* `, `-- ` or `//`
    operator.
  - A copy that spells the search key with the Kelvin sign is missed where git grep folds
    only ASCII case (LC_ALL=C).
  - The word diff is not a longest-common-subsequence diff, so the runs it reports can differ
    from what a person would call dropped.
  - A hunk with more than 2000 prose words on a side is not compared; stderr names its file.
  - A file renamed with too little kept for git to pair the two, a file git treats as binary,
    and a file whose attributes turn its diff off are not compared.
  - The acknowledgement is an environment variable: nothing in the commit records it.
  - A pattern in `.restatement-ignore` that matches more than its author meant narrows the
    check with no sign.
  - Under --amend the comparison is still the index against HEAD, the commit being amended,
    so only what the amend itself changes is compared.
  - git runs no pre-commit hook for a clean merge, a clean cherry-pick or revert, or
    `rebase --continue`. A cherry-pick or revert that stopped on a conflict runs it when
    concluded, and is checked like any other commit. `--no-verify` and a hook or config
    override are not denied here.
  - It gates only git processes the session env reaches, and needs git 2.54 or later for
    config-based hooks.
"""
import codecs
import difflib
import fnmatch
import hashlib
import os
import re
import subprocess
import sys

IGNORE_FILE = ".restatement-ignore"
DOC_SUFFIXES = (".md", ".txt", ".rst", ".adoc")
RUN_MAX = 3
CONTEXT = 2
MIN_WORDS = 3
LONG_WORD = 4
LONG_WORDS = 2
HUNK_MAX = 2000
SHOWN = 5
LINE_CUT = 160

WORD = re.compile(r"[^\W\d_][^\W_]*")
STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')
LEADER = re.compile(r"\s*(?://+|#+(?=\s)|/\*+|\*+(?=\s)|<!--|--\s)")
TRAILER = re.compile(r"(?:^|\s)(?://|#)\s")


class CannotRun(Exception):
    pass


def git(*args, stdin=None, ok=(0,)):
    done = subprocess.run(("git",) + args, input=stdin, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE)
    if done.returncode not in ok:
        raise CannotRun("git %s exited %d: %s" % (
            " ".join(args[:3]), done.returncode,
            done.stderr.decode("utf-8", "replace").strip()))
    return done.stdout


def text(raw):
    return raw.decode("utf-8", "surrogateescape")


def say(message):
    sys.stderr.buffer.write((message + "\n").encode("utf-8", "replace"))


def prose(is_doc, line):
    if is_doc:
        return line
    lead = LEADER.match(line)
    if lead:
        return line[lead.end():]
    masked = STRING.sub(lambda s: '"' + " " * (len(s.group(0)) - 2) + '"', line)
    trail = TRAILER.search(masked)
    code = line[:trail.start()] if trail else line
    parts = [s.group(1) for s in STRING.finditer(code) if len(WORD.findall(s.group(1))) >= 2]
    if trail:
        parts.append(line[trail.end():])
    return " ".join(parts)


def words(is_doc, lines):
    return [w.lower() for line in lines for w in WORD.findall(prose(is_doc, line))]


def header_path(line):
    """The path of a `+++ b/<path>` header line. git ends the line with a tab when the path holds
    a space, and C-quotes a path holding a quote, a backslash or a control character. A deleted
    file's /dev/null needs no care: its hunks add no line."""
    name = line[4:].rstrip("\t")
    if name.startswith('"') and name.endswith('"'):
        name = text(codecs.escape_decode(name[1:-1].encode("utf-8", "surrogateescape"))[0])
    return name[2:]


def staged_phrases(ignored):
    """{phrase (a tuple of words): the path it was reworded in}, plus the paths of skipped hunks."""
    diff = text(git("-c", "core.quotePath=false", "diff", "--cached", "--no-color",
                    "--no-ext-diff", "--no-textconv", "-M", "-U3", "--src-prefix=a/",
                    "--dst-prefix=b/", "--submodule=short", "HEAD", "--"))
    phrases, skipped = {}, {}
    path, in_header, old, new, added = "", False, [], [], 0

    def flush():
        if not added or ignored(path):
            return
        is_doc = path.lower().endswith(DOC_SUFFIXES)
        was, now = words(is_doc, old), words(is_doc, new)
        if len(was) > HUNK_MAX or len(now) > HUNK_MAX:
            skipped[path] = True
            return
        rest = iter(now)
        if all(w in rest for w in was):
            return
        matcher = difflib.SequenceMatcher(None, was, now, autojunk=False)
        for tag, i1, i2, _j1, _j2 in matcher.get_opcodes():
            if tag in ("replace", "delete") and i2 - i1 <= RUN_MAX:
                phrase = tuple(was[max(0, i1 - CONTEXT):i2 + CONTEXT])
                if (len(phrase) >= MIN_WORDS
                        and sum(len(w) >= LONG_WORD for w in phrase) >= LONG_WORDS):
                    phrases.setdefault(phrase, path)

    # A content line starts with a space, + - or \, so only a header line can start `diff --git`
    # or `@@`; a `+++ ` is a header only before the file's first hunk.
    for line in diff.split("\n"):
        if line.startswith("diff --git "):
            flush()
            in_header, old, new, added = True, [], [], 0
        elif line.startswith("@@"):
            flush()
            in_header, old, new, added = False, [], [], 0
        elif in_header:
            if line.startswith("+++ "):
                path = header_path(line)
        elif line.startswith("-"):
            old.append(line[1:])
        elif line.startswith("+"):
            new.append(line[1:])
            added += 1
        elif not line.startswith("\\"):
            old.append(line[1:])
            new.append(line[1:])
    flush()
    return phrases, skipped


def staged_blobs():
    """{path: blob sha} for the index."""
    blobs = {}
    for entry in text(git("ls-files", "-s", "-z")).split("\0"):
        if entry:
            meta, _, name = entry.partition("\t")
            blobs[name] = meta.split(" ")[1]
    return blobs


def ignore_rule(blobs):
    """Whether a path is listed in the staged .restatement-ignore."""
    patterns = []
    if IGNORE_FILE in blobs:
        for line in read_blobs([blobs[IGNORE_FILE]])[blobs[IGNORE_FILE]].split("\n"):
            line = line.strip()
            patterns.append(line + "*" if line.endswith("/") else line)
    return lambda path: any(fnmatch.fnmatchcase(path, p) for p in patterns)


def candidates(phrases):
    """The staged text files worth reading: those holding the longest ASCII word of some phrase,
    or every one when a phrase has no ASCII word to look for. git decides what is binary (-I)."""
    keys = set()
    for phrase in phrases:
        ascii_words = [w for w in phrase if w.isascii()]
        keys.add(max(ascii_words, key=len) if ascii_words else "")
    args = ["grep", "--cached", "--no-recurse-submodules", "--no-color", "-I", "-l", "-z", "-i"]
    # a word holds no regex syntax, so no -F
    for key in sorted(keys):
        args += ["-e", key]
    return sorted(name for name in text(git(*args, ok=(0, 1))).split("\0") if name)


def read_blobs(shas):
    """{sha: text}, through one cat-file process."""
    out = git("cat-file", "--batch", stdin=("\n".join(shas) + "\n").encode("ascii"))
    found, at = {}, 0
    for sha in shas:
        end = out.index(b"\n", at)
        size = int(out[at:end].split(b" ")[2])
        found[sha] = text(out[end + 1:end + 1 + size])
        at = end + 1 + size + 1
    return found


def survivors(phrases, blobs, ignored):
    """[(phrase, path, line number, line text)] for every standing copy, by path then position."""
    names = [name for name in candidates(phrases) if not ignored(name)]
    texts = read_blobs(sorted({blobs[n] for n in names}))
    by_first = {}
    for phrase in phrases:
        by_first.setdefault(phrase[0], []).append(phrase)
    hits = []
    for name in names:
        lines = texts[blobs[name]].split("\n")
        toks, at = [], []
        for number, line in enumerate(lines, 1):
            for word in WORD.findall(line):
                toks.append(word.lower())
                at.append(number)
        for i, tok in enumerate(toks):
            for phrase in by_first.get(tok, ()):
                if tuple(toks[i:i + len(phrase)]) == phrase:
                    hits.append((phrase, name, at[i], lines[at[i] - 1].strip()))
    return hits


def report(phrases, hits):
    """The refusal's list and its digest."""
    digest = hashlib.sha256("\n".join(
        "%s\t%s\t%s" % (" ".join(p), name, line) for p, name, _n, line in hits
    ).encode("utf-8", "surrogateescape")).hexdigest()[:12]
    out = []
    for phrase in phrases:
        mine = [h for h in hits if h[0] == phrase]
        if not mine:
            continue
        out.append('  "%s", reworded in %s, still stands at:' % (" ".join(phrase), phrases[phrase]))
        for _p, name, number, line in mine[:SHOWN]:
            out.append("    %s:%d: %s" % (name, number, line[:LINE_CUT]))
        if len(mine) > SHOWN:
            out.append("    … and %d more" % (len(mine) - SHOWN))
    return "\n".join(out), digest


def main():
    if subprocess.run(("git", "rev-parse", "-q", "--verify", "HEAD^{commit}"),
                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode != 0:
        return 0
    git_dir = text(git("rev-parse", "--absolute-git-dir")).rstrip("\n")
    if os.path.isfile(os.path.join(git_dir, "MERGE_HEAD")):
        return 0
    blobs = staged_blobs()
    ignored = ignore_rule(blobs)
    phrases, skipped = staged_phrases(ignored)
    for path in skipped:
        say("restatement check: a hunk of %s holds more than %d prose words on a side and was "
            "not compared." % (path, HUNK_MAX))
    if not phrases:
        return 0
    hits = survivors(phrases, blobs, ignored)
    if not hits:
        return 0
    listing, digest = report(phrases, hits)
    count = "%d cop%s of %d phrase%s" % (
        len(hits), "y" if len(hits) == 1 else "ies",
        len({h[0] for h in hits}), "" if len({h[0] for h in hits}) == 1 else "s")
    ack = os.environ.get("RESTATEMENT_ACK", "")
    if ack == digest:
        say("restatement check: %s acknowledged as right where they stand (%s)." % (count, digest))
        return 0
    if ack:
        say("restatement check: RESTATEMENT_ACK=%s does not match the list below, so it "
            "acknowledges nothing." % ack)
    say("restatement check: this commit rewords text whose old wording still stands elsewhere "
        "in the tree (%s).\n%s\n"
        "Correct each copy in this commit. If each is right as it stands, repeat the commit "
        "with RESTATEMENT_ACK=%s in its environment; the value holds for this list only."
        % (count, listing, digest))
    return 3


if __name__ == "__main__":
    try:
        CODE = main()
    except Exception as error:  # uncaught, it exits 1, which reads like a failed start
        say("restatement check: cannot run (%s: %s)" % (type(error).__name__, error))
        CODE = 2
    sys.exit(CODE)
