#!/usr/bin/env bash
# Qwen4-5070 Runtime — baseline matrix B1..B7. Linux variant; for Windows use bench-5070.bat.
# Target model identity: Swift-Qwen4-35B-A3B-NVFP4.basalt ONLY.
#   - default identity comes from presets/qwen4-5070.json (single source of truth);
#   - an externally supplied PACK= overrides it explicitly (never silently, never STQ).
# Engine flag syntax (verified against src/program/bench_options.cpp for this revision):
#   basalt-bench (--model FILE | --config FILE) [options] [-- ENGINE ARGS...]
#   every unknown --flag is passed to the engine as given; --spec is a bench option, forwarded.
# Exit code: 0 only when every run exited 0. Output goes to a unique directory (never overwritten).
set -u
cd "$(dirname "$0")/.." || exit 1

BENCH="${BENCH:-bin/basalt-bench}"
PRESET="presets/qwen4-5070.json"
FAILURES=0

# ---- model identity ---------------------------------------------------------
MODEL_MODE=""
MODEL_PATH=""
if [ -n "${PACK:-}" ]; then
  MODEL_MODE="PACK-override"
  MODEL_PATH="$PACK"
else
  [ -f "$PRESET" ] || { echo "ERROR: preset not found: $PRESET"; exit 1; }
  MODEL_PATH="$(python3 - "$PRESET" <<'PY'
import json, os, re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8-sig").read()
text = re.sub(r"(?m)^\s*//.*$", "", text)          # serve/util/config_json.py strips // lines the same way
data = json.loads(text)
model = data["models"][0]["model"]
print(os.path.abspath(os.path.join(os.path.dirname(path), model)))
PY
)" || { echo "ERROR: could not read the model path from $PRESET"; exit 1; }
  [ -n "$MODEL_PATH" ] || { echo "ERROR: empty model path in $PRESET"; exit 1; }
  MODEL_MODE="preset ($PRESET)"
fi

[ -f "$MODEL_PATH" ] || {
  echo "ERROR: model not found: $MODEL_PATH"
  echo "       source of identity: $MODEL_MODE"
  echo "       put Swift-Qwen4-35B-A3B-NVFP4.basalt at that path, or set PACK= to its real location."
  exit 1
}
[ -x "$BENCH" ] || {
  echo "ERROR: bench not found or not executable: $BENCH (build first: cmake --workflow --preset qwen4-5070)"
  exit 1
}

# ---- unique result directory (BENCH_OUT_ROOT redirects tests; default kept) --
STAMP="$(date +%Y%m%d-%H%M%S)-$$"
OUTDIR="${BENCH_OUT_ROOT:-bench-results/bench-5070}/$STAMP"
mkdir -p "$OUTDIR/logs" || { echo "ERROR: cannot create $OUTDIR"; exit 1; }
OUT="$OUTDIR/bench-raw.log"

if [ -n "${PACK:-}" ]; then
  BENCH_GLOBAL=(--model "$MODEL_PATH")
else
  BENCH_GLOBAL=(--config "$PRESET")
fi

echo "Baseline matrix B1..B7 -> $OUT"
echo "model: $MODEL_PATH  ($MODEL_MODE)" | tee -a "$OUT"
printf 'command prefix: %q ' "$BENCH" "${BENCH_GLOBAL[@]}" >> "$OUT"; printf '\n' >> "$OUT"

# run LABEL ENGINE_ARGS... — the label is consumed here, never forwarded to the engine.
run() {
  local name="$1"; shift
  local tag="${name// /_}"
  local logdir="$OUTDIR/logs/$tag"
  mkdir -p "$logdir"
  {
    echo "=== $name ==="
    printf 'CMD:'
    printf ' %q' "$BENCH" "${BENCH_GLOBAL[@]}" --logs "$logdir" "$@"
    printf '\n'
  } >> "$OUT"
  echo "=== $name ==="
  if "$BENCH" "${BENCH_GLOBAL[@]}" --logs "$logdir" "$@" >> "$OUT" 2>&1; then
    echo "    ok ($name)"
  else
    FAILURES=$((FAILURES + 1))
    echo "    FAILED ($name) - see $OUT"
  fi
  echo >> "$OUT"
}

run "B1 dflash2 kv-int8 direct"  --kv int8  --ple-io direct --drafter dflash2
run "B2 mtp kv-int8 direct"      --kv int8  --ple-io direct --drafter mtp
run "B3 dflash2 kv-nvfp4 direct" --kv nvfp4 --ple-io direct --drafter dflash2
run "B4 spec-off"                --kv int8  --ple-io direct --spec 0
run "B5 B1 + ple-io ram"         --kv int8  --ple-io ram    --drafter dflash2
for n in 5 8 10 13; do
  run "B6 pool-workers $n" --kv int8 --ple-io direct --drafter dflash2 --pool-workers "$n"
done
run "B7 pool-affinity p-cores" --kv int8 --ple-io direct --drafter dflash2 --pool-affinity p-cores

echo >> "$OUT"
if [ "$FAILURES" -eq 0 ]; then
  echo "Done. All runs exited 0. Raw log: $OUT"
  exit 0
fi
echo "DONE WITH FAILURES ($FAILURES run(s) nonzero). Raw log: $OUT"
exit 1
