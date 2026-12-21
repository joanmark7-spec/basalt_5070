# GPU Audit — CUDA/SM120/NVFP4/PLE/MoE/Qwen4/Speculative (Phase 2, read-only)

**Статус: source-code audit завершён; профилирование и замеры — NOT RUN (нет GPU в песочнице).**
Правила: каждый факт со ссылкой на файл; [CONFIRMED] = подтверждено исходником, [HYPOTHESIS] = требует замера, [BLOCKED] = требует ПК/модели.
Цель проекта: **Swift-Qwen4-35B-A3B-NVFP4** (см. `SWIFT_MODEL_AUDIT.md`), RTX 5070 12GB / i5-14600KF / 32GB / Windows 11.

## 1. SM120: компиляция и исполнение [CONFIRMED source / UNVERIFIED runtime]

- `cmake/target_arch.cmake`: принимает **только 120 и 121** (дискретный/интегрированный Blackwell); на x86 по умолчанию `CMAKE_CUDA_ARCHITECTURES=120` (стр. 18–27: regex `^(120|121)$`, «120-real / 121a are still 120 / 121»). Другие архитектуры сборку не пройдут — SM120-специфика зашита в билд.
- Тензорные ядра Blackwell **tcgen05** используются: `src/kernels/cuda/expert_tile.cuh`, `nvfp4_grouped_mma.cuh`, `dense_ops_rows.cuh`, `exl3_rows.cuh`, `gdn_prompt.cu`, `gqa_mma.cuh`, `gqa_prompt_common.cuh`, `head_topk.cu`, `iq_kernels_mma.cuh`. Гейтинг — по `__CUDA_ARCH__ >= 900/800` (не по ==1200): фактическая ветка для sm_120 определяется при компиляции под `120` [CONFIRMED].
- **sm_120-подсказка уже в коде:** `expert_tile.cuh:67` — «the 8-byte copy takes no L2 cache hint: the hinted form **traps on sm_120**» — апстрим обходил ловушку sm_120; следы sm_120-тестирования есть.
- Занятость/регистры/пропускная способность тензорных путей: **UNVERIFIED** — только Nsight Compute на ПК (см. §8).

## 2. NVFP4: путь исполнения [CONFIRMED source]

**Компиляция/декодирование NVFP4:**
- Tile-декод e2m1: `src/kernels/cuda/fp4_cvt.cuh` (`e2m1x8_f16x2`, `nv4_scale_pair`) — включается в QSA-ядра (`qsa_dec_attn.cu:10`, `qsa_prompt_attn.cu:8`).
- **Групповой GEMM NVFP4 (ядро MoE):** `src/kernels/cuda/nvfp4_grouped_mma.cuh` — включён в `iq_kernels.cu:51`; `native_mmvq_mx.cu:4` описывает его арифметику для MXFP8-варианта (`mx_tile_mma`).
- Prompt-путь: `src/prefill/mmq/instances/mmq_nvfp4.cu`, `src/kernels/cuda/window_gemm_nvfp4.cu`, `nvfp4_planes.cu`.
- KV cache NVFP4-вариант: `src/models/qwen4exp/kernels/kv_q4.cu` («shared NVFP4 layout», два 16-элементных NVFP4-блока в слоте q4_0, fused BF16→FWHT-256→NVFP4 pack), `kv_stream.cu`.

**Диспетчер формата:**
- Валидация и CPU-dispatch по type id: `native_fmt()` — `src/kernels/cpu/native_expert.cpp:197` (и `include/basalt/kernels/cpu/native_expert.hpp:55`). NVFP4-ранги CPU: `nvfp4_512_gu_rows` (AVX-512) / `nvfp4_256_gu_rows` (AVX2) — строки 483–491 того же файла, за пробами `cpu_avx512_ok()/cpu_avx2_ok()`. **На 14600KF работает только AVX2/VNNI-ранг** (AVX-512 исключено и в форк-сборке `BASALT_CPU_NO_AVX512`).
- GPU-dispatch форматов: `native_mmvq_*`/`iq_kernels_*` семейство по `GGML_TYPE_NVFP4` (таблица форматов `iq_kernels_formats.cuh`).

**Ограничение по гипотезе:** compute vs bandwidth vs decoding-overhead — **[HYPOTHESIS]**, решается профайлером (P1 в roadmap). Замерять полный MoE-шаг, не только GEMM.

## 3. PLE IQ4_NL: формат, чтение, режимы [CONFIRMED source]

- Таблица: `per_layer_token_embd.weight` = **IQ4_NL в официальном паке** (также Q5_0/Q5_1/Q8_0/BF16/EXL3 для standalone-таблиц) и **не входит в dense-пул**; читается прямо из GGUF-секции файла модели — `include/basalt/models/qwen4exp/kernels/ngram.hpp` (шапка; числа 51.2e9 элементов / 28.8 GB в комментарии — геометрия Flash-Next; для Qwen4-35B-A3B см. docs: **10.73 GiB**).
- Хеш n-gram: **на хосте**, 16 row-индексов на токен из последних 3 id, XOR + `% vocab_size` (не степень двойки), EOS-семантика — `ngram.hpp` (подробно задокументирована, проверяется `ple_parity.cpp`) [CONFIRMED]. Стоимость — CPU-работа на каждый токен decode.
- **Режим `--ple-io direct` (default):** `src/ngram/ple_reader.cpp` — один worker-поток владеет всеми DirectFile-вызовами (стр. 196–197: «One worker thread owns every DirectFile call», `issue` на caller-потоке только ставит job); row-кэш со слотами/блоками (стр. 47–96: `Entry{row, slot}`, «a miss already has the bytes in the caller's buffer»); статистика задержек чтения `read_us` **встроена** (стр. 31) — готовый источник метрики PLE-латентности.
- **Режим `--ple-io ram`:** `PleReader::open_ram` (стр. 578), `ram_mode`, `ram_bytes()` — вся таблица как mmap-секция файла, «held in physical memory from the open on» (`ngram.hpp:143`); память = физически резидентные страницы (Windows file cache + locked — уточняется замером).
- Флаги (проверены в исходниках, НЕ выдуманы): `--ple-io direct|ram`, `--ple-row-cache` (default **1048576**), `--ple-inflight`, `--ple-delay-us` — валидация `src/models/qwen4exp/cli/options.cpp:78`; дефолты `include/basalt/model/flag_defaults.hpp:8-9`.
- Диагностика очереди: `src/program/serve/protocol.cpp:43-44` — сообщение «engine is waiting for the drive… (--ple-io ram)» при проблемах с диском в direct.
- **Рекомендация вендора для целевого пака: `--kv int8 --ple-io ram`** (HF, команда запуска). Дефолт движка — `direct`. **Противоречие решает только обязательный A/B (Phase 4, дизайн — roadmap §4).**

## 4. MoE, экспертный кэш, память: карта потоков [CONFIRMED source / HYPOTHESIS bottleneck]

**Поток данных (SSD → RAM → VRAM):**
```
Swift пак 32.02 GiB (NVFP4 эксперты + int8 dense + IQ4_NL PLE + MTP/DFlash2 + vision)
  ├─ Эксперты: mmap-секция файла → homes: GPU-слоты | pinned RAM | mapped file
  │    (src/core/expert_tier*.cpp, ExpertTierSpec: main card / peer / pinned / mapped; per-layer LRU)
  │    ├─ на 12 GB: ~60%+ экспертов НЕ в VRAM (вендор: «16 GB cards keep remaining experts in RAM»)
  │    ├─ CPU-считает вытесненные: src/kernels/cpu/pool.cpp, auto_pool_workers (14600KF ≈ 13 воркеров, tune_low A/B)
  │    └─ свопы: SwapRanker (src/models/qwen4exp/serve/tier_rank.hpp, usage-based, promote-margin 10)
  ├─ PLE 10.73 GiB: прямая секция файла → direct (per-token reads, row-cache) ИЛИ ram (mmap, физически в RAM)
  ├─ KV: VRAM (int8 11.8 KB/tok / nvfp4 7.0 KB/tok)
  └─ Dense/int8 + HC/fp8 + head/int8: VRAM (dense_i8.cpp place → WeightTable)
```
- Планировщик VRAM под маленькие карты: `src/models/qwen4exp/load/cache_size.cpp` — автоуменьшение резерва при нехватке слотов (стр. 280–299: «a small card», `kSmallReserveMib`, если `expert_cache < min_slots && !vram_reserve_given`).
- Размер/заполнение кэша: `load/cache_size.cpp`, `cache_fill.cpp`, `resident_plan.cpp`, `memory_plan.cpp`; профиль по умолчанию `data/profiles/qwen4exp-40x256.prof` (натренирован на 5060 Ti 16 GB — **не на Swift-коде**, переобучение — пункт P0).
- Флаги: `--expert-cache`, `--resident-experts`, `--mmap-experts`, `--pool-workers`, `--pool-affinity`, `--adapt-swaps`, `--expert-profile-save` (аудит stage 1).
- **[HYPOTHESIS P0]** При 12 GB доминирует ли в decode PCIe/RAM-путь экспертов или их вычисление — замер (cache hit, `R4 expert-cache hits` в `cli/report.cpp`, доля CPU-расчётов).
- **Не доказано:** что больший кэш всегда быстрее; что PLE целиком помещается в RAM без давления (32 GiB RAM − ОС − Claude Code − ~11–13 GiB RAM-экспертов − 10.73 GiB PLE ≈ впритык) — считать до A/B.

## 5. Ядра Qwen4-архитектуры [CONFIRMED source]

| Операция | Файлы | Примечание |
|---|---|---|
| Gated DeltaNet | `kernels/gdn_prompt.cu`, `fused_gdn.cu`, decode-ветки в `layer_ops.cpp` | prompt-ядро со sm-спецификой |
| QSA + indexer | `kernels/qsa_dec_attn.cu`, `qsa_dec_fused.cu`, `qsa_decode_attn.cu`, `qsa_prompt_attn.cu`, `qsa_prompt_union.cu`, `native_qsa_indexer.cu`, `qsa_prompt_union_nvfp4.cuh` | NVFP4-тела включают `fp4_cvt.cuh` |
| Hyper-Connections FP8 | `kernels/hc_fp8_mix.cu` + `hc_fp8_mix_{encoded,io,stream,up}.cuh`, `fused_gr.cu`, `gr.cu` | цель `model_qwen4exp_hc_fp8_mix` в `qwen4exp.cmake` |
| KV cache | `kernels/kv_q4.cu`, `kv_stream.cu`, `kv_*` в decode | nvfp4/k8v4/int8 варианты |
| Dense int8 / head | `load/dense_i8.cpp`, `decode/native_dense.cpp`, `native_head.cpp`, `verify/record_head.cpp` | int8 dense+head пака |
| Decode-цикл | `decode/session_loop.cpp`, `session_graphs.cpp`, `expert_dispatch.cpp`, `verify/*` | см. §7 |
| Shape-диспетчер | `include/basalt/models/qwen4exp/shape.hpp` (`kA3b` для Qwen4) | 3 шейпа в апстриме; Flash переиспользуется копиями (осторожно на этапе 2.2) |

## 6. MTP и DFlash 2: совместимость с Swift-паком [CONFIRMED source / UNVERIFIED load]

- **Драфтеры грузятся ИЗ ПАКА, не подменяются:** `cli/options.cpp:34` — «Speculation needs the pack's drafter»; `--spec 0|1` — без спекуляции, драфтер не грузится (`options.cpp:149`); prompt-lookup (suffix drafter) включён по умолчанию (`options.cpp:158`).
- **DFlash 2:** `decode/dflash2.cpp`, `dflash2_load.cpp` («config, byte plan, selector codebooks and load» — RadixArk-кодбук из пака), `dflash2_checks.hpp`; **DMTP** — третий вариант (`dmtp.cpp`, `dmtp_load.cpp`); **MTP** — `decode/mtp/` (load/draft/forward/graphs/head/slots/prefill/batching/context…).
- HF подтверждает состав пака: «bundles … the model's MTP drafter + draft vocabulary, and RadixArk's DFlash 2 block drafter» → **предпосылка совместимости [CONFIRMED source HF]; фактическая загрузка и acceptance — [BLOCKED] до baseline на ПК.**
- Подмена generic-драфтера запрещена спецификацией и структурно маловероятна (загрузка из секций пака) [CONFIRMED].

## 7. Runtime overhead [CONFIRMED source]

- **CUDA Graphs в decode:** `src/models/qwen4exp/decode/session_graphs.cpp` — per-layer `cudaGraphExec_t` (execs/posts/preA/preB/preP), мульти-граф capture («them together is what the old single graph could not do»); `src/core/graph.cpp`. Влияние графов на launch-overhead — [CONFIRMED mechanism], доля — [HYPOTHESIS].
- Prompt-чанкинг привязан к бюджету экспертного кэша: `options.cpp:34`.
- PLE-хеш на хосте на каждый токен (§3) — кандидат в CPU-overhead decode.
- CPU-пул: `pool.cpp` (affinity, tune_low), `cpu_quota.cpp` (cgroup; на Windows — своя ветка, `pool_affinity_test` Linux-only).

## 8. Инструменты профилирования [NOT RUN — ПК]

- В репозитории **нет** скриптов nsys/ncu; `.gitignore` содержит `.nsys-rep`/`.ncu-rep` — апстрим профилировал вручную [CONFIRMED].
- Фактическая установленность Nsight Systems/Compute, `nvidia-smi`, counters — **NOT AVAILABLE/NOT RUN до ПК**. Команды проверки: `nsys --version`, `ncu --version`, `nvidia-smi`.
- Диагностика рантайма (тайминги decode/stage, `--profile`-подобные флаги из stage-1 аудита): **обязательно перепроверить через `basalt --help`/`basalt-bench --help` на ПК перед использованием** (правило №3 спецификации).

## 9. Сводка статусов

| Область | Source | Runtime/профиль |
|---|---|---|
| SM120 компиляция/диспетчер | CONFIRMED | UNVERIFIED (ПК) |
| NVFP4 ядра/диспетчер | CONFIRMED | UNVERIFIED (ПК) |
| PLE IQ4_NL формат/режимы | CONFIRMED | A/B — Phase 4 (ПК) |
| Экспертный кэш/PCIe | CONFIRMED mechanism | HYPOTHESIS bottleneck (P0) |
| MTP/DFlash2 совместимость | CONFIRMED (пак содержит) | UNVERIFIED load/acceptance |
| CUDA Graphs | CONFIRMED mechanism | доля — HYPOTHESIS |
| Профайлеры | нет в репо | NOT RUN (ПК) |
