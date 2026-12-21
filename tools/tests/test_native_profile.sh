#!/usr/bin/env bash
# tools/tests/test_native_profile.sh - native round-trip for the .prof format, no GPU/CUDA.
# Compiles the VERBATIM extract of src/core/expert_cache.cpp's reader/writer (via
# extract_profile_funcs.sh) and proves, against tools/analyze_expert_profile.py:
#   1. native selftest: refuse-corrupt + write/read round trip (mirrors expert_profile_save_test)
#   2. byte parity: native writer output == Python writer output for the same ranking
#   3. native reader accepts Python-generated profiles (--make-prof output)
#   4. native reader accepts the shipped pairs-only data/profiles/qwen4exp-40x256.prof
set -euo pipefail
cd "$(dirname "$0")/../.."
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  PASS: $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $1"; }

TMP="$(mktemp -d /tmp/native-profile-test.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

echo "== build the native harness from a fresh extract =="
bash tools/tests/extract_profile_funcs.sh "$TMP/profile_funcs.inc"
g++ -std=c++17 -O1 -I "$TMP" -o "$TMP/harness" tools/tests/native_profile_harness.cpp \
    || { bad "harness compiled"; echo "g++ failed"; exit 1; }
ok "harness compiled from verbatim source extract"

echo "== native selftest =="
if "$TMP/harness" --selftest >"$TMP/selftest.log" 2>&1; then
  ok "native selftest (corrupt refused, round trip equal)"
else
  bad "native selftest"; cat "$TMP/selftest.log"
fi

echo "== byte parity: native writer vs Python writer (identity 40x256) =="
"$TMP/harness" --write "$TMP/native.prof" 40 256 >/dev/null
# shellcheck disable=SC2015  # ok() always exits 0
python3 - "$TMP/native.prof" "$TMP/python.prof" <<'PY' && ok "byte-identical output for the same ranking" || bad "byte-identical output for the same ranking"
import sys
sys.path.insert(0, "tools")
import analyze_expert_profile as m
native_path, python_path = sys.argv[1], sys.argv[2]
# the same identity ranking the harness wrote: (layer, expert) in index order
pairs = [(l, e) for l in range(40) for e in range(256)]
m.write_prof(python_path, 40, 256, pairs)
a = open(native_path, "rb").read()
b = open(python_path, "rb").read()
assert a == b, f"byte mismatch: native {len(a)} vs python {len(b)} bytes"
# and the header really is slots = n_ranked, as the C++ writer does
import struct
hdr = struct.unpack_from("<5I", a, 0)
assert hdr == (1, 40, 256, 10240, 10240), hdr
PY

echo "== native reader accepts a Python-generated profile =="
# shellcheck disable=SC2015  # ok() always exits 0
python3 - <<'PY' && ok "python --make-prof format written" || bad "python --make-prof format written"
import sys, struct, os
sys.path.insert(0, "tools")
import analyze_expert_profile as m
# synthetic routing: 6 records, layers 0..2, k=2
recs = []
import math
def rec(layer, ids):
    b = struct.pack("<ii", layer, len(ids))
    b += struct.pack("<%di" % len(ids), *ids)
    b += struct.pack("<%df" % len(ids), *([0.0] * len(ids)))
    return b
raw = rec(0, [5, 7]) + rec(0, [5, 9]) + rec(1, [3, 3]) + rec(2, [1, 2]) + rec(0, [7, 5]) + rec(2, [1, 2])
open("/tmp/_synthetic_routing.bin", "wb").write(raw)
freq, tokens, per_layer, meta = m.read_routing("/tmp/_synthetic_routing.bin", 40, 256)
assert tokens == 6 and freq[(0, 5)] == 3 and freq[(0, 7)] == 2 and freq[(1, 3)] == 2, (tokens, freq)
ranked = sorted(freq.keys(), key=lambda le: (-freq[le], le[0], le[1]))
m.write_prof("/tmp/_python_made.prof", 40, 256, ranked)
p = m.read_prof("/tmp/_python_made.prof", expect_nl=40, expect_ne=256)
assert p["n_ranked"] == len(ranked) and p["slots"] == len(ranked)
assert p["table"] is not None
PY
if "$TMP/harness" --read /tmp/_python_made.prof 40 256 >"$TMP/read.log" 2>&1; then
  ok "native reader accepts the Python-generated profile"
else
  bad "native reader accepts the Python-generated profile"; cat "$TMP/read.log"
fi
rm -f /tmp/_synthetic_routing.bin /tmp/_python_made.prof

echo "== native reader accepts the shipped pairs-only profile =="
if [ -f data/profiles/qwen4exp-40x256.prof ]; then
  if "$TMP/harness" --read data/profiles/qwen4exp-40x256.prof 40 256 >"$TMP/shipped.log" 2>&1; then
    ok "shipped qwen4exp-40x256.prof accepted (pairs-only, slots=n_ranked)"
  else
    bad "shipped profile accepted"; cat "$TMP/shipped.log"
  fi
else
  bad "shipped profile present (data/profiles/qwen4exp-40x256.prof missing)"
fi

echo "== extract freshness: functions match the current source =="
bash tools/tests/extract_profile_funcs.sh "$TMP/fresh.inc" >/dev/null
if cmp -s "$TMP/profile_funcs.inc" "$TMP/fresh.inc"; then
  ok "extract is reproducible"
else
  bad "extract is reproducible"
fi

echo
echo "test_native_profile: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
