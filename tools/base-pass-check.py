#!/usr/bin/env python3
"""base-pass-check.py — report the new or changed test cases that pass on the code before their change.

A case that passes there can pass without the change it came with, so it may not be able to fail.
core/review.md §Step 1 runs it; it never blocks a push.

Usage: base-pass-check.sh -C <repo> [--base <rev>] <base>..<head>
  <base>...<head> takes the merge-base of the two as <base>.
Environment (mechanics/config.md §The settings):
  TEST_CMD    the repo's test command, run with `sh -c` from the top of a tree.
  TEST_PATHS  the repo's test files: git pathspecs from the repo root, separated by whitespace.
  Either one empty: unconfigured, exit 2.

Code base: the range's <base>, or --base when given. A range that changes no file outside
TEST_PATHS (a fix to tests alone) exits 2 without --base: on code that already holds the fix,
every rewritten case would pass and be flagged. Pass --base the base of the range whose code
change the cases guard.

Trees: two detached worktrees in a temp dir, one at <head>, and one at the code base with the
TEST_PATHS files made to match <head> (`git restore` over the files either side holds, so a test
file the head no longer has is deleted). TEST_CMD runs in both at once, each in its own process
group, for at most 3600 s. Both groups are killed and both worktrees removed on every exit; a
signal is recorded, then honoured after the cleanup with exit 2. The clone's own working tree is
never touched.

Verdicts: a line `PASS <name>` or `FAIL <name>` in a run's output. A suite part that prints no such
lines (unittest's dots, say) gives no verdicts, and none of its cases can be selected.

Selection: on a line the range adds to a TEST_PATHS file, the first "…" or '…' string of 8 or
more characters, less a leading `PASS ` or `FAIL `, is the line's selector. A name the head run
printed that contains a selector is a selected case.

Pin: a case is exempt when the line holding its selector, or the run of comment lines directly
above it, carries `# pins-existing: <why>` with a non-empty <why>.

Report lines:
  flagged     passes at the code base, no pin;
  exempt      pinned, with its verdict at the code base;
  no verdict  printed nothing at the code base: the run aborted before it, or its name differs
              there.
A case that fails at the code base is counted, not listed. A name in the code-base run that
carries a trailing ` (…)` counts for the name before it. A notice line names a code file the range adds:
its cases fail at the code base trivially and prove nothing; mutation checks stay the defense
there.

Exit: 0 nothing flagged; 3 at least one case flagged; 2 cannot run, unconfigured, a test-only
range without --base, or a head run that printed no verdict lines.

Limits: a selector that is a substring of an unrelated name selects that case too; a case whose
name comes after its line's selector is not selected; a case whose name is built at run time is
selected only by a quoted literal it contains whole; a double-quoted selector holding a backslash
escape is matched with the backslash dropped; a case needing state outside
the tree (a file the tree does not hold, a network, the host the two runs share) can fail at the
code base for that reason alone, which hides it; `git worktree add` runs the repo's own checkout
hooks and filters in both trees.
"""
import codecs
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import traceback

TIMEOUT = 3600
MIN_SELECTOR = 8
PIN = re.compile(r"#\s*pins-existing:\s*(\S.*?)\s*$")
QUOTED = re.compile(r"\"((?:[^\"\\]|\\.)*)\"|'([^']*)'")
VERDICT = re.compile(r"^(PASS|FAIL) (.+?)\s*$")


class CannotRun(Exception):
    pass


class Stopped(Exception):
    pass


def git_env():
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env["LC_ALL"] = "C"
    return env


def git(repo, *args, stdin=None, env=None):
    io = {"input": stdin} if stdin is not None else {"stdin": subprocess.DEVNULL}
    p = subprocess.run(["git", "-C", repo, "-c", "core.quotePath=false"] + list(args),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env or git_env(), **io)
    if p.returncode != 0:
        raise CannotRun("git %s failed: %s" % (" ".join(args[:2]),
                                               p.stderr.decode("utf-8", "replace").strip()))
    return p.stdout


def commit(repo, rev):
    try:
        return git(repo, "rev-parse", "--verify", "--quiet", rev + "^{commit}").decode().strip()
    except CannotRun:
        raise CannotRun("does not resolve to a commit: %s" % rev)


def parse_args(argv):
    repo, base_opt, rng = ".", None, None
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("-C", "--base"):
            if i + 1 >= len(argv) or not argv[i + 1]:
                raise CannotRun("%s needs a value" % a)
            if a == "-C":
                repo = argv[i + 1]
            else:
                base_opt = argv[i + 1]
            i += 2
        elif a.startswith("-"):
            raise CannotRun("unknown option: %s" % a)
        else:
            if rng is not None:
                raise CannotRun("more than one range given")
            rng = a
            i += 1
    if rng is None:
        raise CannotRun("no range given")
    return repo, base_opt, rng


def resolve_range(repo, rng):
    if "..." in rng:
        a, b = rng.split("...", 1)
        a, b = commit(repo, a or "HEAD"), commit(repo, b or "HEAD")
        return git(repo, "merge-base", a, b).decode().strip(), b
    if ".." in rng:
        a, b = rng.split("..", 1)
        return commit(repo, a or "HEAD"), commit(repo, b or "HEAD")
    raise CannotRun("not a range: %s (want <base>..<head>)" % rng)


def names(repo, base, head, paths):
    out = git(repo, "diff", "--name-only", "-z", "--no-renames", "--no-relative",
              base, head, "--", *paths)
    return [n for n in out.decode("utf-8", "replace").split("\0") if n]


def header_path(name):
    """The b/ path of a `+++ ` line's name, as git writes it, or None for /dev/null."""
    if name.endswith("\t"):
        name = name[:-1]
    if name.startswith('"') and name.endswith('"'):
        name = codecs.escape_decode(name[1:-1].encode("utf-8"))[0].decode("utf-8", "replace")
    return name[2:] if name.startswith("b/") else None


def added_lines(repo, base, head, paths):
    out = git(repo, "diff", "-U0", "-M", "--no-relative", "--no-color", "--no-ext-diff",
              "--no-textconv", "--text", "--src-prefix=a/", "--dst-prefix=b/", base, head,
              "--", *paths).decode("utf-8", "replace")
    path, n, found, in_header = None, 0, [], False
    for line in out.split("\n"):
        if line.startswith("diff --git "):
            path, in_header = None, True
        elif in_header and line.startswith("+++ "):
            path = header_path(line[4:])
        elif line.startswith("@@ "):
            in_header = False
            m = re.match(r"@@ -\S+ \+(\d+)", line)
            n = int(m.group(1)) if m else 0
        elif not in_header and line.startswith("+") and path is not None:
            found.append((path, n, line[1:]))
            n += 1
    return found


def selector(text):
    for m in QUOTED.finditer(text):
        s = m.group(2) if m.group(1) is None else re.sub(r"\\(.)", r"\1", m.group(1))
        for prefix in ("PASS ", "FAIL "):
            if s.startswith(prefix):
                s = s[len(prefix):]
        if len(s.strip()) >= MIN_SELECTOR:
            return s
    return None


def pin(lines, n):
    """The pin's why for the case selected at 1-based line n, or None."""
    m = PIN.search(lines[n - 1]) if 0 < n <= len(lines) else None
    if m:
        return m.group(1)
    k = n - 2
    while k >= 0 and lines[k].lstrip().startswith("#"):
        m = PIN.search(lines[k])
        if m:
            return m.group(1)
        k -= 1
    return None


def verdicts(path):
    seen = {}
    with open(path, "rb") as f:
        for raw in f:
            m = VERDICT.match(raw.decode("utf-8", "replace").rstrip("\r\n"))
            if m:
                seen[m.group(2)] = m.group(1)
    return seen


def run_suites(cmd, trees, logs, held):
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    procs, late = [], False
    try:
        for tree, log in zip(trees, logs):
            if held:
                break
            with open(log, "wb") as out:
                procs.append(subprocess.Popen(["sh", "-c", cmd], cwd=tree, env=env, stdout=out,
                                              stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                                              start_new_session=True))
        deadline = time.monotonic() + TIMEOUT
        while not held and any(p.poll() is None for p in procs):
            if time.monotonic() > deadline:
                late = True
                break
            time.sleep(0.2)
        if late:
            raise CannotRun("TEST_CMD ran past %d s" % TIMEOUT)
        return [p.returncode for p in procs]
    finally:
        for p in procs:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except OSError:
                pass
            p.wait()


def check(repo, base_opt, rng):
    cmd = os.environ.get("TEST_CMD", "").strip()
    paths = os.environ.get("TEST_PATHS", "").split()
    if not cmd or not paths:
        raise CannotRun("unconfigured: TEST_CMD and TEST_PATHS must both be set "
                        "(mechanics/config.md §The settings); nothing was checked")
    repo = git(repo, "rev-parse", "--show-toplevel").decode().rstrip("\n")
    base, head = resolve_range(repo, rng)
    changed = names(repo, base, head, [])
    if not changed:
        raise CannotRun("%s changes no file: nothing to check" % rng)
    tests = set(names(repo, base, head, paths))
    if base_opt:
        code = commit(repo, base_opt)
    elif any(n not in tests for n in changed):
        code = base
    else:
        raise CannotRun("%s changes only test files, so its base already holds the code they "
                        "test: pass --base <the base of the range whose code change they guard>" % rng)
    new_code = [n for n in git(repo, "diff", "--name-only", "-z", "-M", "--diff-filter=A",
                               "--no-relative", base, head).decode("utf-8", "replace").split("\0")
                if n and n not in tests]
    picks = []
    files = {}
    for path, n, text in added_lines(repo, base, head, paths):
        s = selector(text)
        if s is not None:
            if path not in files:
                files[path] = git(repo, "show", "%s:%s" % (head, path)).decode(
                    "utf-8", "replace").split("\n")
            picks.append((path, n, s))
    print("base-pass-check: code base %s; cases from %s..%s" % (code[:12], base[:12], head[:12]))
    for n in new_code:
        print("notice: %s is new in the range: its cases fail at the code base trivially" % n)
    if not picks:
        print("base-pass-check: no selector on a line the range adds to TEST_PATHS; nothing to check")
        return 0

    held = []
    stops = [s for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)
             if signal.getsignal(s) != signal.SIG_IGN]
    before = {s: signal.signal(s, lambda sig, _frame: held.append(sig)) for s in stops}
    tmp = tempfile.mkdtemp(prefix="base-pass-check-")
    made = []
    try:
        trees = [os.path.join(tmp, "base"), os.path.join(tmp, "head")]
        for tree, rev in zip(trees, (code, head)):
            git(repo, "worktree", "add", "--detach", "--quiet", tree, rev)
            made.append(tree)
        lit = dict(git_env(), GIT_LITERAL_PATHSPECS="1")
        both = set()
        for tree in trees:
            both.update(n for n in git(tree, "ls-files", "-z", "--", *paths).decode(
                "utf-8", "replace").split("\0") if n)
        if both:
            git(trees[0], "restore", "--source=" + head, "--staged", "--worktree",
                "--pathspec-from-file=-", "--pathspec-file-nul",
                stdin="\0".join(sorted(both)).encode(), env=lit)
        logs = [os.path.join(tmp, "base.log"), os.path.join(tmp, "head.log")]
        rcs = run_suites(cmd, trees, logs, held)
        at_base, at_head = verdicts(logs[0]), verdicts(logs[1])
    finally:
        for tree in made:
            try:
                git(repo, "worktree", "remove", "--force", tree)
            except CannotRun as e:
                print("base-pass-check: %s" % e, file=sys.stderr)
        shutil.rmtree(tmp, ignore_errors=True)
        for s in stops:
            signal.signal(s, before[s])
        if held:
            raise Stopped("stopped by signal %d; the worktrees were removed" % held[0])
    if not at_head:
        raise CannotRun("the head run printed no PASS/FAIL lines (exit %d), so no case could be "
                        "selected" % rcs[1])
    if rcs[1] != 0:
        print("note: the head run exited %d" % rcs[1])

    flagged = exempt = silent = failing = 0
    for name in at_head:
        where = list(dict.fromkeys((p, n) for p, n, s in picks if s in name))
        if not where:
            continue
        cite = ", ".join("%s:%d" % w for w in where)
        why = next((w for w in (pin(files[p], n) for p, n in where) if w), None)
        verdict = at_base.get(name) or next(
            (v for n, v in at_base.items() if n.startswith(name + " (") and n.endswith(")")), None)
        if why:
            exempt += 1
            print("exempt (%s at the code base): %s  [%s] — %s"
                  % (verdict or "no verdict", name, cite, why))
        elif verdict is None:
            silent += 1
            print("no verdict: %s  [%s]" % (name, cite))
        elif verdict == "PASS":
            flagged += 1
            print("flagged: %s  [%s]" % (name, cite))
        else:
            failing += 1
    print("base-pass-check: %d flagged, %d exempt, %d no verdict, %d fail at the code base"
          % (flagged, exempt, silent, failing))
    return 3 if flagged else 0


def main(argv):
    try:
        return check(*parse_args(argv))
    except (CannotRun, Stopped) as e:
        print("base-pass-check: %s" % e, file=sys.stderr)
    except Exception:
        traceback.print_exc()
        print("base-pass-check: failed; nothing was checked", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
