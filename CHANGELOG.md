# Changelog

What changed in each release of rig, newest first.

## 0.1.2 — 2026-11-30

Fixes. Update the plugin; nothing else to do.

- The clone push gate's settled `cd` chain now admits quoted arguments. A leading
  `cd` followed by, for example, `git commit -m "a quoted message"` and a push was
  treated as unsettled because of the quotes, so the gate still tested the shell's
  stale current directory, and a failing suite there could deny a push to the
  directory the `cd` named. Quoted strings in the commands after the `cd`s are now
  read as data: they cannot change the shell's directory, and a push inside one is
  still judged on its own. A word that quoting disguises as `cd` still unsettles
  the chain, and `eval` now unsettles it too, since a quoted argument could hand
  it a directory change.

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
