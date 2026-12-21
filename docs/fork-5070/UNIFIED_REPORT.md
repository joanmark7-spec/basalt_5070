# Единый отчёт — Swift-Qwen4-35B-A3B-NVFP4 на RTX 5070 (qwen4-5070)

**Дата:** 2026-12-21 · **Коммит:** `7ec0155` · **Статус программы:** Stage 1–3 подготовка ВЫПОЛНЕНА; измерения BLOCKED (модель — **USER VERIFICATION PENDING**); **STOP перед любыми изменениями рантайм-исходников/CUDA/постоянных настроек сохраняется.**
Категории: CONFIRMED (источник) / MEASURED (по логам песочницы) / HYPOTHESIS / BLOCKED / NOT RUN.

---

## 1. Инвентарь окружения
- **Готово:** `scripts/env-inventory.bat` (ЦП/ОЗУ/GPU+драйвер/CUDA/MSVC/CMake/Ninja/profilers/диск/git/наличие модели → `bench-results\env-inventory-*.txt`, работает без модели). Факты о железе — только с ПК: **NOT RUN**.
- **Песочница (MEASURED):** без GPU/CUDA/nvcc; x86-64 без AVX-512; Python 3.12.12, CMake 4.4.4, Ninja 1.13.1, git 2.53.0; 20 ГБ диск (модель не влезает — подтверждено).
- **Рантайм (CONFIRMED):** ветка `qwen4-5070`, репо `joanmark7-spec/basalt_5070` (fork), upstream `jesdga95/basalt` не тронут; предыдущие коммиты `a9beb78`, `cfb00ff`, `042b882`, `7ec0155`.

## 2. Baseline
- **Протокол:** `docs/fork-5070/GPU_BENCHMARKS.md` §0–2 (правила консистентности, 11-шаговый порядок, baseline-матрица от опорной команды вендора `--kv int8 --ple-io ram`, ворота KLD/top-1/PPL из `SWIFT_MODEL_AUDIT.md` §2, behavioral-набор 10 задач).
- **Инструменты:** `scripts/bench-5070.bat` (`PACK=` override), `check-5070.bat` (preflight), `verify-cpu.sh` (CPU-верификация), `verify-model.ps1` (SHA-256 = `e8b3afdd…307052`, имя, ~32.02 GiB — статус USER VERIFICATION PENDING).
- **Статус:** NOT RUN / BLOCKED (нет модели/ПК).

## 3. PLE IQ4_NL Direct vs RAM (A/B)
- **Режимы:** оба SUPPORTED текущей сборкой (CONFIRMED: `--ple-io` enum direct/ram, default direct, `src/models/qwen4exp/cli/options.cpp:78`).
- **Скелет:** `scripts/ple-ab.ps1` — строго последовательные прогоны, ОДИНАКОВЫЕ параметры в обеих ветвях (`--kv int8`, контекст, драфтер, промпты), cold/warm раздельно, сырьё: raw-лог + CSV сэмплера (VRAM/GPU%, RAM WS/commit, pages input/sec, disk read), best-effort парсинг TTFT/prefill/decode, guard BLOCKED без модели. **Источник PLE не трогается — только runtime-флаги.**
- **Результаты:** **BLOCKED** — фиктивные цифры запрещены; протокол §0 обязателен.

## 4. Expert usage profiling
- **Механизмы CONFIRMED (source):** SwapRanker (`tier_rank.hpp`: usage-спан, пороги 1.5/once_bar/promote 10.0, `--adapt-decay/-every/-swaps`), R4-кэш (`expert_cache.cpp`), отчёт `cli/report.cpp` (hits, overlap, blobs, CPU pool, adaptive tier, tiers GiB/exchanges, PCIe distinct-experts share, rings, sfx), профиль `.prof` (формат: header 5×u32 LE = version/40/256/slots/n_ranked + пары u16; **проверен парсером на реальном `data/profiles/qwen4exp-40x256.prof` — 10240 пар**), `--expert-profile-save/-every` (атомарный tmp+rename, `serve/tier_profile.cpp`), load-as-prior (`load/model.cpp:96-106`), routing dump (`i32 layer, i32 k, k×i32 ids, k×f32 weights`, `engine_local.cpp:21-54`), `--stats/--trace-dir`.
- **Сбор:** `scripts/collect-expert-trace.ps1` — 3 фиксированных workload'а (coding/debugging/system), `--max-running 1`, только подтверждённые флаги; порт — через `-ServeArgs` после `serve --help` (флаги не выдумываются).
- **Анализ:** `tools/analyze_expert_profile.py` (`prof|routing|report|compare`): частоты, per-layer топ, mean reuse distance, покрытие R4/PCIe, top-k overlap; self-test + реальный профиль PASS (MEASURED).
- **Статус traces:** BLOCKED (модель); анализ — NOT RUN.

## 5. Предлагаемый профиль экспертного кэша
- **Механизм — только существующий:** routing.bin → frequency-ранжинг → новый файл `experimental.prof` (штатный `data/profiles/` не трогается) → запуск с `--expert-profile <file>` против baseline на идентичных workload'ах; откат = снять флаг. Веса/роутер/распределение не меняются.
- **Статус:** процедура READY; результаты NOT RUN; отдельный A/B после сбора traces.

## 6. Измеренные bottlenecks
- **Измеренных в целевой конфигурации НЕТ** (BLOCKED/NOT RUN). Ранжирование гипотез: **P0** — «12 ГБ → большинство экспертов в RAM, латентность PLE/обмена тирами» (вендор: 16 ГБ-карты держат остальных в RAM); **P1** — host-side PLE/decode-термины (профили `--stats` покажут); **P2** — nvcc/SM120-параметры (ncu на ПК). Всё — HYPOTHESIS до замеров Stage 2/3.

## 7. Предлагаемые изменения Basalt
- **Для Stage 1–3 — НЕ ТРЕБУЕТСЯ ни одного изменения исходников/пресета** (CONFIRMED: весь сбор статистики закрыт существующими флагами).
- Условные пропозиции (НЕ применять до единого отчёта + отдельного разрешения): (а) версионирование record-формата routing dump (timestamp'ы) — `engine_local.cpp`, если офлайн-дистанций окажется мало; (б) тюнинг `--adapt-decay/-every/-swaps` — только runtime-флаги, после A/B; (в) CUDA/ядря — только после ncu-данных и явного approve (§16 роадмапа).

## 8. Ожидаемое влияние и риски
- **P0 (RAM-resident + профиль):** влияние — High (вендор подтверждает вытеснение на ≤16 ГБ); риски — TTFT/стабильность длинного контекста при агрессивной экономии RAM; все числа — HYPOTHESIS до замеров.
- **CUDA/SM120 (P1–P2):** влияние Unknown до ncu; риск высокий (tcgen05-обход уже в дереве — `expert_tile.cuh:67`).
- **Правила:** KEEP/REVERT по данным, каждый шаг в `OPTIMIZATION_LOG.md`; регрессии — явно, не в средних.

## 9. Точные файлы и патчи
- **Изменить существующие файлы: НЕТ** (на этом этапе).
- **Создано (коммит `7ec0155`):** `scripts/{env-inventory.bat, verify-model.ps1, ple-ab.ps1, collect-expert-trace.ps1}`, `tools/analyze_expert_profile.py`, `docs/fork-5070/{GPU_BENCHMARKS.md, EXPERT_PROFILING.md, UNIFIED_REPORT.md}`; правка `SM120_OPTIMIZATION_ROADMAP.md` §7 (статус согласования).
- **Условные мишени патчей (только после approve):** `src/models/qwen4exp/load/engine_local.cpp` (routing record v2), при необходимости — патч-пропозиция с ожидаемым эффектом и рисками; `presets/qwen4-5070.json` и CUDA-ядра — отдельное разрешение.

---
**STOP.** Дальнейшие изменения рантайм-исходников, CUDA-ядер или постоянных настроек — только после явного разрешения по этому отчёту. Следующий шаг заказчика: `scripts\env-inventory.bat` → `scripts\verify-model.ps1` (верификация) → сборка `cmake --workflow --preset qwen4-5070` → `ple-ab.ps1` → `collect-expert-trace.ps1`.
