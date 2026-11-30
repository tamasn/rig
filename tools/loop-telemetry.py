#!/usr/bin/env python3
"""loop-telemetry.py — extract measurable facts about a task-loop run from its transcripts.

Usage: loop-telemetry.py <transcript.jsonl> [...] [--task-id ID] [--idle-gap SECONDS]
                         [--text] [--repo-root DIR]
       task-session-resolver.py <TASK-ID> | loop-telemetry.py - --task-id <TASK-ID>

Reads one or more session transcripts (a run is often several sessions — pass them all, or
`-` to read paths from stdin) and writes a JSON facts document to stdout. `--text` prints a
human-readable digest instead, for eyeballing.

Exit 0: extracted. Exit 2: cannot run (unreadable input, no usable records).

CONTENT IS NEVER EMITTED. Transcripts contain everything that passed through a session,
including secrets that live in the environment — this repo's own `claude-settings.json` sits
beside a live API token in `~/.claude/settings.json`. So this tool emits only counts, file
paths, executable basenames, JSONL line numbers, and per-session metadata (the session's own
transcript path, project directory, title, cwd, branch, and timestamps). A reader who needs
the actual text opens the transcript at the line number this tool reports. Never widen the
output to message bodies, Bash command strings, or tool results.

Python rather than bash because the input is multi-megabyte JSONL and `jq` is not guaranteed
on every machine the corpus deploys to. Standard library only.

Deterministic: no timestamps of its own, no wall-clock in the output beyond what the
transcripts themselves recorded, so two runs over one transcript set produce identical bytes.
"""

import argparse
import collections
import json
import os
import re
import shlex
import sys
from datetime import datetime
from pathlib import Path

# A gap longer than this is the user being away, not the loop working. Elapsed time answers
# "how long did this take in the day"; active time answers "how much work was there".
DEFAULT_IDLE_GAP = 900

# Corpus files whose read frequency is the preload-cost signal an earlier preload cut
# never measured.
CORPUS_RE = re.compile(r"\b(core|mechanics)/([a-z][a-z0-9-]*\.md)\b")
SKILL_RE = re.compile(r"\bskills/([a-z0-9-]+)/SKILL\.md\b")

# A READ pulls the whole file into context and costs its full token count; a MENTION is the
# path merely appearing in some command. Both are reported, separately, because conflating
# them inflated the count: one read of mechanics/ids.md was reported as four.
READ_COMMANDS = {"cat", "head", "tail", "sed", "awk", "less", "bat", "more"}

# Tool inputs whose named parameter is a real file path. Only these are read for path
# statistics: pulling path-shaped tokens out of a Bash command string risks capturing content.
PATH_PARAMS = {
    "Read": "file_path",
    "Edit": "file_path",
    "Write": "file_path",
    "NotebookEdit": "notebook_path",
}
AGENT_TOOLS = {"Agent", "Task"}
QUESTION_TOOL = "AskUserQuestion"
# The supervised task loop gates Gather -> Change with a question whose `header` is exactly this.
# Only the count of such calls the user answered is emitted, never the question text.
PLAN_GATE_HEADER = "Plan gate"

# Who wrote a user record. The harness stamps `origin.kind` (and, on newer records,
# `turnOrigin`): "human" on every prompt the user typed, other values ("task-notification",
# "peer", "sdk") on what it injected. When either is present it decides, because the text cannot:
# a worktree session's first typed prompt opens with a harness `<system-reminder>`, and a typed
# slash command opens with `<command-message>` — both read as injected by prefix, so the user's
# own `/rig:task-done <args>` counted as zero typed turns.
#
# Older records carry neither field. Then a record is injected when flagged isMeta (a skill body)
# or when its text opens with one of INJECTED_PREFIXES. `<command-message>` is deliberately NOT
# among them: such a record is never isMeta — the skill body that follows it is — so it is a
# slash command the user typed, with or without `<command-args>`. A `<command-name>`
# record is a local command (/context, /login) whose output never reaches the model; it stays
# injected.
#
# `promptSource` is NOT the discriminator: measured on a real run, promptSource="sdk" carried
# every genuinely typed message while promptSource=None carried the skill bodies — classifying
# on it inverted the split and pointed the reader at skill text.
SLASH_COMMAND_PREFIX = "<command-message>"
INJECTED_PREFIXES = (
    "<command-name>", "<command-args>",
    "<local-command-", "<task-notification>", "<system-reminder>",
    "[Request interrupted",
)


def is_typed(rec, text):
    """True when the user typed this (non-tool-result) user record."""
    if rec.get("isMeta"):
        return False
    origin = rec.get("origin")
    kind = origin.get("kind") if isinstance(origin, dict) else None
    turn = rec.get("turnOrigin")
    if kind is not None or turn is not None:
        return "human" in (kind, turn)
    return not text.lstrip().startswith(INJECTED_PREFIXES)

REPEAT_READ_THRESHOLD = 3
REPEAT_EDIT_THRESHOLD = 3


def die(msg):
    print(f"loop-telemetry: {msg}", file=sys.stderr)
    sys.exit(2)


def parse_ts(s):
    if not s:
        return None
    try:
        return datetime.fromisoformat(s.replace("Z", "+00:00"))
    except (ValueError, AttributeError):
        return None


ASSIGNMENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
SAFE_ARGV0_RE = re.compile(r"^[A-Za-z0-9._+-]+$")
SEQUENCING_RE = re.compile(r"&&|\|\||;|\n")
# A token that cannot carry or hide a command separator. An allow-list, so everything not
# listed is rejected — $ ` # ( ) { } [ ] < > * ? ! & | ; quote and backslash among them — and
# no embedded whitespace. `~` and `=` ARE allowed and the shell does treat them specially, but
# neither can span a separator, and a leading assignment is caught by ASSIGNMENT_RE. A lone `&`
# or `|` reaches here because SEQUENCING_RE splits only on the doubled forms.
# See `_is_plain_segment`.
PLAIN_TOKEN_RE = re.compile(r"^[A-Za-z0-9._+~@:,=/-]+$")


def _tokens(text):
    """shlex tokens of a command segment, or None when it does not parse."""
    try:
        return shlex.split(text, comments=False, posix=True)
    except ValueError:
        return None


def _argv0_of_segment(text):
    """The whitelist-guarded executable name of ONE command segment, or "?"."""
    tokens = _tokens(text)
    if not tokens or ASSIGNMENT_RE.match(tokens[0]):
        return "?"
    name = os.path.basename(tokens[0])[:40]
    return name if SAFE_ARGV0_RE.match(name) else "?"


def _is_plain_segment(text):
    """True when every token in this segment is a plain word — no shell construct anywhere.

    It does NOT re-check that the segment resolves to `cd`, because every caller has already
    done that — for the whole command at the first level, for this segment at every later one.
    The resolution is by BASENAME: `/usr/bin/cd /repo && curl y` reports `curl`, and a re-check
    written against the raw token rather than its basename would change that. Stated precisely
    because the looser wording was committed once and was false.

    The guard that makes splitting raw text safe, and it has to be this strong. `shlex` is not
    a shell parser: with `posix=True` it understands quotes, backslashes and whitespace, and
    treats `$(`, a backtick, `$((` and `#` as ordinary characters. So "the segment parses" is
    NOT enough — a separator inside a command substitution, an arithmetic expansion, a heredoc
    body or a same-line comment cuts the command without unbalancing anything, and the piece
    between two such separators is emitted as the executable name:

        cd $(echo;SECRET;x) && curl y      ->  SECRET      (this shipped, and was caught in review)
        cd /repo  # note; SECRET; x        ->  SECRET

    Requiring every token to be metacharacter-free closes the class by construction rather than
    by enumeration: a segment whose tokens hold no `$`, backtick, `#`, bracket, redirection or
    quote character cannot contain a construct that spans a separator, so the separator that
    followed it was a real one. Quoting is covered by the parse check on top — a cut inside a
    quoted value leaves the segment unbalanced and `shlex` refuses it.

    The cost is honest and one-directional — measured 2026-08-28 over 13,681 real commands, of
    which 5,806 lead with `cd`: 84 lose their hint to `cd`, and none becomes more informative.
    (`argv0`'s docstring below cites 13,320 from the same store, measured earlier; the store
    grows, so the two totals are snapshots and not a contradiction.) Redirection
    and heredocs dominate that loss at 55 of 84 (`cd /a 2>/dev/null && ls`), then quoted paths
    holding a space at 18, then `$` and backtick at 11. Losing a hint is the cheap failure;
    emitting a secret is not.
    """
    tokens = _tokens(text)
    return bool(tokens) and all(PLAIN_TOKEN_RE.match(t) for t in tokens)


def argv0(command):
    """Executable basename of a shell command, or "?" — a name, never the command's content.

    This function only ever reports the FIRST token of a cleanly-parsed command, and only when
    that token cannot be a value. Two earlier designs leaked:

    - splitting on whitespace put the second half of `TOKEN="sk-live SECRET" curl x` into the
      output as the "executable";
    - skipping leading `VAR=` assignments and taking the next token leaks just as badly when
      the assignment is unquoted — `TOKEN=sk-live SECRET curl` yields `SECRET`, because an
      unquoted assignment value is indistinguishable from a command name.

    So a leading assignment yields "?" rather than a guess, and a shlex failure yields "?"
    rather than falling back to the whitespace split that leaked (4.0% of real commands —
    532 of 13,320 — fail to shlex-parse, so that fallback was a live leak path, not an edge
    case). A character whitelist is the final backstop. "?" is a lossy but honest answer; the
    field is a diagnostic hint, and no hint is worth emitting a secret for.

    One name is worthless as a diagnostic: `cd`. A hub mandates `cd <clone>` before repo work,
    so in a measured hub run 10 of 11 tool errors and both failure streaks reported `cd`, and
    the streak detector grouped unrelated failures under it. So a leading `cd` is walked past
    to the command that follows it, repeatedly while that command is also `cd` (`cd <hub> &&
    cd repos/<key> && ...` is the same idiom nested). `for`, `if`, subshells and pipelines
    still collapse to their keyword — known and out of scope.

    Walking means splitting raw text on the shell's sequencing separators, and a split is only
    consumed when the segment it consumed is a `cd` of plain words — see `_is_plain_segment`,
    which carries the whole argument and the two leaks that were shipped and caught before it
    was strong enough. The reported segment is then re-parsed by the same shlex +
    leading-assignment + basename + whitelist guards as any other command.
    """
    text = str(command).strip()
    if not text:
        return "?"
    name = _argv0_of_segment(text)
    if name != "cd":
        return name
    segments = SEQUENCING_RE.split(text)
    index = 0
    while True:
        if not _is_plain_segment(segments[index]):
            return "cd"
        following = next(
            (i for i in range(index + 1, len(segments)) if segments[i].strip()), None
        )
        if following is None:
            return "cd"
        index = following
        name = _argv0_of_segment(segments[index])
        if name != "cd":
            return name


def rel(path, repo_root):
    if not repo_root:
        return path
    try:
        return str(Path(path).resolve().relative_to(repo_root))
    except (ValueError, OSError):
        return path


# Claude Code writes ONE JSONL RECORD PER CONTENT BLOCK, so token and turn accounting must key
# on `message.id` and count each message once. Summing per record multiplies the real spend by
# the number of blocks in the turn — measured, 618,508 output tokens against an actual 267,960
# (2.3x) and 621 "turns" against 308. `tool_use` blocks, by contrast, MUST still be read from
# every record, because that is where they live.
#
# HOW the records of one message differ is NOT the same in both transcript kinds, and assuming
# it is cost a 3x undercount:
#   - main-session transcripts repeat the message's finished `usage` on every record — measured
#     across 218 real transcripts, 0 showed any within-message variation;
#   - sub-agent transcripts carry STREAMING PARTIALS, so the later records hold the larger,
#     real counts — 1,350 of 1,374 real sub-agent transcripts vary within a message, and taking
#     the first record's usage under-reported sub-agent output by 2.95x store-wide (11.1M
#     against 32.7M), 19x on one run.
# Taking the per-message MAXIMUM is therefore correct for both, and provably a no-op for main.
#
# The maximum is necessary but NOT sufficient. A message's usage is final only on a record whose
# `stop_reason` is set; every other record holds the snapshot taken when streaming started,
# under 22 tokens on 97% of such messages whatever their length. Measured store-wide: sub-agent
# messages with a stop record carry 1.2-2.3 content characters per recorded output token, those
# without one 115-215. Only 446 of 2,018 sub-agent transcripts have a stop record on every
# message, and none from Claude Code 2.1.284 on, so on nearly every run the sub-agent maximum
# is partly snapshot. Main transcripts carry it on 34,577 of 34,585 messages, so main
# accounting is left as it was.
#
# No other field holds the true count: the parent's hand-back `usage.totalTokens` is the last
# request's context plus its output, not a sum of output, and a character-based estimate misses
# the thinking tokens, which dominate output and whose text is mostly not recorded. A sub-agent
# message without a stop record is therefore counted as UNRECORDED, never as its snapshot.
def fold_usage(store, mid, line, msg):
    """Field-wise max of one message's usage, keyed by message id."""
    usage = msg.get("usage") or {}
    entry = store.setdefault(
        mid, {"line": line, "model": msg.get("model"), "output": 0, "thinking": 0, "ctx": 0,
              "final": False}
    )
    if msg.get("stop_reason"):
        entry["final"] = True
    entry["output"] = max(entry["output"], usage.get("output_tokens") or 0)
    entry["thinking"] = max(
        entry["thinking"],
        (usage.get("output_tokens_details") or {}).get("thinking_tokens") or 0,
    )
    entry["ctx"] = max(
        entry["ctx"],
        (usage.get("input_tokens") or 0)
        + (usage.get("cache_read_input_tokens") or 0)
        + (usage.get("cache_creation_input_tokens") or 0),
    )
    if entry["model"] is None and msg.get("model"):
        entry["model"] = msg.get("model")
    return entry


def blank_counters():
    return {
        "output_tokens": 0,
        "thinking_tokens": 0,
        "by_model": collections.Counter(),
        "tools": collections.Counter(),
        "turns": 0,
    }


def scan_agent(path):
    """Token spend and shape of one sub-agent transcript.

    Output and thinking are summed over FINAL messages only (see fold_usage);
    `output_unrecorded_messages` counts the rest. The caller reports a non-zero count as
    unknown output, never as the recorded sum."""
    acc = blank_counters()
    stamps = []
    messages = {}
    try:
        fh = path.open("r", encoding="utf-8", errors="replace")
    except OSError:
        return None
    with fh:
        for line in fh:
            if not line.strip():
                continue
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                continue
            if not isinstance(rec, dict):
                continue
            ts = parse_ts(rec.get("timestamp"))
            if ts:
                stamps.append(ts)
            if rec.get("type") != "assistant":
                continue
            msg = rec.get("message") or {}
            fold_usage(messages, msg.get("id") or f"_line{len(messages)}", 0, msg)
            for block in msg.get("content") or []:
                if isinstance(block, dict) and block.get("type") == "tool_use":
                    acc["tools"][block.get("name") or "?"] += 1
    acc["output_unrecorded_messages"] = 0
    for entry in messages.values():
        acc["turns"] += 1
        if not entry["final"]:
            acc["output_unrecorded_messages"] += 1
            continue
        acc["output_tokens"] += entry["output"]
        acc["thinking_tokens"] += entry["thinking"]
        if entry["model"]:
            acc["by_model"][entry["model"]] += entry["output"]
    acc["by_model"] = dict(acc["by_model"])
    acc["tools"] = dict(acc["tools"])
    acc["duration_seconds"] = (
        round((max(stamps) - min(stamps)).total_seconds()) if len(stamps) > 1 else 0
    )
    return acc


def scan_session(path, repo_root, idle_gap):
    if not path.is_file():
        die(f"not a transcript: {path}")

    out = {
        "session_id": path.stem,
        "project_dir": path.parent.name,
        "path": str(path),
        "title": None,
        "cwd": None,
        "git_branch": None,
        "first_ts": None,
        "last_ts": None,
        "total_lines": 0,
        "malformed_lines": 0,
    }
    acc = blank_counters()
    ctx_series = []            # (line, context tokens) for every assistant request
    compactions = []           # line numbers
    human_turns = []           # line numbers of turns the user actually typed
    slash_turns = 0            # of those, slash commands the user typed
    injected_turns = []        # line numbers of skill/SDK-injected prompts
    question_ids = set()       # tool_use_ids of AskUserQuestion calls
    rulings = []               # (line, questions answered) per answered AskUserQuestion
    gate_ids = set()           # tool_use_ids of AskUserQuestion calls with a PLAN_GATE_HEADER question
    plan_gates = 0             # of those, calls the user answered (same test as rulings)
    tool_names = {}            # tool_use_id -> tool name
    tool_argv0 = {}            # tool_use_id -> executable basename, Bash only
    tool_errors = []           # {line, tool, argv0}
    reads = collections.Counter()
    edits = collections.Counter()
    read_lines = collections.defaultdict(list)
    edit_lines = collections.defaultdict(list)
    corpus_reads = collections.Counter()
    corpus_mentions = collections.Counter()
    skill_file_reads = collections.Counter()
    skill_file_mentions = collections.Counter()
    skill_invocations = collections.Counter()
    agent_calls = []           # (tool_use_id, line)
    result_ids = set()         # tool_use_ids that got a tool_result back
    last_result_line = 0       # newest line carrying any tool_result, for in-flight detection
    stamps = []
    messages = {}              # message.id -> field-wise max usage (see fold_usage above)
    bash_outcomes = []         # (line, argv0, ok) in order, for streak detection

    with path.open("r", encoding="utf-8", errors="replace") as fh:
        for lineno, line in enumerate(fh, 1):
            if not line.strip():
                continue
            out["total_lines"] += 1
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                out["malformed_lines"] += 1
                continue
            if not isinstance(rec, dict):
                out["malformed_lines"] += 1
                continue

            if rec.get("type") == "custom-title":
                out["title"] = rec.get("customTitle")
            ts = parse_ts(rec.get("timestamp"))
            if ts:
                stamps.append(ts)
                if out["first_ts"] is None:
                    out["first_ts"] = rec["timestamp"]
                out["last_ts"] = rec["timestamp"]
            if out["cwd"] is None and rec.get("cwd"):
                out["cwd"] = rec["cwd"]
            if out["git_branch"] is None and rec.get("gitBranch"):
                out["git_branch"] = rec["gitBranch"]
            if rec.get("isCompactSummary"):
                compactions.append(lineno)

            rtype = rec.get("type")
            msg = rec.get("message") or {}

            if rtype == "assistant":
                fold_usage(messages, msg.get("id") or f"_line{lineno}", lineno, msg)
                for block in msg.get("content") or []:
                    if not isinstance(block, dict) or block.get("type") != "tool_use":
                        continue
                    name = block.get("name") or "?"
                    params = block.get("input") if isinstance(block.get("input"), dict) else {}
                    acc["tools"][name] += 1
                    tid = block.get("id")
                    if tid:
                        tool_names[tid] = name
                    if name in AGENT_TOOLS and tid:
                        agent_calls.append([tid, lineno])
                    if name == QUESTION_TOOL and tid:
                        question_ids.add(tid)
                    if name == QUESTION_TOOL and tid:
                        qs = params.get("questions")
                        if isinstance(qs, list) and any(
                                isinstance(q, dict) and q.get("header") == PLAN_GATE_HEADER
                                for q in qs):
                            gate_ids.add(tid)
                    if name == "Bash" and tid:
                        tool_argv0[tid] = argv0(params.get("command", ""))
                    param = PATH_PARAMS.get(name)
                    if param and params.get(param):
                        p = rel(str(params[param]), repo_root)
                        if name == "Read":
                            reads[p] += 1
                            read_lines[p].append(lineno)
                        else:
                            edits[p] += 1
                            edit_lines[p].append(lineno)
                    # Corpus and skill reads are counted from any input: the same file
                    # arrives by Read, by `cat`, and inside a Skill body, and all three
                    # cost the same context.
                    blob = json.dumps(params, ensure_ascii=False)
                    is_read = name == "Read" or (
                        name == "Bash" and argv0(params.get("command", "")) in READ_COMMANDS
                    )
                    for area, fname in CORPUS_RE.findall(blob):
                        key = f"{area}/{fname}"
                        corpus_mentions[key] += 1
                        if is_read:
                            corpus_reads[key] += 1
                    for sname in SKILL_RE.findall(blob):
                        skill_file_mentions[sname] += 1
                        if is_read:
                            skill_file_reads[sname] += 1
                    # A Skill tool call is the verb actually running; a SKILL.md appearing in
                    # some other tool's input is only a file read. Conflating them reported
                    # `work` as invoked 25 times in a run that invoked it twice.
                    if name == "Skill" and params.get("skill"):
                        skill_invocations[str(params["skill"])] += 1

            elif rtype == "user":
                content = msg.get("content")
                blocks = content if isinstance(content, list) else []
                has_result = any(
                    isinstance(b, dict) and b.get("type") == "tool_result" for b in blocks
                )
                has_text = isinstance(content, str) or any(
                    isinstance(b, dict) and b.get("type") == "text" for b in blocks
                )
                if has_text and not has_result and not rec.get("isCompactSummary"):
                    text = content if isinstance(content, str) else " ".join(
                        b.get("text", "") for b in blocks
                        if isinstance(b, dict) and b.get("type") == "text"
                    )
                    if is_typed(rec, text):
                        human_turns.append(lineno)
                        slash_turns += text.lstrip().startswith(SLASH_COMMAND_PREFIX)
                    else:
                        injected_turns.append(lineno)
                for b in blocks:
                    if not isinstance(b, dict) or b.get("type") != "tool_result":
                        continue
                    tid = b.get("tool_use_id")
                    if tid:
                        result_ids.add(tid)
                    last_result_line = max(last_result_line, lineno)
                    tname = tool_names.get(tid, "?")
                    # A ruling is one question the user answered: the record's
                    # `toolUseResult.answers` holds one entry per question. A rejected call's
                    # result is a string, so it answered nothing.
                    if tid in question_ids:
                        tur = rec.get("toolUseResult")
                        answers = tur.get("answers") if isinstance(tur, dict) else None
                        if isinstance(answers, dict) and answers:
                            rulings.append([lineno, len(answers)])
                            if tid in gate_ids:
                                plan_gates += 1
                    if tname == "Bash":
                        bash_outcomes.append([lineno, tool_argv0.get(tid, "?"), not b.get("is_error")])
                    if b.get("is_error"):
                        tool_errors.append(
                            {"line": lineno, "tool": tname, "argv0": tool_argv0.get(tid)}
                        )

    if not out["total_lines"]:
        die(f"no records in {path}")

    for entry in messages.values():
        acc["turns"] += 1
        acc["output_tokens"] += entry["output"]
        acc["thinking_tokens"] += entry["thinking"]
        if entry["model"]:
            acc["by_model"][entry["model"]] += entry["output"]
        if entry["ctx"]:
            ctx_series.append([entry["line"], entry["ctx"]])
    ctx_series.sort()

    # --- sub-agents -------------------------------------------------------------------
    agents = []
    sub_dir = path.parent / path.stem / "subagents"
    if sub_dir.is_dir():
        for meta_path in sorted(sub_dir.glob("agent-*.meta.json")):
            try:
                meta = json.loads(meta_path.read_text(encoding="utf-8", errors="replace"))
            except (OSError, json.JSONDecodeError):
                continue
            body = scan_agent(meta_path.with_suffix("").with_suffix(".jsonl")) or {}
            # Same contract as output_split: an agent with an unrecorded message has unknown
            # output, so its figures are null and the final-only sum is labelled as such.
            known = not body.get("output_unrecorded_messages")
            agents.append(
                {
                    "agent_id": meta_path.name.split(".")[0],
                    "agent_type": meta.get("agentType"),
                    "model": meta.get("model"),
                    "spawn_depth": meta.get("spawnDepth"),
                    "tool_use_id": meta.get("toolUseId"),
                    "output_tokens": body.get("output_tokens", 0) if known else None,
                    "output_tokens_recorded": body.get("output_tokens", 0),
                    "thinking_tokens": body.get("thinking_tokens", 0) if known else None,
                    "turns": body.get("turns", 0),
                    "duration_seconds": body.get("duration_seconds", 0),
                    "output_unrecorded_messages": body.get("output_unrecorded_messages", 0),
                    "tools": body.get("tools", {}),
                }
            )

    # A spawn whose tool_result never arrived. delegation.md: "Account for every spawned
    # agent by name; a non-returning agent is an open item, not a pass."
    #
    # The signal is the missing tool_result, NOT a missing agent-*.meta.json. Metas are
    # written at spawn and carry no completion field, so sidecar absence can never mean
    # "did not return": it wrongly flagged every agent in sessions that have no subagents/
    # directory at all, and missed a spawn that truly never returned but had a meta.
    # A retro can run against a session that is still open, where a spawn simply has not come
    # back yet. Measured store-wide: of 1,236 real Agent calls exactly one lacked a result —
    # the in-flight agent of the live session — so reporting every resultless spawn as
    # non-returning hands the reader a false open item.
    #
    # The discriminator is whether ANY tool result arrived after the spawn. If one did, the
    # session carried on without this agent and it genuinely never returned; if none did, the
    # transcript simply ends there and the agent is still running. Comparing against the last
    # spawn's line instead does not work: sibling spawns in one fan-out share a line, so
    # a genuinely non-returning agent would be excused by its siblings.
    in_flight, non_returning = [], []
    for tid, ln in agent_calls:
        if tid in result_ids:
            continue
        (in_flight if ln > last_result_line else non_returning).append(
            {"tool_use_id": tid, "line": ln}
        )

    # --- time -------------------------------------------------------------------------
    stamps.sort()
    elapsed = active = 0
    idle_gaps = []
    if len(stamps) > 1:
        elapsed = round((stamps[-1] - stamps[0]).total_seconds())
        for a, b in zip(stamps, stamps[1:]):
            gap = (b - a).total_seconds()
            if gap <= idle_gap:
                active += gap
            else:
                idle_gaps.append(round(gap))
        active = round(active)

    # --- friction ---------------------------------------------------------------------
    streaks = []
    run_start, run_argv, run_len = None, None, 0
    for ln, a0, ok in bash_outcomes:
        if not ok and a0 == run_argv:
            run_len += 1
        elif not ok:
            run_start, run_argv, run_len = ln, a0, 1
        else:
            if run_len >= 2:
                streaks.append({"argv0": run_argv, "failures": run_len, "first_line": run_start})
            run_start, run_argv, run_len = None, None, 0
    if run_len >= 2:
        streaks.append({"argv0": run_argv, "failures": run_len, "first_line": run_start})

    reread_after_compaction = []
    if compactions:
        first_compact = compactions[0]
        for p, lines in sorted(read_lines.items()):
            before = [l for l in lines if l < first_compact]
            after = [l for l in lines if l > first_compact]
            if before and after:
                reread_after_compaction.append(
                    {"path": p, "before": before, "after": after}
                )

    # Each entry carries the lines it happened on: the verb is told to open the transcript at
    # the line numbers this tool reports "and only there", so a friction class with a count but
    # no lines makes that instruction impossible to follow.
    friction = {
        "repeat_reads": [
            {"path": p, "count": n, "lines": read_lines[p]}
            for p, n in sorted(reads.items()) if n >= REPEAT_READ_THRESHOLD
        ],
        "repeat_edits": [
            {"path": p, "count": n, "lines": edit_lines[p]}
            for p, n in sorted(edits.items()) if n >= REPEAT_EDIT_THRESHOLD
        ],
        "bash_failure_streaks": streaks,
        # Split at the compaction rather than listing every read of the path: the friction is
        # the re-read AFTER context was dropped, and a flat list of six lines does not say
        # which of them is that one.
        "reread_after_compaction": reread_after_compaction,
    }

    sub_output = sum(a["output_tokens_recorded"] for a in agents)
    sub_unrecorded = sum(a["output_unrecorded_messages"] for a in agents)
    out.update(
        {
            "elapsed_seconds": elapsed,
            "active_seconds": active,
            "idle_gaps_seconds": idle_gaps,
            "assistant_turns": acc["turns"],
            "human_turns": len(human_turns),
            "human_turn_lines": human_turns,
            "slash_command_turns": slash_turns,
            "injected_turns": len(injected_turns),
            "rulings": sum(n for _, n in rulings),
            "ruling_lines": [ln for ln, _ in rulings],
            "plan_gates": plan_gates,
            "compactions": len(compactions),
            "compaction_lines": compactions,
            "context_peak_tokens": max((c for _, c in ctx_series), default=0),
            "context_series": ctx_series,
            "output_tokens": output_split(
                acc["output_tokens"], sub_output, sub_unrecorded,
                acc["thinking_tokens"], dict(acc["by_model"]),
            ),
            "tools_main": dict(acc["tools"]),
            "tool_errors": tool_errors,
            "subagents": agents,
            "non_returning_agents": non_returning,
            "in_flight_agents": in_flight,
            "corpus_reads": dict(corpus_reads),
            "corpus_mentions": dict(corpus_mentions),
            "skill_file_reads": dict(skill_file_reads),
            "skill_file_mentions": dict(skill_file_mentions),
            "skill_invocations": dict(skill_invocations),
            "friction": friction,
        }
    )
    return out


def output_split(main, sub_recorded, sub_unrecorded, thinking_main, by_model_main):
    """The output-token block. `subagents` and `total` are null, not a number, when any
    sub-agent message has no final usage: the recorded sum would read as the spend and
    understate it by an unknown factor. `subagents_recorded` keeps that sum, labelled."""
    known = sub_unrecorded == 0
    return {
        "main": main,
        "subagents": sub_recorded if known else None,
        "total": main + sub_recorded if known else None,
        "subagents_recorded": sub_recorded,
        "subagent_messages_unrecorded": sub_unrecorded,
        "thinking_main": thinking_main,
        "by_model_main": by_model_main,
    }


def aggregate(sessions):
    tools = collections.Counter()
    models = collections.Counter()
    corpus = collections.Counter()
    corpus_m = collections.Counter()
    skill_files = collections.Counter()
    skill_file_m = collections.Counter()
    skills = collections.Counter()
    agent_types = collections.Counter()
    agent_models = collections.Counter()
    for s in sessions:
        tools.update(s["tools_main"])
        models.update(s["output_tokens"]["by_model_main"])
        corpus.update(s["corpus_reads"])
        corpus_m.update(s["corpus_mentions"])
        skill_files.update(s["skill_file_reads"])
        skill_file_m.update(s["skill_file_mentions"])
        skills.update(s["skill_invocations"])
        for a in s["subagents"]:
            agent_types[a["agent_type"] or "?"] += 1
            agent_models[a["model"] or "?"] += 1
    return {
        "sessions": len(sessions),
        "elapsed_seconds": sum(s["elapsed_seconds"] for s in sessions),
        "active_seconds": sum(s["active_seconds"] for s in sessions),
        "assistant_turns": sum(s["assistant_turns"] for s in sessions),
        "human_turns": sum(s["human_turns"] for s in sessions),
        "slash_command_turns": sum(s["slash_command_turns"] for s in sessions),
        "injected_turns": sum(s["injected_turns"] for s in sessions),
        "rulings": sum(s["rulings"] for s in sessions),
        "plan_gates": sum(s["plan_gates"] for s in sessions),
        "compactions": sum(s["compactions"] for s in sessions),
        "context_peak_tokens": max((s["context_peak_tokens"] for s in sessions), default=0),
        "output_tokens": output_split(
            sum(s["output_tokens"]["main"] for s in sessions),
            sum(s["output_tokens"]["subagents_recorded"] for s in sessions),
            sum(s["output_tokens"]["subagent_messages_unrecorded"] for s in sessions),
            sum(s["output_tokens"]["thinking_main"] for s in sessions),
            dict(models),
        ),
        "subagents": {
            "count": sum(len(s["subagents"]) for s in sessions),
            "by_type": dict(agent_types),
            "by_model": dict(agent_models),
            "non_returning": sum(len(s["non_returning_agents"]) for s in sessions),
            "in_flight": sum(len(s["in_flight_agents"]) for s in sessions),
        },
        "tools": dict(tools),
        "tool_errors": sum(len(s["tool_errors"]) for s in sessions),
        "corpus_reads": dict(corpus),
        "corpus_mentions": dict(corpus_m),
        "skill_file_reads": dict(skill_files),
        "skill_file_mentions": dict(skill_file_m),
        "skill_invocations": dict(skills),
    }


def tokens(n):
    return "n/a" if n is None else f"{n:,}"


def digest(doc):
    r = doc["run"]
    L = []
    L.append(f"task:            {doc.get('task_id') or '—'}")
    L.append(f"sessions:        {r['sessions']}  ({r['compactions']} compaction(s))")
    L.append(f"elapsed/active:  {r['elapsed_seconds'] // 60} min / {r['active_seconds'] // 60} min")
    L.append(f"context peak:    {r['context_peak_tokens']:,} tokens")
    o = r["output_tokens"]
    L.append(f"output tokens:   {tokens(o['total'])} total = {o['main']:,} main + "
             f"{tokens(o['subagents'])} sub-agent  ({o['thinking_main']:,} thinking in main)"
             + (f"  sub-agent UNRECORDED: {o['subagent_messages_unrecorded']} message(s) have no "
                f"final usage; {o['subagents_recorded']:,} recorded on the rest"
                if o["subagent_messages_unrecorded"] else ""))
    L.append(f"turns:           {r['assistant_turns']} assistant, {r['human_turns']} typed by user "
             f"({r['slash_command_turns']} slash commands), {r['injected_turns']} injected, "
             f"{r['rulings']} rulings, {r['plan_gates']} plan gates")
    sa = r["subagents"]
    L.append(f"sub-agents:      {sa['count']}  by type {sa['by_type']}  by model {sa['by_model']}"
             + (f"  NON-RETURNING {sa['non_returning']}" if sa["non_returning"] else "")
             + (f"  in-flight {sa['in_flight']}" if sa.get("in_flight") else ""))
    L.append(f"tool errors:     {r['tool_errors']}")
    top = sorted(r["tools"].items(), key=lambda kv: -kv[1])[:8]
    L.append(f"tools:           {', '.join(f'{k} {v}' for k, v in top)}")
    if r["corpus_reads"]:
        L.append(f"corpus reads:    {r['corpus_reads']}")
    if r["corpus_mentions"]:
        L.append(f"corpus mentions: {r['corpus_mentions']}")
    if r["skill_file_reads"]:
        L.append(f"SKILL.md reads:  {r['skill_file_reads']}")
    if r["skill_file_mentions"]:
        L.append(f"SKILL.md ment.:  {r['skill_file_mentions']}")
    if r["skill_invocations"]:
        L.append(f"skills invoked:  {r['skill_invocations']}")
    for s in doc["sessions"]:
        L.append("")
        L.append(f"  {s['session_id']}  {s['title']!r}")
        L.append(f"    {s['first_ts']} → {s['last_ts']}  branch={s['git_branch']}")
        L.append(f"    peak {s['context_peak_tokens']:,}  out {tokens(s['output_tokens']['total'])} "
                 f"({s['output_tokens']['main']:,} main)  "
                 f"turns {s['assistant_turns']}  agents {len(s['subagents'])}  "
                 f"errors {len(s['tool_errors'])}  compactions {s['compactions']}")
        f = s["friction"]
        for label, val in (
            ("repeat reads", f["repeat_reads"]),
            ("repeat edits", f["repeat_edits"]),
            ("bash failure streaks", f["bash_failure_streaks"]),
            ("re-read after compaction", f["reread_after_compaction"]),
        ):
            if val:
                L.append(f"    friction — {label}: {val}")
    return "\n".join(L)


def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("transcripts", nargs="+")
    ap.add_argument("--task-id", default=None)
    ap.add_argument("--idle-gap", type=int, default=DEFAULT_IDLE_GAP)
    ap.add_argument("--repo-root", default=None)
    ap.add_argument("--text", action="store_true")
    args = ap.parse_args()

    paths = []
    for t in args.transcripts:
        if t == "-":
            paths.extend(Path(l.strip()) for l in sys.stdin if l.strip())
        else:
            paths.append(Path(t))
    if not paths:
        die("no transcripts given")

    repo_root = Path(args.repo_root).resolve() if args.repo_root else None
    sessions = [scan_session(p, repo_root, args.idle_gap) for p in paths]
    sessions.sort(key=lambda s: (s["first_ts"] or "", s["path"]))

    doc = {
        "task_id": args.task_id,
        "idle_gap_seconds": args.idle_gap,
        "run": aggregate(sessions),
        "sessions": sessions,
    }
    if args.text:
        print(digest(doc))
    else:
        json.dump(doc, sys.stdout, indent=2, sort_keys=False)
        print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
