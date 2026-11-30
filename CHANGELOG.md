# Changelog

What changed in each release of rig, newest first.

## 0.1.1 — 2026-11-30

Fixes. Update the plugin; nothing else to do.

- The clone push gate no longer runs an unrelated checkout's tests. When the commands
  before a push are only literal `cd` commands into existing directories, followed by
  plain commands that do not change directory, the gate now tests only the directory
  that `cd` chain names. Before, it also tested the shell's current directory, so a
  failing suite in a clone the shell had been left in could deny a push to a different
  clone. Any other command shape still gates both directories, as before.
- `range-check` now exits 3 when a fix narrows a list at a cited line (for example,
  "a, b, c and d" cut to "a and b"), so the review step's deletion rule catches a
  narrowing that carries no marker word.

## 0.1.0 — 2026-11-29

Initial dev release. The task loop — gather, change, review, propagate, close — as a
Claude Code plugin: thin verb skills over a normative core, a mechanical guard suite
(word budgets, leak gate, verification and review gates), and multi-repo hub support.
