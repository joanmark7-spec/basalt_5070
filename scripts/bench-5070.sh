#!/usr/bin/env bash
# Qwen4-5070 Runtime — baseline matrix B1..B7. Linux variant; for Windows use bench-5070.bat.
# Target model identity: Swift-Qwen4-35B-A3B-NVFP4.basalt ONLY.
#   - default identity comes from presets/qwen4-5070.json (single source of truth);
#   - an externally supplied PACK= overrides only the model PATH — every other
#     parameter is still read from the preset and passed explicitly (never silently,
#     never STQ; code review fix #1).
# Engine flag syntax (verified against src/program/bench_options.cpp for this revision):
#   basalt-bench (--model FILE | --config FILE) [options] [-- ENGINE ARGS...]
#   every unknown --flag is passed to the engine as given; --spec is a bench option, forwarded.
# Exit code: 0 only when every run exited 0. Output goes to a unique directory (never overwritten).
set -u
cd "$(dirname "$0")/.." || exit 1

BENCH="${BENCH:-bin/basalt-bench}"
PRESET="${PRESET:-presets/qwen4-5070.json}"
FAILURES=0

# ---- preset parameters (single source of truth, read in BOTH modes) --------
# Code review fix #1: PACK= overrides only the model PATH; every other parameter
# (gpu, kv, max-context, drafter, spec, ple-io, max-running) comes from the preset
# and is passed explicitly, so a different model path never changes the setup.
# Without PACK the preset file itself is passed via --config (bench converts it to
# engine words, serve/config.py read_config).
[ -f "$PRESET" ] || { echo "ERROR: preset not found: $PRESET"; exit 1; }
PRESET_VALS="$(python3 - "$PRESET" <<'PY'
import json, os, re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8-sig").read()
text = re.sub(r"(?m)^\s*//.*$", "", text)          # serve/util/config_json.py strips // lines the same way
data = json.loads(text)
m = data["models"][0]
base = os.path.dirname(path)
# one value per line: model(abs), gpu, kv, max-context, drafter, spec, ple-io, max-running
vals = [os.path.abspath(os.path.join(base, m["model"])), m["gpu"], m["kv"], str(m["max-context"]),
        m["drafter"], str(m["spec"]), m["ple-io"], str(m["max-running"])]
for v in vals:
    print(v)
PY
)" || { echo "ERROR: could not read the preset parameters from $PRESET"; exit 1; }
mapfile -t PV <<< "$PRESET_VALS"
[ "${#PV[@]}" -eq 8 ] || { echo "ERROR: preset yielded ${#PV[@]} values, expected 8: $PRESET"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  [ -n "${PV[$i]}" ] || { echo "ERROR: preset value #$i is empty in $PRESET"; exit 1; }
done
P_MODEL="${PV[0]}"; P_GPU="${PV[1]}"; P_KV="${PV[2]}"; P_CTX="${PV[3]}"
P_DRAFTER="${PV[4]}"; P_SPEC="${PV[5]}"; P_PLE="${PV[6]}"; P_MR="${PV[7]}"

# ---- model identity ---------------------------------------------------------
MODEL_MODE=""
MODEL_PATH=""
if [ -n "${PACK:-}" ]; then
  MODEL_MODE="PACK-override (path only; parameters from $PRESET)"
  MODEL_PATH="$PACK"
else
  MODEL_MODE="preset ($PRESET)"
  MODEL_PATH="$P_MODEL"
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
  # PACK mode: --model <PACK> plus EVERY preset parameter, passed as engine words
  # (bench forwards them: --gpu/--spec are bench options forwarded at
  # bench_main.cpp:98,113-118; the rest are engine passthrough flags). Run-level
  # flags below override by name (merge_args -> set_arg, engine_session.cpp:437),
  # so the B1..B7 matrix still changes only what it means to change.
  BENCH_GLOBAL=(--model "$MODEL_PATH"
    --gpu "$P_GPU" --kv "$P_KV" --max-context "$P_CTX"
    --drafter "$P_DRAFTER" --spec "$P_SPEC" --ple-io "$P_PLE" --max-running "$P_MR")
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
