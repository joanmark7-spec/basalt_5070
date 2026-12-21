# Expert-usage profiling — mechanisms, collection, analysis (Stage 3)

**Статус: mechanisms = CONFIRMED (source), collection scripts = READY, traces = NOT RUN / BLOCKED (модель — USER VERIFICATION PENDING).** Изменения исходников Basalt **не требуются** для сбора статистики — используются только существующие runtime-флаги. Любая пропозиция патча ниже — только proposal до единого отчёта и явного разрешения.

## 1. Существующие механизмы (CONFIRMED, source paths)

**SwapRanker / adaptive tiering** — `src/models/qwen4exp/serve/tier_rank.hpp`:
- Вход: `span<const float> usage` — per-(layer,expert) счётчики использования (decay/cap — см. `--adapt-decay`, `--adapt-every` в `flags.cpp`).
- Правила: кандидат заменяет жертву при `usage_c ≥ usage_v + 1.5` (обычный swap), порог `once_bar` для «одноразовых» экспертов, `kPromoteMargin = 10.0f` для peer→main tier; лимит свапов на раунд (`--adapt-swaps`, `--peer-adapt-swaps`).
- Тиры: GPU tier ↔ RAM ↔ (blob-источник): статистика в `report.cpp` — «adaptive tier: N experts into the VRAM tier every M rounds», «expert tiers: X GiB in RAM / exchanged with the VRAM tier / Y blob reads».

**Expert cache (R4)** — `src/core/expert_cache.cpp`: `expert_hit_run`-хук (`token_path.cpp:112`), счётчики hits/lookups → строка `R4 expert-cache hits` в отчёте; `pcie experts` = доля экспертов, прочитанных с SSD по топологии PCIe (≥16384 байт).

**Профиль приоритетов (.prof)** — формат CONFIRMED (`src/core/expert_cache.cpp:18-167`, тест `tests/core/expert_profile_save_test.cpp`):
- header: `u32 version, u32 n_layers, u32 n_expert, u32 slots, u32 n_ranked` (LE);
- body: `n_ranked × (u16 layer, u16 expert)`, ранг 0 = высший приоритет;
- **писатель** ставит `slots = n_ranked = ranked.size()` и дописывает хвостовую таблицу `n_layers*n_expert × i32` (`table[layer*ne+expert] = rank`, иначе `-1`);
- **читатель** принимает файл при `version` (читает и игнорирует), `n_ranked ≤ slots`, `n_ranked ≤ nl*ne`, пары в диапазоне без дублей; хвостовые байты без полной таблицы — предупреждение, обрезанные пары/битая таблица — отказ. Shipped-файлы `data/profiles/*.prof` — пары без таблицы (валидны).
- Запись: `--expert-profile-save <file>` (+ `--expert-profile-save-every <N>`) — периодически, атомарно (tmp+rename) в `serve/tier_profile.cpp:9-24` → `core::write_expert_profile`.
- Чтение: при старте serve та же `--expert-profile-save`-файл перегружается как prior (`load/model.cpp:96-106`); явный вход — generic-флаг `--expert-profile <file>` (`o.expert_profile`).
- Комбинация prior+heat: `rank_learned_profile` (`expert_cache.cpp:105+`) — stable_sort по heat с учётом prior-ранга и resident-маски.

**Routing dump** — `--dump-routing <file>` (`flags.cpp:32`, writer `load/token_path.cpp:95-110`, binary «wb»):
- record: `i32 layer, i32 k, k×i32 expert_id, k×f32 weight` (`load/engine_local.cpp:21-54`); serve-путь пишет нулевые веса (читать как unit), generate-путь — истинные веса; требует работающего expert pool (запрещён с `--no-pool`); слои 0..47.

**Диагностика**: `--stats` (полный блок `cli/report.cpp`: per-token ms, PLE/embed/layers/head/readback/sample, CPU pool, blobs, adaptive tier, tiers, PCIe, rings, sfx), `--wait-stats`, `--decode-stage-timing`, `--trace-dir <dir>` (`serve/runtime.cpp:617`, default `basalt-traces`).

## 2. План сбора (скрипт: `scripts\collect-expert-trace.ps1`)

1. Прогоны последовательные, `--max-running 1`, один сервер; **10 фиксированных workload'ов** `w01-cpp-inspect … w10-perf-analysis` (C++/CUDA/Python/навигация по репо/сборка/PowerShell/refactor/tool-calling/многошаговый/perf — ограничены, read-only, одинаковы в каждой сессии; w08 отправляет tools JSON).
2. Флаги на сервер (из `data/flags.toml`): `--expert-profile-save <prof>` + `--expert-profile-save-every N` — **N в МИНУТАХ**, снапшоты делаются на QUIT и *между запросами*; скрипт шлёт ping-запросы, пока `.prof` **не перезаписан НЕ РАНЬШЕ начала последнего workload** (файл из середины прогона отражает неполное состояние → exit 1), **никогда не убивает** сервер ради flush; `--dump-routing routing.bin`, `--stats`, `--port`. **ВСЕ параметры Swift-пресета передаются явно**: `--gpu`, `--kv`, `--max-context`, `--drafter`, `--spec`, `--ple-io`, `--vision`, `--max-running`, `--port` (server.port) — неявных дефолтов нет; эффективная команда в `serve.command.txt`.
3. Порт/адрес: один параметр `-Port` (дефолт 8080 — `server.port`, flags.toml:500) → единый `BaseUrl` для TCP-предпроверки, readiness-петли и ВСЕХ HTTP-запросов (захардкоженных 8080 нет); занятый порт → exit 2 без касания чужого процесса. Доп. флаги — через `-ServeArgs` (параметр-массив, пробелы сохраняются); `-ServeArgs` с `--port`/`--port=N` = setup-ошибка exit 2 до старта сервера — `-Port` единственный источник порта (review fix #4).
4. Exit-коды: 0 = все 10 workload'ов завершены и оба артефакта (`.prof`, непустой `routing.bin`) получены; 1 = провал workload/артефакта (тела ответов сохраняются в `http-*.json`, причина — в `manifest.jsonl`); 2 = setup; 3 = readiness (сервер оставлен работать, PID + инструкция вручную).
5. **Tool calling (w08):** ответ обязан содержать НАСТОЯЩИЙ `tool_calls` с `function.name == get_file_info`; `function.arguments` — непустая JSON-строка, чей объект содержит `path` — непустую строку, точно `C:/Windows/win.ini` (поле `expectPath` workload'а). Обычный текст, неверное имя, не-JSON, `{}`, пустая строка, число или неверный путь = провал (причина и `tool_name` в `manifest.jsonl`; review fix #3). Текст никогда не засчитывается. Каждая строка `manifest.jsonl` строится сериализатором `ConvertTo-Json -Compress` (fix #6): кавычки в `reason`/`tool_name` сохраняются дословно.
6. Затем: `tools/analyze_expert_profile.py prof|routing|report` → таблицы частот, per-layer топ-эксперты, mean reuse distance, валидация record'ов (в т.ч. слои по геометрии модели `0 <= layer < nl`, review fix #5).
7. Рабочие нагрузки A/B для сравнения стратегий: один и тот же behavioral-набор (10 задач) + фиксированные промпты — идентичные параметры в обеих ветвях.

## 3. Экспериментальный профиль (только существующий механизм, с откатом)

1. `routing.bin` → `analyze_expert_profile.py routing --make-prof experimental.prof` (частотный ранжинг) — **создаётся новый файл**, штатный `data/profiles/` не трогается.
2. Сравнение: запуск с `--expert-profile <experimental.prof>` (или save-prior путь) против baseline (без профиля / с штатным) на идентичных workload'ах → те же метрики (R4 hits, PCIe blobs, decode tok/s, RAM/VRAM).
3. Откат: убрать флаг → исходное поведение (ничего в исходниках/пресете не меняется).
4. Веса/роутер/распределение экспертов **не меняются**; `presets/qwen4-5070.json` не трогается.

## 4. Разрывы статистики и условные пропозиции патчей (НЕ применять до единого отчёта + отдельного разрешения)

- **Reuse distance в реальном времени** — офлайн из `routing.bin` уже считается (анализатор §2); патч не нужен.
- **Если** потребуются timestamp'ы в dump или per-access hit/miss трасса — тогда отдельная пропозиция: расширить record формат `engine_local.cpp` (новый versioned header), ожидаемый эффект и риски — в едином отчёте (раздел 7–9). Применение только после STOP и явного «approve».
- Декей-параметры `--adapt-decay/--adapt-every` — тюнинг существующими флагами (разрешён: «tune, don't delete»), подбор = отдельный A/B после отчёта.

## 5. Статусная таблица

| Работа | Статус |
|---|---|
| Механизмы SwapRanker/cache/profile/dump | CONFIRMED (source, §1) |
| Формат .prof и routing record | CONFIRMED (source, §1) |
| Скрипты сбора + анализатор | READY — переписаны + review-фиксы, покрыты тестами: `collect-expert-trace.ps1` mock **64/64 PASS** (явные флаги пресета, обновление .prof после последнего workload, реальный tool_call), `ple-ab.ps1` **64/64 PASS**, анализатор unittest **30/30** + нативный round-trip **7/7 PASS** (границы прогонов на ПК — NOT RUN) |
| Сбор traces на coding/debugging/system | **BLOCKED — модель USER VERIFICATION PENDING** |
| Анализ частот/miss/reuse/PCIe | NOT RUN (ждёт traces) |
| Экспериментальный профиль + A/B | NOT RUN (ждёт traces; механизм = существующий) |
| Патчи исходников | НЕ ТРЕБУЮТСЯ для сбора; условия §4 |

*Отношение к ROADMAP: §3 Phase-5 «profile-aware placement» теперь обслуживается этим механизмом без правок рантайма; §16 отчёта получает разделы 4–5 из настоящего файла.*
