#!/usr/bin/env python3
"""task-session-resolver.py — find the session transcripts that ran a given task.

Usage: task-session-resolver.py <TASK-ID> [--projects DIR] [--hub DIR] [--list] [--json]
                                [--min-density N] [--include SESSION_ID]...

Exit 0: resolved — prints one transcript path per line, oldest first: the authored sessions
        plus any added by --include. `--json` prints the full evidence structure instead.
Exit 1: NOT FOUND, or found only mentions — refuses to guess which session ran the task.
Exit 2: cannot run (bad TASK-ID shape, missing projects dir).

`--list` never refuses: it prints every candidate with its evidence and exits 0, so a human
can pick when the automatic rules decline.

Python rather than bash because the input is multi-megabyte JSONL: `jq` is not guaranteed on
every machine this corpus is deployed to, and the corpus already sanctions python3
(mechanics/ids.md). Standard library only, no third-party imports.

WHY THREE SIGNALS. A plain `grep -rl` for the TASK-ID returns the sessions that ran the task
*and* every session that merely read the ID out of `git log` or the registry. Measured on
one task: its own session mentioned it 365 times, a session that had only read it out of
`git log` mentioned it 6.

**Authorship decides; density only raises a question.** Authorship is binary — did this
session write the task doc, or commit under its scope — and a mentioning session never has
it. Density plus the git bracket (does the session's wall-clock overlap the task's own
commits) can flag a `probable` session for a human to judge, but never adds one to the run on
its own: the highest-density false positive is a *later task about this task*. The measured
task has one, at 52 mentions: a follow-up narrowing that task's gotcha. Use --include to add
a session by hand.

Commit scopes carry the TASK-ID in the hub only (mechanics/ids.md §Display): a clone's
commits carry no ID, so the scope signal and the git bracket come from the hub's own commits,
which open and close around the clone work.
"""

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path

# A session with no authorship proof is flagged `probable` above this many mentions AND with
# a time overlap — reported for a human to judge, NEVER auto-included in the run.
#
# The threshold was first set from mention counts alone (365 and 52 for one task, against 6
# for a session that had only read the ID out of `git log`) on the belief that both were run
# sessions. Running this tool disproved that: exactly one session authored the task, and the
# 52-mention session is a *later, different* task that narrowed the first one's gotcha. A
# follow-up task discussing a task is the highest-density false positive there is, so density
# may promote a session to a question, never to an answer. Add one explicitly with --include
# when the evidence warrants it.
DEFAULT_MIN_DENSITY = 10

# mechanics/ids.md §Format, plus the counter-era legacy shape that remains a valid reference.
TASK_ID_RE = re.compile(r"^[A-Z]{2,6}-([0-9a-f]{12}|[0-9]{4})$")

WRITE_TOOLS = {"Write", "Edit", "NotebookEdit"}

# Commands that write a path given as an argument rather than as a redirect target.
IN_PLACE_WRITER_RE = re.compile(r"\b(sed\s+-i|cp|mv|install|git\s+add|touch|mkdir)\b")


def bash_authors_doc(command, doc_frag):
    """True when a Bash command's write TARGET is the task doc.

    Two failure modes, both measured on real transcripts, shape this:

    - Searching for a write-ish token anywhere and the doc path anywhere else made a heredoc's
      *body* into proof of authorship: `cat > /tmp/update_registry.py << \'PYTHON\'` counted as
      authoring a task because the embedded script quoted `tasks/<ID>/summary.md` in a
      markdown link. That pulled an unrelated session into the run.
    - Anchoring only to a redirect then dropped the real thing: `sed -i \'\' ... summary.md` is
      the canonical task-doc edit, and `git add .../tasks/<ID>/` its canonical staging, and
      neither is a redirect. One task went from 27 bash authorship signals to zero.

    So: parse the FIRST LINE only — a heredoc body always lives below it, which removes the
    body false positive by construction rather than by regex — then accept the doc path only as
    a redirect/tee target or as an argument to an in-place writer.
    """
    head = str(command).split("\n", 1)[0]
    try:
        tokens = shlex.split(head, comments=False, posix=True)
    except ValueError:
        tokens = head.split()
    for i, tok in enumerate(tokens):
        if tok in (">", ">>", "tee"):
            nxt = tokens[i + 1] if i + 1 < len(tokens) else ""
            if doc_frag in nxt:
                return True
        elif tok.startswith(">") and doc_frag in tok:
            return True
    if any(doc_frag in tok for tok in tokens):
        if IN_PLACE_WRITER_RE.search(" ".join(tokens)):
            return True
    return False


def die(msg, code=2):
    print(f"task-session-resolver: {msg}", file=sys.stderr)
    sys.exit(code)


def candidate_files(projects_dir, task_id):
    """Fast byte scan for the ID; returns [(path, mention_count)].

    Only `<projects>/<slug>/<sessionId>.jsonl` is considered. Sub-agent transcripts live one
    level deeper under `<sessionId>/subagents/` and are deliberately not candidates: an agent
    is reached through its parent session, never resolved independently.
    """
    needle = task_id.encode()
    out = []
    for project in sorted(projects_dir.iterdir()):
        if not project.is_dir():
            continue
        for path in sorted(project.glob("*.jsonl")):
            count = 0
            with path.open("rb") as fh:
                # Chunked so a 4MB transcript never lands in memory whole. The overlap keeps
                # a needle that straddles a chunk boundary from being missed.
                tail = b""
                while True:
                    chunk = fh.read(1 << 20)
                    if not chunk:
                        break
                    count += (tail + chunk).count(needle)
                    tail = chunk[-(len(needle) - 1):] if len(needle) > 1 else b""
            if count:
                out.append((path, count))
    return out


def scan_session(path, task_id):
    """Parse one candidate transcript for authorship evidence and session metadata."""
    doc_frag = f"tasks/{task_id}/"
    commit_scope = f"({task_id})"
    info = {
        "path": str(path),
        "session_id": path.stem,
        "project_dir": path.parent.name,
        "title": None,
        "cwd": None,
        "git_branch": None,
        "first_ts": None,
        "last_ts": None,
        "authorship": [],
        "malformed_lines": 0,
        "total_lines": 0,
    }
    with path.open("r", encoding="utf-8", errors="replace") as fh:
        for lineno, line in enumerate(fh, 1):
            if not line.strip():
                continue
            info["total_lines"] += 1
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                info["malformed_lines"] += 1
                continue
            if not isinstance(rec, dict):
                info["malformed_lines"] += 1
                continue

            if rec.get("type") == "custom-title":
                info["title"] = rec.get("customTitle")
            ts = rec.get("timestamp")
            if ts:
                if info["first_ts"] is None:
                    info["first_ts"] = ts
                info["last_ts"] = ts
            if info["cwd"] is None and rec.get("cwd"):
                info["cwd"] = rec["cwd"]
            if info["git_branch"] is None and rec.get("gitBranch"):
                info["git_branch"] = rec["gitBranch"]

            if rec.get("type") != "assistant":
                continue
            for block in (rec.get("message") or {}).get("content") or []:
                if not isinstance(block, dict) or block.get("type") != "tool_use":
                    continue
                name = block.get("name")
                params = block.get("input") or {}
                if not isinstance(params, dict):
                    continue
                if name in WRITE_TOOLS:
                    if doc_frag in str(params.get("file_path", "")):
                        info["authorship"].append(
                            {"line": lineno, "kind": "task-doc-write", "tool": name}
                        )
                elif name == "Bash":
                    cmd = str(params.get("command", ""))
                    if commit_scope in cmd and "git commit" in cmd:
                        info["authorship"].append(
                            {"line": lineno, "kind": "task-scoped-commit", "tool": name}
                        )
                    elif bash_authors_doc(cmd, doc_frag):
                        info["authorship"].append(
                            {"line": lineno, "kind": "task-doc-write", "tool": name}
                        )
    return info


def git_bracket(repos, task_id):
    """Wall-clock bounds of the task's own commits, across the hub and its clones.

    Subject grep, not `--diff-filter=A` on the summary path: a migrated task's summary.md
    was added by the core-2.0 migration commit rather than by its own open commit, so the
    add-filter names the wrong commit and the wrong date.
    """
    stamps = []
    for repo in repos:
        try:
            out = subprocess.run(
                # --fixed-strings: without it the parens are a capture group under a user's
                # grep.patternType=extended, matching the bare ID anywhere in a subject and
                # widening the bracket (measured: 1 commit vs 9).
                ["git", "-C", str(repo), "log", "--all", "--fixed-strings",
                 f"--grep=({task_id})", "--format=%aI", "--date=iso-strict"],
                capture_output=True, text=True, timeout=30,
            )
        except (OSError, subprocess.SubprocessError):
            continue
        if out.returncode == 0:
            stamps.extend(s for s in out.stdout.split() if s)
    if not stamps:
        return None
    return {"first": min(stamps), "last": max(stamps), "commits": len(stamps)}


def resolve_repos(hub):
    if hub is None:
        return []
    repos = []
    if (hub / ".git").exists():
        repos.append(hub)
    clones = hub / "repos"
    if clones.is_dir():
        repos.extend(sorted(p for p in clones.iterdir() if (p / ".git").exists()))
    return repos


def overlaps(session, bracket):
    """True when the session's wall-clock window touches the task's commit window."""
    if not bracket or not session["first_ts"] or not session["last_ts"]:
        return False
    # ISO-8601 with an explicit offset sorts lexically only within one offset, so compare as
    # instants. Transcript stamps are UTC 'Z'; git stamps carry a real offset.
    from datetime import datetime

    def parse(s):
        try:
            return datetime.fromisoformat(s.replace("Z", "+00:00"))
        except ValueError:
            return None

    s_lo, s_hi = parse(session["first_ts"]), parse(session["last_ts"])
    b_lo, b_hi = parse(bracket["first"]), parse(bracket["last"])
    if not all((s_lo, s_hi, b_lo, b_hi)):
        return False
    return s_lo <= b_hi and b_lo <= s_hi


def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("task_id")
    ap.add_argument("--projects", default=os.environ.get("CLAUDE_PROJECTS_DIR"))
    ap.add_argument("--hub", default=None)
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--min-density", type=int, default=DEFAULT_MIN_DENSITY)
    ap.add_argument("--include", action="append", default=[], metavar="SESSION_ID",
                    help="add a session to the run explicitly (repeatable); the only way a "
                         "session without authorship proof is ever included")
    args = ap.parse_args()

    task_id = args.task_id
    if not TASK_ID_RE.match(task_id):
        die(f"not a TASK-ID: {task_id} — expected <PREFIX>-<12 hex>, or the counter-era "
            f"<PREFIX>-<4 digits> that remains a valid reference (mechanics/ids.md)")

    projects = Path(args.projects).expanduser() if args.projects else Path.home() / ".claude" / "projects"
    if not projects.is_dir():
        die(f"no transcript store at {projects}")

    hub = Path(args.hub).expanduser().resolve() if args.hub else None
    bracket = git_bracket(resolve_repos(hub), task_id)

    sessions = []
    for path, density in candidate_files(projects, task_id):
        info = scan_session(path, task_id)
        info["mentions"] = density
        if info["authorship"]:
            info["role"] = "authored"
        elif density >= args.min_density and overlaps(info, bracket):
            info["role"] = "probable"
        else:
            info["role"] = "mention"
        if info["session_id"] in args.include:
            info["role"] = "included"
        sessions.append(info)
    sessions.sort(key=lambda s: (s["first_ts"] or "", s["path"]))

    unknown = [i for i in args.include if not any(s["session_id"] == i for s in sessions)]
    if unknown:
        die(f"--include names session(s) that do not mention {task_id}: {', '.join(unknown)}")

    # The run is authorship plus explicit human inclusion. `probable` is a question, never an
    # answer: a later task that discusses this one outranks the real run on density alone.
    run = [s for s in sessions if s["role"] in ("authored", "included")]
    result = {
        "task_id": task_id,
        "projects_dir": str(projects),
        "git_bracket": bracket,
        "min_density": args.min_density,
        "sessions": sessions,
        "run": [s["path"] for s in run],
        "probable": [s["session_id"] for s in sessions if s["role"] == "probable"],
    }

    if args.list:
        if args.json:
            json.dump(result, sys.stdout, indent=2)
            print()
        else:
            print(f"task-session-resolver: {len(sessions)} candidate(s) for {task_id} in {projects}")
            if bracket:
                print(f"  git bracket: {bracket['first']} .. {bracket['last']} ({bracket['commits']} commits)")
            else:
                print("  git bracket: none — no commit carries this task's scope")
            for s in sessions:
                print(f"  [{s['role']:11s}] {s['session_id']}  mentions={s['mentions']:<5d} "
                      f"authorship={len(s['authorship'])}  {s['first_ts']}  {s['project_dir']}")
                print(f"                title={s['title']!r}  branch={s['git_branch']}")
        return 0

    if not sessions:
        die(f"NOT FOUND — no transcript under {projects} mentions {task_id}", 1)

    if not run:
        print(f"task-session-resolver: AMBIGUOUS — {len(sessions)} session(s) mention "
              f"{task_id} but none authored it.", file=sys.stderr)
        print("  No session here wrote the task doc or committed under its scope. The run "
              "likely happened on another machine, or its transcript was culled — retention "
              "is whatever `cleanupPeriodDays` is set to in ~/.claude/settings.json.",
              file=sys.stderr)
        print("  Re-run with --list to see the candidates and choose explicitly.", file=sys.stderr)
        sys.exit(1)

    if args.json:
        json.dump(result, sys.stdout, indent=2)
        print()
    else:
        for s in run:
            print(s["path"])
        skipped = sum(1 for s in sessions if s["role"] == "mention")
        print(f"task-session-resolver: {len(run)} session(s) in the run; "
              f"{skipped} mention-only session(s) excluded", file=sys.stderr)
    # Surfaced on both output paths: an unreported probable is a silently dropped session.
    for s in sessions:
        if s["role"] == "probable":
            print(f"task-session-resolver: PROBABLE not included — {s['session_id']} "
                  f"({s['mentions']} mentions, overlaps the commit window, no authorship "
                  f"proof, title={s['title']!r}). Add it with --include {s['session_id']} "
                  f"if it really is part of this run.", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
