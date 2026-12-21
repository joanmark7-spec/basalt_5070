#!/usr/bin/env bash
# scripts/tests/test-bench-sh.sh - deterministic tests for scripts/bench-5070.sh with a stub engine.
# Covers: Swift-only identity, PACK override (incl. spaces), no label leakage, no duplicated args,
# exit-code propagation, unique output directories, missing-model early exit. No GPU required.
set -u
cd "$(dirname "$0")/../.." || exit 1
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  PASS: $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
# has_pair FILE FLAG VALUE - FLAG must be immediately followed by VALUE (consecutive lines)
has_pair() { awk -v f="$2" -v v="$3" 'prev == f && $0 == v { found = 1 } { prev = $0 } END { exit found ? 0 : 1 }' "$1"; }

TMP="$(mktemp -d /tmp/bench-sh-test.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
STUB="$PWD/scripts/tests/stub-bench.sh"
chmod +x "$STUB" scripts/bench-5070.sh

echo "== case 1: no PACK, model missing -> early exit, Swift identity from preset, no STQ =="
OUT1="$TMP/case1.txt"
( PACK='' BENCH="$STUB" STUB_ARGS_FILE="$TMP/case1.args" bash scripts/bench-5070.sh ) >"$OUT1" 2>&1
RC=$?
check "exit code 1" "[ $RC -eq 1 ]"
check "message names the Swift model" "grep -q 'Swift-Qwen4-35B-A3B-NVFP4.basalt' '$OUT1'"
check "message says model not found" "grep -q 'model not found' '$OUT1'"
check "no STQ anywhere in output" "! grep -q 'STQ' '$OUT1'"
check "no bench invocation happened" "[ ! -s '$TMP/case1.args' ]"

echo "== case 2: PACK override with spaces -> correct tokens, no label leak, all runs =="
PACKDIR="$TMP/pack dir"; mkdir -p "$PACKDIR"
PACKFILE="$PACKDIR/Swift dummy (test).basalt"; touch "$PACKFILE"
ARGS2="$TMP/case2.args"; LOG2="$TMP/case2.log"
( PACK="$PACKFILE" BENCH="$STUB" STUB_ARGS_FILE="$ARGS2" BENCH_OUT_ROOT="$TMP/out" bash scripts/bench-5070.sh ) >"$LOG2" 2>&1
RC=$?
check "exit code 0" "[ $RC -eq 0 ]"
NINV=$(grep -c '^INVOCATION$' "$ARGS2")
check "exactly 10 invocations (B1-B7 matrix)" "[ $NINV -eq 10 ]"
check "first token is --model" "[ \"\$(sed -n '2p' '$ARGS2')\" = '--model' ]"
check "second token is the PACK path verbatim (spaces intact, one token)" "[ \"\$(sed -n '3p' '$ARGS2')\" = '$PACKFILE' ]"
check "--kv present" "grep -qx -- '--kv' '$ARGS2'"
check "--ple-io present" "grep -qx -- '--ple-io' '$ARGS2'"
check "label tokens never forwarded (no standalone B1/B5/B7)" "! grep -qxE 'B[0-9]' '$ARGS2'"
check "B7 passes the valid --pool-affinity p-cores value" "grep -qx -- 'p-cores' '$ARGS2'"
check "the invalid 'pcores' value never appears" "! grep -qx -- 'pcores' '$ARGS2'"
check "B7 flag --pool-affinity present" "grep -qx -- '--pool-affinity' '$ARGS2'"
check "model line recorded in log" "grep -q 'model: $PACKFILE' '$LOG2'"
check "B4 label is spec-off" "grep -q 'B4 spec-off' '$LOG2'"
check "B7 label names p-cores" "grep -q 'B7 pool-affinity p-cores' '$LOG2'"
check "old 'no-drafter' label gone" "! grep -q 'no-drafter' '$LOG2'"
check "output dir created under the overridden root" "[ -d '$TMP/out' ] && ls -d '$TMP/out'/*/ >/dev/null 2>&1"
# no duplicated consecutive tokens within one invocation (naive duplication check)
# shellcheck disable=SC2015  # ok() always exits 0, so || bad never runs on success
python3 - "$ARGS2" <<'PY' && ok "no adjacent duplicate tokens in any invocation" || bad "no adjacent duplicate tokens in any invocation"
import sys
inv, cur = 0, []
dups = False
for line in open(sys.argv[1], newline=''):
    line = line.rstrip('\n')
    if line == 'INVOCATION':
        if any(cur[i] == cur[i+1] for i in range(len(cur)-1)): dups = True
        inv += 1; cur = []
    else:
        cur.append(line)
if any(cur[i] == cur[i+1] for i in range(len(cur)-1)): dups = True
sys.exit(1 if dups else 0)
PY

echo "== case 3: stub exits nonzero -> script exits nonzero, failure reported =="
ARGS3="$TMP/case3.args"
( PACK="$PACKFILE" BENCH="$STUB" STUB_ARGS_FILE="$ARGS3" STUB_EXIT=3 BENCH_OUT_ROOT="$TMP/out3" bash scripts/bench-5070.sh ) >"$TMP/case3.log" 2>&1
RC=$?
check "exit code 1" "[ $RC -eq 1 ]"
check "failure summary printed" "grep -q 'DONE WITH FAILURES' '$TMP/case3.log'"
check "all 10 runs still attempted" "[ $(grep -c '^INVOCATION$' "$ARGS3") -eq 10 ]"

echo "== case 4: bench binary missing -> early exit =="
( PACK="$PACKFILE" BENCH="$TMP/nonexistent-bench" bash scripts/bench-5070.sh ) >"$TMP/case4.log" 2>&1
RC=$?
check "exit code 1" "[ $RC -eq 1 ]"
check "names the missing bench" "grep -q 'bench not found' '$TMP/case4.log'"

echo "== case 5: no STQ model path anywhere in the bench scripts =="
check "scripts contain no STQ model filename" "! grep -rE 'Qwen4-35B-A3B-STQ|STQ-2\.750bpw' scripts/bench-5070.sh scripts/bench-5070.bat"

echo "== case 6: PACK keeps EVERY preset parameter (review fix #1) =="
ARGS6="$TMP/case6.args"; LOG6="$TMP/case6.log"
( PACK="$PACKFILE" BENCH="$STUB" STUB_ARGS_FILE="$ARGS6" BENCH_OUT_ROOT="$TMP/out6" bash scripts/bench-5070.sh ) >"$LOG6" 2>&1
RC=$?
check "exit code 0" "[ $RC -eq 0 ]"
check "first token is --model (PACK path first)" "[ \"$(sed -n '2p' "$ARGS6")\" = '--model' ]"
check "second token is the PACK path" "[ \"$(sed -n '3p' "$ARGS6")\" = '$PACKFILE' ]"
# preset pairs that appear ONLY via the fix (run flags never pass these flags/values)
check "preset gpu pair --gpu 0" "has_pair '$ARGS6' --gpu 0"
check "preset max-context pair --max-context 131072" "has_pair '$ARGS6' --max-context 131072"
check "preset max-running pair --max-running 1" "has_pair '$ARGS6' --max-running 1"
check "preset spec pair --spec 8 (B4 still passes --spec 0 for spec-off)" "has_pair '$ARGS6' --spec 8"
check "preset kv pair --kv int8" "has_pair '$ARGS6' --kv int8"
check "preset drafter pair --drafter dflash2" "has_pair '$ARGS6' --drafter dflash2"
check "preset ple-io pair --ple-io direct" "has_pair '$ARGS6' --ple-io direct"
check "--config NOT used in PACK mode" "! grep -qx -- '--config' '$ARGS6'"
check "run-level override still wins (B3 passes --kv nvfp4)" "grep -qx -- 'nvfp4' '$ARGS6'"
check "model line records path-only override" "grep -q 'PACK-override (path only' '$LOG6'"

echo "== case 7: preset missing -> early exit even WITH PACK (parameters source) =="
ARGS7="$TMP/case7.args"; LOG7="$TMP/case7.log"
( PACK="$PACKFILE" PRESET="$TMP/no-such-preset.json" BENCH="$STUB" STUB_ARGS_FILE="$ARGS7" bash scripts/bench-5070.sh ) >"$LOG7" 2>&1
RC=$?
check "exit code 1" "[ $RC -eq 1 ]"
check "names the missing preset" "grep -q 'preset not found' '$LOG7'"
check "no bench invocation happened" "[ ! -s '$ARGS7' ]"

echo
echo "test-bench-sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
