#!/usr/bin/env python3
"""loop-telemetry-rollup.py — rebuild the derived cross-run index of task-loop retros.

Usage: loop-telemetry-rollup.py <hub-root> [--check]
  rebuild (default): regenerate `<DOCS_DIR>/loop-telemetry/index.md` for every repo that has
    retro reports or an existing index, from the `<date>-<TASK-ID>.json` files beside it. A
    directory holding neither is left alone. If any report in a directory is rejected, that
    directory's index is left alone; other directories still rebuild.
  --check: exit 1 if any index differs from what a rebuild would produce, or if a report is
    unparseable. Same contract as backlog.sh — never hand-edited, always rebuildable.

Exit 0 current/rebuilt; 1 stale or malformed report; 2 cannot run.

A single retro proves nothing: one run's numbers have no baseline to sit against. The
cross-run table is the actual deliverable, which is why the index is derived rather than
maintained — a corpus change is justified by the trend across runs, and the trend only exists
here.

Deterministic: no clock reads. Rows are ordered by the in-report `date`, then `task_id`.
"""

import argparse
import json
import re
import sys
from pathlib import Path

# Keys a report must carry to be indexable. A report missing one is a defect in whatever wrote
# it, not a row to fill with a guess.
#
# `corpus_commit` is required because the verb and the fixture both state that a row without it
# cannot be compared to anything. A claim that load-bearing gets a mechanical control, not a
# reminder in prose — every row the table can render is comparable by construction.
REQUIRED = ("task_id", "slug", "date", "corpus_commit", "run")

# Validating only the top-level keys let a report with `"run": {}` through, and it rendered as
# an all-zero row — indistinguishable in the trend table from a genuinely cheap run, which is
# the one thing the table must not be able to lie about. Every metric the renderer reads is
# therefore required in `run` too.
REQUIRED_RUN = (
    "sessions", "active_seconds", "context_peak_tokens", "output_tokens",
    "subagents", "compactions", "human_turns", "tool_errors",
)
REQUIRED_OUTPUT_TOKENS = ("total", "main", "subagents")
REQUIRED_SUBAGENTS = ("count", "non_returning")

# Presence is not enough. A null or empty `corpus_commit` rendered a row reading `None`, and a
# null metric raised an unhandled TypeError inside render() — a Python traceback with no
# filename, aborting the whole directory's rebuild instead of naming the one bad report. Both
# defeat the point of validating at all: the table must never render a row it cannot stand
# behind, and a bad report must fail loudly by name.
COMMIT_RE = re.compile(r"^[0-9a-f]{7,64}$")
NUMERIC_RUN = ("sessions", "active_seconds", "context_peak_tokens", "compactions",
               "human_turns", "tool_errors")

# Keys the current extractor writes and an earlier one did not. They are validated when present
# and never required: a report from the earlier extractor still renders, because losing the row
# is worse than marking it. Their ABSENCE is what marks the row's suspect figures — except that
# a run with no sub-agents has an exact 0 of sub-agent output either way; see fmt_out().
#   - `subagent_messages_unrecorded`: the earlier extractor summed streaming-start snapshots as
#     sub-agent output, so its `subagents` (and `total`) undercount by an unknown factor.
#   - `rulings`: the earlier extractor classed every typed slash command and every worktree
#     session's opening prompt as injected, so its `human_turns` undercounts.
#   - `plan_gates`: count of answered `AskUserQuestion` calls headed `Plan gate` — the
#     supervised-mode gate. Absent in earlier reports; its row renders `—`.
UNRECORDED = "subagent_messages_unrecorded"

HEADER = (
    "# Loop telemetry — cross-run index\n"
    "\n"
    "Derived index of task-loop retro reports in this directory — rebuilt by\n"
    "`tools/loop-telemetry-rollup.py`; never hand-edited. One row per analyzed run, newest\n"
    "first. Read a row's report for the judgment; read the table for the trend.\n"
    "\n"
    "`corpus` is the corpus commit the run executed against — two rows are comparable\n"
    "only against the same fixture at different corpus commits. `ctx peak` is the largest\n"
    "context any single request in the run carried. `out` is total output tokens, split main /\n"
    "sub-agent; `n/a` where the transcripts hold no final count for some sub-agent message —\n"
    "nearly every run with sub-agents — because the recorded remainder would read as the spend.\n"
    "`typed` counts prompts the user typed, skill slash commands included (local commands such\n"
    "as /compact never reach the model and are not counted). `rulings` counts questions\n"
    "the user answered through `AskUserQuestion`; steering is `typed` and `rulings` together, and\n"
    "a question-steered run shows most of it in `rulings`. `gates` counts answered `Plan gate`\n"
    "questions, the supervised-mode gate; zero is `auto`, or a run that never reached Change.\n"
    "A `?` marks a figure from an earlier extractor that undercounted it, and `—` a metric it\n"
    "did not record. `active` excludes idle gaps. `agents` annotates spawns that never returned,\n"
    "and those still in flight when the transcript ended.\n"
)

COLUMNS = (
    "| date | task | corpus | sess | active | ctx peak | out (main+sub) | agents | compact | typed "
    "| rulings | gates | errors |\n"
    "|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|\n"
)


def die(msg):
    print(f"loop-telemetry-rollup: {msg}", file=sys.stderr)
    sys.exit(2)


def fmt_int(n):
    return f"{n:,}"


def isnumber(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def fmt_out(out, agents):
    """`total (main+sub)`: `n/a` for sub and total when sub-agent output is unrecorded, a `?`
    on both when the report predates the finality check and the run had sub-agents (with none,
    its 0 is exact)."""
    main = fmt_int(out["main"])
    if UNRECORDED not in out and agents:
        return f"{fmt_int(out['total'])}? ({main}+{fmt_int(out['subagents'])}?)"
    if out.get(UNRECORDED):
        return f"n/a ({main}+n/a)"
    return f"{fmt_int(out['total'])} ({main}+{fmt_int(out['subagents'])})"


def render(reports):
    rows = []
    for r in reports:
        run = r["run"]
        out = run.get("output_tokens", {})
        agents = run.get("subagents", {})
        non_ret = agents.get("non_returning", 0)
        # Rendered when present but not required: a report from an older extractor has no
        # in_flight key, and rejecting it would lose the run rather than the field.
        in_flight = agents.get("in_flight", 0)
        rows.append(
            "| {date} | {slug} ({tid}) | `{corpus}` | {sess} | {active}m | {peak} | {out} "
            "| {ag}{nr} | {comp} | {typed} | {rulings} | {gates} | {err} |".format(
                date=r["date"],
                slug=r["slug"],
                tid=r["task_id"],
                # Short form in the table; the report keeps the full sha.
                corpus=str(r["corpus_commit"])[:7],
                sess=run.get("sessions", 0),
                active=round(run.get("active_seconds", 0) / 60),
                peak=fmt_int(run.get("context_peak_tokens", 0)),
                out=fmt_out(out, agents.get("count", 0)),
                ag=agents.get("count", 0),
                nr=("".join(
                    [f" ({non_ret} non-returning)" if non_ret else "",
                     f" ({in_flight} in flight)" if in_flight else ""])),
                comp=run.get("compactions", 0),
                typed=f"{run['human_turns']}" + ("" if "rulings" in run else "?"),
                rulings=run["rulings"] if "rulings" in run else "—",
                gates=run["plan_gates"] if "plan_gates" in run else "—",
                err=run.get("tool_errors", 0),
            )
        )
    if not rows:
        return HEADER + "\n" + COLUMNS
    return HEADER + "\n" + COLUMNS + "\n".join(rows) + "\n"


def load(directory):
    reports, bad = [], []
    for path in sorted(directory.glob("*.json")):
        try:
            doc = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            bad.append(f"{path}: unreadable ({exc.__class__.__name__})")
            continue
        missing = [k for k in REQUIRED if k not in doc]
        if missing:
            bad.append(f"{path}: missing required key(s) {', '.join(missing)}")
            continue
        run = doc["run"]
        if not isinstance(run, dict):
            bad.append(f"{path}: `run` is not an object")
            continue
        missing = [f"run.{k}" for k in REQUIRED_RUN if k not in run]
        missing += [f"run.output_tokens.{k}" for k in REQUIRED_OUTPUT_TOKENS
                    if k not in (run.get("output_tokens") or {})]
        missing += [f"run.subagents.{k}" for k in REQUIRED_SUBAGENTS
                    if k not in (run.get("subagents") or {})]
        if missing:
            bad.append(f"{path}: missing required key(s) {', '.join(missing)}")
            continue
        if not COMMIT_RE.match(str(doc["corpus_commit"] or "")):
            bad.append(f"{path}: corpus_commit is not a commit sha: {doc['corpus_commit']!r}")
            continue
        badnum = [f"run.{k}" for k in NUMERIC_RUN
                  if not isinstance(run.get(k), (int, float)) or isinstance(run.get(k), bool)]
        out = run.get("output_tokens") or {}
        # `total` and `subagents` may be null, and only when the report says why: a positive
        # unrecorded-message count. A null anywhere else is the TypeError this check exists for.
        nullable = isnumber(out.get(UNRECORDED)) and out[UNRECORDED] > 0
        badnum += [f"run.output_tokens.{k}" for k in REQUIRED_OUTPUT_TOKENS
                   if not isnumber(out.get(k))
                   and not (nullable and k != "main" and out.get(k) is None)]
        if UNRECORDED in out and not isnumber(out[UNRECORDED]):
            badnum.append(f"run.output_tokens.{UNRECORDED}")
        if "rulings" in run and not isnumber(run["rulings"]):
            badnum.append("run.rulings")
        if "plan_gates" in run and not (isinstance(run["plan_gates"], int)
                                        and not isinstance(run["plan_gates"], bool)
                                        and run["plan_gates"] >= 0):
            badnum.append("run.plan_gates")
        badnum += [f"run.subagents.{k}" for k in REQUIRED_SUBAGENTS
                   if not isinstance((run.get("subagents") or {}).get(k), (int, float))]
        if badnum:
            bad.append(f"{path}: non-numeric metric(s) {', '.join(badnum)}")
            continue
        reports.append(doc)
    # Newest first by the in-report `date`, with `task_id` as the tiebreak, so the order is
    # total and the output byte-identical across rebuilds even for same-day runs.
    reports.sort(key=lambda d: (d["date"], d["task_id"]), reverse=True)
    return reports, bad


def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("hub")
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()

    hub = Path(args.hub).expanduser()
    repo_docs = hub / "specs" / "repo-docs"
    if not repo_docs.is_dir():
        die(f"not a hub root: {hub}")

    rc = 0
    directories = sorted(repo_docs.glob("*/loop-telemetry"))
    if not directories:
        print("loop-telemetry-rollup: no loop-telemetry directory found — nothing to index")
        return 0
    for directory in directories:
        reports, bad = load(directory)
        index = directory / "index.md"
        for msg in bad:
            print(f"loop-telemetry-rollup: FAIL — {msg}", file=sys.stderr)
            rc = 1

        # A REJECTED report never causes a write. Rendering the surviving set while exiting 1
        # blanked the trend table whenever one report was transiently unreadable — mid-write, or
        # under a validator this version tightened. Losing rows is strictly worse than leaving
        # them stale, so the index is left exactly as it was and the failure is named.
        if bad:
            # Staleness is deliberately NOT reported here: `reports` holds only the surviving
            # subset, so comparing the index against it would report STALE for rows that are
            # merely unreadable, not gone. The honest statement is that currency is unknown.
            state = "left unchanged" if index.is_file() else "not written"
            print(f"loop-telemetry-rollup: {index} {state}; its currency is undetermined "
                  f"while a report is rejected. Fix the report(s) above, or move them aside, "
                  f"then re-run.", file=sys.stderr)
            continue

        # Nothing here and nothing to correct: a directory that has never held a report (a bare
        # `.gitkeep`) is not stale, and reporting it as such made --check fail on a clean hub.
        if not reports and not index.is_file():
            continue

        # An emptied report set still renders — a header with no rows. Skipping the render left
        # a STALE index standing whenever every report was removed: --check said "nothing to
        # index" and exited 0 while index.md still displayed rows for reports that were gone.
        body = render(reports)
        # An unreadable or unwritable index must fail by name, not as a bare traceback — the
        # same standard load() holds the reports to.
        if args.check:
            try:
                current = index.read_text(encoding="utf-8") if index.is_file() else None
            except OSError as exc:
                print(f"loop-telemetry-rollup: FAIL — {index}: unreadable ({exc.strerror})",
                      file=sys.stderr)
                rc = 1
                continue
            if current != body:
                print(f"loop-telemetry-rollup: STALE — {index} does not match its reports",
                      file=sys.stderr)
                rc = 1
        else:
            try:
                index.write_text(body, encoding="utf-8")
            except OSError as exc:
                print(f"loop-telemetry-rollup: FAIL — {index}: unwritable ({exc.strerror})",
                      file=sys.stderr)
                rc = 1
                continue
            print(f"loop-telemetry-rollup: rebuilt {index} ({len(reports)} run(s))")

    if args.check and rc == 0:
        print("loop-telemetry-rollup: OK — indexes current")
    return rc


if __name__ == "__main__":
    sys.exit(main())
