#!/usr/bin/env bash
# scripts/tests/stub-bench.sh - mock basalt-bench for argument tests (no GPU, no model).
# Records every invocation's arguments one-per-line (spaces stay inside one line = one token),
# then exits with STUB_EXIT (default 0). STUB_ARGS_FILE receives the recording.
set -u
OUT="${STUB_ARGS_FILE:?STUB_ARGS_FILE must be set}"
{
  printf 'INVOCATION\n'
  for a in "$@"; do printf '%s\n' "$a"; done
} >> "$OUT"
if [ -n "${STUB_STDOUT:-}" ]; then printf '%s\n' "$STUB_STDOUT"; fi
exit "${STUB_EXIT:-0}"
