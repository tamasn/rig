#!/usr/bin/env sh
# base-pass-check.sh — the entry for base-pass-check.py, whose header owns the call, the
# environment, the report and the exit codes. exec, so a signal reaches the check that cleans up.
command -v python3 >/dev/null 2>&1 \
  || { echo "base-pass-check: cannot run — python3 is not on PATH" >&2; exit 2; }
exec python3 "$(cd "$(dirname "$0")" && pwd -P)/base-pass-check.py" "$@"
