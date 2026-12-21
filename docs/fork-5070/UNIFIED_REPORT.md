# Единый отчёт — Swift-Qwen4-35B-A3B-NVFP4 на RTX 5070 (qwen4-5070)

**Дата:** 2026-12-21 · **Коммиты:** `d17d184` → `210eecf` → `7be86ac` → `55dbb32` (ремонты см. §9б/§9в/§9г; цепочка запушена в `fork`, `upstream` не трогался) · **Статус программы:** Stage 1–3 подготовка ВЫПОЛНЕНА; tooling-ремонт ВЫПОЛНЕН (статические/mock-тесты, см. §9а); измерения BLOCKED (модель — **USER VERIFICATION PENDING**); **STOP перед любыми изменениями рантайм-исходников/CUDA/постоянных настроек сохраняется.**
Категории: CONFIRMED (источник) / MEASURED (по логам песочницы) / HYPOTHESIS / BLOCKED / NOT RUN.

---

## 1. Инвентарь окружения
- **Готово:** `scripts/env-inventory.bat` (ЦП/ОЗУ/GPU+драйвер/CUDA/MSVC/CMake/Ninja/profilers/диск/git/наличие модели → `bench-results\env-inventory-*.txt`, работает без модели). Факты о железе — только с ПК: **NOT RUN**.
- **Песочница (MEASURED):** без GPU/CUDA/nvcc; x86-64 без AVX-512; Python 3.12.12, CMake 4.4.4, Ninja 1.13.1, git 2.53.0; 20 ГБ диск (модель не влезает — подтверждено).
- **Рантайм (CONFIRMED):** ветка `qwen4-5070`, репо `joanmark7-spec/basalt_5070` (fork), upstream `jesdga95/basalt` не тронут; предыдущие коммиты `a9beb78`, `cfb00ff`, `042b882`, `7ec0155`.

## 2. Baseline
- **Протокол:** `docs/fork-5070/GPU_BENCHMARKS.md` §0–2 (правила консистентности, 11-шаговый порядок, baseline-матрица от опорной команды вендора `--kv int8 --ple-io ram`, ворота KLD/top-1/PPL из `SWIFT_MODEL_AUDIT.md` §2, behavioral-набор 10 задач).
- **Инструменты:** `scripts/bench-5070.{bat,sh}` (идентичность — из `presets/qwen4-5070.json` (Swift-only), `PACK=` — override только пути, параметры всегда из пресета), `check-5070.bat` (preflight, явные FOUND/NOT FOUND), `verify-cpu.sh` (CPU-верификация), `verify-model.ps1` (EXISTS/размер/SHA; SHA-сравнение — по `-ExpectedSha`, в этой задаче не требуется; статус USER VERIFICATION PENDING).
- **Статус:** NOT RUN / BLOCKED (нет модели/ПК).

## 3. PLE IQ4_NL Direct vs RAM (A/B)
- **Режимы:** оба SUPPORTED текущей сборкой (CONFIRMED: `--ple-io` enum direct/ram, default direct, `src/models/qwen4exp/cli/options.cpp:78`).
- **Скелет:** `scripts/ple-ab.ps1` (переписан + review-фиксы, тесты **64/64 PASS**) — сбалансированные пары direct↔RAM на КАЖДЫЙ контекст, параметры из Swift-пресета (`--kv int8 --drafter dflash2 --spec 8`, неявных дефолтов нет), контексты по умолчанию 8192/32768/65536 (≤ max-context пресета), свежий процесс на прогон, метрики с единицами и словарём источников (`runs.csv` + `summary.md` + `metric-probe.txt`; недоступные счётчики — `UNAVAILABLE`, не 0), ошибка сэмплера = `MEASUREMENT_INCOMPLETE` (никогда `OK`) и exit 1, CSV — InvariantCulture при любой локали, guard BLOCKED без модели, никакой чистки кэшей. **Источник PLE не трогается — только runtime-флаги.**
- **Результаты:** **BLOCKED** — фиктивные цифры запрещены; протокол §0 обязателен.

## 4. Expert usage profiling
- **Механизмы CONFIRMED (source):** SwapRanker (`tier_rank.hpp`: usage-спан, пороги 1.5/once_bar/promote 10.0, `--adapt-decay/-every/-swaps`), R4-кэш (`expert_cache.cpp`), отчёт `cli/report.cpp` (hits, overlap, blobs, CPU pool, adaptive tier, tiers GiB/exchanges, PCIe distinct-experts share, rings, sfx), профиль `.prof` (формат: header 5×u32 LE = version/40/256/slots/n_ranked + пары u16; **проверен парсером на реальном `data/profiles/qwen4exp-40x256.prof` — 10240 пар**), `--expert-profile-save/-every` (атомарный tmp+rename, `serve/tier_profile.cpp`), load-as-prior (`load/model.cpp:96-106`), routing dump (`i32 layer, i32 k, k×i32 ids, k×f32 weights`, `engine_local.cpp:21-54`), `--stats/--trace-dir`.
- **Сбор:** `scripts/collect-expert-trace.ps1` (переписан + review-фиксы, mock-тесты **64/64 PASS**) — 10 workload'ов `w01…w10`; ВСЕ параметры Swift-пресета передаются serve явно (`--gpu/--kv/--max-context/--drafter/--spec/--ple-io/--vision/--max-running/--port`); `.prof` обязан обновиться не раньше начала последнего workload (ping-триггеры, иначе exit 1); w08 требует реальный `tool_call` (имя + валидный JSON; текст = FAIL); только подтверждённые флаги (`data/flags.toml`); единый `-Port`/BaseUrl; exit 0/1/2/3; PID записывается, чужие процессы не трогаются.
- **Анализ:** `tools/analyze_expert_profile.py` (переписан): валидация .prof по нативному ридеру (version/nl/ne/`n_ranked≤slots`/длины/дубли/хвостовая таблица), строгий парсер routing.bin (диапазоны layer/k/id, конечность весов, обрезки с индексом записи), compare с effective-`n=min(k,lenA,lenB)`; тесты **30/30 PASS** + нативный round-trip **7/7 PASS** (байтовый паритет с C++-писателем из verbatim-извлечения `expert_cache.cpp`; генер, шипped-файлы принимаются нативным ридером).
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

## 9г. PLE A/B: парсер реального вывода bench (2026-12-21, коммит `55dbb32`)

Последний блокирующий дефект PLE A/B закрыт: `Parse-BenchText()` парсит строки, которые `basalt-bench` печатает на самом деле (`src/program/bench_sessions.cpp:287/:315`), а не выдуманные паттерны — прежние regex (`ttft…`, `decode… tok`) в реальном выводе не встречаются, поэтому метрики всегда оказывались `NOT_PARSED`:
1. **decode:** `run N <name> X tok/s, Y tokens` → `decode_tps` = среднее tok/s ВСЕХ decode-ранов; `gen_tokens` = СУММА их токенов.
2. **prefill:** `run N ppD D tokens, E t/s engine, W t/s wall` → `prefill_engine_tps` и `prefill_wall_tps` РАЗДЕЛЬНО (заменяют одну `prefill_tps`; `runs.csv` — теперь 25 полей).
3. **ttft_ms:** `UNAVAILABLE`, пока в stdout нет строгой строки `ttft N ms` — в текстовом выводе bench TTFT-строки нет (`first_token_s` существует только в `-o json`); число рядом с буквами «ttft» в другом тексте никогда не извлекается, значение не выдумывается.
4. **Неподдерживаемый формат:** строка, начинающаяся с `run`, не соответствующая ни одному формату, либо stdout вовсе без `run`-строк → все метрики `PARSE_FAILED`, статус прогона `PARSE_FAILED` (никогда `OK`), эксперимент exit 1.
5. **Отсутствующая метрика:** `NOT_PARSED` — не 0 и не угаданное число. Все числа — InvariantCulture (точка), в т.ч. под ru-RU.

**Тесты:** fixture-файлы реального формата из источников Basalt (`scripts/tests/fixtures/`, 7 файлов; длины `kDecode` 1200/8192/1200 — `bench_common.hpp:114-117`, `pp16384`) вместо искусственных строк; новые кейсы: корректный decode (case10), корректный prefill с раздельными engine/wall (case11), несколько прогонов reps=2 (case12), отсутствующие метрики и не-выдумываемый TTFT (case10/11/13), изменённый формат (case14), некорректные значения (case15). Итог: **`test-ple-ab` 106/106** (было 67).

**Полный батч:** `test-bench-sh` 43/43, `test-ple-ab` **106/106**, `test-trace` 81/81, `test-ps1-syntax` 19/19, анализатор 31/31, нативный 7/7, shellcheck чист, `bash -n`/`py_compile` OK.

**NOT RUN:** `test-bench-bat.bat` (нет cmd.exe), Windows PowerShell 5.1 (тесты под pwsh 7.4.6), нативные C++-тесты (нет nvcc), все GPU-прогоны — USER HARDWARE TEST REQUIRED. Пресет Swift и параметры производительности не менялись; `src/`, `cmake/`, CUDA, inference runtime не тронуты.

## 9в. Второй review-ремонт (2026-12-21, 6 замечаний code review)

Шесть замечаний закрыты, на каждое — регрессионный тест:
1. **PACK не отключает пресет:** `bench-5070.{sh,bat}` читают пресет ВСЕГДА; `PACK=` подменяет только путь к модели, а `--gpu 0 --kv int8 --max-context 131072 --drafter dflash2 --spec 8 --ple-io direct --max-running 1` передаются явно; run-флаги матрицы их переопределяют по имени (`merge_args`→`set_arg`, `src/program/engine_session.cpp:437`). Тесты: `test-bench-sh` case6 (пары флаг→значение в argv стаба) и case7 (без пресета — ранний exit даже с PACK).
2. **Убран фиктивный `--max-new`:** `bench_options.cpp` его не парсит, на decode-запросы он не влияет — длину задаёт таблица `kDecode` (`src/program/bench_common.hpp:114`: conv 1200, struct 8192, prose 1200, grammar 2048). `ple-ab.ps1` флаг больше не передаёт; ФАКТИЧЕСКОЕ число сгенерированных токенов пишет в новую колонку `gen_tokens` (сумма строк `run N <test> X tok/s, Y tokens`, `src/program/bench_sessions.cpp:287`; строк нет — `NOT_PARSED`, не 0). Тесты: `test-ple-ab` case3 (480), case7 (NOT_PARSED), 24 поля runs.csv.
3. **w08: обязательный аргумент `path`:** `function.arguments` — непустая JSON-строка; объект с `path` — непустая строка, точно `C:/Windows/win.ini` (поле `expectPath` workload'а). `{}`, пустая строка, число, неверное значение, не-JSON = FAIL. Тесты: `test-trace` case15 (empty), case16 (number), case17 (no member) + case10–12.
4. **Единственный источник порта:** `-ServeArgs` с `--port`/`--port=N` → setup-ошибка exit 2 ДО запуска сервера; всегда передаётся `--port $Port` (data/flags.toml, scope=server). Тест: `test-trace` case14.
5. **Анализатор routing:** граница слоя — геометрия модели `0 <= layer < nl` (`--nl`), а не фиксированный `ENGINE_LAYER_MAX=48` (константа удалена): слой 40..47 при nl=40 = ошибка, при nl=48 = валидно. Тест: `test_layer_bound_is_model_geometry_not_engine_max`.
6. **Манифест через сериализатор:** каждая строка `manifest.jsonl` — `[ordered]@{…} | ConvertTo-Json -Compress`; ручная склейка JSON удалена, кавычки/бэкслеши в `reason`/`tool_name` сохраняются дословно. Тесты: `test-trace` case1 (raw-поле `tool_name`) и case12 (кавычки round-trip + валидность каждой строки).

**Полный батч после ремонта:** `test-bench-sh` **43/43**, `test-ple-ab` **67/67**, `test-trace` **81/81**, `test-ps1-syntax` **19/19**, анализатор **31/31**, нативный `test_native_profile` **7/7**, shellcheck чист, `bash -n`/`py_compile` OK, пресет валиден.

**NOT RUN:** `test-bench-bat.bat` (нет cmd.exe; ассертами fix1 дополнен — выполнить на ПК), Windows PowerShell 5.1 (тесты под pwsh 7.4.6), нативные C++-тесты (нет nvcc), все GPU-прогоны — USER HARDWARE TEST REQUIRED.

## 9б. Review-ремонт коммита `d17d184` (2026-12-21, коммит `Fix PLE sampling and Swift expert trace validation`)

Восемь замечаний code review закрыты, на каждое — регрессионный mock-тест:
1. сэмплер: CSV-заголовок передаётся в job явно; ошибки job и валидность CSV проверяются;
2. trace: все параметры Swift-пресета на командной строке serve (явно, без дефолтов);
3. `.prof` перезаписан после последнего workload (stale-файл = exit 1);
4. w08: реальный `tool_call` + имя `get_file_info` + валидный JSON (текст/wrong name/bad args = FAIL);
5. bench: `--pool-affinity p-cores` (валидно по `data/flags.toml:384`), метка B4 `spec-off`;
6. ple-ab: параметры из пресета (dflash2/int8/spec 8) + контексты 8192/32768/65536;
7. ошибка сэмплера = `MEASUREMENT_INCOMPLETE`, никогда `OK`, exit 1;
8. CSV: InvariantCulture-числа и экранирование полей (тест под ru-RU).

**NOT RUN:** `test-bench-bat.bat`/`env-inventory`/`check-5070` рантайм (нет cmd.exe), Windows PowerShell 5.1 (тесты под pwsh 7.4.6), нативные C++-тесты (нужен nvcc), все GPU-прогоны — USER HARDWARE TEST REQUIRED.

## 9а. Tooling-ремонт (2026-12-21, локальный коммит, без push)

- **Исправлено:** STQ-следы в `bench-5070.{bat,sh}`/пресете (идентичность = только Swift из пресета); `%*` label-leak в BAT; валидные Windows-счётчики и единицы в `ple-ab.ps1`; единый BaseUrl + честный HTTP + 10 workload'ов + политика завершения в `collect-expert-trace.ps1`; валидация форматов в анализаторе; `verify-model`/`env-inventory`/`check-5070` — явные коды и статусы; пресет — валидный v2-конфиг, путь `../models/…`.
- **Тесты (без GPU), после review-ремонта:** `test-bench-sh.sh` **27/27**, `test-ple-ab.ps1` **64/64**, `test-trace.ps1` **64/64**, `test-ps1-syntax.ps1` **19/19**, анализатор unittest **30/30**, нативный round-trip **7/7**, shellcheck чист, `bash -n` чист, пресет проходит `serve/config.py` — **все PASS**.
- **NOT RUN (нет cmd.exe/GPU в песочнице):** `test-bench-bat.bat` (выполнить на ПК), все реальные прогоны, сборка CUDA, native C++ тесты `expert_profile_save_test` (нужен nvcc).
- **Запрещённое не тронуто:** `src/`, `cmake/`, ядра, загрузка, кэш, SwapRanker, PLE reader, dispatch, веса.

## 9. Точные файлы и патчи
- **Изменить существующие файлы: НЕТ** (на этом этапе).
- **Создано (коммит `7ec0155`):** `scripts/{env-inventory.bat, verify-model.ps1, ple-ab.ps1, collect-expert-trace.ps1}`, `tools/analyze_expert_profile.py`, `docs/fork-5070/{GPU_BENCHMARKS.md, EXPERT_PROFILING.md, UNIFIED_REPORT.md}`; правка `SM120_OPTIMIZATION_ROADMAP.md` §7 (статус согласования).
- **Условные мишени патчей (только после approve):** `src/models/qwen4exp/load/engine_local.cpp` (routing record v2), при необходимости — патч-пропозиция с ожидаемым эффектом и рисками; `presets/qwen4-5070.json` и CUDA-ядра — отдельное разрешение.

---
**STOP.** Дальнейшие изменения рантайм-исходников, CUDA-ядер или постоянных настроек — только после явного разрешения по этому отчёту. Следующий шаг заказчика (на ПК): `scripts\tests\test-bench-bat.bat` (cmd.exe) → `scripts\env-inventory.bat` → `scripts\verify-model.ps1` → `scripts\check-5070.bat` → сборка `cmake --workflow --preset qwen4-5070` → `scripts\bench-5070.bat` → `ple-ab.ps1` → `collect-expert-trace.ps1`.
