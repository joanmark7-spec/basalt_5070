# GPU Benchmarks — протокол и отчётность (Stage 1.5/1.7 + Phase 3)

**Статус: все измерения NOT RUN / BLOCKED** (модель в среде аудита отсутствует; статус файла — **USER VERIFICATION PENDING** до `scripts\verify-model.ps1` на ПК). Документ фиксирует протокол; результаты добавляются только по факту прогонов на целевом ПК. Целевая модель: **`Swift-Qwen4-35B-A3B-NVFP4.basalt`** — единственная, подмена запрещена.

## 0. Правила консистентности (обязательны для всех прогонов)

- Одинаковые: файл модели и хэш, коммит рантайма (`git log -1` в лог), конфигурация, промпты, длины вывода, сэмплинг (`temperature 0` для behavioral-набора), контекст, `--spec`/drafter, состояние кэшей, последовательность GPU-джоб (никакой параллельности).
- ≥5 warm-прогонов, ≥3 cold; **медиана + разброс**, не лучший результат; сырые логи и точные команды — в `bench-results/`.
- Cold = первые прогоны свежего процесса (ОС-кэш НЕ чистить деструктивно); warm = последующие. Не сравнивать разные кэш-состояния.
- Статусы: PASS / FAIL / NOT RUN / BLOCKED / UNVERIFIED; MEASURED — только по сохранённым логам; HYPOTHESIS — всё без замера.
- Ворота корректности перед любой оптимизацией: `basalt-bench --quality` в диапазонах `SWIFT_MODEL_AUDIT.md` §2 (KLD 0.06564 ± 0.00346, top-1 93.71 ± 0.26%, PPL 1.0457 ± 0.0025; условия — те же фиксированные, что у вендора) + отсутствие NaN/регрессий длинного контекста + tool-call behavioral-набор.

## 1. Порядок выполнения (строго последовательно)

| # | Шаг | Инструмент | Статус |
|---|---|---|---|
| 1 | Environment inventory | `scripts\env-inventory.bat` → `bench-results\env-inventory-*.txt` | NOT RUN (ПК) |
| 2 | Верификация модели (имя/размер/SHA-256) | `scripts\verify-model.ps1` (пользователь; скрипт переписан и покрыт тестами — 19/19, SHA-сравнение только по `-ExpectedSha`, в этой задаче не требуется) | **USER VERIFICATION PENDING** |
| 3 | Сборка | `cmake --workflow --preset qwen4-5070` | NOT RUN (ПК) |
| 4 | Preflight железа | `scripts\check-5070.bat` | NOT RUN (ПК) |
| 5 | CPU-верификация (если трогали CPU-части) | `scripts\verify-cpu.sh` (или cmake tools/cpu-verify на Windows) | PASS в песочнице (13/13, 12/12) |
| 6 | Baseline-матрица (opорная точка вендора + варианты) | `scripts\bench-5070.bat` (идентичность модели — из `presets\qwen4-5070.json`; `PACK=` — только если файл лежит не в `models\`) | NOT RUN |
| 7 | **PLE A/B (Stage 2)** | `scripts\ple-ab.ps1 -Model ...` | NOT RUN (скрипт переписан + тесты 35/35 mock) |
| 8 | Контексты 4K/16K/32K/64K/96K/128K | та же матрица с разным `--max-context`; только реально сгенерированные | NOT RUN |
| 9 | Expert traces (Stage 3) | `scripts\collect-expert-trace.ps1 -Model ...` | NOT RUN (скрипт переписан + mock-тесты 37/37) |
| 10 | Качество | `bin\basalt-bench --quality ...` → диапазон §0 | NOT RUN |
| 11 | Behavioral набор (10 задач §8.5 спецификации) | фиксированные промпты через Claude Code/HTTP; оценка: корректность, tool selection/args, completion | NOT RUN |

## 2. Матрица baseline (opора = команда вендора)

Опорная точка (HF): `bin\basalt-bench --model models\Swift-Qwen4-35B-A3B-NVFP4.basalt --kv int8 --ple-io ram`
(и ветвь `--ple-io direct` — см. Stage 2). Варианты драфтера (Stage 5 P3): `--spec 0` / MTP / DFlash2 — после проверки фактическими флагами `--help`.

Метрики на каждый прогон: TTFT, prefill tok/s, decode tok/s, inter-token latency, accept rate / mean accepted, VRAM peak, RAM peak/commit, hard page faults, SSD read, загрузка модели, PLE read_us (встроенные статистики), `R4 expert-cache hits`, exit-код. Источник: raw-лог + `results.csv` из `ple-ab.ps1` + `--stats`-блок (парсер: `tools/analyze_expert_profile.py report`).

## 3. Раскладка результатов (создаётся на ПК)

```
bench-results/
  env-inventory-*.txt            # шаг 1
  ple-ab/<stamp>-ple-ab/
    runs.csv, summary.md, metric-probe.txt          # шаг 7 (Stage 2): метрики + словарь единиц
    <tag>/{command,stdout,stderr,samples}.txt       # по каждому прогону (4 файла)
  expert-trace/<stamp>/          # шаг 9
    manifest.jsonl, summary.md, serve.command.txt, server.pid.txt
    swift-expert.prof, routing.bin, serve.log, http-*.json
  baseline/*.raw.log             # шаг 6, 8, 10
  GPU_BENCHMARKS-RESULTS.md      # сводная таблица (заполняется по факту)
```

## 3а. Ремонт инструментов (2026-12-21 статус: выполнено статически/mock-тестами)

Все перечисленные скрипты переписаны в рамках tooling-ремонта; проверено **в песочнице без GPU**:

- `bench-5070.{bat,sh}` + `presets/qwen4-5070.json` — STQ убран, идентичность = только Swift из пресета; `PACK` — явный override; тесты: `test-bench-sh.sh` **21/21 PASS**, shellcheck чист; `.bat`-аналог `test-bench-bat.bat` **NOT RUN (нет cmd.exe в песочнице)** — выполнить на ПК.
- `ple-ab.ps1` — валидные счётчики Windows, метрики с единицами, сбалансированные пары, уникальные каталоги; тесты **35/35 PASS** (mock-движок).
- `collect-expert-trace.ps1` — единый BaseUrl/порт, честная обработка HTTP-ошибок, 10 фиксированных workload'ов, graceful-shutdown политика; тесты **37/37 PASS** (mock-HTTP-сервер, включая 400/500/bad-JSON/timeout/early-exit/занятый порт).
- `verify-model.ps1` — EXISTS/размер/SHA без выдуманных PASS; `env-inventory.bat`, `check-5070.bat` — явные FOUND/NOT FOUND; `test-ps1-syntax.ps1` **19/19 PASS** (AST-парс всех .ps1 + smoke verify-model).
- `tools/analyze_expert_profile.py` — валидация .prof по нативному ридеру, строгий парсер routing.bin, compare с effective-K; **30/30 unittest PASS** + нативный round-trip **7/7 PASS** (g++-харнесс из верbatim-извлечения `expert_cache.cpp`: байтовый паритет писателя, приём Python-профилей нативным ридером, отказ от битых файлов).

**Всё ещё требуется ПК:** запуск `.bat` в cmd.exe, реальные прогоны B1–B7/PLE A/B/trace-сбора, сборка CUDA, `--quality`-ворота. Фиктивные результаты запрещены.

## 4. Отчёт

Сводные таблицы — в этот файл (раздел «Результаты», добавить после прогонов): медиана/spread по каждому режиму, cold/warm раздельно, PLE A/B — по колонкам из спецификации Stage 2 (TTFT cold/warm, prefill, decode, RAM WS/Commit, VRAM, SSD read, PLE latency, hard faults, стабильность). **До прогона всех строк — NOT RUN. Фиктивные результаты запрещены.**
