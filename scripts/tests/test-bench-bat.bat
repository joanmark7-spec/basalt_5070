@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem ===========================================================================
rem test-bench-bat.bat - Windows tests for scripts\bench-5070.bat.
rem There is no cmd.exe in the Linux review sandbox, so this suite is delivered
rem NOT RUN there and must be executed on the Windows bench:
rem
rem     cd /d D:\LLM\basalt_5070_review
rem     scripts\tests\test-bench-bat.bat
rem
rem It mirrors test-bench-sh.sh using stub-bench.bat (argv recorder, one line
rem per token) injected through the BENCH override - the same contract
rem bench-5070.sh already uses. Exit 0 = all passed.
rem ===========================================================================
set "REPO=%~dp0..\.."
pushd "%REPO%" || exit /b 2
set "PASS=0"
set "FAIL=0"
set "TMP=%TEMP%\bench-bat-test-%RANDOM%%RANDOM%"
mkdir "%TMP%" 2>nul
set "OLD_BENCH=%BENCH%"
set "OLD_OUT=%BENCH_OUT_ROOT%"
set "OLD_MOCK=%MOCK_INFO%"
set "OLD_EXIT=%STUB_EXIT%"
set "BENCH=%CD%\scripts\tests\stub-bench.bat"
set "BENCH_OUT_ROOT=%TMP%\out"
set "PACKDIR=%TMP%\dir with spaces"
mkdir "%PACKDIR%" 2>nul
> "%PACKDIR%\Swift pack copy.basalt" echo dummy model bytes for the existence check

echo == case 1: missing model - exit 1, names the Swift file, no output tree ==
set "PACK=%TMP%\no-such-model.basalt"
set "MOCK_INFO=%TMP%\argv1.txt"
set "STUB_EXIT=0"
set "MODEL_PATH1=%PACK%"
>"%TMP%\model-path-c1.txt" echo(!MODEL_PATH1!
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c1.log" 2>"%TMP%\c1.stderr.log"
set "RC1=!ERRORLEVEL!"
>"%TMP%\rc-c1.txt" echo(!RC1!
if "!RC1!"=="1" (call :OK "exit 1") else (call :BAD "exit 1, got !RC1!")
findstr /c:"Swift-Qwen4-35B-A3B-NVFP4" "%TMP%\c1.log" >nul && (call :OK "names Swift file") || (call :BAD "names Swift file")
if exist "%BENCH_OUT_ROOT%" (call :BAD "no output tree on missing model") else (call :OK "no output tree on missing model")
if exist "%MOCK_INFO%" (call :BAD "engine never invoked on missing model") else (call :OK "engine never invoked on missing model")

echo == case 2: PACK with spaces - path as ONE argv token, warm-up then measured ==
set "PACK=%PACKDIR%\Swift pack copy.basalt"
set "MOCK_INFO=%TMP%\argv2.txt"
set "STUB_EXIT=0"
set "MODEL_PATH2=%PACK%"
>"%TMP%\model-path-c2.txt" echo(!MODEL_PATH2!
if not exist "!MODEL_PATH2!" (call :BAD "PACK fixture exists before C2") else (call :OK "PACK fixture exists before C2")
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c2.log" 2>"%TMP%\c2.stderr.log"
set "RC2=!ERRORLEVEL!"
>"%TMP%\rc-c2.txt" echo(!RC2!
if "!RC2!"=="0" (call :OK "exit 0") else (call :BAD "exit 0, got !RC2!")
if not exist "%MOCK_INFO%" (call :BAD "stub recorded argv") else (
    findstr /x /c:"ARGV %PACK%" "%MOCK_INFO%" >nul && (call :OK "model path is ONE argv token") || (call :BAD "model path is ONE argv token")
    rem review fix #1: PACK overrides the path only - preset parameters must still
    rem reach the engine (these tokens appear ONLY in BENCH_GLOBAL, never in run flags)
    findstr /x /c:"ARGV --max-context" "%MOCK_INFO%" >nul && findstr /x /c:"ARGV 131072" "%MOCK_INFO%" >nul && (call :OK "PACK keeps preset max-context") || (call :BAD "PACK keeps preset max-context")
    findstr /x /c:"ARGV --gpu" "%MOCK_INFO%" >nul && (call :OK "PACK keeps preset gpu") || (call :BAD "PACK keeps preset gpu")
    findstr /x /c:"ARGV --max-running" "%MOCK_INFO%" >nul && (call :OK "PACK keeps preset max-running") || (call :BAD "PACK keeps preset max-running")
    rem BASELINE.md section 2: every configuration runs TWICE - execution 1 warm-up,
    rem execution 2 measured - so 10 matrix configurations = 20 engine invocations
    rem (the stub is invoked once per execution - count them)
    set "NSTART=0"
    for /f %%C in ('findstr /c:"ARGV_START" "%MOCK_INFO%" ^| find /c /v ""') do set "NSTART=%%C"
    if "!NSTART!"=="20" (call :OK "20 engine invocations (10 configs x warmup+measured)") else (call :BAD "20 engine invocations, got !NSTART!")
    rem warm-up excluded / measured retained: 10 labelled --logs dirs per phase
    set "NW=0"
    for /f %%C in ('findstr /l /c:"\logs\warmup\" "%MOCK_INFO%" ^| find /c /v ""') do set "NW=%%C"
    if "!NW!"=="10" (call :OK "10 warm-up --logs dirs") else (call :BAD "10 warm-up --logs dirs, got !NW!")
    set "NM=0"
    for /f %%C in ('findstr /l /c:"\logs\measured\" "%MOCK_INFO%" ^| find /c /v ""') do set "NM=%%C"
    if "!NM!"=="10" (call :OK "10 measured --logs dirs") else (call :BAD "10 measured --logs dirs, got !NM!")
    rem first execution must be warm-up, last must be measured (per config: warm-up then measured)
    set "FIRSTLOG="
    set "LASTLOG="
    for /f "usebackq delims=" %%L in (`findstr /l /c:"\logs\" "%MOCK_INFO%"`) do (
        if not defined FIRSTLOG set "FIRSTLOG=%%L"
        set "LASTLOG=%%L"
    )
    if defined FIRSTLOG (
        if not "!FIRSTLOG:\warmup\=!"=="!FIRSTLOG!" (call :OK "first execution is warm-up") else (call :BAD "first execution is warm-up: !FIRSTLOG!")
    ) else (call :BAD "first execution is warm-up (no --logs line)")
    if defined LASTLOG (
        if not "!LASTLOG:\measured\=!"=="!LASTLOG!" (call :OK "last execution is measured") else (call :BAD "last execution is measured: !LASTLOG!")
    ) else (call :BAD "last execution is measured (no --logs line)")
    rem labelled output directories on disk (per config, under the unique OUTDIR)
    if exist "%BENCH_OUT_ROOT%\*\logs\warmup\B1_dflash2_kv-int8_direct" (call :OK "warm-up dir for B1") else (call :BAD "warm-up dir for B1")
    if exist "%BENCH_OUT_ROOT%\*\logs\measured\B1_dflash2_kv-int8_direct" (call :OK "measured dir for B1") else (call :BAD "measured dir for B1")
    if exist "%BENCH_OUT_ROOT%\*\logs\warmup\B6_pool-workers_13" (call :OK "warm-up dir for B6/13") else (call :BAD "warm-up dir for B6/13")
    if exist "%BENCH_OUT_ROOT%\*\logs\measured\B7_pool-affinity_p-cores" (call :OK "measured dir for B7") else (call :BAD "measured dir for B7")
    rem warm-up sections are labelled in the raw log (excluded from reported measurements)
    findstr /l /c:"[WARMUP 1/2 - not a measurement]" "%BENCH_OUT_ROOT%\*\bench-raw.log" >nul 2>nul && (call :OK "raw log labels warm-up sections") || (call :BAD "raw log labels warm-up sections")
    findstr /l /c:"[MEASURED 2/2 - reported result]" "%BENCH_OUT_ROOT%\*\bench-raw.log" >nul 2>nul && (call :OK "raw log labels measured sections") || (call :BAD "raw log labels measured sections")
    rem all seven configurations execute in the original order. The warm-up headers
    rem are read line-by-line from the single raw log (explicit path - immune to
    rem findstr filename-prefix behaviour with globs).
    set "RAWLOG="
    for /d %%D in ("%BENCH_OUT_ROOT%\*") do set "RAWLOG=%%D\bench-raw.log"
    set "GOT_ORDER="
    if defined RAWLOG if exist "!RAWLOG!" (
        for /f "usebackq delims=" %%L in ("!RAWLOG!") do (
            set "LINE=%%L"
            if "!LINE:~0,15!"=="=== [WARMUP 1/2" (
                for /f "tokens=3 delims=[]" %%A in ("!LINE!") do (
                    set "FIRSTW="
                    for %%W in (%%A) do if not defined FIRSTW set "FIRSTW=%%W"
                    set "GOT_ORDER=!GOT_ORDER! !FIRSTW!"
                )
            )
        )
    )
    if "!GOT_ORDER!"==" B1 B2 B3 B4 B5 B6 B6 B6 B6 B7" (call :OK "config order B1..B7 preserved") else (call :BAD "config order, got:!GOT_ORDER!")
)
rem label tokens must never reach the engine (%* label-leak regression)
findstr /i /c:"LABEL" /c:":run" "%MOCK_INFO%" >nul && (call :BAD "no label leaked") || (call :OK "no label leaked")
rem review fixes: valid --pool-affinity value and B4 label
findstr /x /c:"p-cores" "%MOCK_INFO%" >nul && (call :OK "p-cores value passed") || (call :BAD "p-cores value passed")
findstr /x /c:"pcores" "%MOCK_INFO%" >nul && (call :BAD "invalid pcores absent") || (call :OK "invalid pcores absent")
rem the raw log records the selected model
findstr /c:"Swift pack copy.basalt" "%BENCH_OUT_ROOT%\*\bench-raw.log" >nul 2>nul && (call :OK "raw log records model") || (call :BAD "raw log records model")

echo == case 3: engine failure (STUB_EXIT=3) - nonzero exit, all 20 attempted ==
set "MOCK_INFO=%TMP%\argv3.txt"
set "STUB_EXIT=3"
set "MODEL_PATH3=%PACK%"
>"%TMP%\model-path-c3.txt" echo(!MODEL_PATH3!
if not exist "!MODEL_PATH3!" (call :BAD "PACK fixture exists before C3") else (call :OK "PACK fixture exists before C3")
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c3.log" 2>"%TMP%\c3.stderr.log"
set "RC3=!ERRORLEVEL!"
>"%TMP%\rc-c3.txt" echo(!RC3!
if not "!RC3!"=="0" (call :OK "nonzero exit on engine failure") else (call :BAD "nonzero exit on engine failure, got 0")
findstr /c:"DONE WITH FAILURES" "%TMP%\c3.log" >nul && (call :OK "prints failure summary") || (call :BAD "prints failure summary")
set "NSTART=0"
if exist "%MOCK_INFO%" for /f %%C in ('findstr /c:"ARGV_START" "%MOCK_INFO%" ^| find /c /v ""') do set "NSTART=%%C"
if "!NSTART!"=="20" (call :OK "all 20 runs attempted despite failures") else (call :BAD "all 20 runs attempted, got !NSTART!")

echo == case 4: PACK override with spaces reaches the stub ==
set "BENCH=%CD%\scripts\tests\stub-bench.bat"
set "MOCK_INFO=%TMP%\argv4.txt"
set "STUB_EXIT=0"
set "MODEL_PATH4=%PACK%"
>"%TMP%\model-path-c4.txt" echo(!MODEL_PATH4!
if not exist "!MODEL_PATH4!" (call :BAD "PACK fixture exists before C4") else (call :OK "PACK fixture exists before C4")
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c4.log" 2>"%TMP%\c4.stderr.log"
set "RC4=!ERRORLEVEL!"
>"%TMP%\rc-c4.txt" echo(!RC4!
if "!RC4!"=="0" (call :OK "exit 0") else (call :BAD "exit 0, got !RC4!")
if not exist "%MOCK_INFO%" (call :BAD "C4 reached stub") else (
    findstr /x /c:"ARGV %PACK%" "%MOCK_INFO%" >nul && (call :OK "C4 model path is ONE argv token") || (call :BAD "C4 model path is ONE argv token")
)

echo == case 5: hermetic preset mode uses an isolated temp preset and model ==
set "PACK="
set "MOCK_INFO=%TMP%\argv5.txt"
set "STUB_EXIT=0"
set "C5ROOT=%TMP%\preset-case"
mkdir "%C5ROOT%\scripts" 2>nul
mkdir "%C5ROOT%\presets" 2>nul
mkdir "%C5ROOT%\models" 2>nul
copy /y "%CD%\scripts\bench-5070.bat" "%C5ROOT%\scripts\bench-5070.bat" >nul
copy /y "%CD%\scripts\read-qwen4-preset.ps1" "%C5ROOT%\scripts\read-qwen4-preset.ps1" >nul
copy /y "%CD%\presets\qwen4-5070.json" "%C5ROOT%\presets\qwen4-5070.json" >nul
>"%C5ROOT%\models\Swift-Qwen4-35B-A3B-NVFP4.basalt" echo(dummy model bytes for isolated preset check
set "MODEL_PATH5=%C5ROOT%\models\Swift-Qwen4-35B-A3B-NVFP4.basalt"
>"%TMP%\model-path-c5.txt" echo(!MODEL_PATH5!
if not exist "!MODEL_PATH5!" (call :BAD "isolated C5 preset model fixture exists") else (call :OK "isolated C5 preset model fixture exists")
call "%C5ROOT%\scripts\bench-5070.bat" >"%TMP%\c5.log" 2>"%TMP%\c5.stderr.log"
set "RC5=!ERRORLEVEL!"
>"%TMP%\rc-c5.txt" echo(!RC5!
if "!RC5!"=="0" (call :OK "preset mode exit 0") else (call :BAD "preset mode exit 0, got !RC5!")
findstr /c:"could not read the model path" "%TMP%\c5.log" >nul && (call :BAD "preset parsed by powershell") || (call :OK "preset parsed by powershell")
findstr /c:"!MODEL_PATH5!" "%TMP%\c5.log" >nul && (call :OK "full isolated model path printed from preset") || (call :BAD "full isolated model path printed from preset")
if not exist "%MOCK_INFO%" (call :BAD "preset mode reaches stub") else (
    findstr /x /c:"ARGV --config" "%MOCK_INFO%" >nul && (call :OK "preset mode uses preset config at stub") || (call :BAD "preset mode uses preset config at stub")
)

echo == case 6: valid model, missing engine - engine check precedes benchmark ==
set "PACK=%PACKDIR%\Swift pack copy.basalt"
set "BENCH=%TMP%\no-such-engine.exe"
set "MOCK_INFO=%TMP%\argv6.txt"
set "MODEL_PATH6=%PACK%"
>"%TMP%\model-path-c6.txt" echo(!MODEL_PATH6!
if not exist "!MODEL_PATH6!" (call :BAD "PACK fixture exists before C6") else (call :OK "PACK fixture exists before C6")
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c6.log" 2>"%TMP%\c6.stderr.log"
set "RC6=!ERRORLEVEL!"
>"%TMP%\rc-c6.txt" echo(!RC6!
if "!RC6!"=="1" (call :OK "missing engine exits 1 after model check") else (call :BAD "missing engine exits 1, got !RC6!")
findstr /c:"build first" "%TMP%\c6.log" >nul && (call :OK "missing engine prints build hint") || (call :BAD "missing engine prints build hint")
findstr /c:"model not found" "%TMP%\c6.log" >nul && (call :BAD "model check passed before missing-engine check") || (call :OK "model check passed before missing-engine check")
if exist "%MOCK_INFO%" (call :BAD "engine check precedes benchmark invocation") else (call :OK "engine check precedes benchmark invocation")

rem ---- restore environment --------------------------------------------------
if defined OLD_BENCH (set "BENCH=%OLD_BENCH%") else (set "BENCH=")
if defined OLD_OUT (set "BENCH_OUT_ROOT=%OLD_OUT%") else (set "BENCH_OUT_ROOT=")
if defined OLD_MOCK (set "MOCK_INFO=%OLD_MOCK%") else (set "MOCK_INFO=")
if defined OLD_EXIT (set "STUB_EXIT=%OLD_EXIT%") else (set "STUB_EXIT=")
set "PACK="

echo.
echo test-bench-bat: !PASS! passed, !FAIL! failed
if !FAIL! GTR 0 (
    echo TEMP DIRECTORY KEPT for diagnostics: "!TMP!"
    echo   it contains per-case stdout c1.log-c6.log, stderr logs, rc/model-path records,
    echo   argv*.txt, the isolated C5 preset/model, and the complete bench output tree.
    popd
    exit /b 1
)
rd /s /q "%TMP%" 2>nul
popd
exit /b 0

:OK
set /a PASS+=1
echo   PASS: %~1
exit /b 0
:BAD
set /a FAIL+=1
echo   FAIL: %~1
exit /b 0
