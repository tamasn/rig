#!/usr/bin/env python3
"""clone-push-gate.py — a push to a hub clone from a session not rooted in that clone runs the
clone's verification gate here, since that clone's own hook never loads in such a session.

Why: Claude Code reads hooks only from the session's project, so a session rooted at a hub or a hub
worktree never loads a clone's .claude/settings.json or settings.local.json, and its pushes into
repos/<key> ran with no verify gate (core/review.md §The verification gate).

Entered through clone-push-gate.sh, a PreToolUse(Bash) hook wired in the rig plugin's
hooks/hooks.json with a long timeout and onFailure "block": a check that outlives the timeout
blocks the push rather than letting it through unverified.

Detection: `git … push` on the raw command text, a ruling shared with the leak gate — no shell
lexer, so a push named in quoted text, a heredoc body or a shell -c or eval argument counts, and so
does a mere mention. `git push --help` and `-h` are not pushes. Its candidate directories are
leak-gate.py's — the cd chains and the payload cwd, each moved by -C, --git-dir and GIT_DIR —
imported rather than copied. A settled chain drops the cwd. It is settled when the text before the
push is one or more `cd <target>` commands, each optionally followed by `|| exit [n]` and joined by
;, a newline or &&, and then only commands joined by ;, a newline, && or ||. Every word in them is
one or more runs of letters, digits and _@%+=:,./~- and of single- or double-quoted strings, which
are data: quoted text cannot move the shell's directory (a substitution inside it runs in a
subshell), and a push inside it is matched and judged on its own, where the quote still open
before it unsettles the chain. A target does not start with -, + or =, a target starting with ~
names a home directory, and no word after the cds — its quote characters stripped — is cd, chdir,
pushd, popd, source, `.` or eval, which quoting could otherwise hand a cd as one argument. Each cd
lands in a directory that exists and is
searchable, both as written and normalized. Where the last lands, when it is not the cwd, is then
the only candidate, so a cwd left in another checkout is not gated. Anything else keeps the cwd
beside the readings: a quote, a backslash, an expansion, a redirect, a pipe, a brace or a command
before the first cd.
Each candidate that is a clone under a hub's repos/ — a linked worktree repos/<key>@* or a full
clone there included — is gated once:
  - skipped when its git common dir is CLAUDE_PROJECT_DIR's, the session's own clone, whose own
    verify gate runs (a worktree session's project dir is the main clone, so its worktrees skip);
  - else its project in the hub's mani.yaml — by path, else the directory name before any @ — gives
    BUILD_CMD and TEST_CMD from that project's env, the projection the per-clone gate also mirrors
    (mechanics/config.md); each runs with `sh -c` in the checkout's top level, BUILD first, with
    CLAUDE_PROJECT_DIR, BUILD_CMD and TEST_CMD exported as the per-clone gate's commands see them.
    A non-zero exit denies with the command, its exit code and the output's tail; both empty
    passes, as configured-and-empty does in the per-clone gate.
  - when the checkout's top level has a .nvmrc and ${NVM_DIR:-~/.nvm}/nvm.sh exists, the commands
    run with the bin directory of the Node `nvm which` resolves there first on PATH, as the
    per-clone gate does: the hook inherits the app's PATH, whose Node need not be the clone's
    (measured: a Node 20 PATH failed a clone pinned to 22). A pin nvm cannot resolve denies with
    how to install it rather than running on another Node; with no .nvmrc, no nvm or no bash the
    inherited PATH is used.
Out: gh pr create and merge, and git merge, which the per-clone gate also covers — they publish
nothing a push has not carried, and the gate guards the push.

Fail mode, near a hub (one above the payload cwd): a clone with no mani.yaml project, a value it
cannot read (a block scalar), a cd target built by expansion ($ or a backtick) and a push for which
neither the {, then, do or else readings' directories nor the payload cwd (for a settled chain,
its directory alone) exists (an expansion such as git -C "$X") each deny with the cause, and the
other candidates and pushes are still checked.
Away from a hub only a red run denies.

Threat model, as for the leak gate: a cooperative agent pushing the way it always does, not one
evading the gate.
Over-detection, accepted (the gate errs toward running a suite): a mention of a push into a clone
runs that clone's suite, and so does a cwd left inside a clone when an unsettled chain cds
elsewhere, a command before the first cd or a `.` argument (`git add .`) among them; it denies
only when that suite is red, and the reason names the clone.
Limits: it inherits leak-gate.py's target resolution and its limits (no alias, variable or quoted
subcommand is followed). A line continuation inside the invocation, `git "push"` and a push made
by a script, a mani task or another program are not seen. It runs the commands against the
checkout's working tree, dirt included, as the per-clone gate does, not against the pushed commit.
A settled directory is checked when the hook runs, so one removed or made unsearchable before its
cd runs is not seen, and a relative target is joined to the cwd: CDPATH or zsh's cdpath, which can
send it elsewhere, is not followed, nor is a physical cd (bash's set -P, zsh's chaselinks or
chasedots), which can resolve a .. after a symlink elsewhere.
A human's own shell is ungated.
Output is json.dumps only.
"""
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
_spec = importlib.util.spec_from_file_location("leak_gate", os.path.join(HERE, "leak-gate.py"))
lg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(lg)

PUSH = re.compile(lg.GIT_PFX + r"push(?![\w.=-])")
HELP = re.compile(r"\s+(?:--help|-h)(?![\w.=-])")
# the settled grammar (header, Detection): cd commands first, then commands of plain-or-quoted words
PLAIN = r"[A-Za-z0-9_@%+=:,./~-]+"
QUOTE = r"'[^']*'|\"(?:[^\"\\]|\\[\s\S])*\""
# one char or one whole quoted string per repetition: no nested quantifier to backtrack over
WORD = r"(?:[A-Za-z0-9_@%+=:,./~-]|" + QUOTE + r")+"
CD_SEG = r"cd[ \t]+((?![-+=])" + PLAIN + r")(?:[ \t]*\|\|[ \t]*exit(?:[ \t]+[0-9]+)?)?[ \t]*(?:;|\n|&&)[ \t\n]*"
CDS = re.compile(r"[ \t\n]*(?:" + CD_SEG + r")+")
CD_ONE = re.compile(CD_SEG)
COMMANDS = re.compile(r"(?:" + WORD + r"(?:[ \t]+" + WORD + r")*[ \t]*(?:;|\n|&&|\|\|)[ \t\n]*)*")
WORDS = re.compile(WORD)
MOVES = {"cd", "chdir", "pushd", "popd", "source", ".", "eval"}
TAIL = 60


def scalar(v):
    """A one-line YAML scalar: double-quoted, single-quoted, or plain with a comment stripped."""
    v = v.strip()
    if v.startswith('"'):
        m = re.match(r'"((?:[^"\\]|\\.)*)"', v)
        if not m:
            raise ValueError("an unterminated double-quoted value")
        return json.loads('"' + m.group(1) + '"')
    if v.startswith("'"):
        m = re.match(r"'((?:[^']|'')*)'", v)
        if not m:
            raise ValueError("an unterminated single-quoted value")
        return m.group(1).replace("''", "'")
    v = re.split(r"\s#", v, maxsplit=1)[0].strip()
    if v[:1] in ("|", ">"):
        raise ValueError("a block scalar")
    return v


def commands(root, key):
    """(found, {BUILD_CMD, TEST_CMD}) for mani.yaml project key."""
    found, vals, cur, in_projects = False, {}, None, False
    with open(os.path.join(root, "mani.yaml"), encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("#"):
                continue
            if re.match(r"^\S", line):
                in_projects, cur = line.startswith("projects:"), None
                continue
            m = re.match(r"^  ([A-Za-z0-9_.-]+):\s*(?:#.*)?$", line)
            if in_projects and m:
                cur = m.group(1)
                found = found or cur == key
                continue
            m = re.match(r"^\s{4,}(BUILD_CMD|TEST_CMD):[ \t]*(.*)$", line)
            if in_projects and cur == key and m:
                try:
                    vals[m.group(1)] = scalar(m.group(2))
                except ValueError as e:
                    raise RuntimeError("mani.yaml %s.%s is %s, which this gate cannot read" % (key, m.group(1), e))
    return found, vals


def project_of(h, owner):
    for k, p in h.paths.items():
        if os.path.realpath(p) == owner:
            return k
    k = os.path.basename(owner).split("@", 1)[0]
    return k if k in h.keys and k != h.name else None


def common_dir(where):
    c = (lg.git(where, "rev-parse", "--path-format=absolute", "--git-common-dir") or "").strip()
    return os.path.realpath(c) if c else None


def clean_env():
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    if "CLONE_PUSH_GATE_PCL" in env:  # set by clone-push-gate.sh: the caller's own value comes back
        saved = env.pop("CLONE_PUSH_GATE_PCL")
        env.pop("PYTHONCOERCECLOCALE", None)
        if saved:
            env["PYTHONCOERCECLOCALE"] = saved[1:]
    return env


def node_bin(top):
    """(bin directory of the Node top's .nvmrc pins, or None for the inherited PATH; why the pin
    cannot be used, or None)."""
    nvm = os.path.join(os.environ.get("NVM_DIR") or os.path.expanduser("~/.nvm"), "nvm.sh")
    rc_file = os.path.join(top, ".nvmrc")
    if not (os.path.isfile(rc_file) and os.path.isfile(nvm) and shutil.which("bash")):
        return None, None
    r = subprocess.run(["bash", "-c", '. "$1" --no-use >/dev/null 2>&1 || exit 2; nvm which', "_", nvm],
                       cwd=top, env=clean_env(), stdin=subprocess.DEVNULL,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    out = r.stdout.decode("utf-8", "replace").strip()
    node = out.splitlines()[-1].strip() if out else ""
    if r.returncode == 0 and os.path.isfile(node):
        return os.path.dirname(node), None
    with open(rc_file, encoding="utf-8", errors="replace") as f:
        pin = (f.readline().strip() or "(empty)")
    said = out if r.returncode != 2 else "sourcing %s failed" % nvm
    return None, ("%s pins Node %s, which nvm cannot resolve, so the gate will not run this clone's commands "
                  "on another Node and the push is blocked. Install it with `cd %s && nvm install`, then "
                  "retry. nvm said:\n%s" % (rc_file, pin, top, said))


def run(top, cmd, cmds, bindir=None):
    env = clean_env()
    env.update(CLAUDE_PROJECT_DIR=top, BUILD_CMD=cmds.get("BUILD_CMD", ""), TEST_CMD=cmds.get("TEST_CMD", ""))
    if bindir:
        env["PATH"] = bindir + os.pathsep + env.get("PATH", "")
    r = subprocess.run(["sh", "-c", cmd], cwd=top, env=env, stdin=subprocess.DEVNULL,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return r.returncode, "\n".join(r.stdout.decode("utf-8", "replace").splitlines()[-TAIL:])


def evaluate(cmd, cwd, project_dir):
    """(reasons, errors): a deny reason per red run, and why a push could not be
    checked; each push is checked whatever an earlier one raised."""
    own = common_dir(project_dir) if project_dir and os.path.isdir(project_dir) else None
    reasons, errors, seen = [], [], set()
    for m in PUSH.finditer(cmd):
        if HELP.match(cmd, m.end()):
            continue
        check(cmd, m, cwd, own, seen, reasons, errors)
    return reasons, lg.dedupe(errors)


def enterable(p):
    return os.path.isdir(p) and os.access(p, os.X_OK)


def settled_dir(cmd, start, cwd):
    """The directory the cds put the push in, when the chain is settled (header, Detection); else
    None."""
    head = CDS.match(cmd, 0, start)
    if not head or not COMMANDS.fullmatch(cmd, head.end(), start):
        return None
    for w in WORDS.finditer(cmd, head.end(), start):
        if re.sub("['\"]", "", w.group(0)) in MOVES:
            return None
    d = cwd
    for c in CD_ONE.finditer(cmd, head.start(), head.end()):
        t = os.path.expanduser(c.group(1))
        if t.startswith("~"):
            return None
        raw = os.path.join(d, t)
        # as written (a .. after a missing directory fails in the shell) and as normalized (a ..
        # after a symlink lands where normpath does not)
        if not (enterable(raw) and enterable(os.path.normpath(raw))):
            return None
        d = os.path.normpath(raw)
    return d if d != cwd else None


def check(cmd, m, cwd, own, seen, reasons, errors):
    cs = lg.chains(cmd, m.start(), cwd)
    errors += ["the cd target %s is built by expansion, so the push target cannot be resolved — write the "
               "path literally" % p for p in lg.dedupe([p for _, e in cs for p in e])]
    at = settled_dir(cmd, m.start(), cwd)
    if at:
        dirs = need = [at]
    else:
        dirs = lg.dedupe([d for d, _ in cs] + [cwd])
        # an unresolvable push is judged over the {/then/do/else readings (CD_READINGS 1 and 2) and cwd
        need = lg.dedupe([cs[1][0], cs[2][0], cwd])
    missing = {}
    for base in dirs:
        d = lg.git_dirs(cmd, m, base)
        if not os.path.isdir(d):
            missing[base] = d
            continue
        try:
            gate(d, own, seen, reasons, errors)
        except Exception as e:
            errors.append(str(e) or type(e).__name__)
    if all(b in missing for b in need):
        errors.append("cannot resolve the push target %s — write the clone's path literally" % missing[need[0]])


def gate(d, own, seen, reasons, errors):
    """Run the clone's commands when d is a hub clone other than the session's own."""
    hub, ctx = lg.gate_hub(d)
    if not hub:
        return
    common = common_dir(ctx)
    if not common or (common, ctx[0]) in seen:
        return
    seen.add((common, ctx[0]))
    if common == own:
        return
    h = lg.hub_of(hub)
    key = project_of(h, os.path.realpath(lg.owner_of(common)))
    found, cmds = commands(hub, key) if key else (False, {})
    if not found:
        errors.append("%s is a clone under %s/repos but no mani.yaml project names it, so its BUILD_CMD and "
                      "TEST_CMD are unknown. Add it to mani.yaml, or push from a session rooted in that clone."
                      % (ctx[0], hub))
        return
    if not any(cmds.get(n) for n in ("BUILD_CMD", "TEST_CMD")):
        return
    bindir, why = node_bin(ctx[0])
    if why:
        reasons.append(why)
        return
    for name in ("BUILD_CMD", "TEST_CMD"):
        c = cmds.get(name, "")
        if not c:
            continue
        rc, tail = run(ctx[0], c, cmds, bindir)
        if rc != 0:
            reasons.append("%s failed in %s (`%s`, exit %d). This session is not rooted in that clone, so its "
                           "own verify gate does not load and this gate runs it instead; the push is blocked "
                           "until it is green. Output, last %d lines:\n%s"
                           % (name[:-4].capitalize(), ctx[0], c, rc, TAIL, tail))
            break


def near_hub(cwd):
    return bool(cwd and lg.find_hub(cwd))


def main():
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
    project_dir = os.environ.get("CLAUDE_PROJECT_DIR") or ""
    cwd = payload.get("cwd")
    cwd = cwd if isinstance(cwd, str) and cwd else project_dir or os.getcwd()
    reasons, errors = evaluate(cmd, cwd, project_dir)
    if errors and near_hub(cwd):  # unevaluable push: fail closed near a hub
        reasons += ["Clone push gate could not check this push, so it is denied: %s" % e for e in errors]
    if reasons:
        sys.stdout.write(json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse", "permissionDecision": "deny",
            "permissionDecisionReason": "Clone push gate: " + "\n\n".join(reasons)}}))


if __name__ == "__main__":
    main()
