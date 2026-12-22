# A6b — Windows RTX 5070 runbook (R0–R11)

Target: Swift-Qwen4-35B-A3B-NVFP4 pack (name [OWNER CONFIRM]) on the owner's PC
(RTX 5070 12 GB, i5-14600KF, 32 GB, Windows, PowerShell 7). Sandbox has no GPU:
everything below is executed by the owner; the agent only authored and statically
validated it.

**Standing safety (applies to every step):** no installs, no registry/settings/
pagefile/affinity/power-plan/HAGS changes, no clock or power limits, no process is
ever killed — including the owner's server on **8085** (the owner stops it personally
if a step says so); test servers use **`<TEST_PORT>` which is never 8085**; GPU work
is strictly sequential (one workload at a time); every native exit code is read and
printed immediately (`$LASTEXITCODE` in the same command); `nvidia-smi` field names,
the `-q` format, WDDM process visibility and `HwSchMode` are **UNVERIFIED by agent**
and resolved at runtime by the scripts; any missing data is `UNAVAILABLE`, never read
as "GPU free". External tools (`nvidia-smi`, `ncu`, `vswhere`) are UNVERIFIED by agent.

**PRIMARY vs FALLBACK:** steps run the F4 scripts under `scripts/`; every manual
equivalent is labeled `FALLBACK for R<n>` and lists the same items one by one.

## Flag citations (parser = source of truth; never invent a value)

| Flag | Parser line (grade A) | Notes |
|---|---|---|
| `--model FILE` | `data/flags.toml:41` | |
| `--kv FORMAT` | `data/flags.toml:64` | preset uses `int8` |
| `--ple-io direct\|ram` | `data/flags.toml:52` (help `:53`) | B5 knob |
| `--max-context N` | `data/flags.toml:107` | preset `131072` |
| `--max-running N` | `data/flags.toml:211` | preset `1` |
| `--spec N` | `data/flags.toml:228` | preset `8` |
| `--drafter mtp\|dflash2\|dmtp` | `data/flags.toml:231` | preset `dflash2` |
| `--prefill CHUNK` | `data/flags.toml:278-280` | X7 |
| `--prefill-cpu-share F` | `data/flags.toml:371-372` | X8, default 0.6 |
| `--pool-workers N` | `data/flags.toml:382` | X9 |
| `--pool-affinity auto\|p-cores\|all` | `data/flags.toml:384` | **X9: value is `p-cores`** — `BASELINE.md` B7 writes `pcores`, which the parser's own error text (`:384`) rejects; parser wins, discrepancy recorded here [OWNER CONFIRM] with BASELINE.md |
| `--resident-experts` | `data/flags.toml:395` | X1 |
| `--gpu A,B\|all` | `data/flags.toml:79` | |
| `--seed S` | `data/flags.toml:139` | fixed for paired runs |
| `--host` / `--port` | `data/flags.toml:494` / `:500` | defaults `127.0.0.1` / **8080**; the owner's existing server uses `8085` via `--port 8085` |
| `--config FILE` | `data/flags.toml:473` | server config file |
| `--ple-q iq4_nl\|q8_0` | `tools/convert/convert.py:656` | **PACK-TIME (convert), not an engine flag** — never run by this runbook (quant change = owner project only) |

Preset source for comparisons: `presets/qwen4-5070.json` (model path, `gpu 0`,
`kv int8`, `max-context 131072`, `drafter dflash2`, `spec 8`, `ple-io direct`,
`max-running 1`, `server.port 8080`).

---

## R0 — Host/OS inventory
**PRIMARY:** `pwsh -File scripts\windows-rtx5070-validation.ps1 -LogDir <LOG_DIR>` (mode `Check`; read-only; never GPU-blocked).
**FALLBACK for R0 (script missing):** same items by hand, each with its exit code:
`Get-CimInstance Win32_OperatingSystem` (version/build), `Win32_Processor` (model,
cores/threads — P/E split is `UNAVAILABLE` via built-ins, Task Manager shows it),
`Win32_ComputerSystem` (RAM), `Win32_PageFileUsage` (pagefile), `cmake --version`,
`ninja --version`, `$PSVersionTable.PSVersion` (must be 7.x).

## R0b — Record the existing 8085 server (read-only) `[OWNER CONFIRM]`
The owner's Claude Desktop server on **8085 keeps running untouched**. Record, from
the owner's own window / task manager (read-only `Get-CimInstance Win32_Process`
CommandLine — never Stop-Process):

| Item | Owner's 8085 server | `presets/qwen4-5070.json` | Match? |
|---|---|---|---|
| model path | _(owner fills)_ | `../models/Swift-Qwen4-35B-A3B-NVFP4.basalt` | `[OWNER CONFIRM]` |
| `--kv` | | `int8` | `[OWNER CONFIRM]` |
| `--max-context` | | `131072` | `[OWNER CONFIRM]` |
| `--drafter` / `--spec` | | `dflash2` / `8` | `[OWNER CONFIRM]` |
| `--ple-io` | | `direct` | `[OWNER CONFIRM]` |
| `--max-running` | | `1` | `[OWNER CONFIRM]` |
| `--port` / `--host` | `8085` / | `8080` / `127.0.0.1` | expected difference |
| `--config` file | _(path + contents)_ | — | `[OWNER CONFIRM]` |

Redact any API key (`--api-key`, `data/flags.toml:536`) before writing it down.
This step only READS. The test server in R6 runs on `<TEST_PORT>` (≠8085).

## R1 — Toolchain check
**PRIMARY:** `pwsh -File scripts\windows-release-build.ps1 -LogDir <LOG_DIR>` (check-only default: PS7, cmake, ninja, vswhere/MSVC, nvcc from `-CudaDir`/CUDA_PATH/PATH, preset + bench files, optional pack existence).
**FALLBACK for R1:** `cmake --version; echo $?`, `ninja --version; echo $?`,
`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property displayName`,
`"<CUDA_DIR>\bin\nvcc.exe" --version` — each exit code printed immediately.

## R2 — Build
**PRIMARY:** `pwsh -File scripts\windows-release-build.ps1 -LogDir <LOG_DIR> -Build` → runs `cmake --workflow --preset qwen4-5070` (workflow defined in root `CMakePresets.json`; configure preset sets `BASALT_MODELS=qwen4exp`, `BASALT_CPU_NO_AVX512=ON`, `cmake/presets/Windows.json:13-19`) and prints the workflow's exit code.
**FALLBACK for R2:** `cmake --workflow --preset qwen4-5070` by hand, then `echo $?`.
Note (grade A): `BASELINE.md` §0 writes `cmake --workflow --preset release -DBASALT_MODELS=qwen4exp` — `cmake --workflow` takes no `-D` and the fork's own `qwen4-5070` workflow already sets `qwen4exp`; use the fork preset. (BASELINE.md left unedited — outside this task's file list.)

## R3 — Pack verification
**PRIMARY (existing tool):** `scripts\verify-model.ps1 -Path <MODELS_DIR>\Swift-Qwen4-35B-A3B-NVFP4.basalt -ExpectedSize <bytes> -ExpectedSha <hex64>` — prints `size check: MATCH/MISMATCH`, `sha check: MATCH/MISMATCH`, exit 0/1 (behavior proven by `scripts/tests/test-ps1-syntax.ps1`,21/21).
Expected size/SHA come from the HF card (recorded grade B in `docs/fork-5070/AUDIT.md` / `SWIFT_MODEL_AUDIT.md`): size example `34330883482` (from the tool's own usage line), SHA `e8b3afdd…` — **exact values [OWNER CONFIRM] against the card before trusting a MISMATCH**.
**FALLBACK for R3:** PowerShell `Get-FileHash -Algorithm SHA256` + `(Get-Item).Length`, compared by hand; exit-code discipline n/a (manual comparison recorded in the template).

## R4 — Platform state (GPU/driver/PCIe/HAGS/power)
**PRIMARY:** same `Check` run as R0 (it includes): GPU name/driver, nvcc, PCIe gen/width current+max (idle reading — *an idle reading proves nothing*, re-read under load with `-Sample`), BAR1 indicator + WDDM driver model from `nvidia-smi -q` (XML then text), HAGS `HwSchMode` registry read (raw value, meaning UNVERIFIED by agent), `powercfg /getactivescheme` (read-only). All `nvidia-smi` fields are resolved at runtime against `--help-query-gpu` / `--help-query-compute-apps`; anything not listed by the driver is `UNAVAILABLE`.
**FALLBACK for R4:** `nvidia-smi`, `nvidia-smi -q`, `powercfg /getactivescheme`, and `Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode` — printed with exit codes; nothing may be CHANGED here.

## R5 — Idle telemetry (the idle reference for R6)
**PRIMARY:** `pwsh -File scripts\windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Sample -SampleSeconds 60` → CSV + `min/median/max` summary in `<LOG_DIR>` (GPU util, used VRAM, SM/mem clocks, temp, power, throttle reasons, PCIe gen/width, compute-process list; per-interval `nvidia-smi` exit codes printed; empty process list is never read as idle).
**FALLBACK for R5:** manual `nvidia-smi --query-gpu=… --format=csv` once per minute for60 s into a CSV with the same columns; missing fields marked `UNAVAILABLE`.

## R6 — Preflight, start the test server, run the benchmark procedure
1. Owner picks `-VramThresholdMiB` from R5's used-VRAM median plus headroom **[OWNER CONFIRM]**.
2. **PRIMARY:** `pwsh -File scripts\windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Preflight -IdleReferenceFile <R5.csv> -VramThresholdMiB <n> -TestPort <TEST_PORT>` — refuses if `TestPort==8085`, if `TestPort` or `8085` has a listener, or if used VRAM > threshold / `UNAVAILABLE` (exit codes2/3/4 printed). 8085's owner is stopped ONLY by the owner, personally, if the preflight demands it.
3. On PASS, the **owner starts the test server in their own window**: `bin\basalt serve --port <TEST_PORT> …` (`--port` `data/flags.toml:500`, `--host` `:494`, `--config` `:473`; args recorded vs the preset as in R0b). Nothing in this runbook ever starts/stops a server.
4. **PRIMARY:** `… -Run -ServerPid <pid> -TestPort <TEST_PORT>` — verifies the `<TEST_PORT>` listener belongs to that PID, records its start time, then executes **only** the procedure `docs/fork-5070/BASELINE.md` names (`scripts\bench-5070.bat`, exit code printed; `-PackPath` passes the pack path the bat itself documents). If that bat is missing, the script says `NO PROCEDURE` and the manual fallback below is used — no other procedure is invented.
**FALLBACK for R6:** `Get-NetTCPConnection -LocalPort <TEST_PORT> -State Listen` (confirm `OwningProcess`), record `Get-Process -Id <pid>.StartTime`, then run `scripts\bench-5070.bat` by hand and read its exit code immediately.

## R7 — Paired A/B blocks (spread-based criterion)
Reference A = the current agreed config (start: preset B1 defaults); candidate B = the knob under test (any X below). **Order is fixed: AB, BA, AB, BA, AB — five blocks.** Each letter-run follows `BASELINE.md` §2: run the config **twice, take the second** (first warms caches/profile); `--max-running 1`, fixed `--seed` (`flags.toml:139`), same context depth per block. Record per run: decode tok/s (conversation/structured/prose), prefill tok/s at the block's depth, draft accept rate, peak VRAM — into the results template.

Per block: `delta = B − A` (second-of-two values). **Improvement is claimed only if all three hold:**
1. `delta` has the same sign in **≥4 of 5** blocks;
2. the three AB-order blocks and the two BA-order blocks agree on the **median sign** (order-bias check — a sign that flips with order = no claim);
3. `median(delta) > (max(delta) − min(delta)) / 2` — the median gain must exceed half the observed spread (the noise floor of this protocol).

If throttle reasons were active in a block (R4/R5 telemetry), report the medians
**both with and without** that block and never claim an improvement the
without-suspect median fails. Fail = report the regression, do not re-run to fish.

## R8 — X1, the pre-registered staged experiment
Before any X1 data exists, copy the X1 card from `owner-results-template.md` and fill
the stages (values are FIXED here; no post-hoc edits — a change = a new dated card):

| Stage | Config (flags with parser lines) | Decision rule (pre-registered) |
|---|---|---|
| S1 baseline stability | preset B1 (`--drafter dflash2` `:231`, `--kv int8` `:64`, `--ple-io direct` `:52`, `--max-running 1` `:211`) | two runs, second taken; CV of decode tok/s across S1 repeats ≤5% or the card is void (measurement noise too high) |
| S2 residency ladder | `--resident-experts` `:395` at owner-chosen ladder points (low/medium/high), everything else S1 | pick the largest residency whose R7 criterion passes vs S1; if none passes, S1 stays |
| S3 confirm | best-of-S2 vs S1 under the full R7 AB,BA,AB,BA,AB | improvement only per R7's three rules |

X1 = residency on 12 GB (optimization-plan §2 row 1). Record every stage in the
template before looking at the next stage's numbers.

## R9 — Quality gates (parallel to any speed claim)
1. Draft accept rate and average draft length per config (B4 `--spec 0` `:228` is the no-drafter floor) — from the bench logs.
2. KLD/top-1 vs the published reference in `docs/precision/qwen4-35b-a3b.md` (owner-run quality suite; numbers graded by whoever runs it).
3. A real Claude Code session 30–60 min on the candidate config: tool-call count, parse errors, context length (`BASELINE.md` §3) — **zero tool-calling regressions** is a hard gate (`BASELINE.md` §5).
A speed gain that fails any gate is discarded.

## R10 — Minimal path (time-boxed owner order)
**R0b → X1 Stage 1 → X4** — record the existing8085 server (R0b), establish the S1
baseline (R8 S1 under the R7 protocol), then the PLE IO A/B:
**X4 = `--ple-io direct` vs `ram`** (`flags.toml:52-53`, BASELINE B5: RAM cost
~10.7 GiB vs NVMe reads) with the R7 pairing. Everything else waits.

## R11 — Record and commit
Copy `reports/nightly-rtx5070/owner-results-template.md` → fill every table (raw
numbers + the exit codes of the scripts that produced them), then commit the results
as its own commit on `nightly/rtx5070-optimization` (fast-forward push only, no
force, never into `qwen4-5070`). No secrets, no API keys, placeholders `<…>` kept
where a value is still `[OWNER CONFIRM]`.

---

## Experiment index (X1–X9)

| X | Question | Parser citations | Status in this runbook |
|---|---|---|---|
| X1 | residency ladder (pre-registered, R8) | `:395`, `:64`, `:52`, `:211` | **in** (R8) |
| X2 | drafter/spec: off vs MTP vs DFlash2 | `:228`, `:231` | in (R7 pairs) |
| X3 | concurrency shape: `--max-running 1` vs `2` | `:211` | in (R7 pairs) |
| X4 | PLE IO: `direct` vs `ram` | `:52-53` | **in** (R10 minimal path) |
| X5 | kernel profile gate (P1/P2 priorities) | ncu = external tool, **UNVERIFIED by agent** | in as a gate only: owner runs `ncu`, agent never sees GPU data |
| X6 | KV format: `int8` vs `nvfp4` at long context | `:64` | in (R7 pairs) |
| X7 | prefill chunk ladder `auto:N` | `:278-280` | **in — A5 confirmed the batch mechanism exists (`cache_fill.cpp:184-238`) and the parser line** |
| X8 | `--prefill-cpu-share` ladder | `:371-372` | **in — A5 mechanism + parser confirmed** |
| X9 | `--pool-workers` / `--pool-affinity p-cores` | `:382`, `:384` | **in — A5 mechanism + parser confirmed; value `p-cores` per parser (BASELINE's `pcores` = [OWNER CONFIRM] stale)** |

Not in the runbook: any pack rebuild (`--ple-q` is pack-time, `convert.py:656` —
quant changes are out of scope), LoRA (OUT OF SCOPE), anything A5 listed as already
existing in §1 of `optimization-plan.md` (those are measurement rows, not builds).
