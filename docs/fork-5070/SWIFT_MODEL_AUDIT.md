# Swift Model Audit — `Swift-Qwen4-35B-A3B-NVFP4.basalt`

**Статус: BLOCKED (локальная верификация файла)** — в песочнице нет файла модели (диск 20 ГБ < 32.02 GiB пака, каталог `models/` отсутствует). Ожидаемые свойства зафиксированы из первоисточника; проверка на диске выполняется на целевом ПК (чек-лист ниже). Source-code инспекция совместимости — продолжена в `GPU_AUDIT.md`.

Дата: 21.12.2026. Источник ожидаемых свойств: https://huggingface.co/ukisai/Swift-Qwen4-35B-A3B-Basalt (страница получена 21.12.2026) + спецификация заказчика.

## 1. Ожидаемые свойства (по HF + спецификации)

| Свойство | Ожидание |
|---|---|
| Имя файла | `Swift-Qwen4-35B-A3B-NVFP4.basalt` |
| Размер | 34.4 GB = **32.02 GiB** |
| SHA-256 | `e8b3afdd3494e4b6230fe15e627bda6fdac972787de7110701f55f3fce307052` — **совпадает со спецификацией** |
| Минимальный Basalt | 0.7.0+ (форк: v0.10.0 `a4cfc94` ✓) |
| Эксперты | NVFP4, calibrated (GPTQ error feedback, weighted UE4M3 scales) |
| Dense-проекции | int8 rows |
| Output head | int8 |
| Hyper-Connections | FP8 |
| PLE (n-gram таблица) | **IQ4_NL** |
| Vision tower | BF16 |
| Спекулятивная декодирование | **MTP + DFlash 2** (RadixArk `Qwen4-35B-A3B-Dflash2`), бандлятся ВНУТРИ пака |
| Также в паке | tokenizer & chat protocol, draft vocabulary |
| Совместимость | «Fits all experts on a 32 GB card (16 GB cards keep remaining experts in RAM)» → на 12 GB большая часть экспертов живёт в RAM |

Ссылка на пак (HF, секция Basalt packs): пак собран из `ukisai/Swift-Qwen4-35B-A3B` (BF16) + `RadixArk/Qwen4-35B-A3B-Dflash2`.

## 2. Референсные числа качества (правила регрессий)

Измерены автором пака `bin/basalt-bench --quality` на RTX PRO 6000 Blackwell (`--kv int8 --spec 0 --ple-io ram --max-context 5120`, 410 диалогов против BF16 в vLLM):

| Метрика | Значение |
|---|---|
| KLD mean | **0.06564 ± 0.00346** |
| KLD median / p99 | 0.000526 / 1.067 |
| Top-1 agreement | **93.71 ± 0.26 %** |
| PPL ratio | 1.0457 ± 0.0025 |

Эти диапазоны — эталон для ворот корректности: наш `--quality` прогон на 5070 не должен выйти за них (допуск на шум ±). Эталон мерялся на другом железе и `--max-context 5120` — при сравнении фиксировать те же условия.

## 3. Чек-лист верификации на целевом ПК (Windows)

```powershell
# 1. Имя и размер (ожидается 34.4 GB / 32.02 GiB = 34 426 … байт; точное число фиксируем фактическое)
Get-Item "D:\LLM\basalt_5070_review\models\Swift-Qwen4-35B-A3B-NVFP4.basalt" | Select-Object Name, Length

# 2. SHA-256 (ожидается e8b3afdd3494e4b6230fe15e627bda6fdac972787de7110701f55f3fce307052)
Get-FileHash "D:\LLM\basalt_5070_review\models\Swift-Qwen4-35B-A3B-NVFP4.basalt" -Algorithm SHA256

# 3. Загрузка и полный отчёт рантайма (секции, layout, KV, PLE, драфтеры)
bin\basalt.exe serve models\Swift-Qwen4-35B-A3B-NVFP4.basalt --kv int8 --ple-io direct --max-context 8192
```

Дополнительно зафиксировать из лога старта: какие секции пака прочитаны (MTP, DFlash2, vision, PLE IQ4_NL, int8 dense), размер KV, число резидентных экспертов, режим PLE. Глубокая инспекция тензоров (имена/формы/блоки) — по фактическим средствам движка (`cli/report.cpp`, `--expert-profile-save`) и `tools/` репозитория; точная команда уточняется на ПК — **не выдумывать флаги без `--help`**.

## 4. Правила при расхождении

Если факт отличается от §1 (имя, размер, хэш, состав секций): **остановиться, задокументировать расхождение, не подменять чекпоинт**. Успешная загрузка не равна совместимости всех компонентов (§6 спецификации) — совместимость MTP/DFlash2 подтверждается отдельно (GPU_AUDIT §6, замеры при baseline).

## 5. Статусы

| Проверка | Статус |
|---|---|
| Ожидаемые свойства из первоисточника | PASS (HF-страница получена, SHA/размер/состав совпадают со спецификацией) |
| Наличие файла локально (песочница) | **BLOCKED** (нет файла; диск 20 ГБ) |
| SHA-256 фактического файла | **BLOCKED** (чек-лист §3 — ПК) |
| Состав секций / тензоры | **BLOCKED** (ПК) |
| Загрузка в движок | **BLOCKED** (ПК; требует CUDA-сборки) |
| Совместимость MTP/DFlash2 с паком | **UNVERIFIED** (source-предпосылки — GPU_AUDIT §6; подтверждение — baseline на ПК) |
