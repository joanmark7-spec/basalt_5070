# A6 — Optimization plan (RTX 5070, Swift-Qwen4-35B-A3B-NVFP4 target)

Ground rules: this document contains **hypotheses only — no code**. Every
"candidate" is something to MEASURE on the owner's PC under the runbook
(`windows-rtx5070-runbook.md`), never something asserted to be a win. Evidence
grades follow the agreed scheme (corrective pass): **A** = covered by a test
actually run during this mission (logs retained under
`/home/user/evidence-logs/`); **B** = code path found, not runtime-tested —
the grade static code discovery alone earns; **C** = not found or unclear.
Hypothesis rows below are additionally tagged: (B-plan) = suggested by a repo
document, (C) = speculation. No performance claim without the target model on
the target GPU.

## 1. Dropped candidates — A5 shows they already exist (do not build)

| Naive candidate | Status | Evidence |
|---|---|---|
| Add CUDA-graph decode capture | **EXISTS (B)** | `include/basalt/core/graph.hpp:45,80-81`, `window_sync.hpp:39-41` |
| Add async expert prefetch | **EXISTS (B)** | `expert_source.hpp:177,585`, `kernels/cpu/pool.hpp:223-236` |
| Add prefill batching (separate from `--prefill`) | **EXISTS (B)** | `qwen4exp/load/cache_fill.cpp:184-238`, `cli/kv_batch.hpp`, `load/prefill.cpp:32` |
| Separate expert placement from resident budget | **EXISTS (B)** | `model_file.hpp:129` + `expert_layout.cpp` vs `--resident-experts` (`flags.toml:279`) + `device.hpp:49,72` |
| Add NVFP4/INT8/IQ4_NL/FP8-hc/MTP/DFlash2 support | **EXISTS (B)** — except the convert-side NVFP4/IQ4_NL-PLE/MTP tests actually run this mission (grade A there; see `model-compatibility.md`) | A5 component table |

These become **measure-and-tune** items in §2, not implementation items.

## 2. Candidate optimizations (hypotheses, ordered by the fork's own priority plan)

Source of the ordering: `docs/fork-5070/SM120_OPTIMIZATION_ROADMAP.md` §3 (grade B
— the plan's own impact ratings, unmeasured). Each row names the runbook experiment
that tests it; none is implemented here.

| # | Hypothesis (B-plan unless noted; C = speculation) | Knob / mechanism | Tested by | Drop condition |
|---|---|---|---|---|
| 1 | **P0** Expert residency on 12 GB dominates: more resident experts (or NVFP4-vs-INT8 KV) raises tok/s at long context | `--resident-experts`, `--kv int8|nvfp4` (BASELINE B3) | runbook **X10** (resident ladder — kept SEPARATE from X1) | A5 mechanism is grade B (found, not tested) and measurement shows no residency pressure |
| 2 | **P0** PLE IO mode is the second lever: `direct` (NVMe) vs `ram` trades10.7 GiB RAM for read latency | `--ple-io direct|ram` (BASELINE B5) | runbook X4 | NVMe measured fast enough that RAM buys <1% |
| 3 | **P0** IQ4_NL PLE quant vs Q8_0: memory saved vs quality — **PACK-TIME only**: `--ple-q` lives in `tools/convert/convert.py:656` (convert), it is NOT an engine flag | pack rebuild (quant-change territory: owner project after baseline, never this runbook) | owner A/B after baseline (roadmap §4) | KLD/top-1 regression beyond the doc's published numbers |
| 4 | **P1** NVFP4 tensor-core path efficiency (profile first) | kernels (needs ncu profile) | runbook X5 (profile gate) | profile shows <10% time in NVFP4 GEMMs |
| 5 | **P2** Qwen4 core kernels (GDN/QSA/HC/KV) share | kernels (needs ncu profile) | runbook X5 | profile shows no dominant kernel |
| 6 | **P3** Drafter choice: off / MTP / DFlash2 / DMTP (accept rate vs overhead) | `--spec0`, `--drafter mtp|dflash2` (B1/B2/B4) | **DEFERRED / UNMEASURED** — no runbook experiment covers all four listed variants | accept-rate gain < overhead on measured data |
| 7 | **P4** Runtime overhead: graph/alloc/sampling/CPU-loop share | existing graph machinery (§1) | runbook X5 | profile shows overhead <5% |
| 8 | **P0-adjacent** CPU pool sizing on 6P+8E: `--pool-workers`, `--pool-affinity p-cores` (parser spelling `flags.toml:384`; BASELINE's `pcores` is stale) | BASELINE B6/B7 | runbook X9 | auto setting already at measured optimum |
| 9 | Prefill chunking for NVFP4 blobs: `--prefill auto:N` (auto picks 32768 for >1.5 MiB expert blobs) | `flags.toml:278-280` (flag existence = B, parser line found; benefit = C) | runbook X1 S1/S2 (and X7 ladder) | auto already optimal at the measured cells |
| 10 | `--prefill-cpu-share` (default 0.6) on the 14600KF | `flags.toml:371-372` (B: flag exists; benefit = C) | runbook X4 (shares the PLE run) | CPU share movement changes <2% |

### X1 S1 PLE-mode selection (identical rule to runbook R8 and template §6)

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

Quality guard for every row: `docs/precision/qwen4-35b-a3b.md` KLD/top-1 must not
worsen (BASELINE §5 criterion); tool-calling regressions in a real Claude Code
session are disqualifying regardless of speed.

## 3. FUTURE (deferred by rule or by missing evidence — no code now)

- **LoRA — OUT OF SCOPE (never port):** PR #3620, PR #3919, ReGo2552, and any
  future upstream LoRA item; separate future project (see `upstream-delta.md` §5).
- **Candidates already existing in-tree (§1):** dropped permanently as build items;
  only their measurement remains.
- **Upstream ports worth evaluating later (not now):** `e32af24e3` "qwen4exp: overlap
  direct PLE reads asynchronously with layer 0" — improves mechanism §2.2's overlap;
  other delta highlights in `upstream-delta.md` §1. Porting = a deliberate future
  merge decision, one commit each, after the baseline exists.
- **Any pack rebuild / quant change** (e.g. `--ple-q q8_0` re-converts, `convert.py:656`):
  quant/tokenizer/format changes are out of scope by standing rule — the engine simply
  reads whatever the pack contains.
- **Preset deltas proposed in `SM120_OPTIMIZATION_ROADMAP.md` §6** ("НЕ применены,
  ждут approval"): stay unapplied until the owner approves; `presets/qwen4-5070.json`
  is never changed by this mission.
- **Anything needing runtime data:** P1/P2 kernel priorities, graph-capture
  completeness on sm_120, NVMe throughput for PLE direct — all wait for runbook R4/R5
  numbers (X5 profile gate) before any of them can be promoted from hypothesis.
- **DMTP as a third drafter** (roadmap P3): not in A5's component list; needs a
  separate code-reading pass before it can even be hypothesized against this tree.
