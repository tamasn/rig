#!/usr/bin/env python3
"""leak-gate.py — hub identifiers never leave the hub through the git and gh that Claude Code runs,
nor in a tree checked before it is published.

Three modes, all entered through leak-gate.sh. Every hub value it blocks on is read at run time
from the hub the target sits in, so this file names no hub, prefix or path of its own.
Threat model, a ruling: a cooperative agent. It catches the leaks an agent makes by habit, not
deliberate evasion, so it detects plain forms only and denies gh text it cannot read literally.

Git mode, `--git <event> [args]`: git's config-based hooks call it. hooks/session-start.sh's env
block defines hook.leak-gate-pre-commit, hook.leak-gate-commit-msg and hook.leak-gate-pre-push through
GIT_CONFIG_COUNT and GIT_CONFIG_KEY_n/GIT_CONFIG_VALUE_n, so only git processes Claude Code
spawns run them; git runs each from the work tree's top level (the cwd, under a GIT_DIR or
--git-dir with no work tree), passing the event's arguments and stdin. Every git query runs
against the git dir git itself uses (--git-dir); every scanned diff reads all content as text
(--text --no-textconv --no-ext-diff) and every log includes root commits (-c log.showRoot=true),
whatever the repo's attributes or config. Surfaces:
  pre-commit   the index's added lines (`git diff --cached -U0`) and added or renamed paths.
  commit-msg   the message file, lines starting with # skipped and nothing read past a scissors
               line — a # line git keeps (as with -m) is left to pre-push.
  pre-push     for each pushed ref that is not a delete (local sha all zeros) and whose remote ref
               is not refs/tags/* (a ruling: tag pushes are not scanned; a tag pushed to a branch
               is): the destination branch name; and, in one log over every such ref, for each
               commit in `<local shas> --not --remotes=<remote> <remote shas>` — every remote's
               refs when <remote> is no configured remote name, as for a URL; the remote shas are
               the non-zero ones on stdin that exist locally — its full message, its added lines
               and its added or renamed paths; for a merge, only lines and paths new against
               every parent. A commit only another remote holds is scanned. While it runs,
               pre-push is the guarantee for content and messages: it covers rebases,
               cherry-picks, merges, --no-verify commits and anything the earlier hooks missed. It
               runs when git is 2.54 or later, the session env reaches the git process, and the
               push carries no bypass (see Limits).
It gates only a clone under a hub's repos/, found by the git dir git uses or the clone it belongs
to (--absolute-git-dir, --git-common-dir), the logical path ($PWD, when it names the directory
git runs in), or the real path; anywhere else it exits 0 silently. A block finding prints the
report to stderr and exits 1; warnings alone print and exit 0; an internal error in a gated clone
prints and exits 1.

PreToolUse mode, the Bash payload on stdin: what git cannot see. Detection runs on the raw
command text, so text inside quotes, a heredoc, a $(...) or a `sh -c` argument still counts, and
each deny names the text it matched. An invocation's candidate directories are where the cd/pushd
chain before it leads, read five ways, and the session cwd. The readings: a cd after a separator
or (; a cd also after {, then, do or else; a cd also after those, !, if, elif, while or until; and
the last two again with every quote character taken for a separator, so a cd inside a -c argument
counts. Each reading is its own candidate, so a word in quoted prose that one reading takes for a
cd cannot take away what another finds. Each candidate is moved for git by -C, --git-dir, GIT_DIR=
and export GIT_DIR, and each one that is a clone under a hub's repos/ is checked once.
  gh pr create|edit|comment|review|merge|close
               target: the first slug-shaped -R/--repo value (OWNER/REPO, HOST/OWNER/REPO, a
               scheme:// or git@ URL), a GH_REPO=<slug> assignment before gh in its command or
               exported earlier, and a PR URL argument https://<host>/<owner>/<repo>/pull/<n>,
               each mapped to the clone whose mani.yaml url has that slug in the hub above the
               session cwd; when one is named but none maps, silent. The clone is read at its
               mani.yaml path; where that is absent, as in a hub worktree, at a repos/<key>@*
               checkout beside it, then in the main hub (the hub repo's git common dir), a gated
               checkout first. With none named, the
               candidate directories. Once the target is gated, the invocation's own text is
               denied as unreadable when it holds a $ or backtick outside single quotes,
               /dev/stdin, `-F -` or `--body-file -`, or a < redirection outside quotes, or when
               a pipe feeds gh. The one accepted expansion is
               $(cat <<'DELIM' … DELIM) with a quoted delimiter ('DELIM' or "DELIM"): its body
               is literal text. That text runs from the separator before gh, or from gh itself
               inside a $( … ), to whichever comes first: the next separator outside quotes, or
               the ) closing that $( … ). Otherwise the surfaces are the whole raw
               command text with the -R/--repo and -F/--body-file options and values removed,
               and with the cd/pushd targets and -C values before gh removed — PR text has no
               push backstop, so over-reading is accepted — plus each -F/--body-file file, read
               relative to where gh runs (each candidate directory), never to the clone -R
               picks; a body file that opens nowhere fails closed.
  git commit|push|merge|cherry-pick|rebase|am|revert
               no surfaces — the git hooks scan. It denies an invocation that bypasses or
               disables them: --no-verify on commit, merge, am or push (revert and cherry-pick
               have no such option); -n on commit or am (where it means --no-verify); a -c or
               --config-env override of core.hooksPath or hook.* in the git prefix; any
               GIT_CONFIG* variable assigned or unset (unset, env -u) before the verb. It denies
               when `git hook list pre-commit` (and pre-push, for a push) in the target does not
               list leak-gate-pre-commit (leak-gate-pre-push) as enabled: one listed as disabled
               denies naming its hook.<name>.enabled setting and how to find where it is set; one
               unlisted, as under a git older than 2.54 without `git hook list`, means the hooks
               are not active in this session. Otherwise it is silent. This mode's git queries
               run in the environment the session's Bash calls get: the hook's own with each
               *.sh file in <config dir>/session-env/<session_id>/ sourced in name order, where
               <config dir> is $CLAUDE_CONFIG_DIR or ~/.claude, or the hook's own alone when that
               directory is absent or the id is not a plain name. When those files cannot be
               sourced, the queries run in the hook's own environment without its
               GIT_CONFIG_COUNT, KEY and VALUE entries. The files are trusted
               input: they run in a shell this gate reads its answer from.

Tree mode, `--tree <dir> --hub <hub root> [--deny <file>] [--exclude-standard]`: a whole tree,
checked on request. The files are what `git -C <dir> ls-files -z --cached --others` lists — tracked,
untracked and ignored alike — or, with --exclude-standard, what it lists with that option added,
which leaves out the untracked files git's standard ignore rules match. It runs with LC_ALL=C and
without GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE and every GIT_*_PATHSPECS. Surfaces: each listed
path's text relative to <dir>; each regular file's content, read from the working tree (not the
index) as utf-8 with every undecodable byte replaced, line by line as <path>:<n>; each symlink's
target text. A symlink is never followed. A finding too: a path whose real path leaves the real
<dir> (through a symlinked directory; its content is not read), and a symlink that resolves outside
it. A tracked path absent from the working tree is skipped; a listed directory (a submodule, an
untracked nested repository) is a finding, since it is not read. The hub rules are those of --hub,
which must be a hub root; <dir> need not sit in any hub. Warnings are dropped: whole files fire them
on most prose. --deny names a file of terms, one per line, # lines and blank lines skipped, a term
line holding whitespace then # refused, each stripped and matched case-insensitively, its words
across any whitespace run, a file's line breaks and # comment leaders included, and at an edge that
is an ASCII letter or digit only where no letter or digit touches it; every surface is checked
against it. Exit 0 clean; 1 findings, every one reported on stderr; 2 it cannot run, the cause on
stderr: an option missing, repeated or empty; --hub no hub root; git listing no file; a --deny file
missing, unreadable, without a term or with a line holding whitespace then # (an empty list is a
missing gate); git ls-files failing, as outside a work tree; any internal error, a listed file that
cannot be read included; and, from leak-gate.sh wherever the tree sits, python3 missing or exiting
other than 0, 1 or 2. Limits: denylist terms are literal, never patterns or spellings around them; a
term wrapped behind a comment leader other than # is not seen; a binary file is read as text with
replacement characters, so a term split by a non-utf-8 byte or held in a compressed format is not
seen.

Block (deny): <P>-<12 hex> for P in every mani.yaml TASK_PREFIX, the hub tier's Task prefix, FEAT
and STEP; a shorter or counter-era <P>-<suffix> only when it resolves to a hub entity (task dir,
feature dir, step anchor; a hex prefix of at least 6 resolves, git-short-SHA style) and is not a
ticket-keyed task (Source: ticket:<same key>) — so a tracker key that is no hub task passes; a
<repo-key>:<P>-<suffix> ref for any of those P, the prefix matched case-sensitively (svc:feat-x
and an image tag such as o/svc:PR-42 pass); a hub specs/ path, by the same resolution test: only
when it names something below the layout that exists in this hub (a repo key's docs, a feature
dir, a sink entry), so the generic layout the corpus documents passes; the hub name; a path under
the running user's home (the gate runs on each person's machine, so each blocks their own;
/home/node and the like pass).
Warn (additionalContext, never "allow"; stderr in git mode): the word "hub" outside the hub's
repo keys — except toward a repo whose mani.yaml project env sets LEAK_GATE_HUB_WORD: allow, in its
clone, a linked worktree of it, or a checkout at its mani.yaml path followed by @<slug>. That is set
where "hub" is the repo's own documented vocabulary, so its readers have the referent and the
warning fires on correct text, which gets it ignored; every block above still applies there.
\\n, \\r and \\t escapes in any surface are read as spaces.
Out of reach: a pointer to hub-side state by slug or naming nothing, unless it uses the word
"hub"; core/review.md §Scope by artifact checks for those.

Limits, accepted: a human's own git is ungated, having no such env. A symlinked clone is gated in
git mode only when git runs from its top level, the one place the shell keeps the logical $PWD.
Bypass forms PreToolUse does not detect, each skipping the hooks or hiding commits from pre-push's
range: sudo; env -i (env -, --ignore-environment); export -n; a git config write or a .git/config
append earlier in the same command; a --config-env or other global option spaced from its value (git
--config-env hook.x=V push, git --namespace n push); an alias; a quoted subcommand (git "push"); a
variable ($GIT push); ANSI-C quoting ($'push'); forged remote-tracking refs; a bypass flag after a
multi-line message (git commit -m "$(cat <<'EOF' … EOF)" --no-verify, or a quoted message with a
newline), the invocation's text ending at the first newline. A cd/pushd target built by expansion is
not evaluated: the invocation is checked from the other candidate directories. A quoted cd target
holding a space inside a -c argument is read dequoted only up to the space. Over-detection,
accepted (a leak gate errs toward denying): a git or gh command named inside quoted text or a
heredoc body is read as an invocation, so a message that mentions git push --no-verify denies; a
command that cds into the hub is also checked from a clone's session cwd; a cd target before gh
that only the wider readings find is read as PR text; an escaped \\$ outside
single quotes in gh text is denied, and so is gh in backticks (`gh …`), where $(gh …) is read. Text
removed with a -R value, or with a cd target or -C value before gh, is not scanned. gh api writes
are not covered.

Fail mode, PreToolUse: an invocation that cannot be evaluated denies — neither the first
reading's directory nor the session cwd existing while a hub sits above the session cwd (one of
the two missing, such as a cd into a dir the command creates, is skipped while the other exists;
a wider reading's directory does not count here; a -R clone checked out in none of the places
above, with the fix named), and a gated gh body file that opens nowhere. Output is json.dumps only; exit is 0. leak-gate.sh decides when python3 is missing or
crashes, in the git and PreToolUse modes; there, a worktree outside the hub whose clone keeps its git dir elsewhere
(--separate-git-dir) passes.
"""
import getpass
import glob
import json
import os
import re
import secrets
import shlex
import subprocess
import sys

VAL = r"""(?:"[^"]*"|'[^']*'|\S+)"""
GIT_PFX = (r"""(?<![\w.-])["']?git["']?((?:\s+(?:-[Cc]\s+""" + VAL + r"|--(?:git-dir|work-tree)(?:=|\s+)" + VAL
           + r"|-\S+))*)\s+")
GIT_INV = re.compile(GIT_PFX + r"(commit|push|merge|cherry-pick|rebase|am|revert)(?![\w.=-])")
GH_INV = re.compile(r"""(?<![\w.-])["']?gh["']?((?:\s+(?:-R\s+""" + VAL + r"|--repo(?:=|\s+)" + VAL
                    + r"|-\S+))*)\s+pr\s+(create|edit|comment|review|merge|close)(?![\w.=-])")
CD_TARGET = r"""\s*(?:cd|pushd)\s+("[^"]*"|'[^']*'|[^\s;&|)]+)"""
CD_TARGET_DEQUOTED = r"[\s;]*(?:cd|pushd)[\s;]+([^\s;&|)]+)"
SEP = r"(?:^|[;&|(]|\n)"
SEP_BLOCK = r"(?:^|[;&|({]|\n|(?<![\w-])(?:then|do|else)\s)"
SEP_COND = r"(?:^|[;&|({!]|\n|(?<![\w-])(?:then|do|else|if|elif|while|until)\s)"
CD = re.compile(SEP + CD_TARGET)
CD_READINGS = [(CD, False)] + [(re.compile(s + t), dq) for s in (SEP_BLOCK, SEP_COND)
                               for t, dq in ((CD_TARGET, False), (CD_TARGET_DEQUOTED, True))]
GIT_OPT = re.compile(r"\s+(?:-C\s+(" + VAL + r")|-c\s+" + VAL + r"|--git-dir(?:=|\s+)(" + VAL + r")|--work-tree(?:=|\s+)"
                     + VAL + r"|-\S+)")
SEG_END = re.compile(r"&&|\|\||[;|]|(?<!\\)\n")
GH_REPO = re.compile(r"(?<!\S)(?:-R|--repo)(?:=|\s+)(" + VAL + ")")
GH_BODY = re.compile(r"(?<!\S)(?:-F|--body-file)(?:=|\s+)" + VAL)
DASH_C = re.compile(r"(?<!\S)-C\s+" + VAL)
SLUG = re.compile(r"(?:[a-z][a-z0-9+.-]*://[\w.@:-]+/|git@[\w.-]+:|[\w.-]+/)?[\w.-]+/[\w.-]+/?", re.I)
PR_URL = re.compile(r"https?://[\w.-]+/([\w.-]+)/([\w.-]+)/pull/\d+")
CFG_OVERRIDE = re.compile(r"""(?:-c\s*|--config-env(?:=|\s+))["']?(?:core\.hookspath|hook\.)\S*""", re.I)
CFG_ENV = re.compile(r"(?<![\w$])GIT_CONFIG\w*=|(?:\bunset\s+(?:-v\s+)?|(?<!\S)-u\s*|--unset[=\s])GIT_CONFIG\w*")
QUOTED_HEREDOC = re.compile(r"""\$\(\s*cat\s+<<-?\s*(['"])([\w.-]+)\1[ \t]*\n(?:.*?\n)?[ \t]*\2[ \t]*\n\s*\)""", re.S)
QUOTED = re.compile(r"""'[^']*'|"(?:[^"\\]|\\.)*\"""", re.S)
SUBST_OPEN = re.compile(r"\$\(\s*$")
EXPANDS = re.compile(r"\$[({]?[\w@*#?!$-]*|`[^`]*`?|/dev/stdin")
STDIN = re.compile(r"(?<!\S)(?:-F\s*|--body-file(?:=|\s+))-(?!\S)|<+[&(]?\s*[^\s;&|<>()]*")
NO_VERIFY = re.compile(r"--no-veri(?:fy?)?")
NO_VERIFY_VERBS = {"commit", "merge", "am", "push"}
N_IS_NO_VERIFY = {"commit", "am"}
SCISSORS = re.compile(r"^# -+ >8 -+$")
HOOK = "leak-gate-"
SPECS_PATH = re.compile(r"(?<![\w.-])specs(?:/[A-Za-z0-9_.@-]+)+")
LAYOUT_DIRS = ["repo-docs", "features", "epics", "system", "workflows", "system/decisions", "system/gotchas"]
LAYOUT = set(LAYOUT_DIRS) | {d + "/" + g for d in LAYOUT_DIRS for g in ("AGENTS.md", "CLAUDE.md", ".gitkeep")} | {
    "system/dependency-graph.md", "system/contracts.md", "system/glossary.md", "system/external-docs.md",
    "registry.md", "backlog.md", "AGENTS.md", "CLAUDE.md"}
HUB_WORD = re.compile(r"(?<![A-Za-z0-9_])hub(?![A-Za-z0-9_])", re.I)
TOKEN_CH = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
HEX = re.compile(r"[0-9a-f]+")
BYPASS = "bypasses the leak gate's git hooks"
INACTIVE = "not listed by git hook list"
DISABLED = "disabled in git config"
UNREAD = "PR text the gate cannot read"


def home_re():
    homes = {os.path.realpath(os.path.expanduser("~")), os.path.expanduser("~")}
    try:
        user = getpass.getuser()
        homes |= {"/Users/" + user, "/home/" + user}
    except Exception:
        pass
    homes = sorted((h for h in homes if h.count("/") >= 2), key=len, reverse=True)
    return re.compile(r"(?<![\w.])(?:" + "|".join(map(re.escape, homes)) + r")(?![\w.-])") if homes else None


HOME_PATH = home_re()


GIT_ENV = None  # PreToolUse: the session's Bash environment (session_env); None is this process's


def git(where, *args):
    """git run in a dir, or against a (dir, absolute git dir) pair as gate_hub returns."""
    pre = ["-C", where] if isinstance(where, str) else ["-C", where[0], "--git-dir=" + where[1]]
    r = subprocess.run(["git"] + pre + list(args), capture_output=True, env=GIT_ENV)
    # decoded by hand: text=True translates a bare \r in content into a line break
    return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else None


def unquote(s):
    return s[1:-1] if len(s) >= 2 and s[0] == s[-1] and s[0] in "'\"" else s


def resolve(base, p):
    return os.path.normpath(os.path.join(base, os.path.expanduser(unquote(p))))


def slug_of(url):
    s = re.sub(r"^[a-z+]+://", "", url.strip().lower()).rstrip("/").removesuffix(".git")
    return "/".join(re.split(r"[/:]", s)[-2:])


def find_hub(start, real=True):
    d = os.path.realpath(start) if real else os.path.abspath(start)
    while True:
        a = os.path.join(d, "AGENTS.md")
        if os.path.isfile(a):
            with open(a, encoding="utf-8", errors="replace") as f:
                if "Hub structure version" in f.read():
                    return d
        parent = os.path.dirname(d)
        if parent == d:
            return None
        d = parent


def clone_hub(path, real=True):
    """The hub whose repos/ holds path, or None."""
    hub = find_hub(path, real)
    p = os.path.realpath(path) if real else os.path.abspath(path)
    return hub if hub and p.startswith(os.path.join(hub, "repos") + os.sep) else None


class Hub:
    def __init__(self, root):
        self.root = root
        agents = open(os.path.join(root, "AGENTS.md"), encoding="utf-8", errors="replace").read()
        agents = agents[agents.find("## Hub Settings"):] if "## Hub Settings" in agents else agents
        m = re.search(r"Hub name\W*\s*([A-Za-z0-9_.-]+)", agents)
        self.name = m.group(1) if m else os.path.basename(root)
        prefixes = {"FEAT", "STEP"}
        m = re.search(r"Task prefix\W*\s*([A-Z][A-Z0-9]*)", agents)
        if m:
            prefixes.add(m.group(1))
        self.keys, self.urls, self.paths, self.word_allow = {self.name}, {}, {}, set()
        mani = os.path.join(root, "mani.yaml")
        if os.path.isfile(mani):
            key, in_projects = None, False
            for line in open(mani, encoding="utf-8", errors="replace"):
                line = line.split(" #")[0].rstrip()
                if line.startswith("#"):
                    continue
                if re.match(r"^\S", line):
                    in_projects = line.startswith("projects:")
                    continue
                m = re.match(r"^  ([A-Za-z0-9_.-]+):\s*$", line)
                if in_projects and m:
                    key = m.group(1)
                    self.keys.add(key)
                    continue
                m = re.match(r"^\s+url:\s*['\"]?([^'\"\s]+)", line)
                if in_projects and key and m:
                    self.urls[key] = m.group(1)
                m = re.match(r"^\s+path:\s*['\"]?([^'\"\s]+)", line)
                if in_projects and key and m:
                    self.paths[key] = os.path.join(root, m.group(1))
                m = re.match(r"^\s+TASK_PREFIX:\s*['\"]?([A-Za-z0-9]+)", line)
                if m:
                    prefixes.add(m.group(1).upper())
                m = re.match(r"^\s+LEAK_GATE_HUB_WORD:\s*['\"]?([A-Za-z]+)", line)
                if in_projects and key and m and m.group(1).lower() == "allow":
                    self.word_allow.add(key)
        self.prefixes = sorted(prefixes, key=len, reverse=True)
        self.id_re = re.compile(
            r"(?<![A-Za-z0-9])(" + "|".join(map(re.escape, self.prefixes)) + r")-([0-9a-z]+)(?![0-9A-Za-z])", re.I)
        self.ref_re = re.compile(
            r"(?<![\w.-])(?:" + "|".join(map(re.escape, sorted(self.keys, key=len, reverse=True)))
            + r"):(?:" + "|".join(map(re.escape, self.prefixes)) + r")-[0-9A-Za-z]+(?![0-9A-Za-z])")
        self.name_re = re.compile(r"(?<![\w.-])" + re.escape(self.name) + r"(?![\w-])", re.I)
        self.entities, self.tickets = set(), set()
        for d in glob.glob(os.path.join(root, "specs", "repo-docs", "*", "tasks", "*", "")):
            name = os.path.basename(os.path.dirname(d))
            self.entities.add(name)
            s = os.path.join(d, "summary.md")
            if os.path.isfile(s):
                src = re.search(r"^Source:[ \t]*ticket:(\S+)", open(s, encoding="utf-8", errors="replace").read(), re.M)
                if src and src.group(1) == name:
                    self.tickets.add(name)
        for d in glob.glob(os.path.join(root, "specs", "features", "FEAT-*")):
            m = re.match(r"(FEAT-[0-9a-z]+)-", os.path.basename(d))
            if m:
                self.entities.add(m.group(1))
            fd = os.path.join(d, "feature.md")
            if os.path.isfile(fd):
                self.entities.update(re.findall(r"\{#(STEP-[0-9a-z]+)\}", open(fd, encoding="utf-8", errors="replace").read()))

    def resolves(self, ident):
        if ident in self.tickets:
            return False
        if ident in self.entities:
            return True
        suf = ident.split("-", 1)[1]
        if len(suf) >= 6 and HEX.fullmatch(suf):
            return any(e.startswith(ident) and e not in self.tickets for e in self.entities)
        return False

    def concrete(self, path):
        parts = path.rstrip("./").split("/")[1:]
        for i in range(len(parts), 0, -1):
            rel = "/".join(parts[:i])
            if rel in LAYOUT:
                return False
            if os.path.exists(os.path.join(self.root, "specs", rel)):
                return True
        return False

    def word_ok(self, dirs):
        """True when one of dirs lies in a repo whose mani.yaml env sets LEAK_GATE_HUB_WORD: allow:
        at its mani.yaml path, or in a checkout at <path>@<slug> (a full clone has its own git dir,
        so clone_dirs cannot lead to its mani.yaml path)."""
        real = [os.path.realpath(d) for d in dirs if d]
        for key in self.word_allow:
            path = self.paths.get(key, os.path.join(self.root, "repos", key))
            bare = path.rstrip(os.sep)
            beside = os.path.join(os.path.realpath(os.path.dirname(bare)), os.path.basename(bare))
            sep = re.escape(os.sep)
            slug = "@[^" + sep + "]+"
            at = re.compile("(?:" + re.escape(os.path.realpath(path)) + "(?:" + slug + ")?|"
                            + re.escape(beside) + slug + ")(?:" + sep + "|$)")
            if any(at.match(c) for c in real):
                return True
        return False

    def scan(self, text, word_ok=False):
        """Return (blocks, warns): lists of (matched text, class)."""
        blocks = []
        for m in self.id_re.finditer(text):
            ident = m.group(1).upper() + "-" + m.group(2).lower()
            suf = m.group(2).lower()
            if (len(suf) == 12 and HEX.fullmatch(suf)) or self.resolves(ident):
                blocks.append((m.group(0), "hub ID"))
        blocks += [(m.group(0), "hub task ref") for m in self.ref_re.finditer(text)]
        blocks += [(m.group(0), "hub specs/ path") for m in SPECS_PATH.finditer(text) if self.concrete(m.group(0))]
        blocks += [(m.group(0), "hub name") for m in self.name_re.finditer(text)]
        if HOME_PATH:
            blocks += [(m.group(0), "home-directory path") for m in HOME_PATH.finditer(text)]
        allow = {k.lower() for k in self.keys}
        warns = []
        for m in [] if word_ok else HUB_WORD.finditer(text):
            a, b = m.start(), m.end()
            while a > 0 and text[a - 1] in TOKEN_CH:
                a -= 1
            while b < len(text) and text[b] in TOKEN_CH:
                b += 1
            tok = text[a:b]
            if tok.strip(".-_").lower() not in allow:
                warns.append((tok, "the word hub"))
        return blocks, warns


_HUBS = {}


def hub_of(root):
    if root not in _HUBS:
        _HUBS[root] = Hub(root)
    return _HUBS[root]


def scan_surfaces(h, surfaces, word_ok=False):
    blocks, warns = [], []
    for where, text in surfaces:
        b, w = h.scan(re.sub(r"\\[nrt]", " ", text), word_ok)
        blocks += [(where, t, c) for t, c in b]
        warns += [(where, t, c) for t, c in w]
    return blocks, warns


def owner_of(gitdir):
    """The clone a git dir belongs to: the parent of a .git dir, else the git dir itself."""
    return os.path.dirname(gitdir) if os.path.basename(gitdir) == ".git" else gitdir


def gate_hub(d):
    """(hub, (dir, absolute git dir)) when the repo git sees from d — GIT_DIR included — is a
    clone under a hub's repos/, else (None, None). The pair is what later git queries run on."""
    gd = (git(d, "rev-parse", "--absolute-git-dir") or "").strip()
    if not gd:
        return None, None
    common = (git(d, "rev-parse", "--path-format=absolute", "--git-common-dir") or "").strip()
    top = (git(d, "rev-parse", "--show-toplevel") or "").strip()
    ctx = (top or d, gd)
    for g in dedupe([gd, common]):
        hub = g and clone_hub(owner_of(g))
        if hub:
            return hub, ctx
    if not top or find_hub(top) == os.path.realpath(top):
        # no work tree outside a hub, or the hub's own repo
        # (a non-repo dir under repos/ resolves to it)
        return None, None
    for path, real in ((d, False), (top, True)):
        hub = clone_hub(path, real)
        if hub:
            return hub, ctx
    return None, None


def clone_dirs(ctx):
    """Where the gated repo lives: the git common dir's owner (a linked worktree's clone), and the
    worktree top, for Hub.word_ok."""
    common = (git(ctx, "rev-parse", "--path-format=absolute", "--git-common-dir") or "").strip()
    return dedupe(([owner_of(common)] if common else []) + [ctx[0]])


def clone_dir(h, key):
    """Where mani.yaml project key is checked out: its mani.yaml path; else, as in a hub worktree,
    which holds no plain clones, a repos/<key>@* checkout beside that path, then the main hub's
    clone, found through the hub repo's git common dir. A checkout that is gated wins over one that
    only exists; the mani.yaml path when none exists."""
    path = h.paths.get(key, os.path.join(h.root, "repos", key))
    cands = [path] + sorted(glob.glob(glob.escape(path) + "@*"))
    common = (git(h.root, "rev-parse", "--path-format=absolute", "--git-common-dir") or "").strip()
    main = common and os.path.realpath(owner_of(common))
    if main and main != h.root and find_hub(main) == main:
        mh = hub_of(main)
        cands.append(mh.paths.get(key, os.path.join(mh.root, "repos", key)))
    found = [c for c in cands if os.path.isdir(c)]
    return next((c for c in found if gate_hub(c)[0]), found[0] if found else path)


def dedupe(items):
    seen, out = set(), []
    for it in items:
        if it not in seen:
            seen.add(it)
            out.append(it)
    return out


def render(items, limit=20):
    lines = ["- %s: `%s` (%s)" % it for it in items[:limit]]
    if limit is not None and len(items) > limit:
        lines.append("- … %d more" % (len(items) - limit))
    return "\n".join(lines)


def report(blocks, warns, error_lead):
    """(deny reason or "", warning text or "")."""
    warn_txt = ("Leak gate warning — the word \"hub\" in a shared repo usually points at hub-side "
                "state its readers do not have; rephrase unless it names something they know:\n"
                + render(warns)) if warns else ""
    groups = [
        ([x for x in blocks if x[0] != "gate" and x[2] not in (BYPASS, INACTIVE, DISABLED, UNREAD)],
         "Leak gate: hub identifiers or pointers bound for a shared repo. Its readers do not have the "
         "hub — rewrite without them (task, feature and step IDs, hub specs/ paths, the hub name, "
         "home-directory paths):"),
        ([x for x in blocks if x[2] == BYPASS],
         "Leak gate: this command bypasses or disables the leak gate's git hooks in a hub clone — "
         "drop the override:"),
        ([x for x in blocks if x[2] == INACTIVE],
         "Leak gate: the leak gate's git hooks are not active in this session. They need git 2.54 or "
         "later (config-based hooks and `git hook list`) — upgrade an older git; rig's SessionStart "
         "hook defines them, so otherwise check that the rig plugin is enabled and start a new session:"),
        ([x for x in blocks if x[2] == DISABLED],
         "Leak gate: a leak gate git hook is disabled by its hook.<name>.enabled setting (a false "
         "value) in git config — remove that setting; `git config --show-origin --get-all "
         "hook.<name>.enabled` run in the repo shows the file that sets it:"),
        ([x for x in blocks if x[2] == UNREAD],
         "Leak gate: this gh command takes PR text from shell expansion, stdin or a pipe, which the "
         "gate cannot read — write the text to a file and pass it with --body-file, or use a literal "
         "value (a $(cat <<'EOF' … EOF) heredoc with a quoted delimiter is read as literal text):"),
        ([x for x in blocks if x[0] == "gate"], error_lead),
    ]
    reason = "\n\n".join(lead + "\n" + render(items) for items, lead in groups if items)
    return reason, warn_txt


# --- git mode ---

def added_lines(patch, label=""):
    """(where, text) for each added line of a -U0 patch; a combined (merge) diff's lines count
    only when new against every parent. A +++ line is a file header only between a diff line and
    the first @@: inside a hunk every line carries a prefix, so none starts with diff or @@."""
    out, path, n, np, head = [], None, 0, 1, False
    for line in patch.split("\n"):
        if line.startswith("diff "):
            head = True
        elif head and line.startswith("+++ "):
            path = line[6:] if line.startswith("+++ b/") else line[4:]
        elif line.startswith("@@"):
            head = False
            np = len(line) - len(line.lstrip("@")) - 1
            m = re.search(r" \+(\d+)", line)
            n = int(m.group(1)) if m else 0
        elif path and len(line) >= np and line[:np] == "+" * np:
            out.append(("%sadded line %s:%d" % (label, path, n), line[np:]))
            n += 1
        elif path and "-" not in line[:np] and not line.startswith("\\"):
            n += 1  # a \ line marks a missing final newline, not a line
    return out


def need(out, what):
    if out is None:
        raise RuntimeError(what + " failed")
    return out


TEXT = ["--no-color", "--text", "--no-textconv", "--no-ext-diff"]
LOG = ["-c", "log.showRoot=true", "log"]


def commit_surfaces(ctx):
    diff = need(git(ctx, "diff", "--cached", "-U0", "-M", *TEXT), "git diff --cached")
    paths = need(git(ctx, "diff", "--cached", "-M", "--name-only", "-z", "--diff-filter=AR"), "git diff --cached")
    return added_lines(diff) + [("added path", p) for p in paths.split("\0") if p]


def message_surfaces(path):
    keep = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if SCISSORS.match(line.rstrip("\n")):
                break
            if not line.startswith("#"):
                keep.append(line)
    return [("commit message", "".join(keep))]


def chunks(log, mark):
    """[(sha, body)] for `git log --format=<mark>%h...` output; mark is drawn per run, so no
    content (a NUL in a binary file's line included) can produce it."""
    out = []
    for c in log.split(mark)[1:]:
        sha, _, body = c.partition("\n")
        out.append((sha.strip(), body))
    return out


def push_surfaces(ctx, remote, refs):
    known = remote in (git(ctx, "remote") or "").split()
    out, tips, have = [], [], ["--remotes=%s" % remote if known else "--remotes"]
    for line in refs:
        f = line.split()
        if len(f) != 4:
            continue
        _, lsha, rref, rsha = f
        if rsha.strip("0") and git(ctx, "cat-file", "-e", rsha + "^{commit}") is not None:
            have.append(rsha)
        if not lsha.strip("0") or rref.startswith("refs/tags/"):
            continue
        out.append(("branch name", re.sub(r"^refs/heads/", "", rref)))
        tips.append(lsha)
    if not tips:
        return out
    rng = dedupe(tips) + ["--not"] + dedupe(have) + ["--"]
    what = "listing the pushed commits"
    mark = "leak-gate-" + secrets.token_hex(16) + ":"
    log = need(git(ctx, *LOG, "--format=" + mark + "%h%n%B", *rng), what)
    out += [("pushed message " + sha, msg) for sha, msg in chunks(log, mark)]
    patch = need(git(ctx, *LOG, "--format=" + mark + "%h", "-p", "-U0", "--cc", "-M", *TEXT, *rng), what)
    for sha, body in chunks(patch, mark):
        out += added_lines(body, "pushed %s " % sha)
    names = need(git(ctx, *LOG, "--format=" + mark + "%h", "--name-status", "--diff-filter=AR", "--cc", "-M", "--no-color",
                     *rng), what)
    for sha, body in chunks(names, mark):
        out += [("pushed %s added path" % sha, l.split("\t")[-1]) for l in body.splitlines() if "\t" in l]
    return out


def git_mode(argv):
    cwd = os.getcwd()
    pwd = os.environ.get("PWD", "")
    hub = None
    try:
        logical = pwd if os.path.isabs(pwd) and os.path.exists(pwd) and os.path.samefile(pwd, cwd) else cwd
        hub, ctx = gate_hub(logical)
        if not hub:
            return 0
        event, args = argv[0], argv[1:]
        if event == "pre-commit":
            surfaces = commit_surfaces(ctx)
        elif event == "commit-msg":
            surfaces = message_surfaces(os.path.join(cwd, args[0]))
        elif event == "pre-push":
            surfaces = push_surfaces(ctx, args[0], sys.stdin.read().splitlines())
        else:
            raise RuntimeError("unknown hook event " + event)
        h = hub_of(hub)
        blocks, warns = scan_surfaces(h, surfaces, h.word_ok(clone_dirs(ctx)))
    except Exception as e:
        try:
            env_gd = os.environ.get("GIT_DIR")
            gated = hub or clone_hub(cwd) or (env_gd and clone_hub(owner_of(resolve(cwd, env_gd))))
        except Exception:
            gated = True
        if not gated:
            return 0
        blocks, warns = [("gate", " ".join(argv[:1]) or "git hook", "could not be evaluated: %s" % e)], []
    reason, warn_txt = report(dedupe(blocks), dedupe(warns),
                              "Leak gate could not check this git operation, so it is stopped — fix the cause:")
    text = "\n\n".join(t for t in (reason, warn_txt) if t)
    if text:
        sys.stderr.write(text + "\n")
    return 1 if reason else 0


# --- PreToolUse mode ---

def seg_end(cmd, pos):
    m = SEG_END.search(cmd, pos)
    return m.start() if m else len(cmd)


def words(cmd, a, b):
    """The shell words of cmd[a:b]; on unbalanced quotes (a `sh -c` argument cut short), its
    whitespace-separated words with edge quotes stripped."""
    s = cmd[a:b].replace("\\\n", " ")
    try:
        return shlex.split(s)
    except ValueError:
        return [t.strip("'\"") for t in s.split()]


def chain(text, pat, start, cwd):
    """(directory the cd chain before offset start leads to, cd targets built by expansion)."""
    d, expanded = cwd, []
    for c in pat.finditer(text, 0, start):
        p = unquote(c.group(1))
        if p == "-":
            continue
        if "$" in p or "`" in p:
            expanded.append(p)
        d = resolve(d, p)
    return d, expanded


def dequoted(cmd):
    """cmd with every quote character turned into `;`, same length, so a cd inside quoted text —
    a shell -c or eval argument among it — reads as a command."""
    return re.sub("['\"]", ";", cmd)


def chains(cmd, start, cwd):
    """chain() for each reading in CD_READINGS of the cd chain before offset start. Each reading is
    a candidate of its own, so a word in quoted prose that one reading takes for a cd cannot take
    away what another finds."""
    dq = dequoted(cmd)
    return [chain(dq if d else cmd, pat, start, cwd) for pat, d in CD_READINGS]


def bases(cmd, start, cwd):
    """The candidate directories an invocation at start runs in: after each cd chain, and cwd."""
    return dedupe([d for d, _ in chains(cmd, start, cwd)] + [cwd])


def settled(cmd, start, cwd):
    """The candidates an unresolvable invocation is judged by: the first reading and cwd. A wider
    reading adds directories to check, never one that lifts the fail-closed deny."""
    return dedupe([chain(cmd, CD, start, cwd)[0], cwd])


def env_value(cmd, name, before):
    """The value of the last `name=` assignment before offset `before` that reaches it: exported,
    or in the same command."""
    v = None
    for e in re.finditer(r"(?:^|\s)(export\s+)?" + name + r"=([^\s;&|)]+)", cmd[:before]):
        if e.group(1) or SEG_END.search(cmd, e.end(), before) is None:
            v = e.group(2)
    return v


def git_dirs(cmd, m, base):
    """The dir whose repo a git invocation match acts on."""
    d, gd = base, None
    v = env_value(cmd, "GIT_DIR", m.start())
    if v:
        gd = resolve(base, v)
    for o in GIT_OPT.finditer(m.group(1)):
        if o.group(1):
            d = resolve(d, o.group(1))
        elif o.group(2):
            gd = resolve(d, o.group(2))
    if gd:
        return os.path.dirname(gd) if os.path.basename(gd) == ".git" else gd
    return d


def gh_targets(cmd, m, end):
    """The repo slugs a gh pr invocation names: -R/--repo, GH_REPO=, a PR URL."""
    out = []
    for r in GH_REPO.finditer(cmd, m.start(), end):
        v = unquote(r.group(1))
        if SLUG.fullmatch(v):
            out.append(v)
            break
    v = env_value(cmd, "GH_REPO", m.start())
    if v and SLUG.fullmatch(unquote(v)):
        out.append(unquote(v))
    out += ["%s/%s" % u.groups() for u in PR_URL.finditer(cmd, m.end(), end)]
    return out


def gh_span(s, m):
    """(start, end, piped) of the gh command m matched in s: from the separator before it — or
    from gh itself, when a $( opens right before it — to the first separator after it outside
    quotes, or the ) closing that $( if it comes first; piped when a pipe precedes it."""
    seps = list(SEG_END.finditer(s, 0, m.start()))
    start = seps[-1].end() if seps else 0
    piped = bool(seps) and seps[-1].group(0) == "|"
    stop = len(s)
    if SUBST_OPEN.search(s, start, m.start()):
        start, stop = m.start(), subst_close(s, m.start())
    for e in SEG_END.finditer(s, m.end(), stop):
        try:
            shlex.split(s[start:e.start()])
            return start, e.start(), piped
        except ValueError:
            pass
    return start, stop, piped


def subst_close(s, i):
    """Index of the ) closing the $( that s[i:] runs inside; len(s) when none closes it."""
    stack, j = ["("], i
    while j < len(s):
        c = s[j]
        if c == "\\":
            j += 2
            continue
        if stack[-1] == '"':
            if c == '"':
                stack.pop()
            elif s.startswith("$(", j):
                stack.append("(")
                j += 1
        elif c == "'":
            k = s.find("'", j + 1)
            if k < 0:
                break
            j = k
        elif c in "\"(":
            stack.append(c)
        elif c == ")":
            stack.pop()
            if not stack:
                return j
        j += 1
    return len(s)


def blank_single(seg):
    """seg with each single-quoted span outside double quotes blanked: nothing expands there."""
    out, i, dq = [], 0, False
    while i < len(seg):
        c = seg[i]
        if c == "\\":
            out.append(seg[i:i + 2])
            i += 2
            continue
        if c == "'" and not dq:
            j = seg.find("'", i + 1)
            if j < 0:
                break  # unterminated: the rest stays as it is
            out.append(" " * (j - i + 1))
            i = j + 1
            continue
        dq ^= c == '"'
        out.append(c)
        i += 1
    return "".join(out) + seg[i:]


def unreadable(s, a, b, piped):
    """What in a gh command's own text s[a:b] the gate cannot read as literal text: an expansion
    ($, backtick), stdin (/dev/stdin, `-F -`, a < redirection outside quotes) or a pipe into it."""
    seg = s[a:b]
    out = [x.group(0) for x in EXPANDS.finditer(blank_single(seg))] + [x.group(0) for x in STDIN.finditer(QUOTED.sub(" ", seg))]
    return out + ["|"] * piped


def gh_surfaces(cmd, masked, m, end, cwd):
    """The raw command text — cd/pushd targets and -C values before gh dropped — and each body
    file; options are read from masked, where an accepted heredoc body is blanked."""
    pre = DASH_C.sub(" ", CD.sub(lambda c: c.group(0)[:c.start(1) - c.start(0)] + " ", cmd[:m.start()]))
    text = GH_BODY.sub(" ", GH_REPO.sub(" ", pre + cmd[m.start():]))
    out = [("gh pr text", text)]
    toks = words(masked, m.end(), end)
    for k, t in enumerate(toks):
        if t in ("-F", "--body-file"):
            val = toks[k + 1] if k + 1 < len(toks) else ""
        elif t.startswith("--body-file="):
            val = t.split("=", 1)[1]
        elif t.startswith("-F") and not t.startswith("--"):
            val = t[2:].removeprefix("=")
        else:
            continue
        for b in bases(cmd, m.start(), cwd):
            try:
                with open(resolve(b, val), encoding="utf-8", errors="replace") as f:
                    out.append(("gh body file " + val, f.read()))
                break
            except OSError:
                pass
        else:
            raise RuntimeError("the body file %s cannot be read" % val)
    return out


def git_checks(cmd, m, end, ctx):
    verb = m.group(2)
    where = "git " + verb
    out = [(where, o.group(0), BYPASS) for o in CFG_OVERRIDE.finditer(m.group(1))]
    out += [(where, e.group(0), BYPASS) for e in CFG_ENV.finditer(cmd, 0, m.start())]
    for t in words(cmd, m.end(), end):
        if t == "--":
            break
        if verb in NO_VERIFY_VERBS and NO_VERIFY.fullmatch(t):
            out.append((where, t, BYPASS))
        elif verb in N_IS_NO_VERIFY and re.fullmatch(r"-[A-Za-z0-9]+", t) and "n" in re.split(r"[mFcCtSup]", t[1:])[0]:
            out.append((where, t, BYPASS))
    for event in ["pre-commit"] + (["pre-push"] if verb == "push" else []):
        listed = [l.split() for l in (git(ctx, "hook", "list", event) or "").splitlines()]
        if [HOOK + event] in listed:
            continue
        if ["disabled", HOOK + event] in listed:
            out.append((ctx[0], "hook.%s%s.enabled" % (HOOK, event), DISABLED))
        else:
            out.append((ctx[0], HOOK + event, INACTIVE))
    return out


def evaluate(cmd, cwd):
    """Return (blocks, warns) as lists of (surface, matched, class)."""
    invs = [("git", m) for m in GIT_INV.finditer(cmd)] + [("gh", m) for m in GH_INV.finditer(cmd)]
    blocks, warns = [], []
    hub_from_cwd = find_hub(cwd)
    masked = QUOTED_HEREDOC.sub(lambda h: " " * len(h.group(0)), cmd)
    for kind, m in invs:
        try:
            if kind == "gh":
                a, end, piped = gh_span(masked, m)
            else:
                end = seg_end(cmd, m.end())
            dirs = bases(cmd, m.start(), cwd)
            need = settled(cmd, m.start(), cwd)
            if kind == "gh":
                named = gh_targets(masked, m, end)
                if named:
                    h = hub_of(hub_from_cwd) if hub_from_cwd else None
                    keys = h and dedupe([k for r in named for k, u in h.urls.items() if slug_of(u) == slug_of(r)])
                    if not keys:
                        continue  # the PR lands in a repo this hub does not hold
                    dirs = need = [clone_dir(h, k) for k in keys]
            seen, missing = set(), {}
            for base in dirs:
                d = git_dirs(cmd, m, base) if kind == "git" else base
                if not os.path.isdir(d):
                    missing[base] = d
                    continue
                hub, ctx = gate_hub(d)
                if not hub or ctx[1] in seen:
                    continue
                seen.add(ctx[1])
                if kind == "git":
                    blocks += git_checks(cmd, m, end, ctx)
                elif unreadable(masked, a, end, piped):
                    blocks += [("gh pr " + m.group(2), x, UNREAD) for x in unreadable(masked, a, end, piped)]
                else:
                    gh_hub = hub_of(hub)
                    b, w = scan_surfaces(gh_hub, gh_surfaces(cmd, masked, m, end, cwd),
                                         gh_hub.word_ok(clone_dirs(ctx)))
                    blocks, warns = blocks + b, warns + w
            if all(b in missing for b in need) and hub_from_cwd:
                hint = (" — no checkout of %s at its mani.yaml path, as repos/<key>@*, or in the main hub; "
                        "run gh from a checkout of %s without -R/--repo" % (named[0], named[0])) if kind == "gh" and named else ""
                raise RuntimeError("cannot resolve the target directory " + missing[need[0]] + hint)
        except Exception as e:  # unevaluable relevant invocation: fail closed
            blocks.append(("gate", "%s %s" % (kind, m.group(2)), "could not be evaluated: %s" % e))
    return dedupe(blocks), dedupe(warns)


def session_env(sid):
    """The environment a Bash call in session sid sees: this process's, with each *.sh file
    Claude Code keeps for the session sourced in name order. When the files cannot be sourced,
    this process's without its GIT_CONFIG_COUNT/KEY/VALUE entries."""
    if not isinstance(sid, str) or not sid or sid in (".", "..") or "/" in sid:
        return None
    cfg = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
    d = os.path.join(cfg, "session-env", sid)
    if not os.path.isdir(d):
        return None
    files = sorted(glob.glob(os.path.join(glob.escape(d), "*.sh")))
    script = 'set +e; for f in "$@"; do . "$f" >/dev/null 2>&1 </dev/null; done; exec env -0'
    closed = {k: v for k, v in os.environ.items() if not re.fullmatch(r"GIT_CONFIG_(COUNT|KEY_\d+|VALUE_\d+)", k)}
    try:
        r = subprocess.run(["bash", "-c", script, "bash"] + files, capture_output=True, timeout=10)
    except Exception:
        return closed
    if r.returncode != 0:
        return closed
    env = dict(e.split("=", 1) for e in r.stdout.decode("utf-8", "surrogateescape").split("\0") if "=" in e)
    return env or closed


# --- tree mode ---

ESCAPES = "path escapes the tree"
LINK_OUT = "symlink target outside the tree"
DENIED = "denylisted term"
LISTED_DIR = "a listed directory, not read"
ALNUM = frozenset("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")


class CannotRun(Exception):
    pass


def deny_res(path):
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except (OSError, UnicodeDecodeError) as e:
        raise CannotRun("the denylist %s cannot be read: %s" % (path, e))
    terms = []
    for n, t in enumerate((l.strip() for l in lines), 1):
        if not t or t.startswith("#"):
            continue
        if re.search(r"\s#", t):  # an inline comment would become part of the term, which then never matches
            raise CannotRun("the denylist %s line %d holds whitespace then #, read as an inline comment; put a comment "
                            "on its own line" % (path, n))
        terms.append(t)
    terms = dedupe(terms)
    if not terms:
        raise CannotRun("the denylist %s holds no terms — an empty list is a missing gate" % path)
    return [re.compile(("(?<![A-Za-z0-9])" if t[0] in ALNUM else "") + r"\s+(?:#+\s+)*(?:#+[ \t]*)?".join(map(re.escape, t.split()))
                       + ("(?![A-Za-z0-9])" if t[-1] in ALNUM else ""), re.I) for t in terms]


def tree_paths(top, exclude_standard):
    """Every path git lists under top, tracked or untracked, the ignored ones unless exclude_standard:
    (fs path, text)."""
    env = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE") and not re.fullmatch(r"GIT_[A-Z]+_PATHSPECS", k)}
    env["LC_ALL"] = "C"
    r = subprocess.run(["git", "-C", top, "ls-files", "-z", "--cached", "--others"]
                       + (["--exclude-standard"] if exclude_standard else []), capture_output=True, env=env)
    if r.returncode != 0:
        raise CannotRun("git ls-files in %s failed, not a git work tree? %s"
                        % (top, r.stderr.decode("utf-8", "replace").strip()))
    return [(os.fsdecode(p), p.decode("utf-8", "replace")) for p in dedupe(r.stdout.split(b"\0")) if p]


def inside(p, root):
    return p == root or p.startswith(root.rstrip(os.sep) + os.sep)


TREE_USAGE = "usage: leak-gate.sh --tree <dir> --hub <hub root> [--deny <file>] [--exclude-standard]"


def tree_mode(argv):
    opts = {}
    while argv:
        if argv[0] == "--exclude-standard" and argv[0] not in opts:  # the one option with no value
            opts[argv[0]], argv = True, argv[1:]
            continue
        if len(argv) < 2 or argv[0] not in ("--tree", "--hub", "--deny") or argv[0] in opts or not argv[1]:
            raise CannotRun(TREE_USAGE)
        opts[argv[0]], argv = argv[1], argv[2:]
    if "--tree" not in opts or "--hub" not in opts:
        raise CannotRun(TREE_USAGE)
    root = os.path.realpath(opts["--hub"])
    if not os.path.isdir(root) or find_hub(root) != root:
        raise CannotRun("%s is not a hub root (an AGENTS.md holding \"Hub structure version\")" % opts["--hub"])
    h = hub_of(root)
    deny = deny_res(opts["--deny"]) if "--deny" in opts else []
    top = opts["--tree"]
    real_top = os.path.realpath(top)
    paths = tree_paths(top, "--exclude-standard" in opts)
    if not paths:
        raise CannotRun("git lists no files in %s, so there is nothing the check could pass" % top)
    blocks, surfaces, contents = [], [], []
    for fs, p in paths:
        full = os.path.join(top, fs)
        if not os.path.lexists(full):
            continue
        surfaces.append(("path " + p, p))
        if os.path.islink(full):
            target = os.readlink(full)
            surfaces.append(("symlink " + p, target))
            if not inside(os.path.realpath(full), real_top):
                blocks.append((p, target, LINK_OUT))
            continue
        real = os.path.realpath(full)
        if not inside(real, real_top):
            blocks.append((p, real, ESCAPES))
            continue
        if not os.path.isfile(full):
            blocks.append((p, p, LISTED_DIR))
            continue
        with open(full, "rb") as f:
            contents.append((p, f.read().decode("utf-8", "replace")))
    lines = [("%s:%d" % (p, n), line) for p, text in contents for n, line in enumerate(text.split("\n"), 1)]
    blocks += scan_surfaces(h, surfaces + lines)[0]
    for where, text in surfaces:
        text = re.sub(r"\\[nrt]", " ", text)
        blocks += [(where, m.group(0), DENIED) for r in deny for m in r.finditer(text)]
    for p, text in contents:  # whole, so a term wrapped across lines still matches
        text = re.sub(r"\\[nrt]", " ", text)
        blocks += [("%s:%d" % (p, text.count("\n", 0, m.start()) + 1), " ".join(m.group(0).split()), DENIED)
                   for r in deny for m in r.finditer(text)]
    if not blocks:
        return 0
    sys.stderr.write("Leak gate: this tree carries hub identifiers, denylisted terms or paths that leave it, "
                     "and must not be published until each is removed:\n%s\n" % render(dedupe(blocks), None))
    return 1


def main():
    global GIT_ENV
    if sys.argv[1:2] == ["--git"]:
        sys.exit(git_mode(sys.argv[2:]))
    if sys.argv[1:2] == ["--tree"]:
        try:
            rc = tree_mode(sys.argv[1:])
        except Exception as e:  # an uncaught one would exit 1, which reads as a finding
            sys.stderr.write("Leak gate cannot check the tree: %s\n" % (e if isinstance(e, CannotRun) else repr(e)))
            rc = 2
        sys.exit(rc)
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return
    if not isinstance(payload, dict) or payload.get("tool_name") != "Bash":
        return
    tool_input = payload.get("tool_input")
    cmd = tool_input.get("command") if isinstance(tool_input, dict) else None
    if not isinstance(cmd, str):
        return
    cwd = payload.get("cwd")
    cwd = cwd if isinstance(cwd, str) and cwd else os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd()
    GIT_ENV = session_env(payload.get("session_id"))
    blocks, warns = evaluate(cmd, cwd)
    reason, warn_txt = report(blocks, warns, "Leak gate could not check this command, so it is denied — fix "
                                             "the cause or split the command:")
    if reason:
        out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                      "permissionDecisionReason": reason + ("\n\n" + warn_txt if warn_txt else "")}}
    elif warns:
        out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": warn_txt}}
    else:
        return
    sys.stdout.write(json.dumps(out))


if __name__ == "__main__":
    main()
