#!/usr/bin/env bash
# scripts/tests/stub-bench.sh - mock basalt-bench for argument tests (no GPU, no model).
# Records every invocation's arguments one-per-line (spaces stay inside one line = one token),
# then exits with STUB_EXIT (default 0). STUB_ARGS_FILE receives the recording.
# STUB_STDOUT is printed with every @CTX@ replaced by the -p value of THIS invocation: the
# fixtures encode the real prefill length as pp@CTX@ because the harness passes -p <ctx> and
# the real bench prints the ACTUAL prefill length (bench_sessions.cpp:315 "run N ppD D
# tokens"). Without substitution no fixture line could ever contain pp8192/pp32768/pp65536.
set -u
OUT="${STUB_ARGS_FILE:?STUB_ARGS_FILE must be set}"
{
  printf 'INVOCATION\n'
  for a in "$@"; do printf '%s\n' "$a"; done
} >> "$OUT"
if [ -n "${STUB_STDOUT:-}" ]; then
  prev=""
  ctx=16384
  for a in "$@"; do
    if [ "$prev" = "-p" ]; then ctx="$a"; break; fi
    prev="$a"
  done
  printf '%s\n' "$STUB_STDOUT" | sed "s|@CTX@|$ctx|g"
fi
exit "${STUB_EXIT:-0}"
