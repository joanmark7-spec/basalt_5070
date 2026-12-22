# Ночная миссия Basalt — отчёт

Дата проверки: 2026-12-21 (Europe/Riga). Отчёт фиксирует только выполненные проверки; данные владельца RTX 5070/i5-14600KF не подменены результатами песочницы.

## База и ветки

- Upstream: `jesdga95/basalt`, `main` = `ddeec9a1afbad838c5af2d14dbd84dae3260e474`.
- `night/upstream-port`: порт от указанной базы; коммит `9d357581b3b5f7444983aaea7948099bfa2c806b`.
- `night/cpu-nvfp4`: создана от `night/upstream-port`; code commit `225633a4db39a01e7909d8129bc1aed69acfa246` (без изменений ядра), отправлен в fork. Поверх него опубликован только коммит отчёта `6a7956c5d62e47dc88f158e22248bdec43967ab5`.
- Порядок истории опубликованных коммитов сохранён; force-push/rebase не применялись.

## 1. Порт ограничителя и пресет — выполнено

- `/v1/messages`: floor применяется только к явному `max_tokens`, если `type(n) == int` (bool исключён) и `0 < n < 2048`. Эффективный cap: `min(2048, available)` после проверки переполнения контекста.
- `/v1/responses`: аналогично только для `max_output_tokens`.
- Отсутствующее значение, `null`, 0, отрицательное, bool, другие типы и `n >= 2048` остаются в upstream-поведении. `/v1/chat/completions` не менялся.
- `presets/qwen4-5070.json` сохранён после проверки всех модельных ключей по текущему `serve/config.py`: неизвестных ключей нет; модельные engine-параметры размещены в `models[]`, `server.port` в `server`. Проверка контракта парсера: 23/23 случая.
- `BASALT_CPU_NO_AVX512` и связанные C++ файлы не переносились.
- Коммит: `9d357581b3b5f7444983aaea7948099bfa2c806b`.

## 2. Тесты и line checker — частично

- Python: 3.13.18 (требование >=3.12 соблюдено). Полный `python -m pytest -q serve/tests tools` запускался; `uv sync --group test` в этом окружении не запускался.
- На чистом upstream: 3 630 passed, 61 skipped, 4 failed. Все четыре падения — `tools/convert/test_parts.py`; Linux `O_DIRECT` возвращал `EINVAL` при чтении невыравненных/малых тестовых файлов.
- На изменённой ветке до последней тестовой добавки: 3 636 passed, 61 skipped, те же четыре `O_DIRECT`-падения. В полном прогоне после тестовых изменений: 3 634 passed, 61 skipped, 6 failed; четыре — те же `O_DIRECT`, два — сценарии Mistral 5. Отдельный повтор этих двух тестов прошёл (2 passed, 6 subtests); причина расхождения полного/адресного прогона не установлена, поэтому общий результат не объявляется зелёным.
- Адресная проверка актуальных floor-тестов: `python -m pytest -q serve/tests/test_thinking_budget.py serve/tests/test_max_tokens_contract.py` — 47 passed, 89 subtests; включает `/v1/messages` и `/v1/responses`, streaming и non-streaming, reasoning с малым output limit без явного thinking budget.
- Line checker выявил два существующих файла на 1005 строк (лимит 1000): `include/basalt/models/qwen4exp/decode/verify.hpp` и `src/program/grammar/schema.cpp`. Они вне области изменений и не редактировались.
- Итог: безусловно зелёным полный заданный набор тестов не является; на Windows проверка не проводилась.

## 3. Изменения upstream после v0.10.0, относящиеся к конфигурации владельца

Ниже — выборка до 10 изменений из диапазона от `v0.10.0` до базового HEAD; это обзор кода/истории, не замеры на целевой машине.

1. `5c1784764` — RAM top-up теперь оставляет запас для guard/load floor на Windows/WDDM. Важен для RAM-экспертов; новый пользовательский флаг/default не добавлен.
2. `bc6a235ee` — `--ram-reserve-mib` считается относительно физической RAM, а не cgroup ceiling; сохраняет cgroup cache floors. Действует при явном флаге, default не менялся.
3. `5e359465a` — DFlash 2 prompt taps размещаются в mapped host memory и commits разбиты на чанки; внутреннее изменение, пользовательский флаг/default не добавлен.
4. `126e16177` — резервируется полный DFlash 2 tap buffer для fallback при отказе host mapping; планировщик сообщает фактическое размещение. Новый флаг/default не добавлен.
5. `e32af24e3` — прямые PLE reads могут перекрываться асинхронно с layer 0; путь `--ple-io direct`, новых настроек/default нет.
6. `3949bac27` — одиночный активный слот может использовать широкие DFlash lookup graphs; при нескольких слотах сохраняется сегментированный предел. Флагов/default не меняет.
7. `7840d8ca6` — scheduler может пакетировать несколько полных verifier batches для длинных lookup proposals; ширина kernel и neural drafter не меняются. Новых флагов/default нет.
8. `5bb0acfe5` — при длинной prompt-части освобождаются занятые ячейки parked conversations и повторно планируется cache tail; внутреннее поведение admission/memory.
9. `8fc8ccbc4` — при adaptive swaps сохраняется private expert backing; исправление источника backing, флаги/default не меняет.
10. `8d2ed5883` — разнесены verifier limits, разрешено до 32 DFlash verification rows; влияет на внутреннюю ширину проверки, без нового флага.

**RTX 5070 community rows Qwen4-35B-A3B.** В репозитории найдено 11 строк с RTX 5070. Самая свежая: 2026-12-21, Windows, Ryzen 7 7700, Basalt 0.10.0, 250 W, KV int8: prefill 16k/64k — 10 765.7/12 325.1 tok/s, decode — 470.9 tok/s. Строка с наиболее близким CPU: 2026-12-14, Windows, i5-14600KF, Basalt 0.7.3, 188 W: 10 199.4/11 917.2 и 356.2 tok/s. Для контекста: 2026-12-20, Windows, i5-14600K (не KF), v0.10.0, 250 W: 11 080.4/13 064.7 и 467.6 tok/s. Эти результаты несопоставимы как контролируемый A/B: отличаются версии, мощность и/или CPU. Они не доказывают результат конкретного владельца.

## 4. CPU NVFP4 — сборка/тесты выполнены, требуемый benchmark BLOCKED

- По `native_expert.cpp`: NVFP4 gate/up и down выбирают AVX-512 kernel первым, если доступен и геометрия проходит `*_fits`; иначе AVX2 path, если доступен и геометрия подходит; иначе общий ggml путь. AVX2 wrapper выбирает AVX-VNNI-INT8, затем AVX-VNNI `dpbusd`, затем базовый AVX2.
- Сборка CPU kernels без CUDA выполнена standalone CMake harness, адаптированным из CPU-verify CMake fork-а: configure/build успешны; `ctest -L cpu`: 13/13 passed, включая `nvfp4_cpu_rows_test`.
- CPU песочницы: AVX2 и AVX-512/VNNI есть, AVX-VNNI и AVX-VNNI-INT8 отсутствуют. Обычный native dispatch выберет AVX-512, а не целевой AVX2. Это не реплика i5-14600KF.
- Поэтому не выполнены замеры заданных функций на точной геометрии модельных экспертов с несколькими row counts, >=5 повторами, медианой/разбросом и сравнением bandwidth; parity для кандидатных изменений также не запускался, так как кандидатных изменений нет. Скорость CPU-варианта владельца не подтверждена. Порог принятия изменения — >=10% медианного выигрыша сверх межповторного разброса; изменений в ядрах не оставлено.
- Для дальнейшего теста нужно подтвердить runtime `n_embd/n_ff` целевого pack и CPUID владельца, затем сравнить именно фактически выбранные native-функции с ggml reference на одном хосте. Результаты песочницы владельцу не приписываются.

## 5. GPU/планировщик/PLE и план проверки владельцем

- В этой миссии GPU kernels, scheduler и PLE code не менялись.
- Гипотезы, только для проверки на целевом Windows/RTX 5070: (1) CPU AVX2 multi-row NVFP4 может снизить CPU-side latency при нужном CPUID и достаточном числе строк; (2) текущие PLE/placement и WDDM RAM reserve могут сильнее влиять на старт/декод при RAM-tier; (3) DFlash 2 verifier width может менять скорость/VRAM при `--spec 8`. Ни одна гипотеза не считается подтверждённой.
- На каждой из двух сборок (upstream base и candidate) выполнить одинаковые команды, по 5 повторов, попеременно A/B/B/A; pack, драйвер, power limit, контекст, флаги и фоновые процессы зафиксировать. Например, из PowerShell в checkout с одинаковым pack:

```powershell
$Model = (Resolve-Path .\models\Swift-Qwen4-35B-A3B-NVFP4.basalt).Path
& .\bin\basalt-bench.exe --model $Model -t conv,struct,prose -r 5 --seed 42 -o json --logs .\runs\A1 -- --gpu 0 --kv int8 --max-context 131072 --drafter dflash2 --spec 8 --ple-io direct --vision off
& .\bin\basalt-bench.exe --model $Model -t conv,struct,prose -r 5 --seed 42 -o json --logs .\runs\B1 -- --gpu 0 --kv int8 --max-context 131072 --drafter dflash2 --spec 8 --ple-io direct --vision off
# затем B2 и A2 теми же командами, меняя только --logs на .\runs\B2 и .\runs\A2
```

- Разбирать per-repetition JSON: сообщить медиану и min–max для каждой decode fixture и acceptance; полезное изменение принимать только если медиана candidate лучше baseline минимум на 10% и квартильные интервалы candidate/baseline не перекрываются. Иначе rollback. Сначала проверить корректность/паритет и отсутствие деградации качества; не смешивать результаты разных машин/версий.

## Итоговые ограничения

Полная сквозная проверка по пяти задачам не завершена: CPU performance gate заблокирован; Windows/GPU/CUDA и целевая машина не тестировались. PR не создан: `gh` отсутствует/не аутентифицирован в окружении. Репорт — единственный добавленный файл отчётности.
