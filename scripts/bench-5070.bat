@echo off
REM Qwen4-5070 Runtime - baseline matrix B1..B7, Windows.
REM Target model identity: Swift-Qwen4-35B-A3B-NVFP4.basalt ONLY.
REM   - default identity comes from presets\qwen4-5070.json (single source of truth);
REM   - an externally supplied PACK= overrides only the model PATH - every other
REM     parameter (gpu, kv, max-context, drafter, spec, ple-io, max-running) is
REM     still read from the preset and passed explicitly (code review fix #1).
REM Engine flag syntax (verified against src/program/bench_options.cpp for this revision):
REM   basalt-bench (--model FILE | --config FILE) [options] [-- ENGINE ARGS...]
REM   every unknown --flag is passed to the engine as given (--kv, --ple-io, --drafter, ...);
REM   --spec is a bench option that is forwarded as the engine's --spec.
REM Labels are consumed by :run and NEVER forwarded to the engine: deliberate SHIFT parsing,
REM %* is NOT used inside the subroutine because it would include the label.
REM BASELINE.md section 2: every configuration runs EXACTLY TWICE - execution 1 is a
REM WARM-UP (caches/profile only, NEVER a reported measurement), execution 2 is the
REM MEASURED run (the number recorded in the results). Each execution gets its own
REM labelled output directory under the unique OUTDIR:
REM     %OUTDIR%\logs\warmup\TAG\    warm-up scratch - excluded from reported measurements
REM     %OUTDIR%\logs\measured\TAG\  the retained, identifiable measurement
REM basalt-bench writes its per-run files into the --logs directory it is given
REM (engine.log / engine-N.log, draft.log, quality_rows.txt - src/program/bench_sessions.cpp)
REM and prints its report to stdout, which the script redirects into bench-raw.log;
REM both channels carry [WARMUP 1/2 ...] / [MEASURED 2/2 ...] section labels.
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0.."

REM BENCH / BENCH_OUT_ROOT mirror bench-5070.sh: tests point BENCH at a stub
REM executable; the default stays the real engine path.
if not defined BENCH set "BENCH=bin\basalt-bench.exe"
set "PRESET=presets\qwen4-5070.json"
set "FAILURES=0"

REM ---- preset parameters (read in BOTH modes: the parameter source) ---------
REM Code review fix #1: PACK= overrides only the model path; gpu, kv, max-context,
REM drafter, spec, ple-io and max-running always come from the preset.
if not exist "%PRESET%" (
    echo ERROR: preset not found: %PRESET%
    exit /b 1
)
REM The 8 values are read by scripts\read-qwen4-preset.ps1 through powershell -File:
REM no CMD metacharacters and no nested quoting - a failed parse prints the REAL
REM reason on stderr (captured below) instead of a bare "could not read" line.
set "PRESET_READER=%~dp0read-qwen4-preset.ps1"
if not exist "%PRESET_READER%" (
    echo ERROR: preset reader not found: %PRESET_READER%
    exit /b 1
)
set "PRESET_OUT=%TEMP%\bench-5070-preset-%RANDOM%%RANDOM%.out"
set "PRESET_ERR=%TEMP%\bench-5070-preset-%RANDOM%%RANDOM%.err"
powershell -NoProfile -File "%PRESET_READER%" "%PRESET%" > "%PRESET_OUT%" 2> "%PRESET_ERR%"
set "PRESET_RC=%ERRORLEVEL%"
if not "%PRESET_RC%"=="0" goto :preset_read_failed
for /f "usebackq tokens=1-8 delims=|" %%A in ("%PRESET_OUT%") do (
    set "P_MODEL=%%A"
    set "P_GPU=%%B"
    set "P_KV=%%C"
    set "P_CTX=%%D"
    set "P_DRAFTER=%%E"
    set "P_SPEC=%%F"
    set "P_PLE=%%G"
    set "P_MR=%%H"
)
del "%PRESET_OUT%" 2>nul
if not defined P_MODEL goto :preset_read_failed
del "%PRESET_ERR%" 2>nul
if not defined P_GPU goto :preset_bad
if not defined P_KV goto :preset_bad
if not defined P_CTX goto :preset_bad
if not defined P_DRAFTER goto :preset_bad
if not defined P_SPEC goto :preset_bad
if not defined P_PLE goto :preset_bad
if not defined P_MR goto :preset_bad
if defined PACK (
    set "MODEL_PATH=%PACK%"
    set "MODEL_MODE=PACK-override - path only; parameters from %PRESET%"
) else (
    set "MODEL_PATH=%P_MODEL%"
    set "MODEL_MODE=preset - %PRESET%"
)
goto :got_model

:preset_read_failed
del "%PRESET_OUT%" 2>nul
echo ERROR: preset parameter read failed for %PRESET% - powershell exit code %PRESET_RC%.
if exist "%PRESET_ERR%" (
    for %%S in ("%PRESET_ERR%") do if %%~zS GTR 0 (
        echo Reason from the preset reader:
        type "%PRESET_ERR%"
    ) else (
        echo        the preset reader printed no reason - stdout was empty or not 8 fields.
    )
    del "%PRESET_ERR%" 2>nul
) else (
    echo        no reason file was produced - powershell could not even start.
)
exit /b 1

:preset_bad
echo ERROR: preset did not yield all 8 values - model gpu kv max-context drafter spec ple-io max-running - from %PRESET%
exit /b 1

:got_model
if not exist "%MODEL_PATH%" (
    echo ERROR: model not found: "%MODEL_PATH%"
    echo        source of identity: %MODEL_MODE%
    echo        put Swift-Qwen4-35B-A3B-NVFP4.basalt at that path, or set PACK= to its real location.
    exit /b 1
)
if not exist "%BENCH%" (
    echo ERROR: bench not found: %BENCH% - build first: cmake --workflow --preset qwen4-5070
    exit /b 1
)

REM ---- unique result directory ----------------------------------------------
for /f "usebackq delims=" %%D in (`powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"`) do set "STAMP=%%D-%RANDOM%"
if defined BENCH_OUT_ROOT (set "OUTDIR=%BENCH_OUT_ROOT%\%STAMP%") else (set "OUTDIR=bench-results\bench-5070\%STAMP%")
mkdir "%OUTDIR%" 2>nul
if not exist "%OUTDIR%" (
    echo ERROR: cannot create output directory: "%OUTDIR%"
    exit /b 1
)
set "OUT=%OUTDIR%\bench-raw.log"

if defined PACK (
    REM review fix #1: PACK keeps the model path override but passes EVERY preset
    REM parameter; run-level flags in :run override them by name, exactly as
    REM --config mode does (merge_args -> set_arg, engine_session.cpp:437)
    set BENCH_GLOBAL=--model "%MODEL_PATH%" --gpu %P_GPU% --kv %P_KV% --max-context %P_CTX% --drafter %P_DRAFTER% --spec %P_SPEC% --ple-io %P_PLE% --max-running %P_MR%
) else (
    set BENCH_GLOBAL=--config "%PRESET%"
)

echo Baseline matrix B1..B7 -^> "%OUT%"
echo model: "%MODEL_PATH%"  (%MODEL_MODE%)
echo model: "%MODEL_PATH%"  (%MODEL_MODE%)>> "%OUT%"
echo Procedure (BASELINE.md section 2): every configuration runs twice - first WARMUP ^(not a measurement^), second MEASURED ^(reported result^).
echo Output trees: warm-up under "%OUTDIR%\logs\warmup\", measurement under "%OUTDIR%\logs\measured\".
echo Procedure (BASELINE.md section 2): every configuration runs twice - first WARMUP ^(not a measurement^), second MEASURED ^(reported result^).>> "%OUT%"
echo Output trees: warm-up under "%OUTDIR%\logs\warmup\", measurement under "%OUTDIR%\logs\measured\".>> "%OUT%"

call :run "B1 dflash2 kv-int8 direct" --kv int8 --ple-io direct --drafter dflash2
call :run "B2 mtp kv-int8 direct" --kv int8 --ple-io direct --drafter mtp
call :run "B3 dflash2 kv-nvfp4 direct" --kv nvfp4 --ple-io direct --drafter dflash2
call :run "B4 spec-off" --kv int8 --ple-io direct --spec 0
call :run "B5 B1 + ple-io ram" --kv int8 --ple-io ram --drafter dflash2
call :run "B6 pool-workers 5" --kv int8 --ple-io direct --drafter dflash2 --pool-workers 5
call :run "B6 pool-workers 8" --kv int8 --ple-io direct --drafter dflash2 --pool-workers 8
call :run "B6 pool-workers 10" --kv int8 --ple-io direct --drafter dflash2 --pool-workers 10
call :run "B6 pool-workers 13" --kv int8 --ple-io direct --drafter dflash2 --pool-workers 13
call :run "B7 pool-affinity p-cores" --kv int8 --ple-io direct --drafter dflash2 --pool-affinity p-cores

echo.>> "%OUT%"
if not "%FAILURES%"=="0" goto :done_fail
echo Done. All runs exited 0. Raw log: "%OUT%"
exit /b 0

:done_fail
echo DONE WITH FAILURES: %FAILURES% run^(s^) nonzero. Raw log: "%OUT%"
exit /b 1

REM ---- :run LABEL ENGINE_ARGS... --------------------------------------------
REM %1 is the label; SHIFT removes it; only the remaining tokens go to the engine.
:run
set "LABEL=%~1"
shift
set "ARGS="
:collect
if "%~1"=="" goto :invoke
set ARGS=%ARGS% %1
shift
goto :collect
:invoke
set "TAG=%LABEL: =_%"
REM execution 1/2 = warm-up (never reported), execution 2/2 = measured (reported)
set "PHASE=warmup"
set "PHASE_TAG=[WARMUP 1/2 - not a measurement]"
call :phase_run
set "PHASE=measured"
set "PHASE_TAG=[MEASURED 2/2 - reported result]"
call :phase_run
exit /b 0

REM ---- :phase_run ------------------------------------------------------------
REM One engine execution of the current LABEL/ARGS under %PHASE%/%PHASE_TAG%.
REM %PHASE% chooses the labelled output directory (warmup vs measured); a failure
REM increments FAILURES and returns 0 so the matrix keeps running, exactly as the
REM single-run version did.
:phase_run
set "LOGDIR=%OUTDIR%\logs\%PHASE%\%TAG%"
mkdir "%LOGDIR%" 2>nul
echo === %PHASE_TAG% %LABEL% ===>> "%OUT%"
echo CMD: "%BENCH%" %BENCH_GLOBAL% --logs "%LOGDIR%" %ARGS%>> "%OUT%"
echo === %PHASE_TAG% %LABEL% ===
call "%BENCH%" %BENCH_GLOBAL% --logs "%LOGDIR%" %ARGS% >> "%OUT%" 2>&1
if errorlevel 1 goto :phase_failed
echo    ok %PHASE_TAG%: %LABEL%
echo.>> "%OUT%"
exit /b 0
:phase_failed
set /a FAILURES+=1
echo    FAILED %PHASE_TAG%: %LABEL% - see "%OUT%"
echo.>> "%OUT%"
exit /b 0
