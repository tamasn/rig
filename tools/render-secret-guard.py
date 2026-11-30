#!/usr/bin/env python3
"""render-secret-guard.py — a kustomize rendering of apps/ or infrastructure/ never reaches a file or
the session output with its Secrets in it.

Why: a gitops repo whose Secrets are committed base64 holds every value in `kubectl kustomize apps/`'s
output, and `infrastructure/`'s carries the rest (its operators' credentials). Rendered into a
file before and after a change, to diff, those values stay in whatever directory the files went
to, where nothing reviews or removes them. A written gotcha did not stop
the second occurrence (2026-10-25), so the rule is this hook. Printed to the session instead, they
reach disk all the same (measured 2026-10-29): Claude Code keeps a Bash call's output in the
session transcript (~/.claude/projects/<project>/<session>.jsonl), or a large one whole in that
session's tool-results/ directory, for cleanupPeriodDays, and sends it to the model.

Entered through render-secret-guard.sh as a PreToolUse(Bash) hook: the payload on stdin, a deny
JSON on stdout or nothing. Exit 2 means the command could not be parsed; the entry then decides on
the raw text.

DETECTION. The command is lexed (quotes, escapes, $( ), backticks, <( ), >( ), heredocs) and parsed
into lists, pipelines, simple commands, ( ) and { } groups, if/while/until/for bodies and function
definitions. Each command's stdout is then followed:
  render     `kubectl … kustomize` or `oc … kustomize` (after env/command/time/nohup/exec), or
             `kustomize build`, whose arguments name a path with an `apps` or `infrastructure`
             segment (`apps`, `apps/`, `<dir>/apps`, `apps/<app>`, `infrastructure/<component>`),
             or name no such path while an earlier cd in the
             command, or the payload cwd, has one. Its stdout is tainted. A -o/--output to a file
             denies on its own.
  filter     the documented one: an awk whose program sets RS to "\\n---\\n" and negates a
             `kind: Secret` match; a function defined in the same command is followed into its
             body, so `drop_secrets() { awk …; }` then `| drop_secrets` is a filter. An undefined
             `drop_secrets` counts as one too: the shell's state does not persist between Bash
             calls, so it fails as command not found and writes nothing. Its stdout is clean.
  counter    wc, a checksum (sha*sum, shasum, md5, md5sum, cksum, b2sum), or grep/egrep/fgrep with
             a count, quiet or file-list flag (-c, -q, -l, -L and their long forms): it prints a
             number, a digest or a name, so its stdout is clean, and so is a <( ) it reads.
  anything   else passes its stdin's taint through (sort, python3, diff and so on), plus the taint
             of every <( ), $( ) or backtick argument: `diff <(render) <(render)` prints the
             differing Secret lines. An assignment-only command (X=$(render)) outputs nothing.
  sh/bash -c the argument is parsed and followed as a command; so is a shell's heredoc body.
A tainted stdout denies where it lands:
  a file     a `>`, `>>`, `>|`, `1>`, `&>`, `>&file` redirect on the command or on a group around it,
             or a `tee` file argument;
  the session the command's own stdout at the end (a render piped into diff, python or head
             included), a `>&2` or `>&N` redirect, a `tee` or redirect to /dev/stdout, /dev/stderr,
             /dev/tty, /dev/fd/1|2 or -, and a >( ) whose own stdout is tainted.
/dev/null discards. So a render that reaches anything but /dev/null, a counter or the filter
denies: compare renders with the filter on each side (diff <(r | drop_secrets) <(r | drop_secrets)),
and check that one builds with `> /dev/null`.
LIMITS, accepted: a cooperative agent using shell redirection. Missed: a file written by the
program a render is piped into (python's open(), sponge, dd of=, cp /dev/stdin), a variable that
holds a render written out or printed by a later command, a cd inside a subshell or loop read as
if it held for the rest of the command, and a `case` (any command holding one is decided on the raw
text). A render run outside the Bash tool (the verify gates' BUILD_CMD/TEST_CMD, a script) is not
seen. Over-read, denied: a non-filter program after the render that drops the Secrets or prints
only a summary itself (`| python3 count.py`, `| kubeconform`, an awk census) — put the documented
filter first, or use a counter. Only `apps` and `infrastructure` paths are guarded; `clusters/`
holds Flux Kustomization CRs, not a kustomize overlay.
"""
import json
import os
import re
import sys

SESSION = {"/dev/stdout", "/dev/stderr", "/dev/tty", "/dev/fd/1", "/dev/fd/2", "-"}
SINKS = {"/dev/null"} | SESSION
TO_SESSION = "the session output, which Claude Code keeps on disk"
COUNTERS = {"wc", "sha1sum", "sha224sum", "sha256sum", "sha384sum", "sha512sum", "shasum", "md5", "md5sum",
            "cksum", "b2sum"}
GREPS = {"grep", "egrep", "fgrep"}
GREP_COUNT = {"--count", "--quiet", "--silent", "--files-with-matches", "--files-without-match"}
GUARDED = re.compile(r"(^|/)(apps|infrastructure)(/|$)")
FILTER_RS = re.compile(r'RS\s*=\s*"\\n---\\n"')
FILTER_NEG = re.compile(r"!\s*/[^/]*kind: Secret")
OUT_OPS = {">", ">>", ">|", "&>", "&>>", "1>", "1>>", "1>|"}
WRAPPERS = {"env", "command", "time", "nohup", "exec", "builtin"}
SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}
SEPS = {";", "&", "&&", "||", ";;", "\n"}


class ParseError(Exception):
    pass


class Word:
    def __init__(self, value, subs):
        self.value = value   # text with quotes removed, substitutions kept as written
        self.subs = subs     # [(kind, inner text)], kind in '$', '`', '<', '>'


def scan_paren(s, i):
    """s[i] is just past an opening '('; return the index of its matching ')'."""
    depth, n = 1, len(s)
    while i < n:
        c = s[i]
        if c == "\\":
            i += 2
            continue
        if c == "'":
            j = s.find("'", i + 1)
            if j < 0:
                raise ParseError("unterminated '")
            i = j + 1
            continue
        if c == '"':
            i = scan_dquote(s, i + 1, [])[1]
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    raise ParseError("unbalanced (")


def scan_dquote(s, i, subs):
    """s[i] is just past an opening '"'; return (text, index past the closing '"')."""
    out, n = [], len(s)
    while i < n:
        c = s[i]
        if c == '"':
            return "".join(out), i + 1
        if c == "\\" and i + 1 < n:
            out.append(s[i + 1])
            i += 2
            continue
        if s.startswith("$(", i):
            j = scan_paren(s, i + 2)
            subs.append(("$", s[i + 2:j]))
            out.append(s[i:j + 1])
            i = j + 1
            continue
        if c == "`":
            j = s.find("`", i + 1)
            if j < 0:
                raise ParseError("unterminated `")
            subs.append(("`", s[i + 1:j]))
            out.append(s[i:j + 1])
            i = j + 1
            continue
        out.append(c)
        i += 1
    raise ParseError('unterminated "')


def lex(s):
    """Tokens: ('w', Word) or ('op', text) or ('redir', op, Word, heredoc body or None)."""
    toks, i, n = [], 0, len(s)
    last_end = -1   # index just past the last word token, for an fd prefix such as 2>
    pending = []    # heredocs whose body starts after the next newline: (token index, delim, strip)

    while i < n:
        c = s[i]
        if c == "\\" and i + 1 < n and s[i + 1] == "\n":
            i += 2
            continue
        if c in " \t":
            i += 1
            continue
        if c == "\n":
            toks.append(("op", "\n"))
            i += 1
            for ti, delim, strip in pending:
                body = []
                while i < n:
                    j = s.find("\n", i)
                    line = s[i:] if j < 0 else s[i:j]
                    i = n if j < 0 else j + 1
                    if (line.lstrip("\t") if strip else line) == delim:
                        break
                    body.append(line)
                toks[ti] = ("redir", toks[ti][1], toks[ti][2], "\n".join(body))
            pending = []
            continue
        if c == "#":
            j = s.find("\n", i)
            i = n if j < 0 else j
            continue
        if c in "<>" and s.startswith("(", i + 1):
            j = scan_paren(s, i + 2)
            toks.append(("w", Word(s[i:j + 1], [(c, s[i + 2:j])])))
            i = last_end = j + 1
            continue
        if c in "<>" or (c == "&" and s.startswith(">", i + 1)):
            fd = ""
            if (c != "&" and last_end == i and toks and toks[-1][0] == "w"
                    and toks[-1][1].value.isdigit() and not toks[-1][1].subs):
                fd = toks.pop()[1].value
            op = re.match(r"&>>|&>|>>|>\||>&|>|<<<|<<-|<<|<&|<>|<", s[i:]).group(0)
            k = i + len(op)
            while k < n and s[k] in " \t":
                k += 1
            got = lex_word(s, k)
            if got is None:
                raise ParseError("redirection without a target")
            word, i = got
            toks.append(("redir", fd + op, word, None))
            if op in ("<<", "<<-"):
                pending.append((len(toks) - 1, word.value, op == "<<-"))
            continue
        m = re.match(r"\|\||\|&|\||&&|&|;;|;|\(|\)", s[i:])
        if m:
            toks.append(("op", m.group(0)))
            i += len(m.group(0))
            continue
        word, i = lex_word(s, i)
        toks.append(("w", word))
        last_end = i
    for ti, _, _ in pending:   # a heredoc with no body line: an empty body
        toks[ti] = ("redir", toks[ti][1], toks[ti][2], "")
    return toks


def lex_word(s, i):
    """One shell word from s[i]; return (Word, index past it) or None at an operator or end."""
    n, buf, subs, start = len(s), [], [], i
    while i < n:
        c = s[i]
        if c in " \t\n;&|()<>":
            break
        if c == "\\" and i + 1 < n:
            if s[i + 1] != "\n":
                buf.append(s[i + 1])
            i += 2
            continue
        if c == "'":
            j = s.find("'", i + 1)
            if j < 0:
                raise ParseError("unterminated '")
            buf.append(s[i + 1:j])
            i = j + 1
            continue
        if s.startswith("$'", i):
            j = i + 2
            while j < n and s[j] != "'":
                j += 2 if s[j] == "\\" else 1
            if j >= n:
                raise ParseError("unterminated $'")
            buf.append(s[i + 2:j])
            i = j + 1
            continue
        if c == '"':
            text, i = scan_dquote(s, i + 1, subs)
            buf.append(text)
            continue
        if s.startswith("$(", i):
            j = scan_paren(s, i + 2)
            subs.append(("$", s[i + 2:j]))
            buf.append(s[i:j + 1])
            i = j + 1
            continue
        if c == "`":
            j = s.find("`", i + 1)
            if j < 0:
                raise ParseError("unterminated `")
            subs.append(("`", s[i + 1:j]))
            buf.append(s[i:j + 1])
            i = j + 1
            continue
        buf.append(c)
        i += 1
    if i == start:
        return None
    return Word("".join(buf), subs), i


# --- parser: nodes are tuples -----------------------------------------------------------------
# ('list', [pipeline]) ('pipe', [cmd]) ('simple', [Word], [redir]) ('group', list, [redir])
# ('func', name, cmd)
OPENERS = {"if": "fi", "while": "done", "until": "done", "for": "done", "select": "done"}
INNER_SEPS = {"then", "else", "elif", "do"}


class Parser:
    def __init__(self, toks):
        self.t, self.i = toks, 0

    def peek(self, k=0):
        return self.t[self.i + k] if self.i + k < len(self.t) else None

    def is_word(self, tok, *vals):
        return tok is not None and tok[0] == "w" and (not vals or tok[1].value in vals)

    def parse_list(self, ends):
        items = []
        while True:
            tok = self.peek()
            if tok is None:
                if ends:
                    raise ParseError("missing %s" % "/".join(sorted(ends)))
                return ("list", items)
            if tok[0] == "op" and tok[1] in SEPS:
                self.i += 1
                continue
            if self.is_word(tok) and tok[1].value in INNER_SEPS:
                self.i += 1
                continue
            if (tok[0] == "op" and tok[1] in ends) or (self.is_word(tok) and tok[1].value in ends):
                return ("list", items)
            if tok[0] == "op" and tok[1] == ")":
                raise ParseError("unbalanced )")
            items.append(self.parse_pipeline(ends))

    def parse_pipeline(self, ends):
        cmds = []
        if self.is_word(self.peek(), "!"):
            self.i += 1
        cmds.append(self.parse_command(ends))
        while (tok := self.peek()) is not None and tok[0] == "op" and tok[1] in ("|", "|&"):
            self.i += 1
            while (tok := self.peek()) is not None and tok == ("op", "\n"):
                self.i += 1
            cmds.append(self.parse_command(ends))
        return ("pipe", cmds)

    def redirs(self):
        out = []
        while (tok := self.peek()) is not None and tok[0] == "redir":
            out.append(tok)
            self.i += 1
        return out

    def parse_command(self, ends):
        tok = self.peek()
        if tok is None:
            raise ParseError("missing command")
        if tok == ("op", "("):
            self.i += 1
            body = self.parse_list({")"})
            self.i += 1
            return ("group", body, self.redirs())
        if self.is_word(tok, "{"):
            self.i += 1
            body = self.parse_list({"}"})
            self.i += 1
            return ("group", body, self.redirs())
        if self.is_word(tok, "case"):
            raise ParseError("case is not parsed")
        if self.is_word(tok) and tok[1].value in OPENERS:
            self.i += 1
            body = self.parse_list({OPENERS[tok[1].value]})
            self.i += 1
            return ("group", body, self.redirs())
        if self.is_word(tok, "function") and self.is_word(self.peek(1)):
            name = self.peek(1)[1].value
            self.i += 2
            if self.peek() == ("op", "(") and self.peek(1) == ("op", ")"):
                self.i += 2
            self.skip_newlines()
            return ("func", name, self.parse_command(ends))
        if self.is_word(tok) and self.peek(1) == ("op", "(") and self.peek(2) == ("op", ")"):
            self.i += 3
            self.skip_newlines()
            return ("func", tok[1].value, self.parse_command(ends))
        words, reds = [], []
        while (tok := self.peek()) is not None and tok[0] in ("w", "redir"):
            (words if tok[0] == "w" else reds).append(tok[1] if tok[0] == "w" else tok)
            self.i += 1
        if not words and not reds:
            raise ParseError("unexpected %r" % (tok[1],))
        return ("simple", words, reds)

    def skip_newlines(self):
        while self.peek() == ("op", "\n"):
            self.i += 1


def parse(text):
    p = Parser(lex(text))
    tree = p.parse_list(set())
    return tree


# --- evaluation: follow each command's stdout -------------------------------------------------
class Ctx:
    def __init__(self, cwd):
        self.funcs = {}
        self.cd_guarded = bool(GUARDED.search(cwd or ""))
        self.denials = []
        self.depth = 0


def base(word):
    return os.path.basename(word.value)


def is_file_target(word):
    v = word.value
    return v not in SINKS and not (word.subs and v.startswith((">(", "<(")))


def strip_wrappers(words):
    k = 0
    while k < len(words):
        v = words[k].value
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", v):
            k += 1
        elif os.path.basename(v) in WRAPPERS:
            k += 1
            while k < len(words) and words[k].value.startswith("-"):
                k += 1
        else:
            break
    return words[k:]


def render_kind(cmd):
    """The index of the first argument after `kustomize` / `kustomize build`, or None."""
    name = base(cmd[0])
    if name in ("kubectl", "oc"):
        for k, w in enumerate(cmd[1:], 1):
            if w.value == "kustomize":
                return k + 1
    if name == "kustomize":
        for k, w in enumerate(cmd[1:], 1):
            if w.value == "build":
                return k + 1
            if not w.value.startswith("-"):
                break
    return None


def is_filter(cmd, ctx):
    name = base(cmd[0])
    if name in ("awk", "gawk", "mawk", "nawk"):
        return any(FILTER_RS.search(w.value) and FILTER_NEG.search(w.value) for w in cmd[1:])
    return name == "drop_secrets" and "drop_secrets" not in ctx.funcs


def is_counter(cmd):
    """A command whose stdout holds no line of its input: a count, a digest or a file name."""
    name = base(cmd[0])
    if name in COUNTERS:
        return True
    if name not in GREPS:
        return False
    for w in cmd[1:]:
        v = w.value
        if v == "--":
            break
        if v in GREP_COUNT or (re.match(r"^-[A-Za-z]+$", v) and re.search(r"[cqlL]", v)):
            return True
    return False


def deny(ctx, what, target):
    ctx.denials.append("%s writes to %s" % (what, target))


def eval_text(text, tin, ctx):
    ctx.depth += 1
    if ctx.depth > 20:
        raise ParseError("nested too deep")
    try:
        return eval_node(parse(text), tin, ctx)
    finally:
        ctx.depth -= 1


def apply_redirs(reds, out, what, ctx):
    for _, op, tgt, _ in reds:
        if tgt.subs and tgt.value.startswith(">("):
            if eval_text(tgt.subs[0][1], out, ctx):
                deny(ctx, what, TO_SESSION + " (through a >( ))")
            out = False
            continue
        to_file = op in OUT_OPS or (op in (">&", "1>&") and not tgt.value.isdigit() and tgt.value != "-")
        if to_file:
            if out and is_file_target(tgt):
                deny(ctx, what, tgt.value)
            elif out and tgt.value in SESSION:
                deny(ctx, what, TO_SESSION)
            out = False
        elif op in (">&", "1>&") and tgt.value != "1":
            if out:   # stdout to the session's stderr, or to an fd that may hold a file
                deny(ctx, what, TO_SESSION if tgt.value in ("2", "-") else "fd " + tgt.value)
            out = False
    return out


def eval_simple(words, reds, tin, ctx):
    cmd = strip_wrappers(words)
    out = False
    if not cmd:
        return apply_redirs(reds, False, "a redirection", ctx)
    name = base(cmd[0])
    args = cmd[1:]
    what = "`%s`" % " ".join(w.value for w in cmd)[:120]
    k = render_kind(cmd)
    if name in ("cd", "pushd"):
        tgt = next((w.value for w in args if not w.value.startswith("-")), "")
        if GUARDED.search(tgt):
            ctx.cd_guarded = True
        elif tgt.startswith("/") or tgt in ("", "~") or tgt.startswith("~/"):
            ctx.cd_guarded = False
    elif k is not None:
        rest = cmd[k:]
        paths = []
        skip = False
        for idx, w in enumerate(rest):
            v = w.value
            if skip:
                skip = False
                continue
            if v in ("-o", "--output"):
                if idx + 1 < len(rest):
                    paths.append(("-o", rest[idx + 1]))
                skip = True
            elif v.startswith("--output="):
                paths.append(("-o", Word(v[len("--output="):], [])))
            elif v.startswith("-o") and len(v) > 2:
                paths.append(("-o", Word(v[2:], [])))
            elif not v.startswith("-"):
                paths.append(("dir", w))
        dirs = [w.value for kind, w in paths if kind == "dir"]
        guarded = any(GUARDED.search(d) for d in dirs) or (
            ctx.cd_guarded and all(not d.startswith("/") for d in dirs))
        if guarded:
            out = True
            for kind, w in paths:
                if kind == "-o" and is_file_target(w):
                    deny(ctx, what, w.value + " (its -o/--output)")
    elif is_filter(cmd, ctx) or is_counter(cmd):
        out = False
    elif name in ctx.funcs:
        out = eval_node(ctx.funcs[name], tin, ctx)
    elif name in SHELLS and any(w.value == "-c" for w in args):
        idx = next(j for j, w in enumerate(args) if w.value == "-c")
        out = eval_text(args[idx + 1].value, tin, ctx) if idx + 1 < len(args) else False
    elif name in SHELLS and any(r[3] for r in reds):
        out = eval_text(next(r[3] for r in reds if r[3]), tin, ctx)
    else:
        out = tin
        if name == "tee":
            for w in args:
                if not tin or (w.value.startswith("-") and w.value != "-"):
                    continue
                if is_file_target(w):
                    deny(ctx, what, w.value)
                elif w.value in SESSION:
                    deny(ctx, what, TO_SESSION)
    counter = is_counter(cmd)
    for w in cmd:
        for kind, inner in w.subs:
            if kind in ("$", "`") or (kind == "<" and not counter):
                out = eval_text(inner, False, ctx) or out
            elif kind == "<":
                eval_text(inner, False, ctx)
            elif kind == ">" and eval_text(inner, out or tin, ctx):
                deny(ctx, what, TO_SESSION + " (through a >( ))")
    return apply_redirs(reds, out, what, ctx)


def eval_node(node, tin, ctx):
    kind = node[0]
    if kind == "list":
        out = False
        for p in node[1]:
            out = eval_node(p, tin, ctx) or out
        return out
    if kind == "pipe":
        t = tin
        for c in node[1]:
            t = eval_node(c, t, ctx)
        return t
    if kind == "simple":
        return eval_simple(node[1], node[2], tin, ctx)
    if kind == "group":
        out = eval_node(node[1], tin, ctx)
        return apply_redirs(node[2], out, "a group holding a render", ctx)
    if kind == "func":
        ctx.funcs[node[1]] = node[2]
        return False
    raise ParseError("unknown node %s" % kind)


REASON = (
    "render-secret-guard: %s — a kustomize rendering of apps/ or infrastructure/ holding its "
    "Secrets, which a gitops repo commits base64, so the copy leaves every Secret value on disk: in "
    "the file, or, printed to the session, in the session transcript or its tool-results file. Drop "
    "the Secrets first: define drop_secrets() { awk 'BEGIN { RS = \"\\n---\\n\"; ORS = "
    "\"\\n---\\n\" } !/(^|\\n)kind: Secret(\\n|$)/'; } in the same command and pipe every "
    "render through it before anything else (kubectl kustomize <dir>/apps | drop_secrets > before.yaml; "
    "diff <(kubectl kustomize a/apps | drop_secrets) <(kubectl kustomize b/apps | drop_secrets)). A "
    "count needs no filter (| wc -l, | grep -c ...), and a build check discards the render "
    "(> /dev/null). Remove any file already written. (tools/render-secret-guard.py)"
)


def main():
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return 0
    cmd = (payload.get("tool_input") or {}).get("command") or ""
    if "kustomize" not in cmd:
        return 0
    ctx = Ctx(payload.get("cwd") or "")
    try:
        if eval_text(cmd, False, ctx):
            deny(ctx, "the command's stdout, holding a render,", TO_SESSION)
    except (ParseError, IndexError, StopIteration, RecursionError):
        return 2
    if ctx.denials:
        reason = REASON % "; ".join(dict.fromkeys(ctx.denials))
        json.dump({"hookSpecificOutput": {"hookEventName": "PreToolUse",
                                          "permissionDecision": "deny",
                                          "permissionDecisionReason": reason}}, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
