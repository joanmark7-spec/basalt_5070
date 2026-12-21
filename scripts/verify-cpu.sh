#!/usr/bin/env bash
# scripts/verify-cpu.sh - build and run the CPU kernel verification (tools/cpu-verify) in BOTH modes:
#   1. default build (AVX-512 TUs present, dispatch picks by CPUID)  - proves no regression
#   2. -DBASALT_CPU_NO_AVX512=ON (AVX2-only build for the 14600KF)   - proves the AVX2-only path
# No GPU and no CUDA toolkit needed. Exit non-zero if any mode fails.
set -u
cd "$(dirname "$0")/.."

J="${J:-$(nproc 2>/dev/null || echo 4)}"
fail=0

run_mode() {
  local mode="$1"; shift
  local dir="build/cpu-verify-$mode"
  echo "===================== mode: $mode ====================="
  cmake -S tools/cpu-verify -B "$dir" -DCMAKE_BUILD_TYPE=Release "$@" || { echo "CONFIGURE FAILED ($mode)"; fail=1; return; }
  cmake --build "$dir" -j"$J" || { echo "BUILD FAILED ($mode)"; fail=1; return; }
  ctest --test-dir "$dir" -L cpu --output-on-failure || { echo "TESTS FAILED ($mode)"; fail=1; return; }
  echo "mode $mode: OK"
}

run_mode default
run_mode no-avx512 -DBASALT_CPU_NO_AVX512=ON

if [ "$fail" -eq 0 ]; then
  echo "ALL MODES PASSED"
else
  echo "FAILURES PRESENT"
fi
exit "$fail"
