#!/usr/bin/env python3
"""docs-scan.py — the passes of docs-audit.sh that read what a hub's docs say rather than how
they are laid out. Called by docs-audit.sh, which owns the exit code and the report.
Usage: docs-scan.py <hub-root> <entry-filename-grammar>
The grammar is docs-audit.sh's sink-entry regex (its one home), anchors included.
Prints one finding per line, hub-relative, as it is found. Exit 0 clean; 1 findings; 2 cannot
run, or stopped on an error after printing what it had. A file or directory that cannot be
read is one finding. A link's anchor or a cited section in an unreadable file is not judged;
a pointer that needs an unreadable directory, sink entry or feature.md to resolve is still
reported as dead beside it. Stdlib only.

ENCODING. Every .md, .yaml, .yml, .json and .txt file under specs/ (task dirs included: damage
is not history; specs/epics/ and symlinks excluded), plus the root AGENTS.md and mani.yaml.
Two findings per file, each naming its first line:
  - invalid UTF-8;
  - double-encoded text: UTF-8 bytes read as Latin-1 or Windows-1252 and written back as UTF-8.
    It is valid UTF-8, so no decoder objects. The signature is any of:
      a C1 control (U+0080-U+009F);
      U+00C2 or U+00C3 followed by U+0080-U+00BF, or U+00C3 followed by a character
        Windows-1252 puts at 0x80-0x9F (Latin-1 text);
      U+00E2 followed by two characters from U+00A0-U+00BF or that Windows-1252 set
        (punctuation, arrows);
      U+00F0 U+0178 (an emoji through Windows-1252);
      U+00C4, U+00C5, U+00D0 or U+00D1 followed by one such character (Latin Extended-A,
        Cyrillic) -- but these four are ordinary capitals too, so only inside a word: the
        pair is followed by a letter or preceded by a lowercase letter.
LIMITS. A doc that quotes damaged text verbatim is flagged: quote it by code point. Flagged
though clean: U+00C2 or U+00C3 directly before a Latin-1 symbol or typographic punctuation
(an all-caps word ending in A-tilde before a closing quote or an ellipsis), and one of the
other four capitals before such a character and then a letter (a letter range, a possessive).
Not seen, unless the damage leaves a C1 control: a damaged Latin Extended-A or Cyrillic letter
with no letter after it and no lowercase letter before it (alone, after a digit or bracket,
ending an all-caps or two-letter capitalised word), every other script, and damage a later
tool replaced in part with U+FFFD.

POINTERS. Every .md under specs/ plus the root AGENTS.md, except tasks/ and design-documents/
(records of what was true when written: core/loop.md), loop-telemetry/ (run reports, records
likewise), specs/backlog.md (derived from task dirs), specs/epics/ and symlinks. Fenced blocks are skipped: they illustrate.
The tier guide directly in tasks/ or design-documents/, its AGENTS.md or a CLAUDE.md that is no
symlink, is read: it is a live doc, not a record.
These forms are decidable:
  - a relative markdown link: the file exists and, for a .md target, the #anchor is an explicit
    {#id}, an id= attribute or a heading (a text line above a row of = or - counts as one).
    Path and anchor are percent-decoded; anchors compare on letters and
    digits only, so a slug variant passes. A target outside the hub or under repos/ is not
    judged: a clone's working tree is not the oracle for a pointer into it.
  - a sink-entry citation, any token the entry grammar matches: an entry of that name exists
    in some sink; behind a decisions/ or gotchas/ prefix, in a sink of that kind. Behind any
    other directory it is a file of that directory, and behind a URL, an absolute or home
    path, or a repos/ segment it belongs to another tree: neither is judged. A path that opens with a
    placeholder (<hub>/specs/system/decisions/<entry>.md) is judged.
  - a roadmap step ID (STEP-<12 hex>): some feature.md carries it as a heading anchor. Task
    and feature IDs are not judged: real hubs cite tasks that predate task directories and
    features that live in another hub, and both are valid references.
  - a corpus citation, ~/.rig/<path> or ~/.claude/skills/<path>: the path exists in the corpus
    this script runs from, and a following section mark names one of the file's headings. Inside a code
    span, a path that runs into * < or { is a glob or placeholder and is not judged.
  - a skill citation, /rig:<verb>: skills/<verb>/SKILL.md exists in that corpus.
HISTORICAL ALIASES. ~/.claude/skills/<path> is the old form of ~/.rig/<path>: <path>
under the corpus root, else under its skills/ directory. A bare /<verb> naming a rig skill is the
old form of /rig:<verb>. Both resolve in a decision or gotcha entry, a permanent record. In any
other doc this pass reads, a resolving old form is a finding that names the live form; a dead one
is reported as dead. A bare /<name> that names no rig skill is not judged: any command or path
looks the same. In a live doc, a path into a rig version in Claude Code's plugin cache
(plugins/cache/<marketplace>/rig/<version>/<path>) is a finding: it moves on every
update, and ~/.rig is the stable path.
An entry a later entry supersedes whole is history and reports nothing.
SUPERSESSION (mechanics/hub.md, Entry sinks). A sink entry's line starting **Supersedes:**
within its first five lines names its targets, separated by commas or `and`, backticks
optional. A target followed by a parenthetical is superseded only in that scope and stays live;
a name inside the parenthetical is a citation like any other. Two findings: a target its own
sink lacks, and a line with no target or an unbalanced parenthesis. The line is parsed, never
handed to a shell.
POINTER NOTES (core/knowledge.md, Capture). A decision's body is never edited, so a dead
pointer in a live one is answered by a note appended at column 0 (it may wrap):
  **Pointer note (<YYYY-MM-DD>):** `<old>` -> `<new>`        (the arrow may be U+2192)
  **Pointer note (<YYYY-MM-DD>):** `<old>` -> gone; <where the content lives>
A dead pointer the entry's note names is clean. The note itself is checked: <old> must occur
in the entry as a whole pointer, and <new> must resolve as a ~/.rig/ or ~/.claude/skills/ path, a
sink-entry citation in either form the body may use, or a path from the entry or from the hub
root (a URL, an absolute or home path, and a path outside the hub or under repos/, is not
judged). Notes are read in
decision entries only: a gotcha is corrected in place. A note answers pointers in the body:
a Supersedes line naming a missing entry stays a finding, since the line marks history.
LIMITS. Resolving is not being right: a pointer to the wrong existing target passes. The old root
alone, ~/.claude/skills with no path after it, is not judged. A
backticked path with no decidable base, and any pointer into a clone, stay with the reader.
Reference-style links ([text][ref]) and a link whose title is in parentheses are not read,
and a bare link target containing a parenthesis is cut at it: write such a target in <...>.
"""
import os
import re
import sys
import traceback
from urllib.parse import unquote

TEXT_EXT = (".md", ".yaml", ".yml", ".json", ".txt")
# What Windows-1252 puts at 0x80-0x9F: the characters a continuation byte turns into.
CP1252 = ("\u20ac\u201a\u0192\u201e\u2026\u2020\u2021\u02c6\u2030\u0160\u2039\u0152\u017d"
          "\u2018\u2019\u201c\u201d\u2022\u2013\u2014\u02dc\u2122\u0161\u203a\u0153\u017e\u0178")
DOUBLE = re.compile(
    "[\u0080-\u009f]"
    "|[\u00c2\u00c3][\u0080-\u00bf]"
    "|\u00c3[" + CP1252 + "]"
    "|\u00f0\u0178"
    "|\u00e2[" + CP1252 + "\u00a0-\u00bf]{2}")


# These four leads are ordinary capitals too: they count only inside a word (see damaged()).
WORD = re.compile("[\u00c4\u00c5\u00d0\u00d1][\u00a0-\u00bf" + CP1252 + "]")


def damaged(line):
    if DOUBLE.search(line):
        return True
    return any(line[m.end():m.end() + 1].isalpha() or line[m.start() - 1:m.start()].islower()
               for m in WORD.finditer(line))


def text_files(hub):
    """Hub-relative paths, sorted. Symlinks are skipped: a tier's CLAUDE.md is its AGENTS.md.
    specs/epics/ is gitignored coordination memory, not a doc."""
    out = [p for p in ("AGENTS.md", "mani.yaml") if os.path.isfile(os.path.join(hub, p))]
    specs = os.path.join(hub, "specs")
    for root, dirs, files in os.walk(specs, onerror=unread):
        if root == specs and "epics" in dirs:
            dirs.remove("epics")
        dirs.sort()
        for name in sorted(files):
            path = os.path.join(root, name)
            if name.endswith(TEXT_EXT) and not os.path.islink(path):
                out.append(os.path.relpath(path, hub))
    return out


def encoding(hub, rel):
    try:
        with open(os.path.join(hub, rel), "rb") as f:
            lines = f.read().split(b"\n")
    except OSError as e:
        unread(e)
        return
    bad = dbl = None
    ndbl = 0
    for n, raw in enumerate(lines, 1):
        try:
            line = raw.decode("utf-8")
        except UnicodeDecodeError:
            bad = bad or n
            continue
        if damaged(line):
            dbl = dbl or n
            ndbl += 1
    if bad:
        yield f"{rel}:{bad} — invalid UTF-8"
    if dbl:
        yield f"{rel}:{dbl} — double-encoded text (UTF-8 re-encoded from Latin-1 or Windows-1252), {ndbl} line(s)"


SUPERSEDES = "**Supersedes:**"
SUPERSEDES_LINES = 5   # the line counts only within an entry's first five lines
RECORDS = ("tasks", "design-documents", "loop-telemetry")
TIER_GUIDES = ("AGENTS.md", "CLAUDE.md")
GUIDED = ("tasks", "design-documents")
CORPUS = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
SKILLS = "~/.claude/skills/"
RIG = "~/.rig/"


def corpus_path(root, rel):
    """Where a corpus citation lands. A `~/.rig/<rel>` citation is a real path under the corpus
    root. A `~/.claude/skills/<rel>` citation is the historical alias: <rel> under the corpus root
    (core/, mechanics/, tools/), else under its skills/ directory (a verb's own files)."""
    direct = os.path.join(CORPUS, rel)
    if root == RIG or os.path.exists(direct):
        return direct
    return os.path.join(CORPUS, "skills", rel)


# Target in <...> (spaces allowed) or bare, then an optional title in either quote.
LINK = re.compile(r"\]\(\s*(?:<([^>\n]*)>|([^)\s]+))(?:\s+(?:\"[^\"]*\"|'[^']*'))?\s*\)")
# A note runs to the next blank line or bold label, so a long successor may wrap.
NOTE = re.compile(r"(?m)^\*\*Pointer note[^\n]*(?:\n(?!\*\*|#|\s*$)[^\n]*)*")
NOTE_OK = re.compile(r"\*\*Pointer note \([0-9]{4}-[0-9]{2}-[0-9]{2}\):\*\*\s*`([^`]+)`\s*(?:\u2192|->)\s*(?:`([^`]+)`|(gone;\s*\S.*))\s*")
STEP = re.compile(r"(?<![A-Za-z0-9_-])STEP-[0-9a-f]{12}(?![A-Za-z0-9])")
CITE = re.compile("(" + re.escape(SKILLS) + "|" + re.escape(RIG) + r")([A-Za-z0-9_.@/-]*[A-Za-z0-9_/-])")
# A slash command not inside a path, a URL or a filename (/docs-audit.sh is a file; <tmp>/work/
# and ${X}/work are path segments).
VERB = re.compile(r"(?<![A-Za-z0-9_.:/~@$>}-])/(rig:)?([A-Za-z0-9_-]+)(?![A-Za-z0-9_/-]|\.[A-Za-z0-9])")
CACHE = re.compile(r"\.claude/plugins/cache/[^/\s`'\"<>{*()]+/rig/[^/\s`'\"<>{*()]+/[^\s`'\"<>{*()]*[^\s`'\"<>{*().,;:]")
try:
    RIG_VERBS = {v for v in os.listdir(os.path.join(CORPUS, "skills"))
                 if os.path.isfile(os.path.join(CORPUS, "skills", v, "SKILL.md"))}
except OSError:
    RIG_VERBS = set()


UNREAD = {}   # path -> why. Each is one finding, whichever pass met it and however often.


def unread(err):
    UNREAD.setdefault(os.path.abspath(err.filename), err.strerror)


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError as e:
        unread(e)
        return ""


def unfenced(text):
    """The text with fenced blocks blanked, offsets and line numbers intact."""
    out, fence = [], None
    for line in text.split("\n"):
        m = re.match(r"\s*(`{3,}|~{3,})(.*)", line)
        if fence is None and (not m or (m.group(1)[0] == "`" and "`" in m.group(2))):
            out.append(line)
            continue
        if fence is None:
            fence = m.group(1)
        # A fence closes on a run of its own character at least as long, alone on the line.
        elif m and m.group(1).startswith(fence) and not m.group(2).strip():
            fence = None
        out.append(" " * len(line))
    return "\n".join(out)


def supersession(line):
    """(targets, fault) of a Supersedes line (mechanics/hub.md, Entry sinks). A target is
    (name, partial, start, end), the span the name's offsets in the line. Names are separated by
    commas or `and`, backticks optional; a parenthetical after a name scopes the supersession to
    it, and a name inside one is a citation, not a target. Parsing only: a name read from a doc
    reaches no shell."""
    base, marked, depth = len(SUPERSEDES), [], 0
    for c in line[len(SUPERSEDES):]:
        depth += c == "("
        marked.append("\0" if depth else c)
        depth -= c == ")"
        if depth < 0:
            return [], "an unbalanced parenthesis"
    if depth:
        return [], "an unbalanced parenthesis"
    marked = "".join(marked)
    cuts = [0]
    for sep in re.finditer(r",|\s+and\s+", marked):
        cuts += [sep.start(), sep.end()]
    cuts.append(len(marked))
    targets = []
    for a, b in zip(cuts[::2], cuts[1::2]):
        s, e = a, b
        while s < e and marked[s] in " \t\0":
            s += 1
        while e > s and marked[e - 1] in " \t\0.":
            e -= 1
        if s == e:
            continue
        if e - s > 2 and marked[s] == "`" and marked[e - 1] == "`":
            s, e = s + 1, e - 1
            while e > s and marked[e - 1] in " \t\0":   # a scope written inside the span
                e -= 1
        targets.append((line[base + s:base + e], "\0" in marked[a:b], base + s, base + e))
    return targets, None if targets else "no entry named"


def loose(s):
    return "".join(c for c in s.lower() if c.isalnum())


def plain(s):
    return " ".join(re.sub(r"[`*]", "", s).split())


class Hub:
    def sink(self, d):
        """decisions/ or gotchas/ where docs-audit.sh looks for sinks: under specs/system or
        specs/repo-docs. Returns the kind, or None."""
        parts = os.path.relpath(d, self.root).split(os.sep)
        return parts[-1] if parts[-1] in ("decisions", "gotchas") and parts[:2] in (
            ["specs", "system"], ["specs", "repo-docs"]) else None

    def __init__(self, root, grammar):
        self.root = root
        self.entry = grammar.lstrip("^").rstrip("$")
        self.cited = re.compile(r"(?<![A-Za-z0-9_-])(?:(decisions|gotchas)/)?(" + self.entry + ")")
        self.entries, self.superseded = {}, set()   # entry name -> sink kinds; superseded paths
        self.lines = {}   # sink entry path -> its Supersedes line read, or None
        self.steps, self._heads = set(), {}
        specs = os.path.join(root, "specs")
        for d, dirs, files in os.walk(specs, onerror=unread):
            dirs.sort()
            kind = self.sink(d)
            if kind:
                for name in sorted(files):
                    if re.fullmatch(self.entry, name):
                        self.entries.setdefault(name, set()).add(kind)
                        path = os.path.join(d, name)
                        self.lines[path] = self.supersedes(path)
                        # A scoped supersession leaves the entry it names live.
                        for old, partial, *_ in self.lines[path][1] if self.lines[path] else ():
                            if not partial:
                                self.superseded.add(os.path.join(d, old))
            if os.path.basename(d) in RECORDS:
                dirs[:] = []
        feats = os.path.join(specs, "features")
        try:
            names = sorted(os.listdir(feats)) if os.path.isdir(feats) else ()
        except OSError as e:
            unread(e)
            names = ()
        for name in names:
            doc = os.path.join(feats, name, "feature.md")
            if os.path.isfile(doc):
                self.steps.update(re.findall(r"\{#(STEP-[0-9a-f]{12})\}", unfenced(read(doc))))

    @staticmethod
    def supersedes(path):
        """(line number, targets, fault) of the entry's Supersedes line, or None."""
        for n, line in enumerate(read(path).split("\n")[:SUPERSEDES_LINES], 1):
            if line.startswith(SUPERSEDES):
                return (n, *supersession(line))
        return None

    def succession(self, path):
        """A Supersedes line that cannot be read, or names a file its own sink lacks. A pointer
        note answers neither: the line is what marks an entry history."""
        if not self.lines[path]:
            return
        n, targets, fault = self.lines[path]
        rel = os.path.relpath(path, self.root)
        if fault:
            yield f"{rel}:{n} — supersession line has {fault}"
        for name, *_ in targets:
            if not os.path.exists(os.path.join(os.path.dirname(path), name)):
                yield f"{rel}:{n} — supersession names a missing file: {name}"

    def heads(self, path):
        """(explicit and heading anchors, compared loosely; heading texts) of a markdown file."""
        if path not in self._heads:
            ids, texts = set(), []
            lines = unfenced(read(path)).split("\n")
            for n, line in enumerate(lines):
                ids.update(loose(i) for i in re.findall(r"\{#([^}\s]+)\}", line))
                ids.update(loose(i) for i in re.findall(r"<[A-Za-z][^>]*?\s(?:id|name)\s*=\s*[\"']?([^\"'\s>]+)", line))
                h = re.match(r"#{1,6}\s+(.*?)\s*#*\s*$", line)
                # A setext heading: a text line with a row of = or - beneath it.
                if not h and line.strip() and re.fullmatch(r"\s{0,3}(=+|-+)\s*", lines[n + 1] if n + 1 < len(lines) else ""):
                    h = re.match(r"\s*(.*?)\s*$", line)
                if h:
                    text = re.sub(r"\s*\{#[^}]*\}\s*$", "", h.group(1))
                    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
                    ids.add(loose(text))
                    texts.append(plain(text))
            self._heads[path] = (ids, texts)
        return self._heads[path]

    def resolves(self, here, new):
        """A pointer note's successor: a corpus path, a sink-entry citation as the body would
        write it, or a path from the entry or from the hub root. A URL, an absolute or home
        path, and a path outside the hub or under repos/, is not judged."""
        for root in (SKILLS, RIG):
            if new.startswith(root):
                return os.path.exists(corpus_path(root, new[len(root):]))
        if re.match(r"[A-Za-z][A-Za-z0-9+.-]*://|mailto:|[/~]", new):
            return True
        cite = self.cited.fullmatch(new)
        if cite:
            kinds = self.entries.get(cite.group(2), ())
            return cite.group(1) in kinds if cite.group(1) else bool(kinds)
        ref = new.partition("#")[0]
        dest = os.path.normpath(os.path.join(here, ref))
        inside = os.path.relpath(dest, self.root)
        return inside.startswith("..") or inside.split(os.sep)[0] == "repos" or os.path.exists(dest) \
            or ref.split("/")[0] == "repos" or os.path.exists(os.path.join(self.root, ref))

    def pointer_files(self):
        for rel in text_files(self.root):
            parts = rel.split(os.sep)
            guide = len(parts) > 1 and parts[-2] in GUIDED and parts[-1] in TIER_GUIDES
            dirs = parts[:-2] if guide else parts[:-1]
            if rel.endswith(".md") and not set(dirs) & set(RECORDS) \
                    and rel != os.path.join("specs", "backlog.md") \
                    and os.path.join(self.root, rel) not in self.superseded:
                yield rel

    def pointers(self, rel):
        path = os.path.join(self.root, rel)
        text = unfenced(read(path))
        noted = set()
        record = bool(self.sink(os.path.dirname(path))) and bool(re.fullmatch(self.entry, os.path.basename(rel)))
        if self.sink(os.path.dirname(path)) == "decisions" and re.fullmatch(self.entry, os.path.basename(rel)):
            notes = list(NOTE.finditer(text))
            text = NOTE.sub(lambda m: re.sub(r"[^\n]", " ", m.group(0)), text)   # a note is not the body
            for n in notes:
                where = f"{rel}:{text.count(chr(10), 0, n.start()) + 1}"
                ok = NOTE_OK.fullmatch(" ".join(n.group(0).split()))
                if not ok:
                    yield f"{where} — malformed pointer note (want: **Pointer note (YYYY-MM-DD):** `old` -> `new`, or -> gone; where)"
                    continue
                old, new = ok.group(1), ok.group(2)
                noted.add(old)
                behind = "" if re.fullmatch(self.entry, old) else "/"   # an entry is cited behind its sink
                if not re.search(r"(?<![A-Za-z0-9_." + behind + r"-])" + re.escape(old) + r"(?![A-Za-z0-9_/-]|\.[A-Za-z0-9])", text):
                    yield f"{where} — pointer note names `{old}`, which the entry does not contain"
                if new and not self.resolves(os.path.dirname(path), new):
                    yield f"{where} — pointer note's successor does not resolve: {new}"
        prose = re.sub(r"`[^`\n]*`", lambda m: " " * len(m.group(0)), text)
        here = os.path.dirname(path)

        def at(pos):
            return f"{rel}:{text.count(chr(10), 0, pos) + 1}"

        linked, judged = [], []   # every link target; those this pass gave a verdict on
        for m in LINK.finditer(prose):
            g = 1 if m.group(1) is not None else 2
            target = m.group(g)
            linked.append(m.span(g))
            if re.match(r"[A-Za-z][A-Za-z0-9+.-]*:", target) or target.startswith(("/", "~")):
                continue
            ref, _, anchor = (unquote(part) for part in target.partition("#"))
            dest = os.path.normpath(os.path.join(here, ref)) if ref else path
            inside = os.path.relpath(dest, self.root)
            if inside.startswith("..") or inside.split(os.sep)[0] == "repos":
                continue
            if not os.path.exists(dest):
                judged.append(m.span(g))
                if target not in noted:
                    yield f"{at(m.start(g))} — dead link: {target}"
            elif anchor and dest.endswith(".md") and os.path.isfile(dest):
                ids = self.heads(dest)[0]
                if os.path.abspath(dest) in UNREAD:
                    continue
                judged.append(m.span(g))
                if loose(anchor) not in ids and loose(re.sub(r"-[0-9]+$", "", anchor)) not in ids \
                        and target not in noted:
                    yield f"{at(m.start(g))} — dead anchor: {target}"
        insink = self.sink(here)
        for m in self.cited.finditer(text):
            kind, name = m.group(1), m.group(2)
            line = text[text.rfind("\n", 0, m.start()) + 1:m.start()]
            # The path the name sits behind, less ./ and ../ steps: under a clone or an absolute
            # path it is not this tree's to judge; behind any directory but a sink (with no
            # sink prefix of its own) it is a file there, not a sink entry.
            lead = re.search(r"(^|.)([A-Za-z0-9_.@~/-]*)$", text[max(0, m.start() - 200):m.start()], re.S)
            lead, rooted = lead.group(2), lead.group(1) in ("", " ", "\t", "\n", "`", "'", '"', "(", "[")
            url = "://" in re.search(r"\S*$", text[max(0, m.start() - 400):m.start()]).group(0)
            dirs = [d for d in lead.split("/") if d not in ("", ".", "..")]
            # A link target was judged as a link; a target of the Supersedes line succession()
            # reads is its to judge. A name in its parenthetical, or on any later such line, is
            # a citation.
            start = m.start() - len(line)
            end = text.find("\n", m.start())
            full = text[start:end if end >= 0 else len(text)]
            first = (self.lines.get(path) or (0,))[0] == text.count("\n", 0, m.start()) + 1
            if any(a <= m.start(2) < b for a, b in linked) or name in noted or m.group(0) in noted \
                    or "repos" in dirs or url or (rooted and lead.startswith(("/", "~"))) or (dirs and not kind) \
                    or (insink and first
                        and any(a <= m.start(2) - start < b for _, _, a, b in supersession(full)[0])):
                continue
            if name not in self.entries:
                yield f"{at(m.start())} — cites a sink entry that does not exist: {m.group(0)}"
            elif kind and kind not in self.entries[name]:
                yield f"{at(m.start())} — cites {m.group(0)}, but that entry is in {'/, '.join(sorted(self.entries[name]))}/"
        for m in STEP.finditer(text):
            if m.group(0) not in self.steps and m.group(0) not in noted \
                    and not any(a <= m.start() < b for a, b in judged):
                yield f"{at(m.start())} — {m.group(0)} is no roadmap step anchor in any feature.md"
        for m in CITE.finditer(text):
            dest = corpus_path(m.group(1), m.group(2))
            if m.group(0) in noted:
                continue
            # In a code span a following * < or { makes the path a glob or a placeholder, not a
            # path. Outside one those characters are markup and the path is judged.
            coded = text.count("`", text.rfind("\n", 0, m.start()) + 1, m.start()) % 2
            if coded and text[m.end():m.end() + 1] in ("*", "<", "{"):
                continue
            if not os.path.exists(dest):
                yield f"{at(m.start())} — corpus citation does not resolve: {m.group(0)} (corpus at {CORPUS})"
                continue
            if m.group(1) == SKILLS and not record:
                live = RIG + os.path.relpath(dest, CORPUS) + ("/" if m.group(2).endswith("/") else "")
                yield f"{at(m.start())} — historical citation in a live doc: {m.group(0)} (write {live})"
            sec = re.match(r"`?\s*\u00a7\s*([^\n]*(?:\n[^\n]*)?)", text[m.end():])
            if sec and dest.endswith(".md") and os.path.isfile(dest):
                heads = self.heads(dest)[1]
                if os.path.abspath(dest) in UNREAD:
                    continue
                rest = plain(sec.group(1))
                cut = re.split(r"[.,;:)]| \u2014 | \(", rest, maxsplit=1)[0].strip()
                if not any(rest.startswith(h) or (cut and h.startswith(cut)) for h in heads):
                    yield f"{at(m.start())} — {m.group(0)} has no heading matching \u00a7{cut or rest[:40]}"
        for m in VERB.finditer(text):
            if m.group(0) in noted:
                continue
            if m.group(1) and m.group(2) not in RIG_VERBS:
                yield f"{at(m.start())} — skill citation does not resolve: {m.group(0)} (corpus at {CORPUS})"
            elif not m.group(1) and m.group(2) in RIG_VERBS and not record:
                yield f"{at(m.start())} — historical citation in a live doc: {m.group(0)} (write /rig:{m.group(2)})"
        if not record:
            for m in CACHE.finditer(text):
                yield f"{at(m.start())} — cites a plugin install path, which moves on every update: {m.group(0)} (cite ~/.rig/<path>)"


def main(argv):
    if len(argv) != 3 or not os.path.isdir(os.path.join(argv[1], "specs")):
        print("docs-scan: usage: docs-scan.py <hub-root> <entry-filename-grammar>", file=sys.stderr)
        return 2
    found = 0
    try:
        hub = Hub(argv[1], argv[2])
        passes = [(encoding, hub.root, rel) for rel in text_files(hub.root)]
        passes += [(hub.pointers, rel) for rel in hub.pointer_files()]
        passes += [(hub.succession, path) for path in hub.lines]
        for scan, *args in passes:
            for line in scan(*args):
                print(line)
                found += 1
        for path in sorted(UNREAD):
            print(f"{os.path.relpath(path, os.path.abspath(hub.root))} — cannot read: {UNREAD[path]}")
            found += 1
    except Exception:
        traceback.print_exc()
        return 2
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
