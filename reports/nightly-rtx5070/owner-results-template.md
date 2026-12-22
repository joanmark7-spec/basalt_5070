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

## 4. R6 — idle gate + standalone bench (no server, no PID)

| Field | Value |
|---|---|
| R0b recorded BEFORE the owner stopped 8085? (must be yes) | |
| `-IdleUtilTolerancePct` chosen (vs §3 util median) | [OWNER CONFIRM] |
| `-IdleVramToleranceMiB` chosen (vs §3 VRAM median) | [OWNER CONFIRM] |
| Preflight exit code (0 pass / 2 param / 3 = 8085 up / 4 = gate fail) | |
| Refusals observed (none expected on a clean run) | |
| Owner stopped 8085 manually? (must be yes; script never stops it) | |
| `BENCH_OUT_ROOT` set to `<LOG_DIR>` by the script? | |
| `bench-5070.bat` tee log path (under `<LOG_DIR>`) | |
| Bench outputs location (must be `<LOG_DIR>\<stamp>`, never in the repo) | |
| `[bench-5070.bat]` exit code | |
| 8085 server untouched by the scripts? (must be yes) | |

## 5. R7 — paired blocks (order fixed: AB, BA, AB, BA, AB; each letter = second of two runs)

**One table per metric — metrics are judged separately, never combined.**
Copy the block table below once per metric and write the direction next to its name:

- throughput (**higher better**): decode tok/s, prefill tok/s, accept rate
- time/latency (**lower better**): TTFT, per-token latency
- memory (**lower better**): peak VRAM, peak RAM

| Block | Order | A value (2nd run) | B value (2nd run) | delta = B−A | better-signed delta | Throttle reasons | Thermal suspect? |
|---|---|---|---|---|---|---|---|
| 1 | AB | | | | | | |
| 2 | BA | | | | | | |
| 3 | AB | | | | | | |
| 4 | BA | | | | | | |
| 5 | AB | | | | | | |

(`better-signed delta` = delta for throughput; `−delta` for latency/memory.)

Criterion evaluation **per metric** (all three required for IMPROVED on that metric):

| Check | Result (PASS/FAIL) |
|---|---|
| 1. better-signed delta same sign in ≥4/5 blocks | |
| 2. AB-order and BA-order subsets agree on median sign | |
| 3. `abs(median(delta)) > (max−min)/2` for this metric | |

| Per-metric medians | Value |
|---|---|
| median(delta) **WITH** all blocks | |
| median(delta) **WITHOUT** thermal-suspect blocks | |
| Verdict for THIS metric (IMPROVED / REGRESSED / NO CLAIM) | |

Final per-metric scoreboard (no aggregate score exists):

| Metric (direction) | Verdict |
|---|---|
| decode tok/s (up) | |
| prefill tok/s (up) | |
| accept rate (up) | |
| TTFT / latency (down) | |
| peak VRAM (down) | |

## 6. R8 — X1 pre-registration card (fill BEFORE any X1 data; no post-hoc edits)

Registered on: ____:____ (date/time, before stage S1) — signature: ______

| Stage | Fixed design (flags + parser lines) | Cells / repeats | Decision rule (from runbook R8) | Result |
|---|---|---|---|---|
| S1 | `--ple-io direct\|ram` `:52` × `--prefill auto\|8192` `:278` × context 16K/64K `:107`, rest preset defaults (`:231 :64 :211 :139`) | 8 cells × 3 repeats = 24 runs | record all; no selection | |
| S2 | winning PLE mode from S1; `--prefill` 4096 / 6144 / 16384 `:278`; **both context sizes: 16K AND 64K** | 3 prefills × 2 contexts = 6 cells × **3 repeats per candidate at both contexts** = 18 runs | **SCREENING, not final acceptance** — finalists = top two by the existing **64K median ranking** (S2 64K medians) | |
| S3 | top two **finalists** from S2; **each at BOTH context sizes: 16K AND 64K** | **5 repeats per finalist at both contexts**, ABBA order `A B B A A B B A A B` within each context block | **FINAL evaluation — acceptance uses S3 measurements only**; winner rule below | |

Winner rule (pre-registered, single-stage sample sources — no cross-stage pooling):
primary = **64K prefill throughput** (median) — screening ranks by S2 64K medians,
final acceptance by S3 64K medians; guardrail = **16K**, evaluated per finalist
from its own five **S3 16K** repeats against the **best valid 16K baseline =
highest 16K median among valid S2 screening cells** (each cell's three 16K
repeats; invalid cell = any sample failing the validity rules), minus that
baseline cell's own spread (max−min) — threshold unchanged; no valid S2 16K
baseline → `needs more data`. Spread/stability gate at 64K uses **S3 samples
only**: per finalist, median and spread (max−min) of its five S3 64K repeats;
`median(win) − median(runner-up)` must exceed `max(spread_win, spread_runner_up)`
— no S1/S2 samples pooled in. Otherwise report **`needs more data`** —
never pick arbitrarily.

Card amendments (new dated card only): ______________________

## 7. Experiment log X1–X10

| X | Date | Config A | Config B | R7 criterion result (per metric) | Verdict (IMPROVED/REGRESSED/NO CLAIM/NEEDS MORE DATA/DEFERRED) | Notes |
|---|---|---|---|---|---|---|
| X1 PLE × prefill × context matrix (S1–S3) | | — (8-cell matrix) | — | per-metric | DEFERRED | pre-registered card §6 |
| X2 drafter/spec | | | | | DEFERRED | |
| X3 max-running | | | | | DEFERRED | |
| X4 PLE direct/ram | | | | | DEFERRED | after X1 S1 (R10) |
| X5 ncu profile gate | | | | | DEFERRED | external tool, UNVERIFIED by agent |
| X6 KV int8/nvfp4 | | | | | DEFERRED | |
| X7 prefill chunk | | | | | DEFERRED | |
| X8 prefill-cpu-share | | | | | DEFERRED | |
| X9 pool workers/affinity | | | | | DEFERRED | value `p-cores` per parser `:384` |
| X10 resident-experts ladder (SEPARATE from X1) | | | | | DEFERRED | never a substitute for X1 |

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
