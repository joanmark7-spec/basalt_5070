#!/usr/bin/env bash
# tools/tests/extract_profile_funcs.sh OUT.inc - extract the profile reader/writer verbatim from
# src/core/expert_cache.cpp so they can be compiled natively WITHOUT the CUDA toolkit
# (the profile functions are std-only; the file's GPU half starts at the ExpertCache arena code).
# Regenerate this extract whenever expert_cache.cpp changes; the harness test fails if the
# functions no longer match the source.
set -euo pipefail
cd "$(dirname "$0")/../.."
SRC=src/core/expert_cache.cpp
OUT="${1:?usage: extract_profile_funcs.sh OUT.inc}"

# From read_expert_profile through the end of write_expert_profile: three top-level functions,
# each closing with a '}' in column 0.
awk '
  /^bool read_expert_profile\(/ { grab = 1 }
  grab { print; if (/^}/) { closes++; if (closes == 3) exit } }
' "$SRC" > "$OUT"

# sanity: all three functions present
grep -q "^bool read_expert_profile(" "$OUT"
grep -q "^bool write_expert_profile(" "$OUT"
grep -q "rank_learned_profile" "$OUT"
# slots = n_ranked: the writer sets BOTH header fields from ranked.size() (line ~143)
test "$(grep -c "(uint32_t) ranked.size()" "$OUT")" -ge 2
echo "extracted $(wc -l < "$OUT") lines from $SRC -> $OUT"
