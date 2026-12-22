# A6b — Windows RTX 5070 runbook (R0–R11)

Target: Swift-Qwen4-35B-A3B-NVFP4 pack (name [OWNER CONFIRM]) on the owner's PC
(RTX 5070 12 GB, i5-14600KF, 32 GB, Windows, PowerShell 7). Sandbox has no GPU:
everything below is executed by the owner; the agent only authored and statically
validated it.

- **standing safety (applies to every step):** no installs, no registry/settings/
  pagefile/affinity/power-plan/HAGS changes, no clock or power limits, no process is
  ever killed — including the owner's server on **8085**: the owner stops it
  **manually, in its own window, after R0b is recorded and before R6**; the benchmark
  path has **no HTTP server at all** (B1–B7 are standalone `basalt-bench.exe` runs
  through `scripts\bench-5070.bat`), so only one inference process ever runs;
  GPU work is strictly sequential; every native exit code is read and printed
  immediately (`$LASTEXITCODE` in the same command); `nvidia-smi` field names,
  the `-q` format, WDDM process visibility and `HwSchMode` are **UNVERIFIED by agent**
  and resolved at runtime by the scripts; any missing data is `UNAVAILABLE`, never read
  as "GPU free" and never used as proof of idleness. External tools (`nvidia-smi`,
  `ncu`, `vswhere`) are UNVERIFIED by agent. Benchmark outputs and logs always land in
  `<LOG_DIR>` (the scripts set `BENCH_OUT_ROOT`; nothing is written to the repository).

**PRIMARY vs FALLBACK:** steps run the F4 scripts under `scripts/`; every manual
equivalent is labeled `FALLBACK for R<n>` and lists the same items one by one.

## Flag citations (parser = source of truth; never invent a value)

| Flag | Parser line (file:line, read this session) | Notes |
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
This step only READS, and it happens **before** the owner stops the 8085 server
(R6 step 1). The benchmark path itself has no server at all — R6 runs standalone
`basalt-bench` after 8085 is down.

## R1 — Toolchain check
**PRIMARY:** `pwsh -File scripts\windows-release-build.ps1 -LogDir <LOG_DIR>` (check-only default: PS7, cmake, ninja, vswhere/MSVC, nvcc from `-CudaDir`/CUDA_PATH/PATH, preset + bench files, optional pack existence).
**FALLBACK for R1:** `cmake --version; echo $?`, `ninja --version; echo $?`,
`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property displayName`,
`"<CUDA_DIR>\bin\nvcc.exe" --version` — each exit code printed immediately.

## R2 — Build
**PRIMARY:** `pwsh -File scripts\windows-release-build.ps1 -LogDir <LOG_DIR> -Build` → runs `cmake --workflow --preset qwen4-5070` (workflow defined in root `CMakePresets.json`; configure preset sets `BASALT_MODELS=qwen4exp`, `BASALT_CPU_NO_AVX512=ON`, `cmake/presets/Windows.json:13-19`) and prints the workflow's exit code.
**FALLBACK for R2:** `cmake --workflow --preset qwen4-5070` by hand, then `echo $?`.
Note (source-verified): `BASELINE.md` §0 writes `cmake --workflow --preset release -DBASALT_MODELS=qwen4exp` — `cmake --workflow` takes no `-D` and the fork's own `qwen4-5070` workflow already sets `qwen4exp`; use the fork preset. (BASELINE.md left unedited — outside this task's file list.)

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

## R6 — Idle gate (owner stops 8085), run the standalone benchmark
**Execution model:** B1–B7 are **standalone `basalt-bench.exe` runs** launched by
`scripts\bench-5070.bat` (`BASELINE.md` §2 names that bat; the bat invokes `%BENCH%`
directly with the preset's parameters). There is **no HTTP server** in the benchmark
path — no test port, no server PID. One inference process at a time: the owner's own
**8085 server is stopped manually by the owner after R0b and before this step** —
this runbook and its scripts never stop anything.

**Two-run procedure (BASELINE.md §2: «каждый прогон — 2 раза, брать второй»):** the
bat executes every B configuration **exactly twice** — execution 1 is a **warm-up**
(caches/profile only, **never** a reported measurement), execution 2 is the
**measured** run (the number recorded in the results template). The executions get
separate labelled trees under `OUTDIR`: `logs\warmup\<TAG>\` (excluded from reported
measurements) and `logs\measured\<TAG>\` (the retained, identifiable measurement);
`bench-raw.log` sections are tagged `[WARMUP 1/2 - not a measurement]` /
`[MEASURED 2/2 - reported result]`. **Report only from the `measured` tree.**
`basalt-bench` itself writes its per-run files into the `--logs` directory it is
given (`engine.log` / `engine-N.log`, `draft.log`, …) and prints its report to
stdout, which the bat captures in `bench-raw.log`.

1. **Sequence:** R0b is recorded while 8085 is still up; only then does the owner
   stop it in its own window.
2. Owner picks the two tolerances (both explicit, owner-configured, `[OWNER CONFIRM]`):
   `-IdleUtilTolerancePct` and `-IdleVramToleranceMiB` — the gate allows current
   telemetry up to *R5 idle median + tolerance* for each.
3. **PRIMARY — Preflight (idle gate only):**
   `pwsh -File scripts\windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Preflight -IdleReferenceFile <R5.csv> -IdleUtilTolerancePct <pct> -IdleVramToleranceMiB <n>`
   — **fails closed**: exit 2 = missing parameters; exit 3 = 8085 still listening or
   the port probe is unknown; exit 4 = idle reference missing/unparseable, util or
   VRAM telemetry `UNAVAILABLE`, or either value above *median + tolerance*.
   The WDDM compute-process list is never used as an idleness proof.
4. **PRIMARY — Run:** the same command with `-Run … [-PackPath <path>]` — re-checks
   the identical idle gate (fail closed), then executes **only**
   `scripts\bench-5070.bat`, with **`BENCH_OUT_ROOT` set to `<LOG_DIR>`** by the
   script (verified mechanism: the bat's unique-result-directory block —
   `OUTDIR=%BENCH_OUT_ROOT%\%STAMP%` — and `bench-5070.sh:73`; without it the
   default `bench-results\bench-5070\%STAMP%` would land **inside the repo** and is
   never used). `[bench-5070.bat] exit=N` is printed immediately; the bat's stdout is
   tee'd to `<LOG_DIR>\bench-run-<ts>.log`. If the bat is missing the script prints
   `NO PROCEDURE` and the fallback below is used — no other procedure is invented.
   **FALLBACK for R6:** confirm `Get-NetTCPConnection -LocalPort 8085 -State Listen`
   returns nothing; then `$env:BENCH_OUT_ROOT="<LOG_DIR>"; scripts\bench-5070.bat`
   from the repo root, reading its exit code immediately.

Check and Sample modes are **not gated** — they stay usable while the GPU is busy;
only Preflight/Run apply the idle gate (P0-5).

## R7 — Paired A/B blocks (spread-based criterion)
Reference A = the current agreed config (start: preset B1 defaults); candidate B = the knob under test (any X below). **Order is fixed: AB, BA, AB, BA, AB — five blocks.** Each letter-run follows `BASELINE.md` §2: run the config **twice, take the second** (first warms caches/profile); `--max-running 1`, fixed `--seed` (`flags.toml:139`), same context depth per block. Record per run: decode tok/s (conversation/structured/prose), prefill tok/s at the block's depth, draft accept rate, peak VRAM — into the results template.

Per block: `delta = B − A` (second-of-two values). **Every metric is judged
SEPARATELY, in its own direction — metrics are never combined into one score:**

| Metric class | Examples | Better means | delta sign that favors B |
|---|---|---|---|
| throughput — higher is better | decode tok/s, prefill tok/s, accept rate | up | **positive** `delta` |
| time/latency — lower is better | TTFT, per-token latency | down | **negative** `delta` |
| memory — lower is better | peak VRAM, peak RAM | down | **negative** `delta` |

For **each metric separately**, an improvement is claimed only if all three hold
(`better-signed delta` = delta flipped to the metric's favorable direction above):
1. `better-signed delta` has the same sign in **≥4 of 5** blocks;
2. the three AB-order blocks and the two BA-order blocks agree on the **median sign**
   (order bias — a sign that flips with order = no claim for that metric);
3. `|median(delta)| > (max(delta) − min(delta)) / 2` — the median gain must exceed
   half the observed spread **of that metric** (its noise floor).

A config can win on one metric and lose on another: report each verdict in its own
row of the template; never merge them into an ambiguous positive-delta rule.

If throttle reasons were active in a block (R4/R5 telemetry), report each metric's
medians **both with and without** those blocks and never claim a metric the
without-suspect median fails. Fail = report the regression, do not re-run to fish.

## R8 — X1, the pre-registered staged experiment (restored definition)
Before any X1 data exists, copy the X1 card from `owner-results-template.md`. Values
below are FIXED; no post-hoc edits — a change = a new dated card.

**X1 factors (Stage 1):** `--ple-io direct|ram` (`flags.toml:52`) ×
`--prefill auto|8192` (`:278`) × context **16K / 64K** (`--max-context` `:107`)
= **8 cells, 3 repeats each** (24 runs).

| Stage | Design | Decision rule (pre-registered) |
|---|---|---|
| **S1** | the 8 cells above, **3 repeats each**; everything else at preset defaults (`--drafter dflash2` `:231`, `--kv int8` `:64`, `--max-running 1` `:211`, `--seed` fixed `:139`) | record all 24 runs, then apply the **S1 PLE-mode selection rule** below (deterministic; no ad-hoc choice) |
| **S2** | for the **winning PLE mode** from S1: `--prefill` **4096 / 6144 / 16384** (`:278`), **three repeats per candidate at BOTH context sizes — 16K and 64K** (6 cells, 18 runs), same protocol | **SCREENING only — not final acceptance.** Finalists are selected by the existing **64K median ranking rule** (the primary metric below): top two candidates by their S2 64K medians |
| **S3** | the **top two finalists** from S2, **five repeats per finalist at BOTH context sizes — 16K and 64K** (2 finalists × 2 contexts × 5 = 20 runs), **ABBA interleaving** within each context block: run order `A B B A A B B A A B` (exactly 5 repeats per config per context) | **FINAL evaluation: all acceptance math uses S3 measurements only** — winner by the pre-registered rule below |

**S1 PLE-mode selection (deterministic — runs after S1 recording, completes before S2):**

1. **Cell validity.** A cell is valid iff all 3 repeats completed (exit 0) and each
   repeat produced a parseable prefill-throughput value for the cell's context.
   A PLE mode is eligible iff all FOUR of its S1 cells (2 prefill variants ×
   2 contexts) are valid. If fewer than one mode is eligible → **`needs more data`**;
   S2 does not start.
2. **Prefill variants.** Within each eligible mode the representative prefill
   variant is the one with the higher **64K cell median** (every median/spread is
   computed only from that single cell's own 3 repeats — raw samples are never
   pooled across cells, modes, or stages). Tie → smaller 64K cell spread (max−min)
   → larger 16K cell median of the tied variants → else **`needs more data`**.
3. **Representative configuration** per mode = (mode, representative prefill): its
   64K cell median/spread is the mode's primary statistic; its 16K cell median
   (same prefill) is the mode's guardrail statistic.
4. **16K guardrail (existing threshold, S1 scope).** Each eligible mode's
   representative 16K median must be ≥ the best valid 16K baseline among S1 cells
   (the highest 16K cell median of the valid S1 cells) minus that best cell's own
   spread (max−min). Modes that fail are ineligible.
5. **64K primary (existing priority).** Among eligible modes the higher
   representative 64K median wins. Tie → smaller representative 64K spread →
   larger representative 16K median → else **`needs more data`**.
6. **Stability gate (existing spread rule, S1 scope).** The primary winner must
   clear the spread gate against the other eligible mode:
   `median(winner) − median(other) > max(spread_winner, spread_other)` on the
   representative 64K cells. If exactly one mode remains eligible, it is the
   winner (no pairwise gate — there is no runner-up). If no mode clears all of
   the above → **`needs more data`** — never choose a PLE mode arbitrarily.
7. Only the winning MODE carries into S2 (the representative prefill variant does
   not — S2 re-sweeps 4096/6144/16384). The S1 matrix (8 cells × 3 repeats),
   thresholds, repeat counts, and the S2/S3 design are unchanged.

**Winner rule (pre-registered) — sample-source rule (no cross-stage pooling):**
every statistic below is computed from a SINGLE stage's repeats: S1 feeds only the
S1 PLE-mode selection above (scoped to S1, never pooled across cells/modes/stages);
S2 feeds only the screening ranking and the 16K baseline; S3 feeds every final
median and spread — S1 samples never enter the S2/S3 acceptance math.

- **primary selection metric = 64K prefill throughput** (median of the repeats);
  S2 screening ranks candidates by their **S2 64K medians**, and the final
  acceptance ranking uses the **S3 64K medians**;
- **16K prefill throughput is a guardrail**: the finalist's **S3 16K median**
  (its own five S3 16K repeats) must not fall below the **best valid 16K
  baseline** by more than **that baseline cell's own spread (max−min)**.
  **Definition:** the best valid 16K baseline = the highest 16K median among
  **valid S2 screening cells** (each cell's own three 16K repeats; a cell is
  invalid if any of its samples fails the validity rules) — the threshold itself
  is unchanged; if no valid S2 16K baseline exists → `needs more data`.
  Evaluated at 16K only; it can only disqualify, never promote;
- **spread gate (stability), 64K — S3 samples only:** per finalist, `median` and
  `spread` (max−min) come from that finalist's **five S3 64K repeats**;
  `median(winner) − median(runner-up)` must exceed
  `max(spread_winner, spread_runner_up)`. **No S1 or S2 samples are pooled into
  these statistics** (the protocol requires S3 for final evaluation);
- if no configuration clears all of the above → report **`needs more data`** —
  **never** select one arbitrarily.

The **resident-experts experiment is separate (X10)** — it is not part of X1 and
never substitutes for it. Record every stage in the template before looking at the
next stage's numbers.

## R9 — Quality gates (parallel to any speed claim)
1. Draft accept rate and average draft length per config (B4 `--spec 0` `:228` is the no-drafter floor) — from the bench logs.
2. KLD/top-1 vs the published reference in `docs/precision/qwen4-35b-a3b.md` (owner-run quality suite; numbers graded by whoever runs it).
3. A real Claude Code session 30–60 min on the candidate config: tool-call count, parse errors, context length (`BASELINE.md` §3) — **zero tool-calling regressions** is a hard gate (`BASELINE.md` §5).
A speed gain that fails any gate is discarded.

## R10 — Minimal path (restored sequence)
**R0b → R2 → R3 → R4 → R5 → R6 → X1 Stage 1 → X4**

1. **R0b** — record the existing 8085 server's configuration *while it still runs*
   (before the owner stops it manually);
2. **R2** build · **R3** pack verify · **R4** platform state · **R5** idle Sample;
3. **R6** — owner stops 8085 manually, then the idle-gated standalone benchmark;
4. **X1 Stage 1** — the 8-cell PLE × prefill × {16K,64K} matrix (R8);
5. **X4** — `--ple-io direct` vs `ram` (`flags.toml:52-53`, BASELINE B5: RAM cost
   ~10.7 GiB vs NVMe reads) under the R7 pairing.

Everything else (X2, X3, X6–X10) waits until this sequence is done.

## R11 — Record and commit
Copy `reports/nightly-rtx5070/owner-results-template.md` → fill every table (raw
numbers + the exit codes of the scripts that produced them), then commit the results
as its own commit on `nightly/rtx5070-optimization` (fast-forward push only, no
force, never into `qwen4-5070`). No secrets, no API keys, placeholders `<…>` kept
where a value is still `[OWNER CONFIRM]`.

---

## Experiment index (X1–X10)

| X | Question | Parser citations | Status in this runbook |
|---|---|---|---|
| **X1** | **PLE × prefill × context matrix** (S1: `direct\|ram` × `auto\|8192` × 16K/64K, 8 cells × 3, then the deterministic PLE-mode selection rule (R8); S2: prefill 4096/6144/16384 for the winning PLE mode at both contexts, 3 repeats — SCREENING, finalists by 64K median; S3: top two finalists at both contexts, 5 repeats, ABBA — FINAL evaluation) — pre-registered winner rule, 64K primary / 16K guardrail (S3 16K vs best valid S2 16K baseline) / spread gate from S3 64K samples only / `needs more data` | `:52`, `:278`, `:107`, `:64`, `:211`, `:231`, `:139` | **in (R8), restored definition** |
| X2 | drafter/spec: off vs MTP vs DFlash2 | `:228`, `:231` | in (R7 pairs) |
| X3 | concurrency shape: `--max-running 1` vs `2` | `:211` | in (R7 pairs) |
| X4 | PLE IO: `direct` vs `ram` | `:52-53` | **in** (R10 minimal path, after X1 S1) |
| X5 | kernel profile gate (P1/P2 priorities) | ncu = external tool, **UNVERIFIED by agent** | in as a gate only: owner runs `ncu`, agent never sees GPU data |
| X6 | KV format: `int8` vs `nvfp4` at long context | `:64` | in (R7 pairs) |
| X7 | prefill chunk ladder `auto:N` | `:278-280` | in — A5 grade B (code path `cache_fill.cpp:184-238` found, not runtime-tested) + parser line |
| X8 | `--prefill-cpu-share` ladder | `:371-372` | in — A5 grade B (code path + parser) |
| X9 | `--pool-workers` / `--pool-affinity p-cores` | `:382`, `:384` | in — A5 grade B (code path + parser); value `p-cores` per parser (BASELINE's `pcores` = [OWNER CONFIRM] stale) |
| **X10** | **resident-experts ladder — SEPARATE from X1, never a substitute for it** | `:395` | in (own R7-paired card in the template) |

Not in the runbook: any pack rebuild (`--ple-q` is pack-time, `convert.py:656` —
quant changes are out of scope), LoRA (OUT OF SCOPE), anything A5 listed as already
existing in §1 of `optimization-plan.md` (those are measurement rows, not builds).
