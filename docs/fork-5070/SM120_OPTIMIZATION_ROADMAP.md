# SM120 Optimization Roadmap — Swift NVFP4 на RTX 5070

**Цель (единственная):** максимальная стабильная end-to-end производительность `Swift-Qwen4-35B-A3B-NVFP4.basalt` на RTX 5070 12GB + i5-14600KF + 32GB, Windows 11, Claude Code. Метрики корректности — `SWIFT_MODEL_AUDIT.md` §2 (KLD-диапазоны) и tool-call тесты.
**Статус:** Phase 1 = BLOCKED (файл на ПК), Phase 2 = выполнен (`GPU_AUDIT.md`), Phase 3–5 = протоколы готовы, **реализация заморожена до approval gate (§7).**
**Суперседс:** целевая модель сменилась со STQ 2.75 на Swift NVFP4 — `BASELINE.md`/`AUDIT.md` stage-1 остаются историей; идентичность матрицы B1–B7 берётся из `presets/qwen4-5070.json` (только Swift), `PACK=` — явный override пути к тому же файлу (ремонт 2026-12-21).

## 1. Инфраструктура (уже в ветке, не пересоздавать)

| Артефакт | Назначение |
|---|---|
| `presets/qwen4-5070.json` | стартовый профиль — **указывает на Swift-пак (исправлено в tooling-ремонте 2026-12-21)**; kv/ple-io/drafter ждут A/B (§6) |
| `scripts/check-5070.*`, `bench-5070.*` | preflight + матрица замеров (B1–B7), `PACK=` переопределяет пак |
| `scripts/verify-cpu.sh`, `tools/cpu-verify/` | CPU-верификация без CUDA (13/13 и 12/12 — PASS, stage 2) |
| `cmake --workflow --preset qwen4-5070` | сборка `BASALT_MODELS=qwen4exp` + `BASALT_CPU_NO_AVX512=ON` |
| `docs/fork-5070/{AUDIT,BASELINE,ROADMAP}.md` | stage 1 (история) |

Ожидаемый локальный репозиторий на ПК: `D:\LLM\basalt_5070_review`, ветка `qwen4-5070`, upstream `jesdga95/basalt` (проверить `git status`/`git remote -v` перед работой; не сбрасывать/не перебазировать без явного разрешения).

## 2. Phase 3 — Baseline-протокол (все замеры только Swift NVFP4)

**Порядок: последовательно, один GPU-эксперимент за раз** (правило координации §3.7–3.11 спецификации).

1. **Tool inventory (на ПК):** `nsys --version`, `ncu --version`, `nvidia-smi`, `bin\basalt.exe --help`, `bin\basalt-bench --help` — всё, что нет, пометить NOT AVAILABLE. Флаги брать ТОЛЬКО из фактического `--help`.
2. **Команды baseline** (дефолт вендора как опорная точка + варианты):
   ```bat
   REM опорная точка (вендор HF)
   bin\basalt-bench --model models\Swift-Qwen4-35B-A3B-NVFP4.basalt --kv int8 --ple-io ram
   REM наш стартовый профиль
   scripts\bench-5070.bat   REM PACK=.models\Swift-Qwen4-35B-A3B-NVFP4.basalt
   ```
   Фиксируем: TTFT, prefill tok/s, decode tok/s (conversation/structured/prose), inter-token latency, accept rate/mean accepted, VRAM/RAM пик, время загрузки, `R4 expert-cache hits`, PLE read_us (встроенные статистики `ple_reader.cpp:31`), состояние кэшей.
3. **Контексты:** 4K/16K/32K/64K/96K/128K — только реально сгенерированные (не «флаг прошёл»); память и пропускная на каждой точке.
4. **Cold/warm:** ≥3 cold, ≥5 warm; медиана + разброс; НЕ сравнивать разные кэш-состояния; кэши ОС не чистить деструктивно.
5. **Агентские нагрузки (фиксированный набор, 10 пунктов спецификации §8.5):** короткая реализация кода, осмотр репозитория, отладка C++/CUDA/Python, планирование команд, tool calling/структуры, длинный контекст, WebGPU/WGSL, многошаговая задача. Оценивать: корректность, выбор/аргументы инструментов, completion rate, лишний reasoning; **не** самооценка модели как единственный метрик.
6. **Ворота корректности:** `basalt-bench --quality` (KLD-диапазон из `SWIFT_MODEL_AUDIT.md` §2) + runtime-корректность (нет NaN, стабильный длинный контекст) + behavioral (tool calls).
7. Сохранять: сырые выводы, точные команды, конфиги, машиночитаемые результаты → `GPU_BENCHMARKS.md` + raw.

## 3. Phase 5 — Приоритеты (по измеренным узким местам; статус — после baseline)

### P0 — Экспертный кэш, PCIe, PLE IQ4_NL [impact: High — влияет:12GB, вендор подтверждает RAM-вытеснение]
Гипотезы (все [HYPOTHESIS] до замеров): на 12GB большая часть экспертов считается CPU/гоняется по PCIe → decode доминирует трансфером; профиль `qwen4exp-40x256.prof` (обучен на 5060 Ti, не на Swift-коде) даёт неоптимальные residency-решения; PLE mode влияет на TTFT/стабильность при 32GB RAM.
Действия (после approval): baseline кэша (hits, доля CPU-расчётов), переобучение профиля на Swift-коде (`--expert-profile-save`), тюнинг `--adapt-every/--adapt-decay`, `--pool-workers/--pool-affinity` (B6/B7), **обязательный A/B PLE (§4)**. Риск: регрессия стабильности/TTFT — фиксировать в OPTIMIZATION_LOG.

### P1 — NVFP4 Tensor Core [impact: Unknown→Medium, нужен профиль]
Проверить по факту (ncu): используют ли `nvfp4_grouped_mma`/`expert_tile` tcgen05-ветку на sm_120, occupancy/регистры, decoding-overhead vs bandwidth (`fp4_cvt.cuh`). Менять ядро — только после замера и по одному.

### P2 — Ядра Qwen4 (GDN/QSA/HC/KV) [impact: Unknown, приоритет по доле времени из ncu]
Карта — `GPU_AUDIT.md` §5. Приоритизация строго по измеренной доле времени decode/prefill.

### P3 — Спекуляция: B=выкл, C=MTP, D=DFlash2 (+DMTP как третий) [impact: Medium]
Одинаковые промпты/параметры; мерить end-to-end tok/s, не только acceptance; память драфтера; длинные контексты. Драфтеры — только из пака. Выбор — по воспроизводимому лучшему результату без регрессий корректности.

### P4 — Runtime overhead (графы, аллокации, sampling, CPU-loop) [impact: Unknown]
Только после P0–P3; без архитектурных рефакторов.

## 4. Phase 4 — Обязательный A/B PLE (дизайн; выполнение — после approval, последовательно)

Условия одинаковы в обеих ветвях: один и тот же пак+хэш, сборка, промпт, контекст, генерация, `--spec`, состояния кэшей (cold отдельно, warm отдельно). Режимы: `--ple-io direct` vs `--ple-io ram` (оба CONFIRMED в исходниках, `GPU_AUDIT.md` §3). Ничего не эмулировать; ОС-кэш не чистить деструктивно.

| Метрика | direct | ram |
|---|---|---|
| Время загрузки модели | measure | measure |
| Cold TTFT | measure | measure |
| Warm TTFT | measure | measure |
| Prefill / Decode tok/s | measure | measure |
| PLE read_us (встроенные статистики) | measure | n/a (нет чтений) |
| RAM working set / пик (`ram_working_set_bytes`, ple-ab) | measure | measure |
| VRAM | measure | measure |
| Давление на память / пейджинг | measure | measure |
| Стабильность (длинный контекст, сессии) | measure | measure |

Критерий выбора: end-to-end + стабильность + фактический RAM-бюджет (32 GiB − ОС − эксперты в RAM − Claude Code), **не** пик sequential read. Рекомендация вендора (`ram`) — гипотеза, не результат. Результат → `GPU_BENCHMARKS.md`, решение → OPTIMIZATION_LOG.

## 5. Файлы, которые ВЕРОЯТНО изменятся (после approval, по одному)

| Файл | Зачем | Риск |
|---|---|---|
| `presets/qwen4-5070.json` | пак Swift, kv/ple-io по результатам A/B | низкий (конфиг) |
| `src/models/qwen4exp/serve/tier_rank.hpp`, `serve/tier_profile*` | политика свопов под Swift-код | средний (латентность) |
| `data/profiles/` (новый профиль) | residency под Swift + 12GB | низкий (данные) |
| `src/kernels/cpu/pool.cpp` (флаги/дефолты) | CPU-пул под 14600KF | низкий–средний |
| `src/ngram/ple_reader.cpp` | только по результатам A/B | средний (I/O) |
| CUDA-ядра (`nvfp4_grouped_mma.cuh`, `expert_tile.cuh`, `gdn*`, `qsa*`) | только P1–P2 после ncu | **высокий** |

Не трогать без отдельного обоснования: форматы тензоров (NVFP4/IQ4_NL/int8/fp8), tool-call пути, Anthropic/OpenAI API, upstream-fallback'и, адаптивный тиринг (не удалять — только настраивать).

## 6. Пресет — предлагаемые deltas (НЕ применены, ждут approval)

Текущий `presets/qwen4-5070.json` (после tooling-ремонта 2026-12-21): **Swift-пак** `../models/Swift-Qwen4-35B-A3B-NVFP4.basalt`, `kv int8`, `max-context 131072`, `drafter dflash2`, `spec 8`, `ple-io direct`, `max-running 1`, vision off — валидный v2-конфиг, принят `serve/config.py`. Остаётся после approval/A/B: `ple-io` → по замеру (вендор: ram); `drafter`/`spec` → по P3-замерам; `max-context` → по фактическим замерам памяти. Каждый ключ сверить с `--help` на ПК.

## 7. Approval gate — ОТЧЁТ ПЕРВОГО ЭТАПА (§16) и СТОП

1. **Модель:** BLOCKED локально; ожидаемые свойства PASS (HF, SHA совпал) — `SWIFT_MODEL_AUDIT.md`.
2. **SM120:** компиляция/диспетчер CONFIRMED (только 120/121, tcgen05, sm_120-обход в expert_tile.cuh:67); utilisation — UNVERIFIED.
3. **NVFP4-карта:** `GPU_AUDIT.md` §2 (grouped MMA, mmq prompt, fp4_cvt, KV q4, CPU-ранги AVX2 для 14600KF).
4. **PLE IQ4_NL + memory-flow:** `GPU_AUDIT.md` §3–4 (хеш на хосте, direct/ram, row-cache default 1048576, встроенные read_us).
5. **PLE Direct/RAM:** оба режима SUPPORTED (source); A/B — Phase 4 (design §4).
6. **Экспертный кэш/PCIe:** механизм CONFIRMED; «12GB → эксперты в RAM» — заявление вендора; bottleneck — HYPOTHESIS P0.
7. **Qwen4-карта:** `GPU_AUDIT.md` §5.
8. **MTP/DFlash2:** драфтеры в паке CONFIRMED (HF + `options.cpp:34`); загрузка/acceptance — UNVERIFIED.
9. **Профайлеры:** NOT RUN (команды проверки — Phase 3.1).
10. **Baseline:** NOT RUN (нет GPU/модели в песочнице).
11. **Подтверждённые факты vs гипотезы:** см. `GPU_AUDIT.md` §9.
12. **Рекомендуемая первая оптимизация:** (а) baseline + tool inventory, (б) **A/B PLE**, (в) переобучение экспертного профиля под Swift — всё P0, без правок CUDA.
13. **Ожидаемое влияние/риски:** P0 — High impact (вендор подтверждает RAM-вытеснение на ≤16GB), риск — TTFT/стабильность при экономии RAM; CUDA-правки P1–P2 — высокий риск, влияние Unknown до ncu.
14. **Файлы:** §5.
15. **План сборки/тестов:** `cmake --workflow --preset qwen4-5070` → `check-5070` → `verify-cpu.sh` (если менялись CPU-части) → baseline-матрица → `--quality`-ворота → OPTIMIZATION_LOG.

**Категории влияния:** P0 = High; P3 = Medium; P1/P2/P4 = Unknown (после профилирования).
**Статус (2026-12-21): план СОГЛАСОВАН.** Три-этапная программа выполняется без промежуточных подтверждений: Stage 1 (базовый протокол + инвентарь, `GPU_BENCHMARKS.md`), Stage 2 (PLE A/B — скрипт `scripts/ple-ab.ps1`), Stage 3 (expert profiling — `EXPERT_PROFILING.md`, сбор без правок исходников). Единый 9-раздельный отчёт — в конце Stage 3.
**STOP сохраняется перед ЛЮБЫМ изменением рантайм-исходников, CUDA-ядер или постоянных настроек** — только после единого отчёта и отдельного явного разрешения. Дальше — по одному измеренному изменению, KEEP/REVERT по данным, каждое в `OPTIMIZATION_LOG.md`.
