# A5 — Model compatibility: code-reading of the fork vs the target pack

Method: static reading of the fork tree plus the targeted tests actually run in
this mission (corrective pass — grades restored to the agreed scheme):
**A** = the claim is covered by a test that was actually run during this mission
(raw log retained under `/home/user/evidence-logs/`);
**B** = code path found by reading, NOT runtime-tested (this is the grade static
code discovery alone earns);
**C** = not found or unclear.
Static code discovery alone is never A. The pack composition claim itself
("dense_i8, head_i8, hc_fp8, IQ4_NL PLE, DFlash 2, MTP" for the published
NVFP4 pack) is recorded in `docs/precision/qwen4-35b-a3b.md:208` (grade A for the
document; the physical pack on the owner's disk is [OWNER CONFIRM]).

## 1. Components

| Component | Verdict | Evidence (file:line) | Grade |
|---|---|---|---|
| **NVFP4 experts** | EXISTS (A convert/format side; B engine path) | `include/basalt/artifact/dequant.hpp:298-313` (`dequantize_nvfp4`: 36-byte block, `d[4]` UE4M3 sub-block scales, `qs[32]` E2M1 codes); `include/basalt/artifact/gguf_reader.hpp:100,108,282` (types `NVFP4`, `NVFP4_PLANES`, gguf type 40); `data/flags.toml:279` (prefill `auto` treats "packs whose expert blobs exceed 1.5 MiB, such as NVFP4") | A (convert tests run this mission) / B (engine path static) |
| **INT8 dense/head** | EXISTS in code (**B** — no test run this mission covers it) | pack lists `dense_i8`/`head_i8` (`docs/precision/qwen4-35b-a3b.md:208`); loader ranges `dense, dense_index` (`include/basalt/core/model_file.hpp:129`); Q8_0 type + paths: `gguf_reader.hpp:56`, MoE buffers `x_q8_0`/`dense_q8_1` (`include/basalt/models/qwen4exp/decode/layer.hpp:109-114`); output-head rounding precedent `src/models/hy4flash/model.cpp:445` (other model, mechanism exists) | B (static discovery only - no test run covers it) |
| **IQ4_NL PLE** | EXISTS (A convert side; B engine read path) | PLE = the n-gram table: `docs/precision/qwen4-35b-a3b.md:41` — "n-gram table (PLE) \| IQ4_NL (`--ple-q iq4_nl`): one signed fp16 scale per 32 values … else Q8_0"; codebook path `include/basalt/core/weights.hpp:11,60,83` (`codebook_iq4nl`, fp16 scales); IQ4_NL among the common layer types `src/models/qwen4exp/decode/layer.hpp:110`; dequant `dequant.hpp:129-140` | A (convert tests run this mission) / B (engine read path static) |
| **FP8 Hyper-Connections** | EXISTS in code (**B** — no test run this mission covers it) | `include/basalt/core/model_file.hpp:176-183` — "`hc_fp8` section (meta.hc_fp8): **E4M3 codes** [rows][cols] at `codes`, BF16 row scales" + `HcFp8Copy`; `hc8` section table `model_file.hpp:12-19,129,143-144` (magic `BASALTH8`); converter `tools/convert/hc8.py` computes them "bit for bit as the kernels' quantizer (`hc8_adopt`)" (`model_file.hpp:18-19`) | B (static discovery only - no test run covers it) |
| **BF16 vision** | EXISTS in code (**B**); target-pack membership [OWNER CONFIRM] | `include/basalt/vision/encoder_cpu.hpp:1` — "the vision encoder on the CPU: fp32 activations, **bf16 weights** widened in the GEMM"; qwen4exp vision path `include/basalt/models/qwen4exp/prefill/prefill.hpp:215` (vision HOST rows read in place of tokens) | B (code path found, static only) / C (pack membership not checked) |
| **MTP** | EXISTS (A convert side; B engine path) | MTP chain "draft head + MTP layer, one token a step" `include/basalt/core/draft_cum.hpp:26,32`; pack tensors `mtp_dense, mtp_dense_index, mtp_experts, mtp_draft_vocab` `include/basalt/core/model_file.hpp:130` (`mtp.` prefix, `model_file.hpp:18`); flag `--drafter mtp` (BASELINE B2) | A (convert hash test run this mission) / B (engine path static) |
| **DFlash2** | EXISTS in code (**B** — drafter tests found this mission cover other architectures, not qwen4exp's DFlash2) | "The DFlash2 block drafter" `draft_cum.hpp:27`, calibration note `:31`; safetensors range `model_file.hpp:131`; "A block drafter (DFlash 2)" `include/basalt/dense/model.hpp:82`; flag `--drafter dflash2` (BASELINE B1) | B (static discovery only - no test run covers it) |

Grade basis (tests run this mission, logs retained):
- NVFP4 format/decode: `tools/convert/test_checkpoint.py` (`Nvfp4RepackTest`,
  NVFP4 block-decode spec at `:63`) + `tools/convert/test_checkpoint_glm5next_nvfp4.py`
  — targeted run **80 passed, 2 skipped, 22 subtests, exit 0**
  (`/home/user/evidence-logs/convert-targeted.log`); also green in the full suite.
- IQ4_NL PLE: `tools/convert/test_checkpoint_qwen4moe.py::test_ple_table_from_bf16_shards_as_iq4_nl`
  and `::test_iq4_nl_rows_and_their_method_are_recorded` — same targeted run above.
- MTP: `tools/convert/test_checkpoint.py::CheckpointMtpHashTest` — same run.
- Everything else in this file (engine `dequant.hpp`/`weights.hpp`/`model_file.hpp`
  paths, INT8 dense/head, FP8 hc, vision, DFlash2-on-target, all four mechanisms)
  = static discovery only → **B** (static-only never earns A).

## 2. Mechanisms (the four that decide further optimization paths) — grade B throughout: code paths found by reading, none runtime-tested in this mission

| Mechanism | exists / does-not / unclear | Evidence (file:line) | Note |
|---|---|---|---|
| Prefill **batch** distinct from the `--prefill` flag | **exists (B)** | `--prefill` is only the chunk ceiling: `data/flags.toml:278-280` (`CHUNK`, `auto` chunking); batching machinery is separate: `src/models/qwen4exp/load/cache_fill.cpp:184-238` (`stage_batch_slots`, `pipe_batch_want`, `o.batch >= 2` → `batch_graphs`), `src/models/qwen4exp/cli/kv_batch.hpp` (KV batch kernels), batched-prefill timing `src/models/qwen4exp/load/prefill.cpp:32,115` | Also `--prefill-cpu-share` (`flags.toml:371-372`) splits streamed prompt experts CPU/GPU — a second, separate knob |
| Expert **placement** distinct from **resident budget** | **exists (B)** | Placement: `experts_layout` file range `model_file.hpp:129`, `src/kernels/cpu/expert_layout.cpp` (fork), "a placement prices the same on every start" `include/basalt/core/device.hpp:49`. Resident budget: `--resident-experts` lent slots `flags.toml:279`, "blocks must all be resident at once … sizes itself by the card" `device.hpp:72` | Two different mechanisms, no shared state found |
| **CUDA graph decode capture** | **exists (B)** | `include/basalt/core/graph.hpp:45,80-81` (owns `cudaGraph_t` + `cudaGraphExec_t`, "One recorded graph"), `include/basalt/core/window_sync.hpp:39-41` (`cudaGraphLaunch`), `include/basalt/model/batch_driver.hpp:142`, verify-graph reserve `cache_fill.cpp:238` (`batch_graph_count`) | Capture site = `graph.hpp`; exact decode-vs-verify split confirmed at runtime by owner if needed |
| **Async expert prefetch** | **exists (B)** | `include/basalt/core/expert_source.hpp:177` (`virtual prefetch(layer, expert)`), `:585` (concrete override), `include/basalt/kernels/cpu/pool.hpp:223-236` (`prefetch_until_ready` — "prefetch its `bytes` of down rows"), page-cache note `expert_source.hpp:255` | Upstream's async direct-PLE overlap (`e32af24e3`) is NEWER than this fork — see upstream-delta.md |

## 3. What code reading cannot settle here (owner runtime / [OWNER CONFIRM])

- The physical pack on the owner's disk matching the composition above (hashes → R3).
- Whether the target Swift pack ships vision weights (BF16 vision row above).
- Numerical quality (KLD/top-1) of any configuration — needs the model on the GPU.
- NVFP4/INT8/IQ4_NL runtime paths on sm_120 (compiled-in here, executed only on the owner's PC).
