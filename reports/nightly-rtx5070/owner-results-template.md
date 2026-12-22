# Owner results template — RTX 5070 (fill on the owner's PC)

Copy this file, fill every cell with RAW numbers (never re-derived), keep every
`[OWNER CONFIRM]` until confirmed, and mark anything not run as `DEFERRED` with a
reason. Exit codes are the ones printed by the command itself, read immediately.

## 0. Run metadata

| Field | Value |
|---|---|
| Date (owner local) | |
| Operator | |
| Fork HEAD at run time (`git rev-parse HEAD`) | |
| Pack name / size / SHA256 | [OWNER CONFIRM] |
| Windows build (`R0`) | |
| Driver / nvidia-smi version (`R4`) | |
| PowerShell version (`R0`) | |
| Log dir used (`<LOG_DIR>`) | |

## 1. R0 + R4 inventory (PRIMARY = F4 Check; FALLBACK = manual)

| Item | Value | Source (script/manual) | Exit code | Notes / UNAVAILABLE |
|---|---|---|---|---|
| OS version/build | | | | |
| CPU model / cores / threads | | | | P/E split: UNAVAILABLE via built-ins? |
| RAM total | | | | |
| Pagefile | | | | |
| cmake / ninja / vswhere / nvcc | | | | |
| GPU name / driver | | | | |
| PCIe gen cur/max, width cur/max | | | | idle reading — proves nothing |
| BAR1 (indicator) | | | | not proof of Resizable BAR |
| WDDM driver model | | | | |
| HAGS `HwSchMode` (raw) | | | | meaning UNVERIFIED by agent |
| Power plan | | | | read-only |

## 2. R0b — existing 8085 server vs `presets/qwen4-5070.json` `[OWNER CONFIRM]`

| Item | 8085 server (owner records) | Preset value | Match? |
|---|---|---|---|
| model path | | `../models/Swift-Qwen4-35B-A3B-NVFP4.basalt` | |
| `--kv` | | `int8` | |
| `--max-context` | | `131072` | |
| `--drafter` / `--spec` | | `dflash2` / `8` | |
| `--ple-io` | | `direct` | |
| `--max-running` | | `1` | |
| `--port` / `--host` | `8085` / | `8080` / `127.0.0.1` | expected difference |
| `--config` file path + contents (redact keys) | | — | |

## 3. R5 — idle Sample reference

| Field | Value |
|---|---|
| CSV path | |
| Samples / interval | |
| min / median / max — `memory.used` (MiB) | |
| min / median / max — `utilization.gpu` (%) | |
| min / median / max — clocks, temp, power | |
| Throttle reasons seen (distinct) | |
| ComputeApps column (distinct; never = idle proof) | |

## 4. R6 — preflight + test server + bench procedure

| Field | Value |
|---|---|
| `-VramThresholdMiB` chosen (from §3 median + headroom) | [OWNER CONFIRM] |
| Preflight exit code (0 pass / 2 param / 3 port / 4 VRAM) | |
| Refusals observed (none expected on a clean run) | |
| `<TEST_PORT>` used (never 8085) | |
| Test server PID / start time / listener verified | |
| `bench-5070.bat` log path | |
| `[bench-5070.bat]` exit code | |
| 8085 server untouched? (must be yes) | |

## 5. R7 — paired blocks (order fixed: AB, BA, AB, BA, AB; each letter = second of two runs)

Per-block raw values (same metric column repeated per metric below; duplicate this
table per metric — decode tok/s, prefill tok/s, accept rate, peak VRAM):

| Block | Order | A value (2nd run) | B value (2nd run) | delta = B−A | Throttle reasons during block | Thermal suspect? |
|---|---|---|---|---|---|---|
| 1 | AB | | | | | |
| 2 | BA | | | | | |
| 3 | AB | | | | | |
| 4 | BA | | | | | |
| 5 | AB | | | | | |

Criterion evaluation (all three required for IMPROVED):

| Check | Result (PASS/FAIL) |
|---|---|
| 1. Same delta sign in ≥4/5 blocks | |
| 2. AB-order subset and BA-order subset agree on median sign | |
| 3. `median(delta) > (max−min)/2` | |

| Medians | Value |
|---|---|
| median(delta) **WITH** all blocks | |
| median(delta) **WITHOUT** thermal-suspect blocks | |
| Verdict (IMPROVED / REGRESSED / NO CLAIM) | |

## 6. R8 — X1 pre-registration card (fill BEFORE any X1 data; no post-hoc edits)

Registered on: ____:____ (date/time, before stage S1) — signature: ______

| Stage | Fixed config (flags + parser lines) | Ladder points (pre-chosen) | Decision rule (from runbook R8) | Result |
|---|---|---|---|---|
| S1 baseline | preset B1 (`:231 :64 :52 :211`) | — | CV ≤5% across repeats or card void | |
| S2 ladder | `--resident-experts :395`, rest = S1 | low / med / high: ______ | largest passing R7 vs S1 | |
| S3 confirm | best-of-S2 vs S1, full R7 pairing | — | R7 three rules | |

Card amendments (new dated card only): ______________________

## 7. Experiment log X1–X9

| X | Date | Config A | Config B | R7 criterion result | Verdict (IMPROVED/REGRESSED/NO CLAIM/DEFERRED) | Notes |
|---|---|---|---|---|---|---|
| X1 residency | | | | | DEFERRED | |
| X2 drafter/spec | | | | | DEFERRED | |
| X3 max-running | | | | | DEFERRED | |
| X4 PLE direct/ram | | | | | DEFERRED | minimal path (R10) |
| X5 ncu profile gate | | | | | DEFERRED | external tool, UNVERIFIED by agent |
| X6 KV int8/nvfp4 | | | | | DEFERRED | |
| X7 prefill chunk | | | | | DEFERRED | |
| X8 prefill-cpu-share | | | | | DEFERRED | |
| X9 pool workers/affinity | | | | | DEFERRED | value `p-cores` per parser `:384` |

## 8. R9 — quality gates (a speed claim dies without these)

| Gate | Result | Evidence (log/session notes) |
|---|---|---|
| Draft accept rate / avg draft length (vs B4 `--spec 0` floor) | | |
| KLD / top-1 vs `docs/precision/qwen4-35b-a3b.md` reference | | |
| Real Claude Code session 30–60 min: tool calls / parse errors / context | | |
| Zero tool-calling regressions (hard gate) | | |

## 9. Exit-code log (every command run for this template)

| Step | Command | Exit code (as printed) |
|---|---|---|
| | | |

## 10. Deferred / not run (with reasons)

| Item | Reason |
|---|---|
| | |
